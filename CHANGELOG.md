# Changelog

All notable changes to this project. Versions follow [Semantic Versioning](https://semver.org/).
Versions 1.x were released as [ProtonPortSync for Windows](https://github.com/cjspncr/ProtonPortSync-Windows).

## [2.0.0] - 2026-12-10
Renamed to **VpnPortSync for Windows**; supports more than Proton VPN.
### Added
- `-Provider` with five sources for the forwarded port:
  - `Proton`: Proton VPN app log (the 1.x behavior).
  - `PIA`: Private Internet Access app, via `piactl get portforward` (`-PiactlPath` to override).
  - `NatPmp`: built-in NAT-PMP (RFC 6886) client for VPNs used without their app, e.g. Proton
    through WireGuard. Requests and renews UDP + TCP mappings each check (`-NatPmpGateway`, default `10.2.0.1`).
  - `Static`: a fixed port reserved on the VPN's website (AirVPN, Windscribe, TorGuard) via `-StaticPort`.
  - `Auto` (default): PIA if connected, otherwise Proton.
- **Settings window and installer** (`VpnPortSync.cmd` → `VpnPortSync-GUI.ps1`, Windows Forms, no
  dependencies). Loads the settings in use, enables **Apply** only after a change, validates input,
  installs to `%LOCALAPPDATA%\Programs\VpnPortSync` with a Start Menu shortcut, saves the login
  encrypted, has **Test** (runs `-Diagnose` with the window's settings), a live `sync.log` view, and **Uninstall**.
- `-AdapterMatch`: only sync while a matching network adapter is Up (any provider).
- Log lines are tagged with the provider, e.g. `[PIA] In sync ...`.
- `-Diagnose` reports per provider (Proton logs, piactl states, NAT-PMP gateway public IP).
### Changed
- Script `Sync-VpnPort.ps1`, updater `Update-VpnPortSync.ps1`, task *VPN qBittorrent Port Sync*,
  data folder `%LOCALAPPDATA%\VpnPortSync`.
- `-Install` removes the old *Proton qBittorrent Port Sync* task and copies its saved password / API key.
- The updater migrates a ProtonPortSync 1.x install in one step and keeps every setting,
  including log limits; options given on its command line override single settings.
- `-Install` stops a running copy before re-registering the task, so new settings take effect at once
  (before, the old copy kept running with the old settings until the next logon).
- `NatPmp` caps `-IntervalSeconds` at 45 so the 60 s mapping never lapses.
