//! coel-airdrop: AirDrop as a coel-share backend (protocol.rs), on owlyd's
//! radio and the owly-airdrop library.
//!
//!     coel-airdrop --dir DIR [--name NAME]
//!
//! Received files land in DIR; the hub sorts them. Nothing is ever accepted
//! without an `accept` command: a sender is only a name anyone can copy.
//!
//! One task (`Bridge`) owns all state; everything else sends it a `Message`.

mod bluez;
mod discovery;
mod policy;
mod protocol;
mod radio;
mod wifi;

use std::collections::HashMap;
use std::net::SocketAddrV6;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};

use owly_airdrop::driver::mdns::{Mdns, Registration as MdnsRegistration};
use owly_airdrop::driver::receiver::{Options, Receiver, ReceiverEvent, Request};
use owly_airdrop::driver::sender::{Event as SendEvent, Payload, Sender};
use owly_airdrop::driver::tls::Identity;
use owly_airdrop::proto::ble::Advert;
use owly_airdrop::proto::mdns::{self, RECEIVER_FLAGS, Service};
use owly_airdrop::proto::messages::Offer;
use owly_airdrop::proto::receiver::Config;
use owly_airdrop::proto::sender::{self, Outcome};
use owlyd::api::RadioProxy;
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::signal::unix::{SignalKind, signal};
use tokio::sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel};
use tokio::task::AbortHandle;

use discovery::Found;
use policy::{VISIBLE_FOR, Want};
use protocol::{Command, Event, File, emit};

/// Where we receive; the firewall zone for awdl0 opens it (../default.nix).
const RECEIVE_PORT: u16 = 8771;
/// How long a prompt holds. The spec suggests 15 s and has senders wait about
/// 45 s; longer than suggested, to give time to notice it.
const ASK_TIMEOUT: Duration = Duration::from_secs(30);
/// How long a send looks for its device.
const FIND_TIMEOUT: Duration = Duration::from_secs(40);
/// An accepted upload that never reports back stops holding the radio.
const UPLOAD_TIMEOUT: Duration = Duration::from_secs(15 * 60);
/// How often an idle bridge re-checks whether the radio could come up.
const PROBE_EVERY: Duration = Duration::from_secs(15);
const CHANNEL_EVERY: Duration = Duration::from_secs(3);

pub enum Message {
    Command(Command),
    Found(Found),
    Receiver(u64, ReceiverEvent),
    Sending(String, u64, SendEvent),
    Sent(String, u64, Result<Outcome, String>),
    Released,
    Switched(Result<(), String>),
    Quit,
}

/// A send: waiting to find its device, or transferring.
struct Send {
    serial: u64,
    payload: Payload,
    since: Instant,
    task: Option<AbortHandle>,
}

/// Everything that exists only while the radio is up.
/// What a press of the fix button would do.
enum Fix {
    Switch(wifi::Candidate),
    WifiOn,
}

impl Fix {
    fn label(&self) -> String {
        match self {
            Fix::Switch(c) => format!("switch to channel {} for AirDrop (reconnects Wi-Fi)", c.channel),
            Fix::WifiOn => "turn on Wi-Fi".into(),
        }
    }
}

struct Session {
    link: radio::Link,
    discovery: Option<AbortHandle>,
    advert: Option<bluez::Registration>,
    receiver: Option<(AbortHandle, AbortHandle)>,
    announcement: Option<MdnsRegistration>,
    /// The Wi-Fi frequency it came up beside, and when that was last compared.
    mhz: Option<u32>,
    looked: Instant,
}

struct Bridge {
    name: String,
    dir: PathBuf,
    identity: Identity,
    sender: Arc<Sender>,
    radio: RadioProxy<'static>,
    out: UnboundedSender<Message>,
    want: Want,
    session: Option<Session>,
    releasing: bool,
    /// Why the radio can't be used; cleared by the next command that wants it.
    blocked: Option<String>,
    /// The access point a `fix` would move to.
    fix: Option<Fix>,
    /// A move is under way: the radio waits for it.
    switching: Option<wifi::Candidate>,
    /// Access points a switch didn't reach, oldest failure first.
    failed: Vec<String>,
    /// The channel of the last switch, if it didn't work.
    failure: Option<u32>,
    probed: Instant,
    devices: HashMap<String, (Found, Instant)>,
    sends: HashMap<String, Send>,
    prompts: HashMap<String, Request>,
    uploads: HashMap<String, Instant>,
    serial: u64,
    last_state: String,
}

