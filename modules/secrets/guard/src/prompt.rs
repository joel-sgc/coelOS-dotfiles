//! The polkit prompt: fingerprint or login password, shown by the shell (home/quickshell/Polkit.qml).

use std::{
    path::Path,
    process::{Command, Stdio},
    sync::atomic::{AtomicBool, Ordering::SeqCst},
    thread,
    time::{Duration, Instant},
};

const TIMEOUT: Duration = Duration::from_secs(120);

/// One prompt on screen at a time; a request during one is refused.
static PROMPTING: AtomicBool = AtomicBool::new(false);

pub struct Prompt(());

impl Prompt {
    pub fn start() -> Option<Self> {
        (!PROMPTING.swap(true, SeqCst)).then_some(Self(()))
    }

    /// `closed` turns true when nobody waits for the answer any more. Killing pkcheck takes the prompt down.
    pub fn approved(&self, pkcheck: &Path, subject: &str, action: &str, closed: &AtomicBool) -> bool {
        let child = Command::new(pkcheck)
            .args(["--action-id", action, "--process", subject, "--allow-user-interaction"])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .spawn();
        let mut child = match child {
            Ok(c) => c,
            Err(e) => {
                eprintln!("pkcheck: {e}");
                return false;
            }
        };
        let start = Instant::now();
        loop {
            match child.try_wait() {
                Ok(Some(status)) => {
                    let ok = status.success() && !closed.load(SeqCst);
                    eprintln!("{action}: {}", if ok { "approved" } else { "refused" });
                    return ok;
                }
                Ok(None) if !closed.load(SeqCst) && start.elapsed() < TIMEOUT => thread::sleep(Duration::from_millis(50)),
                _ => {
                    let _ = child.kill();
                    let _ = child.wait();
                    eprintln!("{action}: abandoned");
                    return false;
                }
            }
        }
    }
}

impl Drop for Prompt {
    fn drop(&mut self) {
        PROMPTING.store(false, SeqCst);
    }
}
