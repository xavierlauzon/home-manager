# Shared sam workstation host config. Both blackhawk and lightning import the
# same module; host-specific values (hostname, displays, network interface)
# live in flake.nix extraSpecialArgs and hostname/<host>/default.nix.
{
  config,
  lib,
  pkgs,
  specialArgs,
  ...
}: {
  imports = [
    ../../user/sam/host-common.nix
  ];

  host.home.applications.obsidian.enable = true;

  # SteelSeries GG replacement for sam's Arctis headset (War Thunder Sonar
  # preset lives here). Root-level udev rules + /usr/lib/ladspa symlink are
  # in nixos/arctis-sound-manager.nix — lightning's NixOS config is xavier's.
  host.home.applications.arctis-sound-manager.enable = true;

  # Sunshine is NOT used on lightning. `user/sam/host-default.nix` enables it for
  # the shared workstation profile, but here its VAAPI encoder probe selects
  # av1_vaapi on the RX 7900 XTX (VCN4), which wedges the GPU (UTCL2 mapping
  # faults on VCNU1 -> ring timeouts -> GPU reset -> VRAM lost), so Hyprland's
  # watchdog aborts the compositor right after login. Keep it off on this host.
  host.home.applications.sunshine.enable = lib.mkForce false;
}
