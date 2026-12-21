{ pkgs ? import <nixpkgs> {} }:

let
  version = "1.2.0";
in pkgs.stdenv.mkDerivation {
  pname = "demo";
  inherit version;
  src = ./.;
  buildInputs = with pkgs; [ cmake zlib ];
}
