{
  pkgs,
  userConfig,
  ...
}:

{
  imports = [
    ./git.nix
    ./lazygit.nix
    ./nvim.nix
    ./tmux.nix
    ./zsh.nix
    ./programs.nix
    ./xfce.nix
    ./gtk.nix
  ];

  nixpkgs.config.allowUnfree = true;

  # TODO: remove once nixpkgs fixes it. pyopenjtalk-plus test expects the
  # pre-3.14 CPython TypeError wording; breaks piper-tts -> calibre.
  nixpkgs.overlays = [
    (final: prev: {
      # calibre's test_speech_dispatcher fails: speechd module missing on 3.14
      calibre = prev.calibre.overrideAttrs (_: {
        doCheck = false;
        doInstallCheck = false;
      });
      pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
        (pyfinal: pyprev: {
          pyopenjtalk-plus = pyprev.pyopenjtalk-plus.overridePythonAttrs (_: {
            doCheck = false;
          });
        })
      ];
    })
  ];

  fonts.fontconfig = {
    enable = true;
    defaultFonts = {
      monospace = [ "Berkeley Mono" ];
    };
  };

  home = {
    username = "${userConfig.name}";
    homeDirectory = "/home/${userConfig.name}";
    packages = with pkgs; [
      nerd-fonts.jetbrains-mono
      nerd-fonts.fira-code

      # custom-stremio

      ripgrep
      delta
      sbctl
      figlet
      zsh

      wget
      curl
      zip
      unzip
      fastfetch

      # C / C++
      gcc
      gnumake
      cmake
      nasm

      # Python
      python3
      pipenv

      nodejs_24
      typescript

      # Programs
      libreoffice
      wireshark
      ffmpeg
    ];
  };

  # Home Manager can also manage your environment variables through
  # 'home.sessionVariables'. These will be explicitly sourced when using a
  # shell provided by Home Manager. If you don't want to manage your shell
  # through Home Manager then you have to manually source 'hm-session-vars.sh'
  # located at either
  home.sessionVariables = {
  };

  # You should not change this value, even if you update Home Manager. If you do
  # want to update the value, then make sure to first check the Home Manager
  # release notes.
  home.stateVersion = "26.05"; # Please read the comment before changing.

  programs.home-manager.enable = true;
}
