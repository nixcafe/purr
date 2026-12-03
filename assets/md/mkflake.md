# mkFlake Usage

`mkFlake` turns a project directory into a flake without flake-parts. Its return value
is the whole `outputs` attrset.

## Basic usage

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    purr.url = "github:nixcafe/purr";
  };

  outputs = inputs:
    inputs.purr.lib.mkFlake {
      inherit inputs;
      src = ./.;
      namespace = "myproject";
      outputsBuilder = { pkgs, ... }: {
        formatter = pkgs.nixfmt-tree;
      };
    };
}
```

## How outputs are assembled

`mkFlake` calls `evalProject` with its arguments and imports nixpkgs once for each
system. The outputs come from three layers, merged in order. If two layers define the
same name, the later one is kept.

```mermaid
flowchart TD
  args["mkFlake arguments"]
  eval["evalProject"]
  pkgs["one pkgs per system"]
  l1["1. flakeOutputs"]
  l2["2. per-system outputs"]
  l3["3. hydraJobs.as, when enabled"]
  out["flake outputs"]

  args --> eval
  eval --> l1
  eval --> pkgs
  pkgs --> l2
  pkgs --> l3
  l1 --> out
  l2 --> out
  l3 --> out
```

`flakeOutputs` holds the module exports, overlays, templates, configurations, images, and
the project lib. The per-system outputs are transposed from `<system>.<output>` into
`<output>.<system>`.

* An output with nothing in it is left out. No packages means no `packages`. A system
  is listed only under outputs that have something for it.
* `formatter.<system>` is there if `<formatterDir>/default.nix` exists or
  `outputsBuilder` sets one.
* `images` is there if at least one host lists `images` in its meta.
* `nixosConfigurations` and `darwinConfigurations` need at least one deployable host.
* `nixosModules`, `darwinModules`, and `homeModules` are always present, because each
  holds the generated `default` bundle.

## Parameters

`mkFlake` silently ignores arguments it does not know. A misspelled name will not raise
an error, so compare yours against the tables below.

### Core

| Parameter | Type | Default | Description |
|---|---|---|---|
| `inputs` | attrs | required | The flake's raw inputs. Modules always get these |
| `src` | path | required | Project root |
| `inputsFor` | nullOr (function or attrs) | `null` | The inputs purr builds from. `null` means `inputs`. A function gets `{ inputs }`. An attrset is used directly. See [Per-host inputs](/mkflake#per-host-inputs) |
| `namespace` | nullOr str | `null` | Passed to modules as `namespace`. Also the attribute name in `lib.<namespace>` |
| `systems` | listOf str | `[ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ]` | Systems that get per-system outputs and hydraJobs |
| `nixpkgsConfig` | attrs | `{ }` | nixpkgs config, for example `allowUnfree`. Used for every `pkgs` and set as `nixpkgs.config` on hosts |
| `extraArgs` | attrs | `{ }` | More arguments for discovered files, system `specialArgs`, and home `extraSpecialArgs`. purr's own keys take precedence |
| `outputsBuilder` | function | `_: { }` | More per-system outputs. Gets `{ pkgs, system, lib, inputs, namespace }` and the `extraArgs` keys. Deep-merged over discovered outputs. Derivations replace old values outright |

Anything that imports `pkgs` needs `nixpkgs` in the effective inputs. Homes need
`home-manager` (or `homeManager`). Darwin hosts need `nix-darwin` (or `darwin`).

### Lib and modules

| Parameter | Type | Default | Description |
|---|---|---|---|
| `libDir` | nullOr str | `null` | Project lib directory. Finds `lib/` when `null` |
| `flattenLib` | bool | `false` | Put lib subdirectories straight into `lib.<namespace>` with no nesting |
| `modulesDir` | str | `"modules"` | Name of the module directory under `src` |
| `moduleTypes` | attrsOf (listOf str) | `{ nixos = [ "nixos" "shared" ]; darwin = [ "darwin" "shared" ]; home = [ "home" ]; }` | Which subdirectories make up each module kind |
| `extraModules` | attrsOf (listOf module) | `{ }` | Imported by every host and home of the kind |
| `bundleModules` | bool | `false` | Put `extraModules` in the generated `default` bundle |
| `bundleExtraModules` | bool | `true` | Whether the bundle includes `extraModules`. Has no effect unless `bundleModules` is `true` |

### Packages and overlays

| Parameter | Type | Default | Description |
|---|---|---|---|
| `overlaysDir` | nullOr str | `null` | Finds `overlays/` when `null` |
| `extraOverlays` | listOf overlay | `[ ]` | Added to every `pkgs`, after `overlays/` and before the packages overlay. Not exported |
| `packagesDir` | nullOr str | `null` | Finds `packages/` when `null` |
| `packagesByName` | bool | `false` | Also read `packages/by-name/<shard>/<name>/package.nix` |
| `packagesToPkgs` | bool | `true` | Make discovered packages available as `pkgs.<name>`. See [Packages](/mkflake#packages) |
| `legacyPackagesDir` | nullOr str | `null` | Finds `legacyPackages/` when `null` |
| `legacyPackagesByName` | bool | `false` | Also read a `by-name/` tree for legacy packages |

### Other per-system outputs and templates

| Parameter | Type | Default | Description |
|---|---|---|---|
| `checksDir` | nullOr str | `null` | Finds `checks/` when `null` |
| `shellsDir` | nullOr str | `null` | Finds `shells/`, then `devShells/` |
| `appsDir` | nullOr str | `null` | Finds `apps/` when `null` |
| `formatterDir` | nullOr str | `null` | Finds `formatters/`, then `formatter/` |
| `templatesDir` | nullOr str | `null` | Finds `templates/` when `null` |
| `templatesRecursive` | bool | `false` | Look for templates in nested directories under `templates/` |

### Systems, homes, and CI

| Parameter | Type | Default | Description |
|---|---|---|---|
| `systemsDir` | nullOr str | `null` | Finds `systems/`, then `hosts/` |
| `homesDir` | nullOr str | `null` | Finds `homes/` when `null` |
| `autoInject` | bool | `true` | Set `networking.hostName`, and for standalone homes `home.username` / `home.homeDirectory`, at `mkDefault` |
| `hosts` | attrsOf attrs | `{ }` | `hosts.<name>.meta`, deep-merged over that host's `meta.nix`. See [Host Meta](/meta) |
| `hostsMeta` | attrsOf attrs | `{ }` | `{ <name> = meta; }`, deep-merged over `hosts.<name>.meta` |
| `hydraJobs` | attrs | `{ }` | `{ enable, as, dir, systems, include, extra }`. See [hydraJobs](/hydrajobs) |

## Per-host inputs

`inputsFor` decides which inputs purr builds from. Each host can then pick among those
for a given role through `meta.roles.<role>`. Modules keep getting the original
`inputs` either way.

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager.url = "github:nix-community/home-manager/release-25.05";
    home-manager-unstable.url = "github:nix-community/home-manager";
    purr.url = "github:nixcafe/purr";
  };

  outputs = inputs:
    inputs.purr.lib.mkFlake {
      inherit inputs;
      src = ./.;
      inputsFor = { inputs }: {
        inherit (inputs) nixpkgs nixpkgs-unstable home-manager home-manager-unstable;
      };
      hosts.workstation.meta.roles = {
        nixpkgs = "nixpkgs-unstable";
        home-manager = "home-manager-unstable";
      };
    };
}
```

