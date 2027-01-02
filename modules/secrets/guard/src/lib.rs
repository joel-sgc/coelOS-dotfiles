//! What the root services that give out secrets have in common (modules/secrets, modules/bitwarden-unlock):
//! encrypted files, the polkit prompt, a socket for one user, a password question on the terminal.

pub mod prompt;
pub mod socket;
pub mod store;
pub mod terminal;

use std::path::PathBuf;

/// A full path: it gets the secret, and sudo keeps the user's PATH here, so a name could be answered by any program.
pub const SYSTEMD_CREDS: &str = "/run/current-system/sw/bin/systemd-creds";

/// First thing in every `main`: no core dumps, and no reading our memory for the user's other programs.
pub fn harden() {
    // SAFETY: plain settings for this process.
    unsafe {
        libc::setrlimit(libc::RLIMIT_CORE, &libc::rlimit { rlim_cur: 0, rlim_max: 0 });
        libc::prctl(libc::PR_SET_DUMPABLE, 0);
    }
}

/// `--name value` from the command line, or the default.
pub fn flag(args: &[String], name: &str, default: &str) -> PathBuf {
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).map_or(default, String::as_str).into()
}
