{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = {
    self,
    nixpkgs,
  }: let
    system = "x86_64-linux";
    pkgs = nixpkgs.legacyPackages.${system};

    elmLock = builtins.fromJSON (builtins.readFile ./elm.lock);

    registryDat = pkgs.runCommand "registry.dat" {} ''
      ${pkgs.python3}/bin/python3 ${./hack/registry-dat.py} ${./elm.lock} $out
    '';

    elmPackageSources = map (dep: let
      name = "elm-${dep.author}-${dep.package}-${dep.version}";
    in
      pkgs.fetchzip {
        inherit name;
        url = "https://github.com/${dep.author}/${dep.package}/archive/${dep.version}.tar.gz";
        sha256 = dep.sha256;
      })
    elmLock;

    elmCompilerVersion = "0.19.3";
    elmHome = pkgs.runCommand "elm-home" {} ''
      packages=$out/${elmCompilerVersion}/packages
      mkdir -p $packages
      cp ${registryDat} $packages/registry.dat
      ${pkgs.lib.concatMapStrings (dep: ''
          mkdir -p $packages/${dep.author}/${dep.package}
          cp -r ${dep.src} $packages/${dep.author}/${dep.package}/${dep.version}
          chmod -R u+w $packages/${dep.author}/${dep.package}/${dep.version}
        '')
        (pkgs.lib.zipListsWith (dep: src: {
            inherit src;
            inherit (dep) author package version;
          })
          elmLock
          elmPackageSources)}
    '';

    duckdbPrebuilt = pkgs.fetchurl {
      url = "https://registry.npmjs.org/@duckdb/node-bindings-linux-x64/-/node-bindings-linux-x64-2.0.0-r.1.tgz";
      sha256 = "2f9b6e86ad150db10be37ba9488840ef80d13e5bc19cc9c38a67f0969ef3e556";
    };

    elm = pkgs.stdenvNoCC.mkDerivation {
      pname = "elm";
      version = "0.19.3";
      src = pkgs.fetchurl {
        url = "https://github.com/elm/compiler/releases/download/0.19.3/elm-0.19.3-linux-x64.gz";
        hash = "sha256-0RcCsxV37YtyC52BxSyKGaUrcrH8+t7w/K2S8heYxYo=";
      };
      dontUnpack = true;
      nativeBuildInputs = [pkgs.gzip];
      buildPhase = "gzip -dc $src > elm";
      installPhase = "install -Dm755 elm $out/bin/elm";
    };

    purescript = pkgs.stdenvNoCC.mkDerivation {
      pname = "purescript";
      version = "0.15.16";
      src = pkgs.fetchurl {
        url = "https://github.com/purescript/purescript/releases/download/v0.15.16/linux64.tar.gz";
        hash = "sha256-RNqe+4pOFFGej9U1Csw3ekuYHkI1GnjFPp+EBFvzjiI=";
      };
      sourceRoot = "purescript";
      dontBuild = true;
      installPhase = ''
        install -Dm755 purs $out/bin/purs
      '';
    };

    spagoRegistry = pkgs.fetchFromGitHub {
      owner = "purescript";
      repo = "registry";
      rev = "55e28952993d30a7317d97b4e7075087f9bc653f";
      hash = "sha256-Lsq5IBK373iWcjUwJnV4jwW1JPMImPyCzWcewLM++XA=";
    };

    spagoRegistryIndex = pkgs.fetchFromGitHub {
      owner = "purescript";
      repo = "registry-index";
      rev = "26ffcda290b7711cb16789d4541077e1bd017fe3";
      hash = "sha256-12gJ/PW+nkZFqIXZf0JKeSA0sqy/lX5gL0rsLRjpdpM=";
    };

    pnpmDeps = pkgs.fetchPnpmDeps {
      src = pkgs.lib.cleanSourceWith {
        src = self;
        filter = name: _type: let
          baseName = baseNameOf (toString name);
        in
          pkgs.lib.elem baseName [
            "package.json"
            "pnpm-lock.yaml"
            "pnpm-workspace.yaml"
          ];
        name = "corpus-pnpm-source";
      };
      pname = "corpus";
      hash = "sha256-megZ2kbZ4gHA6ILyhfLaMQPzGoLJ8IGbLEEY0CVkUjQ=";
      fetcherVersion = 4;
    };

    spagoDeps = pkgs.stdenv.mkDerivation {
      name = "corpus-spago-deps";
      outputHashAlgo = "sha256";
      outputHashMode = "recursive";
      outputHash = "sha256-GeOBACMjWSJcy8xuma6NH4I9jFHxtyxH01DbdcTNf0k=";

      src = pkgs.lib.cleanSourceWith {
        src = self;
        filter = name: _type: let
          baseName = baseNameOf (toString name);
        in
          pkgs.lib.elem baseName [
            "package.json"
            "pnpm-lock.yaml"
            "pnpm-workspace.yaml"
            "spago.yaml"
            "spago.lock"
          ];
      };

      nativeBuildInputs = with pkgs; [nodejs git cacert pnpm];

      buildPhase = ''
        export HOME=$TMPDIR
        export SSL_CERT_FILE="${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        export NODE_EXTRA_CA_CERTS="${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"

        mkdir -p $HOME/.cache/spago-nodejs
        cp -r ${spagoRegistry} $HOME/.cache/spago-nodejs/registry
        cp -r ${spagoRegistryIndex} $HOME/.cache/spago-nodejs/registry-index
        chmod -R u+w $HOME/.cache/spago-nodejs

        pnpm install --frozen-lockfile
        patchShebangs node_modules
        mkdir -p node_modules/.bin
        pnpm spago install
      '';

      installPhase = ''
        mkdir -p $out
        cp -r .spago/p $out/packages
      '';
    };

    src = pkgs.lib.cleanSourceWith {
      src = self;
      filter = name: _type: let
        relPath =
          pkgs.lib.removePrefix (toString self + "/") (toString name);
        topDir = builtins.head (pkgs.lib.splitString "/" relPath);
      in
        pkgs.lib.elem topDir [
          "package.json"
          "pnpm-lock.yaml"
          "pnpm-workspace.yaml"
          "elm.json"
          "spago.yaml"
          "spago.lock"
          "server.js"
          "client.js"
          "assets"
          "users.json"
          "src"
        ];
    };

    corpus = pkgs.stdenv.mkDerivation {
      pname = "corpus";
      inherit (builtins.fromJSON (builtins.readFile ./package.json)) version;
      inherit src;

      inherit pnpmDeps;

      nativeBuildInputs = with pkgs; [
        makeWrapper
        nodejs
        git
        elm
        purescript
        pnpm
        pnpmConfigHook
      ];

      buildPhase = ''
        mkdir -p node_modules/@duckdb/node-bindings-linux-x64
        tar -xf ${duckdbPrebuilt} -C node_modules/@duckdb/node-bindings-linux-x64 --strip-components=1

        ln -sf ${purescript}/bin/purs node_modules/.bin/purs

        mkdir -p .spago
        cp -r ${spagoDeps}/packages .spago/p
        chmod -R u+w .spago

        mkdir -p $HOME/.cache/spago-nodejs
        cp -r ${spagoRegistry} $HOME/.cache/spago-nodejs/registry
        cp -r ${spagoRegistryIndex} $HOME/.cache/spago-nodejs/registry-index
        chmod -R u+w $HOME/.cache/spago-nodejs

        export ELM_HOME=$PWD/.elm
        cp -r ${elmHome} "$ELM_HOME"
        chmod -R u+w "$ELM_HOME"

        pnpm run release
      '';

      installPhase = ''
        mkdir -p $out/lib/corpus
        cp -r server.js client.js users.json package.json node_modules assets $out/lib/corpus/
        mkdir -p $out/bin
        makeWrapper ${pkgs.nodejs}/bin/node $out/bin/corpus-server \
          --add-flags "--no-deprecation" \
          --add-flags "$out/lib/corpus/server.js" \
          --chdir "$out/lib/corpus"
      '';
    };
    dockerImage = pkgs.dockerTools.buildLayeredImage {
      name = "corpus";
      tag = corpus.version;
      contents = [corpus pkgs.cacert pkgs.dockerTools.fakeNss];
      extraCommands = "mkdir -p tmp";
      config = {
        Cmd = ["${corpus}/bin/corpus-server"];
        Env = ["SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"];
      };
    };
  in {
    devShells.${system}.default = pkgs.mkShell {
      name = "corpus";
      packages = [
        pkgs.nodejs
        elm
        purescript
        pkgs.elmPackages.elm-format
        pkgs.elmPackages.elm-json
        pkgs.pnpm
        pkgs.statix
        pkgs.git-cliff
        pkgs.flyctl
        pkgs.skopeo
      ];

      shellHook = ''
        export ELM_HOME="$PWD/.elm"
        cp -r ${elmHome} "$ELM_HOME"
        chmod -R u+w "$ELM_HOME"
      '';
    };

    packages.${system} = {
      default = corpus;
      container = dockerImage;
    };
  };
}
