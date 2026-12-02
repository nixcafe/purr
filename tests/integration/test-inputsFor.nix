# End-to-end integration tests for `inputsFor` and per-host input role selection.
{ lib }:
let
  h = import ./harness.nix { inherit lib; };

  inherit (h)
    assertEq
    assertSubset
    mkFlake
    mkFlakePartsEval
    mkMockInputs
    mkMockNixpkgs
    mkSuite
    projectDir
    purr
    serverMeta
    ;

  unstableNixpkgs = mkMockNixpkgs {
    eval = true;
    marker = "unstable";
    pkgs = system: {
      git = "git-unstable-${system}";
      basePkg = "base-unstable-${system}";
    };
  };

  inputs' = mkMockInputs {
    eval = true;
    nixpkgs-unstable = unstableNixpkgs;
  };

  effectiveAttrs = {
    inherit (inputs')
      nixpkgs
      home-manager
      nix-darwin
      nixpkgs-unstable
      ;
  };

  inputsForFn =
    { inputs, ... }:
    {
      inherit (inputs)
        nixpkgs
        home-manager
        nix-darwin
        nixpkgs-unstable
        ;
    };

  serverRoleMeta = serverMeta // {
    roles.nixpkgs = "nixpkgs-unstable";
  };

  mkFlakeFn = mkFlake {
    inputs = inputs';
    src = projectDir;
    namespace = "demo";
    hosts.server.meta = serverRoleMeta;
    inputsFor = inputsForFn;
  };

  mkFlakeAttrs = mkFlake {
    inputs = inputs';
    src = projectDir;
    namespace = "demo";
    hosts.server.meta = serverRoleMeta;
    inputsFor = effectiveAttrs;
  };

  project = purr.evalProject {
    inputs = inputs';
    src = projectDir;
    namespace = "demo";
    hostsMeta.server = serverRoleMeta;
    inputsFor = inputsForFn;
  };

  imageRoleProject = purr.evalProject {
    inputs = inputs';
    src = projectDir;
    namespace = "demo";
    hostsMeta = {
      server = serverMeta;
      iso.roles.nixpkgs = "nixpkgs-unstable";
    };
    inputsFor = inputsForFn;
  };

  flakePartsAttrs =
    (mkFlakePartsEval {
      inputs = inputs';
      modules = [
        {
          purr = {
            enable = true;
            src = projectDir;
            namespace = "demo";
            hosts.server.meta = serverRoleMeta;
            inputsFor = effectiveAttrs;
          };
        }
      ];
    }).config.flake;

  flakePartsFn =
    (mkFlakePartsEval {
      inputs = inputs';
      modules = [
        {
          purr = {
            enable = true;
            src = projectDir;
            namespace = "demo";
            hosts.server.meta = serverRoleMeta;
            inputsFor = inputsForFn;
          };
        }
      ];
    }).config.flake;

  flakePartsImageRole = mkFlakePartsEval {
    inputs = inputs';
    modules = [
      {
        purr = {
          enable = true;
          src = projectDir;
          namespace = "demo";
          hosts = {
            server.meta = serverMeta;
            iso.meta.roles.nixpkgs = "nixpkgs-unstable";
          };
          inputsFor = inputsForFn;
        };
      }
    ];
  };

  replacedDefault = mkFlake {
    inputs = inputs';
    src = projectDir;
    namespace = "demo";
    hosts.server.meta = serverMeta;
    inputsFor =
      { inputs, ... }:
      inputs
      // {
        nixpkgs = inputs.nixpkgs-unstable;
      };
    outputsBuilder =
      { pkgs, ... }:
      {
        gitMarker = pkgs.git;
      };
  };
