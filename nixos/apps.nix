# Programs: java, games, virtual machines and containers (podman).
{ pkgs, ... }:

{
  # ── Java ────────────────────────────────────────────────────
  programs.java.enable = true;

  # ── Games ───────────────────────────────────────────────────
  users.users.xannyx.packages = with pkgs; [
    prismlauncher
  ];

  programs.gamemode.enable = true;
  programs.steam = {
    enable = true;
    package = pkgs.steam.override {
      extraEnv = {
        GAMEMODERUN = "1";
        AMD_VULKAN_ICD = "RADV";
        VKD3D_CONFIG = "dxr,dxr11";
        PROTON_ADD_CONFIG = "fsr4rdna3";
        PROTON_LOCAL_SHADER_CACHE = "1";
        MESA_SHADER_CACHE_MAX_SIZE = "16G";
        MESA_GLSL_CACHE_MAX_SIZE = "16G";
        WINE_VK_VULKAN_ONLY = "1";
        WINEDLLOVERRIDES = "dinput8,dxgi,dsound=n,b";
        DRI_PRIME = "1";
      };
      extraArgs = "-no-cef-sandbox -cef-disable-gpu";
    };
  };

  # ── Virtual machines and containers ─────────────────────────
  programs.virt-manager.enable = true;
  boot.extraModprobeConfig = "options kvm_amd nested=1";

  virtualisation = {
    libvirtd = {
      enable = true;
      qemu = {
        package = pkgs.qemu_kvm;
        runAsRoot = true;
        swtpm.enable = true;
      };
    };
    # Rootless containers: no root daemon and no "docker" group (which would
    # be root without a password). `docker` is an alias for `podman`.
    podman = {
      enable = true;
      dockerCompat = true;
      defaultNetwork.settings.dns_enabled = true; # containers find each other by name
    };
    spiceUSBRedirection.enable = true;
  };

  environment.systemPackages = with pkgs; [
    # Java
    # jdk8
    # jdk17_headless
    jdk21_headless

    # VMs
    qemu
    qemu_full
    quickemu # VM Launcher
    spice # VM Network
    virtiofsd

    # SPICE-related packages for virtual machine support
    spice-gtk
    spice-protocol
    spice-vdagent

    # Containers
    podman-compose
  ];
}
