# flake-parts Integration

To use purr inside [flake-parts](https://github.com/hercules-ci/flake-parts), import
`inputs.purr.flakeModules.default`. The module adds `purr.*` options and calls
`evalProject` once, the same function `mkFlake` uses. The result is written to
`flake.*` and `perSystem`.

## Setup

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    purr.url = "github:nixcafe/purr";
    disko.url = "github:nix-community/disko";
  };

  outputs = inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [ inputs.purr.flakeModules.default ];
      systems = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ];
      purr = {
        enable = true;
        src = ./.;
        namespace = "cattery";
        extraModules.nixos = [ inputs.disko.nixosModules.default ];
      };
    };
}
```

Per-system outputs follow flake-parts' `systems`. There is no `purr.systems` option.

## Module architecture

`flakeModules.default` points at `modules/default.nix`, which imports the modules in the
table below. `options.nix` is the only one that calls `evalProject`. It stores the result
in the read-only internal option `_purr.project`, and the others read it from there.

```mermaid
flowchart TD
  entry["flakeModules.default"]
  opts["options.nix"]
  proj["_purr.project, evaluated once"]
  fo["flake-outputs.nix"]
  ps["per-system.nix"]
  hj["hydra-jobs.nix"]
  flake["config.flake"]
  persys["perSystem outputs"]
  jobs["flake.hydraJobs"]

  entry --> opts
  opts --> proj
  proj --> fo
  proj --> ps
  proj --> hj
  fo --> flake
  ps --> persys
  persys --> hj
  hj --> jobs
