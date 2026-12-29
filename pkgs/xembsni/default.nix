{ lib
, rustPlatform
, fetchFromGitHub
}:

rustPlatform.buildRustPackage {
  pname = "xembsni";
  # No tagged releases yet.
  version = "0.0.1-unstable-2026-11-11";

  src = fetchFromGitHub {
    owner = "jmylchreest";
    repo = "xembsni";
    rev = "1501eb54a145ba36abd8c35eadc90370e69e4de4";
    hash = "sha256-X0NI2v9fz5leFDRaUoClAevT2wDvFzgg5MFnI6e33BE=";
  };

  # Upstream's lock file; copy it again when bumping rev.
  cargoLock.lockFile = ./Cargo.lock;

  meta = {
    description = "Bridge from XEmbed system tray icons to StatusNotifierItem";
    homepage = "https://github.com/jmylchreest/xembsni";
    license = with lib.licenses; [ mit asl20 ];
    mainProgram = "xembsni";
    platforms = lib.platforms.linux;
  };
}
