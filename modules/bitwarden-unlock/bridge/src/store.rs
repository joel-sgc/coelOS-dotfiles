//! Vault keys on disk, one per Bitwarden account.

use std::path::PathBuf;

use base64::{Engine, engine::general_purpose::STANDARD};
use zeroize::Zeroizing;

/// AES-256 key + HMAC key.
pub const KEY_LEN: usize = 64;

pub struct Store(coel_guard::store::Store);

/// The id comes from the browser and becomes a file name: only a plain UUID passes.
fn is_user_id(s: &str) -> bool {
    s.len() == 36
        && s.bytes().enumerate().all(|(i, b)| match i {
            8 | 13 | 18 | 23 => b == b'-',
            _ => matches!(b, b'0'..=b'9' | b'a'..=b'f'),
        })
}

impl Store {
    pub fn new(dir: PathBuf, systemd_creds: PathBuf) -> Self {
        Self(coel_guard::store::Store { dir, systemd_creds, prefix: "bw-" })
    }

    pub fn has(&self, user: &str) -> bool {
        is_user_id(user) && self.0.has(user)
    }

    /// The key as the base64 the extension expects. Call only after the user approved.
    pub fn key(&self, user: &str) -> Result<Zeroizing<String>, String> {
        if !is_user_id(user) {
            return Err("not a user id".into());
        }
        let key = self.0.read(user, KEY_LEN)?;
        if key.len() != KEY_LEN {
            return Err("the stored key has the wrong length".into());
        }
        Ok(Zeroizing::new(STANDARD.encode(&*key)))
    }

    pub fn enroll(&self, user: &str, base64: &str) -> Result<(), String> {
        if !is_user_id(user) {
            return Err("not a user id (expected a lowercase UUID)".into());
        }
        let key = Zeroizing::new(STANDARD.decode(base64.trim()).map_err(|_| "the key is not base64")?);
        if key.len() != KEY_LEN {
            return Err(format!("the key is {} bytes long, expected {KEY_LEN}", key.len()));
        }
        self.0.write(user, &key)
    }

    pub fn forget(&self, user: &str) -> Result<(), String> {
        if !is_user_id(user) {
            return Err("not a user id".into());
        }
        self.0.remove(user)
    }

    pub fn list(&self) -> Result<Vec<String>, String> {
        Ok(self.0.list()?.into_iter().filter(|u| is_user_id(u)).collect())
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
