{ lib, ... }:
{
  options.nested.common.a = lib.mkOption {
    type = lib.types.bool;
    default = true;
  };
}
