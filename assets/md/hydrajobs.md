# hydraJobs

[Hydra](https://nixos.org/hydra/) evaluates `outputs.hydraJobs` and builds every
derivation it finds there. purr can produce that output for you. It combines your own
jobs from a `hydraJobs/` directory with copies of your buildable outputs,
configurations, and images. `mkFlake` and the flake-parts module produce the same jobs.

## Enabling

The output is off until you turn it on:

:::code-group
```nix [mkFlake]
inputs.purr.lib.mkFlake {
  inherit inputs;
  src = ./.;
  hydraJobs.enable = true;
}
```

```nix [flake-parts]
purr = {
  enable = true;
  src = ./.;
  hydraJobs.enable = true;
};
```
:::

## How jobs are assembled

```mermaid
flowchart LR
  dir["1. jobs from hydraJobs/"]
  per["2. mirrored per-system outputs"]
  cfgs["3. configurations"]
  img["4. host images"]
  extra["5. hydraJobs.extra"]
  out["flake.hydraJobs"]

  dir --> out
  per --> out
  cfgs --> out
  img --> out
  extra --> out
```

The sources are merged with `lib.recursiveUpdate` in this order, so a later source wins
when two of them define the same job path:

| Order | Source | Job path |
|---|---|---|
| 1 | `hydraJobs/<group>/<job>/default.nix` | `<group>.<system>.<job>` |
| 2 | Mirrored per-system outputs | `<output>.<system>.<name>` |
| 3 | Configurations | `<kind>Configurations.<system>.<name>` |
| 4 | Host meta `images` | `images.<host>.<format>` |
| 5 | `hydraJobs.extra` | As written |

The two front-ends take per-system outputs from different places:

| Front-end | Mirrored per-system outputs |
|---|---|
| `mkFlake` | purr's own per-system outputs, with the `outputsBuilder` result merged in |
| flake-parts | The final `perSystem` config from `config.allSystems`, so outputs set by other flake-parts modules are included |

## Options

| Option | Type | Default | Description |
|---|---|---|---|
| `enable` | bool | `false` | Produce the jobs output |
| `as` | str | `"hydraJobs"` | Name of the output |
| `dir` | nullOr str | `null` | Jobs directory. Finds `hydraJobs/` when `null` |
| `systems` | nullOr (listOf str) | `null` | Systems to build. `null` means all flake systems. Also filters the top-level `images` output |
| `include` | nullOr (listOf str) | `null` | Outputs to mirror. `null` picks them automatically |
| `extra` | attrs | `{ }` | Jobs merged last. They override everything else |

With `mkFlake`, pass these as keys of the `hydraJobs` argument. With flake-parts, set
them under `purr.hydraJobs.*`.

## Mirrored outputs

When `include` is `null`, purr mirrors each of the following that is not empty:

| Group | Source | Job |
|---|---|---|
| `checks.<system>.<name>` | `checks/` | the check |
| `packages.<system>.<name>` | `packages/` | the package |
| `devShells.<system>.<name>` | `shells/` | the shell |
| `legacyPackages.<system>.<name>` | `legacyPackages/` | the package |
| `formatter.<system>` | `formatters/` | the formatter |
| `nixosConfigurations.<system>.<host>` | `systems/` | `config.system.build.toplevel` |
| `darwinConfigurations.<system>.<host>` | `systems/` | `system` |
| `homeConfigurations.<system>.<user@host>` | `homes/` | `activationPackage` |
| `images.<host>.<format>` | host meta `images` | `config.system.build.images.<format>` |

* Configurations are grouped by the system purr recorded when it found them. It does not
  evaluate nixpkgs to read `pkgs.system`.
* Image-only hosts are missing from `nixosConfigurations`. Their images are mirrored all
  the same.
* `images` is added whenever it has entries, whatever `include` says.
* `apps` are not derivations, so they are never picked automatically. Put `"apps"` in
  `include` if you want them.

### Choosing outputs

```nix
hydraJobs.include = [ "checks" "packages" ];                 # only these
hydraJobs.include = [ ];                                     # no mirroring
hydraJobs.include = [ "nixosConfigurations" "homeConfigurations" ];
```

For per-system outputs you can list `checks`, `packages`, `devShells`, `apps`,
`legacyPackages`, and `formatter`. For configurations you can list
`nixosConfigurations`, `darwinConfigurations`, and `homeConfigurations`. A listed name
with no matching output is skipped.

### Restricting systems

```nix
hydraJobs.systems = [ "x86_64-linux" ];
```

Directory jobs, mirrored outputs, configurations, and images for any other system are
removed. With flake-parts, a system in this list that is not in `systems` gets
evaluated when needed. With `mkFlake`, directory jobs and per-system outputs exist only
for systems in `systems`.

## Directory jobs

Put a job at `hydraJobs/<group>/<job>/default.nix` and it becomes
`<group>.<system>.<job>`. The file is a function of
`{ pkgs, system, lib, inputs, namespace, ... }` and also receives the `extraArgs` keys:

```
hydraJobs/
├── build/
│   └── hello/default.nix      → hydraJobs.build.<system>.hello
└── test/
    └── unit/default.nix       → hydraJobs.test.<system>.unit
```

:::code-group
```nix [hydraJobs/build/hello/default.nix]
{ pkgs, ... }: pkgs.hello
```

```nix [hydraJobs/test/unit/default.nix]
{ pkgs, system, ... }:
if system == "x86_64-linux" then
  pkgs.runCommand "unit-test" { } "echo pass > $out"
else
  null # skipped on other systems
```
:::

If a job returns `null`, calls `throw`, or fails an `assert`, it is skipped for that
system. Any other evaluation error still fails. A system or group with no jobs left is
removed.

## Extra jobs

`extra` is merged last, so it can replace any job:

```nix
hydraJobs.extra = {
  release.x86_64-linux.tarball = inputs.self.packages.x86_64-linux.default;
};
```

## Renaming the output

`nix flake check` evaluates an output called `hydraJobs` with import-from-derivation
turned off. A host that relies on IFD can fail the check even with
`allow-import-from-derivation` enabled in `nix.conf`. To avoid that, give the jobs
another name and re-export them from a small flake that Hydra evaluates:

:::code-group
```nix [flake.nix]
inputs.purr.lib.mkFlake {
  inherit inputs;
  src = ./.;
  hydraJobs = {
    enable = true;
    as = "builds";
    systems = [ "x86_64-linux" ];
  };
}
```

```nix [hydra/flake.nix]
{
  inputs.nix-config.url = "github:you/nix-config";
  outputs = { nix-config, ... }: {
    hydraJobs = nix-config.builds;
  };
}
```
:::

Set the Hydra jobset to `github:you/nix-config?dir=hydra`. `builds` is lazy, so
`nix flake check` on the main flake leaves it alone.

:::danger[Reserved names in flake-parts]
The flake-parts module rejects an `as` that matches one of these 16 existing outputs:

| Group | Reserved names |
|---|---|
| Per-system | `apps` `checks` `devShells` `formatter` `legacyPackages` `packages` |
| Modules | `nixosModules` `darwinModules` `homeModules` |
| Configurations | `nixosConfigurations` `darwinConfigurations` `homeConfigurations` |
| Other | `overlays` `templates` `images` `lib` |

Evaluation then throws
`purr.hydraJobs.as cannot be a reserved flake output name ('checks'); choose another name such as "hydraJobs"`.
`mkFlake` does not check this and would overwrite the existing output. Use an unused
name there as well.
:::

## Example

Take a project with a `build/hello` job, a package, a check, a NixOS host that builds an
image, and a linked home. Its jobs are:

```
hydraJobs
├── build.x86_64-linux.hello                          # hydraJobs/ directory
├── checks.x86_64-linux.lint                          # mirrored
├── packages.x86_64-linux.known-hosts                 # mirrored
├── nixosConfigurations.x86_64-linux.server           # toplevel
├── homeConfigurations.x86_64-linux."alice@server"    # activationPackage
└── images.server.iso                                 # host meta images
```
