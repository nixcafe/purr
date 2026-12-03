# Systems & Homes

Hosts live at `<arch>-<format>/<name>` and become NixOS or nix-darwin configurations.
Home Manager homes live at `<arch>-<format>/<user>@<host>`. If `<host>` is one of the
discovered systems, the home is added to that host through Home Manager's NixOS or
Darwin module. A home is also built on its own as a `homeConfigurations` entry whenever
a Home Manager input resolves for it.

## Layout

```
src/
├── systems/                           # or hosts/
│   ├── x86_64-linux/
│   │   ├── server/default.nix         → nixosConfigurations.server
│   │   └── server/meta.nix            optional host meta
│   └── aarch64-darwin/
│       └── macbook/default.nix        → darwinConfigurations.macbook
└── homes/
    ├── x86_64-linux/
    │   ├── alice@server/default.nix   → homeConfigurations."alice@server"
    │   └── bob@server/default.nix     → homeConfigurations."bob@server"
    └── aarch64-darwin/
        └── alice@macbook/default.nix  → homeConfigurations."alice@macbook"
```

| Format | Output | Builder |
|---|---|---|
| `linux` | `nixosConfigurations.<name>` | `lib.nixosSystem` from the host's `nixpkgs` role |
| `darwin` | `darwinConfigurations.<name>` | `lib.darwinSystem` from the host's `nix-darwin` role |

If a darwin host cannot resolve a `nix-darwin` (or `darwin`) input, evaluation throws.
The message tells you to add the input or set `meta.roles.nix-darwin`.

## Meta, roles, and the Home Manager bridge

```mermaid
flowchart TD
  meta["meta and roles"]
  host["host: server"]
  home["home: alice@server"]
  bridge["Home Manager bridge"]
  sys["nixosConfigurations.server"]
  standalone["homeConfigurations"]

  meta --> sys
  host --> sys
  home --> bridge
  bridge --> sys
  meta --> standalone
  home --> standalone
```

In the diagram, the host is `systems/x86_64-linux/server` and the home is
`homes/x86_64-linux/alice@server`. The home is linked into the host and also built on its
own as `homeConfigurations."alice@server"`.

purr reads host meta from files and flake-level settings before it evaluates any
system. A host's roles and linked homes are known without looking at its configuration.
[Host Meta](/meta) covers this in detail.

## What a host imports

Each host is evaluated with these modules, in this order:

| # | Module | Purpose |
|---|---|---|
| 1 | `networking.hostName = mkDefault <name>` | Only when `autoInject = true` |
| 2 | `nixpkgs.config` and `nixpkgs.overlays` | `nixpkgsConfig` and the shared overlays, at default priority |
| 3 | `purrUsersOptionModule` | Declares `purr.users.<user>.homeConfig` |
| 4 | Unlinked-users check | Warns when `purr.users.<user>` has no linked home |
| 5 | `extraModules.<kind>` and the `default` bundle | All discovered modules of that kind |
| 6 | `systems/<arch>-<format>/<name>/default.nix` | The host's own module |
| 7 | Home Manager bridge | Only if the host has at least one linked home |

purr sets `nixpkgs.config` and `nixpkgs.overlays` at default priority, not at
`mkDefault`. If the host sets `nixpkgs.config` too, the two are deep-merged. Overlays
from the host are appended after purr's. To replace either one, use `lib.mkForce`.

## Linking homes

The home `<user>@<host>` links to the discovered system called `<host>`. The two do not
need to be in the same `<arch>-<format>` directory. The host also needs a Home Manager
input, from one of these:

* `meta.roles.home-manager`, naming a key in the effective inputs.
* A `home-manager` (or `homeManager`) key in the effective inputs.

A host with `roles.home-manager` in its meta links its homes even if the flake has no
default `home-manager` input. If the role names an input that does not exist, purr
throws.

```nix
# systems/x86_64-linux/server/meta.nix
{
  roles.home-manager = "home-manager-stable";
}
```

### What the bridge adds

`mkHomeManagerBridge` adds the following to a host with linked homes:

1. `purrUsersOptionModule`, a second time. It has a key, so the module system drops the
   copy every host already imports.
2. Home Manager's `nixosModules.home-manager` or `darwinModules.home-manager`.
3. `home-manager.useGlobalPkgs` and `home-manager.useUserPackages`, both set to
   `mkDefault true`.
4. `home-manager.extraSpecialArgs`, containing `extraArgs`, `inputs`, `namespace`,
   `system`, `host`, and `purr`.
