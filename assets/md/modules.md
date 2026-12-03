# Module System

Modules under `modules/` are exported as `nixosModules`, `darwinModules`, and
`homeModules`. Each top-level directory gives one attribute, with no nesting, which is
the shape the flake schema and flake-parts expect. Every wrapper has a fixed `key`. If a
module is imported along several paths, the module system still evaluates it only once.

## From directories to keyed exports

```mermaid
flowchart TD
  net["nixos/net/ and nixos/net/vpn/"]
  common["nixos/common/ and shared/common/"]
  enet["nixosModules.net"]
  ecommon["nixosModules.common"]
  def["nixosModules.default"]
  host["every NixOS host"]

  net --> enet
  common --> ecommon
  enet --> def
  ecommon --> def
  def --> host
```

Each export carries a stable `key`. The `default` bundle imports every export, and every
host imports the bundle. If a host also imports `nixosModules.net` directly, the module
system sees the same key twice and evaluates it once.

## Discovery

For each immediate subdirectory of `<modulesDir>/<type>/`, `findModules` collects every
`default.nix` inside it, at any depth. The list is in pre-order. A directory's own
`default.nix` is listed before those in its subdirectories, and siblings are sorted by
name.

```
modules/
├── nixos/
│   ├── net/
│   │   ├── default.nix         → nixosModules.net
│   │   ├── firewall.nix        (helper, not discovered)
│   │   └── vpn/default.nix     → also imported by nixosModules.net
│   └── common/default.nix      → nixosModules.common
├── shared/
│   └── common/default.nix      → nixosModules.common and darwinModules.common
├── darwin/
│   └── dock/default.nix        → darwinModules.dock
└── home/
    └── git/default.nix         → homeModules.git
```

* Only files named `default.nix` are picked up. Any other `.nix` file is a helper, and a
  `default.nix` has to import it.
* If a top-level directory has no `default.nix` anywhere inside, it produces no export.
* `discoverModules` walks every directory listed for a kind, in `moduleTypes` order,
  joins the paths found under the same name, and drops repeats with `lib.unique`. That
  is how `nixos/common/` and `shared/common/` both end up in `nixosModules.common`.

:::warning[Do not import nested directories by hand]
Nested `default.nix` files are already part of the group. If the parent `default.nix`
also has `./vpn` in its `imports`, the module system sees the same file a second time
under another identity and evaluates it twice. The usual result is an error about a
duplicate option declaration or conflicting definitions.
:::

### Module types

`moduleTypes` maps each output kind to the subdirectories it reads:

| Kind | Default directories | Output |
|---|---|---|
| `nixos` | `nixos/`, `shared/` | `nixosModules` |
| `darwin` | `darwin/`, `shared/` | `darwinModules` |
| `home` | `home/` | `homeModules` |

If you set `moduleTypes`, your value replaces the default as a whole. List every kind
you want to keep:

```nix
moduleTypes = {
  nixos = [ "nixos" "shared" "nixos-musl" ];
  darwin = [ "darwin" "shared" ];
  home = [ "home" ];
};
```

Only `nixos`, `darwin`, and `home` turn into flake outputs and get imported by hosts and
homes. A listed directory that does not exist is skipped.

## Export shapes and keys

Each top-level name gives one export:

| Discovered files | Export | `key` |
|---|---|---|
| One `default.nix` | The wrapped module | `purr:<namespace>:<path>` |
| Several `default.nix` | A group that imports each wrapped file | `purr:<namespace>:group:<type>:<name>` |
| Generated `default` | A bundle that imports every export | `purr:<namespace>:bundle:<type>:default` |

All keys come from `mkModuleKey { namespace, id }`. With `namespace = null` the
namespace segment is empty, as in `purr::bundle:nixos:default`. Keys from two different
namespaces cannot collide.

purr wraps modules when `namespace` is set or the project has a `lib/`. If neither is
true, a one-file export is the bare path, and the module system uses that path as its
identity. Groups and the `default` bundle always have a key.

