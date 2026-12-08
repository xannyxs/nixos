# Isolated dev environment: a small NixOS virtual machine (microvm.nix + QEMU).
# Node, Java, Claude Code etc. run inside the VM, with their own kernel and
# network. It still feels like working locally:
#   - ~/Documents/ideaProjects is shared into the VM at the same path, so you
#     edit with your normal editor and git, and run things in the VM.
#   - any port a program in the VM listens on (1024 and up) shows up on
#     localhost here automatically, e.g. a Node server on :3000 opens at
#     http://localhost:3000 in your browser. (Skipped if the port is already
#     in use on this computer.)
#   - clipboard: paste text/screenshots into Claude in the VM (Ctrl+V), and
#     copy out again. Done by a clipboard-only bridge, the VM gets no access
#     to your screen or keyboard.
#
# The VM CANNOT see: the rest of your home folder, your SSH keys, browser,
# local services on this computer (localhost), your LAN or tailscale. It can
# reach the internet. Inside, you are a normal user without sudo.
# Note: while the VM runs, programs in it can read your clipboard.
#
# Use (from a folder under ~/Documents/ideaProjects):
#   dev             open a shell in the VM, in this folder
#   dev claude      start Claude Code in the VM, in this folder
#   dev <command>   run any command in the VM, in this folder
#   dev stop        shut the VM down (frees its memory)
#
# VM disk (home folder in the VM: Claude login, caches, ...) and SSH keys live
# in /var/lib/microvms/dev and ~/.local/share/dev-vm.
{ inputs, pkgs, ... }:

