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
assert purr != null && purr.meta.host == "macbook";
assert purr.meta.arch == "aarch64" && purr.meta.format == "darwin";
assert purr.meta.isDarwin == true && purr.meta.isLinux == false;
assert purr.systemMeta != null && purr.systemMeta.name == "macbook";
assert purr.systemMetas.server.name == "server";
assert purr.lib != null && (purr.lib ? "demo");
assert host == "macbook";
# Bridged homes receive `user` through `_module.args`, which cannot be read
# while the module's shape is being computed, so assert it inside a value.
{
  home.stateVersion =
    assert user == "alice";
    "24.11";
  activationPackage = "activation-macbook";
}
