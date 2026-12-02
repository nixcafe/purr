{ lib }:
let
  h = import ../helpers.nix { inherit lib; };
  inherit (h)
    assertEq
    assertSubset
    assertThrows
    assertTrue
    mkEvalModules
    mkSuite
    ;
  inherit (h.purr)
    buildModuleExports
    dedupeByKey
    deepMapAttrs
    mkModuleKey
    moduleKeys
    wrapModule
    wrapModuleSet
    ;

  emptyPath = ../fixtures/empty/default.nix;
  nixosCommonPath = ../fixtures/modules/nixos/common/default.nix;
  sharedCommonPath = ../fixtures/modules/shared/common/default.nix;

  flagShim = {
    options.flag = lib.mkOption {
      type = lib.types.str;
      default = "off";
    };
  };

  evalFlag =
    modules:
    (mkEvalModules {
      inherit modules;
      shim = flagShim;
    }).config.flag;

  exportBundleCase =
    {
      bundleModules,
      bundleExtraModules,
    }:
    let
      exported = buildModuleExports {
        namespace = "ns";
        discovered.nixos.a = [ emptyPath ];
        extraModules.nixos = [ { key = "extra-1"; } ];
        inherit bundleModules bundleExtraModules;
      };
    in
    {
      defaultImportKeys = map (m: m.key) exported.modules.nixos.default.imports;
      extraWithLocalKeys = map (m: m.key) exported.extraModulesWithLocal.nixos;
    };

  emptyPathKey = mkModuleKey {
    namespace = "ns";
    id = emptyPath;
  };

  keyedExports =
    (buildModuleExports {
      namespace = "ns";
      discovered.nixos = {
        single = [ emptyPath ];
        multi = [
          nixosCommonPath
          sharedCommonPath
        ];
      };
    }).modules.nixos;

  # The value a `types.deferredModule` option hands to consumers.
  defer =
    modules:
    (lib.evalModules {
      modules = [
        { options.out = lib.mkOption { type = lib.types.deferredModule; }; }
      ]
      ++ map (out: { inherit out; }) modules;
    }).config.out;

  flagModule =
    wrapModule
      {
        namespace = "ns";
        key = "purr:ns:flag";
      }
      (_: {
        config.flag = "on";
      });
