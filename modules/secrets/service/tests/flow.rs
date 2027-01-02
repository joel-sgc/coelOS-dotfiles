//! The built program, end to end, with stand-ins for polkit and the TPM.

use std::{
    fs,
    io::{Read, Write},
    os::unix::{fs::PermissionsExt, net::UnixStream},
    path::{Path, PathBuf},
    process::{Child, Command, Output, Stdio},
    time::{Duration, Instant},
};

const EXE: &str = env!("CARGO_BIN_EXE_coel-secrets");
const PASSWORD: &str = "p=ss 'w\\rd\" ü";
const SEED: &str = "jbsw y3dp ehpk 3pxp";

fn wait(what: &str, f: impl Fn() -> bool) {
    let start = Instant::now();
    while !f() {
        assert!(start.elapsed() < Duration::from_secs(10), "timed out: {what}");
        std::thread::sleep(Duration::from_millis(20));
    }
}

struct Setup {
    dir: PathBuf,
    daemon: Child,
}

impl Setup {
    /// `polkit` is the body of the stand-in pkcheck.
    fn new(name: &str, polkit: &str) -> Self {
        let dir = std::env::temp_dir().join(format!("cs-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let script = |name: &str, body: &str| {
            let path = dir.join(name);
            fs::write(&path, format!("#!/bin/sh\ncd '{}'\n{body}\n", dir.display())).unwrap();
            fs::set_permissions(&path, fs::Permissions::from_mode(0o755)).unwrap();
        };
        script("pkcheck", &format!("echo \"$@\" >> asked\n{polkit}"));
        // decrypt --name=N FILE -    |    encrypt --name=N --with-key=K --tpm2-pcrs= - FILE
        script("creds", "echo \"$@\" >> creds.log\nif [ \"$1\" = decrypt ]; then cat \"$3\"; else cat > \"$6\"; fi");
        let daemon = Command::new(EXE)
            .args(["daemon", "--item", "vpn.password=text", "--item", "vpn.code=totp", "--item", "other.thing=text"])
            .args(["--store".into(), dir.join("store"), "--systemd-creds".into(), dir.join("creds")])
            .args(["--pkcheck".into(), dir.join("pkcheck"), "--socket".into(), dir.join("sock")])
            .spawn()
            .unwrap();
        wait("socket", || dir.join("sock").exists());
        Self { dir, daemon }
    }

    fn start(&self, args: &[&str], input: &str) -> Child {
        let mut c = Command::new(EXE)
            .args(args)
            .arg("--socket")
            .arg(self.dir.join("sock"))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let _ = c.stdin.take().unwrap().write_all(input.as_bytes());
        c
    }

    /// Exit code and stdout.
    fn run(&self, args: &[&str], input: &str) -> (i32, String) {
        let Output { status, stdout, .. } = self.start(args, input).wait_with_output().unwrap();
        (status.code().unwrap(), String::from_utf8(stdout).unwrap())
    }

    fn fill(&self) {
        assert_eq!(self.run(&["set", "vpn", "password"], &format!("{PASSWORD}\n")), (0, String::new()));
        let (code, shown) = self.run(&["set", "vpn", "code"], SEED);
        assert!(code == 0 && is_code(shown.trim_end().strip_prefix("code=").unwrap()), "{shown}");
        fs::write(self.dir.join("asked"), "").unwrap();
        fs::write(self.dir.join("creds.log"), "").unwrap();
    }

    fn read(&self, file: &str) -> String {
        fs::read_to_string(self.dir.join(file)).unwrap_or_default()
    }
}

impl Drop for Setup {
    fn drop(&mut self) {
        let _ = self.daemon.kill();
        let _ = self.daemon.wait();
        let _ = fs::remove_dir_all(&self.dir);
    }
}

fn is_code(s: &str) -> bool {
    s.len() == 6 && s.bytes().all(|b| b.is_ascii_digit())
}

#[test]
fn approved_bundle_has_the_password_and_a_code_but_not_the_seed() {
    let s = Setup::new("ok", "exit 0");
    assert_eq!(s.run(&["list"], ""), (0, String::new()));
    s.fill();
    assert_eq!(s.run(&["list"], ""), (0, "vpn.password\nvpn.code\n".into()));
    assert!(s.read("asked").is_empty(), "listing must not prompt");

    let (code, out) = s.run(&["get", "vpn"], "");
    let lines: Vec<&str> = out.lines().collect();
    assert_eq!(code, 0);
    assert_eq!(lines[0], format!("password={PASSWORD}"));
    assert!(lines.len() == 2 && is_code(lines[1].strip_prefix("code=").unwrap()), "{out}");
    let asked = s.read("asked");
    assert_eq!(asked.lines().count(), 1, "one prompt for the bundle");
    assert!(asked.starts_with("--action-id org.coelos.secrets.vpn.use --process "), "{asked}");
    let file = fs::metadata(s.dir.join("store/vpn.password.cred")).unwrap();
    assert_eq!(file.permissions().mode() & 0o777, 0o600);
}

#[test]
fn refused_means_nothing_is_read_or_changed() {
    let s = Setup::new("no", "[ -e allow ]");
    fs::write(s.dir.join("allow"), "").unwrap();
    s.fill();
    fs::remove_file(s.dir.join("allow")).unwrap();
    assert_eq!(s.run(&["get", "vpn"], ""), (4, String::new()));
    assert_eq!(s.run(&["set", "vpn", "password"], "new"), (4, String::new()));
    assert_eq!(s.run(&["forget", "vpn", "password"], ""), (4, String::new()));
    assert_eq!(s.read("creds.log"), "");
    assert_eq!(s.read("store/vpn.password.cred"), PASSWORD);
    assert_eq!(s.read("asked").matches("org.coelos.secrets.vpn.change").count(), 2);
}

#[test]
fn useless_requests_do_not_prompt() {
    let s = Setup::new("useless", "exit 0");
    assert_eq!(s.run(&["get", "vpn"], "").0, 3);
    assert_eq!(s.run(&["forget", "vpn", "password"], "").0, 3);
    for args in [&["get", "nope"][..], &["get", "../vpn"], &["set", "vpn", "nope"], &["set", "other", "password"], &["forget", "vpn", ""]] {
        assert_eq!(s.run(args, "x").0, 2, "{args:?}");
    }
    assert_eq!(s.run(&["set", "vpn", "code"], "not a seed!").0, 1);
    for bad in ["", "two\nlines", "bell\u{7}", &"x".repeat(1025)] {
        assert_eq!(s.run(&["set", "vpn", "password"], bad).0, 1, "{bad:?}");
    }
    assert_eq!(s.read("asked"), "");
    assert!(!s.dir.join("store").exists());
}

#[test]
fn forget_deletes_one_value() {
    let s = Setup::new("forget", "exit 0");
    s.fill();
    assert_eq!(s.run(&["forget", "vpn", "code"], ""), (0, String::new()));
    assert_eq!(s.run(&["get", "vpn"], ""), (0, format!("password={PASSWORD}\n")));
}

#[test]
fn one_prompt_at_a_time_and_it_goes_with_the_client() {
    let s = Setup::new("gone", "[ -e wait ] || exit 0; echo $$ > pid; exec sleep 60");
    s.fill();
    fs::write(s.dir.join("wait"), "").unwrap();
    let mut first = s.start(&["get", "vpn"], "");
    wait("prompt", || s.read("pid").ends_with('\n'));
    assert_eq!(s.run(&["get", "vpn"], ""), (4, String::new()));
    let pid = s.read("pid").trim().to_string();
    first.kill().unwrap();
    first.wait().unwrap();
    wait("prompt gone", || !Path::new(&format!("/proc/{pid}")).exists());
    assert_eq!(s.read("creds.log"), "");
}

#[test]
fn hostile_input_neither_crashes_the_service_nor_prompts() {
    let s = Setup::new("hostile", "exit 0");
    s.fill();
    let long = "x".repeat(100_000);
    for case in [&b"\n"[..], b"\xff\xfe\n", b"get vpn", b"get  vpn\n", b"get vpn \n", b"GET vpn\n", b"set\n\n", b"get vpn\0\n", b"list x\n", long.as_bytes()] {
        let mut c = UnixStream::connect(s.dir.join("sock")).unwrap();
        let _ = c.write_all(case);
        let _ = c.shutdown(std::net::Shutdown::Write);
        let mut out = Vec::new();
        let _ = c.read_to_end(&mut out);
        assert!(out.is_empty() || out == b"error unknown\n", "{:?} -> {out:?}", &case[..case.len().min(20)]);
    }
    assert_eq!(s.read("asked"), "");
    assert_eq!(s.run(&["list"], "").0, 0);
}
