# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).
{
  outputs,
  pkgs,
  ...
}: {
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
    ./filesystems.nix

    # Custom opinionated modules
    ./development
    ./remote-gui
    ./state-version-guard
    ./bootloader-cleanup
    ./auto-upgrade
    ./github-backup
    ./ports
    ./port-configuration
    ./subdomains
    ./secrets
    ./home-deploy
  ];

  nixpkgs = {
    overlays = [
      outputs.overlays.additions
      outputs.overlays.modifications
      # outputs.overlays.unstable-packages  # requires nixpkgs-unstable input (see flake.nix)
    ];
  };

  networking = {
    hostName = "nixos"; # Define your hostname.
    # wireless.enable = true;  # Enables wireless support via wpa_supplicant.

    # Configure network proxy if necessary
    # proxy.default = "http://user:password@proxy:port/";
    # proxy.noProxy = "127.0.0.1,localhost,internal.domain";

    # Enable networking
    networkmanager.enable = true;

    # Open ports in the firewall.
    # firewall.allowedTCPPorts = [ ... ];
    # firewall.allowedUDPPorts = [ ... ];
    # Or disable the firewall altogether.
    firewall.enable = true;
  };

  # Set your time zone.
  time.timeZone = "America/Los_Angeles";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  virtualisation.docker.enable = true;

  # GNOME on Wayland.  WAYLANDIA-SESSION #17/#28; rationale in
  # docs/wayland-session.md.
  #
  # There is no longer an X11 alternative to weigh: GNOME 49 (NixOS 25.11)
  # deleted the X11 session upstream, and on 26.05
  # `services.displayManager.gdm.wayland` is a *removed* option — "Disabling
  # this option is no longer supported with GNOME 50".  So the session type
  # was decided for us; what this config still gets to choose is whether to
  # keep an Xorg server around, and it does not.
  #
  # `services.xserver.enable` is gone with the same change.  It built an X
  # server that can host no session on a box with no monitor.  X11 *apps* are
  # unaffected: mutter is built with `-Dxwayland_path=${xwayland}`, so
  # Xwayland ships with the compositor, not with Xorg.
  #
  # Both option paths also moved out of `services.xserver` upstream (aliases
  # still resolve on 26.05, but warn).
  #
  # `hardware.pulseaudio` was renamed to `services.pulseaudio`; the alias
  # still resolves on 26.05 but warns.  Keeping it `false` also keeps GDM
  # quiet — GDM warns that PulseAudio support will be removed in 26.11. Its
  # replacement, pipewire, needs rtkit for realtime scheduling.
  security.rtkit.enable = true;

  services = {
    displayManager = {
      gdm.enable = true;

      # Auto-login: accepted risk — this machine lives behind a locked door and is
      # not encrypted at rest.  If the threat model ever changes (shared space, laptop,
      # sensitive data at rest) disable these two lines and enable screen-lock on idle.
      # Full-disk encryption (LUKS) would require a clean reinstall; track in issue #4.
      autoLogin.enable = true;
      autoLogin.user = "paulg";
    };

    desktopManager.gnome.enable = true;

    # Keymap.  These stay under `services.xserver` even with no X server: GDM
    # sets `services.displayManager.enable`, which turns on the internal
    # `services.graphical-desktop` module, which renders the xkb settings into
    # /etc/X11/xorg.conf.d/00-keyboard.conf — the file localectl reads and GNOME
    # follows for the Wayland session and the greeter.
    xserver = {
      xkb.layout = "us";
      xkb.variant = "";
    };

    # No CUPS: nothing prints from this box, and cupsd is a network-facing
    # daemon with a long CVE history.  `false` is also the default; it is
    # written out so the decision is recorded (security review #7).
    printing.enable = false;

    # Enable sound with pipewire.
    # sound.enable = true;
    pulseaudio.enable = false;

    pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
      # If you want to use JACK applications, uncomment this
      #jack.enable = true;

      # use the example session manager (no others are packaged yet so this is enabled by default,
      # no need to redefine it in your config for now)
      #media-session.enable = true;
    };

    # Enable the OpenSSH daemon.
    #
    # Threat model (security review #7): assume code on this box can one day be
    # hostile — a poisoned npm/cargo package, a hijacked agent running as
    # paulg.  The ssh client is a Windows PC used for banking and email, so
    # every channel that lets the box reach *back* into the client is refused
    # here, server-side, regardless of how the client is configured:
    #
    #   * AllowAgentForwarding = false — a forwarded agent would let any
    #     process on the box sign with the Windows key for as long as the
    #     session lasts.  Git pushes from the box use the box's own
    #     credentials, so nothing needs it.
    #   * AllowTcpForwarding = "local" — keeps `ssh -L` (the client reaching
    #     the box's loopback services) and refuses `ssh -R`, which would open
    #     a listener on the box that leads back into Windows.
    #   * AllowStreamLocalForwarding — set in ./remote-gui, next to the other
    #     remote-GUI refusals; it is the unix-socket channel waypipe used.
    #
    # sshd_config(5) is candid that refusing forwarding does not stop a user
    # with a shell from running their own relay.  What it does stop is the
    # client *offering* one, which is the half that touches Windows.
    openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        PermitRootLogin = "no";
        KbdInteractiveAuthentication = false;
        AllowAgentForwarding = false;
        AllowTcpForwarding = "local";
        AllowUsers = ["paulg"];
      };
    };

    # Enable mDNS
    avahi = {
      enable = true;
      nssmdns4 = true;
      publish.enable = true;
      publish.addresses = true;
      # publish.workstation = true;
    };

    subdomains = let
      # docs/lan-tls.md step 6: the one switch.  Flip it once steps 1-5 are
      # done (secrets/nixos.yaml holds cloudflare-dns-token, and the public
      # *.home record reaches your devices).  false keeps nixos.local and
      # Caddy's own internal CA, as before; flipping it back is the rollback.
      trustedLan = true;
    in {
      enable = true;
      backend = "caddy";
      baseDomain =
        if trustedLan
        then "home.maishatu.com"
        else "nixos.local";
      tls.enable = trustedLan;

      hosts = {
        # A DNS label (no underscore), so a public certificate can name it.
        # Caddy runs on the host, where the container name "file_host" does
        # not resolve; the container publishes 3000 on the host's loopback.
        "file-host" = {
          enable = true;
          proxyPass = "http://127.0.0.1:3000";
        };
        # The app (paulgsc/some-ui infra/compose/www.yml): its nginx serves
        # plain HTTP on 5172, and Caddy does the TLS.  /api/file-host and
        # /api/tts are proxied by that same nginx listener.
        "www" = {
          enable = true;
          proxyPass = "http://127.0.0.1:5172";
        };
        # `vite dev` for apps/www, bound to 127.0.0.1:5173 (its
        # allowedHosts names this host).  Caddy carries the HMR websocket too.
        "dev" = {
          enable = true;
          proxyPass = "http://127.0.0.1:5173";
        };
        # Dashboards from paulgsc/server's compose files, each published on
        # 127.0.0.1 only.  Grafana and Metabase are told these addresses
        # (GF_SERVER_ROOT_URL, MB_SITE_URL) for their links and redirects.
        "grafana" = {
          enable = true;
          proxyPass = "http://127.0.0.1:3001";
        };
        "metabase" = {
          enable = true;
          proxyPass = "http://127.0.0.1:3030";
        };
        # No login of its own: anyone on the LAN can browse Redis here.
        "redisinsight" = {
          enable = true;
          proxyPass = "http://127.0.0.1:5540";
        };
        # Extension builds that `ext-drop` (home-manager/shell/ext-drop) keeps,
        # downloaded by the Windows browser.  Windows pulls; the box never
        # writes to it (no /mnt/c, no scp into WSL).  Read-only, no login:
        # anyone on the LAN can download these zips.  docs/ext-drop.md.
        "builds" = {
          enable = true;
          root = "/srv/builds";
          browse = true;
        };
      };
    };
  };

  # Enable touchpad support (enabled default in most desktopManager).
  # services.xserver.libinput.enable = true;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.paulg = {
    isNormalUser = true;
    description = "Paul Gathondu";
    extraGroups = ["networkmanager" "wheel" "docker"];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMJI8w7UZiLQLavfBW2SAmCPzTc817tgedFhLeakGue"
    ];
    packages = with pkgs; [
      #  thunderbird
    ];
  };

  systemd = {
    # Workaround for GNOME autologin: https://github.com/NixOS/nixpkgs/issues/103746#issuecomment-945091229
    services."getty@tty1".enable = false;
    services."autovt@tty1".enable = false;

    # ext-drop's builds, served by the "builds" host above: paulg writes them,
    # and 0755 lets Caddy read them.
    tmpfiles.rules = ["d /srv/builds 0755 paulg users -"];
  };

  # Install firefox.
  programs.firefox = {
    enable = true;
    # ESR: a new major version about once a year instead of every four
    # weeks, with security fixes in between.  Every major version a switch
    # brings in rewrites the profile's storage, and one that goes backwards
    # (an older lockfile, a rollback) can leave it unreadable — the wrapper
    # sets MOZ_ALLOW_DOWNGRADE, so Firefox won't refuse.
    #
    # Named, not `firefox-esr`: on 26.05 that is still ESR 140, thirteen
    # majors behind the 153 this profile was last opened with.  When 153
    # leaves nixpkgs the eval fails, and the bump to the next ESR is made
    # here, by hand, forwards.
    package = pkgs.firefox-esr-153;
    # uBlock Origin as a policy-installed extension, default settings, rather
    # than a hand install that lives only in the profile.  Firefox re-checks
    # it on every launch and reinstalls it if it is missing or broken, so a
    # switch that moves Firefox's version can't leave it half-working.
    # `force_installed` also means it can't be removed from about:addons.
    policies.ExtensionSettings."uBlock0@raymondhill.net" = {
      installation_mode = "force_installed";
      install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
    };
  };

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    vim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
    wget
    git
    bash
    gcc
    gnumake
  ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  #
  # It does NOT move with the channel.  A release bump changes which nixpkgs
  # this machine builds from; stateVersion records which release its *state*
  # was laid down by, and rewriting it is a data migration wearing a one-line
  # diff.  ./state-version-guard fails the eval if this line drifts, and
  # .github/workflows/check.yml holds the same value in a second file.
  # WAYLANDIA-SESSION #17/#31.
  system.stateVersion = "23.11"; # Did you read the comment?
}
