//! One-time setup, run by the user in a terminal: works out the vault key from the master password and the account data
//! Bitwarden's desktop app keeps on disk, then hands it to `enroll` as root. The password goes nowhere else.

use std::{
    fs::File,
    io::{Read, Write},
    os::fd::AsRawFd,
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::OnceLock,
};

use aes::cipher::{BlockDecryptMut, KeyIvInit, block_padding::Pkcs7};
use base64::{Engine, engine::general_purpose::STANDARD};
use hkdf::Hkdf;
use hmac::{Hmac, Mac};
use serde::Deserialize;
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

type Key32 = Zeroizing<[u8; 32]>;

/// Bitwarden's MasterPasswordUnlockData, as the app stores it per account.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Unlock {
    salt: String,
    kdf: Kdf,
    master_key_wrapped_user_key: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Kdf {
    kdf_type: u8,
    iterations: u32,
    memory: Option<u32>,
    parallelism: Option<u32>,
}

struct Account {
    id: String,
    email: String,
    unlock: Unlock,
}

fn accounts(json: &str) -> Result<Vec<Account>, String> {
    let data: serde_json::Map<String, serde_json::Value> =
        serde_json::from_str(json).map_err(|_| "the Bitwarden data file is not readable JSON")?;
    let mut found = Vec::new();
    for (name, value) in &data {
        let id = name.strip_prefix("user_").and_then(|n| n.strip_suffix("_masterPasswordUnlock_masterPasswordUnlockKey"));
        let Some(id) = id.filter(|_| !value.is_null()) else { continue };
        let unlock = Unlock::deserialize(value).map_err(|_| "Bitwarden stores its account data in a new way; this needs an update")?;
        let email = data.get("global_account_accounts").and_then(|a| a[id]["email"].as_str()).unwrap_or("?").to_string();
        found.push(Account { id: id.into(), email, unlock });
    }
    Ok(found)
}

fn master_key(password: &str, salt: &str, kdf: &Kdf) -> Result<Key32, String> {
    let salt = salt.trim().to_lowercase();
    let mut key = Key32::default();
    match *kdf {
        Kdf { kdf_type: 0, iterations: n @ 1..=10_000_000, .. } => {
            pbkdf2::pbkdf2_hmac::<Sha256>(password.as_bytes(), salt.as_bytes(), n, &mut *key);
        }
        Kdf { kdf_type: 1, iterations: n @ 1..=100, memory: Some(mib @ 1..=4096), parallelism: Some(p @ 1..=64) } => {
            let params = argon2::Params::new(mib * 1024, n, p, Some(32)).map_err(|e| e.to_string())?;
            argon2::Argon2::new(argon2::Algorithm::Argon2id, argon2::Version::V0x13, params)
                .hash_password_into(password.as_bytes(), &Sha256::digest(salt.as_bytes()), &mut *key)
                .map_err(|e| e.to_string())?;
        }
        _ => return Err("this account derives its key in a way this program does not know".into()),
    }
    Ok(key)
}

/// The encryption and the authentication key that wrap the vault key.
fn stretch(master: &Key32) -> (Key32, Key32) {
    let hkdf = Hkdf::<Sha256>::from_prk(&**master).expect("32 bytes");
    let (mut enc, mut mac) = (Key32::default(), Key32::default());
    hkdf.expand(b"enc", &mut *enc).expect("32 bytes");
    hkdf.expand(b"mac", &mut *mac).expect("32 bytes");
    (enc, mac)
}

