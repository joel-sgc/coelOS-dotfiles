//! Finding receivers on awdl0, as `owly browse` does: `/Discover` at each AWDL
//! peer the radio hears (an iPhone's mDNS doesn't reach awdl0), and mDNS for
//! those that do announce.

use std::collections::{HashMap, HashSet};
use std::net::SocketAddrV6;
use std::sync::Arc;
use std::time::{Duration, Instant};

use owly_airdrop::driver::mdns::Mdns;
use owly_airdrop::driver::sender::Sender;
use owly_airdrop::proto::mdns::{BrowseEvent, RECEIVER_FLAGS, SUPPORTS_DVZIP};
use owly_awdl::MacAddr;
use owlyd::api::RadioProxy;
use tokio::sync::mpsc::UnboundedSender;
use tokio::task::JoinSet;
use tokio::time::{sleep, timeout};

use crate::Message;
use crate::radio::Link;

/// Apple's receivers listen here; an AWDL peer with no mDNS is tried on it.
const AIRDROP_PORT: u16 = 8770;
/// A receiver not heard for this long is gone.
const LOST_AFTER: Duration = Duration::from_secs(20);
/// Most peers asked at once.
const MAX_ASKING: usize = 8;

#[derive(Debug, Clone)]
pub struct Found {
    pub name: String,
    pub model: String,
    pub addr: SocketAddrV6,
    pub flags: u32,
}

/// Runs until aborted.
pub async fn run(radio: RadioProxy<'static>, link: Link, sender: Arc<Sender>, out: UnboundedSender<Message>) {
    let by_mdns = mdns(link.index, sender.clone(), out.clone());
    let by_peers = peers(radio, link, sender, out);
    tokio::join!(by_mdns, by_peers);
}

async fn mdns(index: u32, sender: Arc<Sender>, out: UnboundedSender<Message>) {
    let mut browse = match Mdns::new(index).browse().await {
        Ok(b) => b,
        Err(e) => return eprintln!("not browsing mDNS: {e}"),
    };
    while let Some(event) = browse.events.recv().await {
        let BrowseEvent::Found(found) = event else { continue };
        let addr = SocketAddrV6::new(found.addr, found.port, 0, index);
        if let Ok(Ok(Some(r))) = timeout(Duration::from_secs(5), sender.discover(addr)).await {
            let _ = out.send(Message::Found(Found {
                name: r.computer_name,
                model: r.model_name.unwrap_or_default(),
                addr,
                flags: found.flags,
            }));
        }
    }
}

async fn peers(radio: RadioProxy<'static>, link: Link, sender: Arc<Sender>, out: UnboundedSender<Message>) {
    // Answers by MAC, with when the radio last heard it.
    let mut known: HashMap<MacAddr, (Found, Instant)> = HashMap::new();
    // Peers being asked, side by side: a silent one mustn't delay the rest.
    let mut asking: HashSet<MacAddr> = HashSet::new();
    let mut asks = JoinSet::new();
    loop {
        let heard: HashSet<MacAddr> = radio
            .peers()
            .await
            .unwrap_or_default()
            .iter()
            .filter_map(|p| p.get("mac")?.downcast_ref::<String>().ok()?.parse().ok())
            .collect();
        for mac in heard {
            if let Some((found, seen)) = known.get_mut(&mac) {
                *seen = Instant::now();
                let _ = out.send(Message::Found(found.clone()));
            } else if asking.len() < MAX_ASKING && asking.insert(mac) {
                let sender = sender.clone();
                let addr = SocketAddrV6::new(mac.link_local(), AIRDROP_PORT, 0, link.index);
                asks.spawn(async move { (mac, ask(&sender, addr).await) });
            }
        }
        while let Some(Ok((mac, answer))) = asks.try_join_next() {
            asking.remove(&mac);
            if let Some(found) = answer {
                let _ = out.send(Message::Found(found.clone()));
                known.insert(mac, (found, Instant::now()));
            }
        }
        known.retain(|_, (_, seen)| seen.elapsed() < LOST_AFTER);
        sleep(Duration::from_millis(700)).await;
    }
}

/// A phone opens its port only once the BLE advert has woken it, so silent and
/// refusing peers are asked again in a later round.
async fn ask(sender: &Sender, addr: SocketAddrV6) -> Option<Found> {
    let Ok(Ok(Some(r))) = timeout(Duration::from_secs(3), sender.discover(addr)).await else {
        return None;
    };
    Some(Found {
        name: r.computer_name,
        model: r.model_name.unwrap_or_default(),
        addr,
        flags: RECEIVER_FLAGS | SUPPORTS_DVZIP,
    })
}

/// The tile icon for what a receiver says it is.
pub fn kind(model: &str, name: &str) -> &'static str {
    let text = format!("{model} {name}").to_lowercase();
    if text.contains("ipad") {
        "tablet"
    } else if text.contains("macbook") {
        "laptop"
    } else if text.contains("iphone") {
        "phone"
    } else if text.contains("mac") {
        "desktop"
    } else {
        "phone"
    }
}

#[cfg(test)]
mod tests {
    use super::kind;

    #[test]
    fn kinds_come_from_the_model_or_the_name() {
        assert_eq!(kind("iPad14,3", "Sam"), "tablet");
        assert_eq!(kind("MacBookAir10,1", "Maya"), "laptop");
        assert_eq!(kind("Macmini9,1", "mini"), "desktop");
        assert_eq!(kind("iPhone17,1", "Kidz"), "phone");
        assert_eq!(kind("", "Kidz Bop Karen"), "phone");
    }
}
