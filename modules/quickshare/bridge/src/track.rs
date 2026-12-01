//! What the library's state messages mean, and when a transfer has to be given
//! up. No I/O, so it can be tested.

use std::hash::Hash;
use std::collections::HashMap;
use std::path::Path;
use std::time::{Duration, Instant};

use rqs_lib::TransferState;
use rqs_lib::hdl::info::{TransferMetadata, TransferPayload};

use crate::protocol::{Event, File};

/// How long a prompt waits for the user.
pub const ASK_TIMEOUT: Duration = Duration::from_secs(60);
/// How long the phone has to accept what we offer.
pub const ACCEPT_TIMEOUT: Duration = Duration::from_secs(90);
/// A transfer that moves nothing for this long is dead (a phone that left keeps
/// the connection open for good).
pub const STALL: Duration = Duration::from_secs(90);
/// Once every byte is written, a Bluetooth link may take minutes to deliver it;
/// the library itself gives up before this.
pub const CONFIRM: Duration = Duration::from_secs(330);

fn percent(done: u64, total: u64) -> i64 {
    if total == 0 { -1 } else { (done.min(total) * 100 / total) as i64 }
}

// ---- sending ----

#[derive(Debug)]
pub struct Sending {
    pub id: String,
    changed: Instant,
    accepted: bool,
    bytes: u64,
    total: u64,
    shown: i64,
    pin_shown: bool,
    /// Why we cancelled it ourselves.
    pub gave_up: Option<&'static str>,
}

impl Sending {
    pub fn new(id: String, now: Instant) -> Self {
        Sending { id, changed: now, accepted: false, bytes: 0, total: 0, shown: -1, pin_shown: false, gave_up: None }
    }

    pub fn update(&mut self, state: &TransferState, meta: &TransferMetadata, now: Instant) -> Option<Event> {
        match state {
            TransferState::SentIntroduction if !self.pin_shown => {
                self.pin_shown = true;
                self.changed = now;
                Some(Event::Waiting { id: self.id.clone(), pin: meta.pin_code.clone().unwrap_or_default() })
            }
            TransferState::SendingFiles => {
                let first = !self.accepted;
                self.accepted = true;
                if first || meta.ack_bytes != self.bytes {
                    self.changed = now;
                }
                self.bytes = meta.ack_bytes;
                self.total = meta.total_bytes;
                let p = percent(self.bytes, self.total);
                (first || p != self.shown).then(|| {
                    self.shown = p;
                    Event::Progress { id: self.id.clone(), sent: self.bytes, total: self.total }
                })
            }
            _ => None,
        }
    }

    /// Why this send should be cancelled now.
    pub fn overdue(&self, now: Instant) -> Option<&'static str> {
        let idle = now.saturating_duration_since(self.changed);
        if !self.accepted {
            (idle > ACCEPT_TIMEOUT).then_some("no answer")
        } else if self.total > 0 && self.bytes >= self.total {
            (idle > CONFIRM).then_some("never confirmed")
        } else {
            (idle > STALL).then_some("stalled")
        }
    }

    /// The event for how the library ended it.
    pub fn end(&self, result: Result<TransferState, String>) -> Event {
        let id = self.id.clone();
        if let Some(why) = self.gave_up {
            return Event::Failed { id, why: why.into() };
        }
        match result {
            Ok(TransferState::Finished) => Event::Done { id },
            Ok(TransferState::Rejected) => Event::Declined { id },
            Ok(TransferState::Cancelled) => Event::Cancelled { id },
            Ok(_) => Event::Failed { id, why: "connection lost".into() },
            Err(why) => Event::Failed { id, why },
        }
    }
}

// ---- receiving ----

#[derive(Debug)]
struct Receive {
    req: String,
    since: Instant,
    accepted: bool,
    changed: Instant,
    bytes: u64,
    shown: i64,
}

/// What to tell the library.
#[derive(Debug, PartialEq)]
pub enum Action {
    Decline(String),
    Cancel(String),
}

#[derive(Debug, Default)]
pub struct Receives {
    /// By the library's transfer id, which it reuses across restarts.
    open: HashMap<String, Receive>,
    serial: u64,
}

impl Receives {
    pub fn len(&self) -> usize {
        self.open.len()
    }

    fn id_of(&self, req: &str) -> Option<String> {
        self.open.iter().find(|(_, r)| r.req == req).map(|(id, _)| id.clone())
    }

    /// The user's yes: the library id to accept.
    pub fn accept(&mut self, req: &str, now: Instant) -> Option<String> {
        let id = self.id_of(req)?;
        let r = self.open.get_mut(&id)?;
        if r.accepted {
            return None;
        }
        r.accepted = true;
        r.changed = now;
        Some(id)
    }

    pub fn decline(&mut self, req: &str) -> Option<String> {
        let id = self.id_of(req)?;
        self.open.remove(&id);
        Some(id)
    }

