{ lib }:
let
  h = import ../helpers.nix { inherit lib; };
  inherit (h) assertEq assertTrue mkSuite;
  inherit (h.purr) getDefaultNixFiles listSubdirs;

  fixtures = ../fixtures;
  rel = p: lib.removePrefix (toString fixtures + "/") (toString p);
  relPaths = files: map (f: rel f.relPath) files;
in
mkSuite {
  listSubdirs = {
    "returns sorted immediate subdirectories" = assertEq (listSubdirs (fixtures + "/modules")) [
      "home"
      "nixos"
      "shared"
    ];

    "ignores regular files" = assertEq (listSubdirs (fixtures + "/lib")) [
      "helpers"
      "utils"
    ];

    "returns [] for missing directory" = assertEq (listSubdirs (fixtures + "/nonexistent")) [ ];
  };

  getDefaultNixFiles = {
    "visits root default.nix before sorted subdirectories (pre-order)" =
      assertEq (relPaths (getDefaultNixFiles (fixtures + "/lib")))
        [
          "lib"
          "lib/helpers"
          "lib/utils"
        ];

    "scans nested directories in sorted pre-order" =
      assertEq (relPaths (getDefaultNixFiles (fixtures + "/modules")))
        [
          "modules/home/desktop"
          "modules/nixos/common"
          "modules/nixos/my-service"
          "modules/shared/common"
        ];

    "ignores non-default.nix files" =
      assertEq (relPaths (getDefaultNixFiles (fixtures + "/templates")))
        [
          "templates/plain"
        ];

    "skips directories without default.nix" =
      assertEq (relPaths (getDefaultNixFiles (fixtures + "/systems")))
        [
          "systems/aarch64-darwin/macbook"
          "systems/x86_64-linux/myhost"
        ];

    "returns [] when no nested directory has default.nix" = assertEq (getDefaultNixFiles (
      fixtures + "/packages/by-name"
    )) [ ];

    "each entry pairs relPath with relPath/default.nix" = assertTrue (
      builtins.all (
        f: builtins.isPath f.path && builtins.isPath f.relPath && f.path == f.relPath + "/default.nix"
      ) (getDefaultNixFiles (fixtures + "/lib"))
    );

    "returns [] for missing directory" = assertEq (getDefaultNixFiles (fixtures + "/nonexistent")) [ ];
  };
}