in
mkSuite {
  mkModuleKey = {
    "is deterministic for equal namespace and id" =
      assertEq
        (mkModuleKey {
          namespace = "ns";
          id = emptyPath;
        })
        (mkModuleKey {
          namespace = "ns";
          id = emptyPath;
        });

    "isolates different namespaces on the same path" = assertTrue (
      mkModuleKey {
        namespace = "alpha";
        id = emptyPath;
      } != mkModuleKey {
        namespace = "beta";
        id = emptyPath;
      }
    );

    "distinguishes null namespace from a named namespace" = assertTrue (
      mkModuleKey {
        namespace = null;
        id = emptyPath;
      } != mkModuleKey {
        namespace = "ns";
        id = emptyPath;
      }
    );

    "formats string ids with namespace prefix" = assertEq (mkModuleKey {
      namespace = "ns";
      id = "group:nixos:net";
    }) "purr:ns:group:nixos:net";
  };

  dedupeByKey = {
    "keeps first occurrence for duplicate keys" =
      assertEq
        (map (m: m.val) (dedupeByKey [
          {
            key = "k1";
            val = "first";
          }
          {
            key = "k2";
            val = "mid";
          }
          {
            key = "k1";
            val = "second";
          }
        ]))
        [
          "first"
          "mid"
        ];

    "preserves unkeyed modules in order" =
      let
        res = dedupeByKey [
          (_: { })
          {
            imports = [ ];
            id = 1;
          }
          (_: { })
          {
            imports = [ ];
            id = 2;
          }
        ];
      in
      assertEq
        {
          len = builtins.length res;
          fn0 = builtins.isFunction (builtins.elemAt res 0);
          id1 = (builtins.elemAt res 1).id;
          fn2 = builtins.isFunction (builtins.elemAt res 2);
          id3 = (builtins.elemAt res 3).id;
        }
        {
          len = 4;
          fn0 = true;
          id1 = 1;
          fn2 = true;
          id3 = 2;
        };

    "deduplicates identical paths and matching keyed attrsets" =
      assertEq
        (dedupeByKey [
          emptyPath
          emptyPath
          {
            key = toString emptyPath;
            marker = "shadowed";
          }
          nixosCommonPath
        ])
        [
          emptyPath
          nixosCommonPath
        ];

    "handles empty list" = assertEq (dedupeByKey [ ]) [ ];
  };

  moduleKeys = {
    "a single wrapped module yields its key" = assertEq (moduleKeys keyedExports.single) [
      { key = emptyPathKey; }
    ];

    "a multi-file group yields only the group key" = assertEq (moduleKeys keyedExports.multi) [
      { key = "purr:ns:group:nixos:multi"; }
    ];

    "the default bundle yields only the bundle key" = assertEq (moduleKeys keyedExports.default) [
      { key = "purr:ns:bundle:nixos:default"; }
    ];

    "an unwrapped path yields itself" = assertEq (moduleKeys emptyPath) [ emptyPath ];

    "looks through a deferredModule wrapper to keys and paths" =
      assertEq
        {
          keyed = moduleKeys (defer [ keyedExports.multi ]);
          path = moduleKeys (defer [ emptyPath ]);
          several = moduleKeys (defer [
            {
              imports = [
                flagModule
                emptyPath
              ];
            }
          ]);
        }
        {
          keyed = [ { key = "purr:ns:group:nixos:multi"; } ];
          path = [ emptyPath ];
          several = [
            { key = "purr:ns:flag"; }
            emptyPath
          ];
        };

    "moduleKeys lets disabledModules disable a deferred module" =
      let
        deferred = defer [ flagModule ];
        flagWith =
          disabled:
          evalFlag [
            deferred
            { disabledModules = disabled; }
          ];
      in
      assertEq
        {
          enabled = evalFlag [ deferred ];
          disabled = flagWith (moduleKeys deferred);
        }
        {
          enabled = "on";
          disabled = "off";
        };

    "deduplicates repeated keys across nested wrappers" =
      assertEq
        (moduleKeys {
          imports = [
            { imports = [ flagModule ]; }
            {
              imports = [
                { imports = [ flagModule ]; }
                emptyPath
              ];
            }
            emptyPath
          ];
        })
        [
          { key = "purr:ns:flag"; }
          emptyPath
        ];

    "throws on an unkeyed attrset" = assertThrows (moduleKeys {
      config.flag = "on";
    });

    "throws on a lambda" = assertThrows (moduleKeys (_: { }));

    "throws on a wrapper holding only unkeyed modules" = assertThrows (moduleKeys (defer [ (_: { }) ]));

    "does not look through a module that has its own config" = assertThrows (moduleKeys {
      imports = [ emptyPath ];
      config.flag = "on";
    });

    "throws on a wrapper mixing a keyed module with an unkeyed function" = assertThrows (moduleKeys {
      imports = [
        flagModule
        (_: { a = 1; })
      ];
    });

    "does not look through a shorthand attrset with its own config" = assertThrows (moduleKeys {
      imports = [ emptyPath ];
      services.x.enable = true;
    });
  };

  deepMapAttrs = {
    "maps over nested and deeply nested attrsets" =
      assertEq
        (deepMapAttrs (x: x + 1) {
          a = {
            b = 1;
            c.d = 2;
          };
        })
        {
          a = {
            b = 2;
            c.d = 3;
          };
        };

    "treats functions, functors, paths, and module attrsets as leaves" =
      assertEq
        (deepMapAttrs (_: "leaf") {
          fn = x: x;
          functor.__functor = _: x: x;
          path = ./default.nix;
          withImports.imports = [ ];
          withOptions.options = { };
          withConfig.config = { };
        })
        {
          fn = "leaf";
          functor = "leaf";
          path = "leaf";
          withImports = "leaf";
          withOptions = "leaf";
          withConfig = "leaf";
        };

    "handles scalars, null, and empty attrsets" =
      assertEq
        {
          scalar = deepMapAttrs (x: x + 1) 41;
          withNull = deepMapAttrs (x: if x == null then 0 else x) {
            a = null;
            b = 1;
          };
          empty = deepMapAttrs lib.id { };
        }
        {
          scalar = 42;
          withNull = {
            a = 0;
            b = 1;
          };
          empty = { };
        };
  };

  wrapModule = {
    "injects namespace, lib.<namespace>, and defining flake inputs" =
      let
        mod =
          {
            inputs,
            lib,
            namespace,
            ...
          }:
          {
            options.${namespace}.summary = lib.mkOption { type = lib.types.attrs; };
            config.${namespace}.summary = {
              inherit namespace;
              helper = lib.${namespace}.helper or null;
              fromInput = inputs.fromDefining;
            };
          };
        wrapped = wrapModule {
          namespace = "ns";
          importedPurrLib.helper = "ok";
          inputs.fromDefining = "defining";
        } mod;
        eval = lib.evalModules {
          modules = [
            { _module.args.inputs.fromDefining = "consumer"; }
            wrapped
          ];
        };
      in
      assertEq eval.config.ns.summary {
        namespace = "ns";
        helper = "ok";
        fromInput = "defining";
      };

    "merges importedPurrLib directly into lib when namespace is null" =
      let
        mod =
          { lib, ... }:
          {
            options.val = lib.mkOption { type = lib.types.str; };
            config.val = lib.directHelper;
          };
        wrapped = wrapModule { importedPurrLib.directHelper = "direct"; } mod;
      in
      assertEq (lib.evalModules { modules = [ wrapped ]; }).config.val "direct";

    "lib.extend inside wrapped module preserves lib.<namespace>" =
      let
        mod =
          {
            lib,
            namespace,
            ...
          }:
          let
            extended = lib.extend (_: _: { extra = "added"; });
          in
          {
            options.check = lib.mkOption { type = lib.types.attrs; };
            config.check = {
              nsHelper = extended.${namespace}.helper or null;
              inherit (extended) extra;
            };
          };
        wrapped = wrapModule {
          namespace = "ns";
          importedPurrLib.helper = "preserved";
        } mod;
      in
      assertEq (lib.evalModules { modules = [ wrapped ]; }).config.check {
        nsHelper = "preserved";
        extra = "added";
      };

    "forwards specialArgs and _module.args" =
      let
        mod =
          {
            lib,
            pkgs,
            user,
            ...
          }:
          {
            options.out = lib.mkOption { type = lib.types.attrs; };
            config.out = {
              inherit user;
              pkgTag = pkgs.tag;
            };
          };
        wrapped = wrapModule { namespace = "ns"; } mod;
        eval = lib.evalModules {
          modules = [
            { _module.args.user = "alice"; }
            wrapped
          ];
          specialArgs.pkgs.tag = "mock-pkgs";
        };
      in
      assertEq eval.config.out {
        user = "alice";
        pkgTag = "mock-pkgs";
      };

    "wraps functor modules" =
      let
        functorMod = {
          __functor =
            _:
            {
              lib,
              namespace,
              ...
            }:
            {
              options.${namespace}.ok = lib.mkOption { type = lib.types.bool; };
              config.${namespace}.ok = true;
            };
        };
        wrapped = wrapModule { namespace = "ns"; } functorMod;
      in
      assertTrue (lib.evalModules { modules = [ wrapped ]; }).config.ns.ok;

    "wraps path module into a keyed import attrset" =
      let
        wrapped = wrapModule { namespace = "ns"; } emptyPath;
      in
      assertEq
        {
          inherit (wrapped) _file key;
          importCount = builtins.length wrapped.imports;
          importIsFn = builtins.isFunction (builtins.head wrapped.imports);
        }
        {
          key = emptyPathKey;
          _file = toString emptyPath;
          importCount = 1;
          importIsFn = true;
        };

    "wraps function module as function without key, or keyed attrset with key" =
      let
        fn = _: { };
        unkeyed = wrapModule { namespace = "ns"; } fn;
        keyed = wrapModule {
          namespace = "ns";
          key = "custom-key";
        } fn;
      in
      assertTrue (
        builtins.isFunction unkeyed
        && keyed.key == "custom-key"
        && builtins.length keyed.imports == 1
        && builtins.isFunction (builtins.head keyed.imports)
      );

    "wraps and deduplicates imports on attrset module and preserves author key" =
      let
        wrapped =
          wrapModule
            {
              namespace = "ns";
              key = "caller-key";
            }
            {
              key = "author-key";
              imports = [
                emptyPath
                emptyPath
              ];
            };
      in
      assertEq
        {
          inherit (wrapped) key;
          importCount = builtins.length wrapped.imports;
          firstImportKey = (builtins.head wrapped.imports).key;
        }
        {
          key = "author-key";
          importCount = 1;
          firstImportKey = emptyPathKey;
        };

    "passes non-module values through unchanged" = assertEq (wrapModule { namespace = "ns"; } {
      plain = 1;
    }) { plain = 1; };

    # The inner wrapper must not carry the outer key, otherwise genericClosure
    # drops the module's options/config on evaluation.
    "duplicate import of keyed wrapped module deduplicates without dropping options or config" =
      let
        mod =
          {
            lib,
            namespace,
            ...
          }:
          {
            options.${namespace}.greeting = lib.mkOption {
              type = lib.types.str;
              default = "hi";
            };
            config.${namespace}.greeting = "hello";
          };
        wrapped = wrapModule {
          namespace = "ns";
          key = "purr:ns:dup-test";
        } mod;
      in
      assertEq
        (lib.evalModules {
          modules = [
            wrapped
            wrapped
          ];
        }).config.ns.greeting
        "hello";

    "disabledModules accepts wrapped module attrset directly" =
      let
        wrapped =
          wrapModule
            {
              namespace = "ns";
              key = "purr:ns:disable-attrset";
            }
            (_: {
              config.flag = "on";
            });
      in
      assertEq (evalFlag [
        wrapped
        { disabledModules = [ wrapped ]; }
      ]) "off";

    "disabledModules accepts { key = wrapped.key; }" =
      let
        wrapped =
          wrapModule
            {
              namespace = "ns";
              key = "purr:ns:disable-key-attr";
            }
            (_: {
              config.flag = "on";
            });
      in
      assertEq (evalFlag [
        wrapped
        { disabledModules = [ { inherit (wrapped) key; } ]; }
      ]) "off";

    "disabledModules accepts absolute string key" =
      let
        wrapped =
          wrapModule
            {
              namespace = "ns";
              key = "/purr:ns:disable-string-key";
            }
            (_: {
              config.flag = "on";
            });
      in
      assertEq (evalFlag [
        wrapped
        { disabledModules = [ wrapped.key ]; }
      ]) "off";

    "disabledModules works with a wrapped path module by attrset, key attr, and key string" =
      let
        wrapped = wrapModule { namespace = "ns"; } emptyPath;
        ok =
          disabled:
          (builtins.tryEval
            (lib.evalModules {
              modules = [
                wrapped
                { disabledModules = disabled; }
              ];
            }).config
          ).success;
      in
      assertTrue (ok [ wrapped ] && ok [ { inherit (wrapped) key; } ] && ok [ wrapped.key ]);

    "preserves author-declared key inside module function for disable and dedupe" =
      let
        authored = _: {
          key = "author-stable-key";
          config.flag = "from-author";
        };
        wrapped = wrapModule {
          namespace = "ns";
          key = "purr:ns:wrapper-key";
        } authored;
      in
      assertEq
        {
          enabled = evalFlag [ wrapped ];
          disabled = evalFlag [
            wrapped
            { disabledModules = [ { key = "author-stable-key"; } ]; }
          ];
          deduped = evalFlag [
            wrapped
            {
              imports = [
                {
                  key = "author-stable-key";
                  config.flag = "duplicate-ignored";
                }
              ];
            }
          ];
        }
        {
          enabled = "from-author";
          disabled = "off";
          deduped = "from-author";
        };

    "defaulted purr argument uses its default without specialArgs.purr (including in imports, options, config)" =
      let
        mod =
          {
            purr ? {
              meta = {
                isDarwin = false;
                tag = "fallback";
              };
            },
            lib,
            ...
          }:
          {
            imports = lib.optional (purr.meta.isDarwin or false) {
              config.fromImport = "darwin-import";
            };
            options = {
              fromImport = lib.mkOption {
                type = lib.types.str;
                default = "none";
              };
              fromOption = lib.mkOption {
                type = lib.types.str;
                default = purr.meta.tag or "missing";
              };
              fromConfig = lib.mkOption {
                type = lib.types.str;
                default = "unset";
              };
            };
            config.fromConfig = if purr.meta.isDarwin or false then "darwin" else "linux";
          };
        wrapped = wrapModule { namespace = "ns"; } mod;
        standalone = lib.evalModules { modules = [ wrapped ]; };
        withPurr = lib.evalModules {
          modules = [ wrapped ];
          specialArgs.purr.meta = {
            isDarwin = true;
            tag = "supplied";
          };
        };
      in
      assertEq
        {
          standalone = {
            inherit (standalone.config) fromImport fromOption fromConfig;
          };
          withPurr = {
            inherit (withPurr.config) fromImport fromOption fromConfig;
          };
        }
        {
          standalone = {
            fromImport = "none";
            fromOption = "fallback";
            fromConfig = "linux";
          };
          withPurr = {
            fromImport = "darwin-import";
            fromOption = "supplied";
            fromConfig = "darwin";
          };
        };

    "defaulted purr argument works in functor modules without specialArgs.purr" =
      let
        functorMod = {
          __functor =
            _:
            {
              purr ? { },
              lib,
              ...
            }:
            {
              imports = lib.optional (purr.meta.isDarwin or false) { config.flag = "darwin"; };
              config.flag = lib.mkDefault "standalone";
            };
        };
        wrapped = wrapModule { namespace = "ns"; } functorMod;
      in
      assertEq
        {
          withoutPurr = evalFlag [ wrapped ];
          withPurr =
            (mkEvalModules {
              modules = [ wrapped ];
              shim = flagShim;
              specialArgs.purr.meta.isDarwin = true;
            }).config.flag;
        }
        {
          withoutPurr = "standalone";
          withPurr = "darwin";
        };

    "non-purr defaulted module arg still receives _module.args overrides like native evalModules" =
      let
        mod =
          {
            foo ? "default",
            lib,
            ...
          }:
          {
            options.out = lib.mkOption { type = lib.types.str; };
            config.out = foo;
          };
        wrapped = wrapModule { namespace = "ns"; } mod;
        nativeEval = lib.evalModules {
          modules = [
            { _module.args.foo = "override"; }
            mod
          ];
        };
        wrappedEval = lib.evalModules {
          modules = [
            { _module.args.foo = "override"; }
            wrapped
          ];
        };
      in
      assertEq wrappedEval.config.out nativeEval.config.out;

    "forwards full args set so args@{ ... }: args.purr or { } works with and without specialArgs.purr" =
      let
        mod =
          { lib, ... }@allArgs:
          let
            purr = allArgs.purr or { };
          in
          {
            options.out = lib.mkOption { type = lib.types.str; };
            config.out = purr.meta.name or "none";
          };
        wrapped = wrapModule { namespace = "ns"; } mod;
      in
      assertEq
        {
          absent = (lib.evalModules { modules = [ wrapped ]; }).config.out;
          present =
            (lib.evalModules {
              modules = [ wrapped ];
              specialArgs.purr.meta.name = "box";
            }).config.out;
        }
        {
          absent = "none";
          present = "box";
        };
  };

  wrapModuleSet = {
    "returns modules unchanged when namespace and importedPurrLib are both null" =
      let
        modules.a.imports = [ ];
      in
      assertEq (wrapModuleSet { } modules) modules;

    "wraps every module in a flat set and forwards specialArgs" =
      let
        wrapped = wrapModuleSet { namespace = "ns"; } {
          m1 =
            {
              lib,
              namespace,
              ...
            }:
            {
              options.${namespace}.m1 = lib.mkOption { type = lib.types.bool; };
              config.${namespace}.m1 = true;
            };
          m2 =
            {
              lib,
              pkgs,
              namespace,
              ...
            }:
            {
              options.${namespace}.m2 = lib.mkOption { type = lib.types.str; };
              config.${namespace}.m2 = pkgs.tag;
            };
        };
        eval = lib.evalModules {
          modules = [
            wrapped.m1
            wrapped.m2
          ];
          specialArgs.pkgs.tag = "ok";
        };
      in
      assertEq eval.config.ns {
        m1 = true;
        m2 = "ok";
      };

    "handles empty module set" = assertEq (wrapModuleSet { namespace = "ns"; } { }) { };
  };

  buildModuleExports = {
    "single-file exports wrapped module directly while multi-file exports keyed group" =
      let
        exported = buildModuleExports {
          namespace = "ns";
          discovered.nixos = {
            single = [ emptyPath ];
            multi = [
              nixosCommonPath
              sharedCommonPath
            ];
          };
        };
      in
      assertSubset exported.modules.nixos {
        single = {
          key = emptyPathKey;
          _file = toString emptyPath;
        };
        multi.key = "purr:ns:group:nixos:multi";
      };

    "multi-file group imports every wrapped path in order" =
      let
        exported = buildModuleExports {
          namespace = "ns";
          discovered.nixos.multi = [
            nixosCommonPath
            sharedCommonPath
          ];
        };
      in
      assertEq (map (m: m.key) exported.modules.nixos.multi.imports) [
        (mkModuleKey {
          namespace = "ns";
          id = nixosCommonPath;
        })
        (mkModuleKey {
          namespace = "ns";
          id = sharedCommonPath;
        })
      ];

    "without namespace or lib, single-file exports raw path and multi-file exports keyed path group" =
      let
        exported = buildModuleExports {
          discovered.nixos = {
            single = [ emptyPath ];
            multi = [
              nixosCommonPath
              sharedCommonPath
            ];
          };
        };
      in
      assertEq
        {
          single = exported.modules.nixos.single;
          multiKey = exported.modules.nixos.multi.key;
          multiImports = exported.modules.nixos.multi.imports;
        }
        {
          single = emptyPath;
          multiKey = "purr::group:nixos:multi";
          multiImports = [
            nixosCommonPath
            sharedCommonPath
          ];
        };

    "auto-generates keyed default bundle importing all authored exports" =
      let
        exported = buildModuleExports {
          namespace = "ns";
          discovered.nixos = {
            a = [ emptyPath ];
            b = [ nixosCommonPath ];
          };
        };
      in
      assertEq
        {
          defaultKey = exported.modules.nixos.default.key;
          importKeys = map (m: m.key) exported.modules.nixos.default.imports;
        }
        {
          defaultKey = "purr:ns:bundle:nixos:default";
          importKeys = [
            emptyPathKey
            (mkModuleKey {
              namespace = "ns";
              id = nixosCommonPath;
            })
          ];
        };

    "importing default bundle together with top-level modules deduplicates cleanly" =
      let
        mkMod = name: val: {
          key = "purr:ns:mod-${name}";
          imports = [
            (
              {
                lib,
                namespace,
                ...
              }:
              {
                options.${namespace}.${name} = lib.mkOption { type = lib.types.str; };
                config.${namespace}.${name} = val;
              }
            )
          ];
        };
        exported = buildModuleExports {
          namespace = "ns";
          discovered.nixos = {
            a = [ (mkMod "a" "from-a") ];
            b = [ (mkMod "b" "from-b") ];
          };
        };
        eval = lib.evalModules {
          modules = [
            exported.modules.nixos.default
            exported.modules.nixos.a
            exported.modules.nixos.b
          ];
        };
      in
      assertEq eval.config.ns {
        a = "from-a";
        b = "from-b";
      };

    "preserves authored default module and keeps extras in extraModulesWithLocal" =
      let
        exported = buildModuleExports {
          namespace = "ns";
          discovered.nixos = {
            default = [ emptyPath ];
            other = [ nixosCommonPath ];
          };
          extraModules.nixos = [ { key = "extra-1"; } ];
          bundleModules = true;
          bundleExtraModules = true;
        };
      in
      assertEq
        {
          defaultKey = exported.modules.nixos.default.key;
          extraWithLocalKeys = map (m: m.key) exported.extraModulesWithLocal.nixos;
        }
        {
          defaultKey = emptyPathKey;
          extraWithLocalKeys = [
            "extra-1"
            emptyPathKey
          ];
        };

    "bundleModules=true, bundleExtraModules=true bundles extras without double-including" =
      assertEq
        (exportBundleCase {
          bundleModules = true;
          bundleExtraModules = true;
        })
        {
          defaultImportKeys = [
            emptyPathKey
            "extra-1"
          ];
          extraWithLocalKeys = [ "purr:ns:bundle:nixos:default" ];
        };

    "bundleModules=true, bundleExtraModules=false keeps extras out of default" =
      assertEq
        (exportBundleCase {
          bundleModules = true;
          bundleExtraModules = false;
        })
        {
          defaultImportKeys = [ emptyPathKey ];
          extraWithLocalKeys = [
            "extra-1"
            "purr:ns:bundle:nixos:default"
          ];
        };

    "bundleModules=false, bundleExtraModules=true keeps extras out of default" =
      assertEq
        (exportBundleCase {
          bundleModules = false;
          bundleExtraModules = true;
        })
        {
          defaultImportKeys = [ emptyPathKey ];
          extraWithLocalKeys = [
            "extra-1"
            "purr:ns:bundle:nixos:default"
          ];
        };

    "bundleModules=false, bundleExtraModules=false keeps extras out of default" =
      assertEq
        (exportBundleCase {
          bundleModules = false;
          bundleExtraModules = false;
        })
        {
          defaultImportKeys = [ emptyPathKey ];
          extraWithLocalKeys = [
            "extra-1"
            "purr:ns:bundle:nixos:default"
          ];
        };

    "creates exports for types present only in extraModules" =
      let
        exported = buildModuleExports {
          namespace = "ns";
          discovered = { };
          extraModules.home = [ { key = "hm-extra"; } ];
          bundleModules = true;
          bundleExtraModules = true;
        };
      in
      assertEq
        {
          defaultImportKeys = map (m: m.key) exported.modules.home.default.imports;
          extraWithLocalKeys = map (m: m.key) exported.extraModulesWithLocal.home;
        }
        {
          defaultImportKeys = [ "hm-extra" ];
          extraWithLocalKeys = [ "purr:ns:bundle:home:default" ];
        };
  };
}
