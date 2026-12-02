# Shared mocks and builders for the unit and integration tests.
#
# Mocks come in two flavours. By default `nixosSystem`, `darwinSystem` and
# `homeManagerConfiguration` return their arguments, which is cheap and easy to
# inspect. With `eval = true` they run the given modules through the real
# `lib.evalModules` against the option shims below.
{ lib }:
let
  runner = import ./runner.nix { inherit lib; };
  purr = import ../lib.nix { inherit lib; };

  inherit (lib) mkOption types;

  opt = type: default: mkOption { inherit type default; };

  systemShim = {
    options = {
      networking.hostName = opt (types.nullOr types.str) null;
      system = {
        stateVersion = mkOption { type = types.str; };
        build = {
          toplevel = mkOption { type = types.raw; };
          images = opt types.attrs { };
        };
      };
      environment.systemPackages = opt (types.listOf types.raw) [ ];
      services.openssh.enable = opt types.bool false;
      users.users = opt (types.attrsOf types.attrs) { };
      warnings = mkOption {
        type = types.listOf types.str;
        default = [ ];
      };
      nixpkgs = {
        config = opt types.attrs { };
        overlays = opt (types.listOf types.raw) [ ];
      };
      home-manager = {
        users = opt types.attrs { };
        useGlobalPkgs = opt types.bool true;
        useUserPackages = opt types.bool true;
        extraSpecialArgs = opt types.attrs { };
      };
    };
  };

  homeShim = {
    options = {
      home = {
        username = opt (types.nullOr types.str) null;
        homeDirectory = opt (types.nullOr types.str) null;
        stateVersion = mkOption { type = types.str; };
        packages = opt (types.listOf types.raw) [ ];
      };
      activationPackage = opt types.raw null;
    };
  };

  moduleShim = {
    options = {
      environment.systemPackages = opt (types.listOf types.raw) [ ];
      services.openssh.enable = opt types.bool false;
    };
  };

  evalSystem =
    type:
    {
      modules,
      system,
      specialArgs,
      ...
    }:
    {
      _type = type;
      inherit modules system specialArgs;
      inherit
        (lib.evalModules {
          modules = [ systemShim ] ++ modules;
          inherit specialArgs;
        })
        config
        ;
      pkgs = { inherit system; };
    };

  evalHome =
    {
      pkgs,
      modules,
      extraSpecialArgs,
      ...
    }@args:
    let
      eval = lib.evalModules {
        modules = [ homeShim ] ++ modules;
        specialArgs = extraSpecialArgs // lib.optionalAttrs (args ? lib) { inherit (args) lib; };
      };
    in
    {
      _type = "homeConfiguration";
      inherit modules extraSpecialArgs pkgs;
      inherit (eval) config;
      inherit (eval.config) activationPackage;
    };

  # The `pkgs` a mock nixpkgs hands out; overridable per system.
  defaultPkgs = system: {
    lib = "pkgs-lib";
    hello = "hello-drv-${system}";
    cowsay = "cowsay-${system}";
    git = "git-${system}";
    basePkg = "base-pkg-${system}";
  };

  # `import inputs.nixpkgs { ... }` needs a real file, so the mock's package
  # data is baked into one as JSON. Overlays are applied at import time
  # through a fixpoint, like nixpkgs does.
  nixpkgsSource = pkgsBySystem: ''
    args:
    let
      data = builtins.fromJSON ${lib.strings.escapeNixString (builtins.toJSON pkgsBySystem)};
      system = args.system or "x86_64-linux";
      overlays = args.overlays or [ ];
      base =
        data.''${system} or (throw "mock nixpkgs: no pkgs for system ''${system}")
        // {
          inherit system overlays;
          config = args.config or { };
          stdenv = {
            inherit system;
            _type = "stdenv";
          };
          writeText = name: text: {
            _type = "writeText";
            inherit name text;
          };
          runCommand = name: attrs: body: {
            _type = "runCommand";
            inherit name attrs body;
          };
          mkShell = attrs: {
            _type = "mkShell";
            inherit attrs;
          };
        };
      final = builtins.foldl' (prev: ov: prev // ov final prev) base overlays;
    in
    final
  '';

  # Mock `inputs.nixpkgs`: importable (`import nixpkgs { system; config;
  # overlays; }` returns a small pkgs attrset) and carrying `lib.nixosSystem`.
  #
  #   pkgs    system -> attrs merged over the defaults; must be JSON-serialisable
  #   marker  tags every nixosSystem result as `nixpkgsMarker`, to tell
  #           which nixpkgs a host was built from
  #   extraLib  merged into `lib` next to `nixosSystem`
  mkMockNixpkgs =
    {
      eval ? false,
      marker ? null,
      pkgs ? _: { },
      systems ? purr.defaultSystems ++ [ "x86_64-darwin" ],
      extraLib ? { },
    }:
    let
      build = if eval then evalSystem "nixosSystem" else lib.id;
      nixosSystem = args: build args // lib.optionalAttrs (marker != null) { nixpkgsMarker = marker; };
    in
    {
      outPath = builtins.toFile "mock-nixpkgs.nix" (
        nixpkgsSource (lib.genAttrs systems (system: defaultPkgs system // pkgs system))
      );
      lib = lib // extraLib // { inherit nixosSystem; };
    };

  mkMockDarwin =
    {
      eval ? false,
    }:
    {
      lib.darwinSystem = if eval then evalSystem "darwinSystem" else lib.id;
    };

  mkMockHomeManager =
    {
      eval ? false,
    }:
    {
      lib.homeManagerConfiguration = if eval then evalHome else lib.id;
      nixosModules.home-manager._file = "mock-home-manager-nixos";
      darwinModules.home-manager._file = "mock-home-manager-darwin";
    };

  # Compose mock inputs. The three standard inputs can be replaced, or removed
  # with `null`; anything else is added as an extra input.
  #
  #   mkMockInputs { }                          nixpkgs + home-manager + nix-darwin
  #   mkMockInputs { home-manager = null; }     without home-manager
  #   mkMockInputs { eval = true; nixpkgs-unstable = mkMockNixpkgs { ... }; }
  mkMockInputs =
    {
      eval ? false,
      nixpkgs ? mkMockNixpkgs { inherit eval; },
      home-manager ? mkMockHomeManager { inherit eval; },
      nix-darwin ? mkMockDarwin { inherit eval; },
      ...
    }@args:
    lib.filterAttrs (_: v: v != null) (
      {
        inherit nixpkgs home-manager nix-darwin;
      }
      // removeAttrs args [
        "eval"
        "nixpkgs"
        "home-manager"
        "nix-darwin"
      ]
    );

  # Just enough of flake-parts for purr's module: `flake` (a freeform submodule
  # with flake-parts' own `nixosConfigurations` and `nixosModules` options),
  # `systems`, `perSystem` (evaluated per system) and `allSystems`.
  flakePartsShim =
    { config, ... }:
    let
      perSystemOptions = lib.genAttrs [ "packages" "legacyPackages" "devShells" "checks" "apps" ] (
        _: opt (types.lazyAttrsOf types.raw) { }
      );
      evalPerSystem =
        mod: system:
        (lib.evalModules {
          modules = [
            {
              options = perSystemOptions // {
                formatter = opt (types.nullOr types.raw) null;
              };
              config._module.args = { inherit system; };
            }
            mod
          ];
        }).config;
    in
    {
      options = {
        systems = opt (types.listOf types.str) purr.defaultSystems;
        flake = mkOption {
          type = types.submoduleWith {
            modules = [
              {
                freeformType = types.lazyAttrsOf (types.uniq types.anything);
                options = {
                  # `anything` would force every option of an evaluated system.
                  nixosConfigurations = opt (types.lazyAttrsOf types.raw) { };
                  nixosModules = opt (types.lazyAttrsOf types.deferredModule) { };
                };
              }
            ];
          };
          default = { };
        };
        perSystem = mkOption {
          type = types.deferredModule;
          default = { };
          apply = evalPerSystem;
        };
        allSystems = opt (types.lazyAttrsOf types.raw) (lib.genAttrs config.systems config.perSystem);
      };
    };

  # Evaluate purr's flake-parts module together with `modules`.
  mkFlakePartsEval =
    {
      modules ? [ ],
      inputs ? mkMockInputs { eval = true; },
    }:
    lib.evalModules {
      modules = [
        ../modules
        flakePartsShim
      ]
      ++ modules;
      specialArgs = { inherit inputs; };
    };

  # `lib.evalModules` over `modules` with an option shim, for exercising
  # exported modules (keys, `disabledModules`, `lib.extend`).
  mkEvalModules =
    {
      modules,
      shim ? moduleShim,
      specialArgs ? { },
    }:
    lib.evalModules {
      modules = [ shim ] ++ modules;
      inherit specialArgs;
    };
in
runner
// {
  inherit
    homeShim
    mkEvalModules
    mkFlakePartsEval
    mkMockDarwin
    mkMockHomeManager
    mkMockInputs
    mkMockNixpkgs
    purr
    ;
  inherit (purr) mkFlake;
}
