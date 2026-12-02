# NixOS, nix-darwin, and Home Manager configuration builders.
{
  lib,
  meta,
  resolveInput,
  purrArgs,
  mergePurrLib,
}:
let
  baseLib = lib;

  inherit (lib)
    concatMap
    groupBy
    hasSuffix
    listToAttrs
    mapAttrs
    mkDefault
    mkOption
    optional
    optionalAttrs
    types
    ;

  inherit (meta)
    buildSystemRegistry
    parseArchFormat
    parseUserHost
    ;

  inherit (resolveInput)
    defaultHomeManager
    defaultNixDarwin
    resolveRole
    ;

  # Default home directory matching Linux / Darwin conventions for root and
  # regular users.
  defaultHomeDirectory =
    isDarwin: user:
    if user == "root" then
      (if isDarwin then "/var/root" else "/root")
    else if isDarwin then
      "/Users/${user}"
    else
      "/home/${user}";

  # Direct builder callers may omit `effectiveInputs`.
  withEffective =
    inputs: effectiveInputs: if effectiveInputs == null then inputs else effectiveInputs;

  # Effective-input key for a host role: `meta.roles.<role>` unless absent or
  # `null`, else the conventional default. Roles live under their own key so
  # they never collide with free-form meta keys.
  roleKey =
    hostMeta: role: default:
    let
      key = if hostMeta == null then null else hostMeta.roles.${role} or null;
    in
    if key == null then default else key;

  resolveOptionalRole =
    {
      effectiveInputs,
      key,
      context,
    }:
    if key == null then
      null
    else
      resolveRole {
        inherit
          context
          effectiveInputs
          key
          ;
      };

  # The merged lib handed to a host's modules. Its base is that host's
  # effective nixpkgs lib (real nixpkgs libs expose `attrNames`) re-merged with
  # the flake's namespace lib, so a host that switched nixpkgs gets matching
  # lib-derived metadata (`system.nixos.revision`, ...). Falls back to the
  # caller-provided merged lib when the host's nixpkgs is missing or is a mock.
  perHostLib =
    {
      effectiveInputs,
      meta,
      importedPurrLib,
      namespace,
      lib,
    }:
    let
      key = roleKey meta "nixpkgs" "nixpkgs";
      nixpkgsLib = if effectiveInputs ? ${key} then effectiveInputs.${key}.lib or null else null;
    in
    if nixpkgsLib != null && nixpkgsLib ? attrNames then
      mergePurrLib nixpkgsLib importedPurrLib namespace
    else
      lib;

  # The merged lib with home-manager's `hm` extension re-added. Uses `extend`
  # rather than `//` so the namespace lib and `hm` survive home-manager's own
  # later `extend` (its docs evaluation would otherwise lose `lib.hm`).
  homeLibFor =
    hm: lib':
    let
      ext = {
        hm = hm.lib.hm or { };
      };
    in
    if lib' ? extend then lib'.extend (_self: _super: ext) else lib' // ext;

  # `specialArgs` for NixOS/nix-darwin, also the base of standalone home
  # `extraSpecialArgs`. purr's keys override `extraArgs`.
  mkSpecialArgs =
    {
      extraArgs,
      inputs,
      namespace,
      lib,
      purr,
      system,
      host,
    }:
    (purrArgs {
      inherit
        extraArgs
        inputs
        lib
        namespace
        ;
    })
    // {
      inherit
        host
        purr
        system
        ;
    };

  # Declares `purr.users.<user>.homeConfig` on every NixOS / nix-darwin host,
  # so modules can set it whether or not the host links a home. The `key`
  # lets `mkHomeManagerBridge` import it too without a duplicate declaration.
  purrUsersOptionModule = {
    _file = toString ./configs.nix;
    key = "purr::purr-users-option";
    options.purr.users = mkOption {
      type = types.attrsOf (
        types.submodule {
          options.homeConfig = mkOption {
            type = types.deferredModule;
            default = { };
            description = "Home Manager module imported into this user's bridged home.";
          };
        }
      );
      default = { };
      description = ''
        Per-user Home Manager modules forwarded via the purr bridge. Set
        `purr.users.<name>.homeConfig` from any NixOS or nix-darwin module to a
        Home Manager module (attrset or function, with `imports`, `mkIf`, ...)
        for a user whose `homes/<arch>-<format>/<name>@<host>` is linked.
      '';
    };
  };

  # Build the list of NixOS / nix-darwin modules that wire Home Manager for a
  # host's linked `homes/<arch>-<format>/<user>@<host>` entries.
  #
  # Returns `[ ]` when the host has no matching homes; otherwise returns:
  #   1. `purrUsersOptionModule`
  #   2. Home Manager's own NixOS or Darwin module
  #   3. The bridge config module wiring `home-manager.{useGlobalPkgs,
  #      useUserPackages, extraSpecialArgs, users}`
  #   4. On Linux, auto-created `users.users.<user>.isNormalUser = mkDefault true`
  #      for every non-root linked home
  mkHomeManagerBridge =
    {
      format,
      isDarwin,
      matchingHomes,
      hmInput,
      homeLib,
      extraArgs,
      extraHomeModules,
      inputs,
      namespace,
      system,
      systemName,
      purr,
    }:
    if matchingHomes == [ ] then
      [ ]
    else
      let
        hmModule =
          if format == "darwin" then
            hmInput.darwinModules.home-manager
          else
            hmInput.nixosModules.home-manager;

        # Standalone homes' `purr.meta` shape minus `user`, which can't live in
        # host-wide `extraSpecialArgs`; the full host meta is `purr.systemMeta`.
        bridgedHomeMeta = {
          host = systemName;
          inherit (purr.meta)
            arch
            archFormat
            format
            isDarwin
            isLinux
            system
            ;
        };

        bridgeConfigModule =
          { config, ... }:
          {
            home-manager.useGlobalPkgs = mkDefault true;
            home-manager.useUserPackages = mkDefault true;
            # No `lib = homeLib` here: home-manager evaluates bridged homes
            # through `types.submoduleWith`, and overriding `lib` there drops
            # `lib.hm` during option collection. The merged lib is exposed as
            # `purr.lib` instead.
            # TODO: pass `lib = homeLib` and drop `purr.lib` once home-manager
            # fixes this upstream.
            home-manager.extraSpecialArgs = extraArgs // {
              inherit
                inputs
                namespace
                system
                ;
              host = systemName;
              purr = purr // {
                meta = bridgedHomeMeta;
                systemMeta = purr.meta;
                lib = homeLib;
              };
            };
            home-manager.users = listToAttrs (
              builtins.map (h: {
                name = h.user;
                value = {
                  imports = extraHomeModules ++ [
                    (config.purr.users.${h.user}.homeConfig or { })
                    # Same injection as standalone homes in `buildHomeConfigs`.
                    {
                      _module.args.user = h.user;
                      home.username = mkDefault h.user;
                      home.homeDirectory = mkDefault (defaultHomeDirectory isDarwin h.user);
                    }
                    h.path
                  ];
                };
              }) matchingHomes
            );
          };

        nonRootHomes = builtins.filter (h: h.user != "root") matchingHomes;
        usersModules = optional (format == "linux" && nonRootHomes != [ ]) {
          users.users = listToAttrs (
            builtins.map (h: {
              name = h.user;
              value = {
                isNormalUser = mkDefault true;
              };
            }) nonRootHomes
          );
        };
      in
      [
        purrUsersOptionModule
        hmModule
        bridgeConfigModule
      ]
      ++ usersModules;

  buildSystemConfigs =
    {
      discoveredSystems,
      discoveredHomes,
      inputs,
      effectiveInputs ? null,
      namespace ? null,
      nixpkgsConfig ? { },
      extraModules ? { },
      extraArgs ? { },
      hostsMeta ? { },
      autoInject ? true,
      lib ? baseLib,
      importedPurrLib ? null,
      sharedOverlays ? [ ],
      systemRegistry ? null,
    }:
    let
      einputs = withEffective inputs effectiveInputs;

      # Callers building both systems and homes pass one shared
      # `systemRegistry` so each host's meta (and its warnings) is evaluated
      # once; standalone callers get their own.
      registryInfo =
        if systemRegistry != null then
          systemRegistry
        else
          buildSystemRegistry {
            inherit
              discoveredHomes
              discoveredSystems
              effectiveInputs
              extraArgs
              hostsMeta
              inputs
              lib
              namespace
              ;
          };
      inherit (registryInfo) hostMeta registry;

      # Second pass: build the actual system config values. Reads only metadata
      # from `hostMeta` plus the registry for `purr.systemMetas`: no cycles.
      hostEntries = builtins.map (
        {
          archFormat,
          deployable,
          format,
          images,
          isDarwin,
          matchingHomes,
          meta,
          outputKey,
          system,
          systemName,
          ...
        }:
        let
          sysModule = discoveredSystems.${archFormat}.${systemName};
          context = "host '${systemName}'";

          purr = {
            inherit meta;
            systemMetas = registry;
          };

          # Resolve this host's effective inputs for the roles purr consumes.
          # `meta.roles.<role>` wins when set; otherwise the conventional key
          # from the effective inputs (the `inputsFor` result) is used.
          nixpkgsInput = resolveRole {
            effectiveInputs = einputs;
            key = roleKey meta "nixpkgs" "nixpkgs";
            inherit context;
          };
          ndInput = resolveOptionalRole {
            effectiveInputs = einputs;
            key = roleKey meta "nix-darwin" (defaultNixDarwin einputs);
            inherit context;
          };
          hmInput = resolveOptionalRole {
            effectiveInputs = einputs;
            key = roleKey meta "home-manager" (defaultHomeManager einputs);
            inherit context;
          };

          # The lib handed to this host's modules follows the host's own
          # nixpkgs (so lib-derived metadata matches), not the global default.
          hostLib = perHostLib {
            effectiveInputs = einputs;
            inherit
              importedPurrLib
              lib
              meta
              namespace
              ;
          };
          homeLib = if hmInput != null then homeLibFor hmInput hostLib else null;

          homeModules = mkHomeManagerBridge {
            inherit
              extraArgs
              format
              hmInput
              homeLib
              inputs
              isDarwin
              matchingHomes
              namespace
              purr
              system
              systemName
              ;
            extraHomeModules = extraModules.home or [ ];
          };

          linkedUsers = map (h: h.user) matchingHomes;
          unlinkedUsersModule =
            { config, options, ... }:
            {
              _file = toString ./configs.nix;
              config = optionalAttrs (options ? warnings) {
                warnings = map (
                  u:
                  "purr.users.${u} is configured on host '${systemName}', but no matching home was linked for '${u}'; its homeConfig is ignored"
                ) (builtins.filter (u: !(builtins.elem u linkedUsers)) (builtins.attrNames config.purr.users));
              };
            };

          # Default priority, not `mkDefault`: both options merge (deep merge /
          # list concat), so a host's own plain values combine with these
          # instead of replacing them. Use `mkForce` to replace.
          systemModules = [
            {
              nixpkgs.config = nixpkgsConfig;
              nixpkgs.overlays = sharedOverlays;
            }
            {
              options.nixpkgs.system = mkOption {
                type = types.str;
                internal = true;
                visible = false;
              };
            }
          ];
          autoInjectModules = optional autoInject {
            networking.hostName = mkDefault systemName;
          };
          extraSystemModules = extraModules.${if format == "darwin" then "darwin" else "nixos"} or [ ];

          modules =
            autoInjectModules
            ++ systemModules
            ++ [
              purrUsersOptionModule
              unlinkedUsersModule
            ]
            ++ extraSystemModules
            ++ [ sysModule ]
            ++ homeModules;
          specialArgs = mkSpecialArgs {
            inherit
              extraArgs
              inputs
              namespace
              purr
              system
              ;
            host = systemName;
            lib = hostLib;
          };

          value =
            if format == "linux" then
              nixpkgsInput.lib.nixosSystem {
                inherit
                  modules
                  specialArgs
                  system
                  ;
              }
            else if format == "darwin" then
              if ndInput != null then
                ndInput.lib.darwinSystem {
                  inherit
                    modules
                    specialArgs
                    system
                    ;
                }
              else
                throw "darwin system '${systemName}' requires a nix-darwin input (add inputs.nix-darwin or inputs.darwin, or set meta.roles.nix-darwin)"
            else
              throw "unsupported format '${format}' for system '${systemName}'";
        in
        {
          inherit
            deployable
            images
            outputKey
            system
            systemName
            value
            ;
        }
      ) hostMeta;

      deployableEntries = builtins.filter (e: e.deployable) hostEntries;
      byOutputKey = groupBy ({ outputKey, ... }: outputKey) deployableEntries;

      configs = mapAttrs (
        _outputKey: entries:
        listToAttrs (
          builtins.map (
            { systemName, value, ... }:
            {
              name = systemName;
              inherit value;
            }
          ) entries
        )
      ) byOutputKey;

      # host -> system, so hydraJobs can group configs by system without
      # forcing `cfg.pkgs` (reading `cfg.pkgs.system` evaluates nixpkgs/stdenv
      # just to obtain a string that is already known here).
      configSystems = mapAttrs (
        _outputKey: entries:
        listToAttrs (
          builtins.map (
            { systemName, system, ... }:
            {
              name = systemName;
              value = system;
            }
          ) entries
        )
      ) byOutputKey;
    in
    configs
    // {
      inherit configSystems;

      imageRecipes = listToAttrs (
        builtins.map (e: {
          name = e.systemName;
          value = {
            inherit (e) system images;
            cfg = e.value;
          };
        }) (builtins.filter (e: e.images != [ ] && e.outputKey == "nixosConfigurations") hostEntries)
      );
    };

  buildHomeConfigs =
    {
      discoveredHomes,
      discoveredSystems ? { },
      inputs,
      effectiveInputs ? null,
      namespace ? null,
      nixpkgsConfig ? { },
      extraModules ? { },
      extraArgs ? { },
      hostsMeta ? { },
      autoInject ? true,
      lib ? baseLib,
      importedPurrLib ? null,
      sharedOverlays ? [ ],
      systemRegistry ? null,
    }:
    let
      einputs = withEffective inputs effectiveInputs;
      defaultHmKey =
        let
          key = defaultHomeManager einputs;
        in
        if key != null && einputs.${key} != null then key else null;

      registryInfo =
        if systemRegistry != null then
          systemRegistry
        else
          buildSystemRegistry {
            inherit
              discoveredHomes
              discoveredSystems
              effectiveInputs
              extraArgs
              hostsMeta
              inputs
              lib
              namespace
              ;
          };
      inherit (registryInfo) registry;

      buildHome =
        archFormat: userHost:
        let
          parsed = parseArchFormat archFormat;
          inherit (parsed) arch format;
          system =
            if format == "darwin" then
              "${arch}-darwin"
            else if format == "linux" then
              "${arch}-linux"
            else
              throw "unsupported format '${format}' in homes directory: purr only supports 'linux' and 'darwin'.";
          hostParsed = parseUserHost userHost;
          isDarwin = hasSuffix "darwin" archFormat;
          context = "home '${userHost}'";
          systemMeta = registry.${hostParsed.host} or null;
          # A home inherits its linked system's roles; without a matching
          # system it falls back to the effective-input defaults.
          hmKey = roleKey systemMeta "home-manager" defaultHmKey;
          hm = resolveRole {
            effectiveInputs = einputs;
            key = hmKey;
            inherit context;
          };
          nixpkgsInput = resolveRole {
            effectiveInputs = einputs;
            key = roleKey systemMeta "nixpkgs" "nixpkgs";
            inherit context;
          };
          pkgs = import nixpkgsInput {
            inherit system;
            config = nixpkgsConfig;
            overlays = sharedOverlays;
          };
          # The lib purr exposes to home modules follows the home's own
          # nixpkgs. home-manager's own evaluation lib stays on the
          # caller-provided merged lib (matching home-manager's pinned
          # nixpkgs), so per-host replacement only surfaces via `purr.lib`.
          hostLib = perHostLib {
            effectiveInputs = einputs;
            meta = systemMeta;
            inherit
              importedPurrLib
              lib
              namespace
              ;
          };
          hmEvalLib = homeLibFor hm lib;
          purrLib = homeLibFor hm hostLib;
          autoInjectModules = optional autoInject {
            home.username = mkDefault hostParsed.user;
            home.homeDirectory = mkDefault (defaultHomeDirectory isDarwin hostParsed.user);
          };
          purr = {
            meta = {
              inherit (hostParsed) user host;
              inherit
                arch
                archFormat
                format
                isDarwin
                system
                ;
              isLinux = !isDarwin;
            };
            inherit systemMeta;
            systemMetas = registry;
            # Also set for bridged homes, which can't get it as `lib`
            # (see `mkHomeManagerBridge`).
            lib = purrLib;
          };
        in
        optional (hmKey != null) {
          name = userHost;
          value = hm.lib.homeManagerConfiguration {
            inherit pkgs;
            # home-manager's default `pkgs.lib` lacks the `hm` extension
            # its own modules use (`lib.hm.deprecations`, ...).
            lib = hmEvalLib;
            modules =
              autoInjectModules ++ extraModules.home or [ ] ++ [ discoveredHomes.${archFormat}.${userHost} ];
            extraSpecialArgs =
              (mkSpecialArgs {
                inherit
                  extraArgs
                  inputs
                  namespace
                  purr
                  system
                  ;
                inherit (hostParsed) host;
                lib = hmEvalLib;
              })
              // {
                inherit (hostParsed) user;
              };
          };
        };
    in
    listToAttrs (
      concatMap (
        archFormat:
        concatMap (buildHome archFormat) (builtins.attrNames discoveredHomes.${archFormat} or { })
      ) (builtins.attrNames discoveredHomes)
    );
in
{
  inherit
    buildHomeConfigs
    buildSystemConfigs
    homeLibFor
    mkHomeManagerBridge
    mkSpecialArgs
    perHostLib
    purrUsersOptionModule
    ;
}
