# ds41-fast runs as its own user: no wheel, no password, and one ssh key that is
# only accepted over the cable between the two machines. Its start script on
# veriton-1 uses that key to start its half on each.
{ pkgs, ... }:
let
  ds41-fast = pkgs.callPackage ../../../pkgs/ds41-fast { };
in
{
  users.groups.ds41 = { };
  users.users.ds41 = {
    isNormalUser = true;
    group = "ds41";
    home = "/home/ds41";
    openssh.authorizedKeys.keys = [
      ''from="192.168.200.0/24,192.168.201.0/24",no-agent-forwarding,no-port-forwarding,no-X11-forwarding ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM2Fgm8fEkjlEmPD19L8bdPirTVLOlTpFuBr0enYCajg ds41@veriton-1''
    ];
  };

  environment.systemPackages = [ ds41-fast ];
}
