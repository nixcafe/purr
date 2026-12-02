# Resolution of the per-output source directories under a project's `src`.
{ lib, ... }:
let
  # Conventional directory names, tried in order, for each `<output>Dir`
  # setting left at `null`.
  candidates = {
    appsDir = [ "apps" ];
    checksDir = [ "checks" ];
    formatterDir = [
      "formatters"
      "formatter"
    ];
    homesDir = [ "homes" ];
    hydraJobsDir = [ "hydraJobs" ];
    legacyPackagesDir = [ "legacyPackages" ];
    libDir = [ "lib" ];
    overlaysDir = [ "overlays" ];
    packagesDir = [ "packages" ];
    shellsDir = [
      "shells"
      "devShells"
    ];
    systemsDir = [
      "systems"
      "hosts"
    ];
    templatesDir = [ "templates" ];
  };

  # resolveDir :: Path -> String | null -> [String] -> String | null
  #
  # `dir` when set, otherwise the first of `candidates` that exists under
  # `src`, otherwise `null`.
  resolveDir =
    src: dir: candidates:
    if dir != null then
      dir
    else
      lib.findFirst (candidate: builtins.pathExists (src + "/${candidate}")) null candidates;

  # resolveDirs :: Path -> AttrSet (String | null) -> AttrSet (String | null)
  #
  # Resolves every known `<output>Dir` (see `candidates`); settings missing
  # from `cfg` count as `null`.
  resolveDirs = src: cfg: builtins.mapAttrs (name: resolveDir src (cfg.${name} or null)) candidates;
in
{
  inherit resolveDir resolveDirs;
}
