{ lib, pkgs, ... }:

let
  pname = "bambu-studio";
  version = "02.09.02.62";
  # Release asset names now carry a build timestamp; copy it from the
  # ubu24 AppImage filename on the release page.
  buildStamp = "20261124164959";
  src = pkgs.fetchurl {
    url = "https://github.com/bambulab/BambuStudio/releases/download/v${version}/BambuStudio_ubu24-v${version}-${buildStamp}.AppImage";
    hash = "sha256-AanSUXnfZJXss9QCYoIysxoQz/H4mR8FKYg4Ot9oDuo=";
  };
  appimageContents = pkgs.appimageTools.extract { inherit pname version src; };
  # No Wayland wrapper is needed (or possible): main() does
  # setenv("GDK_BACKEND", "x11", replace=true) unconditionally, so it always
  # runs under XWayland — on niri that is xwayland-satellite.
  bambu-studio-appimage = pkgs.appimageTools.wrapType2 rec {
    inherit pname version src;
    name = "BambuStudio";

    profile = ''
      export SSL_CERT_FILE="${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
      export GIO_MODULE_DIR="${pkgs.glib-networking}/lib/gio/modules/"

      # GPU/Graphics settings (adjust based on your GPU)
      export __EGL_VENDOR_LIBRARY_FILENAMES=/run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json

      # HiDPI. Bambu sizes icons and its custom widgets with wx FromDIP(),
      # which on GTK3 only follows GTK's integer window scale, while text
      # follows the font DPI. xwayland-satellite's XSETTINGS truncate the
      # window scale (1 at 1.8x), so text came out ~2x the widgets: clipped
      # labels, missing fields, tiny icons. Set an integer GDK_SCALE (nearest
      # to the output scale) and undo it for fonts; with GDK_SCALE set, GTK
      # takes font DPI from Xft/DPI, which xwayland-satellite keeps at output
      # scale * 96. Net: widgets at round(scale), text at the true scale.
      if [ -z "''${GDK_SCALE:-}" ]; then
        gdk_scale=$(${pkgs.xrdb}/bin/xrdb -query 2>/dev/null \
          | ${pkgs.gawk}/bin/awk '$1 == "Xft.dpi:" { s = int($2 / 96 + 0.5); print (s < 1 ? 1 : s); exit }')
        if [ -n "$gdk_scale" ]; then
          export GDK_SCALE="$gdk_scale"
          export GDK_DPI_SCALE=$(${pkgs.gawk}/bin/awk -v s="$gdk_scale" 'BEGIN { print 1 / s }')
        fi
      fi
    '';

    extraPkgs = pkgs: with pkgs; [
      cacert
      glib
      glib-networking
      gst_all_1.gst-plugins-bad
      gst_all_1.gst-plugins-base
      gst_all_1.gst-plugins-good
      webkitgtk_4_1
    ];

    buildInputs = [ pkgs.makeWrapper ];

    extraInstallCommands = ''
      # Fix the desktop file to point to the correct binary
      install -m 444 -D ${appimageContents}/${name}.desktop $out/share/applications/${pname}.desktop

      # Point Exec at our wrapped binary. Also, upstream says
      # StartupWMClass=bambu-studio, but the window's X11
      # WM_CLASS (niri app-id) is "BambuStudio", so docks and the overview
      # can't match the window to this entry (wrong or missing icon).
      substituteInPlace $out/share/applications/${pname}.desktop \
        --replace-fail "Exec=AppRun" "Exec=$out/bin/${pname}" \
        --replace-fail "StartupWMClass=bambu-studio" "StartupWMClass=BambuStudio"

      # Install icon
      install -m 444 -D ${appimageContents}/${name}.png $out/share/icons/hicolor/512x512/apps/${name}.png
    '';

    meta = {
      description = "BambuStudio";
      homepage = "https://bambulab.com";
      downloadPage = "https://bambulab.com/en/download/studio";
      license = lib.licenses.unfree;
      sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
      platforms = [ "x86_64-linux" ];
    };
  };
in
{
  nixpkgs.config.packageOverrides = {
    bambu-studio = bambu-studio-appimage;
  };

  networking.firewall.extraCommands = ''
    iptables -I INPUT -m pkttype --pkt-type multicast -j ACCEPT
    iptables -A INPUT -m pkttype --pkt-type multicast -j ACCEPT
    iptables -I INPUT -p udp -m udp --match multiport --dports 1990,2021 -j ACCEPT
  '';
}
