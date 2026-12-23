# Arctis Sound Manager — SteelSeries GG / Sonar replacement for Arctis
# headsets on Linux (https://github.com/loteran/Arctis-Sound-Manager).
#
# Upstream ships a NixOS module, but that is out of reach here: lightning's
# NixOS config lives in xavier's flake. This home-manager module covers the
# whole user-space side (package, daemon, media router, stream guard, tray,
# HRIR seed, PipeWire filter-chain LADSPA path). The two root-only bits —
# udev uaccess rules for the headset and the /usr/lib/ladspa symlink the GUI
# dependency checker scans — live in nixos/arctis-sound-manager.nix.
#
# Do NOT run `asm-setup` on NixOS: it copies read-only store files into
# ~/.config. The seed unit below writes the .setup_done sentinel that stops
# the tray's first-run dialog from offering it.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.host.home.applications.arctis-sound-manager;

  # Build upstream's nix/package.nix straight from the pinned source tree so
  # it shares our nixpkgs (Qt, python, PipeWire) instead of the flake's own pin.
  asm = pkgs.callPackage (inputs.arctis-sound-manager + "/nix/package.nix") { };

  # LADSPA plugins the Sonar EQ / surround filter-chain loads by name:
  #   sc4m_1916 (Smart Volume + mic compressor), plate_1423 (Distance reverb),
  #   gate_1410 (mic noise gate)  -> swh-plugins (pkgs.ladspaPlugins)
  #   librnnoise_ladspa (mic noise cancellation) -> pkgs.rnnoise-plugin
  ladspaPlugins = [
    pkgs.ladspaPlugins
    pkgs.rnnoise-plugin
  ];
  ladspaPath = lib.makeSearchPath "lib/ladspa" ladspaPlugins;

  # Copy-if-absent seeding (upstream module's arctis-firstrun-seed): the
  # default HeSuVi HRIR (without it the filter-chain convolves against nothing
  # and Game/Media are silent) and the .setup_done sentinel.
  seedScript = pkgs.writeShellScript "asm-firstrun-seed" ''
    set -eu
    dest="$HOME/.local/share/pipewire/hrir_hesuvi/hrir.wav"
    [ -e "$dest" ] || install -Dm644 ${asm}/share/arctis-sound-manager/hrir/EAC_Default.wav "$dest"
    flag="$HOME/.config/arctis_manager/.setup_done"
    [ -e "$flag" ] || { mkdir -p "$(dirname "$flag")"; : > "$flag"; }
  '';

  userService =
    extra:
    lib.recursiveUpdate {
      Unit = {
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
      };
      Service = {
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    }
    extra;
in
with lib;
{
  options = {
    host.home.applications.arctis-sound-manager = {
      enable = mkOption {
        default = false;
        type = types.bool;
        description = "Arctis Sound Manager (SteelSeries Arctis headset control over PipeWire).";
      };
      autostartTray = mkOption {
        default = true;
        type = types.bool;
        description = "Launch the system-tray GUI (`asm-gui --systray`) on login.";
      };
    };
  };

  config = mkIf cfg.enable {
    home.packages = [ asm ];

    xdg.desktopEntries.ArctisManager = {
      name = "Arctis Sound Manager";
      genericName = "Arctis headset control";
      comment = "Mixer, Sonar EQ and surround for SteelSeries Arctis headsets";
      # --no-enforce-systemd: bare `asm-gui` tries to rewrite
      # ~/.config/systemd/user/arctis-manager.service before handing off to
      # the running tray instance, which crashes on the read-only HM symlink
      # ("Read-only file system") — the launcher icon would silently do
      # nothing. The unit is owned by this module, so opting out is correct.
      exec = "${asm}/bin/asm-gui --no-enforce-systemd";
      icon = "arctis-manager";
      categories = [ "Audio" "Utility" ];
      terminal = false;
    };

    # Drop-in shadowing the NixOS module's own filter-chain drop-in (same
    # filename, higher-priority ~/.config dir): its Environment= is applied
    # after the unit and would otherwise force LADSPA_PATH back to
    # pipewire's (empty) plugin env, hiding swh-plugins and rnnoise.
    xdg.configFile."systemd/user/filter-chain.service.d/overrides.conf".text = ''
      [Unit]

      [Service]
      Environment="LADSPA_PATH=${ladspaPath}"
    '';

    systemd.user.services = {
      # PipeWire's filter-chain.service comes from the NixOS module in
      # /etc/systemd/user with LADSPA_PATH set to pipewire's own (empty)
      # plugin env. Mirror the system unit here (same content, same pipewire
      # store path on this host) with the Sonar plugins on LADSPA_PATH — the
      # daemon's generated filter-chain configs reference them by name
      # (sc4m_1916, plate_1423, gate_1410, librnnoise_ladspa).
      filter-chain = {
        Unit = {
          Description = "PipeWire filter chain daemon";
          After = [
            "pipewire.service"
            "pipewire-session-manager.service"
          ];
          BindsTo = [ "pipewire.service" ];
        };
        Service = {
          ExecStart = "${pkgs.pipewire}/bin/pipewire -c filter-chain.conf";
          Type = "simple";
          Restart = "on-failure";
          Slice = "session.slice";
          LockPersonality = true;
          MemoryDenyWriteExecute = true;
          NoNewPrivileges = true;
          RestrictNamespaces = true;
          SystemCallArchitectures = "native";
          SystemCallFilter = [ "@system-service" ];
        };
        Install = {
          Also = [ "pipewire.socket" ];
          WantedBy = [ "default.target" ];
        };
      };

      arctis-firstrun-seed = {
        Unit = {
          Description = "Seed default Arctis HRIR + mark setup done (if absent)";
          Before = [
            "filter-chain.service"
            "arctis-manager.service"
          ];
        };
        Service = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${seedScript}";
        };
        Install.WantedBy = [ "default.target" ];
      };

      arctis-manager = userService {
        Unit.Description = "Arctis Sound Manager device daemon";
        Unit.After = [
          "pipewire.service"
          "pipewire-pulse.service"
        ];
        Unit.Wants = [ "pipewire.service" ];
        Service.ExecStart = "${asm}/bin/asm-daemon";
      };

      arctis-video-router = userService {
        Unit.Description = "Arctis Sound Manager media auto-router";
        Unit.After = [
          "pipewire.service"
          "arctis-manager.service"
        ];
        Service.ExecStart = "${asm}/bin/asm-router";
      };

      arctis-stream-guard = userService {
        Unit.Description = "Arctis Sound Manager screen-share stream guard";
        Unit.After = [
          "pipewire.service"
          "arctis-manager.service"
        ];
        Service.ExecStart = "${asm}/bin/asm-stream-guard";
      };
    }
    // optionalAttrs cfg.autostartTray {
      # Named for ArctisManager.desktop, not for the project: a non-sandboxed
      # process's portal app id comes from the unit its cgroup names, and
      # without one the GlobalShortcuts portal refuses the clip shortcut.
      "app-ArctisManager" = userService {
        Unit.Description = "Arctis Sound Manager tray GUI";
        Unit.After = [
          "graphical-session.target"
          "arctis-manager.service"
        ];
        Service.ExecStart = "${asm}/bin/asm-gui --systray --no-enforce-systemd";
      };
    };
  };
}