let
  user = "xannyx";
  home = "/home/${user}";
  projects = "${home}/Documents/ideaProjects";
  sshPort = 2222; # VM's ssh, on this computer's localhost only

  # ── Clipboard bridge ────────────────────────────────────────
  # Host side: answers one request per connection on a unix socket, which ssh
  # forwards into the VM. Request: "<get|set> <selection> <target>\n" (+ data).
  clipServe = pkgs.writeShellApplication {
    name = "dev-vm-clip-serve";
    runtimeInputs = [
      pkgs.xclip
      pkgs.coreutils
    ];
    text = ''
      read -r cmd sel target || exit 1
      case "$sel" in clipboard | primary | secondary) ;; *) exit 1 ;; esac
      [[ "$target" =~ ^[A-Za-z0-9._+/-]+$ ]] || exit 1
      case "$cmd" in
        get) exec xclip -selection "$sel" -t "$target" -o 2>/dev/null ;;
        set)
          tmp="$(mktemp)"
          trap 'rm -f "$tmp"' EXIT
          head -c 64M >"$tmp"
          xclip -selection "$sel" -t "$target" -i "$tmp" </dev/null >/dev/null 2>&1
          ;;
        *) exit 1 ;;
      esac
    '';
  };

  # VM side: a stand-in `xclip` that talks to the bridge. Claude Code uses
  # xclip to read pasted images.
  xclipShim = pkgs.writeShellApplication {
    name = "xclip";
    runtimeInputs = [
      pkgs.socat
      pkgs.coreutils
    ];
    text = ''
      sel=clipboard target=UTF8_STRING out=0 file=""
      while [ "$#" -gt 0 ]; do
        case "$1" in
          -selection | -sel | -se) sel="$2"; shift ;;
          -t | -target) target="$2"; shift ;;
          -o | -out) out=1 ;;
          -i | -in) out=0 ;;
          -l | -loops | -d | -display) shift ;;
          -*) ;;
          *) file="$1" ;;
        esac
        shift
      done
      case "$sel" in c*) sel=clipboard ;; p*) sel=primary ;; s*) sel=secondary ;; esac

      sock="$HOME/.clipboard.sock"
      if [ ! -S "$sock" ]; then
        echo "xclip: clipboard bridge not connected (start the VM with 'dev')" >&2
        exit 1
      fi

      if [ "$out" = 1 ]; then
        tmp="$(mktemp)"
        trap 'rm -f "$tmp"' EXIT
        printf 'get %s %s\n' "$sel" "$target" | socat -t 30 - "UNIX-CONNECT:$sock" >"$tmp"
        [ -s "$tmp" ] || exit 1
        cat "$tmp"
      else
        { printf 'set %s %s\n' "$sel" "$target"; cat ''${file:+"$file"}; } |
          socat -t 30 - "UNIX-CONNECT:$sock" >/dev/null
      fi
    '';
  };

  # ── Host side: ssh connection to the VM ─────────────────────
  sshSetup = ''
    state="''${XDG_DATA_HOME:-$HOME/.local/share}/dev-vm"
    target="${user}@127.0.0.1"
    ssh_opts=(
      -i "$state/id_ed25519"
      -p ${toString sshPort}
      -o IdentitiesOnly=yes
      -o UserKnownHostsFile="$state/known_hosts"
      -o StrictHostKeyChecking=accept-new
      -o HostKeyAlias=dev-vm
      -o ControlPath="$state/ctl.sock"
      -o LogLevel=ERROR
    )
  '';

  # Keeps one ssh connection to the VM open (systemd user service). Over it:
  # the clipboard bridge, and a forward for every port the VM listens on.
  link = pkgs.writeShellApplication {
    name = "dev-vm-link";
    runtimeInputs = with pkgs; [
      openssh
      socat
      gawk
      coreutils
    ];
    text = ''
      ${sshSetup}
      clip="''${XDG_RUNTIME_DIR:-$state}/dev-vm-clip.sock"
      rm -f "$clip"
      socat "UNIX-LISTEN:$clip,fork,mode=600" "EXEC:${clipServe}/bin/dev-vm-clip-serve" &
      clip_pid=$!
      trap 'kill "$clip_pid" 2>/dev/null; ssh "''${ssh_opts[@]}" -O exit "$target" 2>/dev/null' EXIT

      ssh "''${ssh_opts[@]}" -M -N \
        -o ServerAliveInterval=10 -o ServerAliveCountMax=3 \
        -R "${home}/.clipboard.sock:$clip" \
        "$target" &
      master=$!
      for _ in $(seq 50); do
        ssh "''${ssh_opts[@]}" -O check "$target" 2>/dev/null && break
        sleep 0.2
      done

      declare -A fwd=() now=()
      while kill -0 "$master" 2>/dev/null; do
        now=()
        while read -r p; do
          [ "$p" -ge 1024 ] || continue
          now[$p]=1
          [ -n "''${fwd[$p]:-}" ] && continue
          if ssh -n "''${ssh_opts[@]}" -O forward -L "127.0.0.1:$p:localhost:$p" "$target" 2>/dev/null; then
            fwd[$p]=ok
            echo "forwarding localhost:$p"
          else
            fwd[$p]=busy
            echo "localhost:$p is already in use on this computer, not forwarding it"
          fi
        done < <(ssh "''${ssh_opts[@]}" "$target" ss -Htln 2>/dev/null |
          awk '{ n = split($4, a, ":"); print a[n] }' | sort -un)

        for p in "''${!fwd[@]}"; do
          [ -n "''${now[$p]:-}" ] && continue
          if [ "''${fwd[$p]}" = ok ]; then
            ssh -n "''${ssh_opts[@]}" -O cancel -L "127.0.0.1:$p:localhost:$p" "$target" 2>/dev/null || true
            echo "stopped forwarding localhost:$p"
          fi
          unset "fwd[$p]"
        done
        sleep 2
      done
    '';
  };

  dev = pkgs.writeShellApplication {
    name = "dev";
    runtimeInputs = with pkgs; [
      openssh
      coreutils
      systemd
    ];
    text = ''
      ${sshSetup}

      if [ "''${1:-}" = stop ]; then
        systemctl --user stop dev-vm-link.service || true
        exec systemctl stop microvm@dev.service
      fi

      dir="$(pwd -P)"
      case "$dir/" in
        "${projects}/"*) ;;
        *)
          echo "dev: only folders under ${projects} are shared with the VM." >&2
          exit 1
          ;;
      esac

      # First run: make a key to log in to the VM with.
      if [ ! -f "$state/id_ed25519" ]; then
        mkdir -p "$state/authorized"
        ssh-keygen -q -t ed25519 -N "" -C dev-vm -f "$state/id_ed25519"
        cp "$state/id_ed25519.pub" "$state/authorized/authorized_keys"
        chmod 700 "$state/authorized"
        chmod 600 "$state/authorized/authorized_keys"
      fi

      if ! systemctl is-active --quiet microvm@dev.service; then
        echo "dev: starting the VM..." >&2
        systemctl start microvm@dev.service
      fi
      for i in $(seq 120); do
        ssh "''${ssh_opts[@]}" -o ConnectTimeout=2 -o ControlPath=none "$target" true 2>/dev/null && break
        if [ "$i" = 120 ]; then
          echo "dev: VM did not come up, see: journalctl -u microvm@dev" >&2
          exit 1
        fi
        sleep 0.5
      done

      # Clipboard bridge + localhost forwards
      systemctl --user import-environment DISPLAY XAUTHORITY 2>/dev/null || true
      systemctl --user start dev-vm-link.service
      for _ in $(seq 25); do
        ssh "''${ssh_opts[@]}" -O check "$target" 2>/dev/null && break
        sleep 0.2
      done

      cmd="bash -l"
      if [ "$#" -gt 0 ]; then
        cmd="$(printf '%q ' "$@")"
      fi
      exec ssh "''${ssh_opts[@]}" -t -o ControlPath=none \
        -o SetEnv="TERM=''${TERM:-xterm-256color} COLORTERM=''${COLORTERM:-}" \
        "$target" "cd $(printf '%q' "$dir") && exec $cmd"
    '';
  };
