# Per-system attrset helpers.
let
  # defaultSystems :: [String]
  defaultSystems = [
    "x86_64-linux"
    "aarch64-linux"
    "aarch64-darwin"
  ];

  # eachSystem :: [String] -> (String -> a) -> AttrSet a
  eachSystem =
    systems: f:
    builtins.listToAttrs (
      map (system: {
        name = system;
        value = f system;
      }) systems
    );

  # eachDefaultSystem :: (String -> a) -> AttrSet a
  eachDefaultSystem = eachSystem defaultSystems;
in
{
  inherit
    defaultSystems
    eachDefaultSystem
    eachSystem
    ;
}
