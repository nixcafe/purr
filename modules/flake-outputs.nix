# System-independent outputs: module sets, overlays, templates, system and
# home configurations, images, and the namespaced lib.
{ config, lib, ... }:
let
  inherit (lib)
    filterAttrs
    mapAttrs
    mkIf
    mkOption
    optional
    types
    ;

  # Type-only declarations (no `default` or `description`) so they merge cleanly
  # with flake-parts modules that declare the same outputs (e.g. home-manager)
  # and allow sibling modules to extend purr's outputs. Only declared for keys
  # purr actually emits so absent outputs (notably `images`) stay omitted.
  # `flake.lib` is intentionally left undeclared so downstream flakes can
  # declare `options.flake.lib` with their own type and default.
  flakeOutputOptionTypes = {
    darwinModules = types.lazyAttrsOf types.deferredModule;
    homeModules = types.lazyAttrsOf types.deferredModule;
    darwinConfigurations = types.lazyAttrsOf types.raw;
    homeConfigurations = types.lazyAttrsOf types.raw;
    images = types.lazyAttrsOf types.raw;
    templates = types.lazyAttrsOf types.raw;
  };
in
{
  _file = ./flake-outputs.nix;

  options.flake = mkOption {
    type = types.submoduleWith {
      modules = optional config.purr.enable {
        options = mapAttrs (_: type: mkOption { inherit type; }) (
          filterAttrs (k: _: config._purr.project.flakeOutputs ? ${k}) flakeOutputOptionTypes
        );
      };
    };
  };

  config = mkIf config.purr.enable {
    flake = config._purr.project.flakeOutputs;
  };
}
