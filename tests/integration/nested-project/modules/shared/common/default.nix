{ lib, ... }:
{
  options.nested.common.b = lib.mkOption {
    type = lib.types.bool;
    default = true;
  };
}
