{ lib }:
let
  inherit (import ../helpers.nix { inherit lib; })
    assertAttrNames
    assertEq
    assertSubset
    assertThrows
    homeShim
    mkEvalModules
    mkMockDarwin
    mkMockHomeManager
    mkMockInputs
    mkMockNixpkgs
    mkSuite
    purr
    ;
  inherit (purr)
    buildHomeConfigs
    buildSystemConfigs
    homeLibFor
    mkHomeManagerBridge
    mkSpecialArgs
    perHostLib
    ;

  # Host and home entry modules; a sibling `meta.nix` is the host's file meta.
  fx = name: ../fixtures/entries + "/${name}/default.nix";
  homeModule = fx "home";
  linux = fx "linux";
  darwin = fx "darwin";
  image = fx "image";

  inputs = mkMockInputs { eval = true; };
  hm = mkMockHomeManager { };

  # nixpkgs mocks that tell themselves apart by the host they build, the
  # `pkgs` they import, or their `lib`.
  nixpkgsBuilding =
    marker:
    mkMockNixpkgs {
      inherit marker;
      eval = true;
    };
  nixpkgsImporting = marker: mkMockNixpkgs { pkgs = _: { inherit marker; }; };
  nixpkgsWithLib =
    marker: nixpkgs:
    nixpkgs
    // {
      lib = lib.extend (_: _: { libMarker = marker; }) // {
        inherit (nixpkgs.lib) nixosSystem;
      };
    };

  # `purr.meta` of a host without any user meta.
  metaFor =
    {
      name,
      arch ? "x86_64",
      format ? "linux",
    }:
    {
      inherit name arch format;
      host = name;
      archFormat = "${arch}-${format}";
      system = "${arch}-${format}";
      isDarwin = format == "darwin";
      isLinux = format == "linux";
      homes = [ ];
      images = [ ];
      deployable = true;
    };

  buildSystems =
    args:
    buildSystemConfigs (
      {
        discoveredHomes = { };
        inherit inputs;
      }
      // args
    );
  linuxHost =
    args:
    (buildSystems ({ discoveredSystems.x86_64-linux.myhost = linux; } // args))
    .nixosConfigurations.myhost;
  darwinHost =
    args:
    (buildSystems ({ discoveredSystems.aarch64-darwin.mac1 = darwin; } // args))
    .darwinConfigurations.mac1;
  withHome = args: linuxHost ({ discoveredHomes.x86_64-linux."alice@myhost" = homeModule; } // args);

  buildHomes =
    args:
    buildHomeConfigs (
      {
        discoveredHomes.x86_64-linux."alice@myhost" = homeModule;
        inherit inputs;
      }
      // args
    );
  alice = args: (buildHomes args)."alice@myhost";

  # A bridged user's `home` options, evaluated against the home shim.
  homeWith =
    specialArgs: cfg: name:
    (lib.evalModules {
      modules = [ homeShim ] ++ cfg.home-manager.users.${name}.imports;
      inherit specialArgs;
    }).config.home;
  homeOf = homeWith { };

  user = name: {
    user = name;
    path = homeModule;
  };
  bridge =
    args:
    mkHomeManagerBridge (
      {
        format = "linux";
        isDarwin = false;
        matchingHomes = [ (user "alice") ];
        hmInput = hm;
        homeLib = { };
        extraArgs = { };
        extraHomeModules = [ ];
        inputs = { };
        namespace = "ns";
        system = "x86_64-linux";
        systemName = "myhost";
        purr.meta = metaFor { name = "myhost"; };
      }
      // args
    );
  darwinBridge = {
    format = "darwin";
    isDarwin = true;
  };

  # The options the bridge touches, precise enough to resolve `mkDefault`
  # the way the real ones do.
  bridgeShim = {
    options = {
      users.users = lib.mkOption {
        default = { };
        type = lib.types.attrsOf (
          lib.types.submodule {
            options.isNormalUser = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
          }
        );
      };
      home-manager = lib.genAttrs [ "useGlobalPkgs" "useUserPackages" "extraSpecialArgs" "users" ] (
        _: lib.mkOption { type = lib.types.raw; }
      );
    };
  };
  evalBridge =
    args: modules:
    (mkEvalModules {
      shim = bridgeShim;
      modules = bridge args ++ modules;
    }).config;
in
mkSuite {
  perHostLib = {
    "re-merges the host's nixpkgs lib with the namespace lib" =
      let
        merged =
          namespace:
          perHostLib {
            effectiveInputs.nixpkgs.lib = lib.extend (_: _: { marker = "host-lib"; });
            meta = null;
            importedPurrLib.greet = "hi";
            inherit namespace;
            lib = { };
          };
      in
      assertEq
        {
          namespaced = {
            inherit (merged "ns") marker;
            greet = (merged "ns").ns.greet;
          };
          flat = (merged null).greet;
        }
        {
          namespaced = {
            marker = "host-lib";
            greet = "hi";
          };
          flat = "hi";
        };
    "meta.roles.nixpkgs selects the host's lib" =
      assertEq
        (perHostLib {
          effectiveInputs = {
            nixpkgs.lib = lib.extend (_: _: { marker = "default"; });
            nixpkgs-alt.lib = lib.extend (_: _: { marker = "alt"; });
          };
          meta.roles.nixpkgs = "nixpkgs-alt";
          importedPurrLib = null;
          namespace = null;
          lib = { };
        }).marker
        "alt";
    "falls back to the given lib without a real nixpkgs lib" =
      let
        fallback =
          effectiveInputs:
          (perHostLib {
            inherit effectiveInputs;
            meta = null;
            importedPurrLib = null;
            namespace = null;
            lib.marker = "fallback";
          }).marker;
      in
      assertEq
        {
          missing = fallback { };
          mock = fallback { nixpkgs.lib = { }; };
        }
        {
          missing = "fallback";
          mock = "fallback";
        };
  };

  homeLibFor = {
    "adds hm to an extensible lib, surviving further extends" =
      let
        result = (homeLibFor { lib.hm.marker = "hm"; } lib).extend (_: _: { other = 1; });
      in
      assertEq
        {
          inherit (result) other;
          hm = result.hm.marker;
          base = result ? attrNames;
        }
        {
          other = 1;
          hm = "hm";
          base = true;
        };
    "a plain attrset is merged with //" =
      assertEq (homeLibFor { lib.hm.marker = "hm"; } { base = true; })
        {
          base = true;
          hm.marker = "hm";
        };
    "no hm in home-manager yields an empty hm" = assertEq (homeLibFor { } { base = true; }).hm { };
  };

  mkSpecialArgs =
    let
      specialArgs =
        extraArgs:
        mkSpecialArgs {
          inherit extraArgs;
          inputs.real = true;
          namespace = "ns";
          lib.marker = "lib";
          purr.meta = { };
          system = "x86_64-linux";
          host = "myhost";
        };
    in
    {
      "adds host, system and purr to the shared args" = assertEq (specialArgs { }) {
        inputs.real = true;
        namespace = "ns";
        lib.marker = "lib";
        purr.meta = { };
        system = "x86_64-linux";
        host = "myhost";
      };
      "purr's own keys win over extraArgs" =
        assertSubset
          (specialArgs {
            namespace = "evil";
            inputs = "evil";
            host = "evil";
            custom = "kept";
          })
          {
            custom = "kept";
            namespace = "ns";
            inputs.real = true;
            host = "myhost";
          };
    };

  mkHomeManagerBridge = {
    "module list shape" =
      let
        count = args: builtins.length (bridge args);
      in
      assertEq
        {
          none = bridge { matchingHomes = [ ]; };
          linux = count { };
          linuxHasHm = builtins.elem hm.nixosModules.home-manager (bridge { });
          rootOnly = count { matchingHomes = [ (user "root") ]; };
          darwin = count darwinBridge;
          darwinHasHm = builtins.elem hm.darwinModules.home-manager (bridge darwinBridge);
        }
        {
          none = [ ];
          linux = 4;
          linuxHasHm = true;
          rootOnly = 3;
          darwin = 3;
          darwinHasHm = true;
        };
    "creates normal users, except root, that stay overridable" =
      assertEq
        (evalBridge {
          matchingHomes = [
            (user "alice")
            (user "bob")
            (user "root")
          ];
        } [ { users.users.bob.isNormalUser = false; } ]).users.users
        {
          alice.isNormalUser = true;
          bob.isNormalUser = false;
        };
    "home-manager defaults and extraSpecialArgs" =
      assertSubset
        (evalBridge {
          extraArgs.custom = "kept";
          homeLib.marker = "home-lib";
        } [ ]).home-manager
        {
          useGlobalPkgs = true;
          useUserPackages = true;
          extraSpecialArgs = {
            custom = "kept";
            namespace = "ns";
            system = "x86_64-linux";
            host = "myhost";
            purr = {
              meta.host = "myhost";
              systemMeta.name = "myhost";
              lib.marker = "home-lib";
            };
          };
        };
    "homeConfig merges across modules and stays per user" =
      let
        cfg =
          evalBridge
            {
              matchingHomes = [
                (user "alice")
                (user "bob")
              ];
            }
            [
              { purr.users.alice.homeConfig.home.packages = [ "git" ]; }
              { purr.users.alice.homeConfig.home.stateVersion = "24.11"; }
              { purr.users.bob.homeConfig.home.packages = [ "cowsay" ]; }
            ];
      in
      assertEq
        {
          alice = {
            inherit (homeOf cfg "alice") packages stateVersion;
          };
          bob = (homeOf cfg "bob").packages;
        }
        {
          alice = {
            packages = [ "git" ];
            stateVersion = "24.11";
          };
          bob = [ "cowsay" ];
        };
    "username and homeDirectory default per platform and stay overridable" =
      let
        homeFor = args: modules: {
          inherit (homeOf (evalBridge args modules) "alice") username homeDirectory;
        };
      in
      assertEq
        {
          linux = homeFor { } [ ];
          darwin = homeFor darwinBridge [ ];
          overridden = homeFor { } [
            {
              purr.users.alice.homeConfig.home = {
                username = "other";
                homeDirectory = "/srv/other";
              };
            }
          ];
        }
        {
          linux = {
            username = "alice";
            homeDirectory = "/home/alice";
          };
          darwin = {
            username = "alice";
            homeDirectory = "/Users/alice";
          };
          overridden = {
            username = "other";
            homeDirectory = "/srv/other";
          };
        };
    "root homeDirectory defaults to /root on linux and /var/root on darwin, overridable" =
      let
        rootArgs = {
          matchingHomes = [ (user "root") ];
        };
        homeFor = args: modules: {
          inherit (homeOf (evalBridge (rootArgs // args) modules) "root") username homeDirectory;
        };
      in
      assertEq
        {
          linux = homeFor { } [ ];
          darwin = homeFor darwinBridge [ ];
          overridden = homeFor { } [
            { purr.users.root.homeConfig.home.homeDirectory = "/custom/root"; }
          ];
        }
        {
          linux = {
            username = "root";
            homeDirectory = "/root";
          };
          darwin = {
            username = "root";
            homeDirectory = "/var/root";
          };
          overridden = {
            username = "root";
            homeDirectory = "/custom/root";
          };
        };
    "extra home modules apply to every user, the home module comes last" =
      let
        cfg = evalBridge {
          matchingHomes = [
            (user "alice")
            (user "bob")
          ];
          extraHomeModules = [ { home.packages = [ "extra" ]; } ];
        } [ ];
      in
      assertEq
        {
          packages = map (u: (homeOf cfg u).packages) [
            "alice"
            "bob"
          ];
          last = lib.last cfg.home-manager.users.alice.imports;
        }
        {
          packages = [
            [ "extra" ]
            [ "extra" ]
          ];
          last = homeModule;
        };
    "homeConfig concatenates lists from several modules" =
      assertEq
        (builtins.sort builtins.lessThan
          (homeOf (evalBridge { } [
            { purr.users.alice.homeConfig.home.packages = [ "a" ]; }
            { purr.users.alice.homeConfig.home.packages = [ "b" ]; }
          ]) "alice").packages
        )
        [
          "a"
          "b"
        ];
    "homeConfig accepts a function module receiving home arguments" =
      let
        cfg = evalBridge { } [
          {
            purr.users.alice.homeConfig =
              { pkgs, osConfig, ... }:
              {
                home.packages = [
                  pkgs.git
                  osConfig.marker
                ];
              };
          }
        ];
      in
      assertEq
        (homeWith {
          pkgs.git = "git-pkg";
          osConfig.marker = "from-os";
        } cfg "alice").packages
        [
          "git-pkg"
          "from-os"
        ];
    "homeConfig supports imports" =
      assertEq
        (homeOf (evalBridge { } [
          { purr.users.alice.homeConfig.imports = [ { home.stateVersion = "24.11"; } ]; }
        ]) "alice").stateVersion
        "24.11";
    "homeConfig honours mkIf" =
      assertEq
        (homeOf (evalBridge { } [
          { purr.users.alice.homeConfig = lib.mkIf true { home.packages = [ "on" ]; }; }
          { purr.users.alice.homeConfig.home.packages = lib.mkIf false [ "off" ]; }
          {
            purr.users.alice.homeConfig =
              { config, ... }:
              {
                home.stateVersion = lib.mkIf (config.home.username == "alice") "24.11";
              };
          }
        ]) "alice")
        {
          username = "alice";
          homeDirectory = "/home/alice";
          packages = [ "on" ];
          stateVersion = "24.11";
        };
    "homeConfig resolves mkDefault and mkForce priorities across modules" =
      assertSubset
        (homeOf (evalBridge { } [
          {
            purr.users.alice.homeConfig.home = {
              stateVersion = lib.mkDefault "default";
              homeDirectory = lib.mkForce "/forced";
              packages = [ "dropped" ];
            };
          }
          {
            purr.users.alice.homeConfig.home = {
              stateVersion = "plain";
              homeDirectory = "/plain";
              packages = lib.mkForce [ "forced" ];
            };
          }
        ]) "alice")
        {
          stateVersion = "plain";
          homeDirectory = "/forced";
          packages = [ "forced" ];
        };
    "homeConfig rejects a non-module value" =
      assertThrows
        (homeOf (evalBridge { } [ { purr.users.alice.homeConfig = "nope"; } ]) "alice").packages;
  };

  purrUsers =
    let
      noHm = mkMockInputs {
        eval = true;
        home-manager = null;
      };
      configure = users: {
        extraModules.nixos = [
          {
            purr.users = lib.genAttrs users (_: {
              homeConfig.home.packages = [ "x" ];
            });
          }
        ];
      };
      ignored =
        host: user:
        "purr.users.${user} is configured on host '${host}', but no matching home was linked for '${user}'; its homeConfig is ignored";
    in
    {
      "is declared on a host without homes or home-manager" =
        assertEq
          {
            unset = (linuxHost { inputs = noHm; }).config.purr.users;
            set =
              builtins.attrNames
                (linuxHost ({ inputs = noHm; } // configure [ "alice" ])).config.purr.users;
            darwin = (darwinHost { inputs = noHm; }).config.purr.users;
          }
          {
            unset = { };
            set = [ "alice" ];
            darwin = { };
          };
      "warns for a configured user without a linked home" =
        assertEq (withHome (configure [ "ghost" ])).config.warnings
          [ (ignored "myhost" "ghost") ];
      "warns once per unlinked user, also on darwin and without home-manager" =
        assertEq
          {
            darwin =
              (darwinHost {
                extraModules.darwin = [ { purr.users.ghost.homeConfig = { }; } ];
              }).config.warnings;
            noHm =
              (withHome (
                {
                  inputs = noHm;
                }
                // configure [
                  "alice"
                  "ghost"
                ]
              )).config.warnings;
          }
          {
            darwin = [ (ignored "mac1" "ghost") ];
            noHm = [
              (ignored "myhost" "alice")
              (ignored "myhost" "ghost")
            ];
          };
      "does not warn for linked users or unconfigured hosts" =
        assertEq
          {
            linked = (withHome (configure [ "alice" ])).config.warnings;
            unconfigured = (linuxHost { }).config.warnings;
          }
          {
            linked = [ ];
            unconfigured = [ ];
          };
    };

  buildSystemConfigs = {
    "hosts land in the output key of their format" =
      let
        result = buildSystems {
          discoveredSystems = {
            x86_64-linux.myhost = linux;
            aarch64-darwin.mac1 = darwin;
          };
        };
      in
      assertSubset result {
        nixosConfigurations.myhost = {
          _type = "nixosSystem";
          system = "x86_64-linux";
        };
        darwinConfigurations.mac1 = {
          _type = "darwinSystem";
          system = "aarch64-darwin";
        };
      };
    "the output keys are configs plus the metadata keys" =
      assertAttrNames (buildSystems { discoveredSystems.x86_64-linux.myhost = linux; })
        [
          "configSystems"
          "imageRecipes"
          "nixosConfigurations"
        ];
    "no systems yields only the metadata keys" = assertEq (buildSystems { discoveredSystems = { }; }) {
      configSystems = { };
      imageRecipes = { };
    };
    "inputs.darwin works as the nix-darwin input" =
      assertEq
        (darwinHost {
          inputs = mkMockInputs {
            eval = true;
            nix-darwin = null;
            darwin = mkMockDarwin { eval = true; };
          };
        })._type
        "darwinSystem";
    "a darwin host without nix-darwin throws" =
      assertThrows
        (darwinHost {
          inputs = mkMockInputs {
            eval = true;
            nix-darwin = null;
          };
        })._type;
    "configSystems maps hosts to their system per output key" =
      assertEq
        (buildSystems {
          discoveredSystems = {
            x86_64-linux.alpha = linux;
            aarch64-linux.beta = linux;
            aarch64-darwin.gamma = darwin;
          };
        }).configSystems
        {
          nixosConfigurations = {
            alpha = "x86_64-linux";
            beta = "aarch64-linux";
          };
          darwinConfigurations.gamma = "aarch64-darwin";
        };
    "purr.meta and purr.systemMetas reach specialArgs" =
      let
        macMeta = metaFor {
          name = "mac1";
          arch = "aarch64";
          format = "darwin";
        };
      in
      assertEq
        {
          linux = (linuxHost { }).specialArgs.purr;
          darwin = (darwinHost { }).specialArgs.purr;
        }
        {
          linux = {
            meta = metaFor { name = "myhost"; };
            systemMetas.myhost = metaFor { name = "myhost"; };
          };
          darwin = {
            meta = macMeta;
            systemMetas.mac1 = macMeta;
          };
        };
    "systemMetas covers every host and holds no config values" =
      let
        registry =
          (buildSystems {
            discoveredSystems = {
              x86_64-linux = {
                myhost = linux;
                other = linux;
              };
              aarch64-darwin.mac1 = darwin;
            };
          }).nixosConfigurations.myhost.specialArgs.purr.systemMetas;
      in
      assertEq
        {
          names = builtins.attrNames registry;
          configs = builtins.filter (m: m ? value || m ? cfg) (builtins.attrValues registry);
        }
        {
          names = [
            "mac1"
            "myhost"
            "other"
          ];
          configs = [ ];
        };
    "specialArgs carry host, system, namespace, inputs and the merged lib" =
      let
        spec =
          (linuxHost {
            namespace = "ns";
            importedPurrLib.greet = "hi";
          }).specialArgs;
      in
      assertEq
        {
          inherit (spec) host namespace system;
          inputs = builtins.attrNames spec.inputs;
          greet = spec.lib.ns.greet;
        }
        {
          host = "myhost";
          namespace = "ns";
          system = "x86_64-linux";
          inputs = [
            "home-manager"
            "nix-darwin"
            "nixpkgs"
          ];
          greet = "hi";
        };
    "autoInject sets a hostname that stays overridable" =
      let
        hostName = args: (linuxHost args).config.networking.hostName;
      in
      assertEq
        {
          default = hostName { };
          overridden = hostName { extraModules.nixos = [ { networking.hostName = "custom"; } ]; };
          off = hostName { autoInject = false; };
        }
        {
          default = "myhost";
          overridden = "custom";
          off = null;
        };
    "nixpkgsConfig and sharedOverlays merge with the host's own" =
      let
        nixpkgs =
          (linuxHost {
            nixpkgsConfig.allowUnfree = true;
            sharedOverlays = [ "shared" ];
            extraModules.nixos = [
              {
                nixpkgs.config.allowBroken = true;
                nixpkgs.overlays = [ "own" ];
              }
            ];
          }).config.nixpkgs;
      in
      assertEq
        {
          inherit (nixpkgs) config;
          overlays = builtins.sort builtins.lessThan nixpkgs.overlays;
        }
        {
          config = {
            allowUnfree = true;
            allowBroken = true;
          };
          overlays = [
            "own"
            "shared"
          ];
        };
    "extraModules go to their own format, before the host module" =
      let
        extra.services.openssh.enable = true;
        ssh = host: host.config.services.openssh.enable;
      in
      assertEq
        {
          linux = ssh (linuxHost {
            extraModules.nixos = [ extra ];
          });
          linuxIgnoresDarwin = ssh (linuxHost {
            extraModules.darwin = [ extra ];
          });
          darwin = ssh (darwinHost {
            extraModules.darwin = [ extra ];
          });
          darwinIgnoresNixos = ssh (darwinHost {
            extraModules.nixos = [ extra ];
          });
          last = lib.last (linuxHost { extraModules.nixos = [ extra ]; }).modules;
        }
        {
          linux = true;
          linuxIgnoresDarwin = false;
          darwin = true;
          darwinIgnoresNixos = false;
          last = linux;
        };
    "image hosts are in imageRecipes; image-only ones are not deployed" =
      let
        result = buildSystems {
          discoveredSystems.x86_64-linux = {
            isobuilder = image;
            isodeploy = fx "image-deployable";
            myhost = linux;
          };
        };
      in
      assertEq
        {
          configs = builtins.attrNames result.nixosConfigurations;
          recipes = builtins.attrNames result.imageRecipes;
          recipe = {
            inherit (result.imageRecipes.isobuilder) system images;
            iso = result.imageRecipes.isobuilder.cfg.config.system.build.images.iso;
          };
        }
        {
          configs = [
            "isodeploy"
            "myhost"
          ];
          recipes = [
            "isobuilder"
            "isodeploy"
          ];
          recipe = {
            system = "x86_64-linux";
            images = [ "iso" ];
            iso = "iso-drv";
          };
        };
    "a lone image-only host leaves no nixosConfigurations" =
      assertAttrNames (buildSystems { discoveredSystems.x86_64-linux.myhost = image; })
        [
          "configSystems"
          "imageRecipes"
        ];
    "darwin images are ignored" =
      assertEq
        (buildSystems {
          discoveredSystems.aarch64-darwin.mac1 = darwin;
          hostsMeta.mac1.images = [ "iso" ];
        }).imageRecipes
        { };
  };

  homeBridge = {
    "a linked home gets the hm module, a user and its home config" =
      let
        cfg = withHome { };
      in
      assertEq
        {
          hmModule = builtins.elem inputs.home-manager.nixosModules.home-manager cfg.modules;
          users = builtins.attrNames cfg.config.users.users;
          homes = builtins.attrNames cfg.config.home-manager.users;
          inherit (homeOf cfg.config "alice") username homeDirectory;
          last = lib.last cfg.config.home-manager.users.alice.imports;
        }
        {
          hmModule = true;
          users = [ "alice" ];
          homes = [ "alice" ];
          username = "alice";
          homeDirectory = "/home/alice";
          last = homeModule;
        };
    "root is bridged without a user, other hosts' homes are not bridged" =
      let
        cfg = linuxHost {
          discoveredHomes.x86_64-linux = {
            "alice@myhost" = homeModule;
            "root@myhost" = homeModule;
            "carol@other" = homeModule;
          };
        };
      in
      assertEq
        {
          users = builtins.attrNames cfg.config.users.users;
          homes = builtins.attrNames cfg.config.home-manager.users;
        }
        {
          users = [ "alice" ];
          homes = [
            "alice"
            "root"
          ];
        };
    "darwin hosts are bridged without users.users" =
      let
        cfg = darwinHost { discoveredHomes.aarch64-darwin."alice@mac1" = homeModule; };
      in
      assertEq
        {
          inherit (cfg.config.users) users;
          hmModule = builtins.elem inputs.home-manager.darwinModules.home-manager cfg.modules;
          inherit (homeOf cfg.config "alice") homeDirectory;
        }
        {
          users = { };
          hmModule = true;
          homeDirectory = "/Users/alice";
        };
    "purr.meta.homes lists the homes of every architecture" =
      assertEq
        (builtins.sort (a: b: a.user < b.user)
          (linuxHost {
            discoveredHomes = {
              x86_64-linux."alice@myhost" = homeModule;
              aarch64-linux."bob@myhost" = homeModule;
            };
          }).specialArgs.purr.meta.homes
        )
        [
          {
            host = "myhost";
            user = "alice";
          }
          {
            host = "myhost";
            user = "bob";
          }
        ];
    "without home-manager nothing is bridged" =
      let
        cfg = withHome {
          inputs = mkMockInputs {
            eval = true;
            home-manager = null;
          };
        };
      in
      assertEq
        {
          homes = cfg.specialArgs.purr.meta.homes;
          users = cfg.config.users.users;
          bridged = cfg.config.home-manager.users;
        }
        {
          homes = [ ];
          users = { };
          bridged = { };
        };
    "extraModules.home and purr.users.<name>.homeConfig reach the home" =
      let
        cfg = withHome {
          extraModules = {
            home = [ { home.packages = [ "extra" ]; } ];
            nixos = [ { purr.users.alice.homeConfig.home.stateVersion = "24.11"; } ];
          };
        };
      in
      assertSubset (homeOf cfg.config "alice") {
        packages = [ "extra" ];
        stateVersion = "24.11";
      };
    "bridged homes see the host data and purr.lib, but no lib override" =
      let
        args =
          (withHome {
            namespace = "ns";
            importedPurrLib.greet = "hi";
            extraArgs.custom = "kept";
          }).config.home-manager.extraSpecialArgs;
      in
      assertEq
        {
          inherit (args)
            host
            namespace
            system
            custom
            ;
          systemMeta = args.purr.systemMeta.name;
          registry = builtins.attrNames args.purr.systemMetas;
          greet = args.purr.lib.ns.greet;
          hasLib = args ? lib;
        }
        {
          host = "myhost";
          namespace = "ns";
          system = "x86_64-linux";
          custom = "kept";
          systemMeta = "myhost";
          registry = [ "myhost" ];
          greet = "hi";
          hasLib = false;
        };
    "bridged purr.meta is home-shaped, purr.systemMeta is the full host meta" =
      let
        inherit ((withHome { hostsMeta.myhost.tier = "gold"; }).config.home-manager.extraSpecialArgs)
          purr
          ;
      in
      assertEq
        {
          metaKeys = builtins.attrNames purr.meta;
          inherit (purr) meta systemMeta;
        }
        {
          metaKeys = [
            "arch"
            "archFormat"
            "format"
            "host"
            "isDarwin"
            "isLinux"
            "system"
          ];
          meta = {
            host = "myhost";
            arch = "x86_64";
            archFormat = "x86_64-linux";
            format = "linux";
            system = "x86_64-linux";
            isDarwin = false;
            isLinux = true;
          };
          systemMeta = metaFor { name = "myhost"; } // {
            tier = "gold";
            homes = [
              {
                user = "alice";
                host = "myhost";
              }
            ];
          };
        };
  };

  hostMeta =
    let
      metaOf =
        recipes: name: args:
        (buildSystems ({ discoveredSystems.x86_64-linux.${name} = recipes; } // args))
        .imageRecipes.${name}.cfg.specialArgs.purr.meta;
    in
    {
      "meta.nix images make a host image-only and reach purr.meta" =
        assertSubset (metaOf image "myhost" { })
          {
            images = [ "iso" ];
            deployable = false;
            name = "myhost";
            system = "x86_64-linux";
          };
      "meta.nix functions get their arguments" = assertSubset (metaOf (fx "meta-function") "myhost" { }) {
        images = [ "iso" ];
        tier = "from-function-x86_64";
      };
      "hostsMeta deep-merges over meta.nix" =
        assertSubset
          (metaOf (fx "meta-merge") "myhost" {
            hostsMeta.myhost = {
              labels = {
                env = "prod";
                extra = true;
              };
              images = [ "qemu" ];
            };
          })
          {
            images = [ "qemu" ];
            labels = {
              env = "prod";
              team = "core";
              extra = true;
            };
          };
      "reserved keys from meta.nix and hostsMeta are dropped" =
        assertEq
          {
            fromFile = (metaOf (fx "meta-reserved") "myhost" { }).name;
            fromConfig = (linuxHost { hostsMeta.myhost.name = "evil"; }).specialArgs.purr.meta.name;
          }
          {
            fromFile = "myhost";
            fromConfig = "myhost";
          };
      "hostsMeta images make a host image-only unless deployable is set" =
        let
          result =
            meta:
            buildSystems {
              discoveredSystems.x86_64-linux.myhost = linux;
              hostsMeta.myhost = meta;
            };
        in
        assertEq
          {
            imageOnly = (result { images = [ "iso" ]; }) ? nixosConfigurations;
            deployable =
              (result {
                images = [ "iso" ];
                deployable = true;
              })
                ? nixosConfigurations;
          }
          {
            imageOnly = false;
            deployable = true;
          };
      "custom keys reach darwin hosts" =
        assertSubset (darwinHost { hostsMeta.mac1.customKey = "darwin-value"; }).specialArgs.purr.meta
          {
            name = "mac1";
            customKey = "darwin-value";
            deployable = true;
          };
      "non-list images throw" = assertThrows (metaOf linux "myhost" { hostsMeta.myhost.images = "iso"; });
      "a meta.nix that is not an attrset throws" = assertThrows (
        metaOf (fx "meta-not-attrs") "myhost" { }
      );
      "hostsMeta for an unknown host throws" =
        assertThrows
          (buildSystems {
            discoveredSystems.x86_64-linux.myhost = linux;
            hostsMeta.ghost = { };
          }).nixosConfigurations;
    };

  roles =
    let
      twoNixpkgs = mkMockInputs {
        eval = true;
        nixpkgs = nixpkgsBuilding "np-default";
        nixpkgs-unstable = nixpkgsBuilding "np-unstable";
      };
      importing = mkMockInputs {
        nixpkgs = nixpkgsImporting "np-default";
        nixpkgs-unstable = nixpkgsImporting "np-unstable";
      };
      tagged = tag: (mkMockHomeManager { eval = true; }) // { nixosModules.home-manager._file = tag; };
      unstable.hostsMeta.myhost.roles.nixpkgs = "nixpkgs-unstable";
    in
    {
      "nixpkgs defaults to the effective input, meta.roles.nixpkgs picks another" =
        let
          cfgs =
            (buildSystems (
              unstable
              // {
                inputs = twoNixpkgs;
                discoveredSystems.x86_64-linux = {
                  myhost = linux;
                  other = linux;
                };
              }
            )).nixosConfigurations;
        in
        assertEq
          {
            myhost = cfgs.myhost.nixpkgsMarker;
            other = cfgs.other.nixpkgsMarker;
          }
          {
            myhost = "np-unstable";
            other = "np-default";
          };
      "effectiveInputs drive the build while modules see the raw inputs" =
        let
          cfg = linuxHost {
            inputs = mkMockInputs {
              eval = true;
              nixpkgs = nixpkgsBuilding "raw-np";
              rawMarker = "raw-only";
            };
            effectiveInputs = mkMockInputs {
              eval = true;
              nixpkgs = nixpkgsBuilding "eff-np";
              effOnly = true;
            };
          };
        in
        assertEq
          {
            built = cfg.nixpkgsMarker;
            rawVisible = cfg.specialArgs.inputs.rawMarker or null;
            effectiveHidden = cfg.specialArgs.inputs ? effOnly;
          }
          {
            built = "eff-np";
            rawVisible = "raw-only";
            effectiveHidden = false;
          };
      "meta.roles.home-manager selects another home-manager for the bridge" =
        let
          one = tagged "hm-one";
          two = tagged "hm-two";
          inherit
            (withHome {
              inputs = mkMockInputs {
                eval = true;
                home-manager = one;
                home-manager-unstable = two;
              };
              hostsMeta.myhost.roles."home-manager" = "home-manager-unstable";
            })
            modules
            ;
        in
        assertEq
          {
            two = builtins.elem two.nixosModules.home-manager modules;
            one = builtins.elem one.nixosModules.home-manager modules;
          }
          {
            two = true;
            one = false;
          };
      "meta.roles.nix-darwin selects another nix-darwin" =
        let
          darwinSystem = marker: { lib.darwinSystem = args: args // { inherit marker; }; };
        in
        assertEq
          (darwinHost {
            inputs = mkMockInputs {
              nix-darwin = darwinSystem "nd-one";
              nix-darwin-unstable = darwinSystem "nd-two";
            };
            hostsMeta.mac1.roles.nix-darwin = "nix-darwin-unstable";
          }).marker
          "nd-two";
      "a role naming a missing input throws" =
        assertThrows
          (linuxHost {
            hostsMeta.myhost.roles.nixpkgs = "nixpkgs-stable";
          }).system;
      "a non-string role throws" =
        assertThrows
          (linuxHost {
            hostsMeta.myhost.roles.nixpkgs = [ "nixpkgs" ];
          }).system;
      "the host's lib follows its nixpkgs" =
        let
          cfgs =
            (buildSystems (
              unstable
              // {
                inputs = mkMockInputs {
                  eval = true;
                  nixpkgs = nixpkgsWithLib "default-lib" (mkMockNixpkgs {
                    eval = true;
                  });
                  nixpkgs-unstable = nixpkgsWithLib "unstable-lib" (mkMockNixpkgs {
                    eval = true;
                  });
                };
                discoveredSystems.x86_64-linux = {
                  myhost = linux;
                  other = linux;
                };
              }
            )).nixosConfigurations;
        in
        assertEq
          {
            myhost = cfgs.myhost.specialArgs.lib.libMarker;
            other = cfgs.other.specialArgs.lib.libMarker;
          }
          {
            myhost = "unstable-lib";
            other = "default-lib";
          };
      "a standalone home takes its linked system's nixpkgs role" =
        assertSubset
          (alice (
            unstable
            // {
              inputs = importing;
              discoveredSystems.x86_64-linux.myhost = linux;
            }
          )).pkgs
          {
            marker = "np-unstable";
            system = "x86_64-linux";
          };
      "a home without a linked system uses the default nixpkgs" =
        assertEq
          (buildHomes {
            inputs = importing;
            discoveredHomes.x86_64-linux."alice@somewhere" = homeModule;
            discoveredSystems.x86_64-linux.myhost = linux;
          })."alice@somewhere".pkgs.marker
          "np-default";
      "a home's pkgs come from effectiveInputs" =
        assertEq
          (alice {
            inherit inputs;
            effectiveInputs = importing;
          }).pkgs.marker
          "np-default";
      "home purr.lib follows the linked system, the eval lib stays global" =
        let
          args =
            (alice (
              unstable
              // {
                inputs = mkMockInputs {
                  nixpkgs = nixpkgsWithLib "default-lib" (mkMockNixpkgs { });
                  nixpkgs-unstable = nixpkgsWithLib "unstable-lib" (mkMockNixpkgs { });
                };
                lib = lib.extend (_: _: { evalLibMarker = "global-eval"; });
                discoveredSystems.x86_64-linux.myhost = linux;
              }
            )).extraSpecialArgs;
        in
        assertEq
          {
            evalLib = args.lib.evalLibMarker or "missing";
            purrLib = args.purr.lib.libMarker or "missing";
          }
          {
            evalLib = "global-eval";
            purrLib = "unstable-lib";
          };
    };

  extraArgs = {
    "systems get extraArgs but cannot lose purr keys" =
      assertSubset
        (linuxHost {
          namespace = "my-ns";
          extraArgs = {
            myCustom = "system-extra";
            namespace = "bad-ns";
            host = "bad-host";
          };
        }).specialArgs
        {
          myCustom = "system-extra";
          namespace = "my-ns";
          host = "myhost";
          purr.meta.name = "myhost";
        };
    "homes get extraArgs but cannot lose purr keys" =
      assertSubset
        (alice {
          namespace = "my-ns";
          extraArgs = {
            myHomeExtra = "home-extra";
            namespace = "bad-ns";
            user = "bad-user";
          };
        }).extraSpecialArgs
        {
          myHomeExtra = "home-extra";
          namespace = "my-ns";
          user = "alice";
          host = "myhost";
          purr.meta.user = "alice";
        };
    "bridged homes get extraArgs" =
      assertEq
        (withHome { extraArgs.custom = "bridge-extra"; }).config.home-manager.extraSpecialArgs.custom
        "bridge-extra";
  };

  buildHomeConfigs = {
    "no home-manager input yields nothing" = assertEq (buildHomes {
      inputs = mkMockInputs { home-manager = null; };
    }) { };
    "no homes yields nothing" = assertEq (buildHomes { discoveredHomes = { }; }) { };
    "the linked system's home-manager role works without a default input" =
      let
        hmAlt = mkMockHomeManager { eval = true; } // {
          nixosModules.home-manager._file = "hm-alt";
        };
        args = {
          inputs = mkMockInputs {
            eval = true;
            home-manager = null;
            hm-alt = hmAlt;
          };
          discoveredSystems.x86_64-linux.myhost = linux;
          hostsMeta.myhost.roles.home-manager = "hm-alt";
        };
        homes = buildHomes (
          args
          // {
            discoveredHomes.x86_64-linux = {
              "alice@myhost" = homeModule;
              "alice@somewhere" = homeModule;
            };
          }
        );
        host = withHome args;
      in
      assertEq
        {
          homes = builtins.attrNames homes;
          type = homes."alice@myhost"._type;
          bridged = builtins.attrNames host.config.home-manager.users;
          hmModule = builtins.elem hmAlt.nixosModules.home-manager host.modules;
        }
        {
          homes = [ "alice@myhost" ];
          type = "homeConfiguration";
          bridged = [ "alice" ];
          hmModule = true;
        };
    "an invalid home-manager role throws" =
      assertThrows
        (alice {
          discoveredSystems.x86_64-linux.myhost = linux;
          hostsMeta.myhost.roles.home-manager = "hm-missing";
        })._type;
    "homes are keyed by user@host across architectures" =
      assertAttrNames
        (buildHomes {
          discoveredHomes = {
            x86_64-linux = {
              "alice@myhost" = homeModule;
              "bob@other" = homeModule;
            };
            aarch64-darwin."alice@macbook" = homeModule;
          };
        })
        [
          "alice@macbook"
          "alice@myhost"
          "bob@other"
        ];
    "homeManager works as an alias input" =
      assertEq
        (alice {
          inputs = mkMockInputs {
            eval = true;
            home-manager = null;
            homeManager = mkMockHomeManager { eval = true; };
          };
        }).extraSpecialArgs.purr.meta.user
        "alice";
    "purr.meta describes the home" =
      let
        homes = buildHomes {
          discoveredHomes = {
            x86_64-linux."alice@myhost" = homeModule;
            aarch64-darwin."alice@macbook" = homeModule;
          };
        };
        purrOf = name: removeAttrs homes.${name}.extraSpecialArgs.purr [ "lib" ];
      in
      assertEq
        {
          linux = purrOf "alice@myhost";
          darwinMeta = (purrOf "alice@macbook").meta;
        }
        {
          linux = {
            meta = {
              user = "alice";
              host = "myhost";
              arch = "x86_64";
              archFormat = "x86_64-linux";
              format = "linux";
              system = "x86_64-linux";
              isDarwin = false;
              isLinux = true;
            };
            systemMeta = null;
            systemMetas = { };
          };
          darwinMeta = {
            user = "alice";
            host = "macbook";
            arch = "aarch64";
            archFormat = "aarch64-darwin";
            format = "darwin";
            system = "aarch64-darwin";
            isDarwin = true;
            isLinux = false;
          };
        };
    "extraSpecialArgs carry namespace, system, inputs, user, host and lib" =
      let
        args = (alice { namespace = "my-ns"; }).extraSpecialArgs;
      in
      assertEq
        {
          inherit (args)
            namespace
            system
            user
            host
            ;
          inputs = builtins.attrNames args.inputs;
          hasLib = args.lib ? attrNames;
          hasPurrLib = args ? purrLib;
        }
        {
          namespace = "my-ns";
          system = "x86_64-linux";
          user = "alice";
          host = "myhost";
          inputs = [
            "home-manager"
            "nix-darwin"
            "nixpkgs"
          ];
          hasLib = true;
          hasPurrLib = false;
        };
    "hm is added to the eval lib and purr.lib, the namespace lib to purr.lib" =
      let
        homeManager = mkMockHomeManager { eval = true; };
        args =
          (alice {
            inputs = mkMockInputs {
              eval = true;
              home-manager = homeManager // {
                lib = homeManager.lib // {
                  hm.marker = "hm";
                };
              };
            };
            namespace = "ns";
            importedPurrLib.greet = "hi";
          }).extraSpecialArgs;
      in
      assertEq
        {
          hm = args.lib.hm.marker;
          purrHm = args.purr.lib.hm.marker;
          greet = args.purr.lib.ns.greet;
        }
        {
          hm = "hm";
          purrHm = "hm";
          greet = "hi";
        };
    "pkgs are imported for the home's system with config and overlays" =
      assertSubset
        (buildHomes {
          discoveredHomes.aarch64-darwin."alice@macbook" = homeModule;
          nixpkgsConfig.allowUnfree = true;
          sharedOverlays = [ (_: _: { extra = "overlaid"; }) ];
        })."alice@macbook".pkgs
        {
          system = "aarch64-darwin";
          config.allowUnfree = true;
          extra = "overlaid";
        };
    "autoInject sets username and homeDirectory, overridable" =
      let
        fields = cfg: { inherit (cfg.config.home) username homeDirectory; };
        mac = (buildHomes { discoveredHomes.aarch64-darwin."alice@macbook" = homeModule; })."alice@macbook";
      in
      assertEq
        {
          linux = fields (alice { });
          darwin = fields mac;
          overridden = (alice { extraModules.home = [ { home.username = "other"; } ]; }).config.home.username;
          off = fields (alice {
            autoInject = false;
          });
        }
        {
          linux = {
            username = "alice";
            homeDirectory = "/home/alice";
          };
          darwin = {
            username = "alice";
            homeDirectory = "/Users/alice";
          };
          overridden = "other";
          off = {
            username = null;
            homeDirectory = null;
          };
        };
    "autoInject sets /root on linux and /var/root on darwin for root, overridable" =
      let
        fields = cfg: { inherit (cfg.config.home) username homeDirectory; };
        linuxRoot = (buildHomes { discoveredHomes.x86_64-linux."root@myhost" = homeModule; })."root@myhost";
        darwinRoot =
          (buildHomes { discoveredHomes.aarch64-darwin."root@macbook" = homeModule; })."root@macbook";
        overridden =
          (buildHomes {
            discoveredHomes.x86_64-linux."root@myhost" = homeModule;
            extraModules.home = [ { home.homeDirectory = "/custom/root"; } ];
          })."root@myhost";
      in
      assertEq
        {
          linux = fields linuxRoot;
          darwin = fields darwinRoot;
          overridden = overridden.config.home.homeDirectory;
        }
        {
          linux = {
            username = "root";
            homeDirectory = "/root";
          };
          darwin = {
            username = "root";
            homeDirectory = "/var/root";
          };
          overridden = "/custom/root";
        };
    "the home module comes last, after the extra modules" =
      let
        cfg = alice { extraModules.home = [ { home.packages = [ "extra" ]; } ]; };
      in
      assertEq
        {
          inherit (cfg.config.home) packages;
          modules = builtins.length cfg.modules;
          last = lib.last cfg.modules;
          off = (alice { autoInject = false; }).modules;
        }
        {
          packages = [ "extra" ];
          modules = 3;
          last = homeModule;
          off = [ homeModule ];
        };
    "systemMeta links to the matching system" =
      assertSubset
        (alice {
          discoveredSystems.x86_64-linux.myhost = linux;
          hostsMeta.myhost.tier = "gold";
        }).extraSpecialArgs.purr.systemMeta
        {
          name = "myhost";
          system = "x86_64-linux";
          tier = "gold";
          homes = [
            {
              user = "alice";
              host = "myhost";
            }
          ];
        };
    "systemMeta is null without a matching system, systemMetas has every host" =
      let
        purr' =
          (buildHomes {
            discoveredHomes.x86_64-linux."alice@somewhere" = homeModule;
            discoveredSystems.x86_64-linux = {
              myhost = linux;
              other = linux;
            };
          })."alice@somewhere".extraSpecialArgs.purr;
      in
      assertEq
        {
          inherit (purr') systemMeta;
          registry = builtins.attrNames purr'.systemMetas;
        }
        {
          systemMeta = null;
          registry = [
            "myhost"
            "other"
          ];
        };
  };
}
