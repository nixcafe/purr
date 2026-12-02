# Auto-discovery of per-system outputs (packages, checks, shells, apps, ...),
# the formatter, overlays and templates.
#
# Per-system functions take a call context `{ src, pkgs, system ? null,
# purrLib, namespace, inputs, extraArgs ? { }, dir, byName ? false }`, where
# `purrLib` is the lib handed to modules and `dir` is relative to `src` (`null`
# disables discovery).
{
  lib,
  modules,
  purrArgs,
}:
let
  inherit (lib) isFunction optionalAttrs;

  # Every per-system module gets the system's `pkgs` splatted in (so both
  # `{ pkgs, system, ... }` and `{ hello, ... }` work), with purr's own args
  # on top.
  perSystemArgs =
    {
      pkgs,
      system ? null,
      purrLib,
      namespace,
      inputs,
      extraArgs ? { },
      ...
    }:
    pkgs
    // purrArgs {
      inherit extraArgs inputs namespace;
      lib = purrLib;
    }
    // {
      inherit pkgs;
      system = if system != null then system else pkgs.stdenv.hostPlatform.system or pkgs.system;
    };

  importMod =
    ctx: module:
    let
      raw = import module;
    in
    if isFunction raw then raw (perSystemArgs ctx) else raw;

  # `makeOverridable` gives discovered packages `.override` like a
  # `callPackage` package, so they can override each other through `pkgs`.
  importPackagesMod =
    ctx: module:
    let
      raw = import module;
    in
    if isFunction raw then lib.makeOverridable raw (perSystemArgs ctx) else raw;

  # `byName` also includes `<dir>/by-name/<shard>/<name>/package.nix`.
  discover =
    importer:
    {
      src,
      dir,
      byName ? false,
      ...
    }@ctx:
    optionalAttrs (dir != null) (
      builtins.mapAttrs (_: importer ctx) (
        modules.findModulesLib src dir // optionalAttrs byName (modules.findModulesByName src dir)
      )
    );

  # `<src>/<dir>/default.nix`, or `null` when absent.
  autoFormatter =
    {
      src,
      dir,
      ...
    }@ctx:
    let
      file = src + "/${dir}/default.nix";
    in
    if dir != null && builtins.pathExists file then importMod ctx file else null;

  # Plain `final: prev: attrs` overlays are passed through unwrapped so they
  # keep their own source position (nix-repl shows the user's file, not a purr
  # lambda). Only curried or otherwise unusual overlays, detected by probing
  # with dummy args, are wrapped.
  overlayModules =
    { src, dir }:
    let
      normalize =
        fn: final: prev:
        let
          result = fn final prev;
        in
        if isFunction result then result prev else result;

      passThrough =
        fn:
        if !isFunction fn then
          fn
        else
          let
            probe = builtins.tryEval (isFunction (fn null null));
          in
          if probe.success && !probe.value then fn else normalize fn;
    in
    optionalAttrs (dir != null) (
      builtins.mapAttrs (_: path: passThrough (import path)) (modules.findModulesLib src dir)
    );

  # Function templates are called with purr's args only (no `pkgs`).
  # `recursive` scans nested directories, not just immediate subdirectories.
  templateModules =
    {
      src,
      dir,
      recursive ? false,
      purrLib,
      namespace,
      inputs,
      extraArgs ? { },
    }:
    let
      args = purrArgs {
        inherit extraArgs inputs namespace;
        lib = purrLib;
      };
      load =
        path:
        let
          raw = import path;
        in
        if isFunction raw then raw args else raw;
      mapTree = builtins.mapAttrs (
        _: v:
        if builtins.isPath v then
          load v
        else if builtins.isAttrs v then
          mapTree v
        else
          v
      );
    in
    optionalAttrs (dir != null) (
      if recursive then
        mapTree (modules.findModulesLib src dir)
      else
        builtins.mapAttrs (_: load) (modules.findModulesFlat src dir)
    );
in
{
  autoModules = discover importMod;
  autoPackages = discover importPackagesMod;

  inherit
    autoFormatter
    overlayModules
    templateModules
    ;
}