:::details[Why the key sits only on the outer wrapper]
A wrapped path module looks like `{ _file; key; imports = [ <wrapped function> ]; }`.
The module system removes duplicates by running `builtins.genericClosure` over `key`.
Suppose the module returned by the inner function carried the outer key as well. The
module system would think it had already seen it, and would drop its `options` and
`config` with no error. That is why purr sets `key` on the outer attrset and nowhere
else.
:::

### What a wrapped module receives

`wrapModule` fills each argument the module asks for from the module system. If an
argument is missing there, it reads `config._module.args`, so arguments such as `user`
still work. Three arguments are always set by purr:

* `inputs` comes from the flake that defines the module. A module can use its own
  flake's inputs even after another flake imports it.
* `namespace` is the defining flake's namespace.
* `lib` is the consumer's `lib` plus the project lib, merged with `lib.extend`. The
  namespace stays in place if something calls `extend` again later. When `lib` has no
  `extend`, purr merges with `//`.

Attrset modules keep their own fields. purr wraps the entries in their `imports` and
removes duplicates by key.

### Exported modules outside purr

Hosts and homes that purr builds get a `purr` argument with host metadata. Flakes that
import your exported modules without purr do not have it. Give the argument a default
and the module evaluates in both places:

```nix
# modules/nixos/net/default.nix
{ lib, purr ? { }, ... }:
let
  host = purr.meta.host or "localhost";
in
{
  networking.hostName = lib.mkDefault host;
}
```

When a module declares `purr ? { }` and there is no `purr` special argument, the wrapper
leaves the argument out so that the default applies. It does not fall back to
`config._module.args.purr`, which would fail outside purr and recurse inside `imports`.
A module written as `args: ...` can read `args.purr or { }` the same way.

A module that takes `purr` without a default still needs it. Outside purr, pass it
through `specialArgs`, for example `specialArgs.purr.meta = { host = "server"; }`.

## The `default` bundle

Each kind has a generated `default` export that imports all the others. It exists even
when the kind has no modules yet. Create `modules/<type>/default/` to use your own
module in its place.

```nix
# consumer flake
{ inputs, ... }:
{
  imports = [ inputs.myflake.nixosModules.default ];
}
```

Inside the same project, each host and home imports `extraModules.<type>` first and the
`default` bundle second. Every discovered module is therefore already imported, and you
do not have to list them.

`bundleModules` and `bundleExtraModules` control whether `extraModules` go inside the
bundle:

| `bundleModules` | `bundleExtraModules` | `default` bundle contains | Hosts and homes import |
|---|---|---|---|
| `false` (default) | any | discovered modules | `extraModules.<type>`, then `default` |
| `true` | `true` (default) | discovered modules and `extraModules.<type>` | `default` |
| `true` | `false` | discovered modules | `extraModules.<type>`, then `default` |

## Disabling a module

Because keys do not change, a host or a consuming flake can remove an exported module
with `disabledModules`. What you pass depends on the front-end. flake-parts types
`flake.nixosModules.<name>` as `types.deferredModule`, and that type wraps the value in
`{ _file; imports = [ ... ]; }` without a key.

:::code-group
```nix [mkFlake]
# systems/x86_64-linux/server/default.nix
{ inputs, ... }:
{
  # Exports are the raw keyed modules.
  disabledModules = [ inputs.self.nixosModules.net ];
}
```

```nix [flake-parts]
# systems/x86_64-linux/server/default.nix
{ inputs, ... }:
{
  # Unwraps the deferredModule wrapper down to purr's keys.
  disabledModules = inputs.purr.lib.moduleKeys inputs.self.nixosModules.net;
}
```
:::

`moduleKeys` steps through wrappers that hold nothing but `_class`, `_file`, and a
non-empty `imports`. It returns the `{ key = ...; }` attrsets or paths it finds, with
repeats removed. If it reaches a module that has neither a key nor a path, it throws.
Otherwise part of the module could stay enabled without anyone noticing.

