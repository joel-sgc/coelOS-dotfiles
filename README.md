<div align="center">

<img src="home/quickshell/assets/coelos-wordmark.png" alt="coelOS" width="420">

**A flake-based NixOS desktop with its own shell, login system and casting stack.**

Hyprland underneath, a hand-written Quickshell environment on top, one One Dark palette from boot splash to TTY.

[![NixOS 26.05](https://img.shields.io/badge/NixOS-26.05-61afef?style=for-the-badge&logo=nixos&logoColor=white&labelColor=282c34)](https://nixos.org)
[![Hyprland](https://img.shields.io/badge/Hyprland-patched-2bbac5?style=for-the-badge&labelColor=282c34)](https://hypr.land)
[![Quickshell](https://img.shields.io/badge/Quickshell-QML-89ca78?style=for-the-badge&logo=qt&logoColor=white&labelColor=282c34)](https://quickshell.org)
[![Home Manager](https://img.shields.io/badge/Home_Manager-flakes-d55fde?style=for-the-badge&labelColor=282c34)](https://github.com/nix-community/home-manager)
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-e5c07b?style=for-the-badge&labelColor=282c34)](LICENSE)

<img src="assets/screenshots/desktop.png" alt="The coelOS desktop" width="900">

</div>

---

## Contents

- [Overview](#overview)
- [Gallery](#gallery)
- [The shell](#the-shell)
- [Window management](#window-management)
- [Boot, login and sessions](#boot-login-and-sessions)
- [Casting and displays](#casting-and-displays)
- [File sharing](#file-sharing)
- [Networking and services](#networking-and-services)
- [Hardware](#hardware)
- [Applications](#applications)
- [Theming](#theming)
- [Configuration](#configuration)
- [Keybindings](#keybindings)
- [Commands](#commands)
- [Installation](#installation)
- [Testing](#testing)
- [Repository layout](#repository-layout)
- [Status and known limits](#status-and-known-limits)
- [License and credits](#license-and-credits)

---

## Overview

coelOS is a personal daily-driver system, built on a Framework Laptop 13 (AMD). Instead of assembling a bar, launcher, notification daemon, lock screen and login manager from separate projects, it implements them as **one Quickshell environment** that shares state, design and data.

| Area | What coelOS does |
|---|---|
| **Shell** | Bar, launcher, notifications, OSD, lock screen, greeter, power menu, polkit agent, screen-share picker, and overview, all in QML (wallpaper is awww) |
| **Desktop** | Context-aware cards that rearrange themselves for class, deep work, printing, gaming, music and evening |
| **Live activities** | A morphing "island" in the bar for print progress, calendar warnings, music and assistant results |
| **Workspaces** | A 5-row workspace grid with a patched, finger-following 3-finger swipe and a zoomable overview |
| **Sessions** | A permanent login screen that doubles as the lock screen, multi-user switching and a RAM-only guest account |
| **Casting** | A from-scratch Miracast (Wi-Fi Direct) source and a Google Cast sender |
| **Sharing** | AirDrop, Quick Share and LocalSend behind one dialog |
| **Boot** | Plymouth hands off to the greeter and then to the desktop as one continuous picture |
| **Config** | Declarative flake plus a live-reloading `settings.toml` that needs no rebuild |

### Architecture

```mermaid
flowchart TB
    flake["flake.nix"] --> sys["configuration.nix<br/>+ modules/"]
    flake --> hm["home.nix<br/>+ home/"]
    toml["settings.toml<br/>(no rebuild)"] -.-> hypr

    sys --> greet["greetd + cage<br/>session hub"]
    sys --> daemons["root daemons<br/>Miracast link, VPN routes,<br/>VT guard, Fn lock"]
    hm --> hypr["Hyprland<br/>(Lua config)"]
    hm --> qs["Quickshell"]
    hm --> units["user services<br/>idle, calendar sync,<br/>clipboard, Bluetooth agent"]

    greet --> hypr
    hypr <--> qs
    daemons <--> qs
    units --> qs
```

### Flake inputs

| Input | Purpose |
|---|---|
| `nixpkgs` (26.05) | Base system |
| `nixpkgs-unstable` | Selected newer packages, such as FreeCAD |
| `nixpkgs-pinned` | A frozen revision for hand-vendored packages, so updates don't rebuild them |
| `home-manager` | User environment |
| `zen-browser` | Zen browser, wrapped with locked preferences and policies |
| `nix-flatpak` | Declarative Flatpaks |
| `owly` | AirDrop radio service and tools, pinned release |
| `quickshare-direct` | Quick Share library and helpers, pinned commit and patched |
| `steam-config-nix` | Declarative per-game Steam settings |

---

## Gallery

| | |
|:---:|:---:|
| <img src="assets/screenshots/launcher.png" alt="Launcher"><br/>**Launcher** | <img src="assets/screenshots/overview.png" alt="Workspace overview"><br/>**Workspace overview** |
| <img src="assets/screenshots/system-dropdown.png" alt="System monitor"><br/>**System monitor** | <img src="assets/screenshots/network-dropdown.png" alt="Network panel"><br/>**Network panel** |
| <img src="assets/screenshots/island.png" alt="Live activity island"><br/>**Live-activity island** | <img src="assets/screenshots/greeter.png" alt="Login screen"><br/>**Login and lock screen** |
| <img src="assets/screenshots/casting.png" alt="Display and casting modal"><br/>**Displays and casting** | <img src="assets/screenshots/power-menu.png" alt="Power menu"><br/>**Power menu** |
| <img src="assets/screenshots/fingerprint.png" alt="Fingerprint manager"><br/>**Fingerprint manager** | |

---

## The shell

Everything lives in [home/quickshell/](home/quickshell/). It hot-reloads from the repository, so QML edits appear without a rebuild.

### Bar and dropdowns

The top bar carries the logo/launcher button, grid-aware workspace chips, a centred clock with the activity island, the system tray and status buttons. Each button opens a dropdown that grows out of it.

| Dropdown | Highlights |
|---|---|
| **Network** | Wi-Fi scan, connect, forget and edit (autoconnect, manual IP/DNS, cloned MAC), hotspot, VPN and Tailscale controls |
| **Ethernet** | Per-port roles (uplink, shared connection, bridge, off), VLANs, routing view, staged edits applied as a visible job, diagnostics |
| **Bluetooth** | Pairing with passkey and PIN flows through a custom BlueZ agent, connect progress and readable failure reasons |
| **Audio** | Outputs and inputs, default device, live mic level, card profiles and ports, **volume locks** that stop apps auto-adjusting your mic |
| **Power** | Battery detail, wattage history, power profiles, brightness, session actions |
| **System** | A btop-style monitor: CPU, memory, disks, network graphs and a sortable, filterable, killable process table |
| **Calendar** | Month view, local to-dos stored in SQLite, read-only synced Google Calendar events |
| **Notifications** | Searchable history, per-app mute, Do Not Disturb, inline reply and actions |
| **Tray** | Themed re-rendering of application tray menus, including submenus |

### Launcher

A keyboard-first replacement for rofi, opened with <kbd>Super</kbd>+<kbd>Space</kbd>.

| Category | Does |
|---|---|
| `launch` | Shortcuts and installed applications |
| `ssh` | Hosts from `~/.ssh/config`, plus an SSH key generator |
| `actions` | Do Not Disturb, keep awake, mic mute, monochrome shader, eye candy, mode override, screenshot, recording, colour picker, sharing and receive visibility |
| `convert` | Units, live currency rates, number bases, text to hex |
| `math` | Roots, logs, factorials, combinations, percentages, `ans` recall |
| `system` | About, rebuild, update, garbage collect, lock, suspend, reboot, shut down, fingerprint enrollment and removal |
| `clipboard` | History with real text and image previews |
| emoji | Search, or browse with <kbd>Super</kbd>+<kbd>.</kbd> |

Search bangs `@g`, `@ddg` and `@yt` jump straight to the browser.

### Desktop cards and modes

Empty workspaces show a **desktop board** of cards: Next up, Weather, Kanban, Pomodoro, 3D printer, Now playing, Phone (KDE Connect), Home server and Calendar. Cards come in several sizes, can be pinned or minimized, and glide between hero, rail and shelf positions.

A **mode** is inferred from what is actually happening, and each one picks its own layout, notification behaviour and sound setting. The first match wins:

| Priority | Mode | Triggered by |
|:---:|---|---|
| 1 | **Gaming** | A focused fullscreen game |
| 2 | **Class** | A timed event from a calendar feed labelled `class` |
| 3 | **Deep work** | A running Pomodoro, or a focus calendar block |
| 4 | **Printing** | The 3D printer is busy or just finished |
| 5 | **Music** | Something is playing |
| 6 | **Evening** | Wind-down: tomorrow first, open items |
| 7 | **Morning / default** | Countdown to the next event and today's timeline |

Modes can be overridden from the desktop chip or the launcher, for one change, one hour or indefinitely.

A **time-of-day greeting** plays on the first unlock of the day, or after a long absence, then settles each line into its card's position.

### Live-activity island

A pill beside the clock that surfaces information by urgency:

| Tier | Behaviour |
|---|---|
| **Ambient** | Compact chips for the most urgent activities |
| **Glance** | Expands for a few seconds, then collapses |
| **Interrupt** | Stays until dismissed, for things like a failed print or a class starting |
| **Card** | Hover or click for detail and controls |

Current sources are the 3D printer (progress, camera, temperatures, pause/resume/stop), the calendar, MPRIS music and the screen assistant. On an empty desktop, chips fly down into their matching cards.

### Other surfaces

- **OSD** for volume, brightness, media, Caps Lock and Fn lock
- **Polkit agent** with a dedicated fingerprint view
- **Fingerprint manager** in the launcher: pick a finger, follow the scan progress ring, remove prints, with your password required for changes
- **Screen-share picker** replacing the stock portal picker, with screen, window and region sources
- **Power menu** on the hardware power key, with a cancellable countdown
- **SSH key generator** running the real `ssh-keygen`
- **Sound pack** of synthesized UI sounds ([synth.py](home/quickshell/sounds/synth.py)), swappable and mode-aware
- **Eye-candy switch** that flattens animations, rounding and effects everywhere at once
- **Ask the screen** (<kbd>Super</kbd>+<kbd>A</kbd>): sends a screenshot to Claude Code and copies the answer. Note that this uploads whatever is on screen.

---

## Window management

Hyprland is configured entirely in **Lua** ([hyprland.lua](home/hyprland/hyprland.lua)) and launched through UWSM.

- **Workspace grid:** five rows, unbounded sideways, with each row remembering the column you left ([grid.lua](home/hyprland/grid.lua), unit tested).
- **Multi-monitor aware:** each monitor keeps its own row position, and stepping skips workspaces another monitor is using.
- **Patched swipe:** [hyprland-grid-swipe.patch](patches/hyprland-grid-swipe.patch) makes workspaces follow three fingers on both axes, and streams four-finger gestures to the overview.
- **Overview:** a zooming map of every row with window search and drag-and-drop between workspaces.
- **Motion:** quick, precise bezier animations with no overshoot.

> [!NOTE]
> The Hyprland patch needs re-checking after every Hyprland update.

---

## Boot, login and sessions

### One continuous picture

```mermaid
flowchart LR
    A["Plymouth<br/>coelOS splash"] --> B["cage<br/>same backdrop"] --> C["Greeter<br/>wordmark glides<br/>into auth card"] --> D["Session intro<br/>dissolves into<br/>desktop"]
```

No black frames between splash and login screen, achieved with small patches to [greetd](patches/greetd-keep-vt-mode.patch) and [cage](patches/cage-coel-backdrop.patch), and verified by a NixOS VM test that captures frames from power-on.

### Session hub

The login screen stays on VT1 permanently and is also the lock screen. Sessions run on their own virtual terminals behind it.

| Component | Role |
|---|---|
| [session-hub.nix](modules/session-hub.nix) | Greeter on VT1, idle session hosts on VT7 and VT8 |
| [coel-hub.py](scripts/coel-hub.py) | Authenticates, starts, locks and resumes sessions |
| [coel-vt-guard.py](scripts/coel-vt-guard.py) | Blocks any switch into a session that did not come through the hub, and handles blanking and suspend at the login screen |

**Authentication:** the login screen takes the password first (which unlocks the GNOME keyring), then requires a fingerprint as a second factor on accounts that have one enrolled. The in-session lock screen runs password and fingerprint as independent stacks, so either one unlocks it.

**Guest account:** passwordless at the login screen only, home in a 4 GB RAM disk that is wiped on logout, with no sudo, Nix builds, VPN traffic or network changes ([guest.nix](modules/guest.nix)).

**Idle timeline** (defaults): lock at 10 minutes, screen off at 15, suspend at about 20.

> [!TIP]
> Recovery: <kbd>Ctrl</kbd>+<kbd>Alt</kbd>+<kbd>F2</kbd> is always a plain console. You can also boot a previous generation, or remove `services.coel-hub.enable`.

---

## Casting and displays

<kbd>Super</kbd>+<kbd>P</kbd> opens a display modal for arranging monitors (with keep-or-revert) and casting. Saved layouts are written to `hosts/<name>/settings.toml`.

### Miracast: `coel-miracast`

A custom Wi-Fi Display source that talks to `wpa_supplicant` directly, because NetworkManager's Wi-Fi P2P API did not surface displays here.

```mermaid
flowchart LR
    ui["CLI / display modal"] --> linkd["miracast-linkd<br/>root daemon: scan,<br/>Wi-Fi Direct, DHCP"]
    ui --> engine["source engine<br/>RTSP, WFD negotiation"]
    engine --> pipe["PipeWire capture<br/>x264 + AAC<br/>MPEG-TS over RTP"]
    linkd --> tv(("TV"))
    pipe --> tv
```

**Work in progress: needs further testing.** It has cast 1080p30 with system audio to a Fire TV Stick and a Roku, with declarative per-display quirk profiles. Details and hard-won protocol notes: [modules/miracast/README.md](modules/miracast/README.md).

### Google Cast: `coel-gcast`

Screen and audio encoded to live HLS and played on the device through a standard-library CASTV2 client. Expect a few seconds of latency. **Tested against a mock device only.** See [modules/gcast/README.md](modules/gcast/README.md).

---

## File sharing

One dialog for **AirDrop**, **Quick Share** and **LocalSend**. Devices seen on more than one network are merged into a single tile, so you choose *who* to send to and, only if you care, *how*.

```mermaid
flowchart LR
    ui["Share dialog<br/>launcher · island pill"] <--> hub["coel-shared<br/>socket-activated hub"]
    hub <--> ad["AirDrop<br/>Owly bridge"]
    hub <--> qs["Quick Share<br/>quickshare-direct bridge"]
    hub <--> ls["LocalSend<br/>protocol v2 backend"]
    ad --> apple(("Apple"))
    qs --> android(("Android"))
    ls --> any(("Any device with<br/>LocalSend"))
```

### The share dialog

- **Open it** with <kbd>Super</kbd>+<kbd>Shift</kbd>+<kbd>S</kbd> (clipboard) or from the launcher: last screenshot, clipboard, picked files, or straight to one of your devices
- **Send tab:** the payload with file chips, your devices listed first, nearby devices as they appear, and a per-device network choice that is remembered
- **Several devices at once**, with progress drawn around each avatar and a PIN shown where the network uses one
- **Receive tab:** visibility per network (10 minutes for AirDrop and Quick Share, until turned off for LocalSend), your devices, and where files land
- **Suggested fixes** when something is switched off, such as moving Wi-Fi to a usable channel, applied only when you ask
- **In the island:** transfers carry on after the dialog closes, and incoming requests wait there for accept or decline

Received files go to `~/Downloads/Shared/<sender>/`. **Nothing is ever accepted automatically**, even from your own devices, and received links are copied to the clipboard instead of opened. The networks share one Wi-Fi card, so transfers take turns.

### Requirements

| | AirDrop | Quick Share | LocalSend |
|---|---|---|---|
| **Built on** | [Owly](https://github.com/t4t5/owly) (MIT), pinned release | [quickshare-direct](https://github.com/papshmeare/quickshare-direct) (GPL-3.0), pinned and patched | [LocalSend protocol v2](https://github.com/localsend/protocol), own implementation |
| **Wi-Fi hardware** | A [supported card](https://github.com/t4t5/owly#supported-hardware). Check yours first | A card that can run a second interface beside the normal connection | Any network connection |
| **System** | Bluetooth (BlueZ), firewalld, NetworkManager | systemd, BlueZ, NetworkManager with `wpa_supplicant` (not iwd), firewalld, a [regulatory domain](https://github.com/papshmeare/quickshare-direct#install) | Nothing special |
| **Other device** | AirDrop set to "Everyone for 10 Minutes" | Phone visible to everyone, or on its Receive screen | The [LocalSend app](https://github.com/localsend/localsend), open |
| **Ports** | TCP 8771, UDP 5353 on `awdl0` only | TCP 46257, 46258 | TCP and UDP 53317 |

The modules install the software and open the ports. Enable only what your hardware supports:

```nix
imports = [ ./modules/airdrop ./modules/quickshare ./modules/localsend ];

services.airdrop.enable = true;                      # needs the `owly` flake input
services.quickshare = {                              # needs the `quickshare-direct` flake input
  enable = true;
  user = "you";
  wifiInterface = "wlan0";
};
services.coel-localsend = { enable = true; name = "CoelOS"; };
```

<details>
<summary><b>AirDrop notes</b></summary>

- This machine uses a MediaTek **MT7925** in Owly's *shared* mode, which needs the access point on channel **6, 44 or 149**.
- Check Owly's table before buying or assuming: at the time of writing it lists the **MT7921 and MT7922** (RZ616, common in AMD laptops) as failing in shared mode. Many Intel cards work only in *exclusive* mode, which drops Wi-Fi while running; this integration was built for shared mode.
- `owly doctor` reports the card's mode and what is blocking it.
- Wi-Fi reconnects briefly when a session ends.
- The module forces `networking.firewall.interfaces` to be empty (the firewalld backend rejects Owly's entry). Use firewalld zones for per-interface rules.
- Details: [modules/airdrop/README.md](modules/airdrop/README.md).

</details>

<details>
<summary><b>Quick Share notes</b></summary>

- Set `user` and `wifiInterface`. Set the regulatory domain (`sudo iw reg set XX`), or the direct link may not start on 5 GHz.
- **Tailscale on the phone** can break receiving over the direct link. Excluding Google Play services through Tailscale's app split tunneling fixes it.
- The transfer may disconnect Wi-Fi if the card cannot serve both links.
- Folders cannot be sent. Large transfers into this machine can be slow (about 2 MB/s observed).
- Upstream is patched, including a **security fix** for unsafe incoming file names. Do not ship it unpatched.
- Details: [modules/quickshare/README.md](modules/quickshare/README.md).

</details>

<details>
<summary><b>LocalSend notes</b></summary>

- Devices need a route to each other. Networks that isolate clients can block discovery. Tailnet peers and a phone's own hotspot are also probed.
- It cannot run beside the official LocalSend app on this computer, because both use port 53317, which is open on every network but only listened on while in use.
- Senders are not verified by the protocol, so it always asks. PIN-protected receivers and folders are not supported.
- Details: [modules/localsend/README.md](modules/localsend/README.md).

</details>

---

## Networking and services

| Feature | Notes |
|---|---|
| **NetworkManager + systemd-resolved** | Split-horizon DNS, so VPN and tailnet names resolve through their own links |
| **Tailscale** | Exit node, accepted routes and Tailscale SSH, applied declaratively |
| **University VPN** | `openconnect` with the GlobalProtect protocol, unprivileged login plus an on-demand root tunnel unit, password and optional TOTP from the protected store ([wrapper contract](modules/globalprotect/globalprotect-vpn-automation.md)) |
| **Policy routing** | A reconciler lets the LAN, VPN and Tailscale exit node coexist |
| **ProtonVPN / WireGuard** | Available alongside the above |
| **Home server** | Self-healing `sshfs` user service at `~/server` that never blocks the session when the server is down |
| **Calendar sync** | iCal feeds merged every 15 minutes, with secret URLs kept outside the repo |
| **KDE Connect** | Phone battery, notifications, ring and file sending |
| **3D printer** | LAN MQTT and camera client with credentials stored in the keyring |
| **Firewall** | nftables with firewalld |
| **Discovery** | Avahi in browse-only mode, so the machine announces nothing on shared networks |

---

## Hardware

| Area | Setup |
|---|---|
| **Disk** | LUKS-encrypted btrfs system and ext4 home |
| **Audio** | PipeWire with ALSA and Pulse compatibility; Bluetooth never auto-drops into hands-free |
| **Fingerprint** | `fprintd`, managed from the launcher or the command-line helpers |
| **Power** | Power profiles, lid suspend, battery alerts |
| **Removable media** | Automount through udiskie |
| **Filesystems** | NTFS, HFS+, APFS (experimental writes) and exFAT, with per-filesystem tooling toggles |
| **Phones** | MTP in Dolphin, Android platform tools |
| **Monitors** | Per-monitor rules in `hosts/<name>/settings.toml` |

### Framework Fn lock firmware

Fn lock lives entirely in the Framework embedded controller, invisible to Linux. [modules/fnlock/](modules/fnlock/) patches the EC's writable firmware slot to report its state, built reproducibly in a container, and drives an on-screen indicator.

> [!CAUTION]
> Flashing EC firmware can brick a laptop. Read the [fnlock guide](modules/fnlock/README.md) first, keep a backup, and never flash the read-only slot. The automatic jump service (`ec-jump-rw.nix`) is untested, and each EC jump counts toward the TPM lockout limit.

---

## Applications

| Category | Included |
|---|---|
| **Terminal and shell** | Ghostty, zsh with editor-style selection keys, Starship, eza, direnv + nix-direnv, kmscon on the TTYs |
| **Editors** | micro (with LSP for Nix, Python, Go, Rust, Lua, Bash, TS/JS), VS Code (FHS) |
| **Development** | Git and GitHub CLI, Python + uv, Node + pnpm, Go, GCC, JDK 17, SQLite, devenv, Claude Code, nixd, nixfmt |
| **Embedded and robotics** | Arduino IDE and CLI, DYNAMIXEL Wizard 2.0, Raspberry Pi Imager |
| **CAD and fabrication** | FreeCAD, KiCad, OrcaSlicer, Bambu Studio, Onshape |
| **Browsers** | Zen (default, with uBlock Origin and Bitwarden), Chromium. A small service (`modules/bitwarden-unlock`) adds fingerprint unlock for Bitwarden |
| **Web apps** | Slack, WhatsApp, GroupMe, Onshape as standalone windows, with a URL router that opens matching links in the right one |
| **Media and graphics** | VLC, Stremio, GIMP, FFmpeg, Satty, gpu-screen-recorder |
| **Gaming** | Steam with declarative per-game config, Sober, Modrinth |
| **Virtualisation** | libvirt + virt-manager, Podman, SPICE USB redirection |
| **Security and network tools** | Wireshark, John the Ripper, arp-scan, rclone, WireGuard tools |
| **Compatibility** | Flatpak, AppImage via binfmt, nix-ld, steam-run |
| **Files** | Dolphin with thumbnailers and KIO extras |

Launcher entries are tidied declaratively: noise is hidden, broken entries are fixed, and dead AppImage shortcuts are pruned on activation.

---

## Theming

One Dark by default (based on [tal7aouy's theme](https://github.com/tal7aouy/theme), defined in [onedark.nix](home/theme/palettes/onedark.nix)), with nine more dark palettes also available in [home/theme/palettes](home/theme/palettes): Catppuccin (Mocha, Macchiato, Frappé), Everforest, Tokyo Night, Dracula, Gruvbox, Nord and Rosé Pine. `settings.toml`'s `[theme]` table picks which one `home/theme/default.nix` resolves at build time. `coel-theme-switch <name>` applies a palette instantly (panel, lock screen, GTK/Qt apps, Ghostty, the login screen) without a rebuild; Plymouth and the TTY still need one. Colours deliberately do not follow the wallpaper.

| <img src="assets/screenshots/theme-onedark.png" alt="One Dark"><br/>**One Dark** | <img src="assets/screenshots/theme-catppuccin-mocha.png" alt="Catppuccin Mocha"><br/>**Catppuccin Mocha** |
|:---:|:---:|
| <img src="assets/screenshots/theme-everforest.png" alt="Everforest"><br/>**Everforest** | <img src="assets/screenshots/theme-catppuccin-macchiato.png" alt="Catppuccin Macchiato"><br/>**Catppuccin Macchiato** |
| <img src="assets/screenshots/theme-catppuccin-frappe.png" alt="Catppuccin Frappé"><br/>**Catppuccin Frappé** | <img src="assets/screenshots/theme-tokyonight.png" alt="Tokyo Night"><br/>**Tokyo Night** |
| <img src="assets/screenshots/theme-dracula.png" alt="Dracula"><br/>**Dracula** | <img src="assets/screenshots/theme-gruvbox.png" alt="Gruvbox"><br/>**Gruvbox** |
| <img src="assets/screenshots/theme-nord.png" alt="Nord"><br/>**Nord** | <img src="assets/screenshots/theme-rosepine.png" alt="Rosé Pine"><br/>**Rosé Pine** |

| Swatch | Role | Hex |
|:---:|---|---|
| ![bg](https://img.shields.io/badge/-282c34-282c34?style=flat-square) | Background | `#282c34` |
| ![surface](https://img.shields.io/badge/-404754-404754?style=flat-square) | Surface | `#404754` |
| ![fg](https://img.shields.io/badge/-abb2bf-abb2bf?style=flat-square) | Foreground | `#abb2bf` |
| ![blue](https://img.shields.io/badge/-61afef-61afef?style=flat-square) | Primary | `#61afef` |
| ![yellow](https://img.shields.io/badge/-e5c07b-e5c07b?style=flat-square) | Primary (pair) | `#e5c07b` |
| ![green](https://img.shields.io/badge/-89ca78-89ca78?style=flat-square) | Success | `#89ca78` |
| ![purple](https://img.shields.io/badge/-d55fde-d55fde?style=flat-square) | Accent | `#d55fde` |
| ![cyan](https://img.shields.io/badge/-2bbac5-2bbac5?style=flat-square) | Accent | `#2bbac5` |
| ![red](https://img.shields.io/badge/-ef596f-ef596f?style=flat-square) | Emphasis | `#ef596f` |
| ![error](https://img.shields.io/badge/-f44747-f44747?style=flat-square) | Error | `#f44747` |

Applied to Hyprland, Quickshell, Plymouth, the greeter, Ghostty, micro, kmscon, GTK and Qt.

**Type and icons:** JetBrains Mono and Phosphor in the shell, FiraCode Nerd Font in terminals, Papirus (blue) file icons, and a Material Design Dark cursor converted from its Windows original at build time.

**Wallpapers:** a vendored One Dark collection, picked at random each login and drawn by awww (grow transition).

---

## Configuration

### Runtime settings (no rebuild)

[settings.toml](settings.toml) and the `hosts/<name>/settings.toml` layered over it are watched and applied on save. Broken values fall back to safe defaults.

| Table | Controls |
|---|---|
| `[display]`, `[monitors.*]` | Scale, resolution, position, rotation, mirroring |
| `[idle]` | Lock, screen-off and suspend timers |
| `[env]` | Session environment variables |
| `[sounds]` | Volume and sound pack |
| `[modes.*]` | Enablement, DND, sounds, pinned cards, triggers |
| `[config.*]` | Any Hyprland option, passed through |

```sh
coel-settings set display.scale 1.25
coel-settings get monitors
coel-settings validate
```

### Secrets

No secrets belong in the repository. These are stored per user:

| Secret | Location | Set with |
|---|---|---|
| VPN password and TOTP seed | Protected store (`modules/secrets`): encrypted with the TPM, every use asks for a fingerprint or password | `coel-vpn-set-password`, `coel-vpn-set-mfa-secret` |
| Printer address and access code | Keyring | `coel-bambu-setup` |
| Calendar feed URLs | `~/.config/coel/gcal-url` | One per line, optionally prefixed with a label such as `class` |

---

## Keybindings

The shell is keyboard-first: most panels and dialogs also show their keys along the bottom.

### Global

| Keys | Action |
|---|---|
| <kbd>Super</kbd>+<kbd>T</kbd> | Terminal |
| <kbd>Super</kbd>+<kbd>Space</kbd> (or the launcher key) | Launcher |
| <kbd>Super</kbd>+<kbd>V</kbd> / <kbd>.</kbd> | Clipboard history / emoji |
| <kbd>Super</kbd>+<kbd>Shift</kbd>+<kbd>S</kbd> | Share the clipboard |
| <kbd>Super</kbd>+<kbd>A</kbd> | Ask the screen |
| <kbd>Super</kbd>+<kbd>P</kbd> | Displays and casting |
| <kbd>Super</kbd>+<kbd>L</kbd> / <kbd>M</kbd> | Lock / log out |
| <kbd>Super</kbd>+<kbd>W</kbd> | Close window |
| <kbd>Super</kbd>+<kbd>F</kbd> | Toggle floating (<kbd>Shift</kbd>: fullscreen) |
| <kbd>Super</kbd>+<kbd>B</kbd> | New random wallpaper |
| <kbd>Super</kbd>+<kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>N</kbd> | Notifications |
| <kbd>Super</kbd>+Arrows | Move focus (<kbd>Shift</kbd>: resize) |
| <kbd>Super</kbd>+<kbd>Ctrl</kbd>+Arrows | Move across the grid (<kbd>Shift</kbd>: carry window) |
| <kbd>Super</kbd>+<kbd>PgUp</kbd> / <kbd>PgDn</kbd> | Change row (<kbd>Shift</kbd>: carry window) |
| <kbd>Super</kbd>+<kbd>1</kbd>…<kbd>0</kbd> | Column in the current row (<kbd>Shift</kbd>: carry window) |
| <kbd>Super</kbd>+<kbd>Ctrl</kbd>+<kbd>1</kbd>…<kbd>5</kbd> | Send window to a row and follow |
| <kbd>Super</kbd> + mouse drag | Move (left) or resize (right) |
| <kbd>Print</kbd> | Screenshot |
| <kbd>F4</kbd> | Restart the shell |
| Power key | Power menu |
| Volume, brightness and media keys | Adjust with on-screen display (media keys also work while locked) |

### Touchpad

| Gesture | Action |
|---|---|
| Three fingers, any direction | Move across the workspace grid |
| Four fingers up / down | Open / close the overview |

### Inside the shell

<details>
<summary><b>Launcher, overview and power menu</b></summary>

| Where | Keys | Action |
|---|---|---|
| Launcher | <kbd>Tab</kbd> or <kbd>←</kbd> <kbd>→</kbd> | Change category |
| Launcher | <kbd>↑</kbd> <kbd>↓</kbd>, <kbd>Enter</kbd> | Select, run |
| Launcher | <kbd>Shift</kbd>+<kbd>Enter</kbd> on an SSH host | Copy the `ssh` command |
| Launcher | <kbd>Ctrl</kbd>+<kbd>Enter</kbd> on a share row | Send straight to your first device |
| Launcher | <kbd>Esc</kbd> | Clear the search, then close |
| Overview | Arrows, <kbd>Enter</kbd>, typing | Select, go there, search windows |
| Power menu | <kbd>←</kbd> <kbd>→</kbd> or <kbd>1</kbd>…<kbd>5</kbd>, <kbd>Enter</kbd> | Choose, confirm |

</details>

<details>
<summary><b>Share dialog</b></summary>

| Keys | Action |
|---|---|
| <kbd>1</kbd> / <kbd>2</kbd> | Send / receive tab |
| Arrows or <kbd>h</kbd> <kbd>j</kbd> <kbd>k</kbd> <kbd>l</kbd> | Select a device |
| <kbd>Tab</kbd> | Switch the network used for that device |
| <kbd>Enter</kbd> | Send, or retry a failed or declined send |
| <kbd>Shift</kbd>+<kbd>Enter</kbd> or <kbd>Ctrl</kbd>+click | Pick several devices |
| <kbd>c</kbd> | Apply the first suggested fix |
| <kbd>Esc</kbd> | Close the menu, then the dialog (transfers continue) |

</details>

<details>
<summary><b>Bar dropdowns</b></summary>

<kbd>Esc</kbd> closes any dropdown.

| Dropdown | Keys |
|---|---|
| Network | <kbd>1</kbd> Wi-Fi, <kbd>2</kbd> hotspot, <kbd>3</kbd> Ethernet · <kbd>Tab</kbd> networks/VPN · <kbd>j</kbd> <kbd>k</kbd> move · <kbd>Enter</kbd> connect · <kbd>e</kbd> edit · <kbd>d</kbd> disconnect · <kbd>r</kbd> rescan |
| Bluetooth | <kbd>Tab</kbd> paired/nearby · <kbd>j</kbd> <kbd>k</kbd> move · <kbd>Enter</kbd> connect or pair · <kbd>c</kbd> connect · <kbd>t</kbd> trust · <kbd>f</kbd> forget · <kbd>s</kbd> scan · <kbd>p</kbd> power on |
| Audio | <kbd>1</kbd> devices, <kbd>2</kbd> cards · <kbd>Tab</kbd> output/input · <kbd>j</kbd> <kbd>k</kbd> move · <kbd>h</kbd> <kbd>l</kbd> volume · <kbd>m</kbd> mute · <kbd>p</kbd> lock mic level or card profile · <kbd>Enter</kbd> set default |
| Power | <kbd>1</kbd>…<kbd>3</kbd> power profile · <kbd>j</kbd> <kbd>k</kbd>, <kbd>Enter</kbd> select · <kbd>h</kbd> <kbd>l</kbd> brightness |
| System | <kbd>j</kbd> <kbd>k</kbd> move · <kbd>s</kbd> sort · <kbd>S</kbd> reverse · <kbd>/</kbd> filter · <kbd>x</kbd> kill |
| Calendar | <kbd>Tab</kbd> calendar/to-dos · <kbd>h</kbd> <kbd>j</kbd> <kbd>k</kbd> <kbd>l</kbd> day · <kbd>[</kbd> <kbd>]</kbd> month · <kbd>t</kbd> today · <kbd>a</kbd> add · <kbd>Space</kbd> done · <kbd>x</kbd> delete |
| Notifications | <kbd>j</kbd> <kbd>k</kbd> move · <kbd>Enter</kbd> show app · <kbd>1</kbd>…<kbd>3</kbd> actions · <kbd>d</kbd> dismiss · <kbd>r</kbd> reply · <kbd>c</kbd> copy · <kbd>m</kbd> mute · <kbd>Tab</kbd> view · <kbd>z</kbd> Do Not Disturb |

</details>

<details>
<summary><b>Desktop cards</b></summary>

Keys go to the card under the pointer or last clicked.

| Card | Keys |
|---|---|
| Any | <kbd>m</kbd> minimize · <kbd>p</kbd> pin · <kbd>M</kbd> mode menu |
| Kanban | <kbd>h</kbd> <kbd>j</kbd> <kbd>k</kbd> <kbd>l</kbd> move · <kbd>H</kbd> <kbd>L</kbd> move card · <kbd>Space</kbd> advance · <kbd>e</kbd> edit · <kbd>a</kbd> new · <kbd>x</kbd> delete · <kbd>f</kbd> filter |
| Calendar and Next up | <kbd>h</kbd> <kbd>l</kbd> day · <kbd>[</kbd> <kbd>]</kbd> week · <kbd>t</kbd> today |
| Pomodoro | <kbd>Space</kbd> start/pause · <kbd>s</kbd> skip · <kbd>r</kbd> reset · <kbd>t</kbd> next task |
| Now playing | <kbd>Space</kbd> play/pause · <kbd>h</kbd> <kbd>l</kbd> previous/next |
| Weather | <kbd>u</kbd> units · <kbd>r</kbd> refresh |
| Home server | <kbd>r</kbd> refresh |

</details>

<details>
<summary><b>Dialogs</b></summary>

| Dialog | Keys |
|---|---|
| Casting tab | <kbd>Tab</kbd> displays/cast · <kbd>j</kbd> <kbd>k</kbd> device · <kbd>Enter</kbd> connect · <kbd>s</kbd> mirror/extend · <kbd>q</kbd> quality · <kbd>f</kbd> frame rate · <kbd>a</kbd> audio · <kbd>r</kbd> rescan |
| Password prompt | <kbd>Enter</kbd> authenticate · <kbd>Alt</kbd>+<kbd>U</kbd> switch user · <kbd>Esc</kbd> cancel |
| Fingerprints | <kbd>h</kbd> <kbd>j</kbd> <kbd>k</kbd> <kbd>l</kbd> choose finger · <kbd>Enter</kbd> enroll or remove · <kbd>x</kbd> remove · <kbd>a</kbd> remove all |
| Kanban editor | <kbd>Enter</kbd> save (<kbd>Ctrl</kbd>+<kbd>Enter</kbd> from notes) · <kbd>Alt</kbd>+<kbd>1</kbd>…<kbd>3</kbd> column · <kbd>Esc</kbd> cancel |

</details>

---

## Commands

| Command | Purpose |
|---|---|
| `coel-job` | Rebuild, update, switch generations or purge in the background, shown on the bar (see [modules/system-job](modules/system-job/README.md)) |
| `coel-rebuild` | `nixos-rebuild switch` for this flake, in a terminal |
| `coel-update` | Update flake inputs, then rebuild |
| `coel-purge` | Delete old generations and collect garbage |
| `coel-settings` | Read, edit and apply `settings.toml` |
| `coel-screenshot`, `coel-screenrecord` | Capture; recording supports audio and webcam overlay flags |
| `coel-displays`, `coel-power-menu` | Open those modals |
| `coel-set-wallpaper`, `coel-random-wallpaper` | Wallpaper |
| `coel-miracast`, `coel-gcast`, `coel-cast-scan` | Casting and discovery |
| `coel-vpn-connect`, `-disconnect`, `-status` | University VPN |
| `coel-gcal-sync` | Sync calendars now |
| `coel-hub lock` | Lock and return to the login screen |
| `coel-fingerprint-enroll`, `-delete` | Fingerprints |
| `coel-bambu-setup` | Store printer credentials |
| `coel-theme-test` | Visual theme check |

The shell is scriptable over IPC:

```sh
quickshell ipc -p ~/.nixos/home/quickshell show              # list every target
quickshell ipc -p ~/.nixos/home/quickshell call launcher toggle
quickshell ipc -p ~/.nixos/home/quickshell call modes set deep_work
```

---

## Installation

> [!WARNING]
> Machine settings live in `hosts/<name>/`, but parts of the shell still assume the author's laptop and services (see "Still hardcoded" below). Build first and read what you enable.

**1. Fork, then clone to `~/.nixos`.** Several modules load the live repository from that path.

```sh
git clone https://github.com/joel-sgc/coelOS-dotfiles ~/.nixos
cd ~/.nixos
```

**2. Create your host.** The folder name becomes the hostname.

```sh
cp -r hosts/_template hosts/myhost
nixos-generate-config --show-hardware-config > hosts/myhost/hardware-configuration.nix
rm -r hosts/coelos      # the author's machine
```

**3. Edit it.**

| File | Holds |
|---|---|
| `hosts/<name>/host.nix` | User, Git identity, region, Wi-Fi interface, optional features (all off by default), VPN, server. Every setting and default: [lib/host.nix](lib/host.nix) |
| `hosts/<name>/apps.nix` | Apps this machine adds: packages, Flatpaks, web apps, Steam, virtualisation. Optional; empty in the template |
| `hosts/<name>/hardware.nix` | Drivers, udev rules, firmware for that machine; may stay empty |
| `hosts/<name>/settings.toml` | This machine's layer over [settings.toml](settings.toml), applied without a rebuild. Monitors live here |

Set `user.name` and `user.uid` to your existing account (`id`). A different name creates an account **without a password**; set one before logging out.

**4. Build before switching.**

```sh
git add -A    # flakes only see tracked files
nix build .#nixosConfigurations.myhost.config.system.build.toplevel --no-link
sudo nixos-rebuild switch --flake ~/.nixos#myhost
```

Log out and back in afterwards so the new login screen takes over.

---

## Testing

Every test lives under [tests/](tests/) and runs from one runner with a CLI and a terminal UI.

```sh
python3 tests/run.py             # all fast suites
python3 tests/run.py --tui       # pick suites interactively
python3 tests/run.py --all       # include VM and GStreamer tests
nix flake check                  # sandboxed suites
```

| Component | Coverage |
|---|---|
| Miracast | Protocol logic, profiles, daemon, and end-to-end runs against mock supplicant, TV and portal |
| Google Cast | Protocol client, discovery, HLS server, engine against a mock device |
| File sharing | Hub against a fake backend, LocalSend on loopback, AirDrop and Quick Share bridge logic, dialog logic |
| System jobs | `coel-job` parsing, queue and runs against fake Nix tools |
| Bluetooth | Pairing agent against a fake BlueZ on a private bus |
| Hyprland | Workspace grid and settings parser under Lua 5.5 |
| Quickshell | Overview and desktop layout logic, and fingerprint tool parsing, under Node |
| Settings | `coel-settings` behaviour |
| NixOS VM | Session hub and VT guard; splash-to-greeter handoff |

See [tests/README.md](tests/README.md) for how to add one.

---

## Repository layout

```text
.
├── flake.nix                 # inputs, checks, one system per hosts/ folder
├── hosts/                    # per-machine: host.nix, apps.nix, hardware*.nix, settings.toml
├── lib/host.nix              # every host setting and its default
├── configuration.nix         # system configuration shared by all hosts
├── home.nix                  # Home Manager entry point
├── settings.toml             # live runtime settings
├── modules/                  # NixOS modules
│   ├── miracast/  gcast/  castlib/
│   ├── share/  airdrop/  quickshare/  localsend/
│   ├── system-job/
│   ├── fnlock/  globalprotect/
│   └── greeter, boot-splash, session-hub, guest, tty, filesystems, …
├── home/                     # Home Manager modules
│   ├── quickshell/           # the whole desktop shell
│   ├── hyprland/             # Lua config, grid, settings loader
│   └── theme/, settings/, bluetooth-agent/, …
├── patches/                  # Hyprland, greetd and cage patches
├── scripts/                  # helper scripts and the session hub
├── assets/                   # wallpapers, cursors, boot theme, icons
└── tests/                    # test suites and runner
```

### Further reading

| Document | Subject |
|---|---|
| [Quickshell notes](home/quickshell/STATUS.md) | Design decisions, QML pitfalls, per-component behaviour |
| [Miracast](modules/miracast/README.md) | Protocol, profiles, debugging |
| [Google Cast](modules/gcast/README.md) | Design and risks |
| [File sharing](modules/share/README.md) | Hub, backend protocol, rules |
| [AirDrop](modules/airdrop/README.md), [Quick Share](modules/quickshare/README.md), [LocalSend](modules/localsend/README.md) | Constraints and debugging per network |
| [System jobs](modules/system-job/README.md) | Background rebuilds and purges |
| [Fn lock](modules/fnlock/README.md) | Firmware build, flashing, recovery |
| [VPN wrappers](modules/globalprotect/globalprotect-vpn-automation.md) | Command and status contract |
| [Tests](tests/README.md) | Runner and conventions |
| [AGENTS.md](AGENTS.md) | Rules for AI coding assistants working here |

---

## Status and known limits

| Item | State |
|---|---|
| Google Cast on real hardware | Not yet tested |
| Miracast | Work in progress: audio timing changes need re-testing; some latency and slight lip-sync drift |
| Miracast LPCM and VA-API encoding | Experimental, off by default |
| File sharing from the command line or Dolphin | Not built |
| AirDrop receive progress | Not available from the underlying library |
| Wi-Fi arbitration between sharing and Miracast | Not built; don't run AirDrop and Miracast together |
| Automatic EC firmware jump | Untested |
| Second-monitor desktop rail, Kanban drag-and-drop, phone island chips | Not built |
| Screen-share "sharing" indicator | Not built |
| Login screen | Fingerprint timeout can delay password-only login |
| Notification replies | Not yet tested with a real reply-capable app |

---

## License and credits

coelOS is free software under the **[GNU Affero General Public License v3.0 or later](LICENSE)**. You may use, study, change and share it. If you distribute a modified version, or let others use one over a network, you must release its source under the same license.

Third-party material keeps its own license and is **not** relicensed:

| Material | Source |
|---|---|
| Wallpapers | [Narmis-E/onedark-wallpapers](https://github.com/Narmis-E/onedark-wallpapers), with its [license](assets/wallpapers/LICENSE) |
| Colour palette | [tal7aouy/theme](https://github.com/tal7aouy/theme) |
| Icons | [Phosphor](https://github.com/phosphor-icons/web) |
| Cursor | Material Design Dark by JepriCreations |
| Emoji data | See [emoji-data.LICENSE](home/quickshell/scripts/emoji-data.LICENSE) |
| AirDrop | [Owly](https://github.com/t4t5/owly), MIT ([license](modules/airdrop/bridge/LICENSE.owly)) |
| Quick Share | [quickshare-direct](https://github.com/papshmeare/quickshare-direct); it and the bridge built on it are GPL-3.0 |
| Patches | Follow the license of the project each one modifies (Hyprland, greetd, cage, libtsm, Framework EC, quickshare-direct) |
| Web app icons and product names | Property of their respective owners |

<div align="center">

**Built with Nix, QML, Lua and Python.**

</div>
