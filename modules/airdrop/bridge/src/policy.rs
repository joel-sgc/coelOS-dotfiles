//! When the radio is wanted. Releasing it makes Owly reconnect Wi-Fi, so it
//! lingers after discovery ends.

use std::time::{Duration, Instant};

/// How long the radio stays up after discovery is turned off.
pub const GRACE: Duration = Duration::from_secs(120);
/// "Everyone for 10 minutes", as on an iPhone.
pub const VISIBLE_FOR: Duration = Duration::from_secs(600);

#[derive(Debug, Default)]
pub struct Want {
    pub discovering: bool,
    pub grace_until: Option<Instant>,
    pub visible_until: Option<Instant>,
    /// Sends not finished, including those still looking for their device.
    pub sends: usize,
    /// Prompts unanswered and uploads under way.
    pub receives: usize,
    /// Another network's transfer has the Wi-Fi card.
    pub held: bool,
}

impl Want {
    pub fn discover(&mut self, on: bool, now: Instant) {
        if on {
            self.grace_until = None;
        } else if self.discovering {
            self.grace_until = Some(now + GRACE);
        }
        self.discovering = on;
    }

    pub fn visible(&self, now: Instant) -> bool {
        self.visible_until.is_some_and(|t| now < t)
    }

    pub fn radio(&self, now: Instant) -> bool {
        // Held, only our own transfers keep it: releasing at once means Wi-Fi
        // reconnects before the other transfer gets going, not during it.
        if self.held {
            return self.sends > 0 || self.receives > 0;
        }
        self.discovering
            || self.grace_until.is_some_and(|t| now < t)
            || self.visible(now)
            || self.sends > 0
            || self.receives > 0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_radio_lingers_for_the_grace_period() {
        let t = Instant::now();
        let mut w = Want::default();
        assert!(!w.radio(t));
        w.discover(true, t);
        assert!(w.radio(t));
        w.discover(false, t);
        assert!(w.radio(t + GRACE - Duration::from_secs(1)));
        assert!(!w.radio(t + GRACE));
    }

    #[test]
    fn turning_off_what_was_never_on_starts_nothing() {
        let t = Instant::now();
        let mut w = Want::default();
        w.discover(false, t);
        assert!(!w.radio(t));
    }

    #[test]
    fn held_off_the_card_only_a_transfer_keeps_the_radio() {
        let t = Instant::now();
        let mut w = Want { visible_until: Some(t + VISIBLE_FOR), held: true, ..Want::default() };
        w.discover(true, t);
        assert!(!w.radio(t));
        w.receives = 1;
        assert!(w.radio(t));
        w.receives = 0;
        w.held = false;
        assert!(w.radio(t));
    }

    #[test]
    fn visibility_and_transfers_keep_it_up() {
        let t = Instant::now();
        let mut w = Want { visible_until: Some(t + VISIBLE_FOR), ..Want::default() };
        assert!(w.radio(t) && w.visible(t));
        assert!(!w.radio(t + VISIBLE_FOR));
        w.sends = 1;
        assert!(w.radio(t + VISIBLE_FOR));
        w.sends = 0;
        w.receives = 1;
        assert!(w.radio(t + VISIBLE_FOR));
    }
}
