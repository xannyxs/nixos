# Boot, kernel, CPU/GPU, sound, bluetooth and other hardware.
# (Disks and filesystems are in hardware-configuration.nix, which is generated.)
{ pkgs, lib, ... }:

{
  # ── Boot and secure boot (lanzaboote) ───────────────────────
  boot.loader.systemd-boot.enable = lib.mkForce false;
  boot.lanzaboote.configurationLimit = 8;

  boot.lanzaboote = {
    enable = true;
    pkiBundle = "/var/lib/sbctl";
    measuredBoot = {
      enable = false;
      # pcrs = [
      #   0
      #   4
      #   7
      # ];
    };
  };

  # ── Kernel ──────────────────────────────────────────────────
  boot.kernelPackages = pkgs.linuxKernel.packages.linux_zen;

  boot.kernelParams = [
    "quiet"
    "fbcon=nodefer"
    "vt.global_cursor_default=0"
    "spectre_v2=on"
    "spec_store_bypass_disable=on"
    "mds=full,nosmt"
    "mitigations=auto"
    "usbcore.autosuspend=-1"
    "usbhid.mousepoll=0"
    "amdgpu.abmlevel=1"
    "amd_pstate=active"
  ];

  boot.initrd.kernelModules = [
    "tpm_crb"
  ];

  # ── CPU and GPU ─────────────────────────────────────────────
  hardware.cpu.amd.updateMicrocode = true;

  hardware.graphics = with pkgs; {
    enable = true;
    enable32Bit = true;
    extraPackages = [
      rocmPackages.clr
      rocmPackages.clr.icd
      mesa
    ];
  };

  services.xserver.videoDrivers = [ "amdgpu" ];

  services.power-profiles-daemon.enable = true;

  # services.udev.extraRules = ''
  #   # Disable wake from keyboard (assuming AT Keyboard interface)
  #   ACTION=="add", SUBSYSTEM=="serio", DRIVERS=="atkbd", ATTR{power/wakeup}="disabled"
  #
  #   # Disable wake from the specific Framework 16 touchpad
  #   ACTION=="add", SUBSYSTEM=="i2c", DRIVERS=="i2c_hid_acpi", ATTRS{name}=="PIXA3854:00", ATTR{power/wakeup}="disabled"
  #
  #   # Optional: Disable wake from Lid open (PNP0C0D). Comment out if you want wake-on-lid-open.
  #   # ACTION=="add", SUBSYSTEM=="acpi", DRIVERS=="button", ATTRS{hid}=="PNP0C0D", ATTR{power/wakeup}="disabled"
  # '';

  # ── Sound ───────────────────────────────────────────────────
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    wireplumber.enable = true;
  };

  # ── Bluetooth ───────────────────────────────────────────────
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = false;
    settings = {
      General = {
        Enable = "Source,Sink,Media,Socket";
      };
    };

    input = {
      General = {
        UserspaceHID = true; # For Magic mouse and keyboard
      };
    };
  };
  services.blueman.enable = true;

  # ── Keyboard (QMK) ──────────────────────────────────────────
  hardware.keyboard.qmk.enable = true;

  # ── USBGuard (not in use, uncomment to switch back) ─────────
  # services.usbguard = {
  #   enable = true;
  #   dbus.enable = true;
  #   implicitPolicyTarget = "block";
  #   presentControllerPolicy = "keep";
  #   IPCAllowedUsers = [
  #     "root"
  #     "xannyx"
  #   ];
  # };
  # Also add to the list below: usbguard-notifier usbutils exfat exfatprogs gparted

  environment.systemPackages = with pkgs; [
    # Secure boot / TPM
    sbctl
    tpm2-tools
    tpm2-tss

    # GPU / power monitoring
    mesa
    vulkan-tools
    clinfo
    powertop
    nvtopPackages.amd
    radeontop

    # Sound
    pamixer
    pavucontrol
    pulseaudio
  ];
}
