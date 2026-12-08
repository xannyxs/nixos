# Isolated dev environment: a small NixOS virtual machine (microvm.nix + QEMU).
# Node, Java, Claude Code etc. run inside the VM, with their own kernel and
# network. It still feels like working locally:
#   - the VM sees ONE project: the folder you run `dev` in (or the root of its
#     git repo), at the same path as here. You edit with your normal editor and
#     git, and run things in the VM. Other projects are not visible.
#   - each project gets its own home folder in the VM, so caches, shell
#     history or anything a project leaves behind don't carry over to the
#     next one. (Stored in ~/.local/share/dev-vm/homes.)
#   - any port a program in the VM listens on (1024 and up) shows up on
#     localhost here automatically, e.g. a Node server on :3000 opens at
#     http://localhost:3000 in your browser. (Skipped if the port is already
#     in use on this computer.)
#   - clipboard: paste text/screenshots into Claude in the VM (Ctrl+V), and
#     copy out again. Done by a clipboard-only bridge, the VM gets no access
#     to your screen or keyboard.
#
# The VM CANNOT see: other projects, the rest of your home folder, your SSH
# keys, browser, local services on this computer (localhost), your LAN or
# tailscale. It can reach the internet. Inside, you are a normal user without
# sudo. Note: while the VM runs, programs in it can read your clipboard.
#
# Use (from a project folder; not your home folder or hidden folders in it):
#   dev             open a shell in the VM, in this folder
#   dev claude      start Claude Code in the VM, in this folder
#   dev <command>   run any command in the VM, in this folder
#   dev stop        shut the VM down (frees its memory)
# More windows on the same project: just run `dev` again. Running `dev` in a
# different project asks to restart the VM for that project.
#
# Claude login: by default once per project (each has its own home). To log
# in once for all projects: run `claude setup-token` (anywhere) and save the
# token in ~/.local/share/dev-vm/claude-token.
{ inputs, pkgs, ... }:

let
  user = "xannyx";
  home = "/home/${user}";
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
      git
    ];
    text = ''
      ${sshSetup}
      meta=/run/dev-vm/meta

      stop_vm() {
        systemctl --user stop dev-vm-link.service 2>/dev/null || true
        systemctl stop microvm@dev.service
        # Unshare projects (normally stopped together with the VM already)
        systemctl list-units --plain --no-legend --state=active 'dev-vm-project@*' |
          while read -r u _; do systemctl stop "$u"; done
      }

      if [ "''${1:-}" = stop ]; then
        stop_vm
        exit 0
      fi

      dir="$(pwd -P)"
      project="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || echo "$dir")"
      project="$(realpath "$project")"
      unit="dev-vm-project@$(systemd-escape --path "$project").service"

      # First run: make a key to log in to the VM with.
      if [ ! -f "$state/id_ed25519" ]; then
        ssh-keygen -q -t ed25519 -N "" -C dev-vm -f "$state/id_ed25519"
      fi

      current="$(cat "$meta/project" 2>/dev/null || true)"
      if systemctl is-active --quiet microvm@dev.service && [ "$current" != "$project" ]; then
        echo "dev: the VM is running for ''${current:-another project}." >&2
        read -rp "Restart it for $project? Open dev sessions there will close. [y/N] " answer
        case "$answer" in [yY]*) ;; *) exit 1 ;; esac
        stop_vm
      fi

      if ! systemctl is-active --quiet microvm@dev.service; then
        stop_vm 2>/dev/null || true # leftovers from a crashed VM
        systemctl start "$unit" || {
          echo "dev: could not share $project, see: journalctl -u '$unit'" >&2
          exit 1
        }
        echo "dev: starting the VM for $project..." >&2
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

      env_opts=()
      if [ -s "$state/claude-token" ]; then
        CLAUDE_CODE_OAUTH_TOKEN="$(cat "$state/claude-token")"
        export CLAUDE_CODE_OAUTH_TOKEN
        env_opts=(-o SendEnv=CLAUDE_CODE_OAUTH_TOKEN)
      fi

      cmd="bash -l"
      if [ "$#" -gt 0 ]; then
        cmd="$(printf '%q ' "$@")"
      fi
      exec ssh "''${ssh_opts[@]}" "''${env_opts[@]}" -t -o ControlPath=none \
        -o SetEnv="TERM=''${TERM:-xterm-256color} COLORTERM=''${COLORTERM:-}" \
        "$target" "{ cd $(printf '%q' "$dir") || cd /project; } 2>/dev/null; exec $cmd"
    '';
  };

  # Runs as root (dev-vm-project@.service): before the VM starts, bind-mounts
  # the project and its own VM home folder into /run/dev-vm, which is what
  # the VM gets to see.
  projectHelper = pkgs.writeShellApplication {
    name = "dev-vm-project";
    runtimeInputs = with pkgs; [
      coreutils
      util-linux
      systemd
    ];
    text = ''
      action="$1" path="$2"
      run=/run/dev-vm

      for m in "$run/project" "$run/home"; do
        if mountpoint -q "$m"; then umount -l "$m"; fi
      done
      rm -f "$run/meta/project" "$run/meta/authorized_keys"
      [ "$action" = remove ] && exit 0

      refuse() { echo "dev-vm-project: refusing to share $path: $1" >&2; exit 1; }
      [ -d "$path" ] && [ ! -L "$path" ] || refuse "not a folder"
      [ "$(realpath -e "$path")" = "$path" ] || refuse "path goes through a symlink"
      [ "$(stat -c %u "$path")" = "$(id -u ${user})" ] || refuse "not owned by ${user}"
      if [[ "${home}/" == "''${path%/}/"* ]]; then refuse "that would expose your whole home folder"; fi
      case "$path/" in "${home}/."*) refuse "hidden folders in your home (keys, configs) stay private" ;; esac

      state="${home}/.local/share/dev-vm"
      vmhome="$state/homes/$(systemd-escape --path "$path")"
      install -d -o ${user} -g users -m 700 "$state/homes" "$vmhome"

      mount --bind "$path" "$run/project"
      mount -o remount,bind,nosuid,nodev "$run/project"
      mount --bind "$vmhome" "$run/home"
      mount -o remount,bind,nosuid,nodev "$run/home"
      printf '%s\n' "$path" >"$run/meta/project"
      install -m 644 "$state/id_ed25519.pub" "$run/meta/authorized_keys"
    '';
  };
