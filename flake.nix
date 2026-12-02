{
  description = "A Nix flake framework based on project layout and modules";

  inputs = {
    nixpkgs-lib.url = "github:nix-community/nixpkgs.lib";
  };

  outputs =
    inputs:
    let
      lib = import ./lib.nix {
        inherit (inputs.nixpkgs-lib) lib;
      };

      # The dev flake (pre-commit hooks, tests) keeps its own lock file;
      # flake-compat resolves its inputs and it is re-evaluated with the
      # repository root as its source.
      flake-compat = import ./vendor/flake-compat { src = ./dev; };
      devFlake = import ./dev/flake.nix;
      dev = devFlake.outputs {
        nixpkgs = flake-compat.outputs.inputs.nixpkgs;
        git-hooks = flake-compat.outputs.inputs.git-hooks;
        root = ./.;
      };
    in
    {
      inherit lib;
      flakeModules = {
        default = ./modules;
      };
      templates = {
        default = {
          path = ./template/default;
          description = ''
            A minimal flake using purr standalone (mkFlake).
          '';
        };
        flake-parts = {
          path = ./template/flake-parts;
          description = ''
            A minimal flake using purr with flake-parts.
          '';
        };
      };
      devShells = dev.devShells or { };
      checks = dev.checks or { };
    };
}
