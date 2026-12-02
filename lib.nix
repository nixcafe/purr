# purr's public API. Files under `lib/` are implementation details; this file
# wires their dependencies and re-exports them as `inputs.purr.lib.<name>`.
{ lib }:
let
  args = import ./lib/args.nix;
  fs = import ./lib/fs.nix;
  namespacedModules = import ./lib/namespacedModules.nix;
  resolveInput = import ./lib/resolveInput.nix;
  systems = import ./lib/systems.nix;

  meta = import ./lib/meta.nix { inherit lib resolveInput; };
  resolveDir = import ./lib/resolveDir.nix { inherit lib; };
  modules = import ./lib/modules.nix { inherit fs lib; };

  purrLib = import ./lib/purrLib.nix { inherit lib modules namespacedModules; };

  autoModules = import ./lib/autoModules.nix {
    inherit lib modules;
    inherit (args) purrArgs;
  };

  configs = import ./lib/configs.nix {
    inherit lib meta resolveInput;
    inherit (args) purrArgs;
    inherit (purrLib) mergePurrLib;
  };

  hydraJobs = import ./lib/hydraJobs.nix {
    inherit lib;
    inherit (args) purrArgs;
    inherit (meta) imagesFromConfigs;
  };

  evalProject = import ./lib/evalProject.nix {
    inherit
      autoModules
      configs
      hydraJobs
      lib
      meta
      modules
      namespacedModules
      purrLib
      resolveDir
      systems
      ;
    inherit (args) purrArgs;
  };

  mkFlake = import ./lib/mkFlake.nix { inherit evalProject lib systems; };
in
{
  inherit (lib) optionalAttrs;
  inherit (args) purrArgs;
  inherit (systems) defaultSystems eachDefaultSystem eachSystem;
  inherit (fs) getDefaultNixFiles listSubdirs;

  inherit (modules)
    collectModules
    discoverHomes
    discoverModules
    discoverScopedDirs
    discoverSystems
    findModules
    findModulesByName
    findModulesFlat
    findModulesLib
    loadModules
    validateByName
    ;

  inherit (namespacedModules)
    buildModuleExports
    dedupeByKey
    deepMapAttrs
    mkModuleKey
    moduleKeys
    wrapModule
    wrapModuleSet
    ;

  inherit (meta)
    buildHostMeta
    buildMeta
    buildSystemRegistry
    findMatchingHomes
    formatOutputKey
    imagesFromConfigs
    parseArchFormat
    parseUserHost
    reservedMetaKeys
    ;

  inherit (resolveInput) defaultHomeManager defaultNixDarwin resolveRole;

  inherit (configs)
    buildHomeConfigs
    buildSystemConfigs
    homeLibFor
    mkHomeManagerBridge
    mkSpecialArgs
    perHostLib
    purrUsersOptionModule
    ;

  inherit (resolveDir) resolveDir resolveDirs;
  inherit (purrLib) buildImportedPurrLib buildMergedLib mergePurrLib;

  inherit (autoModules)
    autoFormatter
    autoModules
    autoPackages
    overlayModules
    templateModules
    ;

  inherit (hydraJobs)
    buildHydraJobs
    configOutputs
    filterSystems
    hydraJobsFromDir
    mirrorOutputs
    ;

  inherit evalProject;
  inherit (mkFlake) mkFlake;
}
