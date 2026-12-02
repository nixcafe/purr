# Namespace wrapping and export construction for discovered modules.
#
# Exported modules bind purr's keys (`namespace`, the namespace lib, and the
# defining flake's `inputs`) at definition time and forward everything else
# from the module system. `inputs` is captured here rather than taken from the
# consumer so a module can use inputs its own flake declares.
#
# Every wrapper carries a stable `key` (`mkModuleKey`), so a module reached
# through several imports (e.g. `default` and a top-level module) is evaluated
# once, and `disabledModules = [ self.nixosModules.foo ]` works.
#
# Builtins only; the wrappers use the module system's `lib`.
let
  # mkModuleKey :: { namespace :: String | null; id :: Path | String; } -> String
  #
  # Stable module-system key: equal for equal `(namespace, id)`, distinct
  # across namespaces.
  mkModuleKey =
    {
      namespace ? null,
      id,
    }:
    "purr:${if namespace != null then namespace else ""}:${toString id}";

  # The key the module system itself uses for de-duplication, when it is
  # known without evaluating the module.
  keyOf =
    module:
    if builtins.isAttrs module && module ? key then
      toString module.key
    else if builtins.isPath module then
      toString module
    else
      null;

  # dedupeByKey :: [Module] -> [Module]
  #
  # Drops later modules whose key was already seen (first wins). Modules
  # without a statically known key are always kept, in order.
  dedupeByKey =
    modules:
    (builtins.foldl'
      (
        acc: module:
        let
          key = keyOf module;
        in
        if key == null then
          acc // { result = acc.result ++ [ module ]; }
        else if acc.seen ? ${key} then
          acc
        else
          {
            seen = acc.seen // {
              ${key} = true;
            };
            result = acc.result ++ [ module ];
          }
      )
      {
        seen = { };
        result = [ ];
      }
      modules
    ).result;

  # moduleKeys :: Module -> [ ({ key :: String; } | Path) ]
  #
  # The identities `disabledModules` accepts for a module, looking through
  # unkeyed `imports`-only wrappers (`types.deferredModule` values, such as
  # flake-parts' `flake.nixosModules.<name>`) down to keyed attrsets and paths.
  #
  # Strict: only pure wrappers (nothing but `_class`, `_file` and a non-empty
  # `imports` list) are looked through, and every leaf must have an identity.
  # Anything else throws rather than silently leaving part of the module
  # enabled.
  moduleKeys =
    module:
    let
      wrapperAttrs = [
        "_class"
        "_file"
        "imports"
      ];
      isPureWrapper =
        m:
        builtins.isAttrs m
        && m ? imports
        && builtins.isList m.imports
        && m.imports != [ ]
        && builtins.all (name: builtins.elem name wrapperAttrs) (builtins.attrNames m);
      collect =
        m:
        if builtins.isAttrs m && m ? key then
          [ { inherit (m) key; } ]
        else if builtins.isPath m then
          [ m ]
        else if isPureWrapper m then
          builtins.concatMap collect m.imports
        else
          throw "purr.lib.moduleKeys: module has no key or path identity";
    in
    dedupeByKey (collect module);

  isFunctor = value: builtins.isAttrs value && value ? __functor;
  isFunctionLike = value: builtins.isFunction value || isFunctor value;
  functionArgsOf =
    f:
    if isFunctor f then
      f.__functionArgs or (builtins.functionArgs (f.__functor f))
    else
      builtins.functionArgs f;

  # wrapModule :: { namespace, importedPurrLib, inputs, key } -> Module -> Module
  #
  #   path     -> { _file; key; imports = [ <wrapped function> ]; }
  #   function -> <wrapped function>, or { key; imports = [ ... ]; } when an
  #               explicit `key` is given
  #   attrset  -> the attrset with its `imports` entries wrapped and
  #               de-duplicated; caller's `key` attached when it has none
  wrapModule =
    {
      namespace ? null,
      importedPurrLib ? null,
      inputs ? { },
      key ? null,
    }:
    module:
    let
      libExtension = if namespace != null then { ${namespace} = importedPurrLib; } else importedPurrLib;

      # Extend via `lib.extend` when possible so that downstream `extend`
      # calls keep the namespace.
      extendLib =
        lib:
        if importedPurrLib == null then
          lib
        else if lib ? extend then
          lib.extend (_: _: libExtension)
        else
          lib // libExtension;

      # The returned attrset must not carry the outer wrapper's key: the
      # module system de-duplicates on keys (`builtins.genericClosure`), so a
      # repeated key would silently drop this module's options and config.
      wrapFunction =
        file: original:
        { config, ... }@args:
        let
          # Resolve each declared argument like the module system's
          # `applyModuleArgs`, falling back to `config._module.args` (e.g.
          # `user`), then force purr's own keys.
          #
          # When `purr` has a default (`{ purr ? { }, ... }:`) and is absent
          # from `args`, omit it so the default applies without forcing
          # `config._module.args` (which would recurse in `imports` or fail
          # outside purr). Other defaulted args keep nixpkgs' `applyModuleArgs`
          # behavior so `_module.args` overrides them.
          fargs = functionArgsOf original;
          forwardedArgs =
            args
            // builtins.mapAttrs (name: _: args.${name} or config._module.args.${name}) (
              if (fargs.purr or false) && !(args ? purr) then builtins.removeAttrs fargs [ "purr" ] else fargs
            )
            // {
              inherit inputs namespace;
              lib = extendLib args.lib;
            };
          result = if isFunctionLike original then original forwardedArgs else original;
        in
        if file != null && builtins.isAttrs result then { _file = file; } // result else result;

      wrapImport =
        entry:
        if builtins.isPath entry || isFunctionLike entry then
          wrapModule { inherit namespace importedPurrLib inputs; } entry
        else
          entry;
    in
    if builtins.isPath module then
      {
        _file = toString module;
        key =
          if key != null then
            key
          else
            mkModuleKey {
              inherit namespace;
              id = module;
            };
        imports = [ (wrapFunction (toString module) (import module)) ];
      }
    else if isFunctionLike module then
      if key != null then
        {
          inherit key;
          imports = [ (wrapFunction null module) ];
        }
      else
        wrapFunction null module
    else if builtins.isAttrs module then
      module
      // (if module ? imports then { imports = dedupeByKey (map wrapImport module.imports); } else { })
      // (if key != null && !(module ? key) then { inherit key; } else { })
    else
      module;

  # deepMapAttrs :: (a -> b) -> AttrSet (nested) a -> AttrSet (nested) b
  #
  # Maps `f` over the leaves of a nested attrset. Functions and module-like
  # attrsets (with `imports`, `options` or `config`) are leaves.
  deepMapAttrs =
    f: value:
    if
      builtins.isAttrs value
      && !isFunctor value
      && !(value ? imports || value ? options || value ? config)
    then
      builtins.mapAttrs (_: deepMapAttrs f) value
    else
      f value;

  # wrapModuleSet :: { namespace, importedPurrLib, inputs } -> AttrSet Module -> AttrSet Module
  #
  # `wrapModule` over a flat module set; a no-op without namespace and lib.
  wrapModuleSet =
    {
      namespace ? null,
      importedPurrLib ? null,
      inputs ? { },
    }:
    modules:
    if namespace == null && importedPurrLib == null then
      modules
    else
      builtins.mapAttrs (_: wrapModule { inherit namespace importedPurrLib inputs; }) modules;

  # buildModuleExports ::
  #   {
  #     discovered :: AttrSet (AttrSet [Path]);  # `discoverModules` result
  #     extraModules ? AttrSet [Module];         # `<type> = [ module ... ]`
  #     namespace ? String | null;
  #     importedPurrLib ? AttrSet | null;
  #     inputs ? AttrSet;
  #     bundleModules ? Bool;
  #     bundleExtraModules ? Bool;
  #   } -> {
  #     modules :: AttrSet (AttrSet Module);              # `<type>.<name>`
  #     extraModulesWithLocal :: AttrSet [Module];        # `<type> = [ ... ]`
  #   }
  #
  # One export per top-level module name: the (wrapped) module itself, or a
  # keyed group importing every `default.nix` under that name. Unless the
  # project authors its own `default`, a keyed `default` bundle imports every
  # export, plus `extraModules.<type>` when `bundleModules` and
  # `bundleExtraModules` are both set. `extraModulesWithLocal.<type>` is what
  # systems/homes import: `extraModules.<type>` (unless already bundled) followed
  # by `default`.
  buildModuleExports =
    {
      discovered,
      extraModules ? { },
      namespace ? null,
      importedPurrLib ? null,
      inputs ? { },
      bundleModules ? false,
      bundleExtraModules ? true,
    }:
    let
      shouldWrap = namespace != null || importedPurrLib != null;
      wrap = wrapModule { inherit namespace importedPurrLib inputs; };
      bundleExtras = bundleModules && bundleExtraModules;

      exportOne =
        type: name: paths:
        let
          wrapped = dedupeByKey (
            map (path: if shouldWrap then wrap path else path) (
              if builtins.isList paths then paths else [ paths ]
            )
          );
        in
        if builtins.length wrapped == 1 then
          builtins.head wrapped
        else
          {
            key = mkModuleKey {
              inherit namespace;
              id = "group:${type}:${name}";
            };
            imports = wrapped;
          };

      exportType =
        type:
        let
          authored = builtins.mapAttrs (exportOne type) (discovered.${type} or { });
          extras = extraModules.${type} or [ ];
          bundled = !(authored ? default);
          modules =
            authored
            // (
              if bundled then
                {
                  default = {
                    key = mkModuleKey {
                      inherit namespace;
                      id = "bundle:${type}:default";
                    };
                    imports = dedupeByKey (builtins.attrValues authored ++ (if bundleExtras then extras else [ ]));
                  };
                }
              else
                { }
            );
        in
        {
          inherit modules;
          extraModulesWithLocal = (if bundled && bundleExtras then [ ] else extras) ++ [ modules.default ];
        };

      types = builtins.attrNames (discovered // extraModules);
      perType = builtins.listToAttrs (
        map (type: {
          name = type;
          value = exportType type;
        }) types
      );
    in
    {
      modules = builtins.mapAttrs (_: t: t.modules) perType;
      extraModulesWithLocal = builtins.mapAttrs (_: t: t.extraModulesWithLocal) perType;
    };
in
{
  inherit
    buildModuleExports
    dedupeByKey
    deepMapAttrs
    mkModuleKey
    moduleKeys
    wrapModule
    wrapModuleSet
    ;
}
