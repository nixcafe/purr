# Hydra job set construction, shared by `mkFlake` and the flake-parts module.
{
  lib,
  purrArgs,
  imagesFromConfigs,
}:
let
  inherit (lib)
    elem
    filterAttrs
    foldl'
    foldlAttrs
    optional
    optionalAttrs
    recursiveUpdate
    ;

  # Per-system output names mirrored by default.
  perSystemNames = [
    "checks"
    "packages"
    "devShells"
    "legacyPackages"
    "formatter"
  ];

  /**
    Keep only the given `systems` of a per-system attrset
    (`{ <system> = ...; }`). `null` keeps everything.
  */
  filterSystems =
    attrset: systems:
    if systems == null then attrset else filterAttrs (system: _: elem system systems) attrset;

  /**
    Mirror the per-system `outputs.<name>` for each of `names`, restricted to
    `systems` (`null` = all). Systems whose output is empty (e.g.
    `{ x86_64-linux = { }; }` from a system with no packages) are dropped, as
    are names with no remaining systems, so empty groups are never emitted.
  */
  mirrorOutputs =
    outputs: names: systems:
    foldl' (
      acc: name:
      let
        nonEmpty = filterAttrs (_: v: v != { }) (
          if outputs ? ${name} then filterSystems outputs.${name} systems else { }
        );
      in
      acc // optionalAttrs (nonEmpty != { }) { ${name} = nonEmpty; }
    ) { } names;

  # Turn `configs` (`{ <name> = cfg; }`) into `{ <system> = { <name> = toJob cfg; }; }`.
  #
  # The system per config is metadata known when the configs were built
  # (`buildSystemConfigs.configSystems` / the `homeSystems` map), so grouping is
  # a plain string lookup in `systemOf`. Reading it from `cfg.*` would force
  # nixpkgs/stdenv evaluation just to obtain a string we already have.
  # Configs whose system is not in `systems` (`null` = all) are skipped.
  groupBySystem =
    {
      configs,
      systemOf,
      systems,
      toJob,
    }:
    foldlAttrs (
      acc: name: cfg:
      let
        system = systemOf.${name};
      in
      if systems == null || elem system systems then
        acc
        // {
          ${system} = (acc.${system} or { }) // {
            ${name} = toJob cfg;
          };
        }
      else
        acc
    ) { } configs;

  /**
    Mirror NixOS / nix-darwin / Home Manager configurations into
    `<name>.<system>.<config>`, where the job is the toplevel / system /
    activation package. Only the kinds listed in `names` are emitted, and only
    when they contain at least one config for `systems` (`null` = all).

    `systemConfigs` is `buildSystemConfigs` output (`nixosConfigurations`,
    `darwinConfigurations`, `configSystems`); `homeSystems` maps each home
    config name to its system.
  */
  configOutputs =
    {
      systemConfigs,
      homeConfigs ? { },
      names,
      systems ? null,
      homeSystems ? { },
    }:
    let
      configSystems = systemConfigs.configSystems or { };

      kinds = {
        nixosConfigurations = {
          configs = systemConfigs.nixosConfigurations or { };
          systemOf = configSystems.nixosConfigurations or { };
          toJob = cfg: cfg.config.system.build.toplevel;
        };
        darwinConfigurations = {
          configs = systemConfigs.darwinConfigurations or { };
          systemOf = configSystems.darwinConfigurations or { };
          toJob = cfg: cfg.system;
        };
        homeConfigurations = {
          configs = homeConfigs;
          systemOf = homeSystems;
          toJob = cfg: cfg.activationPackage;
        };
      };
    in
    foldl' (
      acc: name:
      let
        grouped = groupBySystem (kinds.${name} // { inherit systems; });
      in
      if kinds ? ${name} && grouped != { } then acc // { ${name} = grouped; } else acc
    ) { } names;

  /**
    Evaluate `<src>/<dir>/<group>/<job>/default.nix` for each system into
    `<group>.<system>.<job>`. Each job is called with purr's args plus `pkgs`
    and `system`; jobs that throw or evaluate to `null` are skipped, as are
    empty systems and groups. `systems = null` means every system in
    `systemPkgs`; systems missing from `systemPkgs` are ignored.
  */
  hydraJobsFromDir =
    {
      src,
      dir,
      systems ? null,
      systemPkgs,
      purrLib,
      namespace,
      inputs,
      extraArgs ? { },
    }:
    let
      baseDir = src + "/${dir}";

      sysList =
        if systems == null then
          builtins.attrNames systemPkgs
        else
          builtins.filter (s: systemPkgs ? ${s}) systems;

      scanSystem =
        groupPath: jobNames: system:
        let
          pkgs = systemPkgs.${system};
          args =
            purrArgs {
              inherit extraArgs inputs namespace;
              lib = purrLib;
            }
            // {
              inherit pkgs;
              inherit (pkgs) system;
            };
        in
        foldl' (
          acc: jobName:
          let
            result = builtins.tryEval (import (groupPath + "/${jobName}/default.nix") args);
          in
          if result.success && result.value != null then acc // { ${jobName} = result.value; } else acc
        ) { } jobNames;

      scanGroup =
        groupName:
        let
          groupPath = baseDir + "/${groupName}";
          entries = builtins.readDir groupPath;
          jobNames = builtins.filter (
            n: entries.${n} == "directory" && builtins.pathExists (groupPath + "/${n}/default.nix")
          ) (builtins.attrNames entries);

          bySystem = foldl' (
            acc: system:
            let
              jobs = scanSystem groupPath jobNames system;
            in
            acc // optionalAttrs (jobs != { }) { ${system} = jobs; }
          ) { } sysList;
        in
        optionalAttrs (bySystem != { }) { ${groupName} = bySystem; };

      groupNames = builtins.attrNames (
        filterAttrs (_: type: type == "directory") (builtins.readDir baseDir)
      );
    in
    optionalAttrs (dir != null && builtins.pathExists baseDir) (
      foldl' (acc: group: acc // scanGroup group) { } groupNames
    );

  /**
    Build the whole hydraJobs output, merging (later wins, recursively):
    jobs from `hydraJobsDir`, mirrored per-system outputs, mirrored
    configurations, `images`, and `hydraJobsExtra`.

    - `hydraJobsInclude = null` auto-detects: every non-empty per-system output
      among `checks packages devShells legacyPackages formatter` in
      `perSystemOutputs` plus each non-empty configuration kind.
    - `hydraSystems = null` means all systems.
    - `perSystemOutputs` is `{ <name>.<system> = ...; }`; pass the real
      per-system outputs for mirroring (`{ }` disables mirroring).
    - `systemPkgs` is `{ <system> = pkgs; }`, used to evaluate `hydraJobsDir`.
    - `purrLib` is the lib handed to hydra job files.
  */
  buildHydraJobs =
    {
      src,
      hydraJobsDir ? null,
      hydraSystems ? null,
      hydraJobsInclude ? null,
      hydraJobsExtra ? { },
      systemPkgs,
      perSystemOutputs,
      systemConfigs,
      homeConfigs ? { },
      homeSystems ? { },
      purrLib,
      namespace,
      inputs,
      extraArgs ? { },
    }:
    let
      autoDetectNames =
        builtins.filter (name: perSystemOutputs.${name} or { } != { }) perSystemNames
        ++ optional (systemConfigs.nixosConfigurations or { } != { }) "nixosConfigurations"
        ++ optional (systemConfigs.darwinConfigurations or { } != { }) "darwinConfigurations"
        ++ optional (homeConfigs != { }) "homeConfigurations";

      include = if hydraJobsInclude == null then autoDetectNames else hydraJobsInclude;

      images = imagesFromConfigs (systemConfigs.imageRecipes or { }) hydraSystems;
    in
    foldl' recursiveUpdate { } [
      (hydraJobsFromDir {
        inherit
          src
          systemPkgs
          purrLib
          namespace
          inputs
          extraArgs
          ;
        dir = hydraJobsDir;
        systems = hydraSystems;
      })
      (mirrorOutputs perSystemOutputs include hydraSystems)
      (configOutputs {
        inherit systemConfigs homeConfigs homeSystems;
        names = include;
        systems = hydraSystems;
      })
      (optionalAttrs (images != { }) { inherit images; })
      hydraJobsExtra
    ];
in
{
  inherit
    buildHydraJobs
    configOutputs
    filterSystems
    hydraJobsFromDir
    mirrorOutputs
    ;
}
