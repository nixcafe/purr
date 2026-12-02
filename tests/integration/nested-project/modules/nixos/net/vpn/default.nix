{ lib, ... }:
{
  options.nested.net.vpn = lib.mkEnableOption "vpn";
}