:::tip
Call `inputs.purr.lib.moduleKeys`. Do not use `purr.lib` for this. In host and home
modules, the `purr` argument holds purr's metadata, and in homes `purr.lib` is the
merged project lib.
:::

## Namespace

With `namespace` set, every module gets it as an argument. Put your options under
`config.<namespace>.*`:

```nix
# modules/nixos/net/default.nix
{ config, lib, namespace, ... }:
let
  cfg = config.${namespace}.net;
in
{
  options.${namespace}.net.enable = lib.mkEnableOption "network defaults";
  config = lib.mkIf cfg.enable { networking.firewall.enable = true; };
}
```

## Module arguments

Arguments depend on where the file lives:

| Directory | Arguments |
|---|---|
| `lib/` | `{ lib, inputs, namespace }` |
| `modules/` | The consumer's module arguments. Wrapped modules also get `inputs`, `namespace`, and the extended `lib` |
| `packages/`, `legacyPackages/`, `shells/`, `checks/`, `apps/`, `formatters/` | Every attribute of `pkgs`, plus `{ pkgs, system, lib, inputs, namespace }` |
| `hydraJobs/` | `{ pkgs, system, lib, inputs, namespace }` |
| `overlays/` | `final: prev:` |
| `templates/` | `{ lib, inputs, namespace }` (no `pkgs`) |
| `systems/` | Module arguments plus `{ lib, inputs, namespace, purr, system, host }` |
| `homes/` (standalone) | Module arguments plus `{ lib, inputs, namespace, purr, system, host, user }` |
| `homes/` (bridged) | Module arguments plus `{ inputs, namespace, purr, system, host }`. `user` arrives through `_module.args` |
| `meta.nix` | Auto meta plus `{ host, inputs, lib, namespace, extraArgs }` |

The `extraArgs` keys are passed to every row except `lib/`, `overlays/`, `modules/`, and
`meta.nix`. If a key clashes, purr's value is used. The `purr` argument is described in
[Systems & Homes](/systems-homes#purr-metadata).

Per-system files receive every attribute of `pkgs` as an argument. A package can
therefore take a sibling package by name: `{ hello, ... }: hello.override { ... }`. NixOS
and Home Manager modules use `pkgs.<name>`. See [Packages](/mkflake#packages).

## Project lib

If `src` has a `lib/` directory, its contents are merged into `lib` for every module,
package, shell, check, app, template, formatter, and host:

```nix
# lib/default.nix
{ lib, inputs, namespace }:
{
  mkPort = n: { port = n; open = true; };
}
```

```nix
# lib/keys/default.nix
{ lib, ... }:
{
  generate = hosts: lib.concatMapStringsSep "\n" (h: "${h.name} ${h.key}") hosts;
}
```

```nix
# packages/known-hosts/default.nix
{ pkgs, lib, namespace, ... }:
pkgs.writeText "known-hosts" (lib.${namespace}.keys.generate [ ])
```

* purr imports each `default.nix` under `lib/`. A file that is a function is called with
  `{ inputs, namespace, lib }`. That `lib` already holds the project lib being built, so
  files can use each other's definitions, lazily. A file that is an attrset is used as
  written.
* Subdirectories become nested attributes. `lib/keys/default.nix` is
  `lib.<namespace>.keys`. With `flattenLib = true`, all files are merged straight into
  `lib.<namespace>`, and a later path overrides an earlier one.
* `lib/default.nix` at the root can sit next to subdirectory files.
* If `namespace` is `null`, the project lib goes into the top level of `lib`.

Other flakes can use the project lib through the `lib.<namespace>` output, or `lib`
when there is no namespace.

## Extra modules

`extraModules` adds modules from other flakes to every host and home of a kind:

```nix
extraModules = {
  nixos = [
    inputs.disko.nixosModules.default
    inputs.sops-nix.nixosModules.sops
  ];
  home = [ inputs.my-home-modules.homeModules.default ];
};
```

purr does not wrap these modules. They are not exported either, unless `bundleModules`
puts them in the `default` bundle.
