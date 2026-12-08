{ pkgs, ... }:
let
  zsh-patina = pkgs.rustPlatform.buildRustPackage {
    pname = "zsh-patina";
    version = "1.7.0";
    src = pkgs.fetchFromGitHub {
      owner = "michel-kraemer";
      repo = "zsh-patina";
      rev = "1.7.0";
      hash = "sha256-sPlIT3UHtq+5+bpfrSPPfVXTdmqjEq+6k9tPShhG7h0=";
    };
    cargoHash = "sha256-j2MwEwQhSCUCwANAxr0aZjJ9iS0cGzRRttfK8LONEpg=";
  };
in
{
  programs.zoxide = {
    enable = true;
    enableZshIntegration = true;
  };

  programs.zsh = {
    enable = true;
    enableCompletion = true;
    autosuggestion.enable = true;

    shellAliases = {
      lgit = "lazygit";
      nixos = "cd /etc/nixos";
      n = "nvim";
      vim = "nvim";
      vimm = "nvim";
      rm = "rm -i";
    };

    initContent = ''
      if [[ -o interactive ]] \
        && command -v tmux &>/dev/null \
        && [[ -z "$TMUX" ]] \
        && [[ -z "$VSCODE_INJECTION" ]] \
        && [[ -z "$INSIDE_EMACS" ]] \
        && [[ "$TERM_PROGRAM" != "vscode" ]]; then
        tmux new-session -A -s main && exit
      fi

      HISTFILE="$HOME/.zsh_history"
      HISTSIZE=50000
      SAVEHIST=50000

      setopt EXTENDED_HISTORY        # Write the timestamp of each command.
      setopt HIST_IGNORE_ALL_DUPS    # Remove an older copy of a repeat command.
      setopt HIST_IGNORE_SPACE       # Do not save a command that starts with a space.
      setopt HIST_REDUCE_BLANKS      # Remove extra spaces before you save.
      setopt HIST_VERIFY             # Show a history command before you run it.
      setopt INC_APPEND_HISTORY      # Write each command immediately.
      setopt SHARE_HISTORY           # Share the history between all shells.

      autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
      zle -N up-line-or-beginning-search
      zle -N down-line-or-beginning-search

      bindkey '^[[A' up-line-or-beginning-search     # Up arrow
      bindkey '^[[B' down-line-or-beginning-search   # Down arrow
      bindkey '^[OA' up-line-or-beginning-search     # Up arrow, application mode
      bindkey '^[OB' down-line-or-beginning-search   # Down arrow, application mode
      bindkey '^P'   up-line-or-beginning-search     # Ctrl+P
      bindkey '^N'   down-line-or-beginning-search   # Ctrl+N

      bindkey '^[[H'    beginning-of-line            # Home
      bindkey '^[[F'    end-of-line                  # End
      bindkey '^[[3~'   delete-char                  # Delete
      bindkey '^[[1;5C' forward-word                 # Ctrl + Right arrow
      bindkey '^[[1;5D' backward-word                # Ctrl + Left arrow
      bindkey '^[^?'    backward-kill-word           # Alt + Backspace

      # Accept the autosuggestion with Ctrl+Space.
      bindkey '^ ' autosuggest-accept

      setopt AUTO_CD                 # Type a directory name to go to it.
      setopt AUTO_PUSHD              # Keep a stack of the directories you visit.
      setopt PUSHD_IGNORE_DUPS       # Do not put a duplicate on the stack.
      setopt PROMPT_SUBST
      setopt INTERACTIVE_COMMENTS    # Permit a comment on the command line.
      setopt EXTENDED_GLOB

      zstyle ':completion:*' menu select
      zstyle ':completion:*' matcher-list 'm:{a-z}={A-Z}'
      zstyle ':completion:*' use-cache on
      zstyle ':completion:*' cache-path "$HOME/.cache/zsh/zcompcache"
      zstyle ':completion:*:descriptions' format '%F{green}-- %d --%f'
      zstyle ':completion:*:docker:*' option-stacking yes
      zstyle ':completion:*:docker-*:*' option-stacking yes

      zmodload zsh/complist
      bindkey -M menuselect 'h' vi-backward-char
      bindkey -M menuselect 'l' vi-forward-char
      bindkey -M menuselect 'k' vi-up-line-or-history
      bindkey -M menuselect 'j' vi-down-line-or-history

      _starship_cache="$HOME/.cache/zsh/starship-init.zsh"
      if [[ ! -r "$_starship_cache" ]] \
        || [[ "$HOME/.config/starship.toml" -nt "$_starship_cache" ]]; then
        mkdir -p "''${_starship_cache:h}"
        starship init zsh > "$_starship_cache"
      fi
      source "$_starship_cache"
      unset _starship_cache

      print_greeting() {
        print -P "%F{blue} Distro:  NixOS%f"
        print -P "%F{white} Langs:   Rust 󰛦 TS  Lua  C%f"
        print -P "%F{green} Shell:   Zsh%f"
        print -P "%F{yellow} 󰟶 Mood: 👨‍💻%f"
        if command -v figlet &>/dev/null; then
          print -Pn "%F{cyan}" && figlet random -f binary && print -Pn "%f"
        fi
      }

      if [[ -o interactive && -z "$ZSH_GREETED" ]]; then
        export ZSH_GREETED=1
        print_greeting
      fi
    '';
  };
}
