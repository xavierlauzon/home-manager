# Shared host-level defaults for sam's workstation hosts (blackhawk, lightning).
# Host-specific values (hostname, displays, network interface) live in
# flake.nix extraSpecialArgs, not here.
{
  config,
  lib,
  pkgs,
  specialArgs,
  ...
}:
with lib; {
  host = {
    home = {
      applications = {
        # blackhawk runs Sunshine to share its screen as a Moonlight host
        # (e.g. the Windows laptop xavie@thebehemoth is the Moonlight client).
        # lightning force-disables this in hostname/lightning/sam.nix — its
        # VAAPI av1_vaapi encoder probe hangs the RX 7900 XTX VCN ring.
        sunshine.enable = true;
      };
    };
  };
}
