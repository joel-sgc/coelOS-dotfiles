//! The backend protocol of coel-share: one JSON object per line, commands on
//! stdin and events on stdout. Any share network's backend speaks it; the hub
//! (modules/share/coel_shared.py) is the only client.

use serde::{Deserialize, Serialize};

#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Command {
    /// Start or stop looking for devices. The radio lingers after "off".
    Discover { on: bool },
    /// Whether others can see us and offer files: "off" or "everyone".
    Visibility { value: String },
    /// Send files, or links, to a device from a `device` event.
    Send {
        id: String,
        #[serde(default)]
        files: Vec<String>,
        #[serde(default)]
        urls: Vec<String>,
    },
    /// Stop one send, or all of them.
    Cancel {
        #[serde(default)]
        id: Option<String>,
    },
    Accept { req: String },
    Decline { req: String },
    /// Another network's transfer has the Wi-Fi card: keep off it.
    Hold { on: bool },
    /// Do what `state.fix` offers: move to an access point on a usable channel.
    Fix,
}

#[derive(Debug, Serialize)]
pub struct File {
    pub name: String,
    pub size: u64,
}

#[derive(Debug, Serialize)]
#[serde(tag = "ev", rename_all = "snake_case")]
pub enum Event {
    /// Whether this network can be used now (`reason` says why not), the
    /// visibility in force, and the radio: "off", "starting", "up", "stopping".
    State {
        available: bool,
        reason: String,
        visibility: String,
        radio: String,
        /// Something the user can ask for (`fix`) that would help, as a button
        /// label; empty when there is nothing.
        fix: String,
    },
    Looking { on: bool },
    Device { id: String, name: String, kind: String },
    Gone { id: String },
    Waiting { id: String },
    Progress { id: String, sent: u64, total: u64 },
    Done { id: String },
    Declined { id: String },
    Failed { id: String, why: String },
    Cancelled { id: String },
    Incoming {
        req: String,
        from: String,
        model: String,
        files: Vec<File>,
        urls: Vec<String>,
        timeout: u64,
    },
    Withdrawn { req: String },
    Receiving { req: String },
    Received {
        req: String,
        paths: Vec<String>,
        urls: Vec<String>,
    },
    ReceiveFailed { req: String, why: String },
}

pub fn emit(event: &Event) {
    use std::io::Write;
    let line = serde_json::to_string(event).expect("events serialise");
    let mut out = std::io::stdout().lock();
    // A closed pipe means the hub is gone; stdin's end shuts us down.
    let _ = writeln!(out, "{line}");
    let _ = out.flush();
}
