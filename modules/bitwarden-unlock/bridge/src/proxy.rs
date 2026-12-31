//! What the browser starts: relays its pipe to the service. After the handshake everything in it is encrypted.

use std::{
    fs::File,
    io::{self, Read, Write},
    net::Shutdown,
    os::{fd::AsFd, unix::net::UnixStream},
    thread,
};

/// Not `io::copy`: it uses splice(2), which keeps the pipe locked while waiting for the socket, so the browser
/// could not read what is already in it.
fn relay(mut from: impl Read, mut to: impl Write) -> io::Result<()> {
    let mut buf = [0; 16 * 1024];
    loop {
        match from.read(&mut buf) {
            Ok(0) => return Ok(()),
            Ok(n) => to.write_all(&buf[..n])?,
            Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
            Err(e) => return Err(e),
        }
    }
}

pub fn run() -> Result<(), String> {
    let path = std::env::var("COEL_BITWARDEN_UNLOCK_SOCKET").unwrap_or(super::SOCKET.into());
    let service = UnixStream::connect(&path).map_err(|e| format!("{path}: {e}"))?;
    let to_service = service.try_clone().map_err(|e| e.to_string())?;
    thread::spawn(move || {
        let _ = relay(io::stdin(), &to_service);
        // The browser is gone; the service closes its side in turn.
        let _ = to_service.shutdown(Shutdown::Write);
    });
    // Not `io::stdout()`: it holds back everything after the last newline.
    let out = File::from(io::stdout().as_fd().try_clone_to_owned().map_err(|e| e.to_string())?);
    let _ = relay(&service, &out);
    Ok(())
}
