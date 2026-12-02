# End-to-end integration tests for the flake-parts module (`flakeModules.default`).
{ lib }:
let
  h = import ./harness.nix { inherit lib; };

  inherit (h)
    assertEq
    assertNoAttr
    assertSubset
    assertThrows
    evalBridgedHome
    evalHome
    evalNixos
    inputs
    mkFlakePartsEval
    mkSuite
    nestedDir
    nestedModuleTests
    projectDir
    purr
    serverMeta
    ;

  inherit (lib)
    attrNames
    length
    mkOption
    sort
    types
    ;

  extraOverlay = _final: prev: {
    extraOverlayPkg = "extra-${prev.basePkg}";
  };

  projectModule = {
    purr = {
      enable = true;
      src = projectDir;
      namespace = "demo";
      hosts.server.meta = serverMeta;
    };
  };

  eval = mkFlakePartsEval {
    inherit inputs;
    modules = [
      projectModule
      {
        purr = {
          bundleModules = true;
          packagesByName = true;
        };
      }
      (
        { lib, ... }:
        {
          flake.siblingHasDemoLib = lib ? demo;
        }
      )
    ];
  };

  flake = eval.config.flake;
  perSystem = eval.config.perSystem;

  disabledEval = mkFlakePartsEval {
    inherit inputs;
    modules = [
      { purr.enable = false; }
    ];
  };

  minimalEval = mkFlakePartsEval {
    inherit inputs;
    modules = [
      {
        purr = {
          enable = true;
          src = nestedDir;
          namespace = "demo";
        };
      }
    ];
  };

  minimalHydraEval = mkFlakePartsEval {
    inherit inputs;
    modules = [
      {
        purr = {
          enable = true;
          src = nestedDir;
          namespace = "demo";
          hydraJobs.enable = true;
        };
      }
    ];
  };

  overlayEval = mkFlakePartsEval {
    inherit inputs;
    modules = [
      projectModule
      {
        purr = {
          packagesByName = true;
          extraOverlays = [ extraOverlay ];
          outputsBuilder =
            { pkgs, ... }:
            {
              checks = {
                extraInBuilder = pkgs.extraOverlayPkg;
                pkgInBuilder = pkgs.hello._type;
                byNameInBuilder = pkgs.cowsay.byName;
                customInBuilder = pkgs.custom._type;
                builderOverlayCount = length pkgs.overlays;
              };
            };
        };
      }
      {
        perSystem =
          { pkgs, ... }:
          {
            checks = {
              extraInPerSystem = pkgs.extraOverlayPkg;
              pkgInPerSystem = pkgs.hello._type;
              customInPerSystem = pkgs.custom._type;
              perSystemOverlayCount = length pkgs.overlays;
            };
          };
      }
    ];
  };

  overlayNoRegisterEval = mkFlakePartsEval {
    inherit inputs;
    modules = [
      projectModule
      {
        purr = {
          packagesToPkgs = false;
          extraOverlays = [ extraOverlay ];
        };
      }
      {
        perSystem =
          { pkgs, ... }:
          {
            checks = {
              extraInPerSystem = pkgs.extraOverlayPkg;
              helloInPerSystem = pkgs.hello;
              perSystemOverlayCount = length pkgs.overlays;
            };
          };
      }
    ];
  };

  userPkgsOverrideEval = mkFlakePartsEval {
    inherit inputs;
    modules = [
      projectModule
      {
        perSystem =
          { system, ... }:
          {
            _module.args.pkgs = {
              inherit system;
              customMarker = "user-pkgs-${system}";
            };
          };
      }
      {
        perSystem =
          { pkgs, ... }:
          {
            checks.fromSibling = pkgs.customMarker or "purr-pkgs";
          };
      }
    ];
  };

  hydraDefaultFlake =
    (mkFlakePartsEval {
      inherit inputs;
      modules = [
        projectModule
        {
          systems = [
            "x86_64-linux"
            "aarch64-linux"
          ];
          purr = {
            packagesByName = true;
            outputsBuilder =
              { system, ... }:
              {
                checks.fromBuilder = "builder-check-${system}";
                packages.fromBuilder = "builder-pkg-${system}";
              };
            hydraJobs.enable = true;
          };
        }
        {
          perSystem =
            { system, ... }:
            {
              checks.fromOtherModule = "other-check-${system}";
            };
        }
      ];
    }).config.flake;

  hydraExtraSystemFlake =
    (mkFlakePartsEval {
      inherit inputs;
      modules = [
        projectModule
        {
          systems = [ "x86_64-linux" ];
          purr.hydraJobs = {
            enable = true;
            systems = [
              "x86_64-linux"
              "aarch64-darwin"
            ];
          };
        }
      ];
    }).config.flake;

  hydraRenamedFlake =
    (mkFlakePartsEval {
      inherit inputs;
      modules = [
        projectModule
        {
          purr = {
            outputsBuilder =
              { system, ... }:
              {
                checks.fromBuilder = "builder-check-${system}";
              };
            hydraJobs = {
              enable = true;
              as = "builds";
              systems = [ "x86_64-linux" ];
            };
          };
        }
      ];
    }).config.flake;

  noRegisterFlake =
    (mkFlakePartsEval {
      inherit inputs;
      modules = [
        projectModule
        { purr.packagesToPkgs = false; }
      ];
    }).config.flake;

  evalNested =
    namespace:
    (mkFlakePartsEval {
      inherit inputs;
      modules = [
        {
          purr = {
            enable = true;
            src = nestedDir;
            inherit namespace;
          };
        }
      ];
    }).config.flake;

  nestedNs = evalNested "demo";
  nestedNoNs = evalNested null;

  # What `flake-parts-lib.mkSubmoduleOptions` builds.
  flakeOptions =
    options:
    mkOption {
      type = types.submoduleWith { modules = [ { inherit options; } ]; };
    };

  declared =
    type:
    mkOption {
      inherit type;
      default = { };
      description = "Declared by a sibling module.";
    };

  siblingOutputs = {
    images.sibling = "sibling-image";
    homeConfigurations.sibling = "sibling-home";
    darwinConfigurations.sibling = "sibling-darwin";
    templates.sibling.description = "sibling template";
    darwinModules.sibling.services.openssh.enable = true;
    homeModules.sibling.home.packages = [ "sibling-pkg" ];
  };

  mergedFlake =
    extra:
    (mkFlakePartsEval {
      inherit inputs;
      modules = [
        projectModule
        { flake = siblingOutputs; }
      ]
      ++ extra;
    }).config.flake;

  siblingFlake = mergedFlake [ ];

  declaringFlake = mergedFlake [
    {
      options.flake = flakeOptions {
        images = declared (types.lazyAttrsOf types.raw);
        homeConfigurations = declared (types.lazyAttrsOf types.raw);
        darwinConfigurations = declared (types.lazyAttrsOf types.raw);
        templates = declared (types.lazyAttrsOf types.raw);
        darwinModules = declared (types.lazyAttrsOf types.deferredModule);
        homeModules = declared (types.lazyAttrsOf types.deferredModule);
      };
    }
  ];

  mergedSummary = merged: {
    images = sort builtins.lessThan (attrNames merged.images);
    homeConfigurations = sort builtins.lessThan (attrNames merged.homeConfigurations);
    darwinConfigurations = sort builtins.lessThan (attrNames merged.darwinConfigurations);
    templates = sort builtins.lessThan (attrNames merged.templates);
    darwinModule = (evalNixos [ merged.darwinModules.sibling ]).config.services.openssh.enable;
    darwinCommon = (evalNixos [ merged.darwinModules.common ]).config.demo.shared.marker;
    homeModule = (evalHome [ merged.homeModules.sibling ]).config.home.packages;
    homeGit =
      (evalHome [
        merged.homeModules.git
        { config.demo.programs.git.enable = true; }
      ]).config.home.packages;
  };

  expectedMerged = {
    images = [
      "iso"
      "sibling"
    ];
    homeConfigurations = [
      "alice@macbook"
      "alice@server"
      "root@server"
      "sibling"
    ];
    darwinConfigurations = [
      "macbook"
      "sibling"
    ];
    templates = [
      "rust"
      "sibling"
    ];
    darwinModule = true;
    darwinCommon = true;
    homeModule = [ "sibling-pkg" ];
    homeGit = [ "git-pkg" ];
  };

  hydraSibling =
    as: extra:
    (mkFlakePartsEval {
      inherit inputs;
      modules = [
        projectModule
        {
          purr.hydraJobs = {
            enable = true;
            inherit as;
            systems = [ "x86_64-linux" ];
          };
          flake.${as}.sibling = "sibling-job";
        }
      ]
      ++ extra;
    }).config.flake.${as};

  libSiblingFlake =
    (mkFlakePartsEval {
      inherit inputs;
      modules = [
        projectModule
        {
          options.flake = flakeOptions { lib = declared (types.lazyAttrsOf types.raw); };
          config.flake.lib.extra = "sibling-lib";
        }
      ];
    }).config.flake;

  minimalSiblingFlake =
    (mkFlakePartsEval {
      inherit inputs;
      modules = [
        {
          purr = {
            enable = true;
            src = nestedDir;
          };
          flake.images.sibling = "sibling-image";
        }
      ];
    }).config.flake;
