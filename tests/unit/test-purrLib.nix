{ lib }:
let
  h = import ../helpers.nix { inherit lib; };
  inherit (h)
    assertEq
    assertHasAttr
    assertNoAttr
    assertSubset
    mkSuite
    ;
  inherit (h.purr) buildImportedPurrLib buildMergedLib mergePurrLib;

  fixtures = ../fixtures;
in
mkSuite {
  buildImportedPurrLib = {
    "returns null when libDir is null" = assertEq (buildImportedPurrLib {
      src = fixtures;
      libDir = null;
      namespace = "demo";
      inputs = { };
      flattenLib = false;
    }) null;

    "builds nested lib from directory layout" =
      assertEq
        (buildImportedPurrLib {
          src = fixtures;
          libDir = "lib";
          namespace = "demo";
          inputs = { };
          flattenLib = false;
        })
        {
          helpers.helperUtil = "helper";
          utils.utilFunc = "util";
        };

    "flattenLib merges sub-module leaves into root" =
      assertEq
        (buildImportedPurrLib {
          src = fixtures;
          libDir = "lib";
          namespace = "demo";
          inputs = { };
          flattenLib = true;
        })
        {
          helperUtil = "helper";
          utilFunc = "util";
        };

    "supports plain attrset modules and root default.nix in nested layout" =
      assertEq
        (buildImportedPurrLib {
          src = fixtures;
          libDir = "plain-lib";
          namespace = "demo";
          inputs = { };
          flattenLib = false;
        })
        {
          rootKey = "root";
          data.theme = "dark";
          fn.helper = "works";
        };

    "supports plain attrset modules and root default.nix in flat layout" =
      assertEq
        (buildImportedPurrLib {
          src = fixtures;
          libDir = "plain-lib";
          namespace = "demo";
          inputs = { };
          flattenLib = true;
        })
        {
          rootKey = "root";
          theme = "dark";
          helper = "works";
        };

    "passes inputs, namespace, and lazy self-referencing lib.<namespace> to function modules" =
      let
        # Inject two synthetic lib files via builtins.toFile to verify fixpoint self-reference.
        baseFile = builtins.toFile "base.nix" ''
          { inputs, namespace, ... }: {
            tag = "''${namespace}:''${inputs.marker}";
          }
        '';
        derivedFile = builtins.toFile "derived.nix" ''
          { lib, namespace, ... }: {
            echo = "from-''${lib.''${namespace}.base.tag}";
          }
        '';
        purrLib = import ../../lib/purrLib.nix {
          inherit lib;
          modules.findModulesLib = _: _: {
            base = baseFile;
            derived = derivedFile;
          };
          namespacedModules = import ../../lib/namespacedModules.nix;
        };
      in
      assertEq
        (purrLib.buildImportedPurrLib {
          src = fixtures + "/nonexistent";
          libDir = "lib";
          namespace = "demo";
          inputs.marker = "in1";
          flattenLib = false;
        })
        {
          base.tag = "demo:in1";
          derived.echo = "from-demo:in1";
        };
  };

  mergePurrLib = {
    "returns baseLib untouched when importedPurrLib is null" =
      let
        merged = mergePurrLib lib null "ns";
      in
      assertEq
        {
          hasNs = merged ? ns;
          hasStdlib = merged ? attrNames && merged ? lists;
        }
        {
          hasNs = false;
          hasStdlib = true;
        };

    "injects importedPurrLib under namespace while preserving stdlib" =
      let
        merged = mergePurrLib lib { greet = "hello"; } "demo";
      in
      assertEq
        {
          greet = merged.demo.greet;
          hasStdlib = merged ? attrNames;
        }
        {
          greet = "hello";
          hasStdlib = true;
        };

    "merges directly into baseLib when namespace is null" =
      let
        merged = mergePurrLib lib { greet = "hello"; } null;
      in
      assertEq
        {
          inherit (merged) greet;
          hasStdlib = merged ? attrNames;
        }
        {
          greet = "hello";
          hasStdlib = true;
        };

    "uses lib.extend so downstream extend preserves namespace" =
      let
        merged = mergePurrLib lib { greet = "hello"; } "demo";
        extended = merged.extend (_: _: { extra = "added"; });
      in
      assertEq
        {
          greet = extended.demo.greet or null;
          inherit (extended) extra;
          hasStdlib = extended ? attrNames;
        }
        {
          greet = "hello";
          extra = "added";
          hasStdlib = true;
        };

    "falls back to // when baseLib has no extend (namespaced)" =
      assertEq (mergePurrLib { base = 1; } { greet = "hello"; } "demo")
        {
          base = 1;
          demo.greet = "hello";
        };

    "falls back to // when baseLib has no extend (unnamespaced)" =
      assertEq (mergePurrLib { base = 1; } { greet = "hello"; } null)
        {
          base = 1;
          greet = "hello";
        };
  };

  buildMergedLib = {
    "prefers effectiveInputs.nixpkgs.lib when present" =
      let
        customBase = lib.extend (_: _: { marker = "from-effective"; });
        merged = buildMergedLib {
          effectiveInputs.nixpkgs.lib = customBase;
          inherit lib;
          importedPurrLib.helper = "ok";
          namespace = "demo";
        };
      in
      assertSubset merged {
        marker = "from-effective";
        demo.helper = "ok";
      };

    "falls back to provided lib when effectiveInputs has no nixpkgs" =
      let
        merged = buildMergedLib {
          effectiveInputs = { };
          inherit lib;
          importedPurrLib.helper = "ok";
          namespace = "demo";
        };
      in
      assertEq
        {
          helper = merged.demo.helper;
          hasStdlib = merged ? attrNames;
        }
        {
          helper = "ok";
          hasStdlib = true;
        };

    "handles null importedPurrLib" =
      let
        merged = buildMergedLib {
          effectiveInputs = { };
          inherit lib;
          importedPurrLib = null;
          namespace = "demo";
        };
      in
      assertNoAttr "demo" merged;

    "preserves stdlib when importedPurrLib is null" = assertHasAttr "attrNames" (buildMergedLib {
      effectiveInputs = { };
      inherit lib;
      importedPurrLib = null;
      namespace = "demo";
    });
  };
}
