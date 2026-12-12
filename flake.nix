{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      package = nixpkgs.legacyPackages.aarch64-darwin.callPackage ./darwin/package.nix { };
    in
    {
      packages.aarch64-darwin = {
        default = package;
        mouse-gesture = package;
      };

      checks.aarch64-darwin.default = package;

      darwinModules.default = ./darwin;
    };
}