    pub fn update(&mut self, id: &str, state: &TransferState, meta: Option<&TransferMetadata>, dir: &Path, now: Instant) -> Option<Event> {
        match state {
            TransferState::WaitingForUserConsent => {
                let meta = meta?;
                if self.open.contains_key(id) {
                    return None;
                }
                self.serial += 1;
                let req = format!("{}-{id}", self.serial);
                self.open.insert(id.into(), Receive { req: req.clone(), since: now, accepted: false, changed: now, bytes: 0, shown: -2 });
                let (mut files, mut urls) = (Vec::new(), Vec::new());
                match &meta.payload {
                    Some(TransferPayload::Files(names)) => {
                        let one = names.len() == 1;
                        files = names.iter().map(|n| File { name: n.clone(), size: if one { meta.total_bytes } else { 0 } }).collect();
                    }
                    Some(TransferPayload::Url(u)) => urls.push(u.clone()),
                    Some(TransferPayload::Wifi { ssid, .. }) => urls.push(format!("Wi-Fi network {ssid}")),
                    // Text isn't shown until it is accepted.
                    _ => urls.push(meta.payload_preview.clone().unwrap_or_else(|| "text".into())),
                }
                Some(Event::Incoming {
                    req,
                    from: meta.source.as_ref().map(|s| s.name.clone()).unwrap_or_else(|| "a nearby device".into()),
                    model: String::new(),
                    files,
                    bytes: meta.total_bytes,
                    urls,
                    pin: meta.pin_code.clone().unwrap_or_default(),
                    timeout: ASK_TIMEOUT.as_secs(),
                })
            }
            TransferState::ReceivingFiles => {
                let (r, meta) = (self.open.get_mut(id)?, meta?);
                if !r.accepted {
                    return None;
                }
                if meta.ack_bytes != r.bytes {
                    r.bytes = meta.ack_bytes;
                    r.changed = now;
                }
                let p = percent(meta.ack_bytes, meta.total_bytes);
                (p != r.shown).then(|| {
                    r.shown = p;
                    Event::Receiving { req: r.req.clone(), p }
                })
            }
            TransferState::Finished => {
                let r = self.open.remove(id)?;
                // Nothing the user didn't accept is handed on.
                if !r.accepted {
                    return Some(Event::Withdrawn { req: r.req });
                }
                let (mut paths, mut urls, mut text) = (Vec::new(), Vec::new(), String::new());
                match meta.and_then(|m| m.payload.as_ref()) {
                    Some(TransferPayload::Files(names)) => {
                        paths = names.iter().map(|n| dir.join(n).display().to_string()).collect();
                    }
                    Some(TransferPayload::Url(u)) => urls.push(u.clone()),
                    Some(TransferPayload::Text(t)) => text = t.clone(),
                    _ => return Some(Event::ReceiveFailed { req: r.req, why: "not a file, link or text".into() }),
                }
                Some(Event::Received { req: r.req, paths, urls, text })
            }
            TransferState::Rejected | TransferState::Cancelled | TransferState::Disconnected => {
                let r = self.open.remove(id)?;
                Some(if r.accepted {
                    Event::ReceiveFailed { req: r.req, why: if *state == TransferState::Cancelled { "cancelled" } else { "connection lost" }.into() }
                } else {
                    Event::Withdrawn { req: r.req }
                })
            }
            _ => None,
        }
    }

    /// Unanswered prompts and dead uploads.
    pub fn expire(&mut self, now: Instant) -> Vec<(Action, Event)> {
        let due: Vec<String> = self
            .open
            .iter()
            .filter(|(_, r)| {
                if r.accepted {
                    now.saturating_duration_since(r.changed) > STALL
                } else {
                    now.saturating_duration_since(r.since) > ASK_TIMEOUT
                }
            })
            .map(|(id, _)| id.clone())
            .collect();
        due.into_iter()
            .filter_map(|id| {
                let r = self.open.remove(&id)?;
                Some(if r.accepted {
                    (Action::Cancel(id), Event::ReceiveFailed { req: r.req, why: "stalled".into() })
                } else {
                    (Action::Decline(id), Event::Withdrawn { req: r.req })
                })
            })
            .collect()
    }

    /// Everything ends: the receiver is going away.
    pub fn drain(&mut self, why: &str) -> Vec<Event> {
        self.open
            .drain()
            .map(|(_, r)| {
                if r.accepted {
                    Event::ReceiveFailed { req: r.req, why: why.into() }
                } else {
                    Event::Withdrawn { req: r.req }
                }
            })
            .collect()
    }
}

/// Addresses (with their channel) already tried. A phone's answers once: later
/// connects to it time out until it advertises another. Forgotten after a
/// while, in case one that was never reached stays in use.
pub struct Spent<K>(Vec<(K, Instant)>);

