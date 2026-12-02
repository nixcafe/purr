# Run one test case. Prints `[]` on success, otherwise a JSON failure record.
#
# Driven by run-tests.sh, which supplies the test identity.
{
  lib,
  file,
  group,
  test,
}:
let
  runner = import ./runner.nix { inherit lib; };
  suite = import (./. + "/${file}") { inherit lib; };
in
builtins.toJSON (
  map (f: {
    inherit (f) group testName;
    detail = runner.formatFailure f;
  }) (runner.runTest group test suite.${group}.tests.${test})
)
