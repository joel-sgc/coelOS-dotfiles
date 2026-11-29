# System jobs: rebuild / update / switch / purge as coel-job.service, shown on
# the Quickshell island (home/quickshell/island/sources/SystemJobSource.qml).
# Design: example/System Jobs.dc(1).html. See README.md here.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.coel-job;
  script = ./coel_job.py;
  python = "${pkgs.python3}/bin/python3 -I ${script}";

  tools = lib.makeBinPath [
    config.nix.package
    config.system.build.nixos-rebuild
    config.systemd.package
    pkgs.nvd
    pkgs.git
    pkgs.util-linux # runuser
    pkgs.coreutils
  ];

  settings = pkgs.writeText "coel-job.json" (
    builtins.toJSON {
      inherit (cfg) user flake host;
    }
  );

  exec = pkgs.writeShellScript "coel-job-exec" ''
    export PATH=${tools}
    export HOME=/root
    # Builds belong to the daemon: cancelling the unit drops the connection.
    export NIX_REMOTE=daemon
    exec ${python} exec ${settings} "$@"
  '';

  # The only two programs Polkit lets the user run as root. Everything root
  # does is decided by coel_job.parse_job's fixed list.
  root = pkgs.writeShellScriptBin "coel-job-root" ''
    export PATH=${tools}
    exec ${python} root ${exec} "$@"
  '';
  drop = pkgs.writeShellScriptBin "coel-job-drop" ''
    exec ${python} drop
  '';

  client = pkgs.writeShellScriptBin "coel-job" ''
    export PATH=${tools}:$PATH
    exec ${python} client ${root}/bin/coel-job-root ${drop}/bin/coel-job-drop "$@"
  '';

  action =
    {
      id,
      message,
      program,
      argv1 ? null,
      active ? "auth_admin",
    }:
    ''
      <action id="org.coelos.job.${id}">
        <description>${message}</description>
        <message>${message}</message>
        <defaults>
          <allow_any>auth_admin</allow_any>
          <allow_inactive>auth_admin</allow_inactive>
          <allow_active>${active}</allow_active>
        </defaults>
        <annotate key="org.freedesktop.policykit.exec.path">${program}</annotate>
        ${lib.optionalString (
          argv1 != null
        ) ''<annotate key="org.freedesktop.policykit.exec.argv1">${argv1}</annotate>''}
      </action>
    '';

  # One action per job so the dialog can name it. auth_admin (never _keep):
  # every job asks.
  jobAction =
    id: message:
    action {
      inherit id message;
      program = "${root}/bin/coel-job-root";
      argv1 = id;
    };

  policy = pkgs.writeTextDir "share/polkit-1/actions/org.coelos.job.policy" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
      "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
    <policyconfig>
    ${jobAction "rebuild" "Authentication is needed to rebuild coelOS from ${cfg.flake}#${cfg.host} and switch to it."}
    ${jobAction "update" "Authentication is needed to update flake inputs and rebuild coelOS."}
    ${jobAction "switch" "Authentication is needed to switch to another system generation."}
    ${jobAction "boot" "Authentication is needed to change the generation that boots next."}
    ${jobAction "purge" "Authentication is needed to delete old generations and collect garbage."}
    ${action {
      id = "drop";
      message = "Authentication is needed to drop queued system jobs.";
      program = "${drop}/bin/coel-job-drop";
      active = "yes";
    }}
    </policyconfig>
  '';
in
{
  options.services.coel-job = {
    enable = lib.mkEnableOption "background system jobs (coel-job)";
    user = lib.mkOption {
      type = lib.types.str;
      description = "Owner of the flake; flake commands run as this user.";
    };
    flake = lib.mkOption {
      type = lib.types.str;
      description = "Path of the flake to rebuild.";
    };
    host = lib.mkOption {
      type = lib.types.str;
      default = config.networking.hostName;
      description = "nixosConfigurations attribute to build.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      client
      policy
      pkgs.nvd
    ];
    environment.pathsToLink = [ "/share/polkit-1" ];

    security.polkit.enable = true;
    # Cancelling needs no prompt; starting a job always asks.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units" &&
            action.lookup("unit") == "coel-job.service" &&
            action.lookup("verb") == "stop" &&
            subject.user == ${builtins.toJSON cfg.user}) {
          return polkit.Result.YES;
        }
      });
    '';

    # Last result and per-generation history survive reboots.
    systemd.tmpfiles.rules = [ "d /var/lib/coel-job 0755 root root -" ];
  };
}