5. `home-manager.users.<user>.imports`, in this order: `extraModules.home` and
   `homeModules.default`, then `purr.users.<user>.homeConfig`, then `_module.args.user`
   with `mkDefault` values for `home.username` and `home.homeDirectory`, then the home's
   `default.nix`.
6. On Linux, `users.users.<user>.isNormalUser = mkDefault true` for each linked user
   other than root.

## `purr.users.<user>.homeConfig`

All NixOS and nix-darwin hosts declare `purr.users`, with or without Home Manager. Any
module on the host can pass a Home Manager module to a linked user:

```nix
# modules/nixos/desktop/default.nix
{ config, lib, pkgs, ... }:
{
  purr.users.alice.homeConfig = {
    home.packages = [ pkgs.firefox ];
    programs.git.enable = true;
  };
}
```

`homeConfig` has the type `types.deferredModule`. Whatever you put there is treated like
one more entry in the `imports` of the Home Manager evaluation:

:::code-group
```nix [Several definitions]
# modules/nixos/git/default.nix
{ purr.users.alice.homeConfig.programs.git.enable = true; }

# modules/nixos/shell/default.nix
{ purr.users.alice.homeConfig.programs.zsh.enable = true; }
```

```nix [Function form]
{
  # Receives Home Manager's module arguments, including osConfig.
  purr.users.alice.homeConfig = { pkgs, osConfig, ... }: {
    home.packages = [ pkgs.htop ];
    home.sessionVariables.HOST = osConfig.networking.hostName;
  };
}
```

```nix [imports and mkIf]
{ config, lib, ... }:
{
  purr.users.alice.homeConfig = {
    imports = [ ./alice-desktop.nix ];
    programs.kitty.enable = lib.mkIf config.services.xserver.enable true;
    home.sessionVariables.EDITOR = lib.mkDefault "nvim";
  };
}
```
:::

* `lib.mkDefault` and `lib.mkForce` inside `homeConfig` act on Home Manager options. They
  are weighed against the home's own `default.nix` in the normal way.
* Plain values from `homeConfig` and from the home module have the same priority. If
  both set an option that cannot merge, you get a conflict. Wrap one of them in
  `lib.mkDefault`.
* The order of entries in `home-manager.users.<user>.imports` has no effect on priority.

:::warning[Unlinked users]
If a host sets `purr.users.<user>` and `<user>` has no linked home on that host, purr
adds this to `warnings`:
`purr.users.<user> is configured on host '<host>', but no matching home was linked for '<user>'; its homeConfig is ignored`.
:::

## Standalone and bridged homes

One `homes/<arch>-<format>/<user>@<host>/default.nix` may be evaluated twice. Once as
`homeConfigurations."<user>@<host>"`, and once inside the host if it is linked. The
arguments are not the same in both cases:

| | Standalone home | Bridged home |
|---|---|---|
| Built by | `homeManagerConfiguration` | Home Manager's NixOS or Darwin module |
| `pkgs` | nixpkgs from the host's `nixpkgs` role, with purr's config and overlays | The host's `pkgs`, as long as `useGlobalPkgs` is `true` |
| `lib` argument | The flake-wide merged lib, with `lib.hm` | Home Manager's own `lib` |
| `purr.lib` | Merged lib with `lib.hm`, based on the host's `nixpkgs` role | Same |
| `purr.meta` | `user`, `host`, `arch`, `archFormat`, `format`, `isDarwin`, `isLinux`, `system` | The same keys except `user` |
| `purr.systemMeta` | Full meta of the host in `<user>@<host>`, or `null` | Full meta of the host |
| `purr.systemMetas` | Meta of every host | Meta of every host |
| `user` | `extraSpecialArgs` | `_module.args.user` |
| `home.username`, `home.homeDirectory` | `mkDefault`, only with `autoInject` | Always `mkDefault` |

:::info[Portable home modules]
A bridged home gets `user` from `_module.args`, which is part of the configuration being
evaluated. You can use it in option values. You cannot use it in `imports` or in a
top-level `assert`, because those run before `config` exists. If a module has to work
in both kinds of home, read `user` only inside option values, or use
`config.home.username`.
:::

purr does not pass `lib` to bridged homes. Home Manager evaluates them with
`types.submoduleWith`, and overriding `lib` there loses `lib.hm`. Use `purr.lib` to get
the project lib. It works in both kinds of home:

```nix
# homes/x86_64-linux/alice@server/default.nix
{ pkgs, purr, ... }:
{
  home.packages = [ pkgs.neovim ];
  home.file.".hosts".text = purr.lib.myproject.keys.generate [ ];
  programs.git.enable = purr.systemMeta != null;
}
```

## `purr` metadata

### System modules

