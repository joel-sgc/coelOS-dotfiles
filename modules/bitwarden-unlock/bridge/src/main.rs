//! Gives the Bitwarden browser extension its vault key after a fingerprint, in place of the desktop app.
//!
//! extension -> `proxy` (started by the browser, only relays) -> `daemon` (root) -> polkit prompt
//!
//! The key is stored encrypted with the TPM and decrypted once per approved unlock, never before the approval.
//! The protocol itself is bwphone's `bwphone-ipc`.

mod daemon;
mod proxy;
mod setup;
mod store;

use std::{io::Read, path::PathBuf, process::exit};

use zeroize::Zeroizing;

pub const SOCKET: &str = "/run/coel-bitwarden-unlock.sock";
const STORE: &str = "/var/lib/coel-bitwarden-unlock";
/// Full paths: both get the vault key, and sudo keeps the user's PATH here, so a name could be answered by any program.
const SYSTEMD_CREDS: &str = "/run/current-system/sw/bin/systemd-creds";
const SUDO: &str = "/run/wrappers/bin/sudo";

const USAGE: &str = "usage: coel-bitwarden-unlock <command>
  setup [user id]    store your account's vault key: asks for the master password, then for sudo
  enroll <user id>   store a vault key, read as base64 from stdin (root)
  forget <user id>   delete a stored key (root)
  list               user ids with a stored key (root)
  daemon             the service
  proxy              the browser's side of it";

/// `--name value` from the command line, or the default.
fn flag(args: &[String], name: &str, default: &str) -> PathBuf {
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).map_or(default, String::as_str).into()
}

fn run(args: &[String]) -> Result<(), String> {
    let store = store::Store {
        dir: flag(args, "--store", STORE),
        systemd_creds: flag(args, "--systemd-creds", SYSTEMD_CREDS),
    };
    let user = || args.get(1).ok_or(USAGE.to_string());
    match args.first().map(String::as_str) {
        Some("daemon") => daemon::run(daemon::Config {
            store,
            pkcheck: flag(args, "--pkcheck", "pkcheck"),
            socket: flag(args, "--socket", SOCKET),
        }),
        Some("setup") => setup::run(
            args.get(1).filter(|a| !a.starts_with("--")).map(String::as_str),
            args.iter().any(|a| a == "--data").then(|| flag(args, "--data", "")),
            &flag(args, "--sudo", SUDO),
        ),
        Some("enroll") => {
            let mut text = Zeroizing::new(String::with_capacity(4096));
            std::io::stdin().take(4096).read_to_string(&mut text).map_err(|e| e.to_string())?;
            store.enroll(user()?, &text)
        }
        Some("forget") => store.forget(user()?),
        Some("list") => {
            store.list()?.iter().for_each(|u| println!("{u}"));
            Ok(())
        }
        Some("help" | "--help" | "-h") => {
            println!("{USAGE}");
            Ok(())
        }
        // A browser manifest cannot carry arguments: the browser passes its own (manifest path, extension id).
        Some("proxy") => proxy::run(),
        Some(a) if a.ends_with(".json") || a.starts_with("chrome-extension://") => proxy::run(),
        _ => Err(USAGE.into()),
    }
}

fn main() {
    // SAFETY: plain settings for this process. No core dumps, and no reading our memory for the user's other programs.
    unsafe {
        libc::setrlimit(libc::RLIMIT_CORE, &libc::rlimit { rlim_cur: 0, rlim_max: 0 });
        libc::prctl(libc::PR_SET_DUMPABLE, 0);
    }
    if let Err(e) = run(&std::env::args().skip(1).collect::<Vec<_>>()) {
        eprintln!("{e}");
        exit(1);
    }
}
