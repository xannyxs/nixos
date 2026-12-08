# Sandbox for AI coding agents (Claude Code), using bubblewrap (bwrap).
# Runs as your normal user: no root, no password, nothing running in the
# background. Each `agent` run is a fresh sandbox that is gone when it exits.
#
# Run `agent` in a project folder. Inside the sandbox:
#   - only THAT folder is visible (read/write), at the same path
#   - your real home folder is replaced by a separate one,
#     ~/.local/share/agent-home, so no SSH keys, browser, ~/.claude, other
#     projects. The Claude login is kept there.
#   - programs come from /nix/store (read-only)
#   - no environment variables leak in (tokens etc.), except the few below
#   - it shares this laptop's network, so `localhost` is the same inside and
#     outside: the agent can reach e.g. a Node server you run on
#     localhost:3000, and you can open servers it starts in your browser.
#     (This also means it can reach every other local service.)
#   - it can use your X11 display, so the clipboard works both ways:
#     paste screenshots/text from the browser into Claude (Ctrl+V) and copy
#     out again. Trade-off: any X11 client can read every window, the
#     clipboard and keystrokes, and send input. Opt out per run with
#     AGENT_NO_X11=1 agent claude
#
# Use (from a project folder):
#   agent           open a shell in the sandbox, in this folder
#   agent claude    start Claude Code in the sandbox, in this folder
{ pkgs, ... }:

let
  # Programs available inside the sandbox (besides the system ones).
  # The dev tools are shared with the dev shell, see dev-tools.nix.
  tools = pkgs.buildEnv {
    name = "agent-tools";
    paths =
      (import ./dev-tools.nix pkgs)
      ++ (with pkgs; [
        # Basics (the sandbox starts with an empty PATH)
        bashInteractive
        coreutils
        findutils
        gnugrep
        gnused
        gawk
        diffutils
        which
        less
        procps
        gnutar
        gzip
        unzip
        xclip # clipboard access (Claude Code uses it to paste images)
      ]);
  };

  agent = pkgs.writeShellApplication {
    name = "agent";
    runtimeInputs = [ pkgs.bubblewrap ];
    text = ''
      dir="$(pwd -P)"

      # Never share your whole home folder (or anything above it).
      case "$HOME/" in
        "''${dir%/}/"*)
          echo "agent: won't share $dir, that exposes your whole home folder." >&2
          echo "agent: cd into a project folder first." >&2
          exit 1
          ;;
      esac

      if [ "$#" -eq 0 ]; then
        set -- bash
      fi

      agent_home="''${XDG_DATA_HOME:-$HOME/.local/share}/agent-home"
      mkdir -p "$agent_home"

      # X11 display, for the clipboard. Only for a local display (":0").
      x11=()
      if [ -z "''${AGENT_NO_X11:-}" ] && [[ "''${DISPLAY:-}" == :* ]]; then
        n="''${DISPLAY#:}"
        n="''${n%%.*}"
        if [ -S "/tmp/.X11-unix/X$n" ]; then
          x11+=(--ro-bind "/tmp/.X11-unix/X$n" "/tmp/.X11-unix/X$n" --setenv DISPLAY "$DISPLAY")
          xauth="''${XAUTHORITY:-$HOME/.Xauthority}"
          if [ -f "$xauth" ]; then
            x11+=(--ro-bind "$xauth" /tmp/.Xauthority --setenv XAUTHORITY /tmp/.Xauthority)
          fi
        fi
      fi

      exec bwrap \
        --unshare-all \
        --share-net \
        --die-with-parent \
        --hostname agent \
        --ro-bind /nix/store /nix/store \
        --ro-bind /etc /etc \
        --ro-bind /run/current-system /run/current-system \
        --ro-bind-try /run/systemd/resolve /run/systemd/resolve \
        --ro-bind-try /bin /bin \
        --ro-bind-try /usr/bin /usr/bin \
        --ro-bind-try /lib64 /lib64 \
        --proc /proc \
        --dev /dev \
        --tmpfs /tmp \
        --bind "$agent_home" "$HOME" \
        --bind "$dir" "$dir" \
        --chdir "$dir" \
        --clearenv \
        --setenv HOME "$HOME" \
        --setenv USER "$USER" \
        --setenv PATH "${tools}/bin:/run/current-system/sw/bin" \
        --setenv TERM "''${TERM:-xterm-256color}" \
        --setenv COLORTERM "''${COLORTERM:-}" \
        --setenv LANG "''${LANG:-en_US.UTF-8}" \
        --setenv JAVA_HOME "${pkgs.jdk21_headless}" \
        --setenv NIX_LD "''${NIX_LD:-}" \
        --setenv NIX_LD_LIBRARY_PATH "''${NIX_LD_LIBRARY_PATH:-}" \
        --setenv DISABLE_AUTOUPDATER 1 \
        --setenv PS1 '[agent \W]\$ ' \
        "''${x11[@]}" \
        "$@"
    '';
  };
in
{
  environment.systemPackages = [ agent ];
}
