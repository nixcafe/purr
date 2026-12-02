# Test runner and assertion builders.
#
# A test is `{ expr; expected; }`; a suite maps group names to
# `{ tests = { "name" = test; }; }`. Unlike `lib.debug.runTests`, every test
# runs, and one that throws is reported as a failure instead of aborting.
{ lib }:
let
  inherit (builtins) deepSeq tryEval;

  pretty =
    v:
    let
      s = lib.generators.toPretty { } v;
    in
    if builtins.stringLength s > 2000 then builtins.substring 0 2000 s + "..." else s;

  indent = lib.replaceStrings [ "\n" ] [ "\n        " ];

  # Failure record, or [] on success.
  runTest =
    group: testName: t:
    let
      outcome = tryEval (t.expr == t.expected);
    in
    if !outcome.success then
      [
        {
          inherit group testName;
          error = "evaluation threw (re-run with --show-trace)";
        }
      ]
    else if outcome.value then
      [ ]
    else
      [
        {
          inherit group testName;
          inherit (t) expected;
          result = t.expr;
        }
      ];

  formatFailure =
    f:
    if f ? error then
      "      error: ${f.error}"
    else
      "      expected: ${indent (pretty f.expected)}\n      result:   ${indent (pretty f.result)}";

  # Suites

  test = name: t: {
    inherit name;
    value = t;
  };

  # Groups are either `{ "name" = t; }` or `[ (test "name" t) ... ]`.
  mkSuite = lib.mapAttrs (
    group: tests:
    if builtins.isList tests then
      let
        dups = lib.attrNames (
          lib.filterAttrs (_: l: builtins.length l > 1) (builtins.groupBy lib.id (map (t: t.name) tests))
        );
      in
      if dups == [ ] then
        { tests = builtins.listToAttrs tests; }
      else
        throw "duplicate test names in group '${group}': ${lib.concatStringsSep ", " dups}"
    else
      { inherit tests; }
  );

  # Assertions (`expr` is the value under test)

  assertEq = expr: expected: { inherit expr expected; };

  assertTrue = expr: assertEq expr true;

  assertFalse = expr: assertEq expr false;

  assertThrows = expr: assertEq (!(tryEval (deepSeq expr true)).success) true;

  assertHasAttr = path: attrs: assertEq (lib.hasAttrByPath (lib.toList path) attrs) true;

  assertNoAttr = path: attrs: assertEq (lib.hasAttrByPath (lib.toList path) attrs) false;

  assertAttrNames =
    expr: names: assertEq (builtins.attrNames expr) (lib.sort builtins.lessThan names);

  # Compare only the attributes named in `subset`, recursively. Attributes
  # missing from `expr` show up as `<missing>` in the failure report.
  assertSubset =
    expr: subset:
    let
      missing = {
        _missing = "<missing>";
      };
      project =
        pat: val:
        if builtins.isAttrs pat && builtins.isAttrs val then
          builtins.mapAttrs (n: p: if val ? ${n} then project p val.${n} else missing) pat
        else
          val;
    in
    assertEq (project subset expr) subset;
in
{
  inherit
    assertAttrNames
    assertEq
    assertFalse
    assertHasAttr
    assertNoAttr
    assertSubset
    assertThrows
    assertTrue
    formatFailure
    mkSuite
    runTest
    test
    ;
}
