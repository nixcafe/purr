# Construction of the project's `lib/` tree and its merge into nixpkgs `lib`.
{
  lib,
  modules,
  namespacedModules,
}:
let
  inherit (lib)
    concatMap
    fix
    foldl'
    optionalAttrs
    ;

  /**
    Import `<src>/<libDir>` into a lib attrset.

    Every `default.nix` below `libDir` is imported; function modules are called
    with `{ inputs, namespace, lib }`, where `lib` is nixpkgs lib extended with
    the lib being built (under `namespace` when set), so lib files can refer to
    each other lazily. Plain attrset modules are used as-is.

    Layout is nested by directory unless `flattenLib` is set, in which case all
    leaf modules are merged into a single flat attrset (later paths win).

    # Type

    ```
    buildImportedPurrLib :: {
      src :: Path,
      libDir :: String | null,
      namespace :: String | null,
      inputs :: AttrSet,
      flattenLib :: Bool,
    } -> AttrSet | null
    ```

    Returns `null` when `libDir` is `null`.
  */
  buildImportedPurrLib =
    {
      src,
      libDir,
      namespace,
      inputs,
      flattenLib,
    }:
    if libDir == null then
      null
    else
      fix (
        self:
        let
          # Plain attrset modules (static data) are used as-is.
          call =
            path:
            let
              module = import path;
            in
            if lib.isFunction module then
              module {
                inherit inputs namespace;
                lib = lib // optionalAttrs (namespace != null) { ${namespace} = self; };
              }
            else
              module;

          rootFile = src + "/${libDir}/default.nix";
          rootModule = if builtins.pathExists rootFile then call rootFile else { };

          subModules = modules.findModulesLib src libDir;

          nested = rootModule // namespacedModules.deepMapAttrs call subModules;

          flat =
            let
              leafPaths = v: if builtins.isAttrs v then concatMap leafPaths (builtins.attrValues v) else [ v ];
            in
            foldl' (a: b: a // b) rootModule (map call (leafPaths subModules));
        in
        if flattenLib then flat else nested
      );

  /**
    Merge an imported purr lib into `baseLib`: under `namespace` when set,
    directly otherwise. Returns `baseLib` untouched when `importedPurrLib` is
    `null`. Uses `baseLib.extend` when available so the result stays a proper
    extensible nixpkgs lib, and falls back to `//` for a raw attrset.

    # Type

    ```
    mergePurrLib :: AttrSet -> AttrSet | null -> String | null -> AttrSet
    ```
  */
  mergePurrLib =
    baseLib: importedPurrLib: namespace:
    let
      extension = if namespace != null then { ${namespace} = importedPurrLib; } else importedPurrLib;
    in
    if importedPurrLib == null then
      baseLib
    else if baseLib ? extend then
      baseLib.extend (_: _: extension)
    else
      baseLib // extension;

  /**
    The merged lib handed to modules: the effective `nixpkgs.lib` when
    available (otherwise the caller-provided `lib`) with the imported lib
    merged on top. `inputsFor` only affects the base; modules still receive
    the raw flake inputs as `inputs`.

    # Type

    ```
    buildMergedLib :: {
      effectiveInputs :: AttrSet,
      lib :: AttrSet,
      importedPurrLib :: AttrSet | null,
      namespace :: String | null,
    } -> AttrSet
    ```
  */
  buildMergedLib =
    {
      effectiveInputs,
      lib,
      importedPurrLib,
      namespace,
    }:
    mergePurrLib (
      if effectiveInputs ? nixpkgs then effectiveInputs.nixpkgs.lib else lib
    ) importedPurrLib namespace;
in
{
  inherit buildImportedPurrLib buildMergedLib mergePurrLib;
}