in
mkSuite {
  mkFlake = {
    "function-form inputsFor selects per-host nixpkgs while leaving other hosts on default" =
      assertEq
        {
          serverMarker = mkFlakeFn.nixosConfigurations.server.nixpkgsMarker or null;
          hasIsoRecipe = project.systemConfigs.imageRecipes ? iso;
          isoMarker = project.systemConfigs.imageRecipes.iso.cfg.nixpkgsMarker or null;
          isoImage = mkFlakeFn.images.iso.iso;
        }
        {
          serverMarker = "unstable";
          hasIsoRecipe = true;
          isoMarker = null;
          isoImage = "iso-drv";
        };

    "attrset-form inputsFor matches function-form per-host and home selection" =
      assertEq
        {
          serverMarker = mkFlakeAttrs.nixosConfigurations.server.nixpkgsMarker or null;
          serverHomeGit = mkFlakeAttrs.homeConfigurations."alice@server".pkgs.git;
          macHomeGit = mkFlakeAttrs.homeConfigurations."alice@macbook".pkgs.git;
        }
        {
          serverMarker = "unstable";
          serverHomeGit = "git-unstable-x86_64-linux";
          macHomeGit = "git-aarch64-darwin";
        };

    "overridden host evaluates through the real module system and still sees raw inputs" =
      assertSubset mkFlakeFn.nixosConfigurations.server.config
        {
          networking.hostName = "server";
          system.stateVersion = "24.11";
          demo.inputsRef.hasDefiningInputs = true;
        };

    "standalone home inherits linked system nixpkgs role while unlinked host keeps default" =
      assertEq
        {
          serverHomeGit = mkFlakeFn.homeConfigurations."alice@server".pkgs.git;
          macHomeGit = mkFlakeFn.homeConfigurations."alice@macbook".pkgs.git;
        }
        {
          serverHomeGit = "git-unstable-x86_64-linux";
          macHomeGit = "git-aarch64-darwin";
        };

    "bridged homes stay wired on the overridden host" =
      assertEq (lib.attrNames mkFlakeFn.nixosConfigurations.server.config.home-manager.users)
        [
          "alice"
          "root"
        ];

    "replacing default nixpkgs in inputsFor switches per-system pkgs and hosts" =
      assertEq
        {
          serverMarker = replacedDefault.nixosConfigurations.server.nixpkgsMarker or null;
          perSystemGit = replacedDefault.gitMarker."x86_64-linux";
          isoImage = replacedDefault.images.iso.iso;
        }
        {
          serverMarker = "unstable";
          perSystemGit = "git-unstable-x86_64-linux";
          isoImage = "iso-drv";
        };
  };

  flakeParts = {
    "attrset-form purr.inputsFor selects server and home nixpkgs" =
      assertEq
        {
          serverMarker = flakePartsAttrs.nixosConfigurations.server.nixpkgsMarker or null;
          serverHomeGit = flakePartsAttrs.homeConfigurations."alice@server".pkgs.git;
          macHomeGit = flakePartsAttrs.homeConfigurations."alice@macbook".pkgs.git;
          hasDefiningInputs =
            flakePartsAttrs.nixosConfigurations.server.config.demo.inputsRef.hasDefiningInputs;
        }
        {
          serverMarker = "unstable";
          serverHomeGit = "git-unstable-x86_64-linux";
          macHomeGit = "git-aarch64-darwin";
          hasDefiningInputs = true;
        };

    "function-form purr.inputsFor selects server and home nixpkgs" =
      assertEq
        {
          serverMarker = flakePartsFn.nixosConfigurations.server.nixpkgsMarker or null;
          serverHomeGit = flakePartsFn.homeConfigurations."alice@server".pkgs.git;
          macHomeGit = flakePartsFn.homeConfigurations."alice@macbook".pkgs.git;
          hasDefiningInputs = flakePartsFn.nixosConfigurations.server.config.demo.inputsRef.hasDefiningInputs;
        }
        {
          serverMarker = "unstable";
          serverHomeGit = "git-unstable-x86_64-linux";
          macHomeGit = "git-aarch64-darwin";
          hasDefiningInputs = true;
        };
  };

  imageRole = {
    "image host role overrides its nixpkgs in evalProject and flake-parts" =
      assertEq
        {
          projectIsoMarker = imageRoleProject.systemConfigs.imageRecipes.iso.cfg.nixpkgsMarker or null;
          projectServerMarker =
            imageRoleProject.systemConfigs.nixosConfigurations.server.nixpkgsMarker or null;
          projectIsoImage = imageRoleProject.images.iso.iso;
          fpIsoMarker =
            flakePartsImageRole.config._purr.project.systemConfigs.imageRecipes.iso.cfg.nixpkgsMarker or null;
          fpServerMarker = flakePartsImageRole.config.flake.nixosConfigurations.server.nixpkgsMarker or null;
          fpIsoImage = flakePartsImageRole.config.flake.images.iso.iso;
        }
        {
          projectIsoMarker = "unstable";
          projectServerMarker = null;
          projectIsoImage = "iso-drv";
          fpIsoMarker = "unstable";
          fpServerMarker = null;
          fpIsoImage = "iso-drv";
        };
  };
}
