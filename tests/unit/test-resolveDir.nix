{ lib }:
let
  h = import ../helpers.nix { inherit lib; };
  inherit (h) assertEq assertSubset mkSuite;
  inherit (h.purr) resolveDir resolveDirs;

  fixtures = ../fixtures;

  allNull = {
    appsDir = null;
    checksDir = null;
    formatterDir = null;
    homesDir = null;
    hydraJobsDir = null;
    legacyPackagesDir = null;
    libDir = null;
    overlaysDir = null;
    packagesDir = null;
    shellsDir = null;
    systemsDir = null;
    templatesDir = null;
  };

  expectedAutoDetected = {
    appsDir = null;
    checksDir = null;
    formatterDir = null;
    homesDir = "homes";
    hydraJobsDir = "hydraJobs";
    legacyPackagesDir = null;
    libDir = "lib";
    overlaysDir = "overlays";
    packagesDir = "packages";
    shellsDir = null;
    systemsDir = "systems";
    templatesDir = "templates";
  };
in
mkSuite {
  resolveDir = {
    "returns explicit dir without checking candidates" = assertEq (resolveDir fixtures "custom" [
      "systems"
    ]) "custom";

    "picks the first existing candidate" = assertEq (resolveDir fixtures null [
      "systems"
      "homes"
    ]) "systems";

    "falls back to a later candidate when earlier ones do not exist" = assertEq (resolveDir fixtures
      null
      [
        "missing"
        "homes"
      ]
    ) "homes";

    "returns null when no candidate exists" = assertEq (resolveDir fixtures null [
      "missing"
      "also-missing"
    ]) null;

    "returns null for empty candidate list" = assertEq (resolveDir fixtures null [ ]) null;
  };

  resolveDirs = {
    "auto-detects all conventional dirs when cfg values are null" =
      assertEq (resolveDirs fixtures allNull) expectedAutoDetected;

    "treats missing cfg keys as null" = assertEq (resolveDirs fixtures { }) expectedAutoDetected;

    "applies explicit overrides from partial cfg while auto-detecting the rest" =
      assertSubset
        (resolveDirs fixtures {
          systemsDir = "hosts";
          checksDir = "my-checks";
        })
        {
          systemsDir = "hosts";
          checksDir = "my-checks";
          homesDir = "homes";
          appsDir = null;
        };
  };
}
