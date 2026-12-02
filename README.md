<h1 align="center">purr</h1>
<p align="center">
  Directory-driven Nix flake framework built around namespaces, flat modules, and lazy evaluation.
</p>

<p align="center">
  <a href="https://flakehub.com/flake/nixcafe/purr"><img src="https://img.shields.io/badge/FlakeHub-nixcafe%2Fpurr-blue?logo=nixos" alt="FlakeHub" /></a>
  <a href="https://purr.nixcafe.org"><img src="https://img.shields.io/badge/docs-purr.nixcafe.org-8b5cf6" alt="Documentation" /></a>
  <a href="https://github.com/nixcafe/purr/blob/main/LICENSE"><img src="https://img.shields.io/badge/license-CC0--1.0-brightgreen" alt="License" /></a>
</p>

<p align="center">
  <a href="#quick-start">Quick Start</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#layout">Layout</a> ·
  <a href="#docs">Docs</a> ·
  <a href="#development">Development</a>
</p>

---

purr turns a conventional project directory into a complete Nix flake without hand-wired boilerplate. Its only runtime dependency is `nixpkgs-lib` (~2 MB), evaluation stays lazy until an output is accessed, and one shared core powers both standalone `mkFlake` and `flake-parts`.

## Architecture

Both `mkFlake` and `flakeModules.default` delegate to the shared lazy `evalProject` core. No `nixpkgs` import, host configuration, or home configuration is forced until an output attribute is accessed.

```mermaid
flowchart LR
  subgraph src ["Project Layout (src)"]
    direction TB
    d_sys["systems/ & homes/"]
    d_mod["modules/"]
    d_pkg["packages/ & overlays/"]
    d_lib["lib/"]
    d_per["shells/, checks/, apps/\nformatters/, templates/"]
    d_ci["hydraJobs/"]
  end

  subgraph core ["purr Core"]
    direction TB
    eval["evalProject\n(lazy evaluation core)"]
    fe["mkFlake\nor flake-parts"]
    eval --> fe
  end

  subgraph out ["Flake Outputs"]
    direction TB
    o_cfg["nixosConfigurations\ndarwinConfigurations\nhomeConfigurations, images"]
    o_mod["nixosModules\ndarwinModules\nhomeModules"]
    o_pkg["packages + packagesOverlay\noverlays.*"]
    o_lib["lib.{namespace}.*"]
    o_per["devShells, checks, apps\nformatter, templates"]
    o_ci["hydraJobs.* (opt-in)"]
  end

  d_sys --> eval
  d_mod --> eval
  d_pkg --> eval
  d_lib --> eval
  d_per --> eval
  d_ci --> eval

  fe --> o_cfg
  fe --> o_mod
  fe --> o_pkg
  fe --> o_lib
  fe --> o_per
  fe --> o_ci

  classDef io fill:#3b82f618,stroke:#3b82f6,stroke-width:1.5px
  classDef engine fill:#8b5cf620,stroke:#8b5cf6,stroke-width:1.5px
  classDef result fill:#10b98118,stroke:#10b981,stroke-width:1.5px

  class d_sys,d_mod,d_pkg,d_lib,d_per,d_ci io
  class eval,fe engine
  class o_cfg,o_mod,o_pkg,o_lib,o_per,o_ci result
  style src fill:transparent,stroke:#64748b80,stroke-dasharray:5 5
  style core fill:transparent,stroke:#64748b80,stroke-dasharray:5 5
  style out fill:transparent,stroke:#64748b80,stroke-dasharray:5 5
```

## Quick Start

Initialize a project from either built-in template:

```bash
nix flake init -t github:nixcafe/purr             # Standalone (mkFlake)
nix flake init -t github:nixcafe/purr#flake-parts # With flake-parts
```

### Standalone (`mkFlake`)

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    purr.url = "github:nixcafe/purr";
  };
  outputs = inputs: inputs.purr.lib.mkFlake {
    inherit inputs;
    src = ./.;
    namespace = "myproject";
  };
}
```

### `flake-parts`

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    purr.url = "github:nixcafe/purr";
  };
  outputs = inputs: inputs.flake-parts.lib.mkFlake { inherit inputs; } {
    imports = [ inputs.purr.flakeModules.default ];
    purr = { enable = true; src = ./.; namespace = "myproject"; };
  };
}
```

## Layout

Drop files into any of the 13 conventional directories under `src` and purr wires the matching flake outputs. Override any path with `*Dir` options ([Directory Structure guide](https://purr.nixcafe.org/directory-structure)).

| Directory | Flake output | Notes |
| :--- | :--- | :--- |
| `modules/` | `nixosModules`, `darwinModules`, `homeModules` | Flat 1-level exports with deterministic keys |
| `packages/` | `packages.<system>.*` | Also registered into `pkgs.*` via `packagesOverlay` |
| `legacyPackages/` | `legacyPackages.<system>.*` | Per-system legacy package sets |
| `shells/` | `devShells.<system>.*` | Per-system development shells |
| `checks/` | `checks.<system>.*` | Per-system flake checks |
| `apps/` | `apps.<system>.*` | Per-system runnable apps |
| `overlays/` | `overlays.*` | Applied to project `pkgs`, hosts, and homes |
| `templates/` | `templates.*` | Flake init templates |
| `formatters/` | `formatter.<system>` | Per-system tree formatter |
| `hydraJobs/` | `hydraJobs.*` | Opt-in CI jobs and mirrored outputs |
| `lib/` | `lib.<namespace>.*` | Merged into `lib` across modules, packages, shells, checks |
| `systems/` | `nixosConfigurations`, `darwinConfigurations`, `images` | Discovered from `<arch>-<format>/<host>` |
| `homes/` | `homeConfigurations` | Discovered from `<arch>-<format>/<user>@<host>` |

## Docs

Deep-dive guides, architecture diagrams, and API docs live at [purr.nixcafe.org](https://purr.nixcafe.org):

| Guide | Topics covered |
| :--- | :--- |
| [`flake-parts`](https://purr.nixcafe.org/flake-parts) | `flake-parts` integration, `perSystem` overlays, and `flake.lib` |
| [`mkFlake`](https://purr.nixcafe.org/mkflake) | Standalone `mkFlake` options and `inputsFor` |
| [`Modules`](https://purr.nixcafe.org/modules) | Flat 1-level module aggregation, `key` deduplication, and `moduleKeys` for `disabledModules` |
| [`Directory Structure`](https://purr.nixcafe.org/directory-structure) | All 13 conventional directories and `*Dir` overrides |
| [`Systems & Homes`](https://purr.nixcafe.org/systems-homes) | NixOS, nix-darwin, Home Manager auto-linking, and the `deferredModule` `homeConfig` bridge |
| [`Host Metadata`](https://purr.nixcafe.org/meta) | Static `meta.nix`, `hosts.<name>.meta`, `images`, and per-host `roles` |
| [`Hydra Jobs`](https://purr.nixcafe.org/hydrajobs) | CI job generation, `perSystem` mirroring, and `as` renaming |
| [`API Reference`](https://purr.nixcafe.org/api) | `inputs.purr.lib` reference (61 functions and constants) |

## Development

Unit tests run with `nixpkgs-lib` alone, and integration tests evaluate real `lib.evalModules` against lightweight mocks:

```bash
nix flake check                  # full CI gate (pre-commit hooks + purr-tests)
nix develop --command purr-test  # live per-test CLI runner (supports regex filter)
```

## License

[CC0 1.0 Universal](LICENSE)
