{ lib }:
let
  inherit (import ../helpers.nix { inherit lib; })
    assertAttrNames
    assertEq
    mkSuite
    purr
    ;
  inherit (purr)
    buildHydraJobs
    configOutputs
    filterSystems
    hydraJobsFromDir
    mirrorOutputs
    ;

  fixtures = ../fixtures;

  systemPkgs =
    lib.genAttrs
      [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ]
      (system: {
        inherit system;
      });

  fromDir =
    args:
    hydraJobsFromDir (
      {
        src = fixtures;
        dir = "hydraJobs";
        systems = null;
        inherit systemPkgs;
        purrLib = lib;
        namespace = null;
        inputs = { };
      }
      // args
    );

  build =
    args:
    buildHydraJobs (
      {
        src = fixtures;
        inherit systemPkgs;
        perSystemOutputs = { };
        systemConfigs = { };
        purrLib = lib;
        namespace = null;
        inputs = { };
      }
      // args
    );

  nixos = host: {
    config.system.build.toplevel = "toplevel-${host}";
  };
  darwinCfg = host: { system = "darwin-${host}"; };
  homeCfg = user: { activationPackage = "activation-${user}"; };

  # Evaluating `pkgs` of these configs fails: grouping must not read it.
  noPkgs = cfg: cfg // { pkgs = throw "pkgs must not be forced"; };

  systemConfigs = {
    nixosConfigurations = {
      host1 = nixos "host1";
      host2 = nixos "host2";
    };
    darwinConfigurations.mac1 = darwinCfg "mac1";
    configSystems = {
      nixosConfigurations = {
        host1 = "x86_64-linux";
        host2 = "aarch64-linux";
      };
      darwinConfigurations.mac1 = "aarch64-darwin";
    };
  };
  homeConfigs = {
    "alice@host1" = homeCfg "alice";
    "bob@host2" = homeCfg "bob";
  };
  homeSystems = {
    "alice@host1" = "x86_64-linux";
    "bob@host2" = "aarch64-linux";
  };

  recipe = system: {
    inherit system;
    images = [ "iso" ];
    cfg.config.system.build.images.iso = "iso-${system}";
  };
