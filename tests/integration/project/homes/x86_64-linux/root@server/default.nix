{
  config,
  lib,
  namespace,
  purr,
  host,
  user,
  system,
  ...
}:
assert lib != null;
assert namespace == "demo";
assert purr != null && purr.meta.host == "server";
assert purr.systemMeta != null && purr.systemMeta.name == "server";
assert purr.lib != null && (purr.lib ? "demo");
assert host == "server";
# Bridged homes receive `user` through `_module.args`, which cannot be read
# while the module's shape is being computed, so assert it inside a value.
{
  home.stateVersion =
    assert user == "root";
    "24.11";
  activationPackage = "activation-root";
}
