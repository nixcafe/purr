{ lib }:
let
  inherit (import ../helpers.nix { inherit lib; })
    assertAttrNames
    assertEq
    assertSubset
    assertThrows
    assertTrue
    mkSuite
    purr
    ;
  inherit (purr)
    buildHostMeta
    buildMeta
    buildSystemRegistry
    findMatchingHomes
    formatOutputKey
    imagesFromConfigs
    parseArchFormat
    parseUserHost
    reservedMetaKeys
    ;

  # Host and home entry modules; a sibling `meta.nix` is the host's file meta.
  fx = name: ../fixtures/entries + "/${name}/default.nix";
  home = fx "home";
  linux = fx "linux";
  darwin = fx "darwin";
  image = fx "image";
  imageDeployable = fx "image-deployable";
  metaFunction = fx "meta-function";
  metaHomes = fx "meta-homes";
  metaMerge = fx "meta-merge";
  metaNotAttrs = fx "meta-not-attrs";
  metaReserved = fx "meta-reserved";

  autoMeta = {
    name = "myhost";
    host = "myhost";
    arch = "x86_64";
    archFormat = "x86_64-linux";
    format = "linux";
    isDarwin = false;
    isLinux = true;
    system = "x86_64-linux";
    homes = [ ];
  };

  buildFor =
    sysModule: extra:
    buildHostMeta (
      {
        name = "myhost";
        inherit sysModule autoMeta;
        inputs = { };
      }
      // extra
    );

  metaOf = sysModule: extra: (buildFor sysModule extra).meta;

  # `lib.warn` records its message in the value instead of printing it.
  warnCollectingLib = lib // {
    warn = msg: v: v // { warnings = (v.warnings or [ ]) ++ [ msg ]; };
  };

  registryOf =
    args:
    buildSystemRegistry (
      {
        discoveredHomes = { };
        inputs = { };
      }
      // args
    );

  sortByUser = builtins.sort (a: b: a.user < b.user);

  recipe = system: images: cfg: {
    inherit system images;
    cfg.config.system.build.images = cfg;
  };
