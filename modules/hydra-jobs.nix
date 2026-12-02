# `flake.<purr.hydraJobs.as>`: Hydra jobs from `hydraJobs/`, mirrored
# per-system outputs and system/home configurations, plus `hydraJobs.extra`.
{
  config,
  lib,
  options,
  ...
}:
let
  cfg = config.purr;

  # Per-system outputs that can be mirrored into hydraJobs.
  perSystemNames = [
    "packages"
    "legacyPackages"
    "devShells"
    "checks"
    "apps"
    "formatter"
  ];

  # Flake outputs declared by flake-parts or emitted by purr itself. Using
  # one as `purr.hydraJobs.as` would redeclare or clobber that output.
  reservedFlakeOutputs = [
    "apps"
    "checks"
    "devShells"
    "formatter"
    "legacyPackages"
    "nixosConfigurations"
    "nixosModules"
    "overlays"
    "packages"
    "templates"
    "darwinConfigurations"
    "darwinModules"
    "homeConfigurations"
    "homeModules"
    "images"
    "lib"
  ];

  enabled = cfg.enable && cfg.hydraJobs.enable;
  inherit (cfg.hydraJobs) as;
  asIsReserved = builtins.elem as reservedFlakeOutputs;

  # Forced as soon as `config.flake` is read, so a reserved name fails with
  # this message instead of a cryptic option redeclaration or merge error.
  checkedAs =
    if asIsReserved then
      throw "purr.hydraJobs.as cannot be a reserved flake output name ('${as}'); choose another name such as \"hydraJobs\""
    else
      as;
in
{
  _file = ./hydra-jobs.nix;

  # Type-only declaration (no `default` or `description`) so sibling modules
  # can extend `flake.<purr.hydraJobs.as>` without conflicting with modules
  # that declare the same output.
  options.flake = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = lib.optional (enabled && !asIsReserved) {
        options.${as} = lib.mkOption {
          type = lib.types.lazyAttrsOf lib.types.raw;
        };
      };
    };
  };

  config.flake = lib.mkIf enabled {
    ${checkedAs} =
      let
        inherit (config._purr) project;

        # `null` means every flake system (flake-parts' `systems`, already
        # threaded into the project).
        hydraSystems = if cfg.hydraJobs.systems != null then cfg.hydraJobs.systems else project.systems;

        # One nixpkgs import per hydra system (lazy), used for `hydraJobs/`.
        systemPkgs = lib.genAttrs hydraSystems project.mkPkgs;

        # The complete evaluated perSystem config of a system, including
        # outputs contributed by other flake-parts modules. flake-parts only
        # caches `allSystems` for `config.systems`; other systems are
        # evaluated on demand. Reading perSystem configs never touches
        # `config.flake`, so this cannot recurse into the hydraJobs output.
        # Outside flake-parts (no `allSystems`), fall back to purr's own
        # per-system outputs.
        perSystemOf =
          system:
          if options ? allSystems then
            config.allSystems.${system} or (config.perSystem system)
          else
            config._purr.perSystemOutputs {
              inherit system;
              pkgs = systemPkgs.${system};
            };

        # `{ <name>.<system> = ...; }`; absent and `null` outputs (e.g. no
        # formatter) are dropped.
        perSystemOutputs = lib.genAttrs perSystemNames (
          name:
          lib.filterAttrs (_: v: v != null) (
            lib.genAttrs hydraSystems (system: (perSystemOf system).${name} or null)
          )
        );
      in
      project.evalHydraJobs {
        inherit hydraSystems perSystemOutputs systemPkgs;
      };
  };
}
