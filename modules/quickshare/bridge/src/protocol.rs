//! The backend protocol of coel-share (modules/share/README.md): one JSON object
//! per line, commands on stdin and events on stdout.

use serde::{Deserialize, Serialize};

#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Command {
    Discover { on: bool },
    /// "off" or "everyone".
    Visibility { value: String },
    Send {
        id: String,
        #[serde(default)]
        files: Vec<String>,
        #[serde(default)]
        urls: Vec<String>,
    },
    Cancel {
        #[serde(default)]
        id: Option<String>,
    },
    Accept { req: String },
    Decline { req: String },
    /// Another backend needs the Wi-Fi card. Quick Share only uses it during
    /// transfers, which the hub arbitrates itself, so there is nothing to do.
    Hold {
        #[allow(dead_code)]
        on: bool,
    },
    /// Do what `state.fix` offers. Only ever on the user's request.
    Fix,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct File {
    pub name: String,
    pub size: u64,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "ev", rename_all = "snake_case")]
pub enum Event {
    /// `fix`: a button label when something can be switched on, else empty.
    State { available: bool, reason: String, visibility: String, radio: String, fix: String },
    Looking { on: bool },
    Device { id: String, name: String, kind: String },
    Gone { id: String },
    /// `pin`: to compare with the one on the phone while it decides.
    Waiting { id: String, pin: String },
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
        /// All files together; the sizes of single files aren't offered.
        bytes: u64,
        urls: Vec<String>,
        pin: String,
        timeout: u64,
    },
    Withdrawn { req: String },
    Receiving { req: String, p: i64 },
    Received { req: String, paths: Vec<String>, urls: Vec<String>, text: String },
    ReceiveFailed { req: String, why: String },
}

pub fn emit(event: &Event) {
    use std::io::Write;
    let line = serde_json::to_string(event).expect("events serialise");
    let mut out = std::io::stdout().lock();
    let _ = writeln!(out, "{line}");
    let _ = out.flush();
}
