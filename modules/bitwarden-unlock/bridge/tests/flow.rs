//! The built program, end to end: a stand-in extension <-> proxy <-> service, with stand-ins for polkit and the TPM.

use std::{
    fs,
    io::{Read, Write},
    os::unix::fs::PermissionsExt,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    time::{Duration, Instant},
};

use base64::{Engine, engine::general_purpose::STANDARD};
use bwphone_ipc::{
    frame::{CipherSuite, Frame},
    noise::initiator::Initiator,
};
use serde_json::{Value, json};

const EXE: &str = env!("CARGO_BIN_EXE_coel-bitwarden-unlock");
const USER: &str = "6e5f3b2a-0c1d-4e8f-9a7b-112233445566";
const STRANGER: &str = "00000000-0c1d-4e8f-9a7b-112233445566";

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
        let dir = std::env::temp_dir().join(format!("cbu-{name}-{}", std::process::id()));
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
            .arg("daemon")
            .args(Self::tools(&dir))
            .arg("--pkcheck")
            .arg(dir.join("pkcheck"))
            .arg("--socket")
            .arg(dir.join("sock"))
            .spawn()
            .unwrap();
        wait("socket", || dir.join("sock").exists());
        Self { dir, daemon }
    }

    fn tools(dir: &Path) -> [PathBuf; 4] {
        ["--store".into(), dir.join("store"), "--systemd-creds".into(), dir.join("creds")]
    }

    fn enroll(&self, user: &str, key: &str) -> bool {
        let mut c = Command::new(EXE)
            .args(["enroll", user])
            .args(Self::tools(&self.dir))
            .stdin(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let _ = c.stdin.take().unwrap().write_all(key.as_bytes());
        c.wait().unwrap().success()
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

/// The extension's half, started the way Firefox and Zen start a host.
struct Browser {
    proxy: Child,
    noise: Initiator,
}

impl Browser {
    fn connect(s: &Setup) -> Self {
        let proxy = Command::new(EXE)
            .args(["/x/com.8bit.bitwarden.json", "{446900e4-71c2-419f-a6a7-df9c091e268b}"])
            .env("COEL_BITWARDEN_UNLOCK_SOCKET", s.dir.join("sock"))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let (noise, start) = Initiator::start(CipherSuite::Noise_NN_P256_AESGCM_SHA256);
        let mut me = Self { proxy, noise };
        assert_eq!(me.recv(), json!({"command": "connected"}));
        me.post(&Frame::HandshakeStart(start), None);
        let Frame::HandshakeFinish(finish) = me.recv_frame() else { panic!("no handshake") };
        me.noise.finish(&finish);
        me
    }

    fn post(&mut self, frame: &Frame, topic: Option<&str>) {
        let json = serde_json::to_vec(&json!({"type": "bitwarden-ipc-message", "message": {
            "destination": "DesktopRenderer", "payload": frame.to_cbor(), "topic": topic
        }}))
        .unwrap();
        let pipe = self.proxy.stdin.as_mut().unwrap();
        pipe.write_all(&(json.len() as u32).to_ne_bytes()).unwrap();
        pipe.write_all(&json).unwrap();
        pipe.flush().unwrap();
    }

    fn recv(&mut self) -> Value {
        let pipe = self.proxy.stdout.as_mut().unwrap();
        let mut len = [0; 4];
        pipe.read_exact(&mut len).unwrap();
        let mut json = vec![0; u32::from_ne_bytes(len) as usize];
        pipe.read_exact(&mut json).unwrap();
        serde_json::from_slice(&json).unwrap()
    }

    fn recv_frame(&mut self) -> Frame {
        let v = self.recv();
        assert_eq!(v["originalSource"], "DesktopRenderer");
        Frame::from_cbor(&serde_json::from_value::<Vec<u8>>(v["message"]["payload"].clone()).unwrap()).unwrap()
    }

    fn ask(&mut self, id: &str, kind: &str, request: Value) {
        let body = json!({"request": request, "request_id": id, "request_type": kind, "response_topic": format!("RpcResponseMessage:{id}")});
        let sealed = self.noise.seal(&serde_json::to_vec(&body).unwrap());
        self.post(&Frame::TransportFrame(sealed), Some("RpcRequestMessage"));
    }

    fn answer(&mut self) -> (String, Value) {
        let Frame::TransportFrame(t) = self.recv_frame() else { panic!("not an answer") };
        let v: Value = serde_json::from_slice(&self.noise.open(&t)).unwrap();
        (v["request_id"].as_str().unwrap().into(), v["result"].clone())
    }

    fn call(&mut self, kind: &str, request: Value) -> Value {
        self.ask("1", kind, request);
        self.answer().1
    }
}

impl Drop for Browser {
    fn drop(&mut self) {
        let _ = self.proxy.kill();
        let _ = self.proxy.wait();
    }
}

fn key() -> String {
    STANDARD.encode((0u8..64).collect::<Vec<_>>())
}

#[test]
fn approved_unlock_returns_the_key() {
    let s = Setup::new("ok", "exit 0");
    let mut b = Browser::connect(&s);
    assert_eq!(b.call("GetBiometricsStatus", json!({"user_id": USER})), json!({"Ok": "NotEnabled"}));
    assert!(s.enroll(USER, &format!("{}\n", key())));
    assert_eq!(b.call("GetBiometricsStatus", json!({"user_id": USER})), json!({"Ok": "Available"}));
    assert!(s.read("asked").is_empty(), "a status query must not prompt");

    assert_eq!(b.call("UnlockBiometrics", json!({"user_id": USER})), json!({"Ok": {"user_key": key()}}));
    let asked = s.read("asked");
    assert!(asked.starts_with("--action-id org.coelos.bitwarden-unlock.unlock --process "), "{asked}");
    // The prompt is about the proxy, the process the browser started.
    assert!(asked.contains(&format!("--process {},", b.proxy.id())), "{asked}");
    assert_eq!(b.call("AuthenticateBiometrics", json!(null)), json!({"Ok": true}));
    assert!(s.read("asked").contains("org.coelos.bitwarden-unlock.verify"));
    assert!(b.call("DiscoverRequest", json!(null))["Ok"]["version"].is_string());
}

#[test]
fn refused_unlock_never_touches_the_key() {
    let s = Setup::new("no", "exit 1");
    assert!(s.enroll(USER, &key()));
    let mut b = Browser::connect(&s);
    assert_eq!(b.call("UnlockBiometrics", json!({"user_id": USER})), json!({"Ok": {"user_key": null}}));
    assert_eq!(b.call("AuthenticateBiometrics", json!(null)), json!({"Ok": false}));
    assert!(!s.read("creds.log").contains("decrypt"));
}

#[test]
fn unknown_accounts_are_refused_without_a_prompt() {
    let s = Setup::new("who", "exit 0");
    assert!(s.enroll(USER, &key()));
    let mut b = Browser::connect(&s);
    for user in [STRANGER, "../../etc/shadow"] {
        assert_eq!(b.call("GetBiometricsStatus", json!({"user_id": user})), json!({"Ok": "NotEnabled"}));
        assert_eq!(b.call("UnlockBiometrics", json!({"user_id": user})), json!({"Ok": {"user_key": null}}));
    }
    assert!(s.read("asked").is_empty());
}

#[test]
fn status_is_answered_during_a_prompt_and_a_second_prompt_is_refused() {
    let s = Setup::new("busy", "while [ ! -e go ]; do sleep 0.05; done");
    assert!(s.enroll(USER, &key()));
    let mut b = Browser::connect(&s);
    b.ask("slow", "UnlockBiometrics", json!({"user_id": USER}));
    wait("prompt", || !s.read("asked").is_empty());
    b.ask("status", "GetBiometricsStatus", json!({"user_id": USER}));
    assert_eq!(b.answer(), ("status".into(), json!({"Ok": "Available"})));
    b.ask("second", "UnlockBiometrics", json!({"user_id": USER}));
    assert_eq!(b.answer(), ("second".into(), json!({"Ok": {"user_key": null}})));
    fs::write(s.dir.join("go"), "").unwrap();
    assert_eq!(b.answer(), ("slow".into(), json!({"Ok": {"user_key": key()}})));
}

#[test]
fn closing_the_browser_takes_the_prompt_down() {
    let s = Setup::new("gone", "echo $$ > pid; exec sleep 60");
    assert!(s.enroll(USER, &key()));
    let mut b = Browser::connect(&s);
    b.ask("1", "UnlockBiometrics", json!({"user_id": USER}));
    wait("prompt", || s.read("pid").ends_with('\n'));
    let pid = s.read("pid").trim().to_string();
    drop(b);
    wait("prompt gone", || !Path::new(&format!("/proc/{pid}")).exists());
    assert!(!s.read("creds.log").contains("decrypt"));
}

#[test]
fn hostile_input_neither_crashes_the_service_nor_prompts() {
    use std::os::unix::net::UnixStream;
    let s = Setup::new("hostile", "exit 0");
    assert!(s.enroll(USER, &key()));
    let framed = |body: &[u8]| [&(body.len() as u32).to_ne_bytes()[..], body].concat();
    let ipc = |payload: String| framed(format!(r#"{{"type":"bitwarden-ipc-message","message":{{"destination":"DesktopRenderer","payload":[{payload}],"topic":"RpcRequestMessage"}}}}"#).as_bytes());
    let deep = "[".repeat(500_000);
    let cases = [
        u32::MAX.to_ne_bytes().to_vec(),
        framed(b""),
        framed(b"\xff\xfe"),
        framed(deep.as_bytes()),
        framed(format!(r#"{{"type":"bitwarden-ipc-message","message":{{"destination":{deep}"#).as_bytes()),
        ipc("0".into()),
        ipc(vec!["129"; 100_000].join(",")), // CBOR: a list in a list in a list...
        framed(&key().into_bytes())[..20].to_vec(),
    ];
    for (i, case) in cases.iter().enumerate() {
        let mut c = UnixStream::connect(s.dir.join("sock")).unwrap();
        let _ = c.write_all(case);
        let _ = c.shutdown(std::net::Shutdown::Write);
        let mut out = Vec::new();
        let _ = c.read_to_end(&mut out);
        assert!(!String::from_utf8_lossy(&out).contains(&key()[..20]), "case {i}");
    }
    assert!(s.read("asked").is_empty());
    let mut b = Browser::connect(&s);
    assert_eq!(b.call("GetBiometricsStatus", json!({"user_id": USER})), json!({"Ok": "Available"}));
}

#[test]
fn enroll_takes_only_a_real_key() {
    let s = Setup::new("enroll", "exit 0");
    assert!(!s.enroll(USER, "not base64!"));
    assert!(!s.enroll(USER, &STANDARD.encode([1; 32])));
    assert!(!s.enroll("../x", &key()));
    assert!(s.enroll(USER, &key()));
    let file = fs::metadata(s.dir.join("store").join(format!("{USER}.cred"))).unwrap();
    assert_eq!(file.permissions().mode() & 0o777, 0o600);
    assert!(s.read("creds.log").contains("--with-key=host+tpm2"));
}
