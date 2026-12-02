# Every test case as `{ file; group; test; }`, with `file` relative to `tests/`.
# Any `test-*.nix` under `unit/` or `integration/` is picked up.
{ lib }:
let
  scan =
    dir:
    map (name: "${dir}/${name}") (
      builtins.filter (n: lib.hasPrefix "test-" n && lib.hasSuffix ".nix" n) (
        builtins.attrNames (builtins.readDir (./. + "/${dir}"))
      )
    );

  testsOf =
    file:
    let
      suite = import (./. + "/${file}") { inherit lib; };
    in
    lib.concatMap (
      group: map (test: { inherit file group test; }) (builtins.attrNames suite.${group}.tests)
    ) (builtins.attrNames suite);
in
builtins.concatMap testsOf (scan "unit" ++ scan "integration")
