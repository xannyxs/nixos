# XFCE desktop, login screen, fonts, screen colour and the st terminal.
{ pkgs, inputs, ... }:

let
  themeColors = {
    background = "#1e1e2e";
    text = "#cdd6f4";
    accent = "#89b4fa";
    surface = "#313244";
  };

  # Warm screen colour in the evening
  xsct-auto = pkgs.writeShellScript "xsct-auto" ''
    hour=$(date +%H)
    if [ "$hour" -ge 6 ] && [ "$hour" -lt 20 ]; then
      ${pkgs.xsct}/bin/xsct 0
    else
      ${pkgs.xsct}/bin/xsct 4000
    fi
  '';
in
{
  # ── XFCE and login screen ───────────────────────────────────
  services.xserver = {
    enable = true;
    desktopManager = {
      xfce.enable = true;
      xterm.enable = false;
    };

    displayManager.lightdm = {
      enable = true;
      greeters.gtk.enable = false;
      greeters.mini = {
        enable = true;
        user = "xannyx";
        extraConfig = ''
          [greeter]
          show-password-label = true
          show-input-cursor = true
          password-alignment = left
          [greeter-theme]
          background-color = "${themeColors.background}"
          text-color = "${themeColors.text}"
          border-color = "${themeColors.accent}"
          password-background-color = "${themeColors.surface}"
          background-image = ""
          error-color = "#f38ba8"
          window-color = "#181825"
          border-color = "#89b4fa"
          password-color = "#cdd6f4"
        '';
      };
    };
  };

  services.displayManager.defaultSession = "xfce";

  environment.xfce.excludePackages = with pkgs; [
    xfce4-taskmanager
    xfce4-terminal
    parole
    xterm
  ];

  programs.thunar = {
    enable = true;
    plugins = with pkgs; [
      thunar-archive-plugin
      thunar-media-tags-plugin
      thunar-volman
    ];
  };

  services.gvfs.enable = true;
  services.tumbler.enable = true;

  # ── Touchpad ────────────────────────────────────────────────
  services.libinput = {
    enable = true;
    touchpad = {
      tapping = true;
      accelProfile = "adaptive";
      naturalScrolling = true;
      clickMethod = "clickfinger";
    };
  };

  # ── Screen lock ─────────────────────────────────────────────
  systemd.user.services.xss-lock = {
    description = "Lock X session using slock";
    wantedBy = [ "graphical-session.target" ];
    serviceConfig.ExecStart = "${pkgs.xss-lock}/bin/xss-lock -- ${pkgs.slock}/bin/slock";
  };

  # ── Flatpak and portals ─────────────────────────────────────
  services.flatpak.enable = true;
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };

  # ── Screens and colour temperature ──────────────────────────
  services.autorandr.enable = true;

  systemd.user.services.xsct-auto = {
    description = "Set screen color temperature based on time of day";
    wantedBy = [ "graphical-session.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${xsct-auto}";
    };
  };

  systemd.user.services.xsct-resume = {
    description = "Restore screen color temperature after sleep";
    wantedBy = [ "sleep.target" ];
    after = [ "sleep.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = "yes";
      ExecStart = "${pkgs.coreutils}/bin/true";
      ExecStop = "${xsct-auto}";
    };
  };

  systemd.user.timers.xsct-auto = {
    description = "Hourly screen color temperature update";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "hourly";
      Persistent = true;
    };
  };

  # ── Fonts ───────────────────────────────────────────────────
  # Environment variables for better font rendering
  environment.variables = {
    FREETYPE_PROPERTIES = "truetype:interpreter-version=40";
  };

  fonts = {
    fontDir.enable = true;
    packages = with pkgs; [
      routed-gothic

      # Sans-serif fonts
      source-sans
      open-sans
      roboto
      inter
      noto-fonts

      # Serif fonts
      source-serif
      libre-baskerville
      merriweather
      ibm-plex

      # Monospace fonts
      jetbrains-mono
      fira-code
      source-code-pro
    ];

    fontconfig = {
      enable = true;
      antialias = true;
      hinting = {
        enable = true;
        style = "slight";
      };
      subpixel = {
        rgba = "rgb";
        lcdfilter = "default";
      };
    };
  };

  # ── st terminal, built from my own repo ─────────────────────
  nixpkgs.overlays = [
    (self: super: {
      st = super.st.overrideAttrs (oldAttrs: {
        pname = "st-custom";
        version = "unstable";
        src = inputs.st-src;
        buildInputs = oldAttrs.buildInputs ++ (with super; [ harfbuzz ]);
      });
    })
  ];

  environment.systemPackages = with pkgs; [
    st

    home-manager
    file-roller
    poweralertd
    playerctl

    libcanberra-gtk3
    xkill
    xclip

    slock
    xss-lock

    corefonts

    xsct
    brightnessctl
    nwg-displays
    arandr
    autorandr
  ];
}
