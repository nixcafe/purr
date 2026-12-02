{ lib, ... }:
{
  options.nested.net.enable = lib.mkEnableOption "net";
}
