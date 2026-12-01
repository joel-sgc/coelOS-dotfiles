//! coel-quickshare: Quick Share as a coel-share backend (protocol.rs), on the
//! quickshare-direct library.
//!
//!     coel-quickshare --dir DIR [--name NAME] [--port N]
//!
//! The receiver (network port, mDNS, Bluetooth advert) exists only while
//! visible or while a request is open. Nothing is accepted without an `accept`
//! command: a sender is only a name and a PIN.
//!
//! One task (`Bridge`) owns all state; everything else sends it a `Message`.

mod protocol;
mod track;

use std::collections::HashMap;
use std::path::PathBuf;
use std::time::{Duration, Instant};

use bluer::{AdapterEvent, DiscoveryFilter, DiscoveryTransport, UuidExt};
use futures_util::{Stream, StreamExt};
use rqs_lib::channel::{ChannelMessage, Message as LibMessage, TransferAction, TransferKind};
use rqs_lib::hdl::{BleAdvertiser, BleReceiver, parse_receiver_advertisement, send_files_ble};
use rqs_lib::{RQS, TransferState, Visibility};
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::signal::unix::{SignalKind, signal};
use tokio::sync::broadcast::error::RecvError;
use tokio::sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel};
use tokio::task::{AbortHandle, JoinHandle};
use tokio_util::sync::CancellationToken;

use protocol::{Command, Event, emit};
use track::{Action, Fix, Receives, Sending, Sightings, Spent};

/// The 16-bit service a Quick Share receiver advertises under.
const QUICK_SHARE_SERVICE: u16 = 0xfef3;

/// "Everyone" turns itself off, as it does on the phone.
const VISIBLE_FOR: Duration = Duration::from_secs(600);
/// How long a send looks for its device.
const FIND_TIMEOUT: Duration = Duration::from_secs(40);
/// A device not seen for this long is gone.
const LOST_AFTER: Duration = Duration::from_secs(25);

pub enum Message {
    Command(Command),
    Found(Vec<BleReceiver>),
    Inbound(Box<ChannelMessage>),
    Outbound(String, Box<ChannelMessage>),
    Sent(String, Result<TransferState, String>),
    Quit,
}

struct Send {
    files: Vec<String>,
    since: Instant,
    /// Set once the transfer runs.
    cancel: Option<CancellationToken>,
    state: Sending,
}

struct Receiver {
    rqs: RQS,
    forward: AbortHandle,
}

struct Bridge {
    name: String,
    port: u32,
    dir: PathBuf,
    out: UnboundedSender<Message>,
    adapter: Option<bluer::Adapter>,
    probed: Option<Instant>,
    discovering: bool,
    visible_until: Option<Instant>,
    receiver: Option<Receiver>,
    /// Why the receiver couldn't start; cleared by the next visibility command.
    broken: Option<String>,
    fix: Option<Fix>,
    scan: Option<(CancellationToken, JoinHandle<()>)>,
    wake: Option<CancellationToken>,
    devices: HashMap<String, (BleReceiver, Instant)>,
    sends: HashMap<String, Send>,
    spent: Spent<(bluer::Address, Option<u16>)>,
    receives: Receives,
    last_state: Option<Event>,
}

fn label(r: &BleReceiver) -> String {
    r.name.clone().unwrap_or_else(|| format!("Android {}", String::from_utf8_lossy(&r.endpoint_id)))
}

/// Phones change their Bluetooth address and endpoint id; the name stays.
fn device_id(r: &BleReceiver) -> String {
    format!("qs:{}", label(r))
}

/// Whether NetworkManager has the Wi-Fi radio switched off.
async fn wifi_off() -> bool {
    let out = tokio::process::Command::new("nmcli").args(["radio", "wifi"]).stdin(std::process::Stdio::null()).output().await;
    out.is_ok_and(|o| String::from_utf8_lossy(&o.stdout).trim() == "disabled")
}

async fn run(program: &str, args: &[&str]) {
    let done = tokio::process::Command::new(program).args(args).stdin(std::process::Stdio::null()).stdout(std::process::Stdio::null()).status().await;
    if !done.as_ref().is_ok_and(|s| s.success()) {
        eprintln!("{program} {args:?} failed: {done:?}");
    }
}