in
mkSuite {
  disabled = {
    "purr.enable = false evaluates safely without purr.src" =
      let
        x86 = disabledEval.config.perSystem "x86_64-linux";
      in
      assertEq
        {
          inherit (disabledEval.config) flake;
          inherit (x86) checks formatter;
        }
        {
          flake = {
            nixosConfigurations = { };
            nixosModules = { };
          };
          checks = { };
          formatter = null;
        };
  };

  flakeOutputs = {
    "exposes systems, homes, images, modules, overlays, templates, and namespaced lib" =
      assertEq
        {
          nixos = attrNames flake.nixosConfigurations;
          darwin = attrNames flake.darwinConfigurations;
          homes = sort builtins.lessThan (attrNames flake.homeConfigurations);
          images = flake.images.iso;
          nixosModules = sort builtins.lessThan (attrNames flake.nixosModules);
          hasOverlay = flake.overlays ? custom;
          hasTemplate = flake.templates ? rust;
          libRoot = flake.lib.demo.rootMarker;
          libAdd = flake.lib.demo.math.add 1 2;
          libUpper = flake.lib.demo.strings.upper.upper "ab";
        }
        {
          nixos = [ "server" ];
          darwin = [ "macbook" ];
          homes = [
            "alice@macbook"
            "alice@server"
            "root@server"
          ];
          images.iso = "iso-drv";
          nixosModules = [
            "base"
            "common"
            "default"
            "inputs-ref"
            "services"
          ];
          hasOverlay = true;
          hasTemplate = true;
          libRoot = "root:demo";
          libAdd = 3;
          libUpper = "AB";
        };

    "system config evaluates with namespace, metadata, defining inputs, and home-manager bridge" =
      let
        server = flake.nixosConfigurations.server;
      in
      assertEq
        {
          hostName = server.config.networking.hostName;
          stateVersion = server.config.system.stateVersion;
          greeting = server.config.demo.base.greeting;
          hasDefiningInputs = server.config.demo.inputsRef.hasDefiningInputs;
          namespace = server.specialArgs.namespace;
          purrName = server.specialArgs.purr.meta.name;
          metaTier = server.specialArgs.purr.meta.tier;
          metaRegion = server.specialArgs.purr.meta.region;
          hmUsers = attrNames server.config.home-manager.users;
          alicePackages = sort builtins.lessThan (evalBridgedHome server "alice").packages;
        }
        {
          hostName = "server";
          stateVersion = "24.11";
          greeting = "HI";
          hasDefiningInputs = true;
          namespace = "demo";
          purrName = "server";
          metaTier = "prod";
          metaRegion = "us-east";
          hmUsers = [
            "alice"
            "root"
          ];
          alicePackages = [
            "alice-pkg"
            "cowsay"
          ];
        };

    "does not clobber _module.args.lib for sibling flake-parts modules" =
      assertEq flake.siblingHasDemoLib false;

    "image-only host is excluded from nixosConfigurations" =
      assertNoAttr "iso" flake.nixosConfigurations;
  };

  siblingMerge = {
    "sibling definitions merge into purr's flake outputs" =
      assertEq (mergedSummary siblingFlake) expectedMerged;

    "sibling declarations with defaults and descriptions merge with purr's type-only options" =
      assertEq (mergedSummary declaringFlake) expectedMerged;

    "sibling definitions merge into flake.hydraJobs and a renamed flake.builds" =
      let
        summary = jobs: {
          inherit (jobs) sibling;
          server = jobs.nixosConfigurations."x86_64-linux".server;
        };
        expected = {
          sibling = "sibling-job";
          server = "toplevel-server";
        };
      in
      assertEq
        {
          hydraJobs = summary (hydraSibling "hydraJobs" [ ]);
          builds = summary (hydraSibling "builds" [ ]);
          declared = summary (
            hydraSibling "hydraJobs" [
              { options.flake = flakeOptions { hydraJobs = declared (types.lazyAttrsOf types.raw); }; }
            ]
          );
        }
        {
          hydraJobs = expected;
          builds = expected;
          declared = expected;
        };

    "a sibling can declare options.flake.lib and extend purr's namespaced lib" =
      assertEq
        {
          inherit (libSiblingFlake.lib) extra;
          rootMarker = libSiblingFlake.lib.demo.rootMarker;
        }
        {
          extra = "sibling-lib";
          rootMarker = "root:demo";
        };

    "an output purr does not emit stays free for a sibling" = assertEq minimalSiblingFlake.images {
      sibling = "sibling-image";
    };
  };

  emptyOmission = {
    "minimal project omits empty flake outputs, perSystem outputs, formatter, and hydraJobs" =
      let
        x86 = minimalEval.config.perSystem "x86_64-linux";
      in
      assertEq
        {
          flakeKeys = sort builtins.lessThan (attrNames minimalEval.config.flake);
          rawPerSystem = minimalEval.config._purr.perSystemOutputs {
            system = "x86_64-linux";
            pkgs = minimalEval.config._purr.project.mkPkgs "x86_64-linux";
          };
          inherit (x86) formatter;
          inherit (minimalHydraEval.config.flake) hydraJobs;
        }
        {
          # The `nixos*` keys are flake-parts' own options. Type-only `flake.*`
          # options are declared just for emitted outputs, so there is no
          # `images`, `homeConfigurations`, `darwinConfigurations`,
          # `templates` or `hydraJobs`.
          flakeKeys = [
            "darwinModules"
            "homeModules"
            "nixosConfigurations"
            "nixosModules"
          ];
          rawPerSystem = { };
          formatter = null;
          hydraJobs = { };
        };
  };

  perSystem = {
    "discovers checks, regular and by-name packages, devShells, formatter, apps, and legacyPackages" =
      let
        x86 = perSystem "x86_64-linux";
      in
      assertEq
        {
          check = x86.checks.lint;
          darwinCheck = (perSystem "aarch64-darwin").checks.lint;
          packages = sort builtins.lessThan (attrNames x86.packages);
          devShell = x86.devShells.dev._type;
          formatterName = x86.formatter.name;
          appProgram = x86.apps.run.program;
          legacy = x86.legacyPackages.old;
        }
        {
          check = "check-x86_64-linux";
          darwinCheck = "check-aarch64-darwin";
          packages = [
            "cowsay"
            "hello"
          ];
          devShell = "mkShell";
          formatterName = "hello";
          appProgram = "hello-pkg-x86_64-linux/bin/hello";
          legacy = "legacy-x86_64-linux";
        };

    "outputsBuilder and sibling perSystem modules receive sharedOverlays via _module.args.pkgs" =
      assertSubset (overlayEval.config.perSystem "x86_64-linux").checks
        {
          extraInBuilder = "extra-base-pkg-x86_64-linux";
          pkgInBuilder = "package";
          byNameInBuilder = true;
          customInBuilder = "package";
          builderOverlayCount = 3;
          extraInPerSystem = "extra-base-pkg-x86_64-linux";
          pkgInPerSystem = "package";
          customInPerSystem = "package";
          perSystemOverlayCount = 3;
        };

    "packagesToPkgs = false keeps extraOverlays while omitting packagesOverlay" =
      assertEq
        {
          hostOverlayCount = length noRegisterFlake.nixosConfigurations.server.config.nixpkgs.overlays;
          defaultHostOverlayCount = length flake.nixosConfigurations.server.config.nixpkgs.overlays;
          checks = {
            inherit ((overlayNoRegisterEval.config.perSystem "x86_64-linux").checks)
              extraInPerSystem
              helloInPerSystem
              perSystemOverlayCount
              ;
          };
        }
        {
          hostOverlayCount = 2;
          defaultHostOverlayCount = 3;
          checks = {
            extraInPerSystem = "extra-base-pkg-x86_64-linux";
            helloInPerSystem = "hello-drv-x86_64-linux";
            perSystemOverlayCount = 2;
          };
        };

    "user _module.args.pkgs overrides purr's mkDefault pkgs in sibling perSystem modules" =
      let
        x86 = userPkgsOverrideEval.config.perSystem "x86_64-linux";
      in
      assertEq
        {
          sibling = x86.checks.fromSibling;
          discovered = x86.checks.lint;
        }
        {
          sibling = "user-pkgs-x86_64-linux";
          discovered = "check-x86_64-linux";
        };
  };

  hydraJobs = {
    "respects config.systems when hydraJobs.systems is null" =
      assertEq
        {
          checkSystems = sort builtins.lessThan (attrNames hydraDefaultFlake.hydraJobs.checks);
          packageSystems = sort builtins.lessThan (attrNames hydraDefaultFlake.hydraJobs.packages);
          buildSystems = sort builtins.lessThan (attrNames hydraDefaultFlake.hydraJobs.build);
          hasDarwinConfigs = hydraDefaultFlake.hydraJobs ? darwinConfigurations;
        }
        {
          checkSystems = [
            "aarch64-linux"
            "x86_64-linux"
          ];
          packageSystems = [
            "aarch64-linux"
            "x86_64-linux"
          ];
          buildSystems = [
            "aarch64-linux"
            "x86_64-linux"
          ];
          hasDarwinConfigs = false;
        };

    "mirrors real perSystem outputs including outputsBuilder and sibling perSystem modules" =
      assertSubset hydraDefaultFlake.hydraJobs
        {
          packages."x86_64-linux" = {
            hello._type = "package";
            fromBuilder = "builder-pkg-x86_64-linux";
          };
          checks."x86_64-linux" = {
            lint = "check-x86_64-linux";
            fromBuilder = "builder-check-x86_64-linux";
            fromOtherModule = "other-check-x86_64-linux";
          };
          devShells."x86_64-linux".dev._type = "mkShell";
          formatter."x86_64-linux".name = "hello";
          legacyPackages."x86_64-linux".old = "legacy-x86_64-linux";
          build."x86_64-linux".hello = "job-x86_64-linux";
          nixosConfigurations."x86_64-linux".server = "toplevel-server";
          homeConfigurations."x86_64-linux"."alice@server" = "activation-alice";
          images.iso.iso = "iso-drv";
        };

    "hydraJobs.systems outside config.systems falls back to perSystem evaluation" =
      assertEq
        {
          checkSystems = sort builtins.lessThan (attrNames hydraExtraSystemFlake.hydraJobs.checks);
          darwinCheck = hydraExtraSystemFlake.hydraJobs.checks."aarch64-darwin".lint;
          darwinHome = hydraExtraSystemFlake.hydraJobs.homeConfigurations."aarch64-darwin"."alice@macbook";
        }
        {
          checkSystems = [
            "aarch64-darwin"
            "x86_64-linux"
          ];
          darwinCheck = "check-aarch64-darwin";
          darwinHome = "activation-macbook";
        };

    "hydraJobs.as renames output and omits hydraJobs" =
      assertEq
        {
          hasBuilds = hydraRenamedFlake ? builds;
          hasHydraJobs = hydraRenamedFlake ? hydraJobs;
          nixos = hydraRenamedFlake.builds.nixosConfigurations."x86_64-linux".server;
          home = hydraRenamedFlake.builds.homeConfigurations."x86_64-linux"."alice@server";
          pkg = hydraRenamedFlake.builds.packages."x86_64-linux".hello._type;
          check = hydraRenamedFlake.builds.checks."x86_64-linux".lint;
          builderCheck = hydraRenamedFlake.builds.checks."x86_64-linux".fromBuilder;
          formatterName = hydraRenamedFlake.builds.formatter."x86_64-linux".name;
          image = hydraRenamedFlake.builds.images.iso.iso;
        }
        {
          hasBuilds = true;
          hasHydraJobs = false;
          nixos = "toplevel-server";
          home = "activation-alice";
          pkg = "package";
          check = "check-x86_64-linux";
          builderCheck = "builder-check-x86_64-linux";
          formatterName = "hello";
          image = "iso-drv";
        };

    "hydraJobs.as throws on reserved flake output names" =
      let
        reserved =
          as:
          (mkFlakePartsEval {
            inherit inputs;
            modules = [
              projectModule
              {
                purr.hydraJobs = {
                  enable = true;
                  inherit as;
                };
              }
            ];
          }).config.flake;
      in
      assertEq
        {
          checks = (assertThrows (reserved "checks")).expr;
          packages = (assertThrows (reserved "packages")).expr;
        }
        {
          checks = true;
          packages = true;
        };
  };

  modules =
    nestedModuleTests {
      inherit nestedNs nestedNoNs;
      baseModule = flake.nixosModules.base;
      disabledModulesFor = purr.moduleKeys;
    }
    // {
      "moduleKeys disables deferred darwin and home modules from their default bundles" =
        let
          darwin = evalNixos [
            flake.darwinModules.default
            { disabledModules = purr.moduleKeys flake.darwinModules.common; }
          ];
          home = evalHome [
            flake.homeModules.default
            { disabledModules = purr.moduleKeys flake.homeModules.git; }
          ];
        in
        assertEq
          {
            darwinCommon = darwin.options ? demo && darwin.options.demo ? shared;
            homeGit = home.options ? demo;
          }
          {
            darwinCommon = false;
            homeGit = false;
          };

      "individual project modules are directly importable" =
        assertEq
          {
            base = (evalNixos [ flake.nixosModules.base ]).config.demo.base.greeting;
            common = (evalNixos [ flake.nixosModules.common ]).config.demo.shared.marker;
            darwinCommon = (evalNixos [ flake.darwinModules.common ]).config.demo.shared.marker;
            homeGit =
              (evalHome [
                flake.homeModules.git
                { config.demo.programs.git.enable = true; }
              ]).config.home.packages;
          }
          {
            base = "HI";
            common = true;
            darwinCommon = true;
            homeGit = [ "git-pkg" ];
          };
    };
}
