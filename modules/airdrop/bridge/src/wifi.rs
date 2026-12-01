//! Moving this laptop to an access point AirDrop can share: same network name,
//! on channel 6, 44 or 149. Only ever on the user's say-so (it reconnects
//! Wi-Fi).

use std::process::Stdio;

use tokio::process::Command;

/// Owly's channels as frequencies, best first (5 GHz before 2.4). Frequencies,
/// because 6 GHz reuses the channel numbers.
const USABLE: [(u32, u32); 3] = [(5745, 149), (5220, 44), (2437, 6)];
/// nmcli's signal (0-100) below which a switch isn't worth offering.
const MIN_SIGNAL: u32 = 25;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Candidate {
    pub bssid: String,
    pub channel: u32,
}

/// One line of `nmcli -t`: fields split at ':', with '\:' and '\\' inside them.
fn fields(line: &str) -> Vec<String> {
    let mut out = vec![String::new()];
    let mut chars = line.chars();
    while let Some(c) = chars.next() {
        match c {
            ':' => out.push(String::new()),
            '\\' => out.last_mut().expect("never empty").extend(chars.next()),
            c => out.last_mut().expect("never empty").push(c),
        }
    }
    out
}

/// `IN-USE,BSSID,SSID,FREQ,SIGNAL` lines, split.
fn rows(scan: &str) -> Vec<Vec<String>> {
    scan.lines().map(fields).filter(|f| f.len() == 5).collect()
}

/// The access point to move to: one of the network in use, on the best usable
/// channel, strongest first. Those in `failed` (oldest failure first) come
/// after all others.
fn pick(scan: &str, failed: &[String]) -> Option<Candidate> {
    let rows = rows(scan);
    let current = rows.iter().find(|f| f[0] == "*")?[2].clone();
    if current.is_empty() {
        return None;
    }
    rows.iter()
        .filter(|f| f[0] != "*" && f[2] == current)
        .filter_map(|f| {
            let freq: u32 = f[3].split_whitespace().next()?.parse().ok()?;
            let rank = USABLE.iter().position(|(usable, _)| *usable == freq)?;
            let signal: u32 = f[4].parse().ok()?;
            (signal >= MIN_SIGNAL).then(|| (rank, u32::MAX - signal, Candidate { bssid: f[1].clone(), channel: USABLE[rank].1 }))
        })
        .min_by_key(|(rank, weakness, c)| (failed.iter().position(|b| *b == c.bssid).map_or(0, |i| i + 1), *rank, *weakness))
        .map(|(_, _, c)| c)
}

async fn nmcli(args: &[&str]) -> Result<String, String> {
    let out = Command::new("nmcli")
        .args(args)
        .stdin(Stdio::null())
        .output()
        .await
        .map_err(|e| e.to_string())?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    } else {
        Err(String::from_utf8_lossy(&out.stderr).trim().to_string())
    }
}

async fn scan(rescan: &str) -> Result<String, String> {
    nmcli(&["-t", "-f", "IN-USE,BSSID,SSID,FREQ,SIGNAL", "device", "wifi", "list", "--rescan", rescan]).await
}

/// Whether NetworkManager has the Wi-Fi radio switched off.
pub async fn disabled() -> bool {
    nmcli(&["radio", "wifi"]).await.is_ok_and(|s| s.trim() == "disabled")
}

pub async fn enable() -> Result<(), String> {
    nmcli(&["radio", "wifi", "on"]).await.map(|_| ())
}

/// An access point we could move to now, if the scan knows one.
pub async fn candidate(failed: &[String]) -> Option<Candidate> {
    pick(&scan("auto").await.ok()?, failed)
}

/// The profile's own access point lock, kept in memory only: never saved.
async fn pin(uuid: &str, bssid: &str) -> Result<(), String> {
    nmcli(&["connection", "modify", "--temporary", "uuid", uuid, "802-11-wireless.bssid", bssid]).await.map(|_| ())
}

/// The frequency (MHz) of the access point in use.
fn frequency(scan: &str) -> Option<u32> {
    rows(scan).iter().find(|f| f[0] == "*")?[3].split_whitespace().next()?.parse().ok()
}

/// As `frequency`, now; `None` while not connected.
pub async fn station() -> Option<u32> {
    frequency(&scan("no").await.ok()?)
}