* A role value is a key in the effective inputs. Naming a key that `inputsFor` left out
  throws.
* A home takes `roles.nixpkgs` and `roles.home-manager` from the host in its
  `<user>@<host>` name. In this example the standalone
  `homeConfigurations."alice@workstation"` is built from `nixpkgs-unstable` and
  `home-manager-unstable`.
* A home with no matching host uses `nixpkgs` and the default `home-manager` input.

All roles are listed under [Host Meta: roles](/meta#roles).

## Hydra CI

```nix
inputs.purr.lib.mkFlake {
  inherit inputs;
  src = ./.;
  hydraJobs = {
    enable = true;
    systems = [ "x86_64-linux" ];
    include = [ "checks" "packages" "nixosConfigurations" ];
  };
}
```

Jobs from the directory and mirrored per-system outputs are only built for `systems`.
`hydraJobs.systems` can pick a subset of that list. The jobs output is merged last, and
`mkFlake` does not check `hydraJobs.as` against existing outputs. Use a name that is not
taken. See [hydraJobs](/hydrajobs).

## Per-system arguments

Files in `packages/`, `legacyPackages/`, `shells/`, `checks/`, `apps/`, `formatters/`, and
`hydraJobs/`, and the `outputsBuilder` function, receive `system` as an argument. purr
passes the system string it is iterating over, so reading `system` does not evaluate
`pkgs`, and purr never reads the deprecated `pkgs.system`:

```nix
# checks/git-hooks/default.nix
{ inputs, system, ... }:
inputs.git-hooks.lib.${system}.run {
  src = ../..;
  hooks.nixfmt.enable = true;
}
```

Packages that reach `pkgs` through the packages overlay get `system` from
`pkgs.stdenv.hostPlatform.system`. In NixOS, nix-darwin, and Home Manager modules, read
`pkgs.stdenv.hostPlatform.system` as well. Do not use `pkgs.system`, which nixpkgs has
deprecated.

## Formatter

`formatters/default.nix` (or `formatter/default.nix`) gets the per-system arguments and
returns a derivation:

```nix
# formatters/default.nix
{ pkgs, ... }: pkgs.nixfmt-tree
```

That becomes `formatter.<system>`, which `nix fmt` runs. To use something else, return a
formatter from `outputsBuilder`:

```nix
outputsBuilder = { pkgs, ... }: {
  formatter = pkgs.alejandra;
};
```

## Packages

`packages/<name>/default.nix` becomes `packages.<system>.<name>`. `packagesToPkgs` is
`true` by default, and it adds every package to `pkgs` through an overlay. Per-system
files, hosts, and homes can then refer to `pkgs.<name>`:

:::code-group
```nix [packages/motd/default.nix]
{ writeShellScriptBin, ... }:
writeShellScriptBin "motd" "echo 'welcome to the cattery'"
```

```nix [packages/greeter/default.nix]
# `motd` resolves from pkgs, which includes discovered packages.
{ motd, writeShellScriptBin, ... }:
writeShellScriptBin "greeter" "${motd}/bin/motd"
```

```nix [checks/greeter/default.nix]
{ pkgs, ... }:
pkgs.runCommand "greeter-check" { } "${pkgs.greeter}/bin/greeter > $out"
```
:::

* If a package has the same name as a nixpkgs attribute, yours takes its place in `pkgs`.
  With `packages/hello/`, every `pkgs` purr builds has your `hello`.
* Packages are wrapped in `lib.makeOverridable`. `.override` and `.overrideAttrs` behave
  as they do with `callPackage`.
* The overlay reads from `final`, the finished package set. A package can depend on
  another one and it resolves lazily. Two packages that depend on each other hit
  infinite recursion, as they would in any overlay.
* With `packagesToPkgs = false`, packages are not added to `pkgs`. You can still reach
  them at `packages.<system>.<name>`.

## Legacy packages

`legacyPackages/<name>/default.nix` becomes `legacyPackages.<system>.<name>`. These do
not go into `pkgs`:

```nix
# legacyPackages/hello/default.nix
{ pkgs, ... }: pkgs.hello
```

`legacyPackagesByName = true` also reads
`legacyPackages/by-name/<shard>/<name>/package.nix`.

## Checks and shells

```nix
# checks/lint/default.nix
{ pkgs, ... }: pkgs.runCommand "lint" { } "touch $out"

# shells/default/default.nix
{ pkgs, ... }: pkgs.mkShell { packages = [ pkgs.git ]; }
```

You get `checks.<system>.lint` and `devShells.<system>.default`.

## Apps

`apps/<name>/default.nix` returns a flake app and becomes `apps.<system>.<name>`:

```nix
# apps/hello/default.nix
{ pkgs, ... }:
{
  type = "app";
  program = "${pkgs.hello}/bin/hello";
}
```

## Overlays and templates

```nix
# overlays/no-check/default.nix
_final: prev: {
  hello = prev.hello.overrideAttrs (_: { doCheck = false; });
}

# templates/rust/default.nix
{
  path = ./.;
  description = "A Rust project";
}
```

You get `overlays.no-check` and `templates.rust`. A plain `final: prev:` overlay is
exported as written. A template file can also be a function of
`{ lib, inputs, namespace }`.

Use `extraOverlays` for overlays from other flakes. They are added to every `pkgs` purr
builds and are not exported:

```nix
extraOverlays = [ inputs.rust-overlay.overlays.default ];
```

## Extra args

```nix
inputs.purr.lib.mkFlake {
  inherit inputs;
  src = ./.;
  extraArgs.deploymentTarget = "production";
}
```

```nix
# packages/myapp/default.nix
{ deploymentTarget, pkgs, ... }:
pkgs.writeText "myapp" "target: ${deploymentTarget}"
```

Packages, shells, checks, apps, templates, files in `hydraJobs/`, `outputsBuilder`,
system `specialArgs`, and home `extraSpecialArgs` all receive the `extraArgs` keys. When
a key clashes with one of purr's own, purr's value is used.
