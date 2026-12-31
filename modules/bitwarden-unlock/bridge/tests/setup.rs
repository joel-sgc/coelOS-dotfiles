//! `setup` as a person runs it: on a terminal, against data.json (two made-up accounts, encrypted with Python's
//! `cryptography`, one per key derivation), with a stand-in for sudo.

use std::{
    fs::{self, File},
    io::{Read, Write},
    os::{
        fd::{AsRawFd, FromRawFd},
        unix::{fs::PermissionsExt, process::CommandExt},
    },
    path::PathBuf,
    process::{Child, Command, Stdio},
    ptr::null_mut,
};

use base64::{Engine, engine::general_purpose::STANDARD};

const EXE: &str = env!("CARGO_BIN_EXE_coel-bitwarden-unlock");
const PBKDF2: &str = "6e5f3b2a-0c1d-4e8f-9a7b-112233445566";
const ARGON2: &str = "7e5f3b2a-0c1d-4e8f-9a7b-112233445566";
const PASSWORD: &str = "correct horse ü 1";
const PROMPT: &str = "master password: ";

struct Terminal {
    dir: PathBuf,
    child: Child,
    keyboard: File,
    screen: String,
    line: File,
}

impl Terminal {
    fn run(name: &str, args: &[&str]) -> Self {
        let dir = std::env::temp_dir().join(format!("cbu-setup-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let script = |name: &str, body: &str| {
            fs::write(dir.join(name), format!("#!/bin/sh\n{body}\n")).unwrap();
            fs::set_permissions(dir.join(name), fs::Permissions::from_mode(0o755)).unwrap();
        };
        let d = dir.display();
        script("sudo", &format!("echo \"$@\" > {d}/sudo.log; exec \"$@\" --store {d}/store --systemd-creds {d}/creds"));
        script("creds", "cat > \"$6\"");
        let (mut master, mut slave) = (0, 0);
        // SAFETY: openpty fills in two new fds, owned from here on.
        let (keyboard, line) = unsafe {
            assert_eq!(libc::openpty(&mut master, &mut slave, null_mut(), null_mut(), null_mut()), 0);
            (File::from_raw_fd(master), File::from_raw_fd(slave))
        };
        let stdio = || Stdio::from(line.try_clone().unwrap());
        let mut command = Command::new(EXE);
        command.arg("setup").args(args).arg("--data").arg(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/data.json"));
        command.arg("--sudo").arg(dir.join("sudo")).stdin(stdio()).stdout(stdio()).stderr(stdio());
        // SAFETY: only async-signal-safe calls between fork and exec.
        unsafe {
            command.pre_exec(|| {
                libc::setsid();
                libc::ioctl(0, libc::TIOCSCTTY as _, 0);
                Ok(())
            });
        }
        let child = command.spawn().unwrap();
        Self { dir, child, keyboard, screen: String::new(), line }
    }

    /// Reads the screen up to and including `text`.
    fn until(&mut self, text: &str) {
        let mut seen = Vec::new();
        while !String::from_utf8_lossy(&seen).contains(text) {
            let mut b = [0];
            self.keyboard.read_exact(&mut b).unwrap();
            seen.push(b[0]);
        }
        self.screen += &String::from_utf8_lossy(&seen);
    }

    fn echo(&self) -> bool {
        // SAFETY: tcgetattr fills in the struct.
        unsafe {
            let mut t: libc::termios = std::mem::zeroed();
            assert_eq!(libc::tcgetattr(self.line.as_raw_fd(), &mut t), 0);
            t.c_lflag & libc::ECHO != 0
        }
    }

    fn answer(&mut self, password: &str) {
        self.until(PROMPT);
        assert!(!self.echo());
        self.keyboard.write_all(format!("{password}\n").as_bytes()).unwrap();
    }

    fn stored(&self, user: &str) -> Option<Vec<u8>> {
        fs::read(self.dir.join(format!("store/{user}.cred"))).ok()
    }
}

impl Drop for Terminal {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
        let _ = fs::remove_dir_all(&self.dir);
    }
}

#[test]
fn stores_the_key_for_both_key_derivations() {
    let key: Vec<u8> = (0..64).collect();
    for (name, user, email) in [("pbkdf2", PBKDF2, "Pat@example.com"), ("argon2", ARGON2, "sam@example.com")] {
        let mut t = Terminal::run(name, &[user]);
        t.answer("wrong");
        t.until("Wrong password");
        t.answer(PASSWORD);
        t.until("Done.");
        assert!(t.child.wait().unwrap().success());
        assert_eq!(t.stored(user).unwrap(), key);
        assert!(t.screen.contains(email));
        // Neither secret is on the screen or on a command line, where other programs could read it.
        let sudo = fs::read_to_string(t.dir.join("sudo.log")).unwrap();
        for text in [&t.screen, &sudo] {
            assert!(!text.contains("correct horse") && !text.contains(&STANDARD.encode(&key)), "{text}");
        }
        assert!(t.echo());
    }
}

#[test]
fn three_wrong_passwords_store_nothing() {
    let mut t = Terminal::run("wrong", &[PBKDF2]);
    for _ in 0..3 {
        t.answer("wrong");
    }
    t.until("giving up");
    assert!(!t.child.wait().unwrap().success());
    assert!(t.stored(PBKDF2).is_none() && !t.dir.join("sudo.log").exists());
}

#[test]
fn ctrl_c_gives_the_terminal_back() {
    let mut t = Terminal::run("ctrlc", &[PBKDF2]);
    t.answer("");
    t.until(PROMPT);
    t.keyboard.write_all(b"\x03").unwrap();
    assert!(!t.child.wait().unwrap().success());
    assert!(t.echo());
}

#[test]
fn several_accounts_need_a_choice() {
    let mut t = Terminal::run("which", &[]);
    t.until("more than one account");
    t.until("sam@example.com");
    assert!(!t.child.wait().unwrap().success());
}
