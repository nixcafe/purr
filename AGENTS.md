# AGENTS.md

Engineering reference for `purr`, a directory-driven Nix flake framework with standalone (`mkFlake`) and `flake-parts` (`flakeModules.default`) front-ends.

## Repository layout

```text
flake.nix              # Public outputs: lib, flakeModules.default, templates, devShells, checks
flake-module.nix       # Compatibility entry point importing ./modules
lib.nix                # Public API (inputs.purr.lib.*) and single DI wiring point for lib/*
lib/
  args.nix             # purrArgs: merges extraArgs under purr's own keys
  autoModules.nix      # Per-system auto-discovery (autoModules, autoPackages, autoFormatter, overlays, templates)
  configs.nix          # NixOS / nix-darwin / Home Manager builders, Home Manager bridge, purrUsersOptionModule, perHostLib, homeLibFor
  evalProject.nix      # Shared lazy evaluation pipeline used by both mkFlake and modules/
  fs.nix               # Filesystem helpers (getDefaultNixFiles, listSubdirs)
  hydraJobs.nix        # Hydra job construction, output mirroring, system grouping
  meta.nix             # Static host metadata, system registry, lazy image extraction
  mkFlake.nix          # Standalone mkFlake front-end over evalProject
  modules.nix          # Pure path discovery (findModules, discoverModules, discoverSystems, discoverHomes, by-name)
  namespacedModules.nix# Module wrapping, stable keys, moduleKeys, deduplication, export/bundle construction
  purrLib.nix          # Project lib/ import and merge into nixpkgs lib
  resolveDir.nix       # <output>Dir auto-detection against conventional directory names
  resolveInput.nix     # Per-host input role resolution (nixpkgs, home-manager, nix-darwin)
  systems.nix          # defaultSystems, eachSystem, eachDefaultSystem
modules/               # flake-parts module (flakeModules.default)
  default.nix          # Imports the four modules below
  options.nix          # options.purr.* and internal _purr.project / _purr.perSystemOutputs
  flake-outputs.nix    # Maps _purr.project.flakeOutputs onto config.flake with type-only options.flake.* declarations
  per-system.nix       # Wires perSystem outputs and mkDefault _module.args.pkgs
  hydra-jobs.nix       # Wires config.flake.<purr.hydraJobs.as> with reserved-output guard and type-only option declaration
dev/
  flake.nix            # Dev shell (purr-test, formatters/linters) and checks (pre-commit, purr-tests), own flake.lock
tests/
  runner.nix           # Test runner and assertion helpers (mkSuite, test, assertEq, assertSubset, ...)
  helpers.nix          # Shared mocks and shims (mkMockInputs, mkMockNixpkgs, homeShim, mkFlakePartsEval, mkEvalModules)
  list-tests.nix       # Auto-discovers tests/unit/test-*.nix and tests/integration/test-*.nix
  report.nix           # Single pure eval producing full PASS/FAIL report (used by checks.purr-tests)
  run-one.nix          # Single-test evaluator invoked by run-tests.sh
  run-tests.sh         # Live per-test CLI runner with regex filtering
  unit/                # Unit suites per lib/*.nix (test-*.nix only)
  integration/         # harness.nix + test-*.nix: real evalModules tests over project/ and nested-project/
  fixtures/            # Single fixture tree whose root is a minimal project `src` for discovery tests
    entries/           # Host/home entry modules (with sibling meta.nix) for test-meta and test-configs
    empty/             # `{ }` module, also used as a project without conventional directories
template/
  default/             # Standalone mkFlake flake template
  flake-parts/         # flake-parts flake template
```

`flake.nix` keeps only `nixpkgs-lib` as a runtime input. `dev/flake.nix` owns dev/CI dependencies (`nixpkgs`, `git-hooks`) in its own lockfile and is bridged into root `devShells`/`checks` via `vendor/flake-compat`.

## Architectural invariants

### Single DI wiring point (`lib.nix`)

`lib.nix` takes `{ lib }`, imports every file under `lib/` with explicit dependency injection, and re-exports one flat attrset (`inputs.purr.lib.<name>` plus `lib.optionalAttrs`). Files in `lib/` are internal: never import `lib/*` directly from outside `lib.nix`. Keep `lib/modules.nix` and `lib/fs.nix` pure over paths without importing user files.

### Shared evaluation core (`lib/evalProject.nix`)

Both `lib/mkFlake.nix` and `modules/options.nix` translate their arguments into a single `evalProject` call and map the lazy result onto flake outputs.

