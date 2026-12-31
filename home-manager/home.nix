# This is your home-manager configuration file
# Use this to configure your home environment (it replaces ~/.config/nixpkgs/home.nix)
{
  config,
  pkgs,
  ...
}: {
  # You can import other home-manager modules here
  imports = [
    # If you want to use modules your own flake exports (from modules/home-manager):
    # outputs.homeManagerModules.example

    # Or modules exported from other flakes (such as nix-colors):
    # inputs.nix-colors.homeManagerModules.default
    ./shell/tmux
    ./shell/git
    ./shell/disk
    ./shell/clipboard
    ./shell/docker
    ./shell/headed-test
    ./shell/ext-drop
  ];

  home = {
    username = "paulg";
    homeDirectory = "/home/paulg";
  };

  # Add stuff for your user as you see fit:
  # programs.neovim.enable = true;
  home.packages = with pkgs; [
    # Networking Tools
    curl
    caddy

    # Shell Enahancements
    fzf
    vim-custom
    # tmux
    ripgrep

    # nix tools
    # nix-update
    # nixpkgs-review
    # nix-serve
    # nixpkgs-fmt
    # nixfmt-rfc-style
    # nix-output-monitor
    # cmtr

    # Rust tools
    bandwhich
    procs
    # sd
    # bat
    # eza
    # fd
    # gpg-tui
    # genpass
    # hyperfine

    # Node
    # The `nodePackages` set was removed from nixpkgs in 2026-03; what
    # survived moved to the top level under the same names.
    nodejs_latest
    pnpm
    prettier

    # Development Error Analysis Tools
    cargo-errors
    clippy-issues

    # Docker packages, TUIs (lazydocker/ctop/dive) and scripts
    # (docker-doctor/docker-reap) live in ./shell/docker
    yamllint
    yamlfmt

    # DB
    sqlite
    sql-formatter

    # typst toolkit
    typst
    tinymist
    reading
  ];

  programs.bash = {
    enable = true;

    # ensure bash history keeps only unique commands
    historyControl = ["erasedups" "ignoredups"];

    # optional: make history bigger and append to file
    # historyFileSize = 10000;
    # historySize = 10000;
    # historyOptions = ["histappend" "cmdhist" "expand_history"];
  };

  # Enable home-manager (git is configured in ./shell/git)
  programs.home-manager.enable = true;

  # Nicely reload system units when changing configs
  systemd.user = {
    startServices = "sd-switch";

    services.hm-garbage-collector = {
      Unit = {
        Description = "Cleanup old Home Manager generations";
      };
      Service = {
        Type = "oneshot";
        # RETENTION POLICY: 30 days (matches nixos/bootloader-cleanup).
        # Logs /nix/store size before/after so `journalctl --user -u hm-garbage-collector`
        # shows whether GC actually reclaimed anything.
        ExecStart = let
          gc = pkgs.writeShellScript "hm-gc.sh" ''
            before=$(${pkgs.coreutils}/bin/du -sb /nix/store 2>/dev/null | ${pkgs.coreutils}/bin/cut -f1 || echo 0)
            ${pkgs.home-manager}/bin/home-manager expire-generations "-30 days"
            ${pkgs.nix}/bin/nix-collect-garbage
            after=$(${pkgs.coreutils}/bin/du -sb /nix/store 2>/dev/null | ${pkgs.coreutils}/bin/cut -f1 || echo 0)
            reclaimed=$(( ''${before:-0} - ''${after:-0} ))
            echo "hm-gc: /nix/store $(${pkgs.coreutils}/bin/numfmt --to=iec ''${before:-0}) -> $(${pkgs.coreutils}/bin/numfmt --to=iec ''${after:-0}) (reclaimed $(${pkgs.coreutils}/bin/numfmt --to=iec ''${reclaimed#-}))"
          '';
        in "${gc}";
      };
    };

    # Tells home how long Rust Rounds' exercises were worked on (docs/reading.md). Work
    # that home hasn't taken stays on this machine and goes the next time.
    services.reading-send = {
      Unit = {
        Description = "Send measured exercise time home";
        ConditionPathExists = "%S/reading/desk-token"; # only once `reading pair` was run
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${pkgs.reading}/bin/reading _send";
      };
    };

    # Off: nothing starts it. The owner reads what it runs first (2026-12-31). To turn it
    # on, add `Install = {WantedBy = ["timers.target"];};` here.
    timers.reading-send = {
      Unit = {Description = "Send measured exercise time home";};
      Timer = {
        # By the clock: counted from its last run, it might never run again once
        # the condition above had skipped it.
        OnCalendar = "*:0/5";
      };
    };

    timers.hm-garbage-collector = {
      Unit = {Description = "Weekly cleanup of Home Manager generations";};
      Timer = {
        OnCalendar = "weekly";
        Persistent = true;
      };
      Install = {WantedBy = ["timers.target"];};
    };
  };

  # https://nixos.wiki/wiki/FAQ/When_do_I_update_stateVersion
  #
  # Home-manager's half of the pin — same rule as nixos/state-version-guard,
  # and the reason the 26.05 release notes' "State Version Changes" section
  # (zsh dotDir, xdg.userDirs, firefox configPath, neovim plugin defaults …)
  # is inert here: every one of those is gated on stateVersion >= 26.05.
  # WAYLANDIA-SESSION #17/#31.
  home.stateVersion = "23.05";

  assertions = [
    {
      assertion = config.home.stateVersion == "23.05";
      message = ''
        home.stateVersion moved off "23.05".  A channel bump must not touch it;
        see nixos/state-version-guard for why.
      '';
    }
  ];
}
