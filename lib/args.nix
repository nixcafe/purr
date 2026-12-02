# Module arguments shared by every purr call site: `extraArgs` first, then
# purr's own keys on top so they always win. Call sites add their own keys
# (`pkgs`, `system`, ...).
{
  purrArgs =
    {
      extraArgs,
      inputs,
      namespace,
      lib,
    }:
    extraArgs // { inherit inputs namespace lib; };
}
