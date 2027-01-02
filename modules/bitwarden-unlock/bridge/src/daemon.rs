//! The service. One connection per browser pipe, all of them from the one user who owns the socket.

use std::{
    io::{self, Read, Write},
    os::unix::net::UnixStream,
    path::PathBuf,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering::SeqCst},
    },
    thread,
    time::Duration,
};

use bwphone_ipc::{
    envelope::Us,
    peer::{Event, Peer},
    rpc::{CallId, Request, Response, Status},
};
use coel_guard::{prompt::Prompt, socket};

use crate::store::Store;

const ACTION_UNLOCK: &str = "org.coelos.bitwarden-unlock.unlock";
const ACTION_VERIFY: &str = "org.coelos.bitwarden-unlock.verify";
const MAX_FRAME: usize = 1024 * 1024;

pub struct Config {
    pub store: Store,
    pub pkcheck: PathBuf,
    pub socket: PathBuf,
}

pub fn run(cfg: Config) -> Result<(), String> {
    let cfg = Arc::new(cfg);
    socket::serve(&cfg.socket.clone(), move |stream, subject| serve(stream, &cfg, subject))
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

fn serve(stream: &UnixStream, cfg: &Arc<Config>, subject: &str) -> io::Result<()> {
    stream.set_write_timeout(Some(Duration::from_secs(10)))?;
    let pipe = Arc::new(Mutex::new(Pipe { peer: Peer::new(), out: stream.try_clone()? }));
    let closed = Arc::new(AtomicBool::new(false));
    pipe.lock().unwrap().send(br#"{"command":"connected"}"#)?;
    let result = requests(stream, cfg, subject, &pipe, &closed);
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
                        let response = ask(&cfg, &prompt, &subject, &request, &closed);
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
fn ask(cfg: &Config, prompt: &Prompt, subject: &str, request: &Request, closed: &AtomicBool) -> Response {
    let Request::UnlockBiometrics { user_id } = request else {
        return Response::Bool(prompt.approved(&cfg.pkcheck, subject, ACTION_VERIFY, closed));
    };
    if !prompt.approved(&cfg.pkcheck, subject, ACTION_UNLOCK, closed) {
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
