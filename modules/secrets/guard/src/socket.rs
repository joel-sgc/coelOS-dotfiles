//! A Unix socket that serves one user: whoever owns the socket file.

use std::{
    io, mem,
    os::{
        fd::{AsRawFd, FromRawFd},
        unix::{
            fs::MetadataExt,
            net::{UnixListener, UnixStream},
        },
    },
    path::Path,
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering::SeqCst},
    },
    thread,
    time::Duration,
};

const MAX_CONNECTIONS: usize = 16;
static CONNECTIONS: AtomicUsize = AtomicUsize::new(0);

struct Connected;
impl Drop for Connected {
    fn drop(&mut self) {
        CONNECTIONS.fetch_sub(1, SeqCst);
    }
}

/// The socket from systemd, or our own when started by hand (the tests).
fn listener(path: &Path) -> Result<UnixListener, String> {
    if std::env::var("LISTEN_PID").is_ok_and(|p| p == std::process::id().to_string()) {
        // SAFETY: systemd passes the unit's one socket as fd 3 and nothing else here owns it.
        return Ok(unsafe { UnixListener::from_raw_fd(3) });
    }
    UnixListener::bind(path).map_err(|e| format!("{}: {e}", path.display()))
}

/// Runs `handle(connection, polkit subject)` on a thread per connection.
pub fn serve(path: &Path, handle: impl Fn(&UnixStream, &str) -> io::Result<()> + Send + Sync + 'static) -> Result<(), String> {
    let listener = listener(path)?;
    let owner = std::fs::metadata(path).map_err(|e| format!("{}: {e}", path.display()))?.uid();
    let handle = Arc::new(handle);
    for stream in listener.incoming() {
        let stream = match stream {
            Ok(s) => s,
            Err(e) => {
                eprintln!("accept: {e}");
                thread::sleep(Duration::from_millis(200));
                continue;
            }
        };
        let connected = Connected;
        if CONNECTIONS.fetch_add(1, SeqCst) >= MAX_CONNECTIONS {
            continue;
        }
        let handle = handle.clone();
        thread::spawn(move || {
            let _connected = connected;
            if let Err(e) = subject(&stream, owner).and_then(|s| handle(&stream, &s)) {
                eprintln!("connection ended: {e}");
            }
        });
    }
    Ok(())
}

/// The connected process as polkit's `pid,start time,uid`, if it belongs to the socket's owner.
fn subject(stream: &UnixStream, owner: u32) -> io::Result<String> {
    // SAFETY: plain struct of integers, filled in by the kernel; `len` is its size.
    let cred = unsafe {
        let mut cred: libc::ucred = mem::zeroed();
        let mut len = mem::size_of::<libc::ucred>() as libc::socklen_t;
        if libc::getsockopt(stream.as_raw_fd(), libc::SOL_SOCKET, libc::SO_PEERCRED, (&raw mut cred).cast(), &mut len) != 0 {
            return Err(io::Error::last_os_error());
        }
        cred
    };
    if cred.uid != owner {
        return Err(io::Error::other(format!("refused uid {}", cred.uid)));
    }
    let stat = std::fs::read_to_string(format!("/proc/{}/stat", cred.pid))?;
    // Field 22; the name in field 2 may contain spaces and brackets.
    let start = stat.rsplit_once(')').and_then(|(_, rest)| rest.split_whitespace().nth(19));
    let start = start.ok_or_else(|| io::Error::other("unreadable /proc stat"))?;
    Ok(format!("{},{start},{}", cred.pid, cred.uid))
}
