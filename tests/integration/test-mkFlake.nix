# End-to-end integration tests for standalone `mkFlake`.
{ lib }:
let
  h = import ./harness.nix { inherit lib; };

  inherit (h)
    assertAttrNames
    assertEq
    assertHasAttr
    assertNoAttr
    assertSubset
    evalBridgedHome
    evalBridgedUser
    evalHome
    evalNixos
    inputs
    mkFlake
    mkSuite
    nestedDir
    nestedModuleTests
    projectDir
    serverMeta
    ;

  inherit (lib) attrNames length sort;

  extraOverlay = _final: prev: {
    extraPkg = "extra-${prev.basePkg}";
  };

  result = mkFlake {
    inherit inputs;
    src = projectDir;
    namespace = "demo";
    bundleModules = true;
    bundleExtraModules = true;
    packagesByName = true;
    nixpkgsConfig.allowUnfree = true;
    hydraJobs = {
      enable = true;
      systems = [ "x86_64-linux" ];
    };
    hosts.server.meta = serverMeta;
    outputsBuilder =
      { system, ... }:
      {
        customPerSystem = "custom-${system}";
      };
  };

  renamed = mkFlake {
    inherit inputs;
    src = projectDir;
    namespace = "demo";
    hosts.server.meta = serverMeta;
    hydraJobs = {
      enable = true;
      as = "builds";
      systems = [ "x86_64-linux" ];
    };
  };

  noRegister = mkFlake {
    inherit inputs;
    src = projectDir;
    namespace = "demo";
    packagesToPkgs = false;
    hosts.server.meta = serverMeta;
  };

  withExtraOverlay = mkFlake {
    inherit inputs;
    src = projectDir;
    namespace = "demo";
    packagesByName = true;
    extraOverlays = [ extraOverlay ];
    hosts.server.meta = serverMeta;
    outputsBuilder =
      { pkgs, ... }:
      {
        overlayCheck = {
          extra = pkgs.extraPkg;
          hello = pkgs.hello._type;
          cowsay = pkgs.cowsay.byName;
          custom = pkgs.custom._type;
          count = length pkgs.overlays;
        };
      };
  };

  withHostsMeta = mkFlake {
    inherit inputs;
    src = projectDir;
    namespace = "demo";
    hosts.server.meta = serverMeta;
    hostsMeta.server = {
      tier = "prod";
      role = "primary";
    };
  };

  minimal = mkFlake {
    inherit inputs;
    src = nestedDir;
    namespace = "demo";
  };

  partialBuilder = mkFlake {
    inherit inputs;
    src = nestedDir;
    systems = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    outputsBuilder =
      { system, ... }:
      lib.optionalAttrs (system == "x86_64-linux") {
        packages.onlyLinux = "only-linux-drv";
      };
  };

  nestedNs = mkFlake {
    inherit inputs;
    src = nestedDir;
    namespace = "demo";
  };

  nestedNoNs = mkFlake {
    inherit inputs;
    src = nestedDir;
    namespace = null;
  };

  nestedBundled = mkFlake {
    inherit inputs;
    src = nestedDir;
    namespace = "demo";
    bundleModules = true;
    extraModules.nixos = [ { options.extra.marker = lib.mkOption { default = 1; }; } ];
  };

  server = result.nixosConfigurations.server;
  macbook = result.darwinConfigurations.macbook;
