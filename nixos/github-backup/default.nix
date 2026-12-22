# Nightly copy of the GitHub repositories that matter, kept on this machine
# with every earlier night: code, issues and pull requests.  What it keeps and
# how to restore: docs/github-backup.md.
#
# Its own unit and timer, apart from nixos-upgrade: neither waits for, or
# fails with, the other.
{
  config,
  lib,
  pkgs,
  ...
}: let
  metricsDir = "/var/lib/upgrade-report/metrics";

  backup = pkgs.writeShellApplication {
    name = "github-backup-nightly";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gawk
      gitMinimal
      github-backup
      gnugrep
    ];
    text = builtins.readFile ./backup.sh;
  };
in {
  systemd = {
    services.github-backup = {
      description = "Back up GitHub repositories, issues and pull requests";
      # A nightly switch must not cut a running backup short.
      restartIfChanged = false;
      after = ["network-online.target"];
      wants = ["network-online.target"];
      environment = {
        ROOT = "/var/lib/github-backup";
        METRICS_DIR = metricsDir;
        OWNER = "paulgsc";
        # Smallest first, so the first night's long one holds nobody up.
        REPOS = "dotfiles testing server some-ui";
        # Issues and Deployments on dotfiles, and, like every fine-grained
        # token, read access to all public repositories.
        TOKEN_FILE = config.sops.secrets.github-issues-token.path;
        # This is the system's own disk: under 10 GiB free, save nothing and
        # say so rather than fill it.
        MIN_FREE_BYTES = toString (10 * 1024 * 1024 * 1024);
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe backup;
        # The root disk, not /mnt/storage: that one may be missing at boot
        # (nofail), and as NTFS it can't stop another user deleting the
        # backup.  Here only root can write, and anyone can read.
        StateDirectory = "github-backup";
        # Each fetch has its own timeout (backup.sh); these add up to less.
        TimeoutStartSec = "21h";
        # MIN_FREE_BYTES is checked before each fetch.  With no file over 3 GiB,
        # one fetch and git's repacked copy of it fit in those 10.
        LimitFSIZE = "3G";
        Nice = 10;
        IOSchedulingClass = "idle";
        ProtectSystem = "strict";
        ReadWritePaths = [metricsDir];
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
    };

    timers.github-backup = {
      wantedBy = ["timers.target"];
      timerConfig = {
        # Before the upgrade at 04:40.
        OnCalendar = "02:40";
        RandomizedDelaySec = "20min";
        # Catch up a night missed while the machine was off.
        Persistent = true;
      };
    };

    # node_exporter reads this folder (nixos/auto-upgrade); the unit can't
    # start without it.
    tmpfiles.rules = ["d ${metricsDir} 0755 root root -"];
  };

  sops.secrets.github-issues-token = {};
}
