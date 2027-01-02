//! Keeps a few secrets encrypted with the TPM and gives them out one bundle at a time, each time after a polkit prompt.
//!
//! `get` and friends (the user) -> socket -> `daemon` (root) -> polkit prompt
//!
//! Which bundles exist comes from the command line, so from the Nix module. A `totp` item never leaves the service: it
//! answers with the current sign-in code.

mod client;
mod daemon;
mod totp;

use std::process::exit;

use coel_guard::{SYSTEMD_CREDS, flag, store::Store};

const SOCKET: &str = "/run/coel-secrets.sock";
const STORE: &str = "/var/lib/coel-secrets";

const USAGE: &str = "usage: coel-secrets <command>
  list                     what is stored, without a prompt
  get <bundle>             print a bundle as name=value lines, after your approval
  set <bundle> <name>      store a value, typed or from stdin, after your approval
  forget <bundle> <name>   delete a value, after your approval
  daemon                   the service

exit codes: 1 failed, 2 wrong usage, 3 nothing stored, 4 not approved";

fn main() {
    coel_guard::harden();
    let args: Vec<String> = std::env::args().skip(1).collect();
    let socket = flag(&args, "--socket", SOCKET);
    let words: Vec<&str> = args.iter().map(String::as_str).take_while(|a| !a.starts_with("--")).collect();
    let code = match words[..] {
        ["daemon"] => {
            let items: Result<_, String> =
                args.windows(2).filter(|w| w[0] == "--item").map(|w| daemon::Item::parse(&w[1])).collect();
            let result = items.and_then(|items| {
                daemon::run(daemon::Config {
                    store: Store {
                        dir: flag(&args, "--store", STORE),
                        systemd_creds: flag(&args, "--systemd-creds", SYSTEMD_CREDS),
                        prefix: "coel-secret-",
                    },
                    pkcheck: flag(&args, "--pkcheck", "pkcheck"),
                    socket,
                    items,
                })
            });
            result.map_or_else(
                |e| {
                    eprintln!("{e}");
                    1
                },
                |()| 0,
            )
        }
        ["list"] => client::run(&socket, "list", None),
        ["get", bundle] => client::run(&socket, &format!("get {bundle}"), None),
        ["forget", bundle, name] => client::run(&socket, &format!("forget {bundle} {name}"), None),
        ["set", bundle, name] => client::run(&socket, &format!("set {bundle} {name}"), Some(name)),
        _ => {
            eprintln!("{USAGE}");
            2
        }
    };
    exit(code);
}
