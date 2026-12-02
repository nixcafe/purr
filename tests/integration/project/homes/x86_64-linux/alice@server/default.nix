{
  config,
  lib,
  namespace,
  purr,
  host,
  user,
  system,
  inputs,
  ...
}:
assert lib != null;
assert namespace == "demo";
assert purr != null && purr.meta.host == "server";
assert purr.meta.arch == "x86_64" && purr.meta.format == "linux";
assert purr.systemMeta != null && purr.systemMeta.name == "server";
assert purr.systemMeta.tier == "prod";
assert purr.systemMetas.server.name == "server";
# The merged namespace lib is uniformly available as `purr.lib` in both
# standalone and bridged homes (bridged homes keep home-manager's own `lib`).
assert purr.lib != null && (purr.lib ? "demo");
assert host == "server";
assert builtins.isString system;
assert inputs != null;
# Bridged homes receive `user` through `_module.args`, which cannot be read
# while the module's shape is being computed, so assert it inside a value.
{
  home.stateVersion =
    assert user == "alice";
    "24.11";
  home.packages = [ "alice-pkg" ];
  activationPackage = "activation-alice";
}