impl<K: PartialEq> Spent<K> {
    const FOR: Duration = Duration::from_secs(60);

    pub fn new() -> Self {
        Spent(Vec::new())
    }

    pub fn mark(&mut self, key: K, now: Instant) {
        self.0.retain(|(k, at)| *k != key && now.duration_since(*at) < Self::FOR);
        self.0.push((key, now));
    }

    pub fn has(&self, key: &K, now: Instant) -> bool {
        self.0.iter().any(|(k, at)| k == key && now.duration_since(*at) < Self::FOR)
    }
}

/// The newest advertisement of each phone in a search. A phone's old address can
/// stay cached, so what was heard last wins, not what is strongest.
pub struct Sightings<I, K, V>(HashMap<I, (K, V, Instant)>);

impl<I: Eq + Hash, K: PartialEq, V: Clone> Sightings<I, K, V> {
    /// Unheard for this long is no longer reported.
    const FOR: Duration = Duration::from_secs(15);

    pub fn new() -> Self {
        Sightings(HashMap::new())
    }

    /// Whether this is news: a new phone, or a new address or channel for it.
    pub fn saw(&mut self, id: I, key: K, value: V, now: Instant) -> bool {
        let news = match self.0.get(&id) {
            Some((old, _, at)) => *old != key || now.duration_since(*at) >= Self::FOR,
            None => true,
        };
        self.0.insert(id, (key, value, now));
        news
    }

    pub fn heard(&self, now: Instant) -> Vec<V> {
        self.0.values().filter(|(_, _, at)| now.duration_since(*at) < Self::FOR).map(|(_, v, _)| v.clone()).collect()
    }
}

/// What Quick Share lacks that can be switched on.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Fix {
    Bluetooth,
    /// Sends still work over Bluetooth, but the faster direct link needs it.
    Wifi,
}

impl Fix {
    /// Bluetooth first: nothing works without it.
    pub fn wanted(bluetooth_off: bool, wifi_off: bool) -> Option<Fix> {
        if bluetooth_off { Some(Fix::Bluetooth) } else if wifi_off { Some(Fix::Wifi) } else { None }
    }

