{ lib, ... }:
{
  options.nested.git = lib.mkEnableOption "git";
}
