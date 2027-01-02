//! Secrets on disk: one file each, encrypted by `systemd-creds` with the TPM and the host key.

use std::{
    fs,
    io::{ErrorKind, Read, Write},
    os::unix::fs::{DirBuilderExt, PermissionsExt},
    path::PathBuf,
    process::{Command, Stdio},
};

use zeroize::Zeroizing;

pub struct Store {
    pub dir: PathBuf,
    pub systemd_creds: PathBuf,
    /// Before the file's name in the name sealed into it, which stops one file from passing for another.
    pub prefix: &'static str,
}

/// Names become file names.
fn is_name(s: &str) -> bool {
    (1..=64).contains(&s.len()) && !s.starts_with('.') && s.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'z' | b'-' | b'.'))
}

impl Store {
    fn path(&self, name: &str) -> Result<PathBuf, String> {
        is_name(name).then(|| self.dir.join(format!("{name}.cred"))).ok_or("not a valid name".into())
    }

    pub fn has(&self, name: &str) -> bool {
        self.path(name).is_ok_and(|p| p.is_file())
    }

    /// Call only after the user approved. Anything longer than `max` is an error.
    pub fn read(&self, name: &str, max: usize) -> Result<Zeroizing<Vec<u8>>, String> {
        let path = self.path(name)?;
        let mut child = Command::new(&self.systemd_creds)
            .arg("decrypt")
            .arg(format!("--name={}{name}", self.prefix))
            .args([path.as_os_str(), "-".as_ref()])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .spawn()
            .map_err(|e| format!("systemd-creds: {e}"))?;
        // Its final size from the start: growing would leave copies behind. One spare byte, to notice a longer value.
        let mut buf = Zeroizing::new(vec![0u8; max + 1]);
        let mut out = child.stdout.take().expect("piped");
        let mut n = 0;
        while n < buf.len() {
            match out.read(&mut buf[n..]) {
                Ok(0) => break,
                Ok(k) => n += k,
                Err(e) if e.kind() == ErrorKind::Interrupted => {}
                Err(_) => break,
            }
        }
        drop(out);
        if !child.wait().is_ok_and(|s| s.success()) || n > max {
            return Err("the stored secret could not be decrypted".into());
        }
        buf.truncate(n);
        Ok(buf)
    }

    pub fn write(&self, name: &str, secret: &[u8]) -> Result<(), String> {
        let path = self.path(name)?;
        fs::DirBuilder::new().recursive(true).mode(0o700).create(&self.dir).map_err(|e| e.to_string())?;
        let tmp = path.with_extension("new");
        // No PCRs: binding to the boot state would lose the secret at every firmware or bootloader update.
        let mut child = Command::new(&self.systemd_creds)
            .arg("encrypt")
            .arg(format!("--name={}{name}", self.prefix))
            .args(["--with-key=host+tpm2", "--tpm2-pcrs=", "-"])
            .arg(&tmp)
            .stdin(Stdio::piped())
            .spawn()
            .map_err(|e| format!("systemd-creds: {e}"))?;
        let written = child.stdin.take().expect("piped").write_all(secret);
        let ok = child.wait().is_ok_and(|s| s.success());
        if written.is_err() || !ok {
            let _ = fs::remove_file(&tmp);
            return Err("systemd-creds could not encrypt the secret".into());
        }
        fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600))
            .and_then(|()| fs::rename(&tmp, &path))
            .map_err(|e| e.to_string())
    }

    pub fn remove(&self, name: &str) -> Result<(), String> {
        fs::remove_file(self.path(name)?).map_err(|e| e.to_string())
    }

    pub fn list(&self) -> Result<Vec<String>, String> {
        let names = fs::read_dir(&self.dir).map_err(|e| format!("{}: {e}", self.dir.display()))?;
        Ok(names.filter_map(|f| Some(f.ok()?.file_name().to_str()?.strip_suffix(".cred")?.to_string())).collect())
    }
}

#[cfg(test)]
mod tests {
    use super::is_name;

    #[test]
    fn names_stay_inside_the_folder() {
        assert!(is_name("vpn.password") && is_name("6e5f3b2a-0c1d-4e8f-9a7b-112233445566"));
        for bad in ["", ".", "..", "../x", "a/b", "A", "a b", "a\0", "ü", &"a".repeat(65)] {
            assert!(!is_name(bad), "{bad}");
        }
    }
}
