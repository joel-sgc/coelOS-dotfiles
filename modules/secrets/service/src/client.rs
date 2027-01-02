//! The user's side: one request, one answer.

use std::{
    io::{self, IsTerminal, Read, Write},
    os::unix::net::UnixStream,
    path::Path,
};

use coel_guard::terminal::ask_password;
use zeroize::Zeroizing;

use crate::daemon::MAX_ANSWER;

fn value(name: &str) -> Result<Zeroizing<String>, String> {
    if io::stdin().is_terminal() {
        return ask_password(&format!("New value for {name}: "));
    }
    let mut text = Zeroizing::new(String::with_capacity(4096));
    io::stdin().take(4096).read_to_string(&mut text).map_err(|e| e.to_string())?;
    if text.ends_with('\n') {
        text.pop();
    }
    Ok(text)
}

/// `ask`: the name of the value to read and send along. Returns the exit code.
pub fn run(socket: &Path, request: &str, ask: Option<&str>) -> i32 {
    match exchange(socket, request, ask) {
        Ok(code) => code,
        Err(e) => {
            eprintln!("coel-secrets: {e}");
            1
        }
    }
}

fn exchange(socket: &Path, request: &str, ask: Option<&str>) -> Result<i32, String> {
    // Before connecting: the service does not wait for someone typing.
    let value = ask.map(value).transpose()?;
    // A line of its own would be a second field to the service.
    if value.as_ref().is_some_and(|v| v.contains('\n')) {
        return Err("the value has more than one line".into());
    }
    let mut service = UnixStream::connect(socket).map_err(|e| format!("{}: {e}", socket.display()))?;
    let io = |e: io::Error| e.to_string();
    service.write_all(request.as_bytes()).map_err(io)?;
    service.write_all(b"\n").map_err(io)?;
    if let Some(v) = value {
        service.write_all(v.as_bytes()).map_err(io)?;
        service.write_all(b"\n").map_err(io)?;
    }
    let mut answer = Zeroizing::new(Vec::with_capacity(MAX_ANSWER + 1));
    service.take(MAX_ANSWER as u64).read_to_end(&mut answer).map_err(io)?;
    if let Some(lines) = answer.strip_prefix(b"ok\n") {
        // Not `io::stdout()`: its buffer would keep a copy.
        use std::os::fd::AsFd;
        let out = io::stdout().as_fd().try_clone_to_owned().map_err(io)?;
        std::fs::File::from(out).write_all(lines).map_err(io)?;
        return Ok(0);
    }
    let (code, text) = match answer.strip_prefix(b"error ").unwrap_or_default() {
        b"empty\n" => (3, "nothing stored under that name"),
        b"refused\n" => (4, "not approved"),
        b"busy\n" => (4, "another prompt is already open"),
        b"unknown\n" => (2, "no such bundle or name"),
        b"value\n" => (1, "that is not a usable value"),
        _ => (1, "the service could not do it, see: journalctl -u coel-secrets"),
    };
    eprintln!("coel-secrets: {text}");
    Ok(code)
}
