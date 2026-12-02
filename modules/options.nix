# `options.purr.*` and the evaluated project, computed once through the same
# `evalProject` core as the standalone `mkFlake` and shared with the other
# purr modules through the internal `_purr.project` option.
{
  config,
  lib,
  inputs,
  options,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    mkOptionType
    types
    ;

  purrLib = import ../lib.nix { inherit lib; };

  cfg = config.purr;

  # Values kept verbatim and unforced (flake inputs, extra module arguments),
  # merged attribute by attribute.
  rawAttrs = types.lazyAttrsOf types.raw;

  # Kept verbatim (no `functionTo` wrapper) so overlays keep their identity
  # and source position.
  overlayType = mkOptionType {
    name = "overlay";
    description = "nixpkgs overlay";
    check = lib.isFunction;
    merge = lib.options.mergeOneOption;
  };
in
{
  _file = ./options.nix;

  options._purr = {
    project = mkOption {
      type = types.raw;
      internal = true;
      visible = false;
      readOnly = true;
      description = "Internal evaluated purr project shared across purr flake-parts modules.";
    };

    perSystemOutputs = mkOption {
      type = types.raw;
      internal = true;
      visible = false;
      readOnly = true;
      description = ''
        Internal `{ system, pkgs } -> AttrSet` computing purr's per-system
        outputs (auto-discovered outputs with `purr.outputsBuilder` merged on
        top), shared by `perSystem` and the hydraJobs fallback.
      '';
    };
  };

  options.purr = {
    enable = mkEnableOption "purr module auto-discovery and namespace support";

    src = mkOption {
      type = types.path;
      description = ''
        Project root directory. Module discovery and other path options
        are computed relative to this directory.
      '';
      example = lib.literalExpression "./.";
    };

    namespace = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Project namespace. Passed to every module as the `namespace`
        argument (so modules can declare `options.''${namespace}.*`), and
        the attribute the project lib is merged under (`lib.<namespace>`).
      '';
      example = "cattery";
    };

    libDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Directory name under `src` containing library functions.
        If `null`, auto-detects from `lib/`. The result is merged into the
        `lib` every module receives, under `lib.<namespace>` when
        {option}`purr.namespace` is set and directly otherwise.
      '';
      example = "lib";
    };

    flattenLib = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether to flatten the lib directory hierarchy. When `false`
        (default), `lib/foo/default.nix` is accessible as
        `lib.<namespace>.foo.someFunc`. When `true`, all subdirectory
        modules are merged directly into `lib.<namespace>`, so
        `lib/foo/default.nix` functions become
        `lib.<namespace>.someFunc`.
      '';
    };

    modulesDir = mkOption {
      type = types.str;
      default = "modules";
      description = ''
        Directory name under `src` containing module subdirectories.
        See {option}`purr.moduleTypes` for which subdirectories are scanned.
      '';
    };

    moduleTypes = mkOption {
      type = types.attrsOf (types.listOf types.str);
      default = {
        nixos = [
          "nixos"
          "shared"
        ];
        darwin = [
          "darwin"
          "shared"
        ];
        home = [ "home" ];
      };
      description = ''
        Mapping of flake output module type to subdirectory names
        under {option}`purr.modulesDir`. Modules from all listed
        directories are merged into the corresponding flake output.
      '';
      example = lib.literalExpression ''
        {
          nixos = ["nixos" "shared" "nixos-musl"];
          darwin = ["darwin" "shared"];
          home = ["home"];
        }
      '';
    };

    checksDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Directory name under `src` for per-system checks.
        If `null`, auto-detects from `checks/`.
        Each `default.nix` under subdirectories becomes a check.
      '';
    };

    shellsDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Directory name under `src` for devShells.
        If `null`, auto-detects from `shells/` then `devShells/`.
        Each `default.nix` under subdirectories becomes a devShell.
      '';
    };

    overlaysDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Directory name under `src` for overlays.
        If `null`, auto-detects from `overlays/`.
        Each `default.nix` under subdirectories becomes an overlay.
      '';
    };

    extraOverlays = mkOption {
      type = types.listOf overlayType;
      default = [ ];
      description = ''
        Additional nixpkgs overlays applied to every `pkgs` purr builds
        (per-system outputs, hydraJobs, system and home configurations),
        after the discovered `overlays/` and before the auto-generated
        packages overlay. They are not exported as `flake.overlays`.
      '';
      example = lib.literalExpression "[ inputs.some-flake.overlays.default ]";
    };

    packagesDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Directory name under `src` for per-system packages.
        If `null`, auto-detects from `packages/`.
        Each `default.nix` under subdirectories becomes a package.
      '';
    };

    packagesByName = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether to also discover packages using the by-name convention.
        When enabled, packages are discovered from
        `<packagesDir>/by-name/<shard>/<name>/package.nix` in addition
        to the standard `<packagesDir>/<name>/default.nix` pattern.
        Coexists with regular package discovery.
      '';
    };

    packagesToPkgs = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether to auto-register discovered packages into `pkgs`.

        When enabled, every package under `packages/` is added to `pkgs` as a
        nixpkgs overlay, so it is addressable as `pkgs.<name>` from any module
        (packages, shells, checks, apps, NixOS/darwin/home configs) and can be
        depended on by other discovered packages. Each package is wrapped like
        a `callPackage` package, so `.override`/`.overrideAttrs` work.

        The overlay is built on the package-set fixpoint, so one-way
        dependencies between discovered packages resolve lazily. Mutual cycles
        recurse like any nixpkgs overlay. Disable to keep packages out of
        `pkgs` (they remain available as `packages.<system>.<name>`).
      '';
    };

    legacyPackagesDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Directory name under `src` for per-system legacy packages.
        If `null`, auto-detects from `legacyPackages/`.
        Each `default.nix` under subdirectories becomes a legacy package.
      '';
    };

    legacyPackagesByName = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether to also discover legacy packages using the by-name convention.
        Same semantics as {option}`purr.packagesByName`.
      '';
    };

    appsDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Directory name under `src` for per-system apps.
        If `null`, auto-detects from `apps/`.
        Each `default.nix` under subdirectories becomes an app.
      '';
    };

    formatterDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Directory name under `src` for the per-system formatter.
        If `null`, auto-detects from `formatters/` then `formatter/`.
        The `default.nix` in this directory is imported per-system
        and must return a derivation (e.g. `pkgs.nixfmt-rfc-style`).
      '';
    };

    templatesDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Directory name under `src` for flake templates.
        If `null`, auto-detects from `templates/`.
        Each `default.nix` under subdirectories becomes a template.
      '';
    };

    templatesRecursive = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether to scan `templates/` recursively.
        When `false` (default), only immediate subdirectories
        with a `default.nix` are discovered. Set to `true` to
        enable nested directory discovery.
      '';
    };

    extraModules = mkOption {
      type = types.attrsOf (types.listOf types.raw);
      default = { };
      description = ''
        External modules to merge into flake outputs.
        Keys are module types (`nixos`, `darwin`, `home`),
        values are lists of modules.
      '';
      example = lib.literalExpression ''
        {
          nixos = [
            inputs.some-flake.nixosModules.default
            inputs.disko.nixosModules.default
          ];
        }
      '';
    };

    bundleModules = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether the generated `default` module of each kind
        (`nixosModules.default`, `darwinModules.default`,
        `homeModules.default`) also imports {option}`purr.extraModules`
        (see {option}`purr.bundleExtraModules`). The `default` bundle of
        every discovered module is always exported unless the project
        authors its own `modules/<type>/default/`.
      '';
    };

    bundleExtraModules = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether to include {option}`purr.extraModules` in the
        auto-generated `default` bundle. Ignored when
        {option}`purr.bundleModules` is `false`.
      '';
    };

    systemsDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Directory name under `src` for system/host configurations.
        If `null`, auto-detects from `systems/` then `hosts/`.
        Each subdirectory named `<arch>-<format>/<name>/default.nix`
        becomes a flake configuration.
      '';
    };

    homesDir = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Directory name under `src` for home-manager configurations.
        If `null`, auto-detects from `homes/`.
        Each subdirectory named `<arch>-<format>/<user>@<host>/default.nix`
        becomes a home configuration. Homes with a matching host name
        are automatically linked when home-manager is available.
      '';
    };

    nixpkgsConfig = mkOption {
      type = types.attrsOf types.anything;
      default = { };
      description = ''
        nixpkgs config attributes such as `allowUnfree` and
        `permittedInsecurePackages`, used for every `pkgs` purr imports
        (per-system outputs, hydraJobs, standalone homes) and set as
        `nixpkgs.config` in each system at default priority. A host's own
        `nixpkgs.config` is deep-merged on top, and its `nixpkgs.overlays`
        are concatenated after purr's overlays. Use `lib.mkForce` to
        replace either option.
      '';
    };

    autoInject = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether to auto-inject configuration from purr metadata.
        When enabled:
        - system configs get `networking.hostName = <name>`
        - home configs get `home.username` and `home.homeDirectory`
        All injected with `lib.mkDefault`, so explicit settings
        in your modules will override.
      '';
    };

    inputsFor = mkOption {
      type = types.nullOr (types.either (types.functionTo rawAttrs) rawAttrs);
      default = null;
      description = ''
        Filter or replace the flake inputs before purr consumes them
        internally. A function is called with `{ inputs }` (the raw flake
        inputs) and must return the effective inputs attrset; a plain attrset
        is used as-is. The `inputs` argument your modules receive is never
        modified. The replacement only affects how purr builds pkgs, system
        configs, and home configs. Combine with the per-host meta role keys
        `meta.roles.nixpkgs` / `meta.roles.home-manager` /
        `meta.roles.nix-darwin` (which reference keys of the effective
        inputs) to give different hosts different inputs.
      '';
      example = lib.literalExpression ''
        { inputs, ... }: {
          nixpkgs = inputs.nixpkgs-unstable;
        }
      '';
    };

    extraArgs = mkOption {
      type = rawAttrs;
      default = { };
      description = ''
        Additional arguments to pass to every module. These are merged
        into the argument set for all auto-discovered modules
        (packages, shells, checks, apps, and templates), as well as
        system `specialArgs` and home `extraSpecialArgs`.
        Purr's own keys (inputs, pkgs, namespace, lib, system, purr)
        always override `extraArgs` in case of naming conflicts.
      '';
      example = lib.literalExpression ''
        {
          customConfigPath = "/etc/myapp";
          deploymentTarget = "production";
        }
      '';
    };

    outputsBuilder = mkOption {
      type = types.functionTo rawAttrs;
      default = _: { };
      defaultText = lib.literalExpression "_: { }";
      description = ''
        Additional per-system outputs. Called for each system with
        `{ pkgs, system, lib, inputs, namespace }` (plus
        {option}`purr.extraArgs`) and must return an attrset that is
        deep-merged on top of purr's auto-discovered perSystem outputs
        (derivations are replaced, never merged). Every returned key must
        be a valid flake-parts `perSystem` option.
      '';
      example = lib.literalExpression ''
        {
          pkgs,
          lib,
          namespace,
          ...
        }: {
          formatter = pkgs.nixfmt-rfc-style;
        }
      '';
    };

    hosts = mkOption {
      type = types.attrsOf (
        types.submodule {
          options.meta = mkOption {
            type = types.attrsOf types.anything;
            default = { };
            description = ''
              Per-host metadata, deep-merged on top of the host's
              `meta.nix` (if any). Behaviour keys `images` (list of image
              formats), `deployable` (bool) and `roles` (input role keys)
              drive purr's `images` output, `nixosConfigurations`/
              `darwinConfigurations` exposure and per-host input selection;
              any other key is exposed to the host's modules as
              `purr.meta.<key>`. Auto-generated keys (name, arch, archFormat,
              format, isDarwin, isLinux, system, homes) cannot be overridden;
              setting them emits a warning and the value is ignored.
            '';
          };
        }
      );
      default = { };
      description = ''
        Per-host configuration, keyed by host name. Only `meta` is supported
        today. Referencing a host that has no matching
        `systems/<arch>-<format>/<name>/default.nix` is an error.
      '';
      example = lib.literalExpression ''
        {
          server.meta = {
            images = [ "qemu" ];
            tier = "prod";
          };
        }
      '';
    };

    hydraJobs = {
      enable = mkEnableOption "hydraJobs flake output with automatic derivation discovery";

      as = mkOption {
        type = types.str;
        default = "hydraJobs";
        description = ''
          Name of the flake output that carries the Hydra CI jobs.
          Set to something else (e.g. `"builds"`) when the flake must
          not expose a `hydraJobs` output, since `nix flake check` evaluates
          a `hydraJobs` output with import-from-derivation disabled.
          A separate flake can then re-export this output as
          `hydraJobs` for Hydra to pick up.
        '';
      };

      dir = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = ''
          Directory name under `src` for Hydra CI job definitions.
          If `null`, auto-detects from `hydraJobs/`.
          Each subdirectory `<group>/<job>/default.nix` is a function
          `{ pkgs, system, lib, inputs, namespace }` that returns a
          derivation, derivation attrset, or `null`.
          Produces `hydraJobs.<group>.<system>.<job>`.
        '';
      };

      systems = mkOption {
        type = types.nullOr (types.listOf types.str);
        default = null;
        description = ''
          System architectures to include in `hydraJobs` output.
          When `null` (default), all flake systems (the flake-parts
          `systems` option) are included.
          Set to e.g. `["x86_64-linux"]` to restrict CI jobs.
        '';
      };

      include = mkOption {
        type = types.nullOr (types.listOf types.str);
        default = null;
        description = ''
          Mirror existing outputs into hydraJobs.
          When `null` (default), auto-detects all available outputs.
          Set to `[]` to disable mirroring, or explicitly list names.
          Valid per-system names: checks, packages, devShells, apps,
          legacyPackages, formatter.
          Valid config names: nixosConfigurations, darwinConfigurations, homeConfigurations.
          Note: apps are not included by auto-detection even if present
          because they are not derivations.
        '';
      };

      extra = mkOption {
        type = types.attrsOf types.anything;
        default = { };
        description = ''
          Additional hydraJobs attributes merged at top level.
          Has highest priority and can override any job from
          directory discovery or output mirroring.
        '';
      };
    };
  };

  config._purr = mkIf cfg.enable {
    project = purrLib.evalProject {
      inherit inputs;
      inherit (cfg)
        autoInject
        bundleExtraModules
        bundleModules
        extraArgs
        extraModules
        extraOverlays
        flattenLib
        hydraJobs
        inputsFor
        moduleTypes
        namespace
        nixpkgsConfig
        outputsBuilder
        packagesToPkgs
        src
        templatesRecursive
        ;
      # flake-parts' `systems`; purr's defaults outside flake-parts.
      systems = if options ? systems then config.systems else purrLib.defaultSystems;
      hostsMeta = lib.mapAttrs (_: host: host.meta) cfg.hosts;
      dirs = {
        inherit (cfg)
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
        packages = cfg.packagesByName;
        legacyPackages = cfg.legacyPackagesByName;
      };
    };

    perSystemOutputs =
      { system, pkgs }: config._purr.project.evalPerSystemOutputs { inherit system pkgs; };
  };
}
