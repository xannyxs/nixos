{ ... }:
{
  programs.lazygit = {
    enable = true;
    settings = {
      git = {
        diffRenderers = [
          {
            colorArg = "always";
            command = "delta --color-only --dark --paging=never";
          }
        ];
        log.showGraph = "always";
      };
      gui.nerdFontsVersion = "3";
      os.editPreset = "nvim";
    };
  };
}