/// A radio session keeps the channel it started on, so a station that is now
/// elsewhere leaves it deaf. Not knowing (a reconnect in progress) isn't a move.
pub fn moved(started: Option<u32>, now: Option<u32>) -> bool {
    matches!((started, now), (Some(a), Some(b)) if a != b)
}

fn on(scan: &str, bssid: &str) -> bool {
    rows(scan).iter().any(|f| f[0] == "*" && f[1].eq_ignore_ascii_case(bssid))
}

/// Reconnects the current profile to that access point. `connection up ... ap`
/// alone lets the supplicant choose any access point of the network, so the
/// profile is pinned for this one activation and then put back; a later
/// reconnect may choose another channel again.
pub async fn switch(to: &Candidate) -> Result<(), String> {
    let (uuid, device) = crate::radio::active_wifi().await.into_iter().next().ok_or("no Wi-Fi connection")?;
    let before = nmcli(&["-e", "no", "-g", "802-11-wireless.bssid", "connection", "show", "uuid", &uuid]).await?;
    pin(&uuid, &to.bssid).await?;
    let up = ["-w", "20", "connection", "up", "uuid", &uuid, "ifname", &device];
    let moved = nmcli(&up).await;
    if let Err(e) = pin(&uuid, before.trim()).await {
        eprintln!("couldn't unpin the access point: {e}");
    }
    if let Err(e) = moved {
        // Don't leave the user offline.
        let _ = nmcli(&up).await;
        return Err(e);
    }
    match on(&scan("no").await?, &to.bssid) {
        true => Ok(()),
        false => Err("the card went to another access point".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(used: &str, bssid: &str, ssid: &str, freq: u32, signal: u32) -> String {
        format!("{used}:{}:{ssid}:{freq} MHz:{signal}", bssid.replace(':', "\\:"))
    }

    #[test]
    fn terse_fields_keep_their_colons() {
        assert_eq!(fields(r"*:AA\:BB:a\\b\:c:"), ["*", "AA:BB", r"a\b:c", ""]);
    }

    #[test]
    fn the_same_network_on_the_best_channel() {
        let scan = [
            row("*", "00:01", "Home", 2417, 80),
            row("", "00:02", "Home", 2437, 90),
            row("", "00:03", "Home", 5745, 40),
            row("", "00:04", "Home", 5745, 60),
            row("", "00:05", "Neighbour", 5745, 99),
            row("", "00:06", "Home", 5180, 99),
        ]
        .join("\n");
        assert_eq!(pick(&scan, &[]), Some(Candidate { bssid: "00:04".into(), channel: 149 }));
        assert!(on(&scan, "00:01"));
        assert!(!on(&scan, "00:04"));
    }

    #[test]
    fn a_failed_access_point_waits_its_turn() {
        let scan = [row("*", "1", "Home", 2417, 80), row("", "2", "Home", 5745, 60), row("", "3", "Home", 5220, 60)].join("\n");
        let next = |failed: &[&str]| pick(&scan, &failed.iter().map(|b| b.to_string()).collect::<Vec<_>>()).unwrap().bssid;
        assert_eq!(next(&["2"]), "3");
        // Both failed: the one that failed longest ago.
        assert_eq!(next(&["2", "3"]), "2");
        assert_eq!(next(&["3", "2"]), "3");
    }

    #[test]
    fn leaving_the_channel_is_a_move() {
        assert_eq!(frequency(&row("*", "1", "Home", 5745, 80)), Some(5745));
        assert_eq!(frequency(&row("", "1", "Home", 5745, 80)), None);
        assert!(moved(Some(5745), Some(5320)));
        assert!(!moved(Some(5745), Some(5745)));
        assert!(!moved(Some(5745), None));
        assert!(!moved(None, Some(5320)));
    }

    #[test]
    fn nothing_to_offer() {
        // Too weak, a 6 GHz channel 149, another network, or not connected.
        let scan = [row("*", "1", "Home", 2417, 80), row("", "2", "Home", 5745, 10), row("", "3", "Home", 6695, 90), row("", "4", "Cafe", 5745, 90)].join("\n");
        assert_eq!(pick(&scan, &[]), None);
        assert_eq!(pick(&row("", "2", "Home", 5745, 90), &[]), None);
        assert_eq!(pick("", &[]), None);
    }
}
