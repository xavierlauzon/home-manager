# NixOS-level prerequisites for Arctis Sound Manager (lightning)
#
# The home-manager module `modules/applications/gui/arctis-sound-manager.nix`
# covers the user-space side (package, daemon, media router, stream guard,
# tray, HRIR seed, filter-chain LADSPA path). The root-only bits below cannot
# be expressed in home-manager:
#
#   1. udev rules granting sam uaccess to the SteelSeries (0x1038) USB/hidraw
#      nodes the headset exposes. Without them ASM cannot open the device.
#   2. /usr/lib/ladspa symlink with the Sonar LADSPA plugins (swh-plugins +
#      rnnoise). ASM's GUI dependency checker scans only FHS dirs and ignores
#      $LADSPA_PATH; without this it falsely reports plate_1423 / rnnoise as
#      missing even though the filter-chain loads them fine.
#
# HOW TO USE: import this file from the NixOS system configuration of the host
# that runs the headset's ASM stack (lightning), e.g.
#
#   imports = [ /path/to/arctis-sound-manager.nix ];
#
# The udev rules match vendor 0x1038 as a whole instead of enumerating Arctis
# PIDs, so they keep working when upstream adds new devices (a superset is the
# safe direction for uaccess on a single-user desktop). Upstream's own
# `nixosModules.default` from the arctis-sound-manager flake input is the
# fuller alternative — it also declares systemd user units, which would
# duplicate the home-manager module above.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  ladspaEnv = pkgs.buildEnv {
    name = "asm-ladspa-plugins";
    paths = [
      pkgs.ladspaPlugins
      pkgs.rnnoise-plugin
    ];
    pathsToLink = [ "/lib/ladspa" ];
  };
in
{
  # --- udev: headset access (USB node + hidraw nodes) ---
  services.udev.extraRules = ''
    SUBSYSTEM=="usb", ATTRS{idVendor}=="1038", MODE="0666", TAG+="uaccess", ATTR{power/control}="on", ATTR{power/persist}="0"
    KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="1038", MODE="0666", TAG+="uaccess"
  '';

  # --- LADSPA plugins where ASM's FHS-only dependency checker looks ---
  systemd.tmpfiles.rules = [
    "L+ /usr/lib/ladspa - - - - ${ladspaEnv}/lib/ladspa"
  ];
}
