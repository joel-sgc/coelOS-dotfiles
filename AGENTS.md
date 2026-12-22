# Notes for AI coding assistants

## Nerd Font icons are invisible to you. Don't rewrite files that contain them.

Many files here contain Nerd Font icons: private-use Unicode characters. When
you read such a file the icon shows up as a gap, and if you then rewrite the
file, re-type a block that contains one, or move code between files, the icon
is silently deleted. There's no error; the label just loses its icon. This
already broke the rofi menu icons twice (Aug 7 and Aug 31).

Rules:

- Change these files with `Edit`, using ASCII-only `old_string` anchors, and
  never include a line that contains an icon in `old_string`. `Edit` preserves
  the bytes around your change; `Write` and any copy-by-retyping do not.
- Don't paste an icon into a file. Icons for the rofi menus are defined by
  codepoint in `home/icons.nix`; use `@icon:<name>@` in `home/rofi/scripts/*.sh`
  or `${icons.<name>}` inside Nix strings. To add one, add its codepoint there.
- Files that still contain raw icons (edit with the rules above, and don't
  refactor or move them without asking): `home/waybar.nix`,
  `home/fastfetch.nix`, `home/zsh.nix`, `home/waybar/privacy-dots.sh`,
  `home/quickshell/sysPanel/*.qml`.
- To see whether a file has any, since you can't tell by looking:

  ```
  LC_ALL=C grep -c -P '\xee[\x80-\xbf][\x80-\xbf]|\xef[\x80-\xa3][\x80-\xbf]|\xf3[\xb0-\xbf][\x80-\xbf][\x80-\xbf]' <file>
  ```

## Tests go in `tests/` and into the flake's checks.

Any test written for this system must be kept, not left in a scratch or temp
location:

1. Put it under `tests/<component>/`.
2. Register it as a `Suite(...)` in `tests/coeltest/registry.py` (the `meta`
   suite fails on unregistered test files).
3. Add it to `checks` in `flake.nix` (`name = suite "<id>" [ tools ];`) and run
   `nix build .#checks.x86_64-linux.<name>` to see it pass.

If it can't run in the build sandbox (needs a VM, a private D-Bus, gstreamer or
a person), steps 1 and 2 still apply; say so to the user and list it with the
others in `tests/README.md`. How to write each kind of test is in that file.

## Need root on this machine? Use `coel-claude-admin`, not `sudo`.

`sudo` fails here with "a terminal is required to read the password": this
shell has no TTY for sudo (or a PAM fingerprint prompt) to talk to.
`modules/claude-admin` instead installs `coel-claude-admin "<reason>"
"<command>"`, which runs the command through `pkexec`: that asks the
session's own polkit agent (`home/quickshell/Polkit.qml`), a GUI dialog
that doesn't need the calling shell's TTY, showing `<reason> -> <command>`
so the user can see why before approving. Use it for every root command;
`sudo`/`pkexec` directly will just hang or fail non-interactively.

## Commit messages: a flat bullet list, not a subject + body.

- Every line starts with `- `, one line per distinct change in the commit.
  There's no separate title line.
- Keep each bullet short: a few words, no trailing period, no explanation
  of why.
- Don't write a prose body under the bullets.
- Don't add co-authored note unless instructed

## Keep documentation small. Docs are reference, not a changelog.

Earlier sessions turned several docs into session-by-session changelogs
(STATUS.md reached 1400 lines, the Miracast README 850) that cost every later
agent tokens and buried the facts that matter. Rules:

- Git history is the changelog. Don't write "this session I...", dated
  update blocks, "fixed X" narratives, or commit hashes into docs.
- Keep only what a future agent can't get from the code: non-obvious
  constraints, gotchas that already cost real debugging time (with the
  cause, in a sentence or two), design decisions the user made on purpose
  ("don't re-add X"), external contracts, recovery steps, and open items.
- Don't document what the code or its comments already say, resolved
  investigations, disproved theories, or step-by-step debugging stories.
- Update in place: when something changes, edit or delete the old entry.
  Never stack a new section on top of a superseded one. Delete open items
  once done.
- Don't create a new .md file for a feature. Add a short section to the
  nearest existing doc, or put it in a code comment. A doc over ~250 lines
  is a smell: trim it before adding to it.
- One reader in mind: an agent with zero history who needs to change this
  area safely. If an entry wouldn't change what they do, leave it out.
