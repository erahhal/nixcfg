{ lib, stdenv, fetchFromGitHub, ... }:

stdenv.mkDerivation rec {
  pname = "tmux-conf";
  version = "58a3dcc0d718ec0fa1c0d5a2fddd640a1ad7a5b7";

  src = fetchFromGitHub {
    owner = "gpakosz";
    repo = ".tmux";
    rev = version;
    sha256 = "0zky4qkndrs645xnxh6498zc8yj7y581sg72hh0h7b31a5jxng30";
  };

  # If phases is defined, it only runs the listed phases
  phases = [ "unpackPhase" "patchPhase" "installPhase" ];

  patches = [
    ./theme-colors-token.patch
  ];

  # Hooks allow overlays/overrides to modify things pre and post install
  installPhase = ''
    runHook preInstall

    mkdir -p $out/
    # Note that it's copying from . rather than $src
    # Patches are NOT applied inline to $src
    cp ./.tmux.conf $out/.tmux.conf
    cp ./.tmux.conf.local $out/.tmux.conf.local

    runHook postInstall
  '';

  meta = with lib; {
    description = "Patched pretty tmux configs";
    platforms = platforms.linux;
  };
}