- Everything returned by `evalProject` is lazy: no nixpkgs import, system config, or home config is forced until accessed.
- `mkFlake` owns per-system iteration (`eachSystem`) and transposes `{ <system>.<output> }` into `{ <output>.<system> }`.
- In flake-parts, `modules/options.nix` evaluates `evalProject` once into the internal read-only option `_purr.project`, and `perSystem` owns per-system iteration.
- `outputsBuilder` is deep-merged over auto-discovered per-system outputs via `recursiveUpdateUntil`, replacing derivations and non-attrset leaves whole rather than merging their attributes.

### Callables from option types: `lib.isFunction`

`types.functionTo` wraps functions into `{ __functor; __functionArgs; }` attrsets. Always check user-supplied callables (`inputsFor`, overlays, `meta.nix`, imported modules/packages/templates) with `lib.isFunction`, never `builtins.isFunction`.

### Flat 1-level module exports and `key` deduplication

`nixosModules`, `darwinModules`, and `homeModules` are flat 1-level attrsets (one key per top-level directory under `<modulesDir>/<type>/`), matching the flake schema and `flake-parts`. No deep nesting and no `_module.args.lib` injection from exported modules.

- `findModules` maps each immediate `<modulesDir>/<type>/<name>/` directory to every `default.nix` at or below it. `discoverModules` concatenates paths across `moduleTypes` directories (e.g. `modules/nixos/foo/` + `modules/shared/foo/` -> `nixosModules.foo`), deduplicated with `lib.unique`.
- `mkModuleKey { namespace ? null, id }` produces `"purr:<namespace>:<id>"` (empty namespace segment when `null`), keeping keys distinct across namespaces.
- `wrapModule` wraps path modules as `{ _file = toString p; key; imports = [ wrappedFn ]; }` and extends the module's `lib` argument with the namespace lib via `lib.extend` (falling back to `//`).
- **Outer-only `key` rule**: put `key` only on the outer wrapper attrset, never on the attrset returned by the inner wrapped function. The Nix module system deduplicates via `builtins.genericClosure` on `key`, so repeating the outer key on the inner module silently drops its `options` and `config`.
- Stable keys make modules reached through multiple paths evaluate once and allow `disabledModules = [ self.nixosModules.<name> ]` with `mkFlake`. Under `flake-parts`, `types.deferredModule` wraps exported modules so their `key` sits inside `imports`. Use `purr.lib.moduleKeys self.<kind>Modules.<name>` there: it strictly unwraps pure `{ _class?, _file?, imports }` wrappers with non-empty `imports`, deduplicates via `dedupeByKey`, and throws if any leaf lacks a `key` or path identity.
- `buildModuleExports` emits a single wrapped module or a keyed group (`group:<type>:<name>`) when a top-level name has multiple files, plus an auto-generated `default` bundle (`bundle:<type>:default`) unless the project authors its own `default`. `extraModulesWithLocal.<type>` is what hosts/homes import: `extraModules.<type>` (unless already bundled via `bundleModules && bundleExtraModules`) followed by `default`.

### `allSystems`, `pkgs`, and `options.flake` invariants in `modules/`

- `modules/flake-outputs.nix`: declares type-only `options.flake.<name>` (no `default` or `description`) only for keys present in `_purr.project.flakeOutputs`, so sibling modules can extend or declare the same outputs while absent outputs stay omitted. `flake.lib` is intentionally left undeclared so downstream flakes can define `options.flake.lib` with their own type and default.
- `modules/hydra-jobs.nix`: declares type-only `options.flake.${as}` only when `enabled && !asIsReserved`, and throws via `checkedAs` if `purr.hydraJobs.as` collides with a reserved flake output name. Reads per-system outputs through `config.allSystems.${system} or (config.perSystem system)`, falling back to `config._purr.perSystemOutputs` when `options ? allSystems` is false outside flake-parts. Never reads `config.flake`, which would infinitely recurse into `config.flake.<purr.hydraJobs.as>`.
- `modules/per-system.nix`: derives `hasNixpkgs` from `project.effectiveInputs ? nixpkgs`, never from the `pkgs` module argument. That keeps output keys and `_module.args.pkgs = lib.mkIf hasNixpkgs (lib.mkDefault purrPkgs)` independent of `_module.args.pkgs`.
- `lib/hydraJobs.nix`: groups system and home configs using `configSystems` and `homeSystems` metadata maps instead of reading `cfg.pkgs.system`, avoiding forced nixpkgs evaluation just to get a system string.

### Raw `inputs` vs `effectiveInputs` and `meta.roles`

