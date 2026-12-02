{ lib }:
let
  inherit (import ../helpers.nix { inherit lib; })
    assertAttrNames
    assertEq
    assertFalse
    assertSubset
    mkMockInputs
    mkMockNixpkgs
    mkFlake
    mkSuite
    ;

  fixtures = ../fixtures;
  project = ../integration/project;
  # No conventional directories below it, so nothing is discovered.
  emptyProject = ../fixtures/empty;

  inputs = mkMockInputs { eval = true; };

  flake =
    args:
    mkFlake (
      {
        inherit inputs;
        src = fixtures;
      }
      // args
    );
  # The same flake with `pkgs` handed out by `outputsBuilder`.
  probe =
    args: expr: (flake (args // { outputsBuilder = { pkgs, ... }: { probe = expr pkgs; }; })).probe;

  unstable = mkMockNixpkgs { pkgs = system: { git = "git-unstable-${system}"; }; };
  inputsWithUnstable = inputs // {
    nixpkgs-unstable = unstable;
  };

  # A derivation as far as `lib.isDerivation` can tell.
  drv = name: {
    type = "derivation";
    inherit name;
  };

  names = builtins.attrNames;
in
mkSuite {
  discovery = {
    "every conventional directory becomes an output" = assertAttrNames (flake { }) [
      "darwinConfigurations"
      "darwinModules"
      "homeConfigurations"
      "homeModules"
      "lib"
      "nixosConfigurations"
      "nixosModules"
      "overlays"
      "packages"
      "templates"
    ];
    "systems are built into the configuration of their format" = assertSubset (flake { }) {
      nixosConfigurations.myhost = {
        system = "x86_64-linux";
        specialArgs = {
          host = "myhost";
          namespace = null;
          purr.meta = {
            name = "myhost";
            archFormat = "x86_64-linux";
          };
        };
      };
      darwinConfigurations.macbook.system = "aarch64-darwin";
    };
    "homes are built standalone, keyed by user@host" =
      let
        home = (flake { }).homeConfigurations;
      in
      assertEq
        {
          names = names home;
          inherit (home."alice@myhost".pkgs) system;
          inherit (home."alice@myhost".extraSpecialArgs.purr.meta) user host;
        }
        {
          names = [
            "alice@macbook"
            "alice@myhost"
          ];
          system = "x86_64-linux";
          user = "alice";
          host = "myhost";
        };
    "linked homes are bridged into their system" =
      let
        cfg = (flake { }).nixosConfigurations.myhost;
      in
      assertEq
        {
          meta = cfg.specialArgs.purr.meta.homes;
          users = names cfg.config.home-manager.users;
          last = lib.last cfg.config.home-manager.users.alice.imports;
        }
        {
          meta = [
            {
              user = "alice";
              host = "myhost";
            }
          ];
          users = [ "alice" ];
          last = fixtures + "/homes/x86_64-linux/alice@myhost/default.nix";
        };
    "no home-manager input: no homeConfigurations, no bridge" =
      let
        result = flake { inputs = mkMockInputs { home-manager = null; }; };
      in
      assertEq
        {
          homes = result ? homeConfigurations;
          linked = result.nixosConfigurations.myhost.specialArgs.purr.meta.homes;
        }
        {
          homes = false;
          linked = [ ];
        };
    "a missing directory discovers nothing" = assertFalse (
      (flake { systemsDir = "nonexistent"; }) ? nixosConfigurations
    );
    "directory settings override the conventional names" =
      assertEq
        {
          packages = names (flake { packagesDir = "packagesCross"; }).packages.x86_64-linux;
          checks = names (flake { checksDir = "packages"; }).checks.x86_64-linux;
        }
        {
          packages = [
            "base"
            "wrapper"
          ];
          checks = [
            "extra-test"
            "hello"
            "plain"
            "spread-test"
          ];
        };
    "systems limits the per-system outputs" = assertEq (names
      (flake { systems = [ "x86_64-linux" ]; }).packages
    ) [ "x86_64-linux" ];
    "by-name packages are only found with packagesByName" =
      let
        pkgs = byName: names (flake { packagesByName = byName; }).packages.x86_64-linux;
      in
      assertEq
        {
          off = lib.elem "cowsay" (pkgs false);
          on = lib.elem "cowsay" (pkgs true);
        }
        {
          off = false;
          on = true;
        };
  };

  lib = {
    "the namespace lib is exported, and handed to systems and homes" =
      let
        result = flake { namespace = "demo"; };
      in
      assertEq
        {
          helper = result.lib.demo.helpers.helperUtil;
          util = result.lib.demo.utils.utilFunc;
          system = result.nixosConfigurations.myhost.specialArgs.lib ? demo;
          home = result.homeConfigurations."alice@myhost".extraSpecialArgs.lib ? demo;
        }
        {
          helper = "helper";
          util = "util";
          system = true;
          home = true;
        };
    "flattenLib merges the leaf modules into the namespace" =
      let
        demo =
          (flake {
            namespace = "demo";
            flattenLib = true;
          }).lib.demo;
      in
      assertEq
        {
          inherit (demo) helperUtil utilFunc;
          nested = demo ? helpers;
        }
        {
          helperUtil = "helper";
          utilFunc = "util";
          nested = false;
        };
  };

  modules =
    let
      extra.config.services.extra = true;
      defaultImports =
        args: (flake ({ extraModules.nixos = [ extra ]; } // args)).nixosModules.default.imports;
    in
    {
      "modules are exported per type, shared ones merged in" =
        let
          result = flake { };
        in
        assertEq
          {
            nixos = names result.nixosModules;
            darwin = names result.darwinModules;
            home = names result.homeModules;
          }
          {
            nixos = [
              "common"
              "default"
              "my-service"
            ];
            darwin = [
              "common"
              "default"
            ];
            home = [
              "default"
              "desktop"
            ];
          };
      "moduleTypes selects the directories behind each type" =
        let
          result = flake { moduleTypes.nixos = [ "home" ]; };
        in
        assertEq
          {
            desktop = result.nixosModules ? desktop;
            common = result.nixosModules ? common;
          }
          {
            desktop = true;
            common = false;
          };
      "an empty project still exports the default bundles" = assertEq (names
        (flake { src = emptyProject; }).nixosModules
      ) [ "default" ];
      "the default bundle imports extra modules only with bundleModules" =
        assertEq
          {
            bundled = builtins.elem extra (defaultImports {
              bundleModules = true;
            });
            notBundled = builtins.elem extra (defaultImports {
              bundleModules = false;
            });
            optedOut = builtins.elem extra (defaultImports {
              bundleModules = true;
              bundleExtraModules = false;
            });
          }
          {
            bundled = true;
            notBundled = false;
            optedOut = false;
          };
      "extra modules reach the hosts directly, or through the bundle" =
        let
          hostModules =
            args: (flake ({ extraModules.nixos = [ extra ]; } // args)).nixosConfigurations.myhost.modules;
          bundled = hostModules { bundleModules = true; };
        in
        assertEq
          {
            direct = builtins.elem extra (hostModules {
              bundleModules = false;
            });
            bundledDirect = builtins.elem extra bundled;
            viaBundle = builtins.elem extra (
              lib.concatMap (m: m.imports or [ ]) (lib.filter builtins.isAttrs bundled)
            );
          }
          {
            direct = true;
            bundledDirect = false;
            viaBundle = true;
          };
    };

  outputShape = {
    "an empty project exports only modules" = assertAttrNames (flake { src = emptyProject; }) [
      "darwinModules"
      "homeModules"
      "nixosModules"
    ];
    "per-system outputs are omitted when empty" =
      let
        result = flake { src = emptyProject; };
      in
      assertEq (map (name: result ? ${name}) [
        "apps"
        "checks"
        "devShells"
        "formatter"
        "legacyPackages"
        "packages"
      ]) (lib.replicate 6 false);
    "formatter is absent without a formatter file" = assertFalse (
      (flake { formatterDir = "nonexistent"; }) ? formatter
    );
    "formatter is the discovered file's result, per system" =
      assertEq
        (flake {
          src = project;
          formatterDir = "formatters";
          packagesToPkgs = false;
        }).formatter
        {
          x86_64-linux = "hello-drv-x86_64-linux";
          aarch64-linux = "hello-drv-aarch64-linux";
          aarch64-darwin = "hello-drv-aarch64-darwin";
        };
    "images and hydraJobs are omitted when empty or disabled" =
      assertEq
        (map (name: (flake { src = emptyProject; }) ? ${name}) [
          "images"
          "hydraJobs"
          "homeConfigurations"
        ])
        [
          false
          false
          false
        ];
    "image-only hosts surface under images, not nixosConfigurations" =
      let
        result = flake { hostsMeta.myhost.images = [ "iso" ]; };
      in
      assertEq
        {
          images = names result.images.myhost;
          deployed = result ? nixosConfigurations;
        }
        {
          images = [ "iso" ];
          deployed = false;
        };
  };

  hydraJobs = {
    "disabled by default" = assertFalse ((flake { }) ? hydraJobs);
    "enabled: job files, mirrored outputs and configurations" =
      assertAttrNames (flake { hydraJobs.enable = true; }).hydraJobs
        [
          "build"
          "darwinConfigurations"
          "homeConfigurations"
          "nixosConfigurations"
          "packages"
          "test"
        ];
    "enabled but empty it is an empty set" =
      assertEq
        (flake {
          src = emptyProject;
          hydraJobs.enable = true;
        }).hydraJobs
        { };
    "`as` renames the output, `systems` restricts it" =
      let
        result = flake {
          hydraJobs = {
            enable = true;
            as = "ci";
            systems = [ "x86_64-linux" ];
          };
        };
      in
      assertEq
        {
          renamed = result ? ci && !(result ? hydraJobs);
          systems = names result.ci.packages;
          darwin = result.ci ? darwinConfigurations;
        }
        {
          renamed = true;
          systems = [ "x86_64-linux" ];
          darwin = false;
        };
    "`include` picks the mirrored outputs, `extra` is merged on top" =
      assertEq
        (flake {
          hydraJobs = {
            enable = true;
            include = [ "packages" ];
            extra.packages.x86_64-linux.added = "added";
          };
        }).hydraJobs.packages.x86_64-linux.added
        "added";
    "`include` leaves out the other mirrored outputs" =
      assertAttrNames
        (flake {
          hydraJobs = {
            enable = true;
            include = [ "packages" ];
          };
        }).hydraJobs
        [
          "build"
          "packages"
          "test"
        ];
  };

  extraOverlays = {
    "overlays reach the pkgs of outputsBuilder" =
      assertEq
        (probe {
          extraOverlays = [ (_: prev: { fromExtra = "extra-${prev.hello}"; }) ];
        } (pkgs: pkgs.fromExtra)).x86_64-linux
        "extra-hello-drv-x86_64-linux";
    "discovered overlays see the final pkgs" =
      assertEq (probe { packagesToPkgs = false; } (pkgs: pkgs.custom)).x86_64-linux
        "hello-drv-x86_64-linux";
    "discovered packages are registered in pkgs unless packagesToPkgs is off" =
      assertEq
        {
          on = (probe { } (pkgs: pkgs.hello.type)).x86_64-linux;
          off = (probe { packagesToPkgs = false; } (pkgs: pkgs.hello)).x86_64-linux;
        }
        {
          on = "regular";
          off = "hello-drv-x86_64-linux";
        };
    "hosts get the same overlays" =
      let
        overlays =
          args:
          builtins.length
            (flake ({ extraOverlays = [ (_: _: { }) ]; } // args))
            .nixosConfigurations.myhost.config.nixpkgs.overlays;
      in
      assertEq
        {
          # discovered (2) + extra (1) + packages (1)
          all = overlays { };
          withoutPackages = overlays { packagesToPkgs = false; };
        }
        {
          all = 4;
          withoutPackages = 3;
        };
    "nixpkgsConfig reaches pkgs and hosts" =
      assertEq
        {
          pkgs = (probe { nixpkgsConfig.allowUnfree = true; } (pkgs: pkgs.config)).x86_64-linux;
          host =
            (flake { nixpkgsConfig.allowUnfree = true; }).nixosConfigurations.myhost.config.nixpkgs.config;
        }
        {
          pkgs.allowUnfree = true;
          host.allowUnfree = true;
        };
  };

  hostsMeta = {
    "hosts.<name>.meta and hostsMeta merge, hostsMeta winning" =
      assertSubset
        (flake {
          hosts.myhost.meta = {
            tier = "a";
            region = "eu";
          };
          hostsMeta.myhost.tier = "b";
        }).nixosConfigurations.myhost.specialArgs.purr.meta
        {
          tier = "b";
          region = "eu";
        };
    "hostsMeta reaches the registry of every host" =
      assertEq
        (flake {
          hostsMeta.myhost.tier = "gold";
        }).nixosConfigurations.myhost.specialArgs.purr.systemMetas.myhost.tier
        "gold";
    "hostsMeta can select another input for a host" =
      assertEq
        (flake {
          inputs = mkMockInputs {
            eval = true;
            nixpkgs-unstable = mkMockNixpkgs {
              eval = true;
              marker = "unstable";
            };
          };
          hostsMeta.myhost.roles.nixpkgs = "nixpkgs-unstable";
        }).nixosConfigurations.myhost.nixpkgsMarker
        "unstable";
  };

  outputsBuilder = {
    "outputs are produced per system and pivoted" =
      let
        result = flake { outputsBuilder = { system, ... }: { special = "hello-${system}"; }; };
      in
      assertEq
        {
          systems = names result.special;
          x86 = result.special.x86_64-linux;
        }
        {
          systems = [
            "aarch64-darwin"
            "aarch64-linux"
            "x86_64-linux"
          ];
          x86 = "hello-x86_64-linux";
        };
    "gets pkgs, system, inputs, lib, namespace and extraArgs" =
      let
        args =
          (flake {
            namespace = "ns";
            extraArgs.custom = "kept";
            outputsBuilder = args: {
              seen = {
                inherit (args) system namespace custom;
                pkgsSystem = args.pkgs.system;
                inputs = names args.inputs;
                hasLib = args.lib ? attrNames;
              };
            };
          }).seen.x86_64-linux;
      in
      assertEq args {
        system = "x86_64-linux";
        namespace = "ns";
        custom = "kept";
        pkgsSystem = "x86_64-linux";
        inputs = [
          "home-manager"
          "nix-darwin"
          "nixpkgs"
        ];
        hasLib = true;
      };
    "adds to the discovered outputs" =
      assertEq
        (names
          (flake {
            outputsBuilder = _: {
              packages.added = "added";
              devShells.default = "shell";
            };
          }).packages.x86_64-linux
        )
        [
          "added"
          "extra-test"
          "hello"
          "plain"
          "spread-test"
        ];
    "outputs the project does not discover are still emitted" =
      assertEq (flake { outputsBuilder = _: { devShells.default = "shell"; }; }).devShells.x86_64-linux
        {
          default = "shell";
        };
    "attrsets merge deeply with the builder winning" =
      assertSubset
        (flake {
          outputsBuilder = _: {
            packages.extra-test.added = true;
            packages.plain.plain = false;
          };
        }).packages.x86_64-linux
        {
          extra-test = {
            myCustom = null;
            added = true;
          };
          plain.plain = false;
        };
    "a derivation replaces the discovered value whole" =
      assertEq
        (flake { outputsBuilder = _: { packages.extra-test = drv "custom"; }; })
        .packages.x86_64-linux.extra-test
        (drv "custom");
    "a non-attrset replaces the discovered value" =
      assertEq
        (flake { outputsBuilder = _: { packages.plain = "replaced"; }; }).packages.x86_64-linux.plain
        "replaced";
    "the builder's formatter takes over" =
      assertEq (flake { outputsBuilder = _: { formatter = drv "fmt"; }; }).formatter.x86_64-linux
        (drv "fmt");
  };

  extraArgs = {
    "extraArgs reach systems, homes and packages" =
      let
        result = flake { extraArgs.custom = "kept"; };
      in
      assertEq
        {
          system = result.nixosConfigurations.myhost.specialArgs.custom;
          home = result.homeConfigurations."alice@myhost".extraSpecialArgs.custom;
        }
        {
          system = "kept";
          home = "kept";
        };
    "extraArgs reach packages that ask for them" =
      assertEq (flake { extraArgs.myCustom = "pkg-value"; }).packages.x86_64-linux.extra-test.myCustom
        "pkg-value";
    "extraArgs cannot override purr's keys" =
      assertEq
        (flake {
          namespace = "my-ns";
          extraArgs.namespace = "evil-ns";
        }).nixosConfigurations.myhost.specialArgs.namespace
        "my-ns";
  };

  inputsFor =
    let
      pkgsGit = args: (probe ({ inputs = inputsWithUnstable; } // args) (pkgs: pkgs.git)).x86_64-linux;
    in
    {
      "the default is the identity" = assertEq (pkgsGit { }) "git-x86_64-linux";
      "a function replaces the nixpkgs behind pkgs" = assertEq (pkgsGit {
        inputsFor = { inputs, ... }: { nixpkgs = inputs.nixpkgs-unstable; };
      }) "git-unstable-x86_64-linux";
      "a plain attrset works too" = assertEq (pkgsGit {
        inputsFor.nixpkgs = unstable;
      }) "git-unstable-x86_64-linux";
      "modules still receive the raw inputs" =
        let
          pkg =
            (flake {
              inputs = inputsWithUnstable // {
                rawMarker = "raw";
              };
              packagesDir = "inputs-probe-packages";
              inputsFor =
                { inputs, ... }:
                {
                  nixpkgs = inputs.nixpkgs-unstable;
                  effOnly = true;
                };
            }).packages.x86_64-linux.inputs-probe;
        in
        assertSubset pkg {
          rawMarker = "raw";
          seesEffectiveOnly = false;
        };
    };
}
