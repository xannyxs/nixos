{ pkgs, pkgs-master, ... }:

{
  programs.vscode = {
    enable = true;
    package = pkgs.vscode.fhs;
  };

  programs.starship.enable = true;
  programs.brave-origin = {
    enable = true;
    package = pkgs-master.brave-origin; # TODO: drop once in nixos-unstable
  };

  home.packages = with pkgs; [
    # CLI
    bc
    dig
    htop
    jq
    moreutils
    tree

    # Browsers
    librewolf

    # Media
    obs-studio
    strawberry

    # Messaging
    telegram-desktop

    # Networking
    filezilla
    openvpn
    proton-vpn-cli
    qbittorrent
    rclone
    tigervnc

    # Photos & Graphics
    exiftool
    gimp
    libjxl
    libraw
    rawtherapee

    # Development
    claude-code
    devenv

    # Mobile
    ifuse
    libimobiledevice

    # Misc
    astroterm
    qalculate-gtk

    rpi-imager
    gparted
    calibre

    # Games
    ckan

    cloc
    irssi

    abcde
    cdparanoia
    flac
    lame
    scribus
    heroic

    rsync
    # Electron 44.11+/45.4+ can pass webRequest details without a `frame`, which crashes
    # Obsidian 1.15.1 ("Cannot read properties of undefined (reading 'origin')").
    # Patch: cancel app:// requests that have no frame. TODO: drop once Obsidian fixes it.
    (obsidian.overrideAttrs (old: {
      nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ asar ];
      postInstall = (old.postInstall or "") + ''
        asar extract $out/share/obsidian/obsidian.asar obsidian-src
        substituteInPlace obsidian-src/main.js --replace-fail \
          'let{frame:d,url:g}=i,C=d.origin,T=!0;' \
          'let{frame:d,url:g}=i;if(!d){s({cancel:!0});return}let C=d.origin,T=!0;'
        rm $out/share/obsidian/obsidian.asar
        asar pack obsidian-src $out/share/obsidian/obsidian.asar
      '';
    }))

    signal-desktop
    rustdesk-flutter

    davinci-resolve-studio
    brave
  ];

  programs.mpv = {
    enable = true;

    config = {
      hwdec = "vaapi-copy";
      hwdec-codecs = "all";

      vo = "gpu-next";
      gpu-api = "vulkan";

      keep-open = "yes";
      save-position-on-quit = true;
      osd-bar = false;
      border = false;

      sub-auto = "fuzzy";
      slang = "en,eng,nl,dut";
      alang = "en,eng";
      sub-font-size = 40;
    };

    scriptOpts = {
      osc = {
        scalewindowed = 1.0;
        vidscale = false;
      };
    };
  };

  home.file.".config/abcde/abcde.conf".text =
    "OUTPUTTYPE=\"flac,mp3\"
    FLACOPTS=\"--best\"
    LAMEOPTS=\"-b 320\"
    EYED3OPTS=\"--non-std-genres\"
    OUTPUTFORMAT='\${OUTPUT}/\${ARTISTFILE}/\${ALBUMFILE}/\${TRACKNUM} - \${TRACKFILE}'
    VAOUTPUTFORMAT='\${OUTPUT}/Various Artists/\${ALBUMFILE}/\${TRACKNUM} - \${ARTISTFILE} - \${TRACKFILE}'
  ";

  home.shellAliases = {
    abcde = "abcde -c ~/.config/abcde/abcde.conf";
  };
}
