# API Reference

`inputs.purr.lib` is one flat attrset. `lib.nix` imports each file in `lib/`, passes its
dependencies in explicitly, and re-exports what they return. The files in `lib/` are
internal. Always go through `inputs.purr.lib`.

| Source | Exports |
|---|---|
| `lib/mkFlake.nix`, `lib/evalProject.nix` | `mkFlake` `evalProject` |
| `lib/args.nix`, `lib/systems.nix`, nixpkgs `lib` | `purrArgs` `defaultSystems` `eachSystem` `eachDefaultSystem` `optionalAttrs` |
| `lib/fs.nix` | `getDefaultNixFiles` `listSubdirs` |
| `lib/modules.nix` | `findModules` `discoverModules` `findModulesFlat` `findModulesLib` `findModulesByName` `validateByName` `loadModules` `collectModules` `discoverScopedDirs` `discoverSystems` `discoverHomes` |
| `lib/namespacedModules.nix` | `mkModuleKey` `dedupeByKey` `moduleKeys` `wrapModule` `wrapModuleSet` `deepMapAttrs` `buildModuleExports` |
| `lib/meta.nix` | `buildHostMeta` `buildMeta` `reservedMetaKeys` `buildSystemRegistry` `findMatchingHomes` `formatOutputKey` `parseArchFormat` `parseUserHost` `imagesFromConfigs` |
| `lib/resolveInput.nix` | `resolveRole` `defaultHomeManager` `defaultNixDarwin` |
| `lib/configs.nix` | `buildSystemConfigs` `buildHomeConfigs` `mkSpecialArgs` `perHostLib` `homeLibFor` `mkHomeManagerBridge` `purrUsersOptionModule` |
| `lib/resolveDir.nix` | `resolveDir` `resolveDirs` |
| `lib/purrLib.nix` | `buildImportedPurrLib` `mergePurrLib` `buildMergedLib` |
| `lib/autoModules.nix` | `autoModules` `autoPackages` `autoFormatter` `overlayModules` `templateModules` |
| `lib/hydraJobs.nix` | `buildHydraJobs` `configOutputs` `filterSystems` `hydraJobsFromDir` `mirrorOutputs` |

In the signatures, `name ? default` marks an optional argument.

## Flake builders

### `mkFlake`

```
mkFlake :: { inputs, src, ... } -> AttrSet
```

Returns a flake's full `outputs` attrset. Arguments it does not recognize are ignored.
Every parameter is listed in [mkFlake Usage](/mkflake).

### `evalProject`

```
evalProject :: {
  src, inputs,
  inputsFor ? null, namespace ? null, systems ? defaultSystems,
  nixpkgsConfig ? { }, extraArgs ? { }, outputsBuilder ? (_: { }),
  extraModules ? { }, extraOverlays ? [ ], packagesToPkgs ? true,
  bundleModules ? false, bundleExtraModules ? true, autoInject ? true,
  flattenLib ? false, hostsMeta ? { }, moduleTypes ? <default>,
  dirs ? { }, byName ? { }, templatesRecursive ? false, hydraJobs ? { },
} -> Project
```

The lazy evaluation that both `mkFlake` and `flakeModules.default` call. `dirs` holds
the `<output>Dir` overrides and `modulesDir`. If `dirs` has no `hydraJobsDir`,
`hydraJobs.dir` is used. `byName` takes flags for `packages`, `legacyPackages`,
`shells`, `checks`, and `apps`. Each attribute of the result is computed only when read.

