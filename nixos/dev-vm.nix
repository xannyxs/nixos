# Isolated dev environment: small NixOS virtual machines (microvm.nix + QEMU).
# Node, Java, Claude Code etc. run inside a VM, with their own kernel and
# network. It still feels like working locally:
#   - each project gets its own VM, which sees ONE project: the folder you run
#     `dev` in (or the root of its git repo), at the same path as here. You
#     edit with your normal editor and git, and run things in the VM. Other
#     projects are not visible. Up to `vmCount` projects can run at once.
#   - each project gets its own home folder in the VM, so caches, shell
#     history or anything a project leaves behind don't carry over to the
#     next one. (Stored in ~/.local/share/dev-vm/homes.)
#   - any port a program in a VM listens on (1024 and up) shows up on
#     localhost here automatically, e.g. a Node server on :3000 opens at
#     http://localhost:3000 in your browser. (Skipped if the port is already
#     in use on this computer, e.g. by another dev VM:
#     `journalctl --user -u dev-vm-link@dev1` shows the forwards.)
#   - clipboard: paste text/screenshots into Claude in the VM (Ctrl+V), and
#     copy out again. Done by a clipboard-only bridge, the VM gets no access
#     to your screen or keyboard.
#
# A VM CANNOT see: other projects, the rest of your home folder, your SSH
# keys, browser, local services on this computer (localhost), your LAN or
# tailscale. It can reach the internet. Inside, you are a normal user without
# sudo. Note: while a VM runs, programs in it can read your clipboard.
# The project's .git is read-only in the VM: otherwise the VM could plant git
# hooks or config (core.fsmonitor, core.pager, ...) that run on this computer
# the next time you use git there. Commit from this computer, not the VM.
#
# Use (from a project folder; not your home folder or hidden folders in it):
#   dev             open a shell in this project's VM, in this folder
#   dev claude      start Claude Code in the VM, in this folder
#   dev <command>   run any command in the VM, in this folder
#   dev stop        shut this project's VM down (frees its memory)
#   dev stop all    shut all dev VMs down
#   dev list        show which VMs run, and for which project
# More windows on the same project: just run `dev` again. A VM keeps running
# after you close its last `dev` session (e.g. a dev server keeps answering),
# until `dev stop` (or until this computer shuts down). Optionally it can
# pause when idle instead, see `pauseAfter`.
#
# Claude login: by default once per project (each has its own home). To log
# in once for all projects: run `claude setup-token` (anywhere) and save the
# token in ~/.local/share/dev-vm/claude-token.
{
  inputs,
  pkgs,
  lib,
  ...
}:

let
  user = "xannyx";
  home = "/home/${user}";

  # How many VMs can run at the same time (named dev1, dev2, ...). Each can
  # use up to `mem` MiB of RAM.
  vmCount = 3;
  sshBasePort = 2222; # VM n's ssh: localhost:(2221 + n), this computer only
  vms = map (i: {
    name = "dev${toString i}";
    index = i;
    sshPort = sshBasePort - 1 + i;
  }) (lib.range 1 vmCount);
  vmNames = map (v: v.name) vms;
  # Pause (freeze) a VM after this many seconds without a `dev` session; the
  # next `dev` there resumes it. 0: never, VMs keep running until `dev stop`.
  pauseAfter = 0;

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

  # ── Host side: ssh connection to a VM ───────────────────────
  # `vm_ssh devN` sets $target, $port and $ssh_opts for that VM.
  sshSetup = ''
    state="''${XDG_DATA_HOME:-$HOME/.local/share}/dev-vm"
    vm_ssh() {
      target="${user}@127.0.0.1"
      port="$((${toString sshBasePort} - 1 + ''${1#dev}))"
      ssh_opts=(
        -i "$state/id_ed25519"
        -p "$port"
        -o IdentitiesOnly=yes
        -o UserKnownHostsFile="$state/known_hosts"
        -o StrictHostKeyChecking=accept-new
        -o HostKeyAlias="dev-vm-$1"
        -o ControlPath="$state/ctl-$1.sock"
        -o LogLevel=ERROR
      )
    }
  '';

  # Keeps one ssh connection to a VM open (user service dev-vm-link@devN).
  # Over it: the clipboard bridge, and a forward for every port the VM
  # listens on. Also pauses the VM once no `dev` session is connected, and
  # then exits (`dev` starts it again).
  link = pkgs.writeShellApplication {
    name = "dev-vm-link";
    runtimeInputs = with pkgs; [
      openssh
      socat
      gawk
      coreutils
      gnugrep
      iproute2 # ss
      util-linux # flock
      systemd
    ];
    text = ''
      ${sshSetup}
      pause_after=${toString pauseAfter}
      vm="$1"
      [[ "$vm" =~ ^dev[0-9]+$ ]] || exit 1
      vm_ssh "$vm"
      clip="''${XDG_RUNTIME_DIR:-$state}/dev-vm-clip-$vm.sock"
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

      # `dev` sessions: ssh connections to the VM, other than ours.
      sessions() {
        local out
        out="$(ss -Htnp state established "( dport = :$port )")" || { echo 1; return; }
        printf '%s\n' "$out" | grep -v "pid=$master," | grep -c . || true
      }
      idle_since="$(date +%s)"

      declare -A fwd=() now=()
      while kill -0 "$master" 2>/dev/null; do
        now=()
        while read -r p; do
          [ "$p" -ge 1024 ] || continue
          now[$p]=1
          [ -n "''${fwd[$p]:-}" ] && continue
          if ssh -n "''${ssh_opts[@]}" -O forward -L "127.0.0.1:$p:localhost:$p" "$target" 2>/dev/null; then
            fwd[$p]=ok
            echo "$vm: forwarding localhost:$p"
          else
            fwd[$p]=busy
            echo "$vm: localhost:$p is already in use on this computer, not forwarding it"
          fi
        done < <(ssh "''${ssh_opts[@]}" "$target" ss -Htln 2>/dev/null |
          awk '{ n = split($4, a, ":"); print a[n] }' | sort -un)

        for p in "''${!fwd[@]}"; do
          [ -n "''${now[$p]:-}" ] && continue
          if [ "''${fwd[$p]}" = ok ]; then
            ssh -n "''${ssh_opts[@]}" -O cancel -L "127.0.0.1:$p:localhost:$p" "$target" 2>/dev/null || true
            echo "$vm: stopped forwarding localhost:$p"
          fi
          unset "fwd[$p]"
        done

        if [ "$pause_after" -gt 0 ]; then
          t="$(date +%s)"
          if [ "$(sessions)" -gt 0 ]; then
            idle_since="$t"
          elif [ "$((t - idle_since))" -ge "$pause_after" ]; then
            # Under the lock `dev` takes, so a `dev` just starting either
            # comes first (and is seen here) or resumes the VM after this.
            exec 9>"$state/start.lock"
            flock 9
            used="$(stat -c %Y "$state/used-$vm" 2>/dev/null || echo 0)"
            if [ "$((t - used))" -ge "$pause_after" ] && [ "$(sessions)" = 0 ]; then
              echo "$vm: no dev sessions for ''${pause_after}s, pausing the VM"
              systemctl freeze "microvm@$vm.service"
              exit 0
            fi
            exec 9>&-
            idle_since="$t"
          fi
        fi
        sleep 2
      done
    '';
  };

  dev = pkgs.writeShellApplication {
    name = "dev";
    runtimeInputs = with pkgs; [
      openssh
      coreutils
      util-linux # flock
      systemd
      git
    ];
    text = ''
      ${sshSetup}
      vms=(${lib.concatStringsSep " " vmNames})

      vm_project() { cat "/run/dev-vm/$1/meta/project" 2>/dev/null || true; }
      vm_active() { systemctl is-active --quiet "microvm@$1.service"; }
      vm_paused() { [ "$(systemctl show -P FreezerState "microvm@$1.service")" != running ]; }

      stop_vm() {
        systemctl --user stop "dev-vm-link@$1.service" 2>/dev/null || true
        systemctl thaw "microvm@$1.service" 2>/dev/null || true
        systemctl stop "microvm@$1.service"
        # Unshare the project (normally stopped together with the VM already)
        systemctl list-units --plain --no-legend --state=active "dev-vm-project-$1@*" |
          while read -r u _; do systemctl stop "$u"; done
      }

      list_vms() {
        local any=""
        for v in "''${vms[@]}"; do
          if vm_active "$v"; then
            state_word=""
            if vm_paused "$v"; then state_word=" (paused)"; fi
            printf '  %s  %s%s\n' "$v" "$(vm_project "$v")" "$state_word"
            any=1
          fi
        done
        [ -n "$any" ] || echo "  (no dev VMs running)"
      }

      # The VM running $project, if any
      find_vm() {
        for v in "''${vms[@]}"; do
          if vm_active "$v" && [ "$(vm_project "$v")" = "$project" ]; then
            echo "$v"
            return
          fi
        done
      }

      case "''${1:-}" in
        list)
          list_vms
          exit 0
          ;;
        stop)
          if [ "''${2:-}" = all ]; then
            for v in "''${vms[@]}"; do stop_vm "$v"; done
            exit 0
          fi
          ;;
      esac

      dir="$(pwd -P)"
      project="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || echo "$dir")"
      project="$(realpath "$project")"

      if [ "''${1:-}" = stop ]; then
        vm="$(find_vm)"
        if [ -z "$vm" ]; then
          echo "dev: no VM is running for $project. Running:" >&2
          list_vms >&2
          exit 1
        fi
        stop_vm "$vm"
        exit 0
      fi

      # First run: make a key to log in to the VMs with.
      if [ ! -f "$state/id_ed25519" ]; then
        ssh-keygen -q -t ed25519 -N "" -C dev-vm -f "$state/id_ed25519"
      fi

      # One `dev` at a time picks, starts or resumes a VM, so two can't grab
      # the same one, and the VM isn't paused right as we connect.
      exec 9>"$state/start.lock"
      flock 9
      vm="$(find_vm)"
      if [ -z "$vm" ]; then
        for v in "''${vms[@]}"; do
          if ! vm_active "$v"; then
            vm="$v"
            break
          fi
        done
        if [ -z "$vm" ]; then
          echo "dev: all ''${#vms[@]} dev VMs are in use:" >&2
          list_vms >&2
          echo "dev: stop one with 'dev stop' in its project (or 'dev stop all')." >&2
          exit 1
        fi
        stop_vm "$vm" 2>/dev/null || true # leftovers from a crashed VM
        unit="dev-vm-project-$vm@$(systemd-escape --path "$project").service"
        systemctl start "$unit" || {
          echo "dev: could not share $project, see: journalctl -u '$unit'" >&2
          exit 1
        }
        echo "dev: starting VM $vm for $project..." >&2
        systemctl start "microvm@$vm.service"
      fi
      touch "$state/used-$vm"
      if vm_paused "$vm"; then
        echo "dev: resuming VM $vm" >&2
        systemctl thaw "microvm@$vm.service"
      fi
      exec 9>&-

      vm_ssh "$vm"
      for i in $(seq 120); do
        ssh "''${ssh_opts[@]}" -o ConnectTimeout=2 -o ControlPath=none "$target" true 2>/dev/null && break
        if [ "$i" = 120 ]; then
          echo "dev: VM did not come up, see: journalctl -u microvm@$vm" >&2
          exit 1
        fi
        sleep 0.5
      done

      # Clipboard bridge + localhost forwards
      systemctl --user import-environment DISPLAY XAUTHORITY 2>/dev/null || true
      systemctl --user start "dev-vm-link@$vm.service"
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

  # Runs as root (dev-vm-project-devN@.service): before VM devN starts,
  # bind-mounts the project and its own VM home folder into /run/dev-vm/devN,
  # which is what that VM gets to see.
  projectHelper = pkgs.writeShellApplication {
    name = "dev-vm-project";
    runtimeInputs = with pkgs; [
      coreutils
      util-linux
      systemd
    ];
    text = ''
      action="$1" vm="$2" path="$3"
      [[ "$vm" =~ ^dev[0-9]+$ ]] || exit 1
      run="/run/dev-vm/$vm"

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
      # One VM per project: two VMs using the same home folder would clash.
      for other in /run/dev-vm/dev*/meta/project; do
        [ "$other" = "$run/meta/project" ] && continue
        if [ "$(cat "$other" 2>/dev/null)" = "$path" ]; then refuse "another dev VM already has it"; fi
      done

      state="${home}/.local/share/dev-vm"
      vmhome="$state/homes/$(systemd-escape --path "$path")"
      install -d -o ${user} -g users -m 700 "$state/homes" "$vmhome"

      mount --bind "$path" "$run/project"
      mount -o remount,bind,nosuid,nodev "$run/project"
      # Read-only .git (a folder, or a file for worktrees/submodules). Never
      # through a symlink: that could point anywhere on this computer.
      g="$run/project/.git"
      if [ -e "$g" ] && [ ! -L "$g" ]; then
        mount --bind "$g" "$g"
        mount -o remount,bind,ro,nosuid,nodev "$g"
      fi
      mount --bind "$vmhome" "$run/home"
      mount -o remount,bind,nosuid,nodev "$run/home"
      printf '%s\n' "$path" >"$run/meta/project"
      install -m 644 "$state/id_ed25519.pub" "$run/meta/authorized_keys"
    '';
  };

  # ── The VMs: one NixOS config per entry in `vms` ────────────
  vmConfig =
    vm:
    { lib, ... }:
    {
      system.stateVersion = "26.11";
      networking.hostName = vm.name;

      microvm = {
        hypervisor = "qemu";
        vcpu = 4;
        mem = 3072; # MiB; only what's actually used is taken from the host

        # User-mode networking: internet only through QEMU, no host bridge.
        interfaces = [
          {
            type = "user";
            id = "dev-net";
            mac = "02:00:00:de:00:${lib.fixedWidthString 2 "0" (toString vm.index)}";
          }
        ];
        forwardPorts = [
          {
            from = "host";
            host.address = "127.0.0.1";
            host.port = vm.sshPort;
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
            # The current project (bind-mounted there by dev-vm-project-devN@)
            tag = "project";
            proto = "virtiofs";
            source = "/run/dev-vm/${vm.name}/project";
            mountPoint = "/project";
          }
          {
            # This project's own home folder
            tag = "home";
            proto = "virtiofs";
            source = "/run/dev-vm/${vm.name}/home";
            mountPoint = home;
          }
          {
            # Project path + ssh key, written by dev-vm-project-devN@ (root)
            tag = "meta";
            proto = "virtiofs";
            source = "/run/dev-vm/${vm.name}/meta";
            mountPoint = "/etc/dev-vm";
            readOnly = true;
          }
        ];

        # System state (ssh host key, logs); one per VM, shared by every
        # project that VM runs, but not writable for the user in the VM.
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
          mount --rbind /project "$p" # rbind: keep .git read-only there too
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
in
{
  imports = [ inputs.microvm.nixosModules.host ];

  # ── Host ────────────────────────────────────────────────────
  environment.systemPackages = [ dev ];

  systemd.tmpfiles.rules = [
    "d ${home}/.local/share/dev-vm 0700 ${user} users -"
    "d /run/dev-vm 0755 root root -"
  ]
  ++ lib.concatMap (v: [
    "d /run/dev-vm/${v.name} 0755 root root -"
    "d /run/dev-vm/${v.name}/project 0755 root root -"
    "d /run/dev-vm/${v.name}/home 0755 root root -"
    "d /run/dev-vm/${v.name}/meta 0755 root root -"
  ]) vms;

  # dev-vm-project-devN@<path>: shares one project (%f) with VM devN. Started
  # by `dev` before the VM, stops (unshares) together with it.
  systemd.services = lib.listToAttrs (
    lib.concatMap (v: [
      (lib.nameValuePair "dev-vm-project-${v.name}@" {
        description = "Share %f with dev VM ${v.name}";
        before = [ "microvm@${v.name}.service" ];
        partOf = [ "microvm@${v.name}.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${projectHelper}/bin/dev-vm-project add ${v.name} %f";
          ExecStop = "${projectHelper}/bin/dev-vm-project remove ${v.name} %f";
        };
      })

      # Resumes a paused VM right before it stops (e.g. at shutdown), so it
      # can shut down cleanly. Stops before the VM, which it is ordered after.
      (lib.nameValuePair "dev-vm-resume-${v.name}" {
        description = "Resume dev VM ${v.name} before it stops";
        wantedBy = [ "microvm@${v.name}.service" ];
        after = [ "microvm@${v.name}.service" ];
        partOf = [ "microvm@${v.name}.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.coreutils}/bin/true";
          ExecStop = "-${pkgs.systemd}/bin/systemctl thaw microvm@${v.name}.service";
        };
      })
    ]) vms
  );

  systemd.user.services."dev-vm-link@" = {
    description = "Clipboard bridge and localhost forwards for dev VM %i";
    unitConfig.ConditionUser = user;
    serviceConfig.ExecStart = "${link}/bin/dev-vm-link %i";
  };

  # Let me start/stop/pause the VMs and project shares without a password.
  security.polkit.enable = true;
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      var unit = action.lookup("unit") || "";
      var vms = ${builtins.toJSON vmNames};
      var ok = vms.some(function (vm) {
        return unit == "microvm@" + vm + ".service" ||
          (unit.indexOf("dev-vm-project-" + vm + "@") == 0 && /^[^\/]+\.service$/.test(unit));
      });
      if (action.id == "org.freedesktop.systemd1.manage-units" && ok &&
          subject.user == "${user}" &&
          ["start", "stop", "restart", "freeze", "thaw"].indexOf(action.lookup("verb")) >= 0) {
        return polkit.Result.YES;
      }
    });
  '';

  microvm.vms = lib.listToAttrs (
    map (
      v:
      lib.nameValuePair v.name {
        autostart = false; # started by `dev`
        config = vmConfig v;
      }
    ) vms
  );
}