fn device_id(name: &str) -> String {
    format!("ad:{name}")
}

impl Bridge {
    fn state(&mut self) {
        let radio = if self.releasing {
            "stopping"
        } else if self.session.is_some() {
            "up"
        } else {
            "off"
        };
        let switching = self.switching.as_ref().map(|c| format!("switching to channel {}", c.channel));
        let event = Event::State {
            available: self.blocked.is_none() && switching.is_none(),
            fix: match (&self.fix, &self.switching) {
                (Some(fix), None) => fix.label(),
                _ => String::new(),
            },
            reason: switching.or_else(|| self.blocked.clone()).unwrap_or_default(),
            visibility: if self.want.visible(Instant::now()) { "everyone" } else { "off" }.into(),
            radio: radio.into(),
        };
        let line = serde_json::to_string(&event).unwrap_or_default();
        if line != self.last_state {
            self.last_state = line;
            emit(&event);
        }
    }

    async fn command(&mut self, command: Command) {
        let now = Instant::now();
        match command {
            Command::Discover { on } => {
                self.want.discover(on, now);
                if on {
                    self.blocked = None;
                    self.probe().await;
                    // What is already known, for a hub that has just asked.
                    for (id, (found, _)) in &self.devices {
                        emit(&Event::Device {
                            id: id.clone(),
                            name: found.name.clone(),
                            kind: discovery::kind(&found.model, &found.name).into(),
                        });
                    }
                }
                emit(&Event::Looking { on });
            }
            Command::Visibility { value } => {
                if value == "off" {
                    self.want.visible_until = None;
                } else {
                    self.want.visible_until = Some(now + VISIBLE_FOR);
                    self.blocked = None;
                    self.probe().await;
                }
            }
            Command::Send { id, files, urls } => {
                let payload = match (files.is_empty(), urls.is_empty()) {
                    (false, true) => Payload::Files(files.into_iter().map(PathBuf::from).collect()),
                    (true, false) => Payload::Urls(urls),
                    _ => return emit(&Event::Failed { id, why: "nothing to send".into() }),
                };
                if self.sends.contains_key(&id) {
                    return;
                }
                self.blocked = None;
                self.probe().await;
                if let Some(why) = self.blocked.clone() {
                    return emit(&Event::Failed { id, why });
                }
                self.serial += 1;
                emit(&Event::Waiting { id: id.clone() });
                self.sends.insert(id, Send { serial: self.serial, payload, since: now, task: None });
            }
            Command::Cancel { id } => {
                let ids: Vec<String> = match id {
                    Some(id) => vec![id],
                    None => self.sends.keys().cloned().collect(),
                };
                for id in ids {
                    if let Some(send) = self.sends.remove(&id) {
                        if let Some(task) = send.task {
                            task.abort();
                        }
                        emit(&Event::Cancelled { id });
                    }
                }
            }
            Command::Accept { req } => match self.prompts.remove(&req) {
                Some(request) => {
                    // A link share is complete at the accept; its URLs follow.
                    self.uploads.insert(req.clone(), now);
                    request.accept();
                    emit(&Event::Receiving { req });
                }
                None => emit(&Event::Withdrawn { req }),
            },
            Command::Decline { req } => {
                if let Some(request) = self.prompts.remove(&req) {
                    request.decline();
                }
            }
            Command::Hold { on } => self.want.held = on,
            Command::Fix => {
                // Not under a transfer: the move would end it.
                if self.switching.is_some() || !self.sends.is_empty() || !self.uploads.is_empty() {
                    return;
                }
                match self.fix.take() {
                    Some(Fix::Switch(to)) => {
                        self.switching = Some(to.clone());
                        let out = self.out.clone();
                        tokio::spawn(async move {
                            let _ = out.send(Message::Switched(wifi::switch(&to).await));
                        });
                    }
                    Some(Fix::WifiOn) => {
                        if let Err(e) = wifi::enable().await {
                            eprintln!("couldn't turn Wi-Fi on: {e}");
                        }
                        self.probe().await;
                    }
                    None => {}
                }
            }
        }
    }