| Attribute | Content |
|---|---|
| `effectiveInputs` | What `inputsFor` returned |
| `dirs` | The resolved `<output>Dir` names (`null` if missing) and `modulesDir` |
| `importedPurrLib`, `mergedLib` | The project lib (or `null`), and nixpkgs lib with the project lib merged in |
| `moduleArgs` | `purrArgs` with purr's keys filled in |
| `exportedModules`, `extraModulesWithLocal` | The `{ nixos, darwin, home }` exports, and the module lists hosts and homes import |
| `overlays`, `sharedOverlays`, `packagesOverlay` | Discovered overlays, the full list applied to every `pkgs`, and the packages overlay |
| `mkPkgs` | `system -> pkgs`, built from the effective `nixpkgs` |
| `templates` | Discovered templates |
| `discoveredSystems`, `discoveredHomes`, `systemConfigs`, `homeConfigs`, `homeSystems` | What discovery found, and the configurations built from it |
| `images` | `{ <host>.<format> = drv; }` |
| `flakeOutputs` | Outputs that do not depend on the system, with empty ones left out |
| `evalPerSystem`, `evalPerSystemOutputs` | `{ system, pkgs ? mkPkgs system } -> AttrSet`. The first is raw, the second is shaped for flake outputs |
| `evalHydraJobs` | `{ hydraSystems ?, perSystemOutputs ?, systemPkgs ? } -> AttrSet` |
| `hydraJobsConfig`, `inputs`, `namespace`, `src`, `systems` | The settings that were passed in |

## Arguments and systems

### `purrArgs`

```
purrArgs :: { extraArgs, inputs, namespace, lib } -> AttrSet
```

Computes `extraArgs // { inherit inputs namespace lib; }`, so purr's keys replace any
`extraArgs` key of the same name. Callers add `pkgs` and `system` themselves.

### `optionalAttrs`

```
optionalAttrs :: Bool -> AttrSet -> AttrSet
```

The function from nixpkgs `lib`, re-exported.

### `defaultSystems`

value

```nix
defaultSystems # => [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ]
```

### `eachSystem`

```
eachSystem :: [String] -> (String -> a) -> AttrSet a
```

### `eachDefaultSystem`

```
eachDefaultSystem :: (String -> a) -> AttrSet a
```

Same as `eachSystem defaultSystems`.

## Filesystem

These use builtins only and return sorted results. A missing directory is not an error.

### `getDefaultNixFiles`

```
getDefaultNixFiles :: Path -> [{ path :: Path; relPath :: Path; }]
```

Lists every `default.nix` in a directory and its subdirectories, in pre-order. `relPath`
is the directory that contains the file. Other `.nix` files are skipped. A directory
that does not exist gives `[ ]`.

### `listSubdirs`

```
listSubdirs :: Path -> [String]
```

Sorted names of the immediate subdirectories. A directory that does not exist gives
`[ ]`.

## Discovery

These functions only look at paths. They never import the files they find.

### `findModules`

```
findModules :: Path -> String -> AttrSet [Path]
```

`findModules parentDir type` takes each immediate subdirectory of `<parentDir>/<type>`
and lists every `default.nix` inside it, at any depth. A subdirectory with no
`default.nix` is left out.

```nix
findModules ./modules "nixos"
# => { net = [ .../net/default.nix .../net/vpn/default.nix ]; common = [ ... ]; }
```

### `discoverModules`

```
discoverModules :: Path -> AttrSet [String] -> AttrSet (AttrSet [Path])
```

For each kind in `moduleTypes`, runs `findModules` on every listed directory and joins
the lists for each name, in order and without repeats.

```nix
discoverModules ./modules { nixos = [ "nixos" "shared" ]; }
# => {
#   nixos = {
#     common = [ .../nixos/common/default.nix .../shared/common/default.nix ];
#   };
# }
```

### `findModulesFlat`

```
findModulesFlat :: Path -> String -> AttrSet Path
```

Returns `{ <name> = <parentDir>/<type>/<name>/default.nix; }`, one level deep only.

### `findModulesLib`

```
findModulesLib :: Path -> String -> AttrSet Path
```

Returns a nested attrset that follows the directory tree, with a `default.nix` path at
each leaf. The root `default.nix` is not included.

### `findModulesByName`

```
findModulesByName :: Path -> String -> AttrSet Path
```

Collects `<parentDir>/<type>/by-name/<shard>/<name>/package.nix` from every shard into
`{ <name> = path; }`.

### `validateByName`

