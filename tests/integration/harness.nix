# Fixture bindings and shared module-eval helpers for the integration tests.
{ lib }:
let
  helpers = import ../helpers.nix { inherit lib; };

  inherit (helpers) assertEq;
  inherit (lib) attrNames sort;

  projectDir = ./project;
  nestedDir = ./nested-project;

  inputs = helpers.mkMockInputs { eval = true; };

  serverMeta = {
    tier = "prod";
    region = "us-east";
  };

  evalNixos =
    modules:
    helpers.mkEvalModules {
      inherit modules;
      specialArgs.pkgs = { };
    };

  evalHome =
    modules:
    helpers.mkEvalModules {
      inherit modules;
      shim = helpers.homeShim;
      specialArgs.pkgs = { };
    };

  # A bridged user's imports, linked home file included, evaluated against the
  # home shim with the `extraSpecialArgs` home-manager would pass them.
  evalBridgedUser =
    system: user:
    helpers.mkEvalModules {
      modules = system.config.home-manager.users.${user}.imports;
      shim = helpers.homeShim;
      specialArgs = system.config.home-manager.extraSpecialArgs // {
        pkgs = { };
      };
    };

  evalBridgedHome = system: user: (evalBridgedUser system user).config.home;

  # Shared end-to-end checks for flat 1-level module exports, key deduplication,
  # disabledModules, and lib isolation across mkFlake and flake-parts.
  nestedModuleTests =
    {
      nestedNs,
      nestedNoNs,
      baseModule,
      # How a consumer names an exported module in `disabledModules`.
      disabledModulesFor ? lib.singleton,
    }:
    let
      evalDedup =
        mods:
        let
          c =
            (evalNixos [
              mods.default
              mods.services
              mods.net
              {
                config.nested.openssh.enable = true;
                config.nested.net.enable = true;
                config.nested.net.vpn = true;
              }
            ]).config;
        in
        {
          commonA = c.nested.common.a;
          commonB = c.nested.common.b;
          netEnable = c.nested.net.enable;
          netVpn = c.nested.net.vpn;
          openssh = c.services.openssh.enable;
        };

      evalDisabledNet =
        mods:
        let
          e = evalNixos [
            mods.default
            {
              disabledModules = disabledModulesFor mods.net;
              config.nested.openssh.enable = true;
            }
          ];
        in
        {
          hasNetOption = e.options.nested ? net;
          commonA = e.config.nested.common.a;
          commonB = e.config.nested.common.b;
          openssh = e.config.services.openssh.enable;
        };

      evalNestedTree =
        mods:
        let
          net =
            (evalNixos [
              mods.net
              {
                config.nested.net.enable = true;
                config.nested.net.vpn = true;
              }
            ]).config.nested.net;
          common = (evalNixos [ mods.common ]).config.nested.common;
          dflt =
            (evalNixos [
              mods.default
              {
                config.nested.openssh.enable = true;
                config.nested.net.vpn = true;
              }
            ]).config;
        in
        {
          openssh =
            (evalNixos [
              mods.services
              { config.nested.openssh.enable = true; }
            ]).config.services.openssh.enable;
          netEnable = net.enable;
          netVpn = net.vpn;
          commonA = common.a;
          commonB = common.b;
          defaultNetEnable = dflt.nested.net.enable;
          defaultNetVpn = dflt.nested.net.vpn;
          defaultOpenssh = dflt.services.openssh.enable;
        };
    in
    {
      "nested-project exports only flat top-level keys with no _module or deep nesting" =
        assertEq
          {
            nsNixos = sort builtins.lessThan (attrNames nestedNs.nixosModules);
            noNsNixos = sort builtins.lessThan (attrNames nestedNoNs.nixosModules);
            home = sort builtins.lessThan (attrNames nestedNs.homeModules);
            darwin = sort builtins.lessThan (attrNames nestedNs.darwinModules);
            anyUnderscoreModule = builtins.any (m: m ? _module) [
              nestedNs.nixosModules.net
              nestedNs.nixosModules.services
              nestedNs.nixosModules.common
              nestedNoNs.nixosModules.net
              nestedNoNs.nixosModules.services
            ];
            anyDeepAttr =
              (nestedNs.nixosModules.net ? vpn)
              || (nestedNs.nixosModules.services ? openssh)
              || (nestedNoNs.nixosModules.net ? vpn)
              || (nestedNoNs.nixosModules.services ? openssh);
          }
          {
            nsNixos = [
              "common"
              "default"
              "net"
              "services"
            ];
            noNsNixos = [
              "common"
              "default"
              "net"
              "services"
            ];
            home = [
              "default"
              "git"
            ];
            darwin = [
              "common"
              "default"
            ];
            anyUnderscoreModule = false;
            anyDeepAttr = false;
          };

      "nested top-level modules aggregate subdirectories, merge shared, and bundle into default" =
        let
          expected = {
            openssh = true;
            netEnable = true;
            netVpn = true;
            commonA = true;
            commonB = true;
            defaultNetEnable = false;
            defaultNetVpn = true;
            defaultOpenssh = true;
          };
        in
        assertEq
          {
            named = evalNestedTree nestedNs.nixosModules;
            nullNs = evalNestedTree nestedNoNs.nixosModules;
          }
          {
            named = expected;
            nullNs = expected;
          };

      "importing default with top-level modules deduplicates by key (named and null namespace)" =
        let
          expected = {
            commonA = true;
            commonB = true;
            netEnable = true;
            netVpn = true;
            openssh = true;
          };
        in
        assertEq
          {
            named = evalDedup nestedNs.nixosModules;
            nullNs = evalDedup nestedNoNs.nixosModules;
          }
          {
            named = expected;
            nullNs = expected;
          };

      "disabledModules disables group module net (named and null namespace)" =
        let
          expected = {
            hasNetOption = false;
            commonA = true;
            commonB = true;
            openssh = true;
          };
        in
        assertEq
          {
            named = evalDisabledNet nestedNs.nixosModules;
            nullNs = evalDisabledNet nestedNoNs.nixosModules;
          }
          {
            named = expected;
            nullNs = expected;
          };

      "disabledModules disables single-file top-level module services" =
        let
          e = evalNixos [
            nestedNs.nixosModules.default
            {
              disabledModules = disabledModulesFor nestedNs.nixosModules.services;
              config.nested.net.vpn = true;
            }
          ];
        in
        assertEq
          {
            hasOpensshOption = e.options.nested ? openssh;
            commonA = e.config.nested.common.a;
            netVpn = e.config.nested.net.vpn;
          }
          {
            hasOpensshOption = false;
            commonA = true;
            netVpn = true;
          };

      "importing an exported module does not clobber global lib for unrelated modules" =
        let
          e = evalNixos [
            baseModule
            (
              { lib, ... }:
              {
                options.unrelated.hasDemoLib = lib.mkOption {
                  type = lib.types.bool;
                  default = lib ? demo;
                };
              }
            )
          ];
        in
        assertEq
          {
            greeting = e.config.demo.base.greeting;
            hasDemoLib = e.config.unrelated.hasDemoLib;
          }
          {
            greeting = "HI";
            hasDemoLib = false;
          };
    };
in
helpers
// {
  inherit
    evalBridgedHome
    evalBridgedUser
    evalHome
    evalNixos
    inputs
    nestedDir
    nestedModuleTests
    projectDir
    serverMeta
    ;
}
