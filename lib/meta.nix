# Host metadata, the system registry, and lazy image extraction. Works on
# discovered paths and metadata only and never forces a system config, so the
# registry stays cycle-free and can be shared by systems, homes and hydraJobs.
{ lib, resolveInput }:
let
  baseLib = lib;

  inherit (lib)
    concatMap
    elem
    filterAttrs
    foldl'
    hasSuffix
    listToAttrs
    ;

  # Split `<arch>-<format>` (e.g. `"x86_64-linux"` -> `{ arch = "x86_64"; format = "linux"; }`).
  # Malformed inputs yield `{ arch = null; format = null; }`.
  parseArchFormat =
    archFormat:
    let
      parts = builtins.match "([^-]+)-(.*)" archFormat;
    in
    if parts == null then
      {
        arch = null;
        format = null;
      }
    else
      {
        arch = builtins.head parts;
        format = builtins.elemAt parts 1;
      };

  # Split `<user>@<host>` (e.g. `"alice@server"` -> `{ user = "alice"; host = "server"; }`).
  # Malformed inputs yield `{ user = null; host = null; }`.
  parseUserHost =
    userHost:
    let
      parts = builtins.match "([^@]+)@(.*)" userHost;
    in
    if parts == null then
      {
        user = null;
        host = null;
      }
    else
      {
        user = builtins.head parts;
        host = builtins.elemAt parts 1;
      };

  # Map a system format (`"linux"` or `"darwin"`) to its flake output key.
  formatOutputKey =
    format:
    if format == "linux" then
      "nixosConfigurations"
    else if format == "darwin" then
      "darwinConfigurations"
    else
      throw "unsupported format '${format}': purr only supports 'linux' and 'darwin'. Put your system configs under systems/<arch>-linux/ or systems/<arch>-darwin/.";

  # Find every discovered home (`<user>@<host>`) across all architectures whose
  # host matches `hostName`, returning `[ { user, path } ]`.
  findMatchingHomes =
    discoveredHomes: hostName:
    concatMap (
      dArch:
      let
        homes = discoveredHomes.${dArch} or { };
        matches = builtins.filter (d: (parseUserHost d).host == hostName) (builtins.attrNames homes);
      in
      builtins.map (d: {
        inherit (parseUserHost d) user;
        path = homes.${d};
      }) matches
    ) (builtins.attrNames discoveredHomes);

  # Auto-generated meta keys that users cannot override. If a user meta source
  # (`meta.nix` or `hosts.<name>.meta`) sets one of these, a warning is emitted
  # and the auto-generated value is kept.
  reservedMetaKeys = [
    "name"
    "host"
    "arch"
    "archFormat"
    "format"
    "isDarwin"
    "isLinux"
    "system"
    "homes"
  ];

  # Resolve a host's effective meta by merging, in increasing priority:
  # auto-generated meta -> `meta.nix` next to the host's `default.nix` ->
  # `hosts.<name>.meta` (deep merge).
  #
  # `meta.nix` may be a plain attrset or a function; functions are called with
  # the auto meta plus `host`, `inputs`, `lib`, `namespace`, and `extraArgs`,
  # all lazily bound so conditional metadata never forces nixpkgs/system eval.
  # Reserved keys in user meta are dropped, guaranteeing the auto-generated
  # structure can never be overridden. They are warned about unless
  # `warnReserved = false` (internal probes, so each host warns only once).
  buildHostMeta =
    {
      name,
      sysModule,
      autoMeta,
      inputs,
      lib ? baseLib,
      namespace ? null,
      extraArgs ? { },
      hostsMeta ? { },
      warnReserved ? true,
    }:
    let
      metaFile = builtins.dirOf sysModule + "/meta.nix";
      rawFile = if builtins.pathExists metaFile then import metaFile else { };
      computedFileMeta =
        if lib.isFunction rawFile then
          rawFile (
            autoMeta
            // {
              host = name;
              inherit
                extraArgs
                inputs
                lib
                namespace
                ;
            }
          )
        else
          rawFile;
      fileMeta =
        if builtins.isAttrs computedFileMeta then
          computedFileMeta
        else
          throw "purr: host '${name}': meta.nix must evaluate to an attrset, got '${builtins.typeOf computedFileMeta}'";
      rawUser = lib.recursiveUpdate fileMeta (hostsMeta.${name} or { });
      reservedHits = builtins.filter (k: elem k reservedMetaKeys) (builtins.attrNames rawUser);
      withoutReserved = builtins.removeAttrs rawUser reservedHits;
      userMeta =
        if warnReserved then
          foldl' (
            acc: k:
            lib.warn "purr: host '${name}': meta key '${k}' is auto-generated and cannot be overridden; ignoring your value" acc
          ) withoutReserved reservedHits
        else
          withoutReserved;
      images =
        if userMeta ? images then
          if builtins.isList userMeta.images then
            userMeta.images
          else
            throw "purr: host '${name}': meta 'images' must be a list of strings, got '${builtins.typeOf userMeta.images}'"
        else
          [ ];
      deployable = userMeta.deployable or (images == [ ] || autoMeta.isDarwin);
    in
    {
      meta =
        autoMeta
        // userMeta
        // {
          inherit deployable images;
        };
      inherit deployable images;
    };

  # Backwards-compatible alias for `buildHostMeta`.
  buildMeta = buildHostMeta;

  # Build the per-host metadata registry. Pure metadata only: it never touches
  # system config `value`s, so it is cycle-free and safe to build independently
  # from the configs themselves (and reusable by home configs).
  #
  # Returns:
  #   - `hostMeta`: list of per-host records containing the system string,
  #     output key, arch/format info, `deployable`/`images`, `matchingHomes`,
  #     and the merged `meta`.
  #   - `registry`: `name -> meta` for every discovered host, exposed as
  #     `purr.systemMetas`.
  buildSystemRegistry =
    {
      discoveredSystems,
      discoveredHomes,
      inputs,
      effectiveInputs ? null,
      namespace ? null,
      extraArgs ? { },
      hostsMeta ? { },
      lib ? baseLib,
    }:
    let
      einputs = if effectiveInputs == null then inputs else effectiveInputs;
      defaultHmKey = resolveInput.defaultHomeManager einputs;

      knownHosts = concatMap (archFormat: builtins.attrNames (discoveredSystems.${archFormat} or { })) (
        builtins.attrNames discoveredSystems
      );

      # Fail loudly if `hosts.<name>.meta` refers to a host that does not exist.
      checkHostsMeta = foldl' (
        acc: name:
        if elem name knownHosts then
          acc
        else
          throw "purr: hosts.<${name}>.meta refers to no discovered system; expected a systems/<arch>-<format>/${name}/default.nix"
      ) true (builtins.attrNames hostsMeta);

      hostMeta = builtins.seq checkHostsMeta (
        concatMap (
          archFormat:
          let
            parsed = parseArchFormat archFormat;
            inherit (parsed) arch format;
            system =
              if format == "darwin" then
                "${arch}-darwin"
              else if format == "linux" then
                "${arch}-linux"
              else
                throw "unsupported format '${format}' in systems directory: purr only supports 'linux' and 'darwin'. Put your system configs under systems/<arch>-linux/ or systems/<arch>-darwin/.";
            systems = discoveredSystems.${archFormat};
            isDarwin = hasSuffix "darwin" archFormat;
            outputKey = formatOutputKey format;
          in
          builtins.map (
            systemName:
            let
              sysModule = discoveredSystems.${archFormat}.${systemName};
              rawMatchingHomes = findMatchingHomes discoveredHomes systemName;
              baseAutoMeta = {
                name = systemName;
                host = systemName;
                inherit
                  arch
                  archFormat
                  format
                  isDarwin
                  system
                  ;
                isLinux = !isDarwin;
              };
              toMetaHomes = builtins.map (h: {
                inherit (h) user;
                host = systemName;
              });
              # Probe `roles.home-manager` using candidate homes so a `meta.nix`
              # branching on `homes` never cycles back through `matchingHomes`.
              # Silent: reserved-key warnings come from `metaInfo` alone.
              roleProbe = buildHostMeta {
                name = systemName;
                warnReserved = false;
                autoMeta = baseAutoMeta // {
                  homes = toMetaHomes rawMatchingHomes;
                };
                inherit
                  extraArgs
                  hostsMeta
                  inputs
                  lib
                  namespace
                  sysModule
                  ;
              };
              # Homes link only when the host resolves a home-manager input:
              # `meta.roles.home-manager` (throwing if invalid) or the default.
              hmKey = roleProbe.meta.roles.home-manager or null;
              hostHasHm =
                if hmKey != null then
                  resolveInput.resolveRole {
                    effectiveInputs = einputs;
                    key = hmKey;
                    context = "host '${systemName}' (home-manager)";
                  } != null
                else
                  defaultHmKey != null && einputs.${defaultHmKey} != null;
              matchingHomes = if rawMatchingHomes != [ ] && hostHasHm then rawMatchingHomes else [ ];

              autoMeta = baseAutoMeta // {
                homes = toMetaHomes matchingHomes;
              };

              metaInfo = buildHostMeta {
                name = systemName;
                inherit
                  autoMeta
                  extraArgs
                  hostsMeta
                  inputs
                  lib
                  namespace
                  sysModule
                  ;
              };

              inherit (metaInfo) deployable images meta;
            in
            {
              inherit
                arch
                archFormat
                deployable
                format
                images
                isDarwin
                matchingHomes
                meta
                outputKey
                system
                systemName
                ;
            }
          ) (builtins.attrNames systems)
        ) (builtins.attrNames discoveredSystems)
      );

      registry = listToAttrs (
        builtins.map (e: {
          name = e.systemName;
          value = e.meta;
        }) hostMeta
      );
    in
    {
      inherit hostMeta registry;
    };

  # Extract declared image derivations from `imageRecipes` produced by
  # `buildSystemConfigs`, optionally filtering to hosts matching `systems`.
  #
  # The outer attrset structure is built purely from declared `recipe.images`
  # so enumerating image outputs does not force any system configuration; the
  # existence check is deferred to each leaf.
  imagesFromConfigs =
    imageRecipes: systems:
    let
      filtered =
        if systems == null then
          imageRecipes
        else
          filterAttrs (_: recipe: elem recipe.system systems) imageRecipes;

      scanHost =
        _host: recipe:
        foldl' (
          acc: format:
          acc
          // {
            ${format} =
              recipe.cfg.config.system.build.images.${format}
                or (throw "image format '${format}' is declared in meta images but not provided by the host config");
          }
        ) { } recipe.images;
    in
    filterAttrs (_: v: v != { }) (builtins.mapAttrs scanHost filtered);
in
{
  inherit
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
}
