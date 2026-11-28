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
        color."1" = "#7acdcd";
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
          keyColor = "#ff99da";
        }
        {
          type = "cpu";
          key = "│ ├${icons.ff-cpu} ";
          showPeCoreCount = true;
          keyColor = "#ff99da";
        }
        {
          type = "gpu";
          key = "│ ├${icons.ff-gpu} ";
          detectionMethod = "pci";
          keyColor = "#ff99da";
        }
        {
          type = "display";
          key = "│ ├󱄄 ";
          keyColor = "#ff99da";
        }
        {
          type = "disk";
          key = "│ ├󰋊 ";
          keyColor = "#ff99da";
        }
        {
          type = "memory";
          key = "│ ├${icons.ff-memory} ";
          keyColor = "#ff99da";
        }
        {
          type = "swap";
          key = "└ └󰓡 ";
          keyColor = "#ff99da";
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
          keyColor = "#7acdcd";
          text = "echo \"CoelOS $(nixos-version)\"";
        }
        {
          type = "command";
          key = "│ ├󰘬 ";
          keyColor = "#7acdcd";
          text = "git -C \"$HOME/.nixos\" rev-parse --abbrev-ref HEAD";
        }
        {
          type = "command";
          key = "│ ├󰔫 ";
          keyColor = "#7acdcd";
          text = ''grep -A15 "\"nixpkgs\": {" "$HOME/.nixos/flake.lock" | grep -m1 '"ref"' | sed -E 's/.*"ref": *"([^"]+)".*/\1/' '';
        }
        {
          type = "kernel";
          key = "│ ├${icons.ff-kernel} ";
          keyColor = "#7acdcd";
        }
        {
          type = "wm";
          key = "│ ├${icons.ff-wm} ";
          keyColor = "#7acdcd";
        }
        {
          type = "de";
          key = "${icons.ff-de} DE";
          keyColor = "#7acdcd";
        }
        {
          type = "terminal";
          key = "│ ├${icons.ff-terminal} ";
          keyColor = "#7acdcd";
        }
        {
          type = "packages";
          key = "│ ├󰏖 ";
          keyColor = "#7acdcd";
        }
        {
          type = "wmtheme";
          key = "│ ├󰉼 ";
          keyColor = "#7acdcd";
        }
        {
          type = "command";
          key = "│ ├󰸌 ";
          keyColor = "#7acdcd";
          text = "echo -e \"matugen ${esc}[38m●${esc}[37m●${esc}[36m●${esc}[35m●${esc}[34m●${esc}[33m●${esc}[32m●${esc}[31m●\"";
        }
        {
          type = "terminalfont";
          key = "└ └${icons.ff-font} ";
          keyColor = "#7acdcd";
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
          keyColor = "#ff99da";
          text = "echo $(( ($(date +%s) - $(stat -c %W /nix)) / 86400 )) days";
        }
        {
          type = "uptime";
          key = "󱫐 Uptime ";
          keyColor = "#ff99da";
        }
        {
          type = "command";
          key = "${icons.ff-update} Update ";
          keyColor = "#ff99da";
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
