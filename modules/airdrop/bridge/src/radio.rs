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

/// Why the radio couldn't come up right now.
#[derive(Debug, Clone, PartialEq)]
pub struct Blocker {
    /// In a few words, for the UI.
    pub why: String,
    /// The access point's channel is the problem: moving to another may help.
    pub channel: bool,
}

pub async fn blocker(radio: &RadioProxy<'static>) -> Option<Blocker> {
    match radio.probe().await {
        Ok(report) => blocker_in(&report),
        Err(_) => Some(Blocker { why: "owly is not running".into(), channel: false }),
    }
}

/// Owly's report lists what stands in the way as `missing: [{id, say}]`.
fn blocker_in(report: &str) -> Option<Blocker> {
    let other = |why: &str| Some(Blocker { why: why.into(), channel: false });
    let Ok(report) = serde_json::from_str::<serde_json::Value>(report) else {
        return other("owly gave no report");
    };
    let say = match report["missing"].as_array().and_then(|m| m.first()) {
        Some(m) => m["say"].as_str().unwrap_or("owly can't use the card"),
        None => return None,
    };
    if say.contains("isn't connected") {
        return other("no Wi-Fi");
    }
    if say.contains("can only share channel") {
        // "Your Wi-Fi network is on 2417 MHz, but ..."
        let mhz = say.split_whitespace().zip(say.split_whitespace().skip(1)).find(|(_, unit)| unit.starts_with("MHz"));
        let on = mhz.map(|(n, _)| format!(" (on {n} MHz)")).unwrap_or_default();
        return Some(Blocker { why: format!("needs channel 6, 44 or 149{on}"), channel: true });
    }
    other(&say.chars().take(60).collect::<String>())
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
pub async fn active_wifi() -> Vec<(String, String)> {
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

    /// The shape owlyd really sends.
    fn report(say: &str) -> String {
        format!(r#"{{"missing":[{{"id":"radio","say":"{say}"}}]}}"#)
    }

    #[test]
    fn nothing_missing_means_ready() {
        assert_eq!(blocker_in(r#"{"missing":[],"channel":149}"#), None);
    }

    #[test]
    fn a_wrong_channel_is_recognised() {
        let b = blocker_in(&report("Your Wi-Fi network is on 2417 MHz, but AirDrop can only share channel 6, 44 or 149 with it. Moving the router to one of those makes this work.")).unwrap();
        assert_eq!((b.why.as_str(), b.channel), ("needs channel 6, 44 or 149 (on 2417 MHz)", true));
    }

    #[test]
    fn other_problems_offer_no_switch() {
        let b = blocker_in(&report("Wi-Fi isn't connected, and AirDrop shares its channel. Connect to Wi-Fi first.")).unwrap();
        assert_eq!((b.why.as_str(), b.channel), ("no Wi-Fi", false));
        assert_eq!(blocker_in(&report("BlueZ")).unwrap().why, "BlueZ");
        assert!(!blocker_in("junk").unwrap().channel);
    }

    #[test]
    fn only_wifi_connections_count() {
        let text = "a:802-11-wireless:wlp1s0\nb:802-3-ethernet:eth0\nc:802-11-wireless:\n";
        assert_eq!(parse_wifi(text), [("a".to_string(), "wlp1s0".to_string())]);
    }
}
