{
  config,
  pkgs,
  lib,
  ...
}:

let
  # Nix string literals have no escape for arbitrary byte values, so the
  # ANSI escape byte used by the box-drawing/color-swatch entries below is
  # generated at build time via a trivial derivation instead of being
  # pasted directly into this file as an invisible control character.
  esc = builtins.readFile (pkgs.runCommand "fastfetch-esc-byte" { } ''printf '\033' > $out'');

  logoPath = "${config.xdg.configHome}/fastfetch/ascii-logo.txt";
  # Icons by codepoint (home/icons.nix), so a rewrite can't silently drop them.
  icons = import ./icons.nix { inherit lib; };
  shared = import ./theme/default.nix;
  inherit (shared.fastfetch) software hardware;
  softwareAccent = software;
  hardwareAccent = hardware;
in
{
  # Omarchy-specific `omarchy-*` helper commands swapped for NixOS/flake
  # analogues: nixos-version, git branch of ~/.nixos, the nixpkgs ref this
  # flake is pinned to (read from flake.lock), and the last
  # `nixos-rebuild switch` date (mtime of /run/current-system) in place of
  # a pending-update count, which has no flake equivalent.
  programs.fastfetch = {
    enable = true;
    settings = {
      logo = {
        type = "file";
        source = logoPath;
        color."1" = softwareAccent;
        padding = {
          top = 3;
          right = 6;
          left = 2;
        };
      };

      modules = [
        "break"
        {
          type = "custom";
          format = "${esc}[90m┌──────────────────────Hardware──────────────────────┐";
        }
        {
          type = "host";
          key = "${icons.ff-host} PC ";
          keyColor = hardwareAccent;
        }
        {
          type = "cpu";
          key = "│ ├${icons.ff-cpu} ";
          showPeCoreCount = true;
          keyColor = hardwareAccent;
        }
        {
          type = "gpu";
          key = "│ ├${icons.ff-gpu} ";
          detectionMethod = "pci";
          keyColor = hardwareAccent;
        }
        {
          type = "display";
          key = "│ ├󱄄 ";
          keyColor = hardwareAccent;
        }
        {
          type = "disk";
          key = "│ ├󰋊 ";
          keyColor = hardwareAccent;
        }
        {
          type = "memory";
          key = "│ ├${icons.ff-memory} ";
          keyColor = hardwareAccent;
        }
        {
          type = "swap";
          key = "└ └󰓡 ";
          keyColor = hardwareAccent;
        }
        {
          type = "custom";
          format = "${esc}[90m└────────────────────────────────────────────────────┘";
        }
        "break"
        {
          type = "custom";
          format = "${esc}[90m┌──────────────────────Software──────────────────────┐";
        }
        {
          type = "command";
          key = " OS ";
          keyColor = softwareAccent;
          text = "echo \"CoelOS $(nixos-version)\"";
        }
        {
          type = "command";
          key = "│ ├󰘬 ";
          keyColor = softwareAccent;
          text = "git -C \"$HOME/.nixos\" rev-parse --abbrev-ref HEAD";
        }
        {
          type = "command";
          key = "│ ├󰔫 ";
          keyColor = softwareAccent;
          text = ''grep -A15 "\"nixpkgs\": {" "$HOME/.nixos/flake.lock" | grep -m1 '"ref"' | sed -E 's/.*"ref": *"([^"]+)".*/\1/' '';
        }
        {
          type = "kernel";
          key = "│ ├${icons.ff-kernel} ";
          keyColor = softwareAccent;
        }
        {
          type = "wm";
          key = "│ ├${icons.ff-wm} ";
          keyColor = softwareAccent;
        }
        {
          type = "de";
          key = "${icons.ff-de} DE";
          keyColor = softwareAccent;
        }
        {
          type = "terminal";
          key = "│ ├${icons.ff-terminal} ";
          keyColor = softwareAccent;
        }
        {
          type = "packages";
          key = "│ ├󰏖 ";
          keyColor = softwareAccent;
        }
        {
          type = "wmtheme";
          key = "│ ├󰉼 ";
          keyColor = softwareAccent;
        }
        {
          type = "command";
          key = "│ ├󰸌 ";
          keyColor = softwareAccent;
          text = "echo -e \"matugen ${esc}[38m●${esc}[37m●${esc}[36m●${esc}[35m●${esc}[34m●${esc}[33m●${esc}[32m●${esc}[31m●\"";
        }
        {
          type = "terminalfont";
          key = "└ └${icons.ff-font} ";
          keyColor = softwareAccent;
        }
        {
          type = "custom";
          format = "${esc}[90m└────────────────────────────────────────────────────┘";
        }
        "break"
        {
          type = "custom";
          format = "${esc}[90m┌────────────────Age / Uptime / Update───────────────┐";
        }
        # Age from /nix (created at install): / is a tmpfs, new on every boot.
        {
          type = "command";
          key = "󱦟 OS Age ";
          keyColor = hardwareAccent;
          text = "echo $(( ($(date +%s) - $(stat -c %W /nix)) / 86400 )) days";
        }
        {
          type = "uptime";
          key = "󱫐 Uptime ";
          keyColor = hardwareAccent;
        }
        {
          type = "command";
          key = "${icons.ff-update} Update ";
          keyColor = hardwareAccent;
          text = "stat -c %y /run/current-system | cut -d' ' -f1";
        }
        {
          type = "custom";
          format = "${esc}[90m└────────────────────────────────────────────────────┘";
        }
      ];
    };
  };

  xdg.configFile."fastfetch/ascii-logo.txt".text = builtins.readFile ./fastfetch/ascii-logo.txt;
}
