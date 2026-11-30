//! owlyd's radio: whether it can come up, a lease on it, and giving Wi-Fi back.

use std::net::Ipv6Addr;
use std::process::Stdio;

use owlyd::api::{self, LinkInfo, RadioProxy};
use tokio::process::Command;

/// A lease that is up.
#[derive(Clone)]
pub struct Link {
    pub lease: u64,
    pub index: u32,
    pub addr: Ipv6Addr,
    pub announce: Option<owly_radio::radio::Announce>,
    /// The Wi-Fi connections that were up before, to restore.
    pub wifi: Vec<(String, String)>,
}

pub async fn connect() -> Result<RadioProxy<'static>, String> {
    let conn = api::connect(None).await.map_err(|e| format!("no system bus: {e}"))?;
    api::radio(&conn).await.map_err(|e| format!("owlyd can't be reached: {e}"))
}

/// Why the radio couldn't come up right now, in a few words. `None` if it can.
pub async fn blocker(radio: &RadioProxy<'static>) -> Option<String> {
    match radio.probe().await {
        Ok(report) => blocker_in(&report),
        Err(_) => Some("owly is not running".into()),
    }
}

fn blocker_in(report: &str) -> Option<String> {
    let Ok(report) = serde_json::from_str::<serde_json::Value>(report) else {
        return Some("owly gave no report".into());
    };
    let missing: Vec<&str> = report["missing"]
        .as_array()
        .map(|a| a.iter().filter_map(|m| m.as_str()).collect())
        .unwrap_or_default();
    let channel = report["channel"].as_u64();
    if missing.is_empty() {
        return None;
    }
    Some(match channel {
        None => "no Wi-Fi".into(),
        Some(c) if ![6, 44, 149].contains(&c) => format!("needs channel 6, 44 or 149 (on {c})"),
        Some(_) => missing[0].chars().take(60).collect(),
    })
}

pub async fn acquire(radio: &RadioProxy<'static>) -> Result<Link, String> {
    let wifi = active_wifi().await;
    let (lease, dict) = radio.acquire(0).await.map_err(|e| match api::api_error(&e) {
        Some((_, message)) => message,
        None => e.to_string(),
    })?;
    let info = LinkInfo::from_dict(&dict).ok_or("owlyd gave no link")?;
    let addr = info
        .address
        .parse()
        .map_err(|_| format!("bad address {}", info.address))?;
    Ok(Link { lease, index: info.index, addr, announce: info.announce, wifi })
}

/// Releases the lease and, as this user, brings back any connection owlyd
/// didn't (as owly-cli does: a keyring password is only handed to its user).
pub async fn release(radio: &RadioProxy<'static>, link: &Link) {
    if let Err(e) = radio.release(link.lease).await {
        eprintln!("release: {e}");
    }
    restore(&link.wifi).await;
}

pub async fn restore(before: &[(String, String)]) {
    if before.is_empty() {
        return;
    }
    let now = active_wifi().await;
    for (uuid, device) in before.iter().filter(|c| !now.contains(c)) {
        let _ = Command::new("nmcli")
            .args(["-w", "10", "connection", "up", "uuid", uuid, "ifname", device])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .await;
    }
}

/// (UUID, device) of the Wi-Fi connections NetworkManager has up.
async fn active_wifi() -> Vec<(String, String)> {
    let output = Command::new("nmcli")
        .args(["-t", "-f", "UUID,TYPE,DEVICE", "connection", "show", "--active"])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .await;
    match output {
        Ok(o) if o.status.success() => parse_wifi(&String::from_utf8_lossy(&o.stdout)),
        _ => Vec::new(),
    }
}

fn parse_wifi(text: &str) -> Vec<(String, String)> {
    text.lines()
        .filter_map(|line| match line.split(':').collect::<Vec<_>>()[..] {
            [uuid, "802-11-wireless", device] if !device.is_empty() => Some((uuid.into(), device.into())),
            _ => None,
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nothing_missing_means_ready() {
        assert_eq!(blocker_in(r#"{"missing":[],"channel":149}"#), None);
    }

    #[test]
    fn the_reason_names_the_channel_or_the_lack_of_wifi() {
        assert_eq!(
            blocker_in(r#"{"missing":["x"],"channel":2}"#).unwrap(),
            "needs channel 6, 44 or 149 (on 2)"
        );
        assert_eq!(blocker_in(r#"{"missing":["x"]}"#).unwrap(), "no Wi-Fi");
        assert_eq!(blocker_in(r#"{"missing":["BlueZ"],"channel":6}"#).unwrap(), "BlueZ");
        assert!(blocker_in("junk").is_some());
    }

    #[test]
    fn only_wifi_connections_count() {
        let text = "a:802-11-wireless:wlp1s0\nb:802-3-ethernet:eth0\nc:802-11-wireless:\n";
        assert_eq!(parse_wifi(text), [("a".to_string(), "wlp1s0".to_string())]);
    }
}
