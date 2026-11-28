{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = {
    self,
    nixpkgs,
  }: let
    system = "x86_64-linux";
    pkgs = nixpkgs.legacyPackages.${system};

    # Latest Node.js LTS. This lexical binding shadows pkgs.nodejs, which
    # tracks an older LTS.
    nodejs = pkgs.nodejs_26;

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
      url = "https://registry.npmjs.org/@duckdb/node-bindings-linux-x64/-/node-bindings-linux-x64-2.0.1-r.1.tgz";
      sha256 = "sha256-4GBHnuXtnZ+n3jPumYXqgYM9mtoZlM+0WY6khSEZpr8=";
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
      version = "0.15.17";
      src = pkgs.fetchurl {
        url = "https://github.com/purescript/purescript/releases/download/v0.15.17/linux64.tar.gz";
        hash = "sha256-9OWfkV7+6qHs7abHRkcvbHkMFk2+DqVKmLCNozD1zeI=";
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
      rev = "aff167a23b7688665f340170223cc9de4d83277e";
      hash = "sha256-KOZ15h9hH5vrdjeY1Vxjddf3dF1HemqUOXCTd9TxH30=";
    };

    spagoRegistryIndex = pkgs.fetchFromGitHub {
      owner = "purescript";
      repo = "registry-index";
      rev = "9484309748eed4ca658fc6596ad6cdd9df32d32b";
      hash = "sha256-ylcg3H6lWrW968aea0okhhhHl5LvxY7diqiGXCboAus=";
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
      hash = "sha256-lf6C5Zj6spzkp2AtdfpE9lON6K9ZhZNtow0epB8Ct1c=";
      fetcherVersion = 4;
    };

    spagoDeps = pkgs.stdenv.mkDerivation {
      name = "corpus-spago-deps";
      outputHashAlgo = "sha256";
      outputHashMode = "recursive";
      outputHash = "sha256-r3LVrklRpOrjBTfSYM8THH/kpXo62sUt0MEhx10iC7g=";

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
        makeWrapper ${nodejs}/bin/node $out/bin/corpus-server \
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
        nodejs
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
