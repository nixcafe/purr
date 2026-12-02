# Compatibility entry point for `${purr}/flake-module.nix`; the module itself
# lives in `./modules` (`flakeModules.default`).
{
  _file = ./flake-module.nix;
  imports = [ ./modules ];
}
