# AirPlay (modules/airplay)

Mirror the screen (and audio) to AirPlay receivers: `coel-airplay`.

```
coel-airplay scan                                # what is on the network (mDNS _airplay._tcp)
coel-airplay cast "Roku Express"                  # pick what to share, then it mirrors to the device
coel-airplay cast 192.168.0.168 --pin 7368        # by address, with the pairing PIN shown on the receiver
coel-airplay status | stop | logs
```

NixOS: `services.airplay.enable = true;` (needs `services.avahi.enable`).

## Status: verified on a real receiver

Unlike `modules/gcast` (mock-tested only, no Cast device owned), this has streamed real screen + audio to a Roku
Express, repeatedly, through this module's own `coel-airplay cast` path -- not just the raw `doubletake` binary.

## How it works

[doubletake](https://github.com/omarroth/doubletake) (`package.nix`) is a real AirPlay 2 sender: it does its own
screen capture (xdg-desktop-portal/PipeWire), HAP pairing, and AirPlay/RTSP protocol work. It embeds Apple's
FairPlay tables/keys to interoperate with real receivers -- a legal grey area, used here deliberately (the same
call already made for the campus AirMedia trial, see memory). This module doesn't touch any of that; it only:

1. Discovers receivers (`engine/discover.py`, mDNS `_airplay._tcp` via avahi) and tells which ones doubletake has
   already paired with, by checking its credentials file (`~/.config/doubletake/credentials.json`, keyed by the
   receiver's `deviceid` MAC from its TXT record).
2. Wraps doubletake in a JSON-status-file contract (`engine/airplay_engine.py`) so the Quickshell Cast tab can
   poll one shape across all three protocols, the same as gcast/miracast already do
   (`$XDG_RUNTIME_DIR/airplay-source.json`, `state`: connecting / need-pin / streaming / ended / error).
3. `ctl/airplay_ctl.py` (`coel-airplay`) starts the engine as a transient `systemd-run --user` unit and polls that
   file, the same shape as `gcast_ctl.py`.

Pairing: the receiver only shows a PIN once doubletake actually starts a pairing attempt (unlike Miracast's WPS,
which shows one on selection). The engine watches for doubletake's `"Enter the PIN shown on the receiver"` line --
that means the PIN is already on screen -- writes `state: need-pin`, and kills that attempt rather than let it
fail on the inevitable empty-stdin error. A second `cast ... --pin <code>` sets `DOUBLETAKE_CODE` and completes
pairing; doubletake's own file-backed credential cache means every later cast to that receiver skips pairing.

`-hwaccel openh264` is forced rather than doubletake's own `-hwaccel auto`: auto picks the VAAPI encoder
(`vah264enc`) on this machine, which was the less reliable path in testing. openh264 (software encode, VA only
for scaling) was the one that stayed reliable across every real-device test.

## Layout

```
modules/airplay/
  package.nix            doubletake (buildGoModule, github.com/omarroth/doubletake)
  default.nix             services.airplay, coel-airplay wrapper
  engine/discover.py       avahi browse + parsing of _airplay._tcp, paired() against doubletake's credentials file
  engine/airplay_engine.py doubletake subprocess -> JSON status file
  ctl/airplay_ctl.py       coel-airplay
```

Tests live in the repo-level `tests/airplay/` (see `tests/README.md`): `test_discover.py` (TXT/browse parsing,
using a real captured Roku advertisement as a fixture) and `test_engine.py` (the engine's log-line state machine,
fed canned doubletake output, no real binary or receiver needed).

## Known bug: aspect-ratio borders (left unfixed on purpose)

When the captured screen's aspect ratio doesn't match the receiver's (common: this machine's portal capture came
back 2256x1504, a Roku reports 1920x1080), doubletake's own GStreamer pipeline construction (`capture.go`) gets it
wrong two different ways depending on the encoder path:

- VAAPI hardware encode (`vah264enc`, `-hwaccel auto`'s pick here): its `vapostproc` stage pads with zero NV12,
  which decodes as **green** bars instead of black -- already noted in doubletake's own source comments.
- Software encode (`-hwaccel openh264`/`none`, the default here): the stage after it pins `pixel-aspect-ratio=1/1`
  together with an exact `width=1920,height=1080`, which leaves `videoscale add-borders=true` no PAR freedom to
  pad with -- so it **stretches** the image edge-to-edge instead of letterboxing.

Neither is fixable from this module's side (CLI flags); a real fix needs patching doubletake's own caps
construction upstream. Cosmetic only, not blocking.

## Known friction: the screen-share picker's timing

Casting via `coel-airplay cast --source portal` (the default) goes through the same xdg-desktop-portal screencast
flow as gcast/miracast's portal source. Each `systemd-run --user` invocation can be a fresh requester identity to
the portal, so a "Share your screen" picker may pop up that needs a click -- and doubletake has its own internal
~27-30s deadline waiting for that response, tighter than some reaction times. Not a bug to fix here (shared by
every portal-based cast path in this repo); just something to expect.

## Possible next steps

A profile system like Miracast's (`sinkProfiles`) for per-receiver quirks, and patching/upstreaming a fix for the
aspect-ratio bug above if it turns out to matter in practice.
