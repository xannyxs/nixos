{ config, ... }:

{
  programs.hermes-agent.enable = true;

  # home.file = {
  #   ".config/hermes/profiles/notereader/SOUL.md" = {
  #     source = ./notereader-SOUL.md;
  #     force = true;
  #   };
  #
  #   "Documents/notes/AGENTS.md" = {
  #     source = ./notereader-AGENTS.md;
  #     force = true;
  #   };
  # };

  services.hermes-agent = {
    enable = true;

    hermesHome = "${config.home.homeDirectory}/.config/hermes";

    settings = {
      model = {
        base_url = "http://127.0.0.1:9292/v1";
        default = "qwen36-35b-a3b";
        max_tokens = "65536";
      };
      toolsets = [
        "web"
        "memory"
        "file"
        "terminal"
      ];
    };

    environment = {
      OPENAI_API_KEY = "sk-local";
      HERMES_BROWSER_PATH = "/home/xannyx/.nix-profile/bin/brave";
    };
  };
}
