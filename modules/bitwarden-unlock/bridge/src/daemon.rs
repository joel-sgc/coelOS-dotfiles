//! The service. One connection per browser pipe, all of them from the one user who owns the socket.

use std::{
    io::{self, Read, Write},
    mem,
    os::{
        fd::{AsRawFd, FromRawFd},
        unix::{
            fs::MetadataExt,
            net::{UnixListener, UnixStream},
        },
    },
    path::PathBuf,
    process::{Command, Stdio},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicUsize, Ordering::SeqCst},
    },
    thread,
    time::{Duration, Instant},
};

use bwphone_ipc::{
    envelope::Us,
    peer::{Event, Peer},
    rpc::{CallId, Request, Response, Status},
};

use crate::store::Store;

const ACTION_UNLOCK: &str = "org.coelos.bitwarden-unlock.unlock";
const ACTION_VERIFY: &str = "org.coelos.bitwarden-unlock.verify";
const MAX_FRAME: usize = 1024 * 1024;
const MAX_CONNECTIONS: usize = 16;
const PROMPT_TIMEOUT: Duration = Duration::from_secs(120);

pub struct Config {
    pub store: Store,
    pub pkcheck: PathBuf,
    pub socket: PathBuf,
}

/// One prompt on screen at a time; a request during one is refused.
static PROMPTING: AtomicBool = AtomicBool::new(false);
static CONNECTIONS: AtomicUsize = AtomicUsize::new(0);

struct Prompt;
impl Prompt {
    fn start() -> Option<Self> {
        (!PROMPTING.swap(true, SeqCst)).then_some(Self)
    }
}
impl Drop for Prompt {
    fn drop(&mut self) {
        PROMPTING.store(false, SeqCst);
    }
}

struct Connected;
impl Drop for Connected {
    fn drop(&mut self) {
        CONNECTIONS.fetch_sub(1, SeqCst);
    }
}

/// The socket from systemd, or our own when started by hand (the tests).
fn listener(cfg: &Config) -> Result<UnixListener, String> {
    if std::env::var("LISTEN_PID").is_ok_and(|p| p == std::process::id().to_string()) {
        // SAFETY: systemd passes the unit's one socket as fd 3 and nothing else here owns it.
        return Ok(unsafe { UnixListener::from_raw_fd(3) });
    }
    UnixListener::bind(&cfg.socket).map_err(|e| format!("{}: {e}", cfg.socket.display()))
}

