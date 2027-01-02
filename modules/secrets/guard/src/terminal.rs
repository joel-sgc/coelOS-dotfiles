//! Asking for a secret on the terminal.

use std::{
    fs::File,
    io::{Read, Write},
    os::fd::AsRawFd,
    sync::OnceLock,
};

use zeroize::Zeroizing;

/// The terminal as it was, for the signal handler too.
static TERMINAL: OnceLock<(i32, libc::termios)> = OnceLock::new();

fn restore() {
    if let Some((fd, was)) = TERMINAL.get() {
        // SAFETY: a termios this process read from the same terminal; async-signal-safe.
        unsafe { libc::tcsetattr(*fd, libc::TCSAFLUSH, was) };
    }
}

extern "C" fn on_signal(_: libc::c_int) {
    restore();
    // SAFETY: async-signal-safe.
    unsafe { libc::_exit(130) }
}

/// Asks on the terminal itself with echo off, so the password cannot come from (or end up in) a pipe by accident.
pub fn ask_password(prompt: &str) -> Result<Zeroizing<String>, String> {
    let no_tty = |_| "run this in a terminal: it asks for a password".to_string();
    let mut tty = File::options().read(true).write(true).open("/dev/tty").map_err(no_tty)?;
    // SAFETY: `was` is filled in by tcgetattr before use; the handler only calls async-signal-safe functions.
    unsafe {
        let mut was: libc::termios = std::mem::zeroed();
        if libc::tcgetattr(tty.as_raw_fd(), &mut was) != 0 {
            return Err(no_tty(std::io::Error::last_os_error()));
        }
        // The terminal stays open as fd `dup` for the handler.
        TERMINAL.get_or_init(|| (libc::dup(tty.as_raw_fd()), was));
        for s in [libc::SIGINT, libc::SIGTERM, libc::SIGHUP] {
            libc::signal(s, on_signal as *const () as libc::sighandler_t);
        }
        let mut quiet = was;
        quiet.c_lflag &= !(libc::ECHO | libc::ECHONL);
        libc::tcsetattr(tty.as_raw_fd(), libc::TCSAFLUSH, &quiet);
    }
    let _ = write!(tty, "{prompt}");
    let mut line = Zeroizing::new(Vec::with_capacity(4096));
    let mut byte = Zeroizing::new([0u8]);
    let read = loop {
        match tty.read(&mut *byte) {
            Ok(1) if byte[0] == b'\n' => break Ok(()),
            Ok(1) if line.len() < line.capacity() => line.push(byte[0]),
            Ok(_) => break Err("cancelled".to_string()),
            Err(e) => break Err(e.to_string()),
        }
    };
    restore();
    let _ = writeln!(tty);
    read?;
    std::str::from_utf8(&line).map(|s| Zeroizing::new(s.to_string())).map_err(|_| "that is not text".into())
}