```

| File | Role |
|---|---|
| `modules/options.nix` | Declares `options.purr.*`, stores the `evalProject` result in `_purr.project`, and exposes `_purr.perSystemOutputs` |
| `modules/flake-outputs.nix` | Copies `_purr.project.flakeOutputs` into `config.flake` and declares a type-only `options.flake.*` for each one |
| `modules/per-system.nix` | Sets purr's per-system outputs in `perSystem`, and `_module.args.pkgs` at `mkDefault` |
| `modules/hydra-jobs.nix` | Builds `flake.<purr.hydraJobs.as>` from `config.allSystems`. Does not read `config.flake` |
| `flake-module.nix` | Old entry point. Imports `./modules` |

`hydra-jobs.nix` gets per-system outputs from
`config.allSystems.<system> or (config.perSystem <system>)`. It cannot read
`config.flake`, because that attrset contains the jobs output it is computing, and the
evaluation would loop.

## Options

Every option is under `purr.*`.

### Core options

| Option | Type | Default | Description |
|---|---|---|---|
| `purr.enable` | bool | `false` | Turn purr on |
| `purr.src` | path | required | Project root |
| `purr.namespace` | nullOr str | `null` | Passed to modules as `namespace`. Also the attribute name in `lib.<namespace>` |
| `purr.libDir` | nullOr str | `null` | Project lib directory. Finds `lib/` when `null` |
| `purr.flattenLib` | bool | `false` | Put lib subdirectories straight into `lib.<namespace>` with no nesting |
| `purr.modulesDir` | str | `"modules"` | Name of the module directory under `src` |
| `purr.moduleTypes` | attrsOf (listOf str) | see below | Which subdirectories make up each module kind |
| `purr.extraModules` | attrsOf (listOf raw) | `{ }` | `{ nixos = [ ... ]; darwin = [ ... ]; home = [ ... ]; }`. Every host and home of the kind imports them |
| `purr.bundleModules` | bool | `false` | Put `extraModules` in the generated `default` bundle |
| `purr.bundleExtraModules` | bool | `true` | Whether the bundle includes `extraModules`. Has no effect unless `bundleModules` is `true` |
| `purr.extraArgs` | lazyAttrsOf raw | `{ }` | More arguments for discovered files, system `specialArgs`, and home `extraSpecialArgs`. purr's own keys take precedence |

`moduleTypes` defaults to:

```nix
{
  nixos = [ "nixos" "shared" ];
  darwin = [ "darwin" "shared" ];
  home = [ "home" ];
}
```

### Directory options

All `*Dir` options are `nullOr str` and default to `null`. With `null`, purr looks for
the usual names listed in
[Directory Structure](/directory-structure#directory-resolution).

| Option | Type | Default | Description |
|---|---|---|---|
| `purr.checksDir` | nullOr str | `null` | `checks/` |
| `purr.shellsDir` | nullOr str | `null` | `shells/`, then `devShells/` |
| `purr.overlaysDir` | nullOr str | `null` | `overlays/` |
| `purr.packagesDir` | nullOr str | `null` | `packages/` |
| `purr.legacyPackagesDir` | nullOr str | `null` | `legacyPackages/` |
| `purr.appsDir` | nullOr str | `null` | `apps/` |
| `purr.formatterDir` | nullOr str | `null` | `formatters/`, then `formatter/` |
| `purr.templatesDir` | nullOr str | `null` | `templates/` |
| `purr.systemsDir` | nullOr str | `null` | `systems/`, then `hosts/` |
| `purr.homesDir` | nullOr str | `null` | `homes/` |

### Package and overlay options

| Option | Type | Default | Description |
|---|---|---|---|
| `purr.extraOverlays` | listOf overlay | `[ ]` | Added to every `pkgs` purr builds, after `overlays/` and before the packages overlay. Not exported in `flake.overlays` |
| `purr.packagesByName` | bool | `false` | Also read `packages/by-name/<shard>/<name>/package.nix` |
| `purr.packagesToPkgs` | bool | `true` | Make discovered packages available as `pkgs.<name>`. See [Packages](/mkflake#packages) |
| `purr.legacyPackagesByName` | bool | `false` | Also read a `by-name/` tree for legacy packages |
| `purr.templatesRecursive` | bool | `false` | Look for templates in nested directories under `templates/` |
| `purr.nixpkgsConfig` | attrsOf anything | `{ }` | nixpkgs config, for example `allowUnfree`. Used for every `pkgs` and set as `nixpkgs.config` on hosts |

### Systems, inputs, and outputs

| Option | Type | Default | Description |
|---|---|---|---|
| `purr.inputsFor` | nullOr (functionTo attrs or attrs) | `null` | The inputs purr builds from. A function gets `{ inputs }`. Modules still get the raw `inputs`. See [Per-host inputs](/mkflake#per-host-inputs) |
| `purr.hosts` | attrsOf (submodule) | `{ }` | `purr.hosts.<name>.meta`, deep-merged over that host's `meta.nix`. See [Host Meta](/meta) |
| `purr.autoInject` | bool | `true` | Set `networking.hostName`, and for standalone homes `home.username` / `home.homeDirectory`, at `mkDefault` |
| `purr.outputsBuilder` | functionTo attrs | `_: { }` | More per-system outputs, deep-merged over discovered ones. Every key has to be a valid `perSystem` option |

### hydraJobs options

| Option | Type | Default | Description |
|---|---|---|---|
| `purr.hydraJobs.enable` | bool | `false` | Produce the jobs output |
| `purr.hydraJobs.as` | str | `"hydraJobs"` | Name of the output. A reserved flake output name throws |
| `purr.hydraJobs.dir` | nullOr str | `null` | Jobs directory. Finds `hydraJobs/` when `null` |
| `purr.hydraJobs.systems` | nullOr (listOf str) | `null` | Systems to build. `null` uses flake-parts' `systems`. Also filters `flake.images` |
| `purr.hydraJobs.include` | nullOr (listOf str) | `null` | Outputs to mirror. `null` picks them automatically |
| `purr.hydraJobs.extra` | attrsOf anything | `{ }` | Jobs merged last. They override everything else |

## `perSystem` pkgs

purr builds one `pkgs` per system with `project.mkPkgs`. That is the effective `nixpkgs`
imported with `purr.nixpkgsConfig` and purr's overlay list.

:::steps
### Shared overlays

All `pkgs` that purr imports get the same overlays in the same order. First the ones in
`overlays/`, then `purr.extraOverlays`, then the packages overlay if `packagesToPkgs` is
enabled.

### Handed to other perSystem modules

purr sets `perSystem._module.args.pkgs = lib.mkDefault <purr pkgs>`. flake-parts would
otherwise pass `inputs'.nixpkgs.legacyPackages`. With purr's `pkgs`, your own
`perSystem` code can use `pkgs.<package>` for any discovered package.

### Still overridable

Since purr uses `mkDefault`, a plain definition replaces it:

```nix
perSystem = { system, ... }: {
  _module.args.pkgs = import inputs.nixpkgs {
    inherit system;
    config.allowUnfree = true;
  };
};
```

This only changes what other `perSystem` modules get. purr keeps building its discovered
outputs with its own `pkgs`.
:::

