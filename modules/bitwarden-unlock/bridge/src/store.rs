//! Vault keys on disk: one file per Bitwarden account, encrypted by `systemd-creds` with the TPM and the host key.

use std::{
    fs,
    io::{Read, Write},
    os::unix::fs::{DirBuilderExt, PermissionsExt},
    path::PathBuf,
    process::{Command, Stdio},
};

use base64::{Engine, engine::general_purpose::STANDARD};
use zeroize::Zeroizing;

/// AES-256 key + HMAC key.
pub const KEY_LEN: usize = 64;

pub struct Store {
    pub dir: PathBuf,
    pub systemd_creds: PathBuf,
}

/// The id comes from the browser and becomes a file name: only a plain UUID passes.
fn is_user_id(s: &str) -> bool {
    s.len() == 36
        && s.bytes().enumerate().all(|(i, b)| match i {
            8 | 13 | 18 | 23 => b == b'-',
            _ => matches!(b, b'0'..=b'9' | b'a'..=b'f'),
        })
}

impl Store {
    fn path(&self, user: &str) -> Option<PathBuf> {
        is_user_id(user).then(|| self.dir.join(format!("{user}.cred")))
    }

    pub fn has(&self, user: &str) -> bool {
        self.path(user).is_some_and(|p| p.is_file())
    }

    /// The key as the base64 the extension expects. Call only after the user approved.
    pub fn key(&self, user: &str) -> Result<Zeroizing<String>, String> {
        let path = self.path(user).ok_or("not a user id")?;
        let mut child = Command::new(&self.systemd_creds)
            .arg("decrypt")
            .arg(format!("--name=bw-{user}"))
            .args([path.as_os_str(), "-".as_ref()])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .spawn()
            .map_err(|e| format!("systemd-creds: {e}"))?;
        // One spare byte, to notice a longer value.
        let mut buf = Zeroizing::new([0u8; KEY_LEN + 1]);
        let mut out = child.stdout.take().expect("piped");
        let mut n = 0;
        while n < buf.len() {
            match out.read(&mut buf[n..]) {
                Ok(0) => break,
                Ok(k) => n += k,
                Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
                Err(_) => break,
            }
        }
        drop(out);
        let ok = child.wait().is_ok_and(|s| s.success());
        if !ok || n != KEY_LEN {
            return Err("the stored key could not be decrypted".into());
        }
        Ok(Zeroizing::new(STANDARD.encode(&buf[..KEY_LEN])))
    }

    pub fn enroll(&self, user: &str, base64: &str) -> Result<(), String> {
        let path = self.path(user).ok_or("not a user id (expected a lowercase UUID)")?;
        let key = Zeroizing::new(STANDARD.decode(base64.trim()).map_err(|_| "the key is not base64")?);
        if key.len() != KEY_LEN {
            return Err(format!("the key is {} bytes long, expected {KEY_LEN}", key.len()));
        }
        fs::DirBuilder::new().recursive(true).mode(0o700).create(&self.dir).map_err(|e| e.to_string())?;
        let tmp = path.with_extension("new");
        // No PCRs: binding to the boot state would lose the key at every firmware or bootloader update.
        let mut child = Command::new(&self.systemd_creds)
            .arg("encrypt")
            .arg(format!("--name=bw-{user}"))
            .args(["--with-key=host+tpm2", "--tpm2-pcrs=", "-"])
            .arg(&tmp)
            .stdin(Stdio::piped())
            .spawn()
            .map_err(|e| format!("systemd-creds: {e}"))?;
        let written = child.stdin.take().expect("piped").write_all(&key);
        let ok = child.wait().is_ok_and(|s| s.success());
        if written.is_err() || !ok {
            let _ = fs::remove_file(&tmp);
            return Err("systemd-creds could not encrypt the key".into());
        }
        fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600))
            .and_then(|()| fs::rename(&tmp, &path))
            .map_err(|e| e.to_string())
    }

    pub fn forget(&self, user: &str) -> Result<(), String> {
        fs::remove_file(self.path(user).ok_or("not a user id")?).map_err(|e| e.to_string())
    }

    pub fn list(&self) -> Result<Vec<String>, String> {
        let names = fs::read_dir(&self.dir).map_err(|e| format!("{}: {e}", self.dir.display()))?;
        Ok(names
            .filter_map(|f| Some(f.ok()?.file_name().to_str()?.strip_suffix(".cred")?.to_string()))
            .filter(|u| is_user_id(u))
            .collect())
    }
}

#[cfg(test)]
mod tests {
    use super::is_user_id;

    #[test]
    fn only_plain_uuids_become_file_names() {
        assert!(is_user_id("6e5f3b2a-0c1d-4e8f-9a7b-112233445566"));
        for bad in [
            "",
            "../../../../../../../../../etc/shadow",
            "6E5F3B2A-0C1D-4E8F-9A7B-112233445566",
            "6e5f3b2a-0c1d-4e8f-9a7b-11223344556/",
            "6e5f3b2a00c1d-4e8f-9a7b-112233445566",
            "6e5f3b2a-0c1d-4e8f-9a7b-1122334455667",
        ] {
            assert!(!is_user_id(bad), "{bad}");
        }
    }
}
