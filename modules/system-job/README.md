# System jobs (`coel-job`)

Rebuild, update, switch/boot a generation and purge, run in `coel-job.service` and
shown on the Quickshell island. Design: `example/System Jobs.dc(1).html`.

`coel-job` (user) → `pkexec coel-job-root` (validates, starts or queues) →
`coel-job-exec` (the only writer of `/var/lib/coel-job`: `state.json`, `log`,
`history.json`, `queue.json`). All in `coel_job.py`; the shell only reads.

## Decisions (on purpose)

- Every job asks Polkit (`auth_admin`, never `_keep`). Only cancel and dropping the
  queue are prompt-free.
- `coel-rebuild`/`-update`/`-purge` stay as terminal fallbacks.
- No "home-manager generations" purge option from the design: home-manager is a NixOS
  module here, so it has no profile of its own.
- Switching to an old generation moves the profile pointer (`--switch-generation`); the
  design's "shows up as a new generation" is not how Nix works.
- A failed job drops the queue.

## Gotchas

- Root evaluates a user-owned git repo: needs `SUDO_UID` on the unit (libgit2
  ownership check). Flake lock writes happen via `runuser`, so `flake.lock` stays yours.
- The Polkit actions match the store path of `coel-job-root`/`-drop`; client and policy
  must come from the same generation (they do, both are in `systemPackages`).
- `nix-store --gc --print-dead` plus per-path sizing took 55 s; the purge estimate
  walks one `nix path-info --all` graph instead (~3 s).
- Nix's expected build count spikes during planning and then drops; the shown percentage
  is only ever raised.

If a job misbehaves: `journalctl -u coel-job`, `/var/lib/coel-job/log`,
`sudo systemctl stop coel-job`.
