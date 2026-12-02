# Directory-driven discovery of modules, systems, homes, libs and packages.
#
# Every function is pure over the filesystem and returns paths only; nothing
# here imports or evaluates the discovered files.
{ fs, lib, ... }:
let
  inherit (lib)
    concatLists
    concatMap
    filterAttrs
    genAttrs
    hasSuffix
    mapAttrs
    optional
    recursiveUpdate
    removePrefix
    setAttrByPath
    splitString
    unique
    zipAttrsWith
    ;

  inherit (fs) getDefaultNixFiles listSubdirs;

  # defaultNixOf :: Path -> AttrSet Path
  #
  # `{ <name> = <dir>/<name>/default.nix; }` for each immediate sub-directory
  # of `dir` that has a `default.nix`.
  defaultNixOf =
    dir:
    genAttrs (builtins.filter (name: builtins.pathExists (dir + "/${name}/default.nix")) (
      listSubdirs dir
    )) (name: dir + "/${name}/default.nix");

  # findModules :: Path -> String -> AttrSet [Path]
  #
  # Flat, one-level discovery of top-level modules under `<parentDir>/<type>`:
  # each immediate sub-directory `<name>` maps to every `default.nix` found at
  # or below it (pre-order, siblings sorted). Sub-directories without any
  # `default.nix` are omitted. `{ }` when the directory does not exist.
  findModules =
    parentDir: type:
    let
      dir = parentDir + "/${type}";
    in
    filterAttrs (_: paths: paths != [ ]) (
      genAttrs (listSubdirs dir) (name: map (file: file.path) (getDefaultNixFiles (dir + "/${name}")))
    );

  # discoverModules :: Path -> AttrSet [String] -> AttrSet (AttrSet [Path])
  #
  # For each output kind in `moduleTypes` (e.g. `nixos = [ "nixos" "shared" ]`),
  # merges `findModules` across the listed sub-directories. A top-level name
  # present in several of them gets their paths concatenated in `moduleTypes`
  # order, deduplicated.
  discoverModules =
    modulesDir: moduleTypes:
    mapAttrs (
      _: types: zipAttrsWith (_: lists: unique (concatLists lists)) (map (findModules modulesDir) types)
    ) moduleTypes;

  # findModulesLib :: Path -> String -> AttrSet (nested) Path
  #
  # Nested attrset mirroring the directory layout of `<parentDir>/<type>`,
  # with each leaf the directory's `default.nix`. The root `default.nix` is
  # excluded (callers import it separately). Sibling sub-trees are merged
  # recursively, so `strings/upper` and `strings/lower` coexist.
  findModulesLib =
    parentDir: type:
    let
      dir = parentDir + "/${type}";
      entryOf =
        file:
        let
          parts = builtins.filter (part: part != "") (
            splitString "/" (removePrefix (toString dir) (toString file.relPath))
          );
        in
        if parts == [ ] then { } else setAttrByPath parts file.path;
    in
    builtins.foldl' (acc: file: recursiveUpdate acc (entryOf file)) { } (getDefaultNixFiles dir);

  # findModulesFlat :: Path -> String -> AttrSet Path
  #
  # `{ <name> = <parentDir>/<type>/<name>/default.nix; }`, one level deep.
  findModulesFlat = parentDir: type: defaultNixOf (parentDir + "/${type}");

  # findModulesByName :: Path -> String -> AttrSet Path
  #
  # nixpkgs-style `by-name` layout: `<parentDir>/<type>/by-name/<shard>/<name>/package.nix`
  # becomes `{ <name> = <path>; }` across all shards.
  findModulesByName =
    parentDir: type:
    let
      dir = parentDir + "/${type}/by-name";
      scanShard =
        shard:
        let
          shardDir = dir + "/${shard}";
        in
        genAttrs (builtins.filter (name: builtins.pathExists (shardDir + "/${name}/package.nix")) (
          listSubdirs shardDir
        )) (name: shardDir + "/${name}/package.nix");
    in
    builtins.foldl' (acc: shard: acc // scanShard shard) { } (listSubdirs dir);

  # validateByName :: Path -> String -> [{ name :: String; shard :: String; error :: String; }]
  #
  # Reports `by-name` entries in the wrong shard (the shard must be the first
  # two characters of the name) or lacking a `package.nix`.
  validateByName =
    parentDir: type:
    let
      dir = parentDir + "/${type}/by-name";
      expectedShard = name: builtins.substring 0 2 name;
      errorsFor =
        shard: name:
        let
          shardDir = dir + "/${shard}";
          mkError = error: { inherit name shard error; };
        in
        optional (expectedShard name != shard) (
          mkError "shard mismatch: package '${name}' is in shard '${shard}', expected shard '${expectedShard name}'"
        )
        ++ optional (!builtins.pathExists (shardDir + "/${name}/package.nix")) (
          mkError "missing package.nix: package '${name}' has no package.nix"
        );
    in
    concatMap (shard: concatMap (errorsFor shard) (listSubdirs (dir + "/${shard}"))) (listSubdirs dir);

  # loadModules :: Path -> [Path]
  #
  # Every `.nix` file at or below `path`, files before sub-directories.
  loadModules =
    path:
    let
      entries = builtins.readDir path;
      nixFiles = builtins.attrNames (
        filterAttrs (name: type: type == "regular" && hasSuffix ".nix" name) entries
      );
    in
    map (name: path + "/${name}") nixFiles
    ++ concatMap (name: loadModules (path + "/${name}")) (listSubdirs path);

  # collectModules :: AttrSet -> [Module]
  #
  # Flattens a (possibly nested) attrset of modules into a list. Paths,
  # functions and attrsets that look like modules are leaves; any other
  # attrset is descended into.
  collectModules =
    attrs:
    let
      moduleAttrs = [
        "_class"
        "_file"
        "config"
        "disabledModules"
        "imports"
        "key"
        "options"
      ];
      isLeaf =
        value:
        !builtins.isAttrs value || lib.isFunction value || builtins.any (attr: value ? ${attr}) moduleAttrs;
    in
    concatMap (value: if isLeaf value then [ value ] else collectModules value) (
      builtins.attrValues attrs
    );

  # discoverScopedDirs :: Path -> String -> AttrSet (AttrSet Path)
  #
  # Two-level `<parentDir>/<type>/<scope>/<name>/default.nix` layout, e.g.
  # `systems/x86_64-linux/host`, as `{ <scope>.<name> = <path>; }`. `{ }` when
  # the directory does not exist.
  discoverScopedDirs =
    parentDir: type:
    let
      dir = parentDir + "/${type}";
    in
    genAttrs (listSubdirs dir) (scope: defaultNixOf (dir + "/${scope}"));

  # discoverSystems :: Path -> String -> AttrSet (AttrSet Path)
  #   `{ <arch>-<format>.<host> = <path>; }`
  discoverSystems = discoverScopedDirs;

  # discoverHomes :: Path -> String -> AttrSet (AttrSet Path)
  #   `{ <arch>-<format>.<user>@<host> = <path>; }`
  discoverHomes = discoverScopedDirs;
in
{
  inherit
    collectModules
    discoverHomes
    discoverModules
    discoverScopedDirs
    discoverSystems
    findModules
    findModulesByName
    findModulesFlat
    findModulesLib
    loadModules
    validateByName
    ;
}
