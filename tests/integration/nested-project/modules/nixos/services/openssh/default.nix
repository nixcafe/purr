{ config, lib, ... }:
{
  options.nested.openssh.enable = lib.mkEnableOption "nested openssh";
  config = lib.mkIf config.nested.openssh.enable {
    services.openssh.enable = true;
  };
}
