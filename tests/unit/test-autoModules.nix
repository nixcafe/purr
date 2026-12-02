{ lib }:
let
  inherit (import ../helpers.nix { inherit lib; })
    assertAttrNames
    assertEq
    assertSubset
    mkSuite
    purr
    ;
  inherit (purr)
    autoFormatter
    autoModules
    autoPackages
    overlayModules
    templateModules
    ;

  fixtures = ../fixtures;
  project = ../integration/project;

  pkgs = {
    system = "x86_64-linux";
    stdenv = "mock-stdenv";
    lib = "pkgs-lib";
    hello = "hello-drv";
  };

  ctx = {
    src = fixtures;
    inherit pkgs;
    purrLib = lib;
    namespace = null;
    inputs = { };
    dir = "packages";
  };
  discovered = discover: args: discover (ctx // args);

  templateCtx = {
    src = fixtures;
    dir = "templates";
    purrLib = lib;
    namespace = null;
    inputs = { };
  };
  overlays =
    dir:
    overlayModules {
      src = fixtures;
      inherit dir;
    };

  regular = [
    "extra-test"
    "hello"
    "plain"
    "spread-test"
  ];

  # The argument-sensitive `hello` package of the integration project.
  helloArgs = {
    src = project;
    dir = "packages";
    namespace = "demo";
    purrLib = lib // {
      demo.strings.upper.upper = lib.toUpper;
    };
  };
