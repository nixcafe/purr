# Shared project evaluation core.
#
# The standalone `mkFlake` and the flake-parts module both go through
# `evalProject`; they only differ in how they map the result onto flake
# outputs and in who owns the per-system iteration. Everything in the result
# is lazy: no system, home or nixpkgs is evaluated until its attribute is
# forced.
{
  lib,
  systems,
  resolveDir,
  modules,
  namespacedModules,
  purrLib,
  autoModules,
  meta,
  configs,
  hydraJobs,
  purrArgs,
}:
let
  inherit (lib)
    filterAttrs
    foldl'
    isDerivation
    mapAttrs
    optional
    optionalAttrs
    recursiveUpdateUntil
    removeAttrs
    ;

  inherit (systems) defaultSystems eachSystem;
  inherit (resolveDir) resolveDirs;
  inherit (purrLib) buildImportedPurrLib buildMergedLib;
  inherit (namespacedModules) buildModuleExports;
  inherit (meta) imagesFromConfigs;
  inherit (configs) buildHomeConfigs buildSystemConfigs;
  inherit (hydraJobs) buildHydraJobs;

  nonEmpty = filterAttrs (_: v: v != { });

  # Deep-merge `custom` over `auto`; derivations and non-attrset leaves are
  # replaced whole, never merged attribute by attribute.
  mergeOutputs = recursiveUpdateUntil (
    _: l: r:
    !(builtins.isAttrs l && builtins.isAttrs r) || isDerivation l || isDerivation r
  );

  /**
    Evaluate a purr project.

    # Arguments

    - `src`: project root.
    - `inputs`: raw flake inputs. Modules always receive these.
    - `inputsFor`: `null` (identity), a function `{ inputs } -> inputs'`, or a
      plain attrset. Produces the effective inputs purr builds with.
    - `systems`: systems the default `systemPkgs` of `evalHydraJobs` covers.
    - `outputsBuilder`: `args -> AttrSet` of extra per-system outputs,
      deep-merged over the discovered ones by `evalPerSystemOutputs`.
    - `hostsMeta`: `{ <host> = <meta>; }`, deep-merged over each `meta.nix`.
    - `moduleTypes`: output kind -> sub-directories of `dirs.modulesDir`.
    - `dirs`: `<output>Dir` overrides (`null` = auto-detect) plus
      `modulesDir` (default `"modules"`). `hydraJobsDir` falls back to
      `hydraJobs.dir`.
    - `byName`: per-output by-name discovery flags: `packages`,
      `legacyPackages`, `shells`, `checks`, `apps` (all default `false`).
    - `hydraJobs`: `{ enable ? false; as ? "hydraJobs"; systems ? null;
      include ? null; extra ? { }; dir ? null; }`. `include = null`
      auto-detects mirrored outputs.
  */
  evalProject =
    {
      src,
      inputs,
      inputsFor ? null,
      namespace ? null,
      systems ? defaultSystems,
      nixpkgsConfig ? { },
      extraArgs ? { },
      outputsBuilder ? (_: { }),
      extraModules ? { },
      extraOverlays ? [ ],
      packagesToPkgs ? true,
      bundleModules ? false,
      bundleExtraModules ? true,
      autoInject ? true,
      flattenLib ? false,
      hostsMeta ? { },
      moduleTypes ? {
        nixos = [
          "nixos"
          "shared"
        ];
        darwin = [
          "darwin"
          "shared"
        ];
        home = [ "home" ];
      },
      dirs ? { },
      byName ? { },
      templatesRecursive ? false,
      hydraJobs ? { },
    }:
    let
      # Only changes what purr builds pkgs/configs/lib from; modules still get
      # the raw `inputs`. `lib.isFunction`, not `builtins.isFunction`: the
      # flake-parts option type turns functions into `__functor` attrsets.
      effectiveInputs =
        if inputsFor == null then
          inputs
        else if lib.isFunction inputsFor then
          inputsFor { inherit inputs; }
        else
          inputsFor;

      resolvedDirs =
        resolveDirs src (
          dirs
          // {
            hydraJobsDir =
              if (dirs.hydraJobsDir or null) != null then dirs.hydraJobsDir else hydraJobs.dir or null;
          }
        )
        // {
          modulesDir = dirs.modulesDir or "modules";
        };

      importedPurrLib = buildImportedPurrLib {
        inherit
          flattenLib
          inputs
          namespace
          src
          ;
        inherit (resolvedDirs) libDir;
      };

      mergedLib = buildMergedLib {
        inherit
          effectiveInputs
          importedPurrLib
          lib
          namespace
          ;
      };

      # Base argument set for every purr-invoked module (`outputsBuilder`,
      # discovered files, ...). Call sites add `pkgs` / `system`.
      moduleArgs = purrArgs {
        inherit extraArgs inputs namespace;
        lib = mergedLib;
      };

      # `extraModulesWithLocal` already omits `extraModules` when they are
      # bundled into `default`.
      moduleExports = buildModuleExports {
        discovered = modules.discoverModules (src + "/${resolvedDirs.modulesDir}") moduleTypes;
        inherit
          bundleExtraModules
          bundleModules
          extraModules
          importedPurrLib
          inputs
          namespace
          ;
      };

      exportedModules = moduleExports.modules;
      inherit (moduleExports) extraModulesWithLocal;

      overlays = autoModules.overlayModules {
        inherit src;
        dir = resolvedDirs.overlaysDir;
      };

      callCtx =
        {
          pkgs,
          system ? null,
        }:
        {
          inherit
            extraArgs
            inputs
            namespace
            pkgs
            src
            system
            ;
          purrLib = mergedLib;
        };

      # Discovered packages, registered into `pkgs` on the `final` fixpoint so
      # one-way dependencies between them resolve lazily (mutual cycles recurse
      # like in any nixpkgs overlay).
      packagesOverlay =
        final: _:
        autoModules.autoPackages (
          callCtx { pkgs = final; }
          // {
            dir = resolvedDirs.packagesDir;
            byName = byName.packages or false;
          }
        );

      sharedOverlays =
        builtins.attrValues overlays
        ++ extraOverlays
        ++ optional (packagesToPkgs && resolvedDirs.packagesDir != null) packagesOverlay;

      mkPkgs =
        system:
        import
          (effectiveInputs.nixpkgs
            or (throw "purr: the effective inputs (the inputsFor result) have no `nixpkgs`; cannot import pkgs for '${system}'")
          )
          {
            inherit system;
            config = nixpkgsConfig;
            overlays = sharedOverlays;
          };

      templates = autoModules.templateModules {
        inherit
          extraArgs
          inputs
          namespace
          src
          ;
        dir = resolvedDirs.templatesDir;
        recursive = templatesRecursive;
        purrLib = mergedLib;
      };

      discoverIn = discover: dir: if dir != null then discover src dir else { };
      discoveredSystems = discoverIn modules.discoverSystems resolvedDirs.systemsDir;
      discoveredHomes = discoverIn modules.discoverHomes resolvedDirs.homesDir;

      # Shared by systems and homes so host meta (including reserved-key
      # warnings) is evaluated once per host.
      systemRegistry = meta.buildSystemRegistry {
        inherit
          discoveredHomes
          discoveredSystems
          effectiveInputs
          extraArgs
          hostsMeta
          inputs
          namespace
          ;
        lib = mergedLib;
      };

      configArgs = {
        inherit
          autoInject
          discoveredHomes
          discoveredSystems
          effectiveInputs
          extraArgs
          hostsMeta
          importedPurrLib
          inputs
          namespace
          nixpkgsConfig
          sharedOverlays
          systemRegistry
          ;
        extraModules = extraModulesWithLocal;
        lib = mergedLib;
      };

      systemConfigs = if discoveredSystems != { } then buildSystemConfigs configArgs else { };
      homeConfigs = if discoveredHomes != { } then buildHomeConfigs configArgs else { };

      # `<user>@<host>` -> `<arch>-<format>`, so hydraJobs groups homes by
      # system without forcing `cfg.pkgs.system`.
      homeSystems = foldl' (
        acc: archFormat: acc // mapAttrs (_: _: archFormat) discoveredHomes.${archFormat}
      ) { } (builtins.attrNames discoveredHomes);

      hydraJobsConfig = {
        enable = hydraJobs.enable or false;
        as = hydraJobs.as or "hydraJobs";
        systems = hydraJobs.systems or null;
        include = hydraJobs.include or null;
        extra = hydraJobs.extra or { };
      };

      # Filtered by `hydraJobs.systems` (`null` = all). Only forces a host
      # config when a leaf is accessed.
      images = imagesFromConfigs (systemConfigs.imageRecipes or { }) hydraJobsConfig.systems;

      flakeOutputs = foldl' (acc: x: acc // x) { } [
        (nonEmpty {
          nixosModules = exportedModules.nixos or { };
          darwinModules = exportedModules.darwin or { };
          homeModules = exportedModules.home or { };
          inherit images overlays templates;
          homeConfigurations = homeConfigs;
        })
        # `nixosConfigurations` / `darwinConfigurations`, each present only
        # when it has at least one deployable host.
        (removeAttrs systemConfigs [
          "configSystems"
          "imageRecipes"
        ])
        (optionalAttrs (importedPurrLib != null) {
          lib = if namespace != null then { ${namespace} = importedPurrLib; } else importedPurrLib;
        })
      ];

      formatterFile =
        if resolvedDirs.formatterDir != null then
          src + "/${resolvedDirs.formatterDir}/default.nix"
        else
          null;
      hasFormatter = formatterFile != null && builtins.pathExists formatterFile;

      # Raw per-system outputs: every attrset is always present (possibly
      # empty) and `formatter` is a derivation or `null`.
      evalPerSystem =
        {
          system,
          pkgs ? mkPkgs system,
        }:
        let
          ctx = callCtx { inherit pkgs system; };
          discover =
            dir: flag:
            autoModules.autoModules (
              ctx
              // {
                inherit dir;
                byName = byName.${flag} or false;
              }
            );
        in
        {
          packages = (if packagesToPkgs then autoModules.autoPackages else autoModules.autoModules) (
            ctx
            // {
              dir = resolvedDirs.packagesDir;
              byName = byName.packages or false;
            }
          );
          legacyPackages = discover resolvedDirs.legacyPackagesDir "legacyPackages";
          devShells = discover resolvedDirs.shellsDir "shells";
          checks = discover resolvedDirs.checksDir "checks";
          apps = discover resolvedDirs.appsDir "apps";
          formatter = autoModules.autoFormatter (ctx // { dir = resolvedDirs.formatterDir; });
        };

      # Flake-ready per-system outputs with `outputsBuilder` merged on top.
      # Empty attrsets are omitted, and `formatter` is present only when the
      # formatter file exists (decided from the filesystem, so presence never
      # forces `pkgs`).
      evalPerSystemOutputs =
        {
          system,
          pkgs ? mkPkgs system,
        }:
        let
          raw = evalPerSystem { inherit system pkgs; };
        in
        mergeOutputs (
          nonEmpty (removeAttrs raw [ "formatter" ])
          // optionalAttrs hasFormatter { inherit (raw) formatter; }
        ) (outputsBuilder (moduleArgs // { inherit system pkgs; }));

      # `perSystemOutputs` is `{ <name>.<system> = ...; }` to mirror;
      # `systemPkgs` (`{ <system> = pkgs; }`) evaluates `hydraJobsDir` jobs.
      evalHydraJobs =
        {
          hydraSystems ? hydraJobsConfig.systems,
          perSystemOutputs ? { },
          systemPkgs ? eachSystem systems mkPkgs,
        }:
        buildHydraJobs {
          inherit
            extraArgs
            homeConfigs
            homeSystems
            hydraSystems
            inputs
            namespace
            perSystemOutputs
            src
            systemConfigs
            systemPkgs
            ;
          inherit (resolvedDirs) hydraJobsDir;
          hydraJobsInclude = hydraJobsConfig.include;
          hydraJobsExtra = hydraJobsConfig.extra;
          purrLib = mergedLib;
        };
    in
    {
      # Settings echoed back for front-ends.
      inherit
        hydraJobsConfig
        inputs
        namespace
        src
        systems
        ;

      # Post-`inputsFor` inputs (internal; modules get raw `inputs`).
      inherit effectiveInputs;

      # Resolved `<output>Dir` attrset (`null` = absent) plus `modulesDir`.
      dirs = resolvedDirs;

      # The project's own `lib/` (or `null`) and nixpkgs lib merged with it.
      inherit importedPurrLib mergedLib;

      # `purrArgs` with purr's keys bound; add `pkgs` / `system` per call.
      inherit moduleArgs;

      # `{ nixos; darwin; home; ... }` exported module sets, and the module
      # lists hosts/homes import (`extraModules` + local `default`).
      inherit exportedModules extraModulesWithLocal;

      # Discovered overlays, the full overlay list used for every `pkgs`
      # (overlays ++ extraOverlays ++ packages overlay), and that overlay.
      inherit overlays packagesOverlay sharedOverlays;

      # `system -> pkgs` from the effective `nixpkgs` with `sharedOverlays`.
      inherit mkPkgs;

      inherit templates;

      # Discovery results and built configurations.
      inherit
        discoveredHomes
        discoveredSystems
        homeConfigs
        homeSystems
        systemConfigs
        ;

      # `{ <host>.<format> = drv; }`, empty hosts omitted.
      inherit images;

      # nixosModules, darwinModules, homeModules, overlays, templates,
      # nixosConfigurations, darwinConfigurations, homeConfigurations,
      # images, lib; empty ones omitted.
      inherit flakeOutputs;

      # `{ system, pkgs ? mkPkgs system }` -> `{ packages, legacyPackages,
      # devShells, checks, apps, formatter }` (raw), or the pruned
      # flake-ready set with `outputsBuilder` merged in.
      inherit evalPerSystem evalPerSystemOutputs;

      # `{ hydraSystems?, perSystemOutputs?, systemPkgs? } -> AttrSet`.
      inherit evalHydraJobs;
    };
in
evalProject
