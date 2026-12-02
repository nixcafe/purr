# Filesystem discovery primitives.
#
# Dependency-free (builtins only) so every other `lib/` file can use them.
# All listings are lexicographically ordered (`builtins.attrNames` is sorted),
# which keeps discovery deterministic.
let
  # readDirOrEmpty :: Path -> AttrSet String
  readDirOrEmpty = dir: if builtins.pathExists dir then builtins.readDir dir else { };

  subdirsOf =
    entries: builtins.filter (name: entries.${name} == "directory") (builtins.attrNames entries);

  # listSubdirs :: Path -> [String]
  #
  # Names of the immediate sub-directories of `dir`, sorted. `[ ]` when `dir`
  # does not exist.
  listSubdirs = dir: subdirsOf (readDirOrEmpty dir);

  # getDefaultNixFiles :: Path -> [{ path :: Path; relPath :: Path; }]
  #
  # Every `default.nix` at or below `dir`, in pre-order: a directory's own
  # `default.nix` precedes those of its sub-directories, and siblings are
  # visited in sorted order. `relPath` is the directory containing the file.
  # Other `.nix` files are ignored: they are helpers imported by a
  # `default.nix`. `[ ]` when `dir` does not exist.
  getDefaultNixFiles =
    dir:
    let
      entries = readDirOrEmpty dir;
      own =
        if (entries."default.nix" or "directory") != "directory" then
          [
            {
              path = dir + "/default.nix";
              relPath = dir;
            }
          ]
        else
          [ ];
    in
    own ++ builtins.concatMap (name: getDefaultNixFiles (dir + "/${name}")) (subdirsOf entries);
in
{
  inherit getDefaultNixFiles listSubdirs;
}