pub fn run(cfg: Config) -> Result<(), String> {
    let listener = listener(&cfg)?;
    let owner = std::fs::metadata(&cfg.socket).map_err(|e| format!("{}: {e}", cfg.socket.display()))?.uid();
    let cfg = Arc::new(cfg);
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
        let cfg = cfg.clone();
        thread::spawn(move || {
            let _connected = connected;
            if let Err(e) = serve(&stream, &cfg, owner) {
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

/// Native messaging: a 4-byte length in native order, then JSON.
fn read_frame(mut r: &UnixStream) -> io::Result<Option<Vec<u8>>> {
    let mut len = [0; 4];
    match r.read_exact(&mut len) {
        Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(None),
        other => other?,
    }
    let len = u32::from_ne_bytes(len) as usize;
    if len > MAX_FRAME {
        return Err(io::Error::other("frame too long"));
    }
    let mut frame = vec![0; len];
    r.read_exact(&mut frame)?;
    Ok(Some(frame))
}

/// Session and pipe under one lock, so frames leave in the order they were sealed in.
struct Pipe {
    peer: Peer,
    out: UnixStream,
}

impl Pipe {
    fn send(&mut self, json: &[u8]) -> io::Result<()> {
        self.out.write_all(&(json.len() as u32).to_ne_bytes())?;
        self.out.write_all(json)
    }

    fn answer(&mut self, to: Us, id: &CallId, response: &Response) -> io::Result<()> {
        match self.peer.answer(to, id, response) {
            Ok(json) => self.send(&json),
            Err(e) => {
                eprintln!("answer dropped: {e}");
                Ok(())
            }
        }
    }
}

fn serve(stream: &UnixStream, cfg: &Arc<Config>, owner: u32) -> io::Result<()> {
    let subject = subject(stream, owner)?;
    stream.set_write_timeout(Some(Duration::from_secs(10)))?;
    let pipe = Arc::new(Mutex::new(Pipe { peer: Peer::new(), out: stream.try_clone()? }));
    let closed = Arc::new(AtomicBool::new(false));
    pipe.lock().unwrap().send(br#"{"command":"connected"}"#)?;
    let result = requests(stream, cfg, &subject, &pipe, &closed);
    // Takes down a prompt nobody is waiting for any more.
    closed.store(true, SeqCst);
    result
}

fn requests(stream: &UnixStream, cfg: &Arc<Config>, subject: &str, pipe: &Arc<Mutex<Pipe>>, closed: &Arc<AtomicBool>) -> io::Result<()> {
    while let Some(frame) = read_frame(stream)? {
        if !bwphone_ipc::is_ipc(&frame) {
            continue;
        }
        let mut p = pipe.lock().unwrap();
        let (to, id, request) = match p.peer.receive(&frame) {
            Ok(Event::Send(json)) => {
                p.send(&json)?;
                continue;
            }
            Ok(Event::Call { to, id, request }) => (to, id, request),
            Ok(Event::Ignored(_)) => continue,
            Err(e) => {
                eprintln!("frame dropped: {e}");
                continue;
            }
        };
        let response = match &request {
            Request::Discover => Response::Discover { version: env!("CARGO_PKG_VERSION").into() },
            Request::GetBiometricsStatus { user_id } => {
                Response::Status(if cfg.store.has(user_id) { Status::Available } else { Status::NotEnabled })
            }
            Request::UnlockBiometrics { user_id } if !cfg.store.has(user_id) => Response::Unlock(None),
            Request::UnlockBiometrics { .. } | Request::AuthenticateBiometrics => match Prompt::start() {
                // Its own thread: the extension keeps asking for the status meanwhile.
                Some(prompt) => {
                    let (cfg, subject, pipe, closed) = (cfg.clone(), subject.to_string(), pipe.clone(), closed.clone());
                    thread::spawn(move || {
                        let response = ask(&cfg, &subject, &request, &closed);
                        drop(prompt);
                        if !closed.load(SeqCst) {
                            let _ = pipe.lock().unwrap().answer(to, &id, &response);
                        }
                    });
                    continue;
                }
                None => refusal(&request),
            },
            Request::Unknown => Response::NoHandlerFound,
            Request::Malformed => Response::RequestDeserialization,
        };
        p.answer(to, &id, &response)?;
    }
    Ok(())
}

fn refusal(request: &Request) -> Response {
    match request {
        Request::UnlockBiometrics { .. } => Response::Unlock(None),
        _ => Response::Bool(false),
    }
}

/// Asks the user, then reads the key.
fn ask(cfg: &Config, subject: &str, request: &Request, closed: &AtomicBool) -> Response {
    let Request::UnlockBiometrics { user_id } = request else {
        return Response::Bool(approved(cfg, subject, ACTION_VERIFY, closed));
    };
    if !approved(cfg, subject, ACTION_UNLOCK, closed) {
        return Response::Unlock(None);
    }
    match cfg.store.key(user_id) {
        Ok(key) => Response::Unlock(Some(key)),
        Err(e) => {
            eprintln!("unlock failed: {e}");
            Response::Unlock(None)
        }
    }
}

/// The polkit prompt (fingerprint or login password). Killing pkcheck takes the prompt down.
fn approved(cfg: &Config, subject: &str, action: &str, closed: &AtomicBool) -> bool {
    let child = Command::new(&cfg.pkcheck)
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
            Ok(None) if !closed.load(SeqCst) && start.elapsed() < PROMPT_TIMEOUT => thread::sleep(Duration::from_millis(50)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                eprintln!("{action}: abandoned");
                return false;
            }
        }
    }
}
