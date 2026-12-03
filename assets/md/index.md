# purr

purr reads your project directory and turns it into flake outputs. Put a module under
`modules/`, a package under `packages/`, or a host under `systems/`, and it shows up in
the flake without being listed anywhere.

## How it fits together

Both front-ends call `evalProject` with the same arguments. Its result is lazy. nixpkgs
is not imported and no system or home is evaluated until something reads an output
that needs it.

```mermaid
flowchart TD
  src["project directory (src)"]
  eval["evalProject, lazy"]
  mk["lib.mkFlake"]
  fp["flakeModules.default"]
  out["flake outputs"]

  src --> eval
  eval --> mk
  eval --> fp
  mk --> out
  fp --> out
```

`mkFlake` loops over the systems itself and hands back the whole `outputs` attrset. The
flake-parts module evaluates the project once and leaves the per-system loop to
flake-parts' `perSystem`. The two front-ends are covered in
[flake-parts Integration](/flake-parts) and [mkFlake Usage](/mkflake).

## Quick start

To start a new flake, use one of the templates:

```bash
nix flake init -t github:nixcafe/purr               # standalone mkFlake
nix flake init -t github:nixcafe/purr#flake-parts   # flake-parts module
```

To add purr to a flake you already have:

:::code-group
```nix [mkFlake]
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
    };
}
```

```nix [flake-parts]
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    purr.url = "github:nixcafe/purr";
  };

  outputs = inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [ inputs.purr.flakeModules.default ];
      systems = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ];
      purr = {
        enable = true;
        src = ./.;
        namespace = "myproject";
      };
    };
}
```
:::

FlakeHub hosts purr too, at `https://flakehub.com/f/nixcafe/purr/0.1.*.tar.gz`.

## What purr discovers

None of these directories are required. purr looks for each one under `src` and skips
the ones that are missing.

| Directory | Flake output | Notes |
|---|---|---|
| `modules/` | `nixosModules`, `darwinModules`, `homeModules` | One flat key per top-level directory |
| `packages/` | `packages.<system>.*` | Also available as `pkgs.<name>` |
| `legacyPackages/` | `legacyPackages.<system>.*` | Kept out of `pkgs` |
| `shells/` | `devShells.<system>.*` | `devShells/` is tried next |
| `checks/` | `checks.<system>.*` | |
| `apps/` | `apps.<system>.*` | |
| `overlays/` | `overlays.*` | Added to every `pkgs` purr builds |
| `templates/` | `templates.*` | |
| `formatters/` | `formatter.<system>` | `formatter/` is tried next |
| `hydraJobs/` | `hydraJobs.*` | Needs `hydraJobs.enable` |
| `lib/` | `lib.<namespace>.*` | Merged into `lib` for every module |
| `systems/` | `nixosConfigurations`, `darwinConfigurations`, `images` | `hosts/` is tried next |
| `homes/` | `homeConfigurations` | Linked to the host named in `<user>@<host>` |

[Directory Structure](/directory-structure) has the full tree and the settings that
change these names.

## Module exports

Each directory directly under `modules/<type>/` is one export. Every `default.nix` inside
it, at any depth, belongs to that export:

:::file-tree
* +modules
  * +nixos
    * +net → nixosModules.net
      * default.nix
      * +vpn
        * default.nix → grouped into nixosModules.net
    * +common
      * default.nix → nixosModules.common
  * +shared
    * +common
      * default.nix → also in nixosModules.common and darwinModules.common
  * +home
    * +git
      * default.nix → homeModules.git
:::

purr also generates a `default` export per module kind that imports all the others.
Each export has a fixed `key`. If two imports lead to the same module, it is evaluated
once, and `disabledModules` can remove it by that key. Details are in
[Module System](/modules).

## Namespaces and the project lib

If you set `namespace`, discovered modules get it as an argument. The files under
`lib/` are merged into `lib` under that same name:

:::code-group
```nix [modules/nixos/net/default.nix]
{ config, lib, namespace, ... }:
let
  cfg = config.${namespace}.net;
in
{
  options.${namespace}.net.enable = lib.mkEnableOption "network defaults";
  config = lib.mkIf cfg.enable {
    networking.firewall.allowedTCPPorts = lib.${namespace}.ports.web;
  };
}
```

```nix [lib/ports/default.nix]
{ lib, namespace, ... }:
{
  web = [ 80 443 ];
}
```
:::

Other flakes can use this lib through the `lib.<namespace>` output.

## Explore the guide

[flake-parts Integration](/flake-parts): Import \`flakeModules.default\` and set \`purr.\*\`. Covers \`perSystem\` pkgs and how \`flake.\*\` outputs merge.

[mkFlake Usage](/mkflake): The standalone builder: its parameters, per-host inputs, and when each per-system output appears.

[Module System](/modules): How exports are named and keyed, what the \`default\` bundle holds, and how to disable a module.

[Directory Structure](/directory-structure): Where purr looks for each output and how to point it at another directory.

[Systems & Homes](/systems-homes): NixOS and nix-darwin hosts, linking Home Manager users, and \`purr.users.\<user>.homeConfig\`.

[Host Meta](/meta): Per-host data from \`meta.nix\` and \`hosts.\<name>.meta\`. Sets images, deployability, and input roles.

[hydraJobs](/hydrajobs): Jobs from \`hydraJobs/\`, mirrored outputs, configurations, images, and renaming the output.

[API Reference](/api): Every export of \`inputs.purr.lib\`, grouped by source file.