in
mkSuite {
  outputShape = {
    "full project exposes all populated outputs" = assertAttrNames result [
      "apps"
      "checks"
      "customPerSystem"
      "darwinConfigurations"
      "darwinModules"
      "devShells"
      "formatter"
      "homeConfigurations"
      "homeModules"
      "hydraJobs"
      "images"
      "legacyPackages"
      "lib"
      "nixosConfigurations"
      "nixosModules"
      "overlays"
      "packages"
      "templates"
    ];

    "minimal project omits empty per-system outputs, formatter, images, and configs" =
      assertAttrNames minimal
        [
          "darwinModules"
          "homeModules"
          "nixosModules"
        ];

    "outputsBuilder only pivots systems that produced an output" =
      assertEq
        {
          packageSystems = attrNames (partialBuilder.packages or { });
          onlyLinux = partialBuilder.packages."x86_64-linux".onlyLinux;
          hasFormatter = partialBuilder ? formatter;
          hasImages = partialBuilder ? images;
          hasHomeConfigurations = partialBuilder ? homeConfigurations;
        }
        {
          packageSystems = [ "x86_64-linux" ];
          onlyLinux = "only-linux-drv";
          hasFormatter = false;
          hasImages = false;
          hasHomeConfigurations = false;
        };
  };

  systems = {
    "discovers deployable linux and darwin hosts" =
      assertEq
        {
          nixos = attrNames result.nixosConfigurations;
          darwin = attrNames result.darwinConfigurations;
        }
        {
          nixos = [ "server" ];
          darwin = [ "macbook" ];
        };

    "server specialArgs carries namespace, host, system, lib, and purr metadata" =
      assertSubset server.specialArgs
        {
          namespace = "demo";
          host = "server";
          system = "x86_64-linux";
          purr.meta = {
            name = "server";
            arch = "x86_64";
            format = "linux";
            archFormat = "x86_64-linux";
            isLinux = true;
            isDarwin = false;
            tier = "prod";
            region = "us-east";
            images = [ ];
            deployable = true;
          };
        };

    "server specialArgs exposes namespaced lib" = assertHasAttr "demo" server.specialArgs.lib;

    "server purr.meta.homes lists linked homes" =
      assertEq (sort (a: b: a.user < b.user) server.specialArgs.purr.meta.homes)
        [
          {
            user = "alice";
            host = "server";
          }
          {
            user = "root";
            host = "server";
          }
        ];

    "server purr.systemMetas registers every host including self and image-only hosts" =
      assertEq
        {
          keys = sort builtins.lessThan (attrNames server.specialArgs.purr.systemMetas);
          self = server.specialArgs.purr.systemMetas.server.name;
          macbook = server.specialArgs.purr.systemMetas.macbook.name;
          iso = server.specialArgs.purr.systemMetas.iso.name;
          isoImages = server.specialArgs.purr.systemMetas.iso.images;
        }
        {
          keys = [
            "iso"
            "macbook"
            "server"
          ];
          self = "server";
          macbook = "macbook";
          iso = "iso";
          isoImages = [ "iso" ];
        };

    "darwin specialArgs carries darwin metadata and linux systemMetas" =
      assertSubset macbook.specialArgs.purr
        {
          meta = {
            name = "macbook";
            arch = "aarch64";
            format = "darwin";
            isDarwin = true;
            isLinux = false;
          };
          systemMetas = {
            server.name = "server";
            iso.name = "iso";
          };
        };

    "hostsMeta deep-merges over hosts.<name>.meta" =
      assertSubset withHostsMeta.nixosConfigurations.server.specialArgs.purr.meta
        {
          tier = "prod";
          region = "us-east";
          role = "primary";
        };
  };

  systemEvaluation = {
    "server config evaluates host, bundled, shared, and inputs-ref modules" =
      assertSubset server.config
        {
          networking.hostName = "server";
          system = {
            stateVersion = "24.11";
            build.toplevel = "toplevel-server";
          };
          demo = {
            server.answer = 42;
            base.greeting = "HI";
            shared.marker = true;
            inputsRef.hasDefiningInputs = true;
          };
        };

    "darwin host config evaluates" = assertSubset macbook.config {
      networking.hostName = "macbook";
      system.stateVersion = "24.11";
    };

    "host nixpkgs.config merges on top of purr nixpkgsConfig" = assertEq server.config.nixpkgs.config {
      allowUnfree = true;
      permittedInsecurePackages = [ "host-extra" ];
    };

    "host nixpkgs.overlays merges shared overlays with host overlay" =
      let
        overlays = server.config.nixpkgs.overlays;
      in
      assertEq
        {
          count = length overlays;
          hasServerExtra = builtins.elem "server-extra-overlay" overlays;
          hasFunctions = builtins.any builtins.isFunction overlays;
        }
        {
          count = 3;
          hasServerExtra = true;
          hasFunctions = true;
        };

    "packagesToPkgs = false omits packagesOverlay from host overlays" =
      assertEq (length noRegister.nixosConfigurations.server.config.nixpkgs.overlays) 2;

    "extraOverlays appends to sharedOverlays for systems and per-system pkgs" =
      assertEq
        {
          hostOverlayCount = length withExtraOverlay.nixosConfigurations.server.config.nixpkgs.overlays;
          perSystem = withExtraOverlay.overlayCheck."x86_64-linux";
        }
        {
          hostOverlayCount = 4;
          perSystem = {
            extra = "extra-base-pkg-x86_64-linux";
            hello = "package";
            cowsay = true;
            custom = "package";
            count = 3;
          };
        };
  };

  namespaceBridge = {
    "home-manager.users populated for linked users while users.users skips root" =
      assertEq
        {
          hmUsers = attrNames server.config.home-manager.users;
          sysUsers = attrNames server.config.users.users;
        }
        {
          hmUsers = [
            "alice"
            "root"
          ];
          sysUsers = [ "alice" ];
        };

    "alice evaluates the linked home file together with forwarded homeConfig and user shim" =
      let
        inherit (server.config.home-manager.users.alice) imports;
        bridged = evalBridgedUser server "alice";
      in
      assertEq
        {
          user = bridged._module.args.user;
          importsHomeEntry = builtins.elem (
            projectDir + "/homes/x86_64-linux/alice@server/default.nix"
          ) imports;
          home = {
            inherit (bridged.config.home) username homeDirectory stateVersion;
            packages = sort builtins.lessThan bridged.config.home.packages;
          };
          inherit (bridged.config) activationPackage;
        }
        {
          user = "alice";
          importsHomeEntry = true;
          home = {
            username = "alice";
            homeDirectory = "/home/alice";
            stateVersion = "24.11";
            # "alice-pkg" comes from the home file, "cowsay" from homeConfig.
            packages = [
              "alice-pkg"
              "cowsay"
            ];
          };
          activationPackage = "activation-alice";
        };

    "root evaluates the linked home file and receives no bridge homeConfig" =
      assertEq
        {
          inherit (evalBridgedHome server "root") packages username stateVersion;
        }
        {
          packages = [ ];
          username = "root";
          stateVersion = "24.11";
        };

    "darwin bridged home evaluates the linked home file" =
      let
        bridged = evalBridgedUser macbook "alice";
      in
      assertEq
        {
          user = bridged._module.args.user;
          inherit (bridged.config.home) homeDirectory stateVersion;
          inherit (bridged.config) activationPackage;
        }
        {
          user = "alice";
          homeDirectory = "/Users/alice";
          stateVersion = "24.11";
          activationPackage = "activation-macbook";
        };

    "bridged purr.meta is home-shaped while purr.systemMeta keeps the host meta" =
      let
        inherit (server.config.home-manager.extraSpecialArgs) purr;
      in
      assertEq
        {
          inherit (purr) meta;
          systemMeta = {
            inherit (purr.systemMeta) name tier region;
          };
        }
        {
          meta = {
            host = "server";
            arch = "x86_64";
            archFormat = "x86_64-linux";
            format = "linux";
            system = "x86_64-linux";
            isDarwin = false;
            isLinux = true;
          };
          systemMeta = {
            name = "server";
            tier = "prod";
            region = "us-east";
          };
        };

    "home-manager extraSpecialArgs carries purr metadata and purr.lib without overriding lib" =
      let
        esa = server.config.home-manager.extraSpecialArgs;
      in
      assertEq
        {
          inherit (esa) namespace host;
          purrHost = esa.purr.meta.host;
          noLibOverride = !(esa ? lib);
          hasPurrLib = esa.purr.lib ? demo;
          systemMetaName = esa.purr.systemMeta.name;
        }
        {
          namespace = "demo";
          host = "server";
          purrHost = "server";
          noLibOverride = true;
          hasPurrLib = true;
          systemMetaName = "server";
        };
  };

  homes = {
    "discovers all homes across linux and darwin" = assertAttrNames result.homeConfigurations [
      "alice@macbook"
      "alice@server"
      "root@server"
    ];

    "linux and darwin homes auto-inject username, homeDirectory, and evaluate config" =
      assertEq
        {
          linux = {
            inherit (result.homeConfigurations."alice@server".config.home)
              username
              homeDirectory
              stateVersion
              packages
              ;
          };
          darwinHomeDir = result.homeConfigurations."alice@macbook".config.home.homeDirectory;
          rootHomeDir = result.homeConfigurations."root@server".config.home.homeDirectory;
        }
        {
          linux = {
            username = "alice";
            homeDirectory = "/home/alice";
            stateVersion = "24.11";
            packages = [ "alice-pkg" ];
          };
          darwinHomeDir = "/Users/alice";
          rootHomeDir = "/root";
        };

    "standalone home extraSpecialArgs carries purr metadata, systemMeta back-links, and no purrLib" =
      let
        linuxEsa = result.homeConfigurations."alice@server".extraSpecialArgs;
        darwinEsa = result.homeConfigurations."alice@macbook".extraSpecialArgs;
      in
      assertEq
        {
          inherit (linuxEsa.purr.meta) user host arch;
          inherit (linuxEsa) namespace;
          hasLib = linuxEsa.lib ? demo;
          hasPurrLib = linuxEsa.purr.lib ? demo;
          hasPurrLibArg = linuxEsa ? purrLib;
          linuxSystemMeta = {
            inherit (linuxEsa.purr.systemMeta) name tier deployable;
          };
          darwinSystemMetaName = darwinEsa.purr.systemMeta.name;
          systemMetas = sort builtins.lessThan (attrNames linuxEsa.purr.systemMetas);
        }
        {
          user = "alice";
          host = "server";
          arch = "x86_64";
          namespace = "demo";
          hasLib = true;
          hasPurrLib = true;
          hasPurrLibArg = false;
          linuxSystemMeta = {
            name = "server";
            tier = "prod";
            deployable = true;
          };
          darwinSystemMetaName = "macbook";
          systemMetas = [
            "iso"
            "macbook"
            "server"
          ];
        };
  };

  autoOutputs = {
    "packages discovers regular and by-name packages with namespace and lib" =
      assertEq
        {
          names = sort builtins.lessThan (attrNames result.packages."x86_64-linux");
          hello = {
            inherit (result.packages."x86_64-linux".hello)
              namespace
              system
              libHasNs
              upper
              ;
          };
          cowsay = {
            inherit (result.packages."x86_64-linux".cowsay) byName system;
          };
        }
        {
          names = [
            "cowsay"
            "hello"
          ];
          hello = {
            namespace = "demo";
            system = "x86_64-linux";
            libHasNs = true;
            upper = "ABC";
          };
          cowsay = {
            byName = true;
            system = "x86_64-linux";
          };
        };

    "per-system checks, devShells, apps, formatter, legacyPackages, overlays, and templates" =
      assertEq
        {
          check = result.checks."x86_64-linux".lint;
          devShell = result.devShells."x86_64-linux".dev._type;
          appProgram = result.apps."x86_64-linux".run.program;
          formatterName = result.formatter."x86_64-linux".name;
          legacy = result.legacyPackages."x86_64-linux".old;
          overlay = (result.overlays.custom { hello = "final-hello"; } { }).custom;
          template = result.templates.rust.description;
        }
        {
          check = "check-x86_64-linux";
          devShell = "mkShell";
          appProgram = "hello-pkg-x86_64-linux/bin/hello";
          formatterName = "hello";
          legacy = "legacy-x86_64-linux";
          overlay = "final-hello";
          template = "rust template via purr";
        };

    "packagesToPkgs = false keeps upstream pkgs.hello for apps and formatter" =
      assertEq
        {
          appProgram = noRegister.apps."x86_64-linux".run.program;
          formatter = noRegister.formatter."x86_64-linux";
        }
        {
          appProgram = "hello-drv-x86_64-linux/bin/hello";
          formatter = "hello-drv-x86_64-linux";
        };

    "outputsBuilder pivots custom per-system outputs across all systems" =
      assertEq
        {
          systems = sort builtins.lessThan (attrNames result.customPerSystem);
          x86 = result.customPerSystem."x86_64-linux";
        }
        {
          systems = [
            "aarch64-darwin"
            "aarch64-linux"
            "x86_64-linux"
          ];
          x86 = "custom-x86_64-linux";
        };
  };

  libNamespace = {
    "lib.demo exposes root and nested library functions" =
      assertEq
        {
          rootMarker = result.lib.demo.rootMarker;
          add = result.lib.demo.math.add 2 3;
          upper = result.lib.demo.strings.upper.upper "nix";
        }
        {
          rootMarker = "root:demo";
          add = 5;
          upper = "NIX";
        };
  };

  images = {
    "image-only host is excluded from nixosConfigurations and exposed in images and hydraJobs" =
      assertEq
        {
          inNixosConfigs = result.nixosConfigurations ? iso;
          image = result.images.iso;
          hydraImage = result.hydraJobs.images.iso;
        }
        {
          inNixosConfigs = false;
          image.iso = "iso-drv";
          hydraImage.iso = "iso-drv";
        };
  };

  hydraJobs = {
    "combines directory jobs, mirrored per-system outputs, configs, and images" =
      assertSubset result.hydraJobs
        {
          build."x86_64-linux".hello = "job-x86_64-linux";
          checks."x86_64-linux".lint = "check-x86_64-linux";
          packages."x86_64-linux".hello._type = "package";
          formatter."x86_64-linux".name = "hello";
          nixosConfigurations."x86_64-linux".server = "toplevel-server";
          homeConfigurations."x86_64-linux"."alice@server" = "activation-alice";
          images.iso.iso = "iso-drv";
        };

    "image-only host is excluded from mirrored hydraJobs.nixosConfigurations" =
      assertNoAttr "iso"
        result.hydraJobs.nixosConfigurations."x86_64-linux";

    "hydraJobs.as renames the output and omits hydraJobs" =
      assertEq
        {
          hasBuilds = renamed ? builds;
          hasHydraJobs = renamed ? hydraJobs;
          server = renamed.builds.nixosConfigurations."x86_64-linux".server;
        }
        {
          hasBuilds = true;
          hasHydraJobs = false;
          server = "toplevel-server";
        };
  };

  modules =
    nestedModuleTests {
      inherit nestedNs nestedNoNs;
      baseModule = result.nixosModules.base;
    }
    // {
      "project exposes flat nixos, darwin, and home modules with default bundles" =
        assertEq
          {
            nixos = sort builtins.lessThan (attrNames result.nixosModules);
            darwin = sort builtins.lessThan (attrNames result.darwinModules);
            home = sort builtins.lessThan (attrNames result.homeModules);
            defaultImportCount = length result.nixosModules.default.imports;
            noUnderscoreModule = !(result.nixosModules.base ? _module);
          }
          {
            nixos = [
              "base"
              "common"
              "default"
              "inputs-ref"
              "services"
            ];
            darwin = [
              "common"
              "default"
              "inputs-ref"
            ];
            home = [
              "default"
              "git"
            ];
            defaultImportCount = 4;
            noUnderscoreModule = true;
          };

      "individual project modules are directly importable and evaluate with namespace lib" =
        assertEq
          {
            defaultGreeting = (evalNixos [ result.nixosModules.default ]).config.demo.base.greeting;
            baseGreeting = (evalNixos [ result.nixosModules.base ]).config.demo.base.greeting;
            commonMarker = (evalNixos [ result.nixosModules.common ]).config.demo.shared.marker;
            darwinCommon = (evalNixos [ result.darwinModules.common ]).config.demo.shared.marker;
            openssh =
              (evalNixos [
                result.nixosModules.services
                { config.demo.services.openssh.enable = true; }
              ]).config.services.openssh.enable;
            homeGit =
              (evalHome [
                result.homeModules.git
                { config.demo.programs.git.enable = true; }
              ]).config.home.packages;
          }
          {
            defaultGreeting = "HI";
            baseGreeting = "HI";
            commonMarker = true;
            darwinCommon = true;
            openssh = true;
            homeGit = [ "git-pkg" ];
          };

      "bundleModules with extraModules keeps top-level modules importable and bundles extraModules" =
        let
          direct =
            (evalNixos [
              nestedBundled.nixosModules.common
              nestedBundled.nixosModules.services
              { config.nested.openssh.enable = true; }
            ]).config;
          bundled =
            (evalNixos [
              nestedBundled.nixosModules.default
              { config.nested.openssh.enable = true; }
            ]).config;
        in
        assertEq
          {
            directCommon = direct.nested.common.a;
            directOpenssh = direct.services.openssh.enable;
            bundledOpenssh = bundled.services.openssh.enable;
            bundledExtra = bundled.extra.marker;
          }
          {
            directCommon = true;
            directOpenssh = true;
            bundledOpenssh = true;
            bundledExtra = 1;
          };
    };
}
