//! Sign-in codes as authenticator apps make them (RFC 6238: SHA-1, 6 digits, 30 seconds).

use hmac::{Hmac, Mac};
use sha1::Sha1;
use zeroize::Zeroizing;

/// Base32, in the groups and case websites show it in. At least 80 bits, the shortest seed in use.
pub fn decode(text: &str) -> Option<Zeroizing<Vec<u8>>> {
    let mut out = Zeroizing::new(Vec::with_capacity(text.len()));
    let (mut acc, mut bits) = (0u32, 0);
    for c in text.trim_end_matches(|c: char| c == '=' || c.is_whitespace()).chars() {
        let v = match c.to_ascii_uppercase() {
            c @ 'A'..='Z' => c as u32 - 'A' as u32,
            c @ '2'..='7' => c as u32 - '2' as u32 + 26,
            c if c.is_whitespace() || c == '-' => continue,
            _ => return None,
        };
        acc = (acc << 5 | v) & 0xfff;
        bits += 5;
        if bits >= 8 {
            bits -= 8;
            out.push((acc >> bits) as u8);
        }
    }
    (out.len() >= 10).then_some(out)
}

pub fn code(seed: &[u8], unix_time: u64) -> String {
    let mut mac = Hmac::<Sha1>::new_from_slice(seed).expect("any length");
    mac.update(&(unix_time / 30).to_be_bytes());
    let hash = mac.finalize().into_bytes();
    let at = (hash[19] & 15) as usize;
    let n = u32::from_be_bytes([hash[at], hash[at + 1], hash[at + 2], hash[at + 3]]) & 0x7fff_ffff;
    format!("{:06}", n % 1_000_000)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// RFC 6238, appendix B (its 8 digits cut to 6).
    #[test]
    fn matches_the_rfc() {
        let seed = decode("GEZD GNBV GY3T QOJQ gezd gnbv gy3t qojq").unwrap();
        assert_eq!(&seed[..], b"12345678901234567890");
        for (time, expected) in [(59, "287082"), (1111111109, "081804"), (1111111111, "050471"), (1234567890, "005924"), (20000000000, "353130")] {
            assert_eq!(code(&seed, time), expected);
        }
    }

    #[test]
    fn only_real_seeds() {
        assert!(decode("JBSWY3DPEHPK3PXP").is_some());
        assert!(decode("JBSWY3DPEHPK3PXP====\n").is_some());
        for bad in ["", "JBSWY3DP", "JBSWY3DPEHPK3PX1", "123456", "JBSWY3DPEHPK3PXPü"] {
            assert!(decode(bad).is_none(), "{bad}");
        }
    }
}