```
validateByName :: Path -> String -> [{ name; shard; error; }]
```

Lists by-name packages that sit in the wrong shard or have no `package.nix`. The shard
has to be the first two characters of the name. An empty list means the tree is valid.

### `loadModules`

```
loadModules :: Path -> [Path]
```

Lists every `.nix` file in a directory and its subdirectories. Files come before
subdirectories. The directory has to exist.

### `collectModules`

```
collectModules :: AttrSet -> [Module]
```

Turns a nested attrset of modules into a flat list. Paths and functions count as
leaves. So does an attrset with any module attribute (`_class`, `_file`, `config`,
`disabledModules`, `imports`, `key`, `options`).

### `discoverScopedDirs`

```
discoverScopedDirs :: Path -> String -> AttrSet (AttrSet Path)
```

Maps `<parentDir>/<type>/<scope>/<name>/default.nix` to `{ <scope>.<name> = path; }`.

### `discoverSystems`

```
discoverSystems :: Path -> String -> AttrSet (AttrSet Path)
```

`discoverScopedDirs` applied to hosts. Returns `{ <arch>-<format>.<host> = path; }`.

### `discoverHomes`

```
discoverHomes :: Path -> String -> AttrSet (AttrSet Path)
```

`discoverScopedDirs` applied to homes. Returns
`{ <arch>-<format>."<user>@<host>" = path; }`.

## Module wrapping and keys

### `mkModuleKey`

```
mkModuleKey :: { namespace ? null, id } -> String
```

```nix
mkModuleKey { namespace = "cattery"; id = "group:nixos:net"; }
# => "purr:cattery:group:nixos:net"

mkModuleKey { id = "bundle:home:default"; }
# => "purr::bundle:home:default"
```

### `dedupeByKey`

```
dedupeByKey :: [Module] -> [Module]
```

For each key that can be read without evaluation (an attrset `key` or a path), keeps
the first module and drops later ones. Modules without such a key are all kept, in
their original order.

### `moduleKeys`

```
moduleKeys :: Module -> [({ key :: String; } | Path)]
```

Returns what `disabledModules` needs to remove a module. It steps through wrappers that
hold only `_class`, `_file`, and a non-empty `imports`, which is the shape of
flake-parts' `deferredModule` values. Throws if it reaches a leaf with no key and no
path.

```nix
disabledModules = inputs.purr.lib.moduleKeys inputs.self.nixosModules.net;
```

### `wrapModule`

```
wrapModule :: {
  namespace ? null, importedPurrLib ? null, inputs ? { }, key ? null,
} -> Module -> Module
```

| Input | Result |
|---|---|
| Path | `{ _file; key; imports = [ <wrapped function> ]; }`. The key comes from `mkModuleKey` unless you pass one |
| Function | The wrapped function. With an explicit `key`, `{ key; imports = [ ... ]; }` |
| Attrset | The same attrset with its `imports` wrapped and deduplicated. Gets a `key` if it has none |

The wrapped function passes through each argument the module declares, reading
`config._module.args` when the module system lacks one. It always sets `inputs`,
`namespace`, and `lib`, where `lib` has the project lib added through `lib.extend`. The
key is set on the outer wrapper and nowhere else.

### `wrapModuleSet`

```
wrapModuleSet :: {
  namespace ? null, importedPurrLib ? null, inputs ? { },
} -> AttrSet Module -> AttrSet Module
```

Applies `wrapModule` to each module in a flat set. If `namespace` and `importedPurrLib`
are both `null`, the set is returned as is.

### `deepMapAttrs`

```
deepMapAttrs :: (a -> b) -> AttrSet -> AttrSet
```

Applies a function to every leaf of a nested attrset. Functions, functors, and attrsets
with `imports`, `options`, or `config` are treated as leaves.

### `buildModuleExports`

```
buildModuleExports :: {
  discovered, extraModules ? { }, namespace ? null, importedPurrLib ? null,
  inputs ? { }, bundleModules ? false, bundleExtraModules ? true,
} -> { modules; extraModulesWithLocal; }
```