/// Whether there is an adapter, only switched off (or blocked by software).
async fn bluetooth_off() -> bool {
    let Ok(session) = bluer::Session::new().await else { return false };
    let Ok(adapter) = session.default_adapter().await else { return false };
    matches!(adapter.is_powered().await, Ok(false))
}

async fn power_on_bluetooth() {
    // A soft block (airplane mode) would refuse the power-on.
    run("rfkill", &["unblock", "bluetooth"]).await;
    for _ in 0..10 {
        let powered = async {
            let adapter = bluer::Session::new().await?.default_adapter().await?;
            adapter.set_powered(true).await
        };
        match powered.await {
            Ok(()) => return,
            Err(e) => eprintln!("couldn't turn Bluetooth on: {e}"),
        }
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
}

async fn adapter() -> Result<bluer::Adapter, String> {
    let session = bluer::Session::new().await.map_err(|_| "no Bluetooth")?;
    let adapter = session.default_adapter().await.map_err(|_| "no Bluetooth adapter")?;
    if !adapter.is_powered().await.unwrap_or(false) {
        return Err("Bluetooth is off".into());
    }
    Ok(adapter)
}

/// Lets phones connect over Bluetooth (a root unit ../default.nix allows us to
/// start). Without it only transfers on a shared network arrive.
async fn connectable() {
    let done = tokio::process::Command::new("systemctl")
        .args(["start", "quickshare-bt-connectable.service"])
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .status()
        .await;
    if !done.is_ok_and(|s| s.success()) {
        eprintln!("couldn't make Bluetooth connectable");
    }
}

/// Drops BlueZ's cached receivers, so a search starts with nothing but what is
/// on air. A phone changes its Bluetooth address (and channel number) often, and
/// an old one never answers. Never during a send: its fallback needs the entry.
async fn forget_receivers(adapter: &bluer::Adapter) {
    let service = bluer::Uuid::from_u16(QUICK_SHARE_SERVICE);
    let Ok(addresses) = adapter.device_addresses().await else { return };
    for address in addresses {
        let Ok(device) = adapter.device(address) else { continue };
        let receiver = matches!(device.service_data().await, Ok(Some(data)) if data.contains_key(&service));
        if receiver && matches!(device.is_paired().await, Ok(false)) && matches!(device.is_connected().await, Ok(false)) {
            let _ = adapter.remove_device(address).await;
        }
    }
}

/// The receiver at `address`, if BlueZ hears one there now.
async fn receiver(adapter: &bluer::Adapter, address: bluer::Address) -> Option<BleReceiver> {
    let device = adapter.device(address).ok()?;
    device.rssi().await.ok()??;
    let data = device.service_data().await.ok()??;
    parse_receiver_advertisement(address, data.get(&bluer::Uuid::from_u16(QUICK_SHARE_SERVICE))?)
}

/// Looks for receivers until told to stop, with one Bluetooth search held open.
/// It is only ever told, never aborted: a search cut off while starting stays on.
async fn scan(adapter: bluer::Adapter, out: UnboundedSender<Message>, stop: CancellationToken) {
    // Receivers are Bluetooth LE: a classic search only slows connecting.
    let filter = DiscoveryFilter { transport: DiscoveryTransport::Le, duplicate_data: true, ..Default::default() };
    while !stop.is_cancelled() {
        forget_receivers(&adapter).await;
        if let Err(e) = adapter.set_discovery_filter(filter.clone()).await {
            eprintln!("scan filter: {e}");
        }
        match adapter.discover_devices_with_changes().await {
            Ok(events) => look(&adapter, events, &out, &stop).await,
            Err(e) => eprintln!("scan: {e}"),
        }
        // It ended by itself (Bluetooth was reset, say): start again shortly.
        tokio::select! {
            _ = stop.cancelled() => {}
            _ = tokio::time::sleep(Duration::from_secs(3)) => {}
        }
    }
    // Connecting goes better once the search has really ended.
    for _ in 0..15 {
        if !matches!(adapter.is_discovering().await, Ok(true)) {
            return;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    eprintln!("a Bluetooth search is still running after ours stopped");
}

/// Reports each phone's newest advertisement: at once when it changes, and
/// regularly while it is still heard. Returning ends the search.
async fn look(adapter: &bluer::Adapter, events: impl Stream<Item = AdapterEvent>, out: &UnboundedSender<Message>, stop: &CancellationToken) {
    let mut events = std::pin::pin!(events);
    let mut sightings = Sightings::new();
    let mut tick = tokio::time::interval(Duration::from_secs(2));
    loop {
        tokio::select! {
            _ = stop.cancelled() => return,
            event = events.next() => match event {
                Some(AdapterEvent::DeviceAdded(address)) => {
                    if let Some(r) = receiver(adapter, address).await
                        && sightings.saw(r.endpoint_id, (r.address, r.psm), r.clone(), Instant::now())
                    {
                        let _ = out.send(Message::Found(vec![r]));
                    }
                }
                Some(_) => {}
                None => return,
            },
            _ = tick.tick() => {
                let _ = out.send(Message::Found(sightings.heard(Instant::now())));
            }
        }
    }
}

impl Bridge {
    fn visible(&self) -> bool {
        self.visible_until.is_some_and(|t| Instant::now() < t)
    }

    async fn probe(&mut self) {
        self.probed = Some(Instant::now());
        match adapter().await {
            Ok(a) => self.adapter = Some(a),
            Err(why) => {
                eprintln!("{why}");
                self.adapter = None;
            }
        }
        let off = self.adapter.is_none() && bluetooth_off().await;
        self.fix = Fix::wanted(off, wifi_off().await);
    }

    fn state(&mut self) {
        let reason = match (&self.adapter, &self.broken) {
            (None, _) => "Bluetooth is off".to_string(),
            (_, Some(why)) => why.clone(),
            _ => String::new(),
        };
        let event = Event::State {
            available: self.adapter.is_some(),
            reason,
            visibility: if self.visible() { "everyone" } else { "off" }.into(),
            radio: "off".into(),
            fix: self.fix.map(|f| f.label().to_string()).unwrap_or_default(),
        };
        if self.last_state.as_ref() != Some(&event) {
            emit(&event);
            self.last_state = Some(event);
        }
    }

    fn announce(r: &BleReceiver) {
        emit(&Event::Device { id: device_id(r), name: label(r), kind: "android".into() });
    }

    async fn command(&mut self, command: Command) {
        match command {
            Command::Discover { on } => {
                self.discovering = on;
                if on {
                    self.probe().await;
                    for (r, _) in self.devices.values() {
                        Self::announce(r);
                    }
                }
                emit(&Event::Looking { on });
            }
            Command::Visibility { value } => {
                self.broken = None;
                if value == "off" {
                    self.visible_until = None;
                    if let Some(receiver) = &mut self.receiver {
                        receiver.rqs.change_visibility(Visibility::Invisible);
                    }
                } else {
                    self.probe().await;
                    self.visible_until = Some(Instant::now() + VISIBLE_FOR);
                    if let Some(receiver) = &mut self.receiver {
                        receiver.rqs.change_visibility(Visibility::Visible);
                    }
                }
            }
            Command::Send { id, files, urls } => {
                if self.sends.contains_key(&id) {
                    return;
                }
                self.probe().await;
                if self.adapter.is_none() {
                    return emit(&Event::Failed { id, why: "Bluetooth is off".into() });
                }
                // The library only sends files: a link goes as a text file.
                let files = match self.prepare(files, urls) {
                    Ok(f) => f,
                    Err(why) => return emit(&Event::Failed { id, why }),
                };
                emit(&Event::Waiting { id: id.clone(), pin: String::new() });
                let now = Instant::now();
                self.sends.insert(id.clone(), Send { files, since: now, cancel: None, state: Sending::new(id, now) });
            }
            Command::Cancel { id } => {
                let ids: Vec<String> = id.map(|i| vec![i]).unwrap_or_else(|| self.sends.keys().cloned().collect());
                for id in ids {
                    match self.sends.get(&id).map(|s| s.cancel.clone()) {
                        Some(Some(cancel)) => cancel.cancel(),
                        Some(None) => {
                            self.sends.remove(&id);
                            emit(&Event::Cancelled { id });
                        }
                        None => {}
                    }
                }
            }
            Command::Accept { req } => match self.receives.accept(&req, Instant::now()) {
                Some(id) => {
                    self.tell(id, TransferAction::ConsentAccept);
                    emit(&Event::Receiving { req, p: -1 });
                }
                None => emit(&Event::Withdrawn { req }),
            },
            Command::Decline { req } => {
                if let Some(id) = self.receives.decline(&req) {
                    self.tell(id, TransferAction::ConsentDecline);
                }
            }
            Command::Hold { .. } => {}
            Command::Fix => {
                match self.fix.take() {
                    Some(Fix::Bluetooth) => power_on_bluetooth().await,
                    Some(Fix::Wifi) => run("nmcli", &["radio", "wifi", "on"]).await,
                    None => return,
                }
                self.probe().await;
            }
        }
    }

    fn prepare(&self, files: Vec<String>, urls: Vec<String>) -> Result<Vec<String>, String> {
        if !urls.is_empty() {
            let path = self.dir.with_file_name("outgoing").join("link.txt");
            std::fs::create_dir_all(path.parent().expect("it has a parent"))
                .and_then(|()| std::fs::write(&path, urls.join("\n")))
                .map_err(|e| e.to_string())?;
            return Ok(vec![path.display().to_string()]);
        }
        if files.is_empty() {
            return Err("nothing to send".into());
        }
        if files.iter().any(|f| !std::path::Path::new(f).is_file()) {
            return Err("folders can't be sent over Quick Share".into());
        }
        Ok(files)
    }

    fn tell(&self, id: String, action: TransferAction) {
        if let Some(receiver) = &self.receiver {
            let _ = receiver.rqs.message_sender.send(ChannelMessage { id, msg: LibMessage::Lib { action } });
        }
    }

    fn inbound(&mut self, message: ChannelMessage) {
        let LibMessage::Client(client) = message.msg else { return };
        if client.kind != TransferKind::Inbound {
            return;
        }
        let Some(state) = client.state else { return };
        if let Some(event) = self.receives.update(&message.id, &state, client.metadata.as_ref(), &self.dir, Instant::now()) {
            emit(&event);
        }
    }

    /// Stops looking and advertising. Waits for the scan to be gone: opening the
    /// link to a phone competes with it for the Bluetooth radio.
    async fn quiet(&mut self) {
        if let Some((stop, task)) = self.scan.take() {
            stop.cancel();
            // A stuck Bluetooth call mustn't stop the bridge; the task still ends.
            let _ = tokio::time::timeout(Duration::from_secs(10), task).await;
        }
        if let Some(stop) = self.wake.take() {
            stop.cancel();
        }
    }

    async fn start_sends(&mut self) {
        let Some(adapter) = self.adapter.clone() else { return };
        let ready: Vec<(String, BleReceiver)> = self
            .sends
            .iter()
            .filter(|(_, s)| s.cancel.is_none())
            .filter_map(|(id, _)| self.devices.get(id).map(|(r, _)| (id.clone(), r.clone())))
            .filter(|(_, r)| !self.spent.has(&(r.address, r.psm), Instant::now()))
            .collect();
        if !ready.is_empty() {
            self.quiet().await;
        }
        for (id, device) in ready {
            let Some(send) = self.sends.get_mut(&id) else { continue };
            self.spent.mark((device.address, device.psm), Instant::now());
            let cancel = CancellationToken::new();
            send.cancel = Some(cancel.clone());
            send.state = Sending::new(id.clone(), Instant::now());
            let (files, out, adapter) = (send.files.clone(), self.out.clone(), adapter.clone());
            tokio::spawn(async move {
                let (events, mut updates) = tokio::sync::broadcast::channel(256);
                let forward_to = out.clone();
                let target = id.clone();
                let forward = tokio::spawn(async move {
                    loop {
                        match updates.recv().await {
                            Ok(m) => {
                                let _ = forward_to.send(Message::Outbound(target.clone(), Box::new(m)));
                            }
                            Err(RecvError::Lagged(_)) => {}
                            Err(RecvError::Closed) => break,
                        }
                    }
                });
                let result = send_files_ble(&adapter, &device, files, "send".into(), events, cancel).await;
                // The sender is dropped now: drain what is left first.
                let _ = forward.await;
                let _ = out.send(Message::Sent(id, result.map_err(|e| e.to_string())));
            });
        }
    }

    async fn start_receiver(&mut self) {
        connectable().await;
        let _ = std::fs::create_dir_all(&self.dir);
        let mut rqs = RQS::new(Visibility::Visible, Some(self.port), Some(self.dir.clone()), Some(self.name.clone()));
        let mut messages = rqs.message_sender.subscribe();
        if let Err(e) = rqs.run().await {
            eprintln!("receiver: {e}");
            self.broken = Some(format!("can't receive: {e}"));
            self.visible_until = None;
            return;
        }
        let out = self.out.clone();
        let forward = tokio::spawn(async move {
            loop {
                match messages.recv().await {
                    Ok(m) => {
                        let _ = out.send(Message::Inbound(Box::new(m)));
                    }
                    // Progress is frequent; skip what we missed.
                    Err(RecvError::Lagged(_)) => {}
                    Err(RecvError::Closed) => break,
                }
            }
        });
        self.receiver = Some(Receiver { rqs, forward: forward.abort_handle() });
    }

    async fn stop_receiver(&mut self) {
        if let Some(mut receiver) = self.receiver.take() {
            receiver.forward.abort();
            for event in self.receives.drain("receiving stopped") {
                emit(&event);
            }
            if tokio::time::timeout(Duration::from_secs(10), receiver.rqs.stop()).await.is_err() {
                eprintln!("the receiver didn't stop in time");
            }
        }
    }

    async fn reconcile(&mut self) {
        let now = Instant::now();
        let lost_sends: Vec<String> = self
            .sends
            .iter()
            .filter(|(_, s)| s.cancel.is_none() && s.since.elapsed() > FIND_TIMEOUT)
            .map(|(id, _)| id.clone())
            .collect();
        for id in lost_sends {
            self.sends.remove(&id);
            emit(&Event::Failed { id, why: "not found: open Quick Share on the phone".into() });
        }
        for send in self.sends.values_mut() {
            if let (Some(cancel), Some(why)) = (&send.cancel, send.state.overdue(now))
                && !cancel.is_cancelled()
            {
                send.state.gave_up = Some(why);
                cancel.cancel();
            }
        }
        for (action, event) in self.receives.expire(now) {
            match action {
                Action::Decline(id) => self.tell(id, TransferAction::ConsentDecline),
                Action::Cancel(id) => self.tell(id, TransferAction::TransferCancel),
            }
            emit(&event);
        }

        // The receiver: while visible, and until what it started has ended.
        let wanted = self.visible() || self.receives.len() > 0;
        if wanted && self.receiver.is_none() && self.adapter.is_some() && self.broken.is_none() {
            self.start_receiver().await;
        } else if !wanted {
            self.stop_receiver().await;
        }

        self.start_sends().await;
        // Looking, but not while a transfer needs the Bluetooth link.
        let transferring = self.sends.values().any(|s| s.cancel.is_some());
        let looking = (self.discovering || self.sends.values().any(|s| s.cancel.is_none())) && !transferring;
        match (&self.adapter, looking) {
            (Some(adapter), true) => {
                if self.scan.is_none() {
                    let stop = CancellationToken::new();
                    let task = tokio::spawn(scan(adapter.clone(), self.out.clone(), stop.clone()));
                    self.scan = Some((stop, task));
                }
                if self.wake.is_none() {
                    // Tells nearby phones someone wants to share.
                    let stop = CancellationToken::new();
                    self.wake = Some(stop.clone());
                    tokio::spawn(async move {
                        match BleAdvertiser::new().await {
                            Ok(a) => {
                                if let Err(e) = a.run(stop).await {
                                    eprintln!("wake advert: {e}");
                                }
                            }
                            Err(e) => eprintln!("wake advert: {e}"),
                        }
                    });
                }
            }
            _ => self.quiet().await,
        }
        // Devices age only while we look.
        if looking {
            let lost: Vec<String> = self.devices.iter().filter(|(_, (_, seen))| seen.elapsed() > LOST_AFTER).map(|(id, _)| id.clone()).collect();
            for id in lost {
                self.devices.remove(&id);
                emit(&Event::Gone { id });
            }
        } else if !self.discovering && !transferring {
            for (id, _) in self.devices.drain() {
                emit(&Event::Gone { id });
            }
        }
        if self.probed.is_none_or(|t| t.elapsed() > Duration::from_secs(15)) && !transferring {
            self.probe().await;
        }
        self.state();
    }

    async fn run(mut self, mut messages: UnboundedReceiver<Message>) {
        let mut tick = tokio::time::interval(Duration::from_secs(1));
        loop {
            tokio::select! {
                message = messages.recv() => match message {
                    Some(Message::Command(c)) => self.command(c).await,
                    Some(Message::Found(found)) => for r in found {
                        let id = device_id(&r);
                        if !self.devices.contains_key(&id) {
                            Self::announce(&r);
                        }
                        self.devices.insert(id, (r, Instant::now()));
                    },
                    Some(Message::Inbound(m)) => self.inbound(*m),
                    Some(Message::Outbound(id, m)) => {
                        if let LibMessage::Client(c) = m.msg
                            && let (Some(state), Some(meta), Some(send)) = (c.state, c.metadata, self.sends.get_mut(&id))
                            && let Some(event) = send.state.update(&state, &meta, Instant::now())
                        {
                            // Where the time before a transfer goes (README.md).
                            if matches!(event, Event::Waiting { .. }) {
                                eprintln!("{id}: link to the phone ready after {:.1} s", send.since.elapsed().as_secs_f32());
                            }
                            emit(&event);
                        }
                    }
                    Some(Message::Sent(id, result)) => {
                        if let Some(send) = self.sends.remove(&id) {
                            emit(&send.state.end(result));
                        }
                        // Devices were not seen while the link was busy.
                        for (_, seen) in self.devices.values_mut() {
                            *seen = Instant::now();
                        }
                    }
                    Some(Message::Quit) | None => break,
                },
                _ = tick.tick() => {}
            }
            self.reconcile().await;
        }
        // Leaving: end transfers so a joined network is left and links come down.
        for send in self.sends.values() {
            if let Some(cancel) = &send.cancel {
                cancel.cancel();
            }
        }
        self.stop_receiver().await;
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
}

/// `--dir DIR [--name NAME] [--port N]`.
fn arguments() -> Result<(PathBuf, String, u32), String> {
    let mut args = std::env::args().skip(1);
    let (mut dir, mut name, mut port) = (None, None, 46257);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--dir" => dir = args.next().map(PathBuf::from),
            "--name" => name = args.next(),
            "--port" => port = args.next().and_then(|p| p.parse().ok()).ok_or("bad --port")?,
            other => return Err(format!("unknown argument {other}")),
        }
    }
    let name = name
        .or_else(|| std::fs::read_to_string("/etc/hostname").ok().map(|s| s.trim().to_string()).filter(|s| !s.is_empty()))
        .unwrap_or_else(|| "Linux".into());
    Ok((dir.ok_or("usage: coel-quickshare --dir DIR [--name NAME] [--port N]")?, name, port))
}

#[tokio::main]
async fn main() -> std::process::ExitCode {
    let (dir, name, port) = match arguments() {
        Ok(a) => a,
        Err(e) => {
            eprintln!("coel-quickshare: {e}");
            return std::process::ExitCode::FAILURE;
        }
    };
    // stdout is the protocol; the library's log goes to stderr (the journal).
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "info,mdns_sd=error,polling=error,neli=error".into()),
        )
        .with_writer(std::io::stderr)
        .with_ansi(false)
        .init();
    rqs_lib::set_device_name(&name);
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
    tokio::spawn(async move {
        let (Ok(mut term), Ok(mut int)) = (signal(SignalKind::terminate()), signal(SignalKind::interrupt())) else { return };
        tokio::select! {
            _ = term.recv() => {}
            _ = int.recv() => {}
        }
        let _ = quit.send(Message::Quit);
    });
    Bridge {
        name,
        port,
        dir,
        out,
        adapter: None,
        probed: None,
        discovering: false,
        visible_until: None,
        receiver: None,
        broken: None,
        fix: None,
        scan: None,
        wake: None,
        devices: HashMap::new(),
        sends: HashMap::new(),
        spent: Spent::new(),
        receives: Receives::default(),
        last_state: None,
    }
    .run(messages)
    .await;
    std::process::ExitCode::SUCCESS
}
