# Host Meta

Each host can have metadata, and purr reads it before evaluating any system. The meta
decides which images a host builds, whether it shows up as a configuration, and which
inputs it is built from. Modules see it as `purr.meta`.

## Why a separate meta

purr has to decide how to expose a host without evaluating it. Host meta comes from a
`meta.nix` file and from flake-level settings, and both are read directly. purr can list
images, choose inputs, and link homes without importing the host's `default.nix`.
Looking up another host in `purr.systemMetas` does not evaluate that host.

## Merge order

:::steps
### Auto-generated keys

`name`, `host`, `arch`, `archFormat`, `format`, `isDarwin`, `isLinux`, `system`, and
`homes`. purr computes them from the host's directory and the homes linked to it. They
are reserved, and any value you set for them is dropped.

### `meta.nix`

An optional file beside the host's `default.nix`. It holds an attrset, or a function
that takes the auto keys plus `host`, `inputs`, `lib`, `namespace`, and `extraArgs`.

### `hosts.<name>.meta`

Set in the flake: `hosts` (and `hostsMeta`) for `mkFlake`, `purr.hosts` for flake-parts.
purr deep-merges it over `meta.nix` with `lib.recursiveUpdate`. You can change one
nested key and the attributes around it stay as they were.
:::

```mermaid
flowchart TD
  file["meta.nix"]
  flake["hosts.server.meta"]
  merge["recursiveUpdate"]
  drop["drop reserved keys, warn once"]
  derive["derive images and deployable"]
  auto["auto keys"]
  meta["purr.meta"]

  file --> merge
  flake -->|"wins"| merge
  merge --> drop
  drop --> derive
  derive --> meta
  auto --> meta
```

The result is `auto // user // { images; deployable; }`. Your values cannot replace an
auto-generated key.

## `meta.nix`

```
systems/
└── x86_64-linux/
    └── server/
        ├── default.nix
        └── meta.nix
```

:::code-group
```nix [Attrset]
# systems/x86_64-linux/server/meta.nix
{
  images = [ "iso" "qemu" ];
  deployable = true;
  tier = "prod";
}
```

```nix [Function]
# systems/x86_64-linux/server/meta.nix
{ inputs, arch, ... }:
if arch == "x86_64" && inputs ? nixpkgs-unstable then
  { roles.nixpkgs = "nixpkgs-unstable"; tier = "edge"; }
else
  { tier = "stable"; }
```
:::

The function's arguments are lazy. A condition on `inputs` or `lib` does not force
nixpkgs or evaluate any module.

| Argument | Description |
|---|---|
| `host`, `name` | Host name |
| `system` | Full system string, for example `"x86_64-linux"` |
| `arch` | Architecture, for example `"x86_64"` |
| `archFormat` | Directory name, for example `"x86_64-linux"` |
| `format` | `"linux"` or `"darwin"` |
| `isDarwin`, `isLinux` | Platform booleans |
| `homes` | Linked homes, for example `[ { user = "alice"; host = "server"; } ]` |
| `inputs` | The raw flake inputs |
| `lib` | The merged lib, nixpkgs lib plus the project lib |
| `namespace` | The namespace, or `null` |
| `extraArgs` | The `extraArgs` attrset as configured |

There is no `pkgs`, `config`, or `options` here.

## `hosts.<name>.meta`

:::code-group
```nix [mkFlake]
inputs.purr.lib.mkFlake {
  inherit inputs;
  src = ./.;
  hosts.server.meta.tier = "prod";
  # Deep-merged on top of hosts.<name>.meta.
  hostsMeta.server.roles.nixpkgs = "nixpkgs-unstable";
}
```

```nix [flake-parts]
purr.hosts.server.meta = {
  tier = "prod";
  roles.nixpkgs = "nixpkgs-unstable";
};
```
:::

If no `systems/<arch>-<format>/<name>/default.nix` matches the name, purr throws.

## Reserved keys

If `meta.nix` or `hosts.<name>.meta` sets one of these keys, purr drops the value and
prints one warning for that host.

| Key | Value |
|---|---|
| `name`, `host` | Host name |
| `arch` | Architecture |
| `archFormat` | Directory name |
| `format` | `"linux"` or `"darwin"` |
| `isDarwin`, `isLinux` | Platform booleans |
| `system` | Full system string |
| `homes` | Linked homes, as `{ user, host }` records |

