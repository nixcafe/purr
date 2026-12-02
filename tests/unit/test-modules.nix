{ lib }:
let
  h = import ../helpers.nix { inherit lib; };
  inherit (h)
    assertAttrNames
    assertEq
    assertNoAttr
    assertTrue
    mkSuite
    ;
  inherit (h.purr)
    collectModules
    discoverHomes
    discoverModules
    discoverScopedDirs
    discoverSystems
    findModules
    findModulesByName
    findModulesFlat
    findModulesLib
    loadModules
    validateByName
    ;

  fixtures = ../fixtures;
  modulesDir = fixtures + "/modules";
  mkModules = fs: import ../../lib/modules.nix { inherit fs lib; };
in
mkSuite {
  findModules = {
    "maps each immediate subdir to its default.nix path list" =
      assertEq (findModules modulesDir "nixos")
        {
          common = [ (modulesDir + "/nixos/common/default.nix") ];
          my-service = [ (modulesDir + "/nixos/my-service/default.nix") ];
        };

    "aggregates nested default.nix files under their top-level subdir" =
      assertEq (findModules fixtures "hydraJobs")
        {
          build = [
            (fixtures + "/hydraJobs/build/goodbye/default.nix")
            (fixtures + "/hydraJobs/build/hello/default.nix")
          ];
          nope = [ (fixtures + "/hydraJobs/nope/nulljob/default.nix") ];
          test = [ (fixtures + "/hydraJobs/test/unit/default.nix") ];
        };

    "preserves pre-order and omits subdirs without any default.nix" =
      let
        mock = mkModules {
          listSubdirs = _: [
            "empty"
            "net"
          ];
          getDefaultNixFiles =
            dir:
            if lib.hasSuffix "/empty" (toString dir) then
              [ ]
            else
              [
                {
                  path = /proj/modules/nixos/net/default.nix;
                  relPath = /proj/modules/nixos/net;
                }
                {
                  path = /proj/modules/nixos/net/vpn/default.nix;
                  relPath = /proj/modules/nixos/net/vpn;
                }
              ];
        };
      in
      assertEq (mock.findModules /proj/modules "nixos") {
        net = [
          /proj/modules/nixos/net/default.nix
          /proj/modules/nixos/net/vpn/default.nix
        ];
      };

    "ignores non-default.nix regular files" = assertEq (findModules fixtures "templates") {
      plain = [ (fixtures + "/templates/plain/default.nix") ];
    };

    "returns {} for missing type dir" = assertEq (findModules modulesDir "nonexistent") { };
  };

  discoverModules = {
    "merges modules across moduleTypes in order" =
      assertEq
        (discoverModules modulesDir {
          nixos = [
            "nixos"
            "shared"
          ];
        })
        {
          nixos = {
            common = [
              (modulesDir + "/nixos/common/default.nix")
              (modulesDir + "/shared/common/default.nix")
            ];
            my-service = [ (modulesDir + "/nixos/my-service/default.nix") ];
          };
        };

    "reversing moduleTypes reverses overlapping path order" =
      assertEq
        (discoverModules modulesDir {
          nixos = [
            "shared"
            "nixos"
          ];
        }).nixos.common
        [
          (modulesDir + "/shared/common/default.nix")
          (modulesDir + "/nixos/common/default.nix")
        ];

    "deduplicates paths when a subdir is listed more than once" =
      assertEq
        (discoverModules modulesDir {
          nixos = [
            "nixos"
            "nixos"
          ];
        }).nixos."my-service"
        [ (modulesDir + "/nixos/my-service/default.nix") ];

    "discovers multiple output kinds in one call" =
      assertEq
        (discoverModules modulesDir {
          nixos = [ "nixos" ];
          home = [ "home" ];
        })
        {
          nixos = {
            common = [ (modulesDir + "/nixos/common/default.nix") ];
            my-service = [ (modulesDir + "/nixos/my-service/default.nix") ];
          };
          home.desktop = [ (modulesDir + "/home/desktop/default.nix") ];
        };

    "returns {} for a missing type dir" =
      assertEq (discoverModules modulesDir { nixos = [ "nonexistent" ]; }).nixos
        { };

    "returns {} for empty moduleTypes" = assertEq (discoverModules modulesDir { }) { };
  };

  findModulesLib = {
    "discovers nested lib submodules" = assertEq (findModulesLib fixtures "lib") {
      helpers = fixtures + "/lib/helpers/default.nix";
      utils = fixtures + "/lib/utils/default.nix";
    };

    "excludes the root default.nix" = assertNoAttr "" (findModulesLib fixtures "lib");

    "recursively merges sibling nested lib dirs" =
      let
        mock = mkModules {
          listSubdirs = _: [ ];
          getDefaultNixFiles = _: [
            {
              path = /proj/lib/default.nix;
              relPath = /proj/lib;
            }
            {
              path = /proj/lib/strings/lower/default.nix;
              relPath = /proj/lib/strings/lower;
            }
            {
              path = /proj/lib/strings/upper/default.nix;
              relPath = /proj/lib/strings/upper;
            }
          ];
        };
      in
      assertEq (mock.findModulesLib /proj "lib") {
        strings = {
          lower = /proj/lib/strings/lower/default.nix;
          upper = /proj/lib/strings/upper/default.nix;
        };
      };

    "preserves sibling nested dirs on real fixture tree" =
      assertAttrNames (findModulesLib fixtures "hydraJobs").build
        [
          "goodbye"
          "hello"
        ];

    "returns {} for missing dir" = assertEq (findModulesLib (fixtures + "/nonexistent") "") { };
  };

  findModulesFlat = {
    "maps immediate subdirs with default.nix to their path" =
      assertEq (findModulesFlat modulesDir "nixos")
        {
          common = modulesDir + "/nixos/common/default.nix";
          my-service = modulesDir + "/nixos/my-service/default.nix";
        };

    "skips subdirs without an immediate default.nix" =
      assertEq (findModulesFlat fixtures "hydraJobs")
        { };

    "returns {} for missing dir" = assertEq (findModulesFlat modulesDir "nonexistent") { };
  };

  findModulesByName = {
    "discovers shard/name/package.nix entries and skips dirs without package.nix" =
      assertEq (findModulesByName fixtures "packages")
        {
          badshard = fixtures + "/packages/by-name/xx/badshard/package.nix";
          cowsay = fixtures + "/packages/by-name/co/cowsay/package.nix";
        };

    "returns {} when type dir has no by-name subdir" =
      assertEq (findModulesByName fixtures "modules")
        { };

    "returns {} when type dir does not exist" = assertEq (findModulesByName fixtures "nonexistent") { };
  };

  validateByName = {
    "reports shard mismatch and missing package.nix while ignoring valid entries" =
      let
        errors = validateByName fixtures "packages";
      in
      assertEq
        (map (e: {
          inherit (e) name shard;
          kind =
            if builtins.match ".*shard mismatch.*" e.error != null then
              "shard"
            else if builtins.match ".*missing package.nix.*" e.error != null then
              "missing"
            else
              "other";
        }) errors)
        [
          {
            name = "nopkg";
            shard = "no";
            kind = "missing";
          }
          {
            name = "badshard";
            shard = "xx";
            kind = "shard";
          }
        ];

    "returns [] when type dir has no by-name subdir" = assertEq (validateByName fixtures "modules") [ ];

    "returns [] when type dir does not exist" = assertEq (validateByName fixtures "nonexistent") [ ];
  };

  discoverScopedDirs = {
    "maps scope and name to default.nix paths" = assertEq (discoverScopedDirs fixtures "systems") {
      aarch64-darwin.macbook = fixtures + "/systems/aarch64-darwin/macbook/default.nix";
      x86_64-linux.myhost = fixtures + "/systems/x86_64-linux/myhost/default.nix";
    };

    "returns empty attrsets for scopes whose subdirs lack default.nix" =
      assertEq (discoverScopedDirs (fixtures + "/packages") "by-name")
        {
          co = { };
          no = { };
          xx = { };
        };

    "returns {} for missing dir" = assertEq (discoverScopedDirs fixtures "nonexistent") { };
  };

  discoverSystems = {
    "groups hosts by arch-format" = assertEq (discoverSystems fixtures "systems") {
      aarch64-darwin.macbook = fixtures + "/systems/aarch64-darwin/macbook/default.nix";
      x86_64-linux.myhost = fixtures + "/systems/x86_64-linux/myhost/default.nix";
    };

    "returns {} for missing dir" = assertEq (discoverSystems (fixtures + "/nonexistent") "systems") { };
  };

  discoverHomes = {
    "groups user@host entries by arch-format" = assertEq (discoverHomes fixtures "homes") {
      aarch64-darwin."alice@macbook" = fixtures + "/homes/aarch64-darwin/alice@macbook/default.nix";
      x86_64-linux."alice@myhost" = fixtures + "/homes/x86_64-linux/alice@myhost/default.nix";
    };

    "returns {} for missing dir" = assertEq (discoverHomes (fixtures + "/nonexistent") "homes") { };
  };

  loadModules = {
    "recursively finds all .nix files, files before subdirs" =
      assertEq (loadModules (fixtures + "/lib"))
        [
          (fixtures + "/lib/default.nix")
          (fixtures + "/lib/helpers/default.nix")
          (fixtures + "/lib/utils/default.nix")
        ];

    "includes non-default.nix files and ignores non-.nix files" =
      assertEq (loadModules (fixtures + "/packages/by-name"))
        [
          (fixtures + "/packages/by-name/co/cowsay/package.nix")
          (fixtures + "/packages/by-name/xx/badshard/package.nix")
        ];

    "finds every .nix file in nested module tree" =
      let
        files = loadModules modulesDir;
      in
      assertTrue (
        builtins.length files == 4 && builtins.all (p: lib.hasSuffix ".nix" (toString p)) files
      );
  };

  collectModules = {
    "flattens flat and deeply nested attrsets" = assertEq (builtins.length (collectModules {
      a = {
        imports = [ ];
      };
      b.c.d = {
        config.x = 1;
      };
    })) 2;

    "treats paths, functions, and functors as leaves" = assertEq (builtins.length (collectModules {
      p = ./default.nix;
      f = x: x;
      functor = {
        __functor = _: x: x;
        nested.ignored = 1;
      };
    })) 3;

    "treats attrsets with any module marker as leaves without descending" =
      let
        keyed = {
          key = "k";
          nested = {
            a = 1;
            b = 2;
          };
        };
      in
      assertEq
        (collectModules {
          a = {
            _class = "nixos";
          };
          b = {
            _file = "/b.nix";
          };
          c = {
            config.x = 1;
          };
          d = {
            disabledModules = [ "x" ];
          };
          e = {
            imports = [ ];
          };
          f = keyed;
          g = {
            options.x = { };
          };
        })
        [
          { _class = "nixos"; }
          { _file = "/b.nix"; }
          { config.x = 1; }
          { disabledModules = [ "x" ]; }
          { imports = [ ]; }
          keyed
          { options.x = { }; }
        ];

    "skips empty attrsets and empty nested attrsets" = assertEq (collectModules {
      empty = { };
      deep.empty = { };
      real = {
        imports = [ ];
      };
    }) [ { imports = [ ]; } ];

    "returns [] for empty input" = assertEq (collectModules { }) [ ];
  };
}
