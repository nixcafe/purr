{
  pkgs,
  lib,
  namespace,
  ...
}:
{
  _type = "package";
  name = "hello";
  outPath = "hello-pkg-${pkgs.system}";
  inherit namespace;
  libHasNs = lib ? "demo";
  inherit (pkgs) system;
  upper = lib.${namespace}.strings.upper.upper "abc";
}
