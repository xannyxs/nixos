# Saturn: Framework 16 (AMD 7040)
#
# This is the starting point. Every other file is imported from here:
#   hardware.nix      boot, secure boot, kernel, CPU/GPU, sound, bluetooth
#   security.nix      sudo, apparmor, kernel hardening, firejail
#   network.nix       wifi, tailscale, firewall, printing
#   desktop.nix       XFCE, login screen, fonts, screen colour, st terminal
#   apps.nix          java, steam/games, VMs and docker
#   ai.nix            local LLMs (llama-swap) and text-to-speech
#   sandbox.nix       sandbox for AI coding agents (command: agent)
#   dev-vm.nix        isolated dev VM, feels local (command: dev)
#   my-packages.nix   packages I build myself (not in nixpkgs)
{ inputs, pkgs, ... }:

{
  imports = [
    inputs.nixos-hardware.nixosModules.framework-16-7040-amd
    inputs.lanzaboote.nixosModules.lanzaboote

    ./hardware-configuration.nix
    ./hardware.nix
    ./security.nix
    ./network.nix
    ./desktop.nix
    ./apps.nix
    ./ai.nix
    ./sandbox.nix
    ./dev-vm.nix
  ];

  networking.hostName = "saturn";

  # Make my own packages available as pkgs.<name>
  nixpkgs.overlays = [ inputs.self.overlays.default ];

  # ── Nix itself ──────────────────────────────────────────────
  nixpkgs.config.allowUnfree = true;

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    allowed-users = [ "@wheel" ];
    trusted-users = [
      "root"
      "@wheel"
    ];
  };

  # Optimize storage and automatic scheduled GC running
  # If you want to run GC manually, use commands:
  # `nix-store --optimize` for finding and eliminating redundant copies of identical store paths
  # `nix-store --gc` for optimizing the nix store and removing unreferenced and obsolete store paths
  # `nix-collect-garbage -d` for deleting old generations of user profiles
  nix.settings.auto-optimise-store = true;
  nix.optimise.automatic = true;
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };

  # ── My user ─────────────────────────────────────────────────
  users.users.xannyx = {
    isNormalUser = true;
    description = "a user";
    extraGroups = [
      "networkmanager"
      "input"
      "wheel"
      "video"
      "audio"
      "tss"
      "docker"
      "usb"
      "kvm"
      "libvirtd"
    ];
    shell = pkgs.zsh;

    packages = with pkgs; [
      (writeShellScriptBin "obs" ''
        export GDK_BACKEND=x11
          ${obs-studio}/bin/obs "$@"
      '')
    ];
  };

  # ── Language, time, keyboard ────────────────────────────────
  services.automatic-timezoned.enable = true;
  services.timesyncd.enable = true;

  services.xserver = {
    xkb.layout = "us";
    xkb.variant = "";
  };

  i18n.supportedLocales = [
    "en_US.UTF-8/UTF-8"
  ];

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

  # ── Shell and editor ────────────────────────────────────────
  programs.zsh.enable = true;
  programs.nix-ld.enable = true;

  programs.neovim = {
    defaultEditor = true;
    enable = true;
  };

  environment.variables = {
    SUDO_EDITOR = "nvim";
    SYSTEMD_EDITOR = "nvim";
    EDITOR = "nvim";
  };

  # ── Basic system services ───────────────────────────────────
  services.dbus.enable = true;
  services.upower.enable = true;
  services.fwupd.enable = true;

  # ── Basic tools ─────────────────────────────────────────────
  environment.systemPackages = with pkgs; [
    # Spell checking
    nuspell
    hyphen
    hunspell
    hunspellDicts.en_US
    hunspellDicts.en_GB-ize
    hunspellDicts.nl_nl

    # Phones / MTP devices
    libmtp

    # Command line
    git
    wget
    curl
    zip
    unzip
    parted
    niv

    lsof
    iftop
    nmap
    tcpdump

    python3
  ];

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "24.11"; # Did you read the comment?
}