in
mkSuite {
  autoModules = {
    "a null dir discovers nothing" = assertEq (discovered autoModules { dir = null; }) { };
    "a missing dir discovers nothing" = assertEq (discovered autoModules { dir = "nonexistent"; }) { };
    "by-name packages are only found with byName" =
      assertEq
        {
          plain = builtins.attrNames (discovered autoModules { });
          byName = builtins.attrNames (discovered autoModules { byName = true; });
        }
        {
          plain = regular;
          byName = lib.sort lib.lessThan (
            regular
            ++ [
              "badshard"
              "cowsay"
            ]
          );
        };
    "non-function modules pass through" = assertEq (discovered autoModules { }).plain { plain = true; };
    "function modules get pkgs spread, with purr's lib on top" =
      assertEq (discovered autoModules { purrLib = "custom-lib"; }).spread-test
        {
          foundStdenv = true;
          libWorks = true;
        };
    "modules get pkgs, system, namespace and lib" =
      assertSubset (discovered autoModules helloArgs).hello
        {
          outPath = "hello-pkg-x86_64-linux";
          namespace = "demo";
          system = "x86_64-linux";
          libHasNs = true;
          upper = "ABC";
        };
    "modules get extraArgs" =
      assertEq (discovered autoModules { extraArgs.myCustom = "extra-value"; }).extra-test.myCustom
        "extra-value";
    "modules get the raw inputs, extraArgs cannot replace them" =
      assertEq
        (discovered autoModules {
          inherit (ctx) src;
          dir = "inputs-probe-packages";
          inputs.rawMarker = "raw";
          extraArgs.inputs.rawMarker = "evil";
        }).inputs-probe
        {
          rawMarker = "raw";
          seesEffectiveOnly = false;
        };
    "modules in other dirs get pkgs too" = assertEq (discovered autoModules {
      src = project;
      dir = "checks";
    }) { lint = "check-x86_64-linux"; };
    "explicit system resolves without touching pkgs.stdenv or pkgs.system" = assertEq (discovered
      autoModules
      {
        dir = "hydraJobs/test";
        system = "x86_64-linux";
        pkgs = {
          stdenv = throw "stdenv must not be forced";
          system = throw "pkgs.system must not be read";
        };
      }
    ) { unit = "tests-pass"; };
    "omitted system falls back to pkgs.stdenv.hostPlatform.system before pkgs.system" = assertEq (
      discovered
        autoModules
        {
          dir = "hydraJobs/test";
          pkgs = {
            stdenv.hostPlatform.system = "x86_64-linux";
            system = throw "pkgs.system must not be read";
          };
        }
    ) { unit = "tests-pass"; };
    "evalPerSystem and packagesOverlay resolve system without reading pkgs.system" =
      let
        proj = purr.evalProject {
          src = fixtures;
          inputs = { };
          dirs = {
            checksDir = "hydraJobs/test";
            packagesDir = "hydraJobs/test";
          };
        };
        overlayResult = proj.packagesOverlay {
          stdenv.hostPlatform.system = "x86_64-linux";
          system = throw "pkgs.system must not be read";
        } { };
        perSystemResult = proj.evalPerSystem {
          system = "x86_64-linux";
          pkgs = {
            stdenv = throw "stdenv must not be forced";
            system = throw "pkgs.system must not be read";
          };
        };
      in
      assertEq
        {
          overlay = overlayResult.unit;
          perSystem = perSystemResult.checks.unit;
        }
        {
          overlay = "tests-pass";
          perSystem = "tests-pass";
        };
  };

  autoPackages = {
    "a null dir discovers nothing" = assertEq (discovered autoPackages { dir = null; }) { };
    "discovers what autoModules discovers" = assertEq (builtins.attrNames (
      discovered autoPackages { byName = true; }
    )) (builtins.attrNames (discovered autoModules { byName = true; }));
    "function packages are overridable" =
      assertEq
        {
          called = ((discovered autoPackages { }).hello.override { }).type;
          byName = ((discovered autoPackages { byName = true; }).cowsay.override { }).type;
        }
        {
          called = "regular";
          byName = "by-name";
        };
    "override re-invokes the package with merged args" =
      assertEq ((discovered autoPackages { }).extra-test.override { myCustom = "overridden"; }).myCustom
        "overridden";
    "non-function packages pass through" = assertEq (discovered autoPackages { }).plain {
      plain = true;
    };
    "packages see each other through the pkgs fixpoint" =
      let
        overlay =
          final: _:
          discovered autoPackages {
            pkgs = final;
            dir = "packagesCross";
          };
        fixed = lib.fix (self: pkgs // overlay self { });
      in
      assertEq
        {
          registered = fixed ? base;
          wrapperSeesBase = fixed.wrapper.wrapped;
        }
        {
          registered = true;
          wrapperSeesBase = "base";
        };
  };

  autoFormatter = {
    "the formatter file is called with pkgs" = assertEq (autoFormatter (
      ctx
      // {
        src = project;
        dir = "formatters";
      }
    )) "hello-drv";
    "a missing formatter dir yields null" = assertEq (autoFormatter (
      ctx // { dir = "nonexistent"; }
    )) null;
    "a null dir yields null" = assertEq (autoFormatter (ctx // { dir = null; })) null;
  };

  overlayModules = {
    "a null dir discovers nothing" = assertEq (overlayModules {
      src = fixtures;
      dir = null;
    }) { };
    "a missing dir discovers nothing" = assertEq (overlays "nonexistent") { };
    "overlays are discovered by name" = assertAttrNames (overlays "overlays") [
      "custom"
      "doubleApplied"
    ];
    "a plain overlay stays a callable overlay" =
      let
        overlay = (overlays "overlays").custom;
      in
      assertEq
        {
          callable = lib.isFunction overlay;
          applied = (overlay { hello = "h"; } { }).custom;
        }
        {
          callable = true;
          applied = "h";
        };
    "a curried overlay is normalized to final: prev: attrs" =
      assertEq ((overlays "overlays").doubleApplied { hello = "double-hello"; } { }).doubleApplied
        "double-hello";
  };

  templateModules = {
    "a null dir discovers nothing" = assertEq (templateModules (templateCtx // { dir = null; })) { };
    "non-function templates pass through, flat and recursive" =
      assertEq
        {
          flat = (templateModules templateCtx).plain;
          recursive = (templateModules (templateCtx // { recursive = true; })).plain;
        }
        {
          flat.plain = true;
          recursive.plain = true;
        };
    "function templates get purr's args and nothing else" =
      let
        result = templateModules {
          src = project;
          dir = "lib";
          purrLib = lib;
          namespace = "ns";
          inputs = { };
        };
      in
      assertEq (result.math.add 1 2) 3;
    "the flat scan only finds top-level templates" = assertEq (builtins.attrNames (templateModules {
      src = project;
      dir = "lib";
      purrLib = lib;
      namespace = "ns";
      inputs = { };
    })) [ "math" ];
    "the recursive scan maps nested directories to their loaded leaves" =
      let
        result = templateModules {
          src = project;
          dir = "lib";
          recursive = true;
          purrLib = lib;
          namespace = "ns";
          inputs = { };
        };
      in
      assertEq
        {
          top = result.math.add 1 2;
          nested = result.strings.upper.upper "abc";
        }
        {
          top = 3;
          nested = "ABC";
        };
    "templates get the raw inputs" =
      assertEq
        (templateModules {
          src = project;
          dir = "templates";
          purrLib = lib;
          namespace = null;
          inputs.nixpkgs = "np";
        }).rust
        {
          description = "rust template via purr";
          path = "np";
        };
  };
}
