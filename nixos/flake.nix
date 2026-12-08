{
  description = "Xannyx's NixOS Configuration";

  inputs = {
    nixpkgs.url = "nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "nixpkgs/nixos-unstable";
    nixos-hardware.url = "github:NixOS/nixos-hardware";
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs = {
        nixpkgs.follows = "nixpkgs";
      };
    };

    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    st-src = {
      url = "git+https://codeberg.org/xannyx/st.git?ref=master";
      flake = false;
    };
  };

  outputs =
    { self, nixpkgs, ... }@inputs:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system}.extend self.overlays.default;
    in
    {
      overlays.default = import ./my-packages.nix;

      packages.${system} = {
        inherit (pkgs)
          llama-cpp-gfx1102
          llama-swap-bin
          routed-gothic
          tts-cpp
          ;
      };

      formatter.${system} = pkgs.nixfmt-tree;

      # Dev shell with the same tools as the `agent` sandbox (dev-tools.nix).
      # From anywhere:  nix develop github:xannyxs/nixos?dir=nixos
      devShells = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (
        system:
        let
          pkgs = import nixpkgs {
            inherit system;
            config.allowUnfree = true; # for claude-code
          };
        in
        {
          default = pkgs.mkShell {
            packages = import ./dev-tools.nix pkgs;
            JAVA_HOME = "${pkgs.jdk21_headless}";
            shellHook = ''
              echo "dev shell: node $(node --version) · pnpm $(pnpm --version) · java ${pkgs.jdk21_headless.version}"
            '';
          };
        }
      );

      nixosConfigurations.saturn = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [ ./configuration.nix ];
      };
    };
}
