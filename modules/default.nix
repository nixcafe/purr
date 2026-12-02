# purr's flake-parts module, exported as `flakeModules.default`.
{
  _file = ./default.nix;
  imports = [
    ./options.nix
    ./flake-outputs.nix
    ./per-system.nix
    ./hydra-jobs.nix
  ];
}