/// `Ok(None)` for a wrong password.
fn vault_key(password: &str, unlock: &Unlock) -> Result<Option<Zeroizing<String>>, String> {
    let odd = || "this account's vault key is encrypted in a way this program does not know".to_string();
    // "2.": AES-256-CBC, then HMAC-SHA256 over iv and ciphertext.
    let parts = unlock.master_key_wrapped_user_key.strip_prefix("2.").ok_or_else(odd)?;
    let parts = parts.split('|').map(|p| STANDARD.decode(p)).collect::<Result<Vec<_>, _>>().map_err(|_| odd())?;
    let [iv, data, tag] = &parts[..] else { return Err(odd()) };
    let (enc, mac) = stretch(&master_key(password, &unlock.salt, &unlock.kdf)?);
    let mut check = Hmac::<Sha256>::new_from_slice(&*mac).expect("any length");
    check.update(iv);
    check.update(data);
    if check.verify_slice(tag).is_err() {
        return Ok(None);
    }
    let mut buf = Zeroizing::new(data.clone());
    let key = cbc::Decryptor::<aes::Aes256>::new_from_slices(&*enc, iv)
        .map_err(|_| odd())?
        .decrypt_padded_mut::<Pkcs7>(&mut buf)
        .map_err(|_| odd())?;
    if key.len() != crate::store::KEY_LEN {
        return Err(odd());
    }
    Ok(Some(Zeroizing::new(STANDARD.encode(key))))
}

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
fn ask_password(prompt: &str) -> Result<Zeroizing<String>, String> {
    let no_tty = |_| "run this in a terminal: it asks for your master password".to_string();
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

fn default_data() -> PathBuf {
    let config = std::env::var_os("XDG_CONFIG_HOME").map(PathBuf::from).filter(|p| p.is_absolute());
    config.unwrap_or_else(|| Path::new(&std::env::var_os("HOME").unwrap_or_default()).join(".config")).join("Bitwarden/data.json")
}

pub fn run(user: Option<&str>, data: Option<PathBuf>, sudo: &Path) -> Result<(), String> {
    let path = data.unwrap_or_else(default_data);
    let json = std::fs::read_to_string(&path)
        .map_err(|e| format!("{}: {e}\nLog in to Bitwarden's desktop app once, then try again.", path.display()))?;
    let mut all = accounts(&json)?;
    if let Some(user) = user {
        all.retain(|a| a.id == user);
    }
    let account = match &all[..] {
        [one] => one,
        [] => return Err("no such account in the desktop app's data; log in there with your master password first".into()),
        _ => {
            let list: String = all.iter().map(|a| format!("\n  {}  {}", a.id, a.email)).collect();
            return Err(format!("more than one account; add its id:{list}"));
        }
    };

    println!("Setting up fingerprint unlock for {}.", account.email);
    let mut key = None;
    for _ in 0..3 {
        let password = ask_password("Bitwarden master password: ")?;
        key = vault_key(&password, &account.unlock)?;
        if key.is_some() {
            break;
        }
        println!("Wrong password. (Changed it recently? Open the desktop app once so it catches up.)");
    }
    let key = key.ok_or("giving up after three tries")?;

    println!("Password accepted. Storing the key needs administrator rights.");
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let mut child = Command::new(sudo)
        .arg(exe)
        .args(["enroll", &account.id])
        .stdin(Stdio::piped())
        .spawn()
        .map_err(|e| format!("{}: {e}", sudo.display()))?;
    let written = child.stdin.take().expect("piped").write_all(key.as_bytes());
    if !child.wait().is_ok_and(|s| s.success()) || written.is_err() {
        return Err("the key was not stored".into());
    }
    println!("Done. The extension can now unlock with your fingerprint.");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hash(password: &str, salt: &str, kdf: Kdf) -> String {
        let mut out = [0; 32];
        pbkdf2::pbkdf2_hmac::<Sha256>(&*master_key(password, salt, &kdf).unwrap(), password.as_bytes(), 1, &mut out);
        STANDARD.encode(out)
    }

    /// Bitwarden's own numbers (sdk-internal, bitwarden-crypto/src/keys: master_key.rs, utils.rs).
    #[test]
    fn matches_bitwardens_vectors() {
        for salt in ["test@bitwarden.com", "TEST@bitwarden.com", " test@bitwarden.com"] {
            let kdf = Kdf { kdf_type: 0, iterations: 100_000, memory: None, parallelism: None };
            assert_eq!(hash("asdfasdf", salt, kdf), "wmyadRMyBZOH7P/a/ucTCbSghKgdzDpPqUnu/DAVtSw=");
        }
        let kdf = Kdf { kdf_type: 1, iterations: 4, memory: Some(32), parallelism: Some(2) };
        assert_eq!(hash("asdfasdf", "test_salt", kdf), "PR6UjYmjmppTYcdyTiNbAhPJuQQOmynKbdEl1oyi/iQ=");
    }

    #[test]
    fn stretches_like_bitwarden() {
        let master = Zeroizing::new([
            31, 79, 104, 226, 150, 71, 177, 90, 194, 80, 172, 209, 17, 129, 132, 81, 138, 167, 69, 167, 254, 149, 2, 27, 39,
            197, 64, 42, 22, 195, 86, 75,
        ]);
        let (enc, mac) = stretch(&master);
        assert_eq!(enc[..8], [111, 31, 178, 45, 238, 152, 37, 114]);
        assert_eq!(enc[24..], [113, 197, 189, 204, 188, 21, 237, 96]);
        assert_eq!(mac[..8], [221, 127, 206, 234, 101, 27, 202, 38]);
        assert_eq!(mac[24..], [232, 26, 48, 85, 193, 249, 179, 155]);
    }

    #[test]
    fn unknown_formats_are_errors_not_wrong_passwords() {
        let kdf = |kdf_type, iterations| Kdf { kdf_type, iterations, memory: None, parallelism: None };
        for k in [kdf(0, 0), kdf(1, 3), kdf(2, 3)] {
            assert!(master_key("p", "s", &k).is_err());
        }
        for wrapped in ["7.AAAA", "0.AAAA|AAAA", "2.AAAA|AAAA", "2.?|?|?", ""] {
            let unlock = Unlock { salt: "s".into(), kdf: kdf(0, 1), master_key_wrapped_user_key: wrapped.into() };
            assert!(vault_key("p", &unlock).is_err(), "{wrapped}");
        }
        assert!(accounts(r#"{"user_x_masterPasswordUnlock_masterPasswordUnlockKey": {"new": 1}}"#).is_err());
        assert!(accounts(r#"{"user_x_masterPasswordUnlock_masterPasswordUnlockKey": null}"#).unwrap().is_empty());
    }
}
