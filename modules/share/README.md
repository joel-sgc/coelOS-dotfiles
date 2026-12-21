# File sharing (modules/share)

```
quickshell (services/ShareHub.qml)  <- unix socket ->  coel-shared  <- stdio ->  backends
                                                       (this module)             modules/{airdrop,quickshare}/bridge, modules/localsend
```

`coel-shared` is a socket-activated user service (never let it delete the socket file; `coel-share.socket`, logs: `journalctl --user -u coel-share`). It
merges devices by name into one tile, routes sends, files what is received into `~/Downloads/Shared/<sender>/`, keeps
"your devices" in `~/.local/state/coel-share/devices.json` and builds the payload (clipboard, last screenshot,
`coel-pick-file`). The shell's side of the protocol is documented in `ShareHub.qml`. `COEL_SHARE_DEMO=1` in the shell's
environment swaps in fake devices (`ShareDemo.qml`, `ipc call share demo incoming|airdrop|own|no-airdrop`).

## Adding a network

Set `services.coel-share.backends.<localsend|quickshare|airdrop> = [ command ... ]` from the network's module. The hub
appends `--dir DIR` (where received files go) and speaks one JSON object per line:

| to the backend (`op`) | from the backend (`ev`) |
|---|---|
| `discover {on}` | `state {available, reason, visibility, radio}` |
| `visibility {value: off\|everyone}` | `looking {on}`, `device {id, name, kind}`, `gone {id}` |
| `send {id, files, urls}` | `waiting {pin?}`, `progress {sent, total}`, `done`, `declined`, `failed {why}`, `cancelled` (all `{id}`) |
| `cancel {id?}` | `incoming {req, from, model, files, bytes?, urls, timeout, pin?}`, `withdrawn {req}` |
| `accept {req}`, `decline {req}` | `receiving {req, p?}`, `received {req, paths, urls, text?}`, `receive_failed {req, why}` |
| `hold {on}` (keep off the Wi-Fi card) | |
| `fix` (only on the user's request) | `state.fix`: button label for it, naming any side effect; same label = one prompt |

Closing stdin asks the backend to give back what it holds and exit. `modules/airdrop/bridge`,
`modules/quickshare/bridge` and `modules/localsend` are the references.

## Idle shutdown

`services.coel-share.idleTimeout` (default 120s, 0 disables): once the panel's closed (`discover {on: false}`),
nothing's visible to others, and nothing's moving or waiting on the user (`Hub.idle()`), the hub stops itself after
that many idle seconds -- same path as SIGTERM. `coel-share.socket` starts a fresh one on the next connection;
`ShareDaemon.qml` already retries every 3s and re-sends `hello` on reconnect (it has to, for when the hub crashes or
this is off), so this is invisible from the shell's side. A network left visible ("everyone", or LocalSend's `on`
until the hub restarts) keeps the hub up for as long as that lasts.

## Rules (deliberate)

- The hub never accepts anything by itself. The design's auto-accept for your own devices needs a backend that can
  prove who is sending; AirDrop can't (a name anyone can copy), so don't add it there.
- Received links are copied to the clipboard, never opened.
- A backend decides how long its hardware stays up after `discover {on: false}`.
- Networks in `WIFI` (`coel_shared.py`) share one card: while one transfers, the hub holds the others. Their sends
  queue (in order; Quick Share also one phone at a time), accepting one network's prompt declines the others', and an
  accept while another transfers is refused.

## Not built

The `coel-share` CLI, the Dolphin "Share..." menu, receive progress for AirDrop (its library reports none),
keyboard accept / decline in the pill, and any arbitration of the Wi-Fi card with Miracast.