    async fn probe(&mut self) {
        self.probed = Instant::now();
        // While up, the lease itself says whether it works.
        if self.session.is_none() && !self.releasing && self.switching.is_none() {
            let blocker = radio::blocker(&self.radio).await;
            let channel = blocker.as_ref().is_some_and(|b| b.channel);
            self.fix = match &blocker {
                Some(_) if channel => wifi::candidate(&self.failed).await.map(Fix::Switch),
                Some(_) if wifi::disabled().await => Some(Fix::WifiOn),
                _ => None,
            };
            if !channel {
                self.failure = None;
            }
            self.blocked = match self.failure {
                Some(c) => Some(format!("couldn't switch to channel {c}")),
                None => blocker.map(|b| b.why),
            };
        }
    }

    fn found(&mut self, found: Found) {
        let id = device_id(&found.name);
        let new = !self.devices.contains_key(&id);
        if new {
            emit(&Event::Device {
                id: id.clone(),
                name: found.name.clone(),
                kind: discovery::kind(&found.model, &found.name).into(),
            });
        }
        self.devices.insert(id, (found, Instant::now()));
    }

    /// Starts the transfers whose device has been found.
    fn start_sends(&mut self) {
        if self.session.is_none() {
            return;
        }
        let ready: Vec<(String, SocketAddrV6, u32)> = self
            .sends
            .iter()
            .filter(|(_, s)| s.task.is_none())
            .filter_map(|(id, _)| self.devices.get(id).map(|(f, _)| (id.clone(), f.addr, f.flags)))
            .collect();
        for (id, addr, flags) in ready {
            let Some(send) = self.sends.get_mut(&id) else { continue };
            let (sender, out, payload) = (self.sender.clone(), self.out.clone(), send.payload.clone());
            let (serial, target) = (send.serial, id.clone());
            let task = tokio::spawn(async move {
                let (events, mut updates) = unbounded_channel();
                let progress = async {
                    while let Some(event) = updates.recv().await {
                        let _ = out.send(Message::Sending(target.clone(), serial, event));
                    }
                };
                let (result, ()) = tokio::join!(sender.send(addr, &payload, flags, Some(events)), progress);
                let _ = out.send(Message::Sent(target.clone(), serial, result.map_err(|e| e.to_string())));
            });
            send.task = Some(task.abort_handle());
        }
    }

    /// Drops events of a send that was cancelled or replaced.
    fn current(&self, id: &str, serial: u64) -> bool {
        self.sends.get(id).is_some_and(|s| s.serial == serial)
    }

    fn receiver(&mut self, lease: u64, event: ReceiverEvent) {
        if self.session.as_ref().is_none_or(|s| s.link.lease != lease) {
            return;
        }
        let key = |id: u64| format!("{lease}-{id}");
        match event {
            ReceiverEvent::Discovered { .. } => {}
            ReceiverEvent::Request(request) => {
                let req = key(request.id);
                let (files, urls) = match &request.ask.offer {
                    Offer::Files(files) => (
                        files.iter().map(|f| File { name: f.name.clone(), size: f.size.unwrap_or(0) }).collect(),
                        Vec::new(),
                    ),
                    Offer::Urls(urls) => (Vec::new(), urls.clone()),
                };
                emit(&Event::Incoming {
                    req: req.clone(),
                    from: request.ask.sender_computer_name.clone(),
                    model: request.ask.sender_model_name.clone(),
                    files,
                    urls,
                    timeout: ASK_TIMEOUT.as_secs(),
                });
                self.prompts.insert(req, request);
            }
            ReceiverEvent::Withdrawn { id } => {
                let req = key(id);
                if self.prompts.remove(&req).is_some() {
                    emit(&Event::Withdrawn { req });
                }
            }
            ReceiverEvent::Urls { id, urls } => {
                let req = key(id);
                // Only links we accepted.
                if self.uploads.remove(&req).is_some() {
                    emit(&Event::Received { req, paths: Vec::new(), urls });
                }
            }
            ReceiverEvent::Received { id, paths } => {
                let req = key(id);
                self.uploads.remove(&req);
                let paths = paths.iter().map(|p| p.display().to_string()).collect();
                emit(&Event::Received { req, paths, urls: Vec::new() });
            }
            ReceiverEvent::Failed { id, reason } => {
                let req = key(id);
                self.uploads.remove(&req);
                emit(&Event::ReceiveFailed { req, why: reason });
            }
        }
    }

