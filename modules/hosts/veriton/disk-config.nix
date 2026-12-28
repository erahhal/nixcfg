# The one internal 2TB NVMe. By node name rather than by id because both
# machines share this file and each has a single drive.
{ ... }:
let
  opts = [ "compress=zstd" "discard=async" "noatime" ];
in
{
  disko.devices.disk.main = {
    device = "/dev/nvme0n1";
    type = "disk";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          priority = 1;
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        root = {
          size = "100%";
          content = {
            type = "btrfs";
            extraArgs = [ "-f" ];
            subvolumes = {
              "/root" = { mountpoint = "/"; mountOptions = opts; };
              "/home" = { mountpoint = "/home"; mountOptions = opts; };
              "/nix" = { mountpoint = "/nix"; mountOptions = opts; };
              # Its own subvolume so a reinstall can keep the weights.
              "/models" = { mountpoint = "/var/lib/genai-models"; mountOptions = opts; };
              "/swap" = { mountpoint = "/swap"; swap.swapfile.size = "16G"; };
            };
          };
        };
      };
    };
  };
}