in
{
  imports = [ inputs.microvm.nixosModules.host ];

  # ── Host ────────────────────────────────────────────────────
  environment.systemPackages = [ dev ];

  systemd.tmpfiles.rules = [
    "d ${home}/.local/share/dev-vm 0700 ${user} users -"
    "d /run/dev-vm 0755 root root -"
    "d /run/dev-vm/project 0755 root root -"
    "d /run/dev-vm/home 0755 root root -"
    "d /run/dev-vm/meta 0755 root root -"
  ];

  # Shares one project (%f) with the VM. Started by `dev` before the VM,
  # stops (unshares) together with it.
  systemd.services."dev-vm-project@" = {
    description = "Share %f with the dev VM";
    before = [ "microvm@dev.service" ];
    partOf = [ "microvm@dev.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${projectHelper}/bin/dev-vm-project add %f";
      ExecStop = "${projectHelper}/bin/dev-vm-project remove %f";
    };
  };

  systemd.user.services.dev-vm-link = {
    description = "Clipboard bridge and localhost forwards for the dev VM";
    unitConfig.ConditionUser = user;
    serviceConfig.ExecStart = "${link}/bin/dev-vm-link";
  };

  # Let me start/stop the VM and project shares without a password.
  security.polkit.enable = true;
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      var unit = action.lookup("unit") || "";
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          (unit == "microvm@dev.service" || /^dev-vm-project@[^\/]+\.service$/.test(unit)) &&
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
              # The current project (bind-mounted there by dev-vm-project@)
              tag = "project";
              proto = "virtiofs";
              source = "/run/dev-vm/project";
              mountPoint = "/project";
            }
            {
              # This project's own home folder
              tag = "home";
              proto = "virtiofs";
              source = "/run/dev-vm/home";
              mountPoint = home;
            }
            {
              # Project path + ssh key, written by dev-vm-project@ (root)
              tag = "meta";
              proto = "virtiofs";
              source = "/run/dev-vm/meta";
              mountPoint = "/etc/dev-vm";
              readOnly = true;
            }
          ];

          # System state (ssh host key, logs); shared by all projects, but
          # not writable for the user in the VM.
          volumes = [
            {
              image = "var.img";
              mountPoint = "/var";
              size = 3 * 1024;
            }
          ];
        };
        # Mount these before users' home folders get created.
        fileSystems.${home}.neededForBoot = true;
        fileSystems."/var".neededForBoot = true;
        # /var/tmp is the one place in /var the user can write: clear it on
        # boot, so nothing carries over between projects.
        systemd.tmpfiles.rules = [ "D! /var/tmp 1777 root root -" ];

        # Show the project at the same path as on the host.
        systemd.services.dev-vm-project = {
          description = "Mount the project at its own path";
          wantedBy = [ "multi-user.target" ];
          after = [ "local-fs.target" ];
          before = [ "sshd.service" ];
          path = [
            pkgs.coreutils
            pkgs.util-linux
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            p="$(cat /etc/dev-vm/project 2>/dev/null || true)"
            case "$p" in
              "" | *..* | /nix* | /etc* | /run* | /proc* | /sys* | /dev* | /var* | /usr* | /bin* | /boot* | /root* | /project*) exit 0 ;;
              /*) ;;
              *) exit 0 ;;
            esac
            mkdir -p "$p"
            mount --bind /project "$p"
          '';
        };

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
          authorizedKeysFiles = lib.mkForce [ "/etc/dev-vm/authorized_keys" ];
          settings = {
            PasswordAuthentication = false;
            KbdInteractiveAuthentication = false;
            PermitRootLogin = "no";
            AllowUsers = [ user ];
            StreamLocalBindUnlink = true;
            AcceptEnv = [
              "TERM"
              "COLORTERM"
              "CLAUDE_CODE_OAUTH_TOKEN"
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
