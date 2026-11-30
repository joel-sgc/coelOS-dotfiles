# AirDrop (modules/airdrop)

`services.airdrop.enable` runs [Owly](https://github.com/t4t5/owly), pinned by tag in `flake.nix`. With its CLI,
sending and receiving work with an iPhone on this machine's MT7925.

```
owly doctor                          # card mode and what blocks it
owly radio up                        # hold the radio (Ctrl-C releases it); needed by the three below
owly receive --dir ~/Downloads
owly browse
owly send --to "<phone name>" file
owly test-card                       # guided photo each way with an iPhone, writes a JSON report
```

The iPhone must have AirDrop set to "Everyone for 10 minutes".

## Constraints

- The MT7925 runs in **shared** mode: the access point must be on channel **6, 44 or 149**. On a dual-band network,
  pin the connection to 5 GHz: `nmcli connection modify "<name>" 802-11-wireless.band a`, then reconnect
  (`... band ""` undoes it).
- Wi-Fi stays up during a session, but Owly **reconnects it when the session ends** (mt76 firmware bug: the station
  stops receiving after the monitor interface is removed). The outage is about 1.5 s; once, the Quickshell panel
  kept showing "disconnected" for a while afterwards (cause unknown, F4 reloads the shell).
- The radio is shared with Miracast (`modules/miracast`); don't run both at once.
- The HIP report (`modules/globalprotect`) only checks that the firewall service is active, so zones don't affect it.
- After a rebuild, check the zone loaded: `firewall-cmd --info-zone=owly`.

## The share backend (`bridge/`)

`coel-airdrop` plugs AirDrop into `modules/share` (design: `example/Share.dc.html`). It is a Rust crate built against
the flake's Owly sources, so bumping the tag may need API fixes and a new `bridge/Cargo.lock` (copy `owly/` beside a
copy of `bridge/` and run cargo there). Its unit tests run when it builds (check `airdrop-bridge`).

- The radio is up while discovering, **2 minutes** after (to limit Wi-Fi reconnects), while "everyone" visibility
  lasts (10 minutes) and while transfers or prompts are open.
- Incoming prompts hold for 30 s (the spec suggests 15; senders wait about 45).
- On a wrong channel it offers to move to an access point of the same network on 149, 44 or 6 (`wifi.rs`). Only
  on a button press. `nmcli connection up ... ap <bssid>` alone does **not** work with several access points (the
  supplicant picks its own), so the profile is pinned with `--temporary` for that one activation and put back. The
  saved profile never changes, so ending a session may reconnect on another channel.
- owlyd keeps a session up when Wi-Fi changes channel, leaving the radio deaf; the bridge watches the frequency and
  ends the session (`check_channel`).
- Owly's probe lists problems as `missing: [{id, say}]`; the channel case is recognised by its sentence.
- **Always asks**, also for your own devices.
- While Quick Share transfers, the hub holds this backend off the card (`hold`).
- Owly runs on this one card in shared mode; the design's OpenDrop/OWL on a second adapter was not used.
- Not yet verified with an iPhone through the share UI (only through the `owly` CLI).