- `inputsFor` (`null`, `{ inputs } -> inputs'`, or plain attrset) produces `effectiveInputs`.
- `effectiveInputs` only controls what purr builds `pkgs`, system/home configs, and the merged `lib` base from. Modules always receive the raw flake `inputs`.
- Per-host role selection lives under `meta.roles.<role>` (`nixpkgs`, `home-manager`, `nix-darwin`) and resolves against `effectiveInputs` via `lib/resolveInput.nix`:
  - Absent or `null` falls back to `"nixpkgs"`, `defaultHomeManager` (`home-manager` / `homeManager`), or `defaultNixDarwin` (`nix-darwin` / `darwin`).
  - Referencing a key absent from `effectiveInputs` throws. Keep any host-referenced input in the `inputsFor` result.
  - `buildSystemRegistry` probes `meta.roles.home-manager` silently (`warnReserved = false`) so hosts with a per-host `home-manager` role link homes even without a default `home-manager` input, while reserved-key warnings emit once via `metaInfo`. `evalProject` builds `systemRegistry` once and shares it between `buildSystemConfigs` and `buildHomeConfigs`.
  - `buildHomeConfigs` resolves `meta.roles.home-manager` per home from its linked host's `systemMeta`, falling back to `defaultHomeManager`.
- `perHostLib` re-merges each host's resolved nixpkgs `lib` (when real, checked via `nixpkgsLib ? attrNames`) with `importedPurrLib` so `lib`-derived metadata matches the host's `pkgs`. For homes, this per-host lib is exposed as `purr.lib`, while Home Manager's own evaluation `lib` stays on the global merged lib (`homeLibFor` extends via `lib.extend` so `lib.hm` and namespace survive Home Manager's own `extend`).

### Static host metadata (`meta`)

Resolved before any system or home evaluation (`lib/meta.nix`) without cycles:

1. Auto-generated keys: `name`, `host`, `arch`, `archFormat`, `format`, `isDarwin`, `isLinux`, `system`, `homes`. These are reserved. User overrides emit `lib.warn` once per host and are dropped.
2. `systems/<arch>-<format>/<name>/meta.nix`: attrset or function receiving the auto keys plus `host`, `inputs`, `lib`, `namespace`, and `extraArgs`.
3. `hosts.<name>.meta` (`hostsMeta` in `evalProject`): deep-merged over `meta.nix`. Referencing a nonexistent host throws.

Behavior keys: `images` (image formats driving `flake.images` and hydraJobs `images`), `deployable` (defaults to `images == [ ] || isDarwin`), and `roles` (per-host input keys). Everything else passes through as `purr.meta.<key>`.

- System modules receive `purr = { meta, systemMetas }`.
- Home modules receive `purr = { meta, systemMeta, systemMetas, lib }`. Standalone homes get `purr.meta` with `user`, `host`, `arch`, `archFormat`, `format`, `isDarwin`, `isLinux`, and `system`. Bridged homes get the same shape minus `user` (`bridgedHomeMeta`, since `extraSpecialArgs` is host-wide), with the full host meta in `purr.systemMeta`.

### Home Manager bridge (`purr.users.<user>.homeConfig`)

`purrUsersOptionModule` (keyed `"purr::purr-users-option"`) is imported on every NixOS/nix-darwin host alongside `unlinkedUsersModule` (which appends to `config.warnings` if `purr.users.<user>` has no linked home). It declares `options.purr.users.<user>.homeConfig` (`types.deferredModule`, default `{ }`) inside a `types.submodule`, allowing any NixOS/nix-darwin module to pass a full Home Manager module (attrset or function, with `imports`, `mkIf`, etc.).

When a host resolves a `home-manager` input and has matching `homes/<arch>-<format>/<user>@<host>` entries, `mkHomeManagerBridge` adds:

1. `purrUsersOptionModule` (deduplicated by key).
2. Home Manager's NixOS or Darwin module.
3. Bridge config setting `home-manager.{useGlobalPkgs, useUserPackages}` (`mkDefault true`), `home-manager.extraSpecialArgs`, and `home-manager.users.<user>.imports` (importing `extraHomeModules`, `config.purr.users.<user>.homeConfig or { }` directly as a module, auto-injected `user`/`home.username`/`home.homeDirectory`, and the home entry path).
4. On Linux, `users.users.<user>.isNormalUser = mkDefault true` for non-root linked homes.

Bridged homes do **not** pass `lib = homeLib` in `home-manager.extraSpecialArgs`: Home Manager evaluates bridged users via `types.submoduleWith`, where overriding `lib` drops `lib.hm` during option collection. Both standalone and bridged homes therefore expose the merged lib at `purr.lib`.