Builds `modules.<type>.<name>` from a `discoverModules` result. Each name is either the
wrapped module or a group with the key `group:<type>:<name>`. A `default` bundle with
the key `bundle:<type>:default` is added unless the project has its own `default`.
`extraModulesWithLocal.<type>` is the list that hosts and homes import. See
[Module System](/modules#export-shapes-and-keys).

## Host meta

### `buildHostMeta`

```
buildHostMeta :: {
  name, sysModule, autoMeta, inputs,
  lib ? <nixpkgs lib>, namespace ? null, extraArgs ? { }, hostsMeta ? { },
  warnReserved ? true,
} -> { meta; deployable; images; }
```

Merges `autoMeta`, the `meta.nix` beside `sysModule`, and `hostsMeta.<name>`. Reserved
keys are dropped, with a warning unless `warnReserved = false`. Also checks `images` and
computes `deployable`.

### `buildMeta`

Another name for `buildHostMeta`.

### `reservedMetaKeys`

value

```nix
reservedMetaKeys
# => [
#   "name" "host" "arch" "archFormat" "format"
#   "isDarwin" "isLinux" "system" "homes"
# ]
```

### `buildSystemRegistry`

```
buildSystemRegistry :: {
  discoveredSystems, discoveredHomes, inputs,
  effectiveInputs ? null, namespace ? null, extraArgs ? { }, hostsMeta ? { },
  lib ? <nixpkgs lib>,
} -> { hostMeta :: [HostRecord]; registry :: AttrSet; }
```

Computes the meta of every host without evaluating any configuration. Modules see
`registry` as `purr.systemMetas`. Each record has the system, the output key,
`deployable`, `images`, `matchingHomes` (present only if a Home Manager role resolves),
and `meta`. Throws if `hostsMeta` names a host that does not exist.

### `findMatchingHomes`

```
findMatchingHomes :: AttrSet -> String -> [{ user; path; }]
```

Finds the `<user>@<host>` homes for one host, looking in every `<arch>-<format>`
directory.

### `formatOutputKey`

```
formatOutputKey :: String -> String
```

Maps `"linux"` to `"nixosConfigurations"` and `"darwin"` to `"darwinConfigurations"`.
Any other format throws.

### `parseArchFormat`

```nix
parseArchFormat "x86_64-linux" # => { arch = "x86_64"; format = "linux"; }
```

Returns `{ arch = null; format = null; }` if the input does not parse.

### `parseUserHost`

```nix
parseUserHost "alice@server" # => { user = "alice"; host = "server"; }
```

Returns `{ user = null; host = null; }` if the input does not parse.

### `imagesFromConfigs`

```
imagesFromConfigs :: AttrSet -> [String] | null -> AttrSet
```

Takes `imageRecipes` (`{ <host> = { system; images; cfg; }; }`) and returns
`{ <host>.<format> = cfg.config.system.build.images.<format>; }`, filtered by system.
The attribute names come from the declared formats, so listing the images does not
force any configuration.

## Input roles

### `resolveRole`

```
resolveRole :: { effectiveInputs, key, context } -> Input
```

Returns `effectiveInputs.<key>`. Throws if `key` is not a string or is not in
`effectiveInputs`. The error message includes `context`, for example
`"host 'server'"`.

### `defaultHomeManager`

```
defaultHomeManager :: AttrSet -> String | null
```

Returns `"home-manager"` if present, else `"homeManager"` if present, else `null`.

### `defaultNixDarwin`

```
defaultNixDarwin :: AttrSet -> String | null
```

Returns `"nix-darwin"` if present, else `"darwin"` if present, else `null`.

## Configurations

### `buildSystemConfigs`

```
buildSystemConfigs :: {
  discoveredSystems, discoveredHomes, inputs,
  effectiveInputs ? null, namespace ? null, nixpkgsConfig ? { }, extraModules ? { },
  extraArgs ? { }, hostsMeta ? { }, autoInject ? true, lib ? <nixpkgs lib>,
  importedPurrLib ? null, sharedOverlays ? [ ], systemRegistry ? null,
} -> { nixosConfigurations ?; darwinConfigurations ?; configSystems; imageRecipes; }
```

Builds each deployable host using its roles, the `purr` specialArgs, and the Home
Manager bridge. hydraJobs uses `configSystems` to map hosts to systems.
`imageRecipes` is the input for `imagesFromConfigs`. Pass a `systemRegistry` you
already built and host meta is not computed a second time.

### `buildHomeConfigs`

```
buildHomeConfigs :: {
  discoveredHomes, inputs,
  discoveredSystems ? { }, effectiveInputs ? null, namespace ? null,
  nixpkgsConfig ? { }, extraModules ? { }, extraArgs ? { }, hostsMeta ? { },
  autoInject ? true, lib ? <nixpkgs lib>, importedPurrLib ? null,
  sharedOverlays ? [ ], systemRegistry ? null,
} -> AttrSet
```

Builds standalone `homeManagerConfiguration`s, keyed `"<user>@<host>"`. Each home uses
the `nixpkgs` and `home-manager` roles of its host. A home with no Home Manager input
that resolves is skipped.

### `mkSpecialArgs`

```
mkSpecialArgs :: { extraArgs, inputs, namespace, lib, purr, system, host } -> AttrSet
```

`purrArgs` with `host`, `purr`, and `system` added. Systems use it as `specialArgs`.
Standalone homes start their `extraSpecialArgs` from it.

### `perHostLib`

```
perHostLib :: { effectiveInputs, meta, importedPurrLib, namespace, lib } -> AttrSet
```

Merges the lib of the host's `nixpkgs` role with the project lib again. If that input is
missing, or its lib is not a real nixpkgs lib, returns `lib`.

### `homeLibFor`

```
homeLibFor :: HomeManagerInput -> Lib -> Lib
```

Adds `hm` from the Home Manager input with `lib.extend`, or `//` if `extend` is missing.
The namespace and `lib.hm` are still there after Home Manager calls `extend` itself.

### `mkHomeManagerBridge`

```
mkHomeManagerBridge :: {
  format, isDarwin, matchingHomes, hmInput, homeLib, extraArgs,
  extraHomeModules, inputs, namespace, system, systemName, purr,
} -> [Module]
```

Returns `[ ]` when there are no matching homes. Otherwise returns
`purrUsersOptionModule`, Home Manager's NixOS or Darwin module, and the bridge config.
On Linux it also sets `users.users.<user>.isNormalUser`. See
[Systems & Homes](/systems-homes#what-the-bridge-adds).

### `purrUsersOptionModule`

module

Declares `options.purr.users.<user>.homeConfig` (`types.deferredModule`, default `{ }`).
Its key is `"purr::purr-users-option"`. Every NixOS and nix-darwin host imports it.

## Directory resolution

### `resolveDir`

```
resolveDir :: Path -> String | null -> [String] -> String | null
```

Returns the explicit name if one is set. Otherwise returns the first candidate that
exists under `src`, or `null` if none does.

### `resolveDirs`

```
resolveDirs :: Path -> AttrSet -> AttrSet
```

Resolves `appsDir`, `checksDir`, `formatterDir`, `homesDir`, `hydraJobsDir`,
`legacyPackagesDir`, `libDir`, `overlaysDir`, `packagesDir`, `shellsDir`, `systemsDir`,
and `templatesDir`. A setting that is not given is treated as `null`.

## Project lib

### `buildImportedPurrLib`

```
buildImportedPurrLib :: { src, libDir, namespace, inputs, flattenLib } -> AttrSet | null
```

Imports `<src>/<libDir>` as a fixpoint. Files that are functions get
`{ inputs, namespace, lib }`, and that `lib` already contains the lib being built.
Returns `null` if `libDir` is `null`.

### `mergePurrLib`

```
mergePurrLib :: AttrSet -> AttrSet | null -> String | null -> AttrSet
```

Merges the project lib into a base lib, under `namespace` if one is set. Uses `extend`
if the base has it, and `//` if not. With a `null` project lib, returns the base as is.

### `buildMergedLib`

```
buildMergedLib :: { effectiveInputs, lib, importedPurrLib, namespace } -> AttrSet
```

Runs `mergePurrLib` on `effectiveInputs.nixpkgs.lib` if it exists, and on `lib` if not.

## Auto-discovery

The per-system helpers share one context argument:
`{ src, dir, pkgs, system ? null, purrLib, namespace, inputs, extraArgs ? { }, byName ? false }`.
`dir` is relative to `src`. Setting it to `null` turns discovery off. `system` is passed
to the discovered files as is. When it is `null`, purr reads
`pkgs.stdenv.hostPlatform.system` instead of the deprecated `pkgs.system`.

### `autoModules`

```
autoModules :: Context -> AttrSet
```

Imports each `<dir>/<name>/default.nix`, plus `by-name` entries when `byName` is set.
Files that are functions get every attribute of `pkgs`, the `extraArgs` keys, and
`{ pkgs, system, lib, inputs, namespace }`.

### `autoPackages`

```
autoPackages :: Context -> AttrSet
```

`autoModules`, with each function wrapped in `lib.makeOverridable` so that `.override`
and `.overrideAttrs` work.

### `autoFormatter`

```
autoFormatter :: Context -> Derivation | null
```

Imports `<dir>/default.nix` with the per-system arguments. Returns `null` if the file
is missing.

### `overlayModules`

```
overlayModules :: { src, dir } -> AttrSet Overlay
```

A plain `final: prev:` overlay is returned as is. An overlay that returns yet another
function is normalized.

### `templateModules`

```
templateModules :: {
  src, dir, purrLib, namespace, inputs,
  recursive ? false, extraArgs ? { },
} -> AttrSet
```

Reads the immediate subdirectories, or the whole nested tree if `recursive = true`.
Templates that are functions get `purrArgs`, without `pkgs`.

## Hydra CI

### `filterSystems`

```
filterSystems :: AttrSet -> [String] | null -> AttrSet
```

Keeps only the listed systems in an attrset keyed by system. With `null`, keeps them
all.

### `mirrorOutputs`

```
mirrorOutputs :: AttrSet -> [String] -> [String] | null -> AttrSet
```

`mirrorOutputs outputs names systems` copies `outputs.<name>.<system>` for each name.
Systems and names that end up empty are removed.

### `configOutputs`

```
configOutputs :: {
  systemConfigs, names,
  homeConfigs ? { }, systems ? null, homeSystems ? { },
} -> AttrSet
```

Builds `<kind>.<system>.<name>` jobs. NixOS hosts give `config.system.build.toplevel`,
darwin hosts give `system`, and homes give `activationPackage`. Grouping uses
`configSystems` and `homeSystems`, so no configuration is evaluated to find its system.

### `hydraJobsFromDir`

```
hydraJobsFromDir :: {
  src, dir, systemPkgs, purrLib, namespace, inputs,
  systems ? null, extraArgs ? { },
} -> AttrSet
```

Maps `<src>/<dir>/<group>/<job>/default.nix` to `<group>.<system>.<job>`. A job that
returns `null` or throws is skipped. With `systems = null`, every system in
`systemPkgs` is used.

### `buildHydraJobs`

```
buildHydraJobs :: {
  src, systemPkgs, perSystemOutputs, systemConfigs, purrLib, namespace, inputs,
  hydraJobsDir ? null, hydraSystems ? null, hydraJobsInclude ? null,
  hydraJobsExtra ? { },
  homeConfigs ? { }, homeSystems ? { }, extraArgs ? { },
} -> AttrSet
```

Merges, in order, directory jobs, mirrored per-system outputs, configurations,
`images`, and `hydraJobsExtra` with `recursiveUpdate`. A later layer overrides an
earlier one. With `hydraJobsInclude = null`, the outputs to mirror are chosen
automatically. See [hydraJobs](/hydrajobs).
