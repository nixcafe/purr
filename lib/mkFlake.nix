# Standalone `mkFlake`: maps the flat arguments onto `evalProject`, owns the
# per-system iteration, and transposes the result into `<output>.<system>`.
{
  lib,
  systems,
  evalProject,
}:
let
  inherit (lib)
    concatMap
    filterAttrs
    genAttrs
    mapAttrs
    optionalAttrs
    unique
    ;

  inherit (systems) defaultSystems eachSystem;

  # `{ <system>.<name> = v; }` -> `{ <name>.<system> = v; }`; a system only
  # appears under the outputs it actually produced.
  transpose =
    perSystem:
    let
      names = unique (concatMap builtins.attrNames (builtins.attrValues perSystem));
    in
    genAttrs names (
      name: mapAttrs (_: outs: outs.${name}) (filterAttrs (_: outs: outs ? ${name}) perSystem)
    );

  mkFlake =
    {
      inputs,
      src,
      inputsFor ? null,
      namespace ? null,
      systems ? defaultSystems,
      nixpkgsConfig ? { },
      extraArgs ? { },
      outputsBuilder ? (_: { }),
      # lib
      libDir ? null,
      flattenLib ? false,
      # modules
      modulesDir ? "modules",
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
      extraModules ? { },
      bundleModules ? false,
      bundleExtraModules ? true,
      # overlays & packages
      overlaysDir ? null,
      extraOverlays ? [ ],
      packagesDir ? null,
      packagesByName ? false,
      packagesToPkgs ? true,
      legacyPackagesDir ? null,
      legacyPackagesByName ? false,
      # other per-system outputs
      checksDir ? null,
      shellsDir ? null,
      appsDir ? null,
      formatterDir ? null,
      # templates
      templatesDir ? null,
      templatesRecursive ? false,
      # systems & homes
      systemsDir ? null,
      homesDir ? null,
      autoInject ? true,
      hosts ? { },
      hostsMeta ? { },
      # CI
      hydraJobs ? { },
      ...
    }:
    let
      project = evalProject {
        inherit
          autoInject
          bundleExtraModules
          bundleModules
          extraArgs
          extraModules
          extraOverlays
          flattenLib
          hydraJobs
          inputs
          inputsFor
          moduleTypes
          namespace
          nixpkgsConfig
          outputsBuilder
          packagesToPkgs
          src
          systems
          templatesRecursive
          ;
        # `hosts.<name>.meta`, with an explicit `hostsMeta` deep-merged on top.
        hostsMeta = lib.recursiveUpdate (mapAttrs (_: host: host.meta or { }) hosts) hostsMeta;
        dirs = {
          inherit
            appsDir
            checksDir
            formatterDir
            homesDir
            legacyPackagesDir
            libDir
            modulesDir
            overlaysDir
            packagesDir
            shellsDir
            systemsDir
            templatesDir
            ;
        };
        byName = {
          packages = packagesByName;
          legacyPackages = legacyPackagesByName;
        };
      };

      # One nixpkgs import per system, shared by discovery, `outputsBuilder`
      # and hydraJobs.
      systemPkgs = eachSystem systems project.mkPkgs;

      perSystemOutputs = transpose (
        mapAttrs (system: pkgs: project.evalPerSystemOutputs { inherit system pkgs; }) systemPkgs
      );

      hj = project.hydraJobsConfig;
    in
    project.flakeOutputs
    // perSystemOutputs
    // optionalAttrs hj.enable {
      ${hj.as} = project.evalHydraJobs { inherit perSystemOutputs systemPkgs; };
    };
in
{
  inherit mkFlake;
}
