# Directory Structure

purr looks up each output directory under the project `src`. A missing directory means
that output is not produced. Discovery works on paths alone. A file is imported only
when an output that depends on it is read.

## Layout

:::file-tree
* +src
  * flake.nix
  * +lib → lib.myproject, merged into every module's lib
    * default.nix → lib.myproject.\* (root attrs)
    * +keys
      * default.nix → lib.myproject.keys
  * +modules
    * +nixos
      * +net → nixosModules.net
        * default.nix
        * helpers.nix not discovered, import it from default.nix
        * +vpn
          * default.nix → grouped into nixosModules.net
    * +darwin
      * +dock
        * default.nix → darwinModules.dock
    * +shared
      * +users
        * default.nix → nixosModules.users and darwinModules.users
    * +home
      * +git
        * default.nix → homeModules.git
  * +packages
    * +known-hosts
      * default.nix → packages.system.known-hosts and pkgs.known-hosts
    * +by-name
      * +co
        * +cowsay
          * package.nix → only with packagesByName
  * +legacyPackages
    * +hello
      * default.nix → legacyPackages.system.hello
  * +shells
    * +default
      * default.nix → devShells.system.default
  * +checks
    * +lint
      * default.nix → checks.system.lint
  * +apps
    * +serve
      * default.nix → apps.system.serve
  * +formatters
    * default.nix → formatter.system
  * +overlays
    * +custom
      * default.nix → overlays.custom
  * +templates
    * +rust
      * default.nix → templates.rust
  * +hydraJobs
    * +build
      * +hello
        * default.nix → hydraJobs.build.system.hello
  * +systems
    * +x86_64-linux
      * +server
        * default.nix → nixosConfigurations.server
        * meta.nix optional host meta
    * +aarch64-darwin
      * +macbook
        * default.nix → darwinConfigurations.macbook
  * +homes
    * +x86_64-linux
      * +alice@server
        * default.nix → homeConfigurations."alice@server"
:::

In the tree, `system` means one entry of `systems`, for example `x86_64-linux`.

## Directory resolution

Each `<output>Dir` setting takes a directory name. With the default `null`, purr checks
the candidates below in order and picks the first one present under `src`. If none is
present, the output is left out.

| Output | Setting | Candidates, in order |
|---|---|---|
| Project lib | `libDir` | `lib` |
| Packages | `packagesDir` | `packages` |
| Legacy packages | `legacyPackagesDir` | `legacyPackages` |
| Dev shells | `shellsDir` | `shells`, `devShells` |
| Checks | `checksDir` | `checks` |
| Apps | `appsDir` | `apps` |
| Formatter | `formatterDir` | `formatters`, `formatter` |
| Overlays | `overlaysDir` | `overlays` |
| Templates | `templatesDir` | `templates` |
| Systems | `systemsDir` | `systems`, `hosts` |
| Homes | `homesDir` | `homes` |
| Hydra jobs | `hydraJobs.dir` | `hydraJobs` |
| Modules | `modulesDir` | No detection. A plain name that defaults to `"modules"` |

To use a different name, set it:

:::code-group
```nix [mkFlake]
inputs.purr.lib.mkFlake {
  inherit inputs;
  src = ./.;
  shellsDir = "devshells";
  systemsDir = "machines";
  hydraJobs.dir = "ci";
}
```

```nix [flake-parts]
purr = {
  enable = true;
  src = ./.;
  shellsDir = "devshells";
  systemsDir = "machines";
  hydraJobs.dir = "ci";
};
```
:::

## Discovery rules per directory

| Directory | Rule |
|---|---|
| `modules/<type>/` | Each immediate subdirectory is one export, made of every `default.nix` inside it. Other `.nix` files are skipped |
| `lib/` | The root `default.nix` and every nested `default.nix`. Nested by directory, or merged flat with `flattenLib = true` |
| `packages/`, `legacyPackages/`, `shells/`, `checks/`, `apps/` | `<dir>/<name>/default.nix` is output `<name>`. `packages/` and `legacyPackages/` can also read `by-name/<shard>/<name>/package.nix` |
| `formatters/` | `<dir>/default.nix` only |
| `overlays/` | `<dir>/<name>/default.nix` is `overlays.<name>` |
| `templates/` | Immediate subdirectories that hold a `default.nix`. Nested ones too with `templatesRecursive = true` |
| `hydraJobs/` | `<group>/<job>/default.nix` |
| `systems/` | `<arch>-<format>/<name>/default.nix`, plus `meta.nix` beside it if present |
| `homes/` | `<arch>-<format>/<user>@<host>/default.nix` |

For systems and homes, `<format>` is `linux` or `darwin`. Any other value throws.

Per-system files (`packages/`, `legacyPackages/`, `shells/`, `checks/`, `apps/`,
`formatters/`, and `hydraJobs/`) get a `system` argument with the system string purr is
building for. Reading it does not evaluate `pkgs`. Use it instead of `pkgs.system`, which
nixpkgs has deprecated:

```nix
# shells/default/default.nix
{ inputs, pkgs, system, ... }:
pkgs.mkShell {
  packages = [ inputs.agenix.packages.${system}.default ];
}
```

See [Per-system arguments](/mkflake#per-system-arguments) for the details.

### Module grouping

Exports are one level deep. `modules/nixos/services/openssh/default.nix` belongs to
`nixosModules.services`. There is no `nixosModules.services.openssh`. If you want
`openssh` as its own export, move it to `modules/nixos/openssh/`. More in
[Module System](/modules#discovery).

### by-name layout

Set `packagesByName = true` and `packages/by-name/<shard>/<name>/package.nix` becomes
`packages.<system>.<name>`. The shard is the first two characters of the name.
`validateByName` lists packages filed under the wrong shard or missing `package.nix`:

```nix
inputs.purr.lib.validateByName ./. "packages"
# => [ ]
# => [ { name = "badshard"; shard = "xx"; error = "shard mismatch: ..."; } ]
```