The `hasNixpkgs` check looks at the effective inputs, not at the `pkgs` argument. If
there is no effective `nixpkgs`, purr does not set `_module.args.pkgs`, and the module
system's `pkgs` is used as is.

## Mergeable `flake.*` outputs

purr declares `options.flake.<name>` with a type only, without `default` or `description`.
It does so only for outputs it emits: `darwinModules`, `homeModules`,
`darwinConfigurations`, `homeConfigurations`, `images`, and `templates`. flake-parts
already declares `nixosModules`, `nixosConfigurations`, and `overlays`.

* Another module can declare the same output and the declarations merge. Home Manager's
  flake module, for example, declares `flake.homeModules`.
* Other modules can add attributes to the outputs purr sets.
* purr does not declare outputs it has nothing for. Without image hosts, there is no
  `flake.images`.

purr does not declare `flake.lib`, so you can choose its type. Declare it yourself to
add attributes next to the project lib:

```nix
{ lib, ... }:
{
  options.flake.lib = lib.mkOption {
    type = lib.types.lazyAttrsOf lib.types.raw;
    default = { };
  };
  config.flake.lib.helpers = import ./helpers.nix;
}
```

## Disabling exported modules

flake-parts gives `flake.nixosModules.<name>` and the other module outputs the type
`types.deferredModule`. That type wraps purr's keyed export in
`{ _file; imports = [ ... ]; }`, which has no key. `moduleKeys` unwraps it:

```nix
{ inputs, ... }:
{
  disabledModules = inputs.purr.lib.moduleKeys inputs.self.nixosModules.net;
}
```

More in [Module System: Disabling a module](/modules#disabling-a-module).

## hydraJobs

```nix
purr.hydraJobs = {
  enable = true;
  systems = [ "x86_64-linux" ];
};
```

The jobs have the same groups as with `mkFlake`: per-system outputs, configurations,
images, jobs from `hydraJobs/`, and `extra`. The per-system part is read from the final
`perSystem` config, so outputs added by other flake-parts modules get jobs too. If
`hydraJobs.systems` lists a system that flake-parts' `systems` does not, purr evaluates
it when needed.

:::danger[Reserved output names]
`purr.hydraJobs.as` must not be one of these flake outputs, which flake-parts or purr
already define:

| Group | Reserved names |
|---|---|
| Per-system | `apps` `checks` `devShells` `formatter` `legacyPackages` `packages` |
| Modules | `nixosModules` `darwinModules` `homeModules` |
| Configurations | `nixosConfigurations` `darwinConfigurations` `homeConfigurations` |
| Other | `overlays` `templates` `images` `lib` |

With a reserved name, evaluating `config.flake` throws
`purr.hydraJobs.as cannot be a reserved flake output name`.
:::

The [hydraJobs](/hydrajobs) page has the details.

## Outputs builder

`purr.outputsBuilder` gets `{ pkgs, system, lib, inputs, namespace }` and every
`extraArgs` key. `system` is the system string from `perSystem`, so reading it does not
evaluate `pkgs`. purr deep-merges what it returns over the discovered per-system
outputs. A derivation in the result replaces the old value outright:

```nix
purr.outputsBuilder = { pkgs, ... }: {
  packages.fmt = pkgs.nixfmt-tree;
  formatter = pkgs.nixfmt-tree;
};
```

## Namespace lib output

If `lib/` exists, the project lib is exported at `flake.lib.<namespace>`. Without a
namespace it is `flake.lib` itself:

```bash
nix eval .#lib.cattery.keys --apply builtins.attrNames
```

## Extra args

```nix
purr.extraArgs = {
  deploymentTarget = "production";
};
```

```nix
# systems/x86_64-linux/server/default.nix
{ deploymentTarget, lib, ... }:
{
  services.nginx.enable = deploymentTarget == "production";
}
```

Packages, shells, checks, apps, templates, files in `hydraJobs/`, `outputsBuilder`,
system `specialArgs`, and home `extraSpecialArgs` all receive the `extraArgs` keys. If a
key clashes with one of purr's own (`inputs`, `namespace`, `lib`, `pkgs`, `system`,
`purr`, ...), purr's value is used.

## Compatibility entry point

Flakes that import the module by path still work:

```nix
imports = [ "${inputs.purr}/flake-module.nix" ];
```

`flake-module.nix` imports `./modules` and nothing else. It is the same as
`inputs.purr.flakeModules.default`.