### Package auto-registration (`packagesToPkgs`)

When `packagesToPkgs` is true (default), `evalProject` builds `packagesOverlay = final: _: autoPackages ...` (each package wrapped with `lib.makeOverridable` so `.override` / `.overrideAttrs` work) and appends it to `sharedOverlays` (`overlays/` ++ `extraOverlays` ++ `[ packagesOverlay ]`). `packagesOverlay` must only reference `final`, never an outer `pkgs`. `mkPkgs` and standalone homes import nixpkgs with `sharedOverlays`, and systems receive `nixpkgs.overlays = sharedOverlays` at default priority (so host overlays concatenate).

## Testing and CI

### Commands

```bash
# Full CI gate (pre-commit hooks + purr-tests)
nix flake check

# Build full test report in one pure evaluation
nix build .#checks.x86_64-linux.purr-tests && cat result
nix log .#checks.x86_64-linux.purr-tests        # inspect failures

# Live per-test CLI runner (supports grep -E filter on "file :: group :: test")
./tests/run-tests.sh
./tests/run-tests.sh 'test-configs'
./tests/run-tests.sh 'hydraJobs.*mirror'
nix develop --command purr-test [pattern]

# Formatters and linters (enforced by checks.pre-commit)
nixfmt <files>
deadnix -L
statix check
```

### Writing tests

- Add `tests/unit/test-<name>.nix` or `tests/integration/test-<name>.nix`. `tests/list-tests.nix` discovers them automatically, with no registration step needed.
- Put fixtures under `tests/fixtures/`, never next to the suites. Avoid conventional directory names (`systems`, `hosts`, `packages`, ...) for new non-discovery subdirectories there: the root is a project `src`, and `test-resolveDir` asserts which ones it detects.
- Suites return `{ <groupName> = { tests = { "<test name>" = { expr = ...; expected = ...; }; }; }; }`. Prefer `mkSuite`, `test`, and assertion helpers (`assertEq`, `assertTrue`, `assertFalse`, `assertThrows`, `assertHasAttr`, `assertNoAttr`, `assertAttrNames`, `assertSubset`) from `tests/runner.nix` (re-exported by `tests/helpers.nix`).
- Use `tests/helpers.nix` for mocks:
  - `mkMockInputs { eval ? false, ... }`: default mocks return call args cheaply. Setting `eval = true` runs modules through real `lib.evalModules` against `systemShim` and `homeShim`.
  - `mkFlakePartsEval { modules, inputs }`: evaluates `./modules` against `flakePartsShim` (`systems`, `flake`, `perSystem`, `allSystems`).
  - `mkEvalModules { modules, shim, specialArgs }`: exercises exported module keys, `disabledModules`, and `lib.extend`.
- Test gotchas:
  - Never pass a nonexistent path to `builtins.readDir`, because path-existence errors escape `builtins.tryEval`.
  - Don't `==`-compare `lib`, functions, or large lazy attrsets. Assert keys, markers, `assertSubset`, or `lib.isFunction` / `builtins.isFunction` instead.
  - `imagesFromConfigs` expects `imageRecipes` (`{ <host> = { system; images; cfg = { config.system.build.images = ...; }; }; }`), not `nixosConfigurations`.

## Code style and conventions

- **Flake-parts idioms**: set `_file` on modules, guard config with `lib.mkIf`, use `lib.mkDefault` for user-overridable defaults, use `types.lazyAttrsOf types.raw` for unforced attrsets (`extraArgs`, `inputsFor`), and custom `overlayType` (`check = lib.isFunction`, `merge = lib.options.mergeOneOption`) so overlays avoid `functionTo` wrapping.
- **Formatting and linting**: run `nixfmt`, `deadnix -L`, and `statix check`. Keep `statix` clean (`statix.toml` disables `repeated_keys` and `manual_inherit`): use `_:` instead of `{ ... }:`, `inherit (x) y;` over `y = x.y;`, and one condition per line in multi-line `&&` / `||` chains.
- **Comments and dead code**: keep comments short and explain non-obvious invariants or reasons only. Leave no dead bindings or compatibility cruft.
- **Git workflow**: work on a feature branch off `main` (`feat/...`, `fix/...`, `refactor/...`, `chore/...`, `docs/...`), sign commits (`git commit -S`) with `type: description` messages in English, never force push, ask before pushing or merging, squash merge (`gh pr merge <n> --squash --delete-branch`), and ensure `nix flake check` passes before pushing or opening a PR.
