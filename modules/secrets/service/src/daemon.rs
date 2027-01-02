//! The service. One request per connection, as a line; `set` adds the value as a second line. The answer is `ok` and
//! then name=value lines, or `error <word>`.

use std::{
    io::{self, Read, Write},
    net::Shutdown,
    os::unix::net::UnixStream,
    path::PathBuf,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering::SeqCst},
    },
    thread,
    time::{Duration, SystemTime},
};

use coel_guard::{prompt::Prompt, socket, store::Store};
use zeroize::Zeroizing;

use crate::totp;

const ACTIONS: &str = "org.coelos.secrets";
const MAX_VALUE: usize = 1024;
pub const MAX_ANSWER: usize = 16 * 1024;
const MAX_ITEMS: usize = 8;

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Text,
    Totp,
}

pub struct Item {
    bundle: String,
    name: String,
    kind: Kind,
}

impl Item {
    /// `bundle.name=kind`
    pub fn parse(s: &str) -> Result<Self, String> {
        let plain = |s: &str| (1..=24).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit());
        let parsed = s.split_once('=').and_then(|(path, kind)| Some((path.split_once('.')?, kind)));
        match parsed {
            Some(((bundle, name), kind @ ("text" | "totp"))) if plain(bundle) && plain(name) => Ok(Self {
                bundle: bundle.into(),
                name: name.into(),
                kind: if kind == "totp" { Kind::Totp } else { Kind::Text },
            }),
            _ => Err(format!("--item {s}: expected bundle.name=text or bundle.name=totp")),
        }
    }

    fn file(&self) -> String {
        format!("{}.{}", self.bundle, self.name)
    }
}

pub struct Config {
    pub store: Store,
    pub pkcheck: PathBuf,
    pub socket: PathBuf,
    pub items: Vec<Item>,
}

type Answer = Zeroizing<Vec<u8>>;

pub fn run(cfg: Config) -> Result<(), String> {
    for item in &cfg.items {
        if cfg.items.iter().filter(|i| i.bundle == item.bundle).count() > MAX_ITEMS {
            return Err(format!("{}: more than {MAX_ITEMS} items", item.bundle));
        }
    }
    let cfg = Arc::new(cfg);
    socket::serve(&cfg.socket.clone(), move |stream, subject| {
        let result = serve(stream, &cfg, subject);
        // Ends the thread that waits for the client to leave.
        let _ = stream.shutdown(Shutdown::Both);
        result
    })
}

/// Up to the newline, which is not part of it.
fn line(mut stream: &UnixStream) -> io::Result<Zeroizing<Vec<u8>>> {
    let mut line = Zeroizing::new(Vec::with_capacity(MAX_VALUE));
    let mut byte = Zeroizing::new([0u8]);
    loop {
        stream.read_exact(&mut *byte)?;
        match byte[0] {
            b'\n' => return Ok(line),
            _ if line.len() == MAX_VALUE => return Err(io::Error::other("line too long")),
            b => line.push(b),
        }
    }
}

fn serve(mut stream: &UnixStream, cfg: &Config, subject: &str) -> io::Result<()> {
    stream.set_read_timeout(Some(Duration::from_secs(5)))?;
    stream.set_write_timeout(Some(Duration::from_secs(10)))?;
    let request = line(stream)?;
    let request = std::str::from_utf8(&request).unwrap_or_default();
    let words: Vec<&str> = request.split(' ').collect();
    let value = if words[0] == "set" { Some(line(stream)?) } else { None };

    // A client that leaves takes its prompt down.
    let closed = Arc::new(AtomicBool::new(false));
    stream.set_read_timeout(None)?;
    let (mut rest, gone) = (stream.try_clone()?, closed.clone());
    thread::spawn(move || {
        let mut buf = [0; 64];
        while matches!(rest.read(&mut buf), Ok(1..)) {}
        gone.store(true, SeqCst);
    });

    let ask = Ask { cfg, subject, closed: &closed };
    let answer = match (&words[..], value) {
        (["list"], None) => Ok(ask.list()),
        (["get", bundle], None) => ask.get(bundle),
        (["set", bundle, name], Some(value)) => ask.set(bundle, name, &value),
        (["forget", bundle, name], None) => ask.forget(bundle, name),
        _ => Err("unknown"),
    };
    match answer {
        Ok(lines) => {
            stream.write_all(b"ok\n")?;
            stream.write_all(&lines)
        }
        Err(word) => stream.write_all(format!("error {word}\n").as_bytes()),
    }
}

