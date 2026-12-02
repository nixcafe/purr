# Per-host input roles. A role (`nixpkgs`, `home-manager`, `nix-darwin`) maps a
# host to a key of the effective inputs (the `inputsFor` result), either from
# `meta.roles.<role>` or the conventional key. Only affects how purr builds
# pkgs and configs; modules always receive the raw flake inputs.
{
  # `context` (e.g. `"host 'server'"`) is used in error messages.
  resolveRole =
    {
      effectiveInputs,
      key,
      context,
    }:
    if !builtins.isString key then
      throw "purr: ${context}: role input name must be a string, got '${builtins.typeOf key}'"
    else
      effectiveInputs.${key}
        or (throw "purr: ${context}: role input '${key}' is not a key of the effective inputs (the inputsFor result). Keep the input in inputsFor if hosts need to reference it.");

  # Conventional home-manager key in the effective inputs, or null.
  defaultHomeManager =
    effectiveInputs:
    if effectiveInputs ? home-manager then
      "home-manager"
    else if effectiveInputs ? homeManager then
      "homeManager"
    else
      null;

  # Same for the nix-darwin role.
  defaultNixDarwin =
    effectiveInputs:
    if effectiveInputs ? nix-darwin then
      "nix-darwin"
    else if effectiveInputs ? darwin then
      "darwin"
    else
      null;
}