in
mkSuite {
  filterSystems = {
    "null keeps everything" =
      assertEq
        (filterSystems {
          x86_64-linux = 1;
          aarch64-linux = 2;
        } null)
        {
          x86_64-linux = 1;
          aarch64-linux = 2;
        };
    "keeps only the listed systems" = assertEq (filterSystems {
      x86_64-linux = 1;
      aarch64-linux = 2;
      aarch64-darwin = 3;
    } [ "aarch64-linux" ]) { aarch64-linux = 2; };
    "no match yields nothing" = assertEq (filterSystems { x86_64-linux = 1; } [ "aarch64-linux" ]) { };
  };

  mirrorOutputs =
    let
      outputs = {
        checks = {
          x86_64-linux.lint = "pass";
          aarch64-linux.lint = "pass-arm";
        };
        packages.x86_64-linux = { };
      };
    in
    {
      "mirrors the named outputs" = assertEq (mirrorOutputs {
        checks.x86_64-linux.lint = "pass";
      } [ "checks" ] null) { checks.x86_64-linux.lint = "pass"; };
      "restricts them to the given systems" = assertEq (mirrorOutputs outputs
        [ "checks" ]
        [ "x86_64-linux" ]
      ) { checks.x86_64-linux.lint = "pass"; };
      "drops a mirror that becomes empty after filtering" = assertEq (mirrorOutputs outputs
        [ "checks" ]
        [ "aarch64-darwin" ]
      ) { };
      "drops systems and outputs with nothing in them" = assertEq (mirrorOutputs outputs
        [
          "packages"
          "checks"
        ]
        [ "x86_64-linux" ]
      ) { checks.x86_64-linux.lint = "pass"; };
      "names without an output are skipped" = assertAttrNames (mirrorOutputs outputs [
        "checks"
        "devShells"
      ] null) [ "checks" ];
      "no names yields nothing" = assertEq (mirrorOutputs outputs [ ] null) { };
    };

  configOutputs =
    let
      configs =
        args:
        configOutputs (
          {
            inherit systemConfigs homeConfigs homeSystems;
            names = [
              "nixosConfigurations"
              "darwinConfigurations"
              "homeConfigurations"
            ];
          }
          // args
        );
    in
    {
      "groups every kind by system into its job" = assertEq (configs { }) {
        nixosConfigurations = {
          x86_64-linux.host1 = "toplevel-host1";
          aarch64-linux.host2 = "toplevel-host2";
        };
        darwinConfigurations.aarch64-darwin.mac1 = "darwin-mac1";
        homeConfigurations = {
          x86_64-linux."alice@host1" = "activation-alice";
          aarch64-linux."bob@host2" = "activation-bob";
        };
      };
      "only the listed names are emitted" =
        assertAttrNames
          (configs {
            names = [
              "nixosConfigurations"
              "homeConfigurations"
            ];
          })
          [
            "homeConfigurations"
            "nixosConfigurations"
          ];
      "restricts every kind to the given systems" = assertEq (configs { systems = [ "x86_64-linux" ]; }) {
        nixosConfigurations.x86_64-linux.host1 = "toplevel-host1";
        homeConfigurations.x86_64-linux."alice@host1" = "activation-alice";
      };
      "a kind without a config in the systems is omitted" = assertAttrNames (configs {
        systems = [ "aarch64-darwin" ];
      }) [ "darwinConfigurations" ];
      "grouping never reads cfg.pkgs" =
        assertEq
          (configs {
            systemConfigs = systemConfigs // {
              nixosConfigurations.host1 = noPkgs (nixos "host1");
            };
            homeConfigs."alice@host1" = noPkgs (homeCfg "alice");
            homeSystems."alice@host1" = "x86_64-linux";
            systems = [ "x86_64-linux" ];
          })
          {
            nixosConfigurations.x86_64-linux.host1 = "toplevel-host1";
            homeConfigurations.x86_64-linux."alice@host1" = "activation-alice";
          };
      "unknown names are skipped" = assertEq (configs { names = [ "nonexistent" ]; }) { };
      "no configs yields nothing" = assertEq (configs {
        systemConfigs = { };
        homeConfigs = { };
      }) { };
    };

  hydraJobsFromDir = {
    "evaluates each job for every system" =
      let
        result = fromDir { };
      in
      assertEq
        {
          systems = builtins.attrNames result.build;
          hello = result.build.x86_64-linux.hello;
          goodbye = result.build.aarch64-darwin.goodbye;
        }
        {
          systems = [
            "aarch64-darwin"
            "aarch64-linux"
            "x86_64-linux"
          ];
          hello = "hello-x86_64-linux";
          goodbye = "goodbye-aarch64-darwin";
        };
    "null jobs are skipped, and so are the systems and groups left empty" =
      assertEq (fromDir { }).test
        { x86_64-linux.unit = "tests-pass"; };
    "a group of only null jobs is omitted" = assertAttrNames (fromDir { }) [
      "build"
      "test"
    ];
    "jobs that throw are skipped" =
      assertEq
        (fromDir {
          systemPkgs = {
            x86_64-linux = {
              system = "x86_64-linux";
            };
            aarch64-linux = throw "no pkgs";
          };
        }).build
        {
          x86_64-linux = {
            hello = "hello-x86_64-linux";
            goodbye = "goodbye-x86_64-linux";
          };
        };
    "system argument does not read deprecated pkgs.system or force pkgs" =
      assertEq
        {
          noDeprecated =
            (fromDir {
              systemPkgs.x86_64-linux.system = throw "pkgs.system must not be read";
            }).build.x86_64-linux.hello;
          lazyPkgs =
            (fromDir {
              systemPkgs = {
                x86_64-linux = throw "pkgs must not be forced";
                aarch64-linux = throw "pkgs must not be forced";
              };
            }).test;
        }
        {
          noDeprecated = "hello-x86_64-linux";
          lazyPkgs.x86_64-linux.unit = "tests-pass";
        };
    "systems restrict the evaluation" = assertEq (builtins.attrNames
      (fromDir {
        systems = [ "x86_64-linux" ];
      }).build
    ) [ "x86_64-linux" ];
    "systems without pkgs are ignored" = assertEq (builtins.attrNames
      (fromDir {
        systems = [
          "x86_64-linux"
          "riscv64-linux"
        ];
      }).build
    ) [ "x86_64-linux" ];
    "a null dir yields nothing" = assertEq (fromDir { dir = null; }) { };
    "a missing dir yields nothing" = assertEq (fromDir { dir = "nonexistent"; }) { };
  };

  buildHydraJobs = {
    "combines dir jobs, mirrors, configs, images and extra" =
      let
        result = build {
          hydraJobsDir = "hydraJobs";
          hydraSystems = [ "x86_64-linux" ];
          hydraJobsInclude = [
            "checks"
            "nixosConfigurations"
          ];
          hydraJobsExtra.extraTop.x86_64-linux.custom = "extra";
          perSystemOutputs.checks.x86_64-linux.lint = "check-pass";
          systemConfigs = systemConfigs // {
            imageRecipes.iso = recipe "x86_64-linux";
          };
        };
      in
      assertEq result {
        build.x86_64-linux = {
          hello = "hello-x86_64-linux";
          goodbye = "goodbye-x86_64-linux";
        };
        test.x86_64-linux.unit = "tests-pass";
        checks.x86_64-linux.lint = "check-pass";
        nixosConfigurations.x86_64-linux.host1 = "toplevel-host1";
        images.iso.iso = "iso-x86_64-linux";
        extraTop.x86_64-linux.custom = "extra";
      };
    "include = null mirrors every non-empty output and config kind" =
      assertEq
        (build {
          perSystemOutputs = {
            checks.x86_64-linux.lint = "check-pass";
            packages.x86_64-linux.pkg = "pkg-pass";
            devShells.x86_64-linux = { };
            formatter.x86_64-linux = "fmt";
          };
          inherit systemConfigs homeConfigs homeSystems;
        })
        {
          checks.x86_64-linux.lint = "check-pass";
          packages.x86_64-linux.pkg = "pkg-pass";
          formatter.x86_64-linux = "fmt";
          nixosConfigurations = {
            x86_64-linux.host1 = "toplevel-host1";
            aarch64-linux.host2 = "toplevel-host2";
          };
          darwinConfigurations.aarch64-darwin.mac1 = "darwin-mac1";
          homeConfigurations = {
            x86_64-linux."alice@host1" = "activation-alice";
            aarch64-linux."bob@host2" = "activation-bob";
          };
        };
    "an explicit include overrides auto-detection" = assertAttrNames (build {
      hydraJobsInclude = [ "checks" ];
      perSystemOutputs = {
        checks.x86_64-linux.lint = "check-pass";
        packages.x86_64-linux.pkg = "pkg-pass";
      };
      inherit systemConfigs;
    }) [ "checks" ];
    "hydraSystems restricts every part, images by their recipe system" =
      assertEq
        (build {
          hydraSystems = [ "x86_64-linux" ];
          perSystemOutputs.checks = {
            x86_64-linux.lint = "x86";
            aarch64-linux.lint = "arm";
          };
          systemConfigs = systemConfigs // {
            imageRecipes = {
              x86 = recipe "x86_64-linux";
              arm = recipe "aarch64-linux";
            };
          };
        })
        {
          checks.x86_64-linux.lint = "x86";
          nixosConfigurations.x86_64-linux.host1 = "toplevel-host1";
          images.x86.iso = "iso-x86_64-linux";
        };
    "hydraJobsExtra wins over mirrored outputs and merges with them" =
      assertEq
        (build {
          perSystemOutputs.checks.x86_64-linux = {
            lint = "mirrored";
            fmt = "mirrored";
          };
          hydraJobsExtra.checks.x86_64-linux = {
            lint = "extra";
            other = "extra";
          };
        }).checks
        {
          x86_64-linux = {
            lint = "extra";
            fmt = "mirrored";
            other = "extra";
          };
        };
    "nothing in yields an empty job set" = assertEq (build { }) { };
  };
}