    /// Brings the radio, and what runs on it, in line with what is wanted.
    async fn reconcile(&mut self) {
        let now = Instant::now();
        let expired: Vec<String> = self
            .sends
            .iter()
            .filter(|(_, s)| s.task.is_none() && s.since.elapsed() > FIND_TIMEOUT)
            .map(|(id, _)| id.clone())
            .collect();
        for id in expired {
            self.sends.remove(&id);
            emit(&Event::Failed { id, why: "not found".into() });
        }
        self.uploads.retain(|_, since| since.elapsed() < UPLOAD_TIMEOUT);
        self.want.sends = self.sends.len();
        self.want.receives = self.prompts.len() + self.uploads.len();

        if !self.want.radio(now) {
            self.stop();
        } else if self.session.is_none() && !self.releasing && self.switching.is_none() && self.blocked.is_none() {
            let mhz = wifi::station().await;
            match radio::acquire(&self.radio).await {
                Ok(link) => {
                    self.session = Some(Session {
                        link,
                        discovery: None,
                        advert: None,
                        receiver: None,
                        announcement: None,
                        mhz,
                        looked: Instant::now(),
                    });
                }
                Err(why) => self.block(why),
            }
        }
        self.run_discovery().await;
        self.run_receiver().await;
        self.start_sends();
        if self.session.is_none() && (self.want.discovering || self.want.visible(now)) && self.probed.elapsed() > PROBE_EVERY {
            self.probe().await;
        }
        self.state();
    }

    /// Looking and the BLE advert that wakes Apple receivers: while the modal
    /// wants devices, or a send is still finding its own.
    async fn run_discovery(&mut self) {
        let needed = self.want.discovering || self.sends.values().any(|s| s.task.is_none());
        let sending = !self.sends.is_empty();
        let Some(session) = &mut self.session else { return };
        if needed && session.discovery.is_none() {
            let task = tokio::spawn(discovery::run(
                self.radio.clone(),
                session.link.clone(),
                self.sender.clone(),
                self.out.clone(),
            ));
            session.discovery = Some(task.abort_handle());
        } else if !needed && let Some(task) = session.discovery.take() {
            task.abort();
            for id in self.devices.drain().map(|(id, _)| id) {
                emit(&Event::Gone { id });
            }
        }
        if (needed || sending) && session.advert.is_none() {
            match advertise().await {
                Ok(advert) => session.advert = Some(advert),
                Err(e) => eprintln!("not advertising over Bluetooth: {e}"),
            }
        } else if !needed && !sending {
            session.advert = None;
        }
        let lost: Vec<String> = self
            .devices
            .iter()
            .filter(|(id, (_, seen))| seen.elapsed() > Duration::from_secs(20) && !self.sends.contains_key(*id))
            .map(|(id, _)| id.clone())
            .collect();
        for id in lost {
            self.devices.remove(&id);
            emit(&Event::Gone { id });
        }
    }

    /// The receiver listens while visible and until its transfers end; it is
    /// announced only while visible.
    async fn run_receiver(&mut self) {
        let visible = self.want.visible(Instant::now());
        let busy = self.want.receives > 0;
        let Some(session) = &mut self.session else { return };
        if visible && session.announcement.is_none() {
            let link = session.link.clone();
            if session.receiver.is_none() {
                match listen(&self.identity, &self.name, &self.dir, &link, self.out.clone()).await {
                    Ok(handles) => session.receiver = Some(handles),
                    Err(e) => return self.block(format!("can't receive: {e}")),
                }
            }
            match announce(&link).await {
                Ok(registration) => session.announcement = Some(registration),
                Err(e) => return self.block(format!("can't announce: {e}")),
            }
        } else if !visible {
            session.announcement = None;
            if !busy && let Some((server, forward)) = session.receiver.take() {
                server.abort();
                forward.abort();
            }
        }
    }

    fn block(&mut self, why: String) {
        eprintln!("airdrop: {why}");
        self.blocked = Some(why.clone());
        self.want.visible_until = None;
        for (id, send) in self.sends.drain() {
            if let Some(task) = send.task {
                task.abort();
            }
            emit(&Event::Failed { id, why: why.clone() });
        }
        self.stop();
    }

    /// Ends the session's tasks and releases the radio in the background
    /// (owlyd answers once Wi-Fi is back).
    fn stop(&mut self) {
        let Some(session) = self.session.take() else { return };
        if let Some(task) = &session.discovery {
            task.abort();
        }
        if let Some((server, forward)) = &session.receiver {
            server.abort();
            forward.abort();
        }
        for (req, _) in self.prompts.drain() {
            emit(&Event::Withdrawn { req });
        }
        for (req, _) in self.uploads.drain() {
            emit(&Event::ReceiveFailed { req, why: "the radio went down".into() });
        }
        for id in self.devices.drain().map(|(id, _)| id) {
            emit(&Event::Gone { id });
        }
        self.releasing = true;
        let (radio, out, link) = (self.radio.clone(), self.out.clone(), session.link.clone());
        drop(session);
        tokio::spawn(async move {
            radio::release(&radio, &link).await;
            let _ = out.send(Message::Released);
        });
    }