| Field | Description |
|---|---|
| `purr.meta` | The host's merged meta: auto keys, `images`, `deployable`, `roles`, and your own keys. See [Host Meta](/meta) |
| `purr.systemMetas` | `{ <host> = meta; }` for every discovered host, this one included |

```nix
# systems/x86_64-linux/server/default.nix
{ purr, ... }:
{
  nixpkgs.hostPlatform = purr.meta.system;           # "x86_64-linux"
  services.nginx.enable = purr.meta.tier == "prod";  # custom meta key
  networking.extraHosts =
    "${purr.systemMetas.workstation.ip} workstation";  # custom key of another host
}
```

### Home modules

| Field | Description |
|---|---|
| `purr.meta` | Home meta, as in the table above |
| `purr.systemMeta` | Merged meta of the host in `<user>@<host>`. `null` if no such host exists |
| `purr.systemMetas` | The same map that system modules get |
| `purr.lib` | The merged project lib, with `lib.hm` |

Reading `purr.systemMetas.<other>` does not evaluate that host's configuration.

## Auto-injection

| Context | Injected with `mkDefault` | Controlled by |
|---|---|---|
| Every host | `networking.hostName = <name>` | `autoInject` |
| Standalone homes | `home.username`, `home.homeDirectory` | `autoInject` |
| Bridged homes | `home.username`, `home.homeDirectory`, `_module.args.user` | Always |
| Linux hosts with linked homes | `users.users.<user>.isNormalUser = true` (non-root) | Always |

`home.homeDirectory` is `/home/<user>` on Linux and `/Users/<user>` on Darwin. The `root`
user gets `/root` on Linux and `/var/root` on Darwin, which is where each system keeps
root's home. This applies to standalone and bridged homes, so
`homes/<arch>-<format>/root@<host>` works without setting `home.homeDirectory` yourself.

## Building images

On nixpkgs 25.05 and later, every NixOS configuration has `system.build.images`:

```bash
nix build .#nixosConfigurations.server.config.system.build.images.iso
nix build .#nixosConfigurations.server.config.system.build.images.qemu-efi
```

List formats in the host's meta and they also appear under a short top-level output:

```nix
# systems/x86_64-linux/server/meta.nix
{
  images = [ "iso" "qemu" ];
  deployable = true;
}
```

```bash
nix build .#images.server.iso
```

### Image-only hosts

A Linux host with `images` and without `deployable = true` only produces images. It does
not appear in `nixosConfigurations` or in the hydraJobs configuration groups, and its
`system.build.toplevel` is never evaluated. Installer ISOs, which have no root file
system, are the typical case:

```nix
# systems/x86_64-linux/installer/meta.nix
{ images = [ "iso" ]; }
```

Here `nix build .#images.installer.iso` builds, and `nixosConfigurations` has no
`installer`. Darwin hosts are deployable by default.

If `hydraJobs.systems` is set, it also filters the top-level `images` output.

:::details[Image formats from nixpkgs image/images.nix]
| Format key | Image type | Format key | Image type |
|---|---|---|---|
| `iso` | Bootable ISO 9660 | `proxmox` | Proxmox VE image |
| `iso-installer` | Installer ISO | `proxmox-lxc` | Proxmox LXC container |
| `qemu-efi` | QEMU qcow2 (EFI) | `lxc` | LXC container |
| `qemu` | QEMU qcow2 (BIOS) | `lxc-metadata` | LXC metadata tarball |
| `raw-efi` | Raw disk (EFI) | `oci` | OCI container image |
| `raw` | Raw disk (BIOS) | `vagrant-virtualbox` | Vagrant VirtualBox |
| `amazon` | AWS EC2 AMI | `virtualbox` | VirtualBox OVA |
| `azure` | Azure VM image | `vmware` | VMware VMDK |
| `google-compute` | GCP image | `kubevirt` | KubeVirt container disk |
| `digital-ocean` | DigitalOcean image | `cloudstack` | Apache CloudStack |
| `hyperv` | Hyper-V VHDX | `openstack` | OpenStack image |
| `linode` | Linode image | `openstack-zfs` | OpenStack image with ZFS |
| `kexec` | Netboot kexec image | `sd-card` | Raspberry Pi / SD card |
:::

## Directory options

:::code-group
```nix [mkFlake]
inputs.purr.lib.mkFlake {
  inherit inputs;
  src = ./.;
  systemsDir = "hosts";
  homesDir = "homes";
}
```

```nix [flake-parts]
purr = {
  enable = true;
  src = ./.;
  systemsDir = "hosts";
  homesDir = "homes";
};
```
:::
