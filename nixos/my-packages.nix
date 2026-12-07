# Packages I build myself (not in nixpkgs, or built differently).
# They are added to pkgs by the overlay in configuration.nix, so other
# files can use them as pkgs.<name>. Build one alone with:
#   nix build .#<name>
final: prev: {
  # llama.cpp built for my GPU (Radeon RX 7700S, gfx1102) with ROCm
  llama-cpp-gfx1102 = final.callPackage (
    {
      llama-cpp,
      rocmPackages,
      fetchFromGitHub,
    }:

    (llama-cpp.override {
      blasSupport = true;
      vulkanSupport = false;
      rocmSupport = false;
      cudaSupport = false;
      metalSupport = false;
    }).overrideAttrs
      (oldAttrs: rec {
        version = "10758";
        npmDepsHash = "sha256-2Q7XhaLAArmviOLdQsNbYTfdyDE5pW9lR26cRHEVl9k=";
        buildInputs =
          (oldAttrs.buildInputs or [ ])
          ++ (with rocmPackages; [
            clr
            hipblas
            rocblas
            rocsolver
            rocm-device-libs
            rocm-runtime
            rocminfo
            rocwmma
          ]);
        src = fetchFromGitHub {
          owner = "ggml-org";
          repo = "llama.cpp";
          tag = "b${version}";
          hash = "sha256-FyYORoMQ3LU5d3kTJrjUAsp7RWsj24EcN/RP+4w08P4=";
          leaveDotGit = true;
          postFetch = ''
            git -C "$out" rev-parse --short HEAD > $out/COMMIT
          '';
        };
        cmakeFlags = (oldAttrs.cmakeFlags or [ ]) ++ [
          "-DGGML_NATIVE=ON"
          "-DGGML_HIP=ON"
          "-DGGML_HIP_ROCWMMA_FATTN=ON"
          "-DGPU_TARGETS=gfx1102"
          "-DCMAKE_HIP_COMPILER=${rocmPackages.llvm.clang}/bin/clang"

          "-DLLAMA_BUILD_SERVER=ON"
          "-DLLAMA_BUILD_TESTS=OFF"
          "-DLLAMA_BUILD_EXAMPLES=OFF"
          "-DLLAMA_BUILD_UI=OFF"
          "-DLLAMA_BUILD_WEBUI=OFF"
        ];
        env = (oldAttrs.env or { }) // {
          ROCM_PATH = "${rocmPackages.clr}";
          HIP_DEVICE_LIB_PATH = "${rocmPackages.rocm-device-libs}/amdgcn/bitcode";
        };
        preConfigure = ''
          export NIX_ENFORCE_NO_NATIVE=0
          ${oldAttrs.preConfigure or ""}
        '';
      })
  ) { };

  # llama-swap release binary (switches between LLM models on demand)
  llama-swap-bin = final.callPackage (
    {
      runCommand,
      gnutar,
      fetchurl,
    }:

    runCommand "llama-swap" { buildInputs = [ gnutar ]; } ''
      mkdir -p $out/bin
      mkdir -p temp_extract
      tar -xzf ${
        fetchurl {
          url = "https://github.com/mostlygeek/llama-swap/releases/download/v251/llama-swap_251_linux_amd64.tar.gz";
          hash = "sha256-hb1/Ix9Xd/9ri3h6eU+CVni40ELNRIQERRaljs3HYis=";
        }
      } -C temp_extract
      find temp_extract -type f -name "llama-swap" -exec cp {} $out/bin/ \;
      chmod +x $out/bin/llama-swap
    ''
  ) { };

  # Routed Gothic font
  routed-gothic = final.callPackage (
    {
      lib,
      stdenvNoCC,
      fetchFromGitHub,
    }:

    stdenvNoCC.mkDerivation {
      pname = "routed-gothic";
      version = "1.0.0-unstable-2026-06-11";

      src = fetchFromGitHub {
        owner = "dse";
        repo = "routed-gothic";
        rev = "365e340d64c55cb7c57940744773e6c833e3efd9";
        hash = "sha256-3CVnduEQgoxcqAajFLxX0P0jHmBTVBJRX42IyFeyfpY=";
      };

      dontConfigure = true;
      dontBuild = true;

      installPhase = ''
        runHook preInstall
        install -Dm444 dist/ttf/*.ttf -t $out/share/fonts/truetype
        runHook postInstall
      '';

      meta = {
        description = "Digitization of Leroy/Gorton drafting lettering";
        homepage = "https://webonastick.com/fonts/routed-gothic/";
        license = lib.licenses.ofl;
        platforms = lib.platforms.all;
      };
    }
  ) { };

  # TTS.cpp text-to-speech (provides tts-cli)
  tts-cpp = final.callPackage (
    {
      stdenv,
      fetchFromGitHub,
      cmake,
      pkg-config,
      SDL2,
      espeak-ng,
    }:

    stdenv.mkDerivation {
      pname = "tts-cpp";
      version = "0-unstable-2025-10-05";

      src = fetchFromGitHub {
        owner = "mmwillet";
        repo = "TTS.cpp";
        rev = "c04c77ab7575adf48c8af5a16e3bea179cba7dbb";
        hash = "sha256-hIvYygxIjfC2zh2pLbwZT5YDeBJH4JQJXgMF+Q3pUEA=";
        fetchSubmodules = true; # this gets the patched ggml
      };

      nativeBuildInputs = [
        cmake
        pkg-config
      ];
      buildInputs = [
        SDL2
        espeak-ng
      ];

      postPatch =
        let
          oldPath = "\${ESPEAK_LIBDIR}/espeak-ng-data";
          newPath = "${espeak-ng}/share/espeak-ng-data";
        in
        ''
          substituteInPlace CMakeLists.txt \
            --replace-fail '${oldPath}' '${newPath}'
        '';

      cmakeFlags = [
        "-DBUILD_SHARED_LIBS=OFF"
        "-DGGML_NATIVE=ON"
      ];

      # GGML must use -march=native. Nixpkgs removes it by default.
      NIX_ENFORCE_NO_NATIVE = false;

      enableParallelBuilding = true;

      installPhase = ''
        runHook preInstall
        install -Dm755 bin/tts-cli $out/bin/tts-cli
        runHook postInstall
      '';

      meta.mainProgram = "tts-cli";
    }
  ) { };
}