    /// owlyd keeps the lease when Wi-Fi changes channel, so that is watched
    /// here. Ending the session lets the next probe offer a switch, or the
    /// radio come up again if the new channel is usable.
    async fn check_channel(&mut self) {
        let Some(session) = &mut self.session else { return };
        if session.looked.elapsed() < CHANNEL_EVERY {
            return;
        }
        session.looked = Instant::now();
        let started = session.mhz;
        if wifi::moved(started, wifi::station().await) {
            self.block("Wi-Fi changed channel".into());
        }
    }

    /// The lease can end without us: the link lost.
    async fn check_lease(&mut self) {
        let Some(lease) = self.session.as_ref().map(|s| s.link.lease) else { return };
        if self.radio.lease().await.ok() == Some(lease) {
            return;
        }
        let why = match self.radio.last_end().await {
            Ok((ended, why)) if ended == lease => why,
            _ => "the radio went down".into(),
        };
        self.block(why);
    }

    async fn run(mut self, mut messages: UnboundedReceiver<Message>) {
        let mut tick = tokio::time::interval(Duration::from_millis(500));
        self.probe().await;
        self.state();
        loop {
            tokio::select! {
                message = messages.recv() => match message {
                    Some(Message::Command(c)) => self.command(c).await,
                    Some(Message::Found(f)) => self.found(f),
                    Some(Message::Receiver(lease, e)) => self.receiver(lease, e),
                    Some(Message::Sending(id, serial, event)) if self.current(&id, serial) => match event {
                        SendEvent::Accepted => emit(&Event::Progress { id, sent: 0, total: 0 }),
                        SendEvent::Progress(p) => emit(&Event::Progress { id, sent: p.sent, total: p.total }),
                    },
                    Some(Message::Sent(id, serial, result)) if self.current(&id, serial) => {
                        self.sends.remove(&id);
                        emit(&match result {
                            Ok(Outcome::Delivered) => Event::Done { id },
                            Ok(Outcome::Declined) => Event::Declined { id },
                            Ok(Outcome::Failed(why)) | Err(why) => Event::Failed { id, why },
                        });
                    }
                    Some(Message::Sending(..) | Message::Sent(..)) => {}
                    Some(Message::Released) => {
                        self.releasing = false;
                        // Say what stands in the way now, without waiting.
                        if self.blocked.is_some() {
                            self.probe().await;
                        }
                    }
                    Some(Message::Switched(result)) => {
                        if let Some(to) = self.switching.take() {
                            self.failed.retain(|b| *b != to.bssid);
                            self.failure = None;
                            if let Err(e) = result {
                                eprintln!("couldn't switch to channel {} ({}): {e}", to.channel, to.bssid);
                                self.failed.push(to.bssid);
                                self.failure = Some(to.channel);
                            }
                        }
                        self.probe().await;
                    }
                    Some(Message::Quit) | None => break,
                },
                _ = tick.tick() => {
                    self.check_lease().await;
                    self.check_channel().await;
                }
            }
            self.reconcile().await;
        }
        // Leaving: let a switch finish, so it unpins the access point.
        while self.switching.is_some() {
            if matches!(messages.recv().await, Some(Message::Switched(_)) | None) {
                break;
            }
        }
        // Give the radio back before exiting.
        if let Some(session) = self.session.take() {
            radio::release(&self.radio, &session.link).await;
        }
    }
}

fn random<const N: usize>() -> Result<[u8; N], String> {
    let mut bytes = [0; N];
    getrandom::fill(&mut bytes).map_err(|e| e.to_string())?;
    Ok(bytes)
}

async fn advertise() -> std::io::Result<bluez::Registration> {
    let tag = random::<3>().map_err(std::io::Error::other)?;
    bluez::BluezAdvertiser::new().await?.advertise(Advert::anonymous(tag)).await
}