## Behaviour keys

| Key | Type | Default | Effect |
|---|---|---|---|
| `images` | list of strings | `[ ]` | Image formats for a Linux host. Built as `images.<host>.<format>` and mirrored into hydraJobs |
| `deployable` | bool | `images == [ ] \|\| isDarwin` | Whether the host is listed in `nixosConfigurations` or `darwinConfigurations` |
| `roles` | attrs | `{ }` | Input keys for this host. See [roles](/meta#roles) |

A Linux host that sets `images` and leaves `deployable` unset only produces images. See
[Image-only hosts](/systems-homes#image-only-hosts). On a darwin host, `images` has no
effect.

## Roles

`meta.roles.<role>` tells a host which key of the effective inputs to use. The effective
inputs are whatever `inputsFor` returns. Roles have their own attribute, so their names
never clash with your custom keys.

| Role | Fallback when absent or `null` | Selects |
|---|---|---|
| `nixpkgs` | `"nixpkgs"` | `lib.nixosSystem`, the host's merged `lib`, and standalone home `pkgs` |
| `home-manager` | `"home-manager"`, then `"homeManager"` | Linking, the bridge module, and standalone `homeManagerConfiguration` |
| `nix-darwin` | `"nix-darwin"`, then `"darwin"` | `lib.darwinSystem` |

```nix
# systems/x86_64-linux/server/meta.nix
{
  roles = {
    nixpkgs = "nixpkgs-stable";
    home-manager = "home-manager-stable";
  };
}
```

* If a role names a key that the effective inputs do not have, purr throws. Make sure
  `inputsFor` returns every input a host refers to.
* purr rebuilds each host's merged `lib` from that host's `nixpkgs` role. Values taken
  from `lib`, such as `system.nixos.revision`, then agree with the host's `pkgs`.
* A home takes `roles.nixpkgs` and `roles.home-manager` from the host in its
  `<user>@<host>` name. With no such host, it uses the fallbacks.
* `roles.home-manager` is enough on its own to link a host's homes. The flake does not
  need a default `home-manager` input.
* Roles affect only what purr builds from. Modules still get the raw `inputs`.

## `purr.meta` in system modules

```nix
# systems/x86_64-linux/server/default.nix
{ purr, ... }:
{
  services.nginx.enable = purr.meta.tier == "prod";
  system.stateVersion = "25.05";
}
```

With the meta shown above, the host gets this `purr.meta`:

```nix
{
  name = "server";
  host = "server";
  arch = "x86_64";
  archFormat = "x86_64-linux";
  format = "linux";
  isDarwin = false;
  isLinux = true;
  system = "x86_64-linux";
  homes = [ { user = "alice"; host = "server"; } ];
  images = [ "iso" "qemu" ];
  deployable = true;
  roles = { nixpkgs = "nixpkgs-stable"; home-manager = "home-manager-stable"; };
  tier = "prod";
}
```

`purr.systemMetas` has the merged meta of every discovered host. That includes the
current host and image-only hosts.

## `purr.meta` in home modules

In home modules, `purr.meta` has fewer keys. The host's full meta is in
`purr.systemMeta`:

| | `purr.meta` | `purr.systemMeta` |
|---|---|---|
| Standalone home | `user`, `host`, `arch`, `archFormat`, `format`, `isDarwin`, `isLinux`, `system` | Full meta of the host in `<user>@<host>`, or `null` |
| Bridged home | `host`, `arch`, `archFormat`, `format`, `isDarwin`, `isLinux`, `system` | Full meta of the linked host |

A bridged home has no `user` in `purr.meta`. All users on a host share one
`home-manager.extraSpecialArgs`, so it cannot hold a per-user value. Use the `user`
module argument or `config.home.username`. `images`, `deployable`, `roles`, and custom
keys exist only in `purr.systemMeta`.

```nix
# homes/x86_64-linux/alice@server/default.nix
{ purr, ... }:
{
  # systemMeta is null for a standalone home without a matching host.
  programs.ssh.enable = (purr.systemMeta.tier or null) == "prod";
}
```

See also [Systems & Homes](/systems-homes#standalone-and-bridged-homes).

## Validation

* `meta.nix` has to evaluate to an attrset.
* `images` has to be a list.
* `hosts.<name>.meta` for a host that does not exist throws.
* A role that names a missing input throws.
* A reserved key is dropped with a warning. It is not an error.