in
mkSuite {
  parseArchFormat = {
    "splits arch and format" = assertEq (parseArchFormat "x86_64-linux") {
      arch = "x86_64";
      format = "linux";
    };
    "darwin" = assertEq (parseArchFormat "aarch64-darwin") {
      arch = "aarch64";
      format = "darwin";
    };
    "unknown formats are still split" = assertEq (parseArchFormat "x86_64-iso") {
      arch = "x86_64";
      format = "iso";
    };
    "only the first dash separates" = assertEq (parseArchFormat "x86_64-linux-musl") {
      arch = "x86_64";
      format = "linux-musl";
    };
    "no dash yields nulls" = assertEq (parseArchFormat "x86_64") {
      arch = null;
      format = null;
    };
  };

  parseUserHost = {
    "splits user and host" = assertEq (parseUserHost "alice@server") {
      user = "alice";
      host = "server";
    };
    "root" = assertEq (parseUserHost "root@host") {
      user = "root";
      host = "host";
    };
    "no @ yields nulls" = assertEq (parseUserHost "alice") {
      user = null;
      host = null;
    };
  };

  formatOutputKey = {
    "linux" = assertEq (formatOutputKey "linux") "nixosConfigurations";
    "darwin" = assertEq (formatOutputKey "darwin") "darwinConfigurations";
    "anything else throws" = assertThrows (formatOutputKey "iso");
  };

  findMatchingHomes = {
    "collects matches across architectures" =
      assertEq
        (sortByUser (
          findMatchingHomes {
            x86_64-linux = {
              "alice@myhost" = home;
              "bob@other" = home;
            };
            aarch64-linux."charlie@myhost" = home;
          } "myhost"
        ))
        [
          {
            user = "alice";
            path = home;
          }
          {
            user = "charlie";
            path = home;
          }
        ];
    "no match" = assertEq (findMatchingHomes { x86_64-linux."alice@other" = home; } "myhost") [ ];
    "no homes" = assertEq (findMatchingHomes { } "myhost") [ ];
  };

  reservedMetaKeys = {
    "lists every auto-generated key" = assertEq (builtins.sort builtins.lessThan reservedMetaKeys) [
      "arch"
      "archFormat"
      "format"
      "homes"
      "host"
      "isDarwin"
      "isLinux"
      "name"
      "system"
    ];
    "matches the keys of an auto meta" =
      assertEq (builtins.sort builtins.lessThan (builtins.attrNames autoMeta)) (
        builtins.sort builtins.lessThan reservedMetaKeys
      );
  };

  buildHostMeta = {
    "without meta.nix: auto meta plus defaults" = assertEq (metaOf linux { }) (
      autoMeta
      // {
        deployable = true;
        images = [ ];
      }
    );
    "returns deployable and images next to meta" = assertSubset (buildFor image { }) {
      deployable = false;
      images = [ "iso" ];
      meta = {
        deployable = false;
        images = [ "iso" ];
      };
    };
    "images make a host image-only" = assertSubset (metaOf image { }) {
      deployable = false;
      images = [ "iso" ];
    };
    "explicit deployable beats the image-only default" =
      assertTrue
        (metaOf imageDeployable { }).deployable;
    "darwin hosts stay deployable with images" =
      assertTrue
        (metaOf darwin {
          autoMeta = autoMeta // {
            isDarwin = true;
            isLinux = false;
          };
          hostsMeta.myhost.images = [ "iso" ];
        }).deployable;
    "meta.nix functions get the auto meta and lazily bound args" =
      assertSubset
        (metaOf metaFunction {
          inputs.marker = true;
          namespace = "ns";
        })
        {
          images = [ "iso" ];
          tier = "from-function-x86_64";
        };
    "hostsMeta deep-merges over meta.nix, leaves win" =
      assertSubset
        (metaOf metaMerge {
          hostsMeta.myhost = {
            images = [ "qemu" ];
            labels.env = "prod";
          };
        })
        {
          images = [ "qemu" ];
          labels = {
            env = "prod";
            team = "core";
          };
        };
    "hostsMeta only applies to its own host" =
      assertEq
        (metaOf metaMerge {
          hostsMeta.other.images = [ "qemu" ];
        }).images
        [ "iso" ];
    "custom keys pass through" =
      assertEq (metaOf linux { hostsMeta.myhost.tier = "gold"; }).tier
        "gold";
    "reserved keys from hostsMeta are dropped" = assertSubset (metaOf linux {
      hostsMeta.myhost = {
        name = "evil";
        homes = [ "evil" ];
        isDarwin = true;
      };
    }) { inherit (autoMeta) name homes isDarwin; };
    "reserved keys from meta.nix are dropped" = assertSubset (metaOf metaReserved { }) {
      inherit (autoMeta) name arch system;
      images = [ "iso" ];
    };
    "each dropped key warns once" =
      assertEq
        (metaOf linux {
          lib = warnCollectingLib;
          hostsMeta.myhost = {
            name = "evil";
            arch = "arm";
            tier = "gold";
          };
        }).warnings
        [
          "purr: host 'myhost': meta key 'arch' is auto-generated and cannot be overridden; ignoring your value"
          "purr: host 'myhost': meta key 'name' is auto-generated and cannot be overridden; ignoring your value"
        ];
    "no warning without reserved keys" = assertEq (
      (metaOf linux {
        lib = warnCollectingLib;
        hostsMeta.myhost.tier = "gold";
      })
        ? warnings
    ) false;
    "images must be a list" = assertThrows (metaOf linux { hostsMeta.myhost.images = "iso"; }).images;
    "meta.nix must evaluate to an attrset" = assertThrows (metaOf metaNotAttrs { }).images;
    "buildMeta is an alias" =
      assertEq
        (buildMeta {
          name = "myhost";
          sysModule = linux;
          inherit autoMeta;
          inputs = { };
        }).deployable
        true;
  };

  buildSystemRegistry = {
    "registers every host by name across arch-formats" =
      let
        r = registryOf {
          discoveredSystems = {
            x86_64-linux.alpha = linux;
            aarch64-darwin.beta = darwin;
          };
        };
      in
      assertAttrNames r.registry [
        "alpha"
        "beta"
      ];
    "registry entries are the merged metas" =
      let
        r =
          (registryOf {
            discoveredSystems = {
              x86_64-linux.alpha = linux;
              aarch64-darwin.beta = darwin;
            };
          }).registry;
      in
      assertSubset r {
        alpha = {
          system = "x86_64-linux";
          isDarwin = false;
        };
        beta = {
          system = "aarch64-darwin";
          isDarwin = true;
          format = "darwin";
        };
      };
    "hostMeta entries carry output key and deployable" =
      let
        r = registryOf {
          discoveredSystems = {
            x86_64-linux = {
              alpha = linux;
              img = image;
            };
            aarch64-darwin.beta = darwin;
          };
        };
      in
      assertEq
        (builtins.sort (a: b: a.name < b.name) (
          map (e: {
            name = e.systemName;
            inherit (e) deployable outputKey system;
          }) r.hostMeta
        ))
        [
          {
            name = "alpha";
            deployable = true;
            outputKey = "nixosConfigurations";
            system = "x86_64-linux";
          }
          {
            name = "beta";
            deployable = true;
            outputKey = "darwinConfigurations";
            system = "aarch64-darwin";
          }
          {
            name = "img";
            deployable = false;
            outputKey = "nixosConfigurations";
            system = "x86_64-linux";
          }
        ];
    "homes are linked only when home-manager is present" =
      let
        homesOf =
          inputs:
          (registryOf {
            discoveredSystems.x86_64-linux.myhost = linux;
            discoveredHomes.x86_64-linux."alice@myhost" = home;
            inherit inputs;
          }).registry.myhost.homes;
      in
      assertEq
        {
          without = homesOf { };
          withHm = homesOf { home-manager = { }; };
          withAlias = homesOf { homeManager = { }; };
        }
        {
          without = [ ];
          withHm = [
            {
              user = "alice";
              host = "myhost";
            }
          ];
          withAlias = [
            {
              user = "alice";
              host = "myhost";
            }
          ];
        };
    "meta.roles.home-manager links homes without a default home-manager" =
      let
        r = registryOf {
          discoveredSystems.x86_64-linux = {
            myhost = linux;
            other = linux;
          };
          discoveredHomes.x86_64-linux = {
            "alice@myhost" = home;
            "bob@other" = home;
          };
          inputs.hm-alt = { };
          hostsMeta.myhost.roles.home-manager = "hm-alt";
        };
      in
      assertEq
        {
          myhost = r.registry.myhost.homes;
          other = r.registry.other.homes;
        }
        {
          myhost = [
            {
              user = "alice";
              host = "myhost";
            }
          ];
          other = [ ];
        };
    "a null home-manager role falls back to the default input" = assertEq (map (h: h.user)
      (registryOf {
        discoveredSystems.x86_64-linux.myhost = linux;
        discoveredHomes.x86_64-linux."alice@myhost" = home;
        inputs.home-manager = { };
        hostsMeta.myhost.roles.home-manager = null;
      }).registry.myhost.homes
    ) [ "alice" ];
    "an invalid home-manager role throws once homes are evaluated" =
      let
        homesWith =
          role:
          (registryOf {
            discoveredSystems.x86_64-linux.myhost = linux;
            discoveredHomes.x86_64-linux."alice@myhost" = home;
            inputs.home-manager = { };
            hostsMeta.myhost.roles.home-manager = role;
          }).registry.myhost.homes;
        throws = v: !(builtins.tryEval (builtins.deepSeq v true)).success;
      in
      assertEq
        {
          missing = throws (homesWith "hm-missing");
          notString = throws (homesWith [ "home-manager" ]);
        }
        {
          missing = true;
          notString = true;
        };
    "effectiveInputs decide home-manager presence" =
      assertEq
        (registryOf {
          discoveredSystems.x86_64-linux.myhost = linux;
          discoveredHomes.x86_64-linux."alice@myhost" = home;
          effectiveInputs.home-manager = { };
        }).registry.myhost.homes
        [
          {
            user = "alice";
            host = "myhost";
          }
        ];
    "meta.nix branching on homes does not infinitely recurse" =
      let
        tierFor =
          extra:
          (registryOf (
            {
              discoveredSystems.x86_64-linux.myhost = metaHomes;
              discoveredHomes.x86_64-linux."alice@myhost" = home;
            }
            // extra
          )).registry.myhost.tier;
      in
      assertEq
        {
          withDefaultHm = tierFor { inputs.home-manager = { }; };
          withRoleHm = tierFor {
            inputs.hm-alt = { };
            hostsMeta.myhost.roles.home-manager = "hm-alt";
          };
          withoutHm = tierFor { inputs = { }; };
          withoutHomes = tierFor {
            discoveredHomes = { };
            inputs.home-manager = { };
          };
        }
        {
          withDefaultHm = "homed";
          withRoleHm = "homed";
          withoutHm = "bare";
          withoutHomes = "bare";
        };
    "matching homes are kept per host entry" =
      let
        r = registryOf {
          discoveredSystems.x86_64-linux = {
            myhost = linux;
            other = linux;
          };
          discoveredHomes = {
            x86_64-linux."alice@myhost" = home;
            aarch64-linux."bob@myhost" = home;
          };
          inputs.home-manager = { };
        };
        byName = lib.listToAttrs (
          map (e: {
            name = e.systemName;
            value = sortByUser e.matchingHomes;
          }) r.hostMeta
        );
      in
      assertEq byName {
        myhost = [
          {
            user = "alice";
            path = home;
          }
          {
            user = "bob";
            path = home;
          }
        ];
        other = [ ];
      };
    # A matching home triggers the silent `roles.home-manager` probe, which
    # must not repeat the warning emitted for the final meta. The probe's value
    # is discarded, so a collected list cannot see it: linking homes forces only
    # the probe, which therefore must succeed even when `lib.warn` throws.
    "a reserved key on a host with a matching home warns exactly once" =
      let
        registryWith =
          warnLib:
          registryOf {
            discoveredSystems.x86_64-linux.myhost = metaReserved;
            discoveredHomes.x86_64-linux."alice@myhost" = home;
            inputs.home-manager = { };
            lib = warnLib;
          };
        probed = registryWith (lib // { warn = msg: _: throw msg; });
        collected = (registryWith warnCollectingLib).registry.myhost;
      in
      assertEq
        {
          probeLinked = map (h: h.user) (builtins.head probed.hostMeta).matchingHomes;
          nameWarnings = builtins.length (
            builtins.filter (lib.hasInfix "meta key 'name'") collected.warnings
          );
        }
        {
          probeLinked = [ "alice" ];
          nameWarnings = 1;
        };
    "hostsMeta flows into the registry" =
      assertEq
        (registryOf {
          discoveredSystems.x86_64-linux.myhost = linux;
          hostsMeta.myhost.tier = "gold";
        }).registry.myhost.tier
        "gold";
    "meta.nix images set the host's deployable flag" =
      assertSubset
        (registryOf {
          discoveredSystems.x86_64-linux.myhost = image;
        }).registry
        { myhost.deployable = false; };
    "hostsMeta for an unknown host throws" =
      assertThrows
        (registryOf {
          discoveredSystems.x86_64-linux.myhost = linux;
          hostsMeta.ghost = { };
        }).registry;
    "unsupported format throws" =
      assertThrows
        (registryOf {
          discoveredSystems.x86_64-iso.myhost = linux;
        }).registry;
    "no systems yields an empty registry" = assertEq (registryOf { discoveredSystems = { }; }) {
      hostMeta = [ ];
      registry = { };
    };
  };

  imagesFromConfigs = {
    "extracts the declared formats" = assertEq (imagesFromConfigs {
      host = recipe "x86_64-linux" [ "iso" ] { iso = "iso-drv"; };
    } null) { host.iso = "iso-drv"; };
    "the structure is built from declarations alone" =
      let
        result = imagesFromConfigs {
          host = recipe "x86_64-linux" [ "iso" "qemu" ] { iso = "iso-drv"; };
        } null;
      in
      assertEq
        {
          names = builtins.attrNames result.host;
          inherit (result.host) iso;
        }
        {
          names = [
            "iso"
            "qemu"
          ];
          iso = "iso-drv";
        };
    "a declared format the config lacks throws when forced" =
      assertThrows
        (imagesFromConfigs {
          host = recipe "x86_64-linux" [ "qemu" ] { iso = "iso-drv"; };
        } null).host.qemu;
    "hosts without declared images are skipped" = assertEq (imagesFromConfigs {
      host = recipe "x86_64-linux" [ ] { };
    } null) { };
    "systems filter selects by recipe system" =
      let
        recipes = {
          x86 = recipe "x86_64-linux" [ "iso" ] { iso = "iso-x86"; };
          arm = recipe "aarch64-linux" [ "iso" ] { iso = "iso-arm"; };
        };
      in
      assertEq (imagesFromConfigs recipes [ "x86_64-linux" ]) { x86.iso = "iso-x86"; };
    "a filter matching nothing yields nothing" = assertEq (imagesFromConfigs {
      host = recipe "x86_64-linux" [ "iso" ] { iso = "iso-drv"; };
    } [ "aarch64-linux" ]) { };
    "no recipes" = assertEq (imagesFromConfigs { } null) { };
    "unfiltered keeps every system" =
      assertAttrNames
        (imagesFromConfigs {
          a = recipe "x86_64-linux" [ "iso" ] { iso = "a"; };
          b = recipe "aarch64-linux" [ "iso" ] { iso = "b"; };
        } null)
        [
          "a"
          "b"
        ];
  };
}
