# Development tools, used in two places:
#   - the dev VMs (dev-vm.nix)
#   - the dev shell in flake.nix, usable from any repo or server:
#       nix develop github:xannyxs/nixos?dir=nixos
# Add a tool here and both get it.
pkgs: with pkgs; [
  claude-code

  # General
  git
  lazygit
  ripgrep
  fd
  curl
  wget
  jq
  gnumake
  xh # friendly HTTP client for testing APIs: `xh localhost:3000/api`
  shellcheck

  # Node
  nodejs_26 # active LTS (since Oct 2026)
  pnpm_12

  # Java / Kotlin
  jdk21_headless
  kotlin
  maven
  gradle

  # Python (scripts, many build tools need it)
  python3

  # Databases (command line clients)
  sqlite
  postgresql # psql
]
