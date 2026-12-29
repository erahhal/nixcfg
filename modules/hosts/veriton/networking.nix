# Two networks: the house LAN, on WiFi or the 10GbE port (NetworkManager), and
# the cable between the two machines on ConnectX-7 (networkd).
#
# The WiFi password is not in this repo. The install copies the installer's own
# saved connection into /etc/NetworkManager/system-connections.
{ linkAddress, ... }:
let
  # EACH QSFP PORT IS TWO INTERFACES (one per PCIe path, ~100Gb/s each), so
  # full speed takes an address on both. The f0 and f1 names are the two
  # physical ports. Both are configured and only the cabled one gets a carrier,
  # so either port works, as long as it is the same one on both machines.
  link = path: subnet: {
    matchConfig.Name = "${path}s0f0np0 ${path}s0f1np1";
    networkConfig = {
      Address = "192.168.${toString subnet}.${toString linkAddress}/24";
      LinkLocalAddressing = "no";
      IPv6AcceptRA = false;
    };
    linkConfig = {
      MTUBytes = "9000";
      RequiredForOnline = "no";
    };
  };
  linkInterfaces = [ "enp1s0f0np0" "enp1s0f1np1" "enP2p1s0f0np0" "enP2p1s0f1np1" ];
in
{
  networking = {
    useNetworkd = true;
    useDHCP = false;
    firewall = {
      enable = true;
      # Nothing is on this cable but the other machine.
      trustedInterfaces = linkInterfaces;
    };
    networkmanager = {
      enable = true;
      unmanaged = map (i: "interface-name:${i}") linkInterfaces;
      # Servers: power saving adds a tenth of a second or more to replies.
      wifi.powersave = false;
    };
  };

  systemd.network = {
    enable = true;
    # networkd only has the cable; NetworkManager-wait-online covers the LAN.
    wait-online.enable = false;
    networks = {
      "10-link-a" = link "enp1" 200;
      "10-link-b" = link "enP2p1" 201;
    };
  };

  networking.hosts = {
    "192.168.200.1" = [ "veriton-1-link" ];
    "192.168.200.2" = [ "veriton-2-link" ];
  };

  services.resolved.enable = true;
}