/// The TLS server, and the task that passes its events on.
async fn listen(
    identity: &Identity,
    name: &str,
    dir: &std::path::Path,
    link: &radio::Link,
    out: UnboundedSender<Message>,
) -> Result<(AbortHandle, AbortHandle), String> {
    std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    let mut config = Config::new(name);
    config.model_name = "Linux".into();
    config.ask_timeout = ASK_TIMEOUT;
    let addr = SocketAddrV6::new(link.addr, RECEIVE_PORT, 0, link.index);
    // The address can still be tentative just after the link comes up.
    let mut tries = 0;
    let (receiver, mut events) = loop {
        match Receiver::bind(addr, identity, Options::new(config.clone(), dir.to_path_buf())).await {
            Ok(bound) => break bound,
            Err(_) if tries < 20 => {
                tries += 1;
                tokio::time::sleep(Duration::from_millis(100)).await;
            }
            Err(e) => return Err(e.to_string()),
        }
    };
    let server = tokio::spawn(receiver.run()).abort_handle();
    let lease = link.lease;
    let forward = tokio::spawn(async move {
        while let Some(event) = events.recv().await {
            let _ = out.send(Message::Receiver(lease, event));
        }
    });
    Ok((server, forward.abort_handle()))
}

async fn announce(link: &radio::Link) -> Result<MdnsRegistration, String> {
    let instance = mdns::service_id(random::<6>()?);
    let burst = link.announce.map(|a| mdns::Burst { count: a.count, interval: a.interval, pause: a.pause });
    let service = Service {
        host: format!("owly-{instance}"),
        instance,
        port: RECEIVE_PORT,
        addr: link.addr,
        flags: RECEIVER_FLAGS,
    };
    Mdns::new(link.index)
        .with_burst(burst)
        .register(service)
        .await
        .map_err(|e| e.to_string())
}

/// `--dir DIR [--name NAME]`.
fn arguments() -> Result<(PathBuf, String), String> {
    let mut args = std::env::args().skip(1);
    let (mut dir, mut name) = (None, None);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--dir" => dir = args.next().map(PathBuf::from),
            "--name" => name = args.next(),
            other => return Err(format!("unknown argument {other}")),
        }
    }
    let name = match name {
        Some(n) => n,
        None => nix::unistd::gethostname().map_err(|e| e.to_string())?.to_string_lossy().into_owned(),
    };
    Ok((dir.ok_or("usage: coel-airdrop --dir DIR [--name NAME]")?, name))
}

async fn start() -> Result<(), String> {
    let (dir, name) = arguments()?;
    // rustls needs a crypto provider chosen.
    let _ = rustls::crypto::ring::default_provider().install_default();
    let state = std::env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/state")))
        .ok_or("no XDG_STATE_HOME or HOME")?
        .join("coel-share/airdrop");
    let identity = Identity::load_or_generate(&state).map_err(|e| e.to_string())?;
    let config = sender::Config::new(name.clone(), mdns::service_id(random::<6>()?));
    let sender = Arc::new(Sender::new(config).map_err(|e| e.to_string())?);
    let radio = radio::connect().await?;
    let (out, messages) = unbounded_channel();

    let input = out.clone();
    tokio::spawn(async move {
        let mut lines = BufReader::new(tokio::io::stdin()).lines();
        while let Ok(Some(line)) = lines.next_line().await {
            match serde_json::from_str(&line) {
                Ok(command) => {
                    let _ = input.send(Message::Command(command));
                }
                Err(e) => eprintln!("bad command: {e}"),
            }
        }
        let _ = input.send(Message::Quit);
    });
    let quit = out.clone();
    let mut term = signal(SignalKind::terminate()).map_err(|e| e.to_string())?;
    let mut int = signal(SignalKind::interrupt()).map_err(|e| e.to_string())?;
    tokio::spawn(async move {
        tokio::select! {
            _ = term.recv() => {}
            _ = int.recv() => {}
        }
        let _ = quit.send(Message::Quit);
    });

    let bridge = Bridge {
        name,
        dir,
        identity,
        sender,
        radio,
        out,
        want: Want::default(),
        session: None,
        releasing: false,
        blocked: None,
        fix: None,
        switching: None,
        failed: Vec::new(),
        failure: None,
        probed: Instant::now(),
        devices: HashMap::new(),
        sends: HashMap::new(),
        prompts: HashMap::new(),
        uploads: HashMap::new(),
        serial: 0,
        last_state: String::new(),
    };
    bridge.run(messages).await;
    Ok(())
}

#[tokio::main]
async fn main() -> std::process::ExitCode {
    match start().await {
        Ok(()) => std::process::ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("coel-airdrop: {e}");
            std::process::ExitCode::FAILURE
        }
    }
}
