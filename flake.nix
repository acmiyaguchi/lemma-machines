{
  description = "Lemma Machines development and verification tools";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };
  outputs = { self, nixpkgs, nixpkgs-unstable, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        newer = nixpkgs-unstable.legacyPackages.${system};
      in {
        devShells.default = pkgs.mkShell {
          packages = [
            pkgs.lua5_4 pkgs.lua54Packages.fennel newer.lua54Packages.busted
            pkgs.gnumake newer.quint (pkgs.callPackage ./nix/apalache.nix {})
          ];
        };
        devShells.alloy = pkgs.mkShell {
          inputsFrom = [ self.devShells.${system}.default ];
          packages = [ pkgs.jdk21_headless pkgs.curl pkgs.jq ];
        };
        devShells.typescript = pkgs.mkShell {
          inputsFrom = [ self.devShells.${system}.default ];
          packages = [ pkgs.nodejs pkgs.typescript ];
          NODE_PATH = "${pkgs.typescript}/lib/node_modules";
        };
      });
}