/// A usable value as it is stored: the text itself, or the decoded seed of a sign-in code.
fn check(kind: Kind, value: &[u8]) -> Option<Zeroizing<Vec<u8>>> {
    let text = std::str::from_utf8(value).ok().filter(|t| !t.is_empty())?;
    match kind {
        Kind::Text => (!text.chars().any(char::is_control)).then(|| Zeroizing::new(value.to_vec())),
        Kind::Totp => totp::decode(text),
    }
}

fn add(answer: &mut Answer, name: &str, kind: Kind, secret: &[u8]) {
    answer.extend_from_slice(name.as_bytes());
    answer.push(b'=');
    match kind {
        Kind::Text => answer.extend_from_slice(secret),
        Kind::Totp => {
            let now = SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).unwrap_or_default();
            answer.extend_from_slice(totp::code(secret, now.as_secs()).as_bytes());
        }
    }
    answer.push(b'\n');
}

/// Large enough for a full bundle from the start: growing would leave copies behind.
fn answer() -> Answer {
    const { assert!(MAX_ITEMS * (MAX_VALUE + 32) + 8 < MAX_ANSWER) };
    Zeroizing::new(Vec::with_capacity(MAX_ANSWER))
}

struct Ask<'a> {
    cfg: &'a Config,
    subject: &'a str,
    closed: &'a AtomicBool,
}

impl Ask<'_> {
    fn item(&self, bundle: &str, name: &str) -> Result<&Item, &'static str> {
        self.cfg.items.iter().find(|i| i.bundle == bundle && i.name == name).ok_or("unknown")
    }

    fn approve(&self, bundle: &str, verb: &str) -> Result<(), &'static str> {
        let prompt = Prompt::start().ok_or("busy")?;
        let action = format!("{ACTIONS}.{bundle}.{verb}");
        prompt.approved(&self.cfg.pkcheck, self.subject, &action, self.closed).then_some(()).ok_or("refused")
    }

    fn list(&self) -> Answer {
        let mut out = answer();
        for item in self.cfg.items.iter().filter(|i| self.cfg.store.has(&i.file())) {
            out.extend_from_slice(item.file().as_bytes());
            out.push(b'\n');
        }
        out
    }

    fn get(&self, bundle: &str) -> Result<Answer, &'static str> {
        let all: Vec<&Item> = self.cfg.items.iter().filter(|i| i.bundle == bundle).collect();
        if all.is_empty() {
            return Err("unknown");
        }
        let stored: Vec<&Item> = all.into_iter().filter(|i| self.cfg.store.has(&i.file())).collect();
        if stored.is_empty() {
            return Err("empty");
        }
        self.approve(bundle, "use")?;
        let mut out = answer();
        for item in stored {
            let secret = self.cfg.store.read(&item.file(), MAX_VALUE).map_err(failed)?;
            add(&mut out, &item.name, item.kind, &secret);
        }
        Ok(out)
    }

    /// For a sign-in code the answer holds the current one, to compare with another authenticator.
    fn set(&self, bundle: &str, name: &str, value: &[u8]) -> Result<Answer, &'static str> {
        let item = self.item(bundle, name)?;
        let secret = check(item.kind, value).ok_or("value")?;
        self.approve(bundle, "change")?;
        self.cfg.store.write(&item.file(), &secret).map_err(failed)?;
        let mut out = answer();
        if item.kind == Kind::Totp {
            add(&mut out, name, item.kind, &secret);
        }
        Ok(out)
    }

    fn forget(&self, bundle: &str, name: &str) -> Result<Answer, &'static str> {
        let file = self.item(bundle, name)?.file();
        if !self.cfg.store.has(&file) {
            return Err("empty");
        }
        self.approve(bundle, "change")?;
        self.cfg.store.remove(&file).map_err(failed)?;
        Ok(answer())
    }
}

fn failed(e: String) -> &'static str {
    eprintln!("{e}");
    "failed"
}
