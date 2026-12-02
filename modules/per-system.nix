# Per-system outputs (discovered outputs plus `purr.outputsBuilder`).
#
# purr builds them with `project.mkPkgs system`: the effective `nixpkgs` with
# `purr.nixpkgsConfig` and every shared overlay, the same instance hydraJobs
# and `mkFlake` use. That `pkgs` is also handed to other perSystem modules at
# `mkDefault` priority, so it replaces flake-parts' plain
# `inputs'.nixpkgs.legacyPackages` but users can still set
# `perSystem._module.args.pkgs`. Without an effective `nixpkgs`, purr uses
# whatever `pkgs` the perSystem module system provides.
{ config, lib, ... }:
let
  cfg = config.purr;
in
{
  _file = ./per-system.nix;

  config = lib.mkIf cfg.enable {
    perSystem =
      {
        system,
        # Supplied by the module system (`_module.args.pkgs`); the default
        # only applies when this module is called as a plain function.
        pkgs ? null,
        ...
      }:
      let
        inherit (config._purr) project;

        hasNixpkgs = project.effectiveInputs ? nixpkgs;

        # Decided from the project, never from the `pkgs` argument, so neither
        # the output key set nor `_module.args.pkgs` depends on
        # `_module.args.pkgs` (no infinite recursion).
        purrPkgs = if hasNixpkgs then project.mkPkgs system else pkgs;
      in
      {
        _file = ./per-system.nix;

        config =
          config._purr.perSystemOutputs {
            inherit system;
            pkgs = purrPkgs;
          }
          // {
            _module.args.pkgs = lib.mkIf hasNixpkgs (lib.mkDefault purrPkgs);
          };
      };
  };
}
