{ lib }:
let
  h = import ../helpers.nix { inherit lib; };
  inherit (h) assertEq mkSuite;
  inherit (h.purr) defaultSystems eachDefaultSystem eachSystem;
in
mkSuite {
  defaultSystems = {
    "contains the three supported systems" = assertEq defaultSystems [
      "x86_64-linux"
      "aarch64-linux"
      "aarch64-darwin"
    ];
  };

  eachSystem = {
    "maps a single system" = assertEq (eachSystem [ "x86_64-linux" ] (s: "sys:${s}")) {
      x86_64-linux = "sys:x86_64-linux";
    };

    "maps multiple systems passing each name to f" =
      assertEq
        (eachSystem [
          "x86_64-linux"
          "aarch64-darwin"
          "aarch64-linux"
        ] (s: "got:${s}"))
        {
          x86_64-linux = "got:x86_64-linux";
          aarch64-darwin = "got:aarch64-darwin";
          aarch64-linux = "got:aarch64-linux";
        };

    "returns {} for empty list" = assertEq (eachSystem [ ] lib.id) { };
  };

  eachDefaultSystem = {
    "applies f to every default system" = assertEq (eachDefaultSystem (_: "ok")) {
      x86_64-linux = "ok";
      aarch64-linux = "ok";
      aarch64-darwin = "ok";
    };

    "matches eachSystem defaultSystems" = assertEq (eachDefaultSystem lib.id) (
      eachSystem defaultSystems lib.id
    );
  };
}
