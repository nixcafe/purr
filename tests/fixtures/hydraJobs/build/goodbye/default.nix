{
  pkgs,
  system,
  lib,
  ...
}:
if pkgs ? _throw then throw pkgs._throw else "goodbye-${system}"
