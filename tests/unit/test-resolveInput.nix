{ lib }:
let
  h = import ../helpers.nix { inherit lib; };
  inherit (h) assertEq assertThrows mkSuite;
  inherit (h.purr) defaultHomeManager defaultNixDarwin resolveRole;
in
mkSuite {
  resolveRole = {
    "returns the effective input for a present key" = assertEq (resolveRole {
      effectiveInputs = {
        nixpkgs = "np";
        other = "x";
      };
      key = "nixpkgs";
      context = "host 'server'";
    }) "np";

    "resolves an arbitrary key name" = assertEq (resolveRole {
      effectiveInputs.nixpkgs-unstable = "npu";
      key = "nixpkgs-unstable";
      context = "host 'server'";
    }) "npu";

    "throws when key is absent from effectiveInputs" = assertThrows (resolveRole {
      effectiveInputs.nixpkgs = "np";
      key = "nixpkgs-unstable";
      context = "host 'server'";
    });

    "throws when key is not a string" = assertThrows (resolveRole {
      effectiveInputs.nixpkgs = "np";
      key = [ "nixpkgs" ];
      context = "host 'server'";
    });

    "throws when key is null" = assertThrows (resolveRole {
      effectiveInputs.nixpkgs = "np";
      key = null;
      context = "host 'server'";
    });
  };

  defaultHomeManager = {
    "returns home-manager when present" = assertEq (defaultHomeManager {
      home-manager = { };
    }) "home-manager";

    "prefers home-manager over homeManager" = assertEq (defaultHomeManager {
      home-manager = { };
      homeManager = { };
    }) "home-manager";

    "falls back to homeManager" = assertEq (defaultHomeManager { homeManager = { }; }) "homeManager";

    "returns null when neither is present" = assertEq (defaultHomeManager { nixpkgs = { }; }) null;
  };

  defaultNixDarwin = {
    "returns nix-darwin when present" = assertEq (defaultNixDarwin { nix-darwin = { }; }) "nix-darwin";

    "prefers nix-darwin over darwin" = assertEq (defaultNixDarwin {
      nix-darwin = { };
      darwin = { };
    }) "nix-darwin";

    "falls back to darwin" = assertEq (defaultNixDarwin { darwin = { }; }) "darwin";

    "returns null when neither is present" = assertEq (defaultNixDarwin { nixpkgs = { }; }) null;
  };
}