in
{
  imports = [ inputs.microvm.nixosModules.host ];

  # ── Host ────────────────────────────────────────────────────
  environment.systemPackages = [ dev ];

  systemd.tmpfiles.rules = [
    "d ${home}/.local/share/dev-vm 0700 ${user} users -"
    "d ${home}/.local/share/dev-vm/authorized 0700 ${user} users -"
    "d ${projects} 0755 ${user} users -"
  ];

  systemd.user.services.dev-vm-link = {
    description = "Clipboard bridge and localhost forwards for the dev VM";
    unitConfig.ConditionUser = user;
    serviceConfig.ExecStart = "${link}/bin/dev-vm-link";
  };

  # Let me start/stop the VM without a password.
  security.polkit.enable = true;
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          action.lookup("unit") == "microvm@dev.service" &&
          subject.user == "${user}" &&
          ["start", "stop", "restart"].indexOf(action.lookup("verb")) >= 0) {
        return polkit.Result.YES;
      }
    });
  '';

  microvm.vms.dev = {
    autostart = false; # started by `dev`
    config =
      { lib, ... }:
      {
        system.stateVersion = "26.11";
        networking.hostName = "dev";

        microvm = {
          hypervisor = "qemu";
          vcpu = 4;
          mem = 3072; # MiB; only what's actually used is taken from the host

          # User-mode networking: internet only through QEMU, no host bridge.
          interfaces = [
            {
              type = "user";
              id = "dev-net";
              mac = "02:00:00:de:00:01";
            }
          ];
          forwardPorts = [
            {
              from = "host";
              host.address = "127.0.0.1";
              host.port = sshPort;
              guest.port = 22;
            }
          ];

          shares = [
            {
              tag = "ro-store";
              proto = "virtiofs";
              source = "/nix/store";
              mountPoint = "/nix/.ro-store";
              readOnly = true;
            }
            {
              tag = "projects";
              proto = "virtiofs";
              source = projects;
              mountPoint = projects;
            }
            {
              tag = "ssh-keys";
              proto = "virtiofs";
              source = "${home}/.local/share/dev-vm/authorized";
              mountPoint = "/etc/ssh/authorized";
              readOnly = true;
            }
          ];

          volumes = [
            {
              image = "home.img";
              mountPoint = "/home";
              size = 22 * 1024;
            }
            {
              image = "var.img";
              mountPoint = "/var";
              size = 3 * 1024;
            }
          ];
        };
        # Mount these before users' home folders get created.
        fileSystems."/home".neededForBoot = true;
        fileSystems."/var".neededForBoot = true;

        users.users.${user} = {
          isNormalUser = true;
          uid = 1000; # same as on the host, so shared files keep their owner
          inherit home;
          packages = (import ./dev-tools.nix pkgs) ++ [ xclipShim ];
        };

        environment.variables = {
          JAVA_HOME = "${pkgs.jdk21_headless}";
          DISABLE_AUTOUPDATER = "1";
          DISPLAY = ":0"; # makes tools look for xclip (the bridge)
        };
        programs.nix-ld.enable = true; # prebuilt binaries from npm etc.

        # Compressed swap in RAM, so the RAM stretches further.
        zramSwap.enable = true;

        services.openssh = {
          enable = true;
          hostKeys = [
            {
              path = "/var/lib/ssh/ssh_host_ed25519_key";
              type = "ed25519";
            }
          ];
          authorizedKeysFiles = lib.mkForce [ "/etc/ssh/authorized/authorized_keys" ];
          settings = {
            PasswordAuthentication = false;
            KbdInteractiveAuthentication = false;
            PermitRootLogin = "no";
            AllowUsers = [ user ];
            StreamLocalBindUnlink = true;
            AcceptEnv = [
              "TERM"
              "COLORTERM"
            ];
          };
        };

        # Keep the VM away from this computer and the local network:
        # internet only. (QEMU maps 10.0.2.2 to the host's localhost.)
        networking.nftables.enable = true;
        networking.nftables.tables.egress = {
          family = "inet";
          content = ''
            chain output {
              type filter hook output priority 0; policy accept;
              oif "lo" accept
              ct state established,related accept
              ip daddr 10.0.2.3 meta l4proto { tcp, udp } th dport 53 accept
              meta nfproto ipv6 drop
              ip daddr { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/4 } drop
            }
          '';
        };
      };
  };
}
