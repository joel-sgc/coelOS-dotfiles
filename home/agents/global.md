# System-wide notes for AI agents (CoelOS, NixOS)

Every agent on this machine reads this file (Claude Code, VS Code Claude,
Codex, Gemini CLI). It is generated from `~/.nixos/home/agents/global.md`;
edit it there, not in the tool's own config folder.

## Root access: use `coel-claude-admin`, not `sudo`

Agent shells have no TTY, so `sudo` fails ("a terminal is required to read the
password") and `pkexec` run directly just hangs. Use:

    coel-claude-admin "<reason>" "<command>"

It runs the command as root after the user approves a polkit dialog that shows
`AI Agent: <reason> -> <command>`. Write a reason a person can judge at a
glance. The command runs through `bash -c`, so quote it as one string. Expect
the call to block until the user answers.

## This is a declarative NixOS system

The system config lives in `~/.nixos` (flake). Don't install or configure things
imperatively (`nix-env`, editing `/etc`, `pip install --user` for tools); change
the flake and let the user rebuild. Read `~/.nixos/AGENTS.md` before touching
it: it has the repo rules (Nerd Font icons, tests, commit style, doc size).