    pub fn label(self) -> &'static str {
        match self {
            Fix::Bluetooth => "turn on Bluetooth",
            Fix::Wifi => "turn on Wi-Fi",
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bluetooth_is_offered_before_wifi() {
        assert_eq!(Fix::wanted(true, true), Some(Fix::Bluetooth));
        assert_eq!(Fix::wanted(false, true), Some(Fix::Wifi));
        assert_eq!(Fix::wanted(false, false), None);
    }

    #[test]
    fn the_newest_advertisement_of_a_phone_wins() {
        let (t, mut seen) = (Instant::now(), Sightings::new());
        assert!(seen.saw("phone", 1, "old", t));
        assert!(!seen.saw("phone", 1, "old", t));
        assert!(seen.saw("phone", 2, "new", t + Duration::from_secs(1)));
        assert_eq!(seen.heard(t + Duration::from_secs(2)), ["new"]);
        // Silence drops it, and hearing it again is news.
        assert!(seen.heard(t + Duration::from_secs(16)).is_empty());
        assert!(seen.saw("phone", 2, "new", t + Duration::from_secs(20)));
    }

    #[test]
    fn a_tried_address_is_left_alone_for_a_while() {
        let (t, mut spent) = (Instant::now(), Spent::new());
        spent.mark(("a", 1), t);
        assert!(spent.has(&("a", 1), t + Duration::from_secs(59)));
        // The same phone's next channel is another matter.
        assert!(!spent.has(&("a", 2), t));
        assert!(!spent.has(&("a", 1), t + Duration::from_secs(60)));
    }
    use rqs_lib::hdl::info::TransferPayloadKind;

    fn meta(payload: TransferPayload, ack: u64, total: u64) -> TransferMetadata {
        TransferMetadata {
            id: String::new(),
            source: None,
            pin_code: Some("1234".into()),
            payload_kind: TransferPayloadKind::Files,
            payload_preview: None,
            payload: Some(payload),
            total_bytes: total,
            ack_bytes: ack,
        }
    }
    fn files(ack: u64) -> TransferMetadata {
        meta(TransferPayload::Files(vec!["a.jpg".into()]), ack, 100)
    }
    const S: fn(u64) -> Duration = Duration::from_secs;

    #[test]
    fn a_send_shows_the_pin_then_progress_then_its_end() {
        let t = Instant::now();
        let mut s = Sending::new("d".into(), t);
        assert_eq!(s.update(&TransferState::SentIntroduction, &files(0), t), Some(Event::Waiting { id: "d".into(), pin: "1234".into() }));
        assert!(s.update(&TransferState::SentIntroduction, &files(0), t).is_none());
        assert!(s.update(&TransferState::SendingFiles, &files(0), t).is_some());
        assert!(s.update(&TransferState::SendingFiles, &files(0), t).is_none());
        assert_eq!(s.update(&TransferState::SendingFiles, &files(50), t), Some(Event::Progress { id: "d".into(), sent: 50, total: 100 }));
        assert_eq!(s.end(Ok(TransferState::Finished)), Event::Done { id: "d".into() });
        assert_eq!(s.end(Ok(TransferState::Disconnected)), Event::Failed { id: "d".into(), why: "connection lost".into() });
    }

    #[test]
    fn a_silent_or_stuck_send_is_given_up() {
        let t = Instant::now();
        let mut s = Sending::new("d".into(), t);
        assert_eq!(s.overdue(t + ACCEPT_TIMEOUT), None);
        assert_eq!(s.overdue(t + ACCEPT_TIMEOUT + S(1)), Some("no answer"));
        s.update(&TransferState::SendingFiles, &files(40), t);
        // The same bytes again don't count as movement.
        s.update(&TransferState::SendingFiles, &files(40), t + S(80));
        assert_eq!(s.overdue(t + S(91)), Some("stalled"));
        s.update(&TransferState::SendingFiles, &files(100), t + S(100));
        assert_eq!(s.overdue(t + S(200)), None);
        assert_eq!(s.overdue(t + S(100) + CONFIRM + S(1)), Some("never confirmed"));
        s.gave_up = Some("stalled");
        assert_eq!(s.end(Ok(TransferState::Cancelled)), Event::Failed { id: "d".into(), why: "stalled".into() });
    }

    #[test]
    fn a_received_file_needs_an_accept() {
        let (t, dir) = (Instant::now(), Path::new("/in"));
        let mut r = Receives::default();
        let ev = r.update("ble-1", &TransferState::WaitingForUserConsent, Some(&files(0)), dir, t);
        let Some(Event::Incoming { req, pin, bytes, .. }) = ev else { panic!("{ev:?}") };
        assert_eq!((pin.as_str(), bytes), ("1234", 100));
        assert!(r.update("ble-1", &TransferState::WaitingForUserConsent, Some(&files(0)), dir, t).is_none());
        // Finished without an accept hands nothing on.
        let mut sneaky = Receives::default();
        sneaky.update("x", &TransferState::WaitingForUserConsent, Some(&files(0)), dir, t);
        assert!(matches!(sneaky.update("x", &TransferState::Finished, Some(&files(100)), dir, t), Some(Event::Withdrawn { .. })));

        assert_eq!(r.accept(&req, t).as_deref(), Some("ble-1"));
        assert_eq!(r.accept(&req, t), None);
        assert_eq!(r.update("ble-1", &TransferState::ReceivingFiles, Some(&files(25)), dir, t), Some(Event::Receiving { req: req.clone(), p: 25 }));
        assert_eq!(
            r.update("ble-1", &TransferState::Finished, Some(&files(100)), dir, t),
            Some(Event::Received { req, paths: vec!["/in/a.jpg".into()], urls: vec![], text: String::new() })
        );
        assert_eq!(r.len(), 0);
    }

    #[test]
    fn prompts_expire_and_dead_uploads_are_cancelled() {
        let (t, dir) = (Instant::now(), Path::new("/in"));
        let mut r = Receives::default();
        r.update("a", &TransferState::WaitingForUserConsent, Some(&files(0)), dir, t);
        assert!(r.expire(t + ASK_TIMEOUT).is_empty());
        assert!(matches!(&r.expire(t + ASK_TIMEOUT + S(1))[..], [(Action::Decline(id), Event::Withdrawn { .. })] if id == "a"));

        let Some(Event::Incoming { req, .. }) = r.update("a", &TransferState::WaitingForUserConsent, Some(&files(0)), dir, t) else { panic!() };
        r.accept(&req, t);
        r.update("a", &TransferState::ReceivingFiles, Some(&files(10)), dir, t + S(60));
        assert!(r.expire(t + S(140)).is_empty());
        assert!(matches!(&r.expire(t + S(151))[..], [(Action::Cancel(_), Event::ReceiveFailed { why, .. })] if why == "stalled"));
    }

    #[test]
    fn a_second_request_with_a_reused_id_gets_a_new_name() {
        let (t, dir) = (Instant::now(), Path::new("/in"));
        let mut r = Receives::default();
        let name = |e: Option<Event>| match e { Some(Event::Incoming { req, .. }) => req, other => panic!("{other:?}") };
        let first = name(r.update("ble-1", &TransferState::WaitingForUserConsent, Some(&files(0)), dir, t));
        r.update("ble-1", &TransferState::Disconnected, None, dir, t);
        assert_ne!(first, name(r.update("ble-1", &TransferState::WaitingForUserConsent, Some(&files(0)), dir, t)));
    }
}
