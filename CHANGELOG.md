# Changelog

All notable changes to this project. Versions follow [Semantic Versioning](https://semver.org/).
Versions 1.x were released as [ProtonPortSync for Windows](https://github.com/cjspncr/ProtonPortSync-Windows).

## [2.0.0] - 2026-12-10
Renamed to **VpnPortSync for Windows**; supports more VPNs and more torrent clients.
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
- `-Client` with five torrent clients, each through its own remote interface:
  qBittorrent (Web UI API), Transmission (RPC, with the 409 session-id handshake and optional
  basic auth), BiglyBT (BiglyBT Web Remote plugin, Transmission RPC), Deluge (Web UI JSON API;
  connects the Web UI to its daemon if needed) and uTorrent / BitTorrent Classic (Web UI API with
  token). `-ClientUrl` / `-ClientUser` replace `-QbUrl` / `-QbUser`, which remain as aliases.
- uTorrent safety check: refuses to move the torrent port when the Web UI shares it.
- Passwords saved per client; `-ResetCredentials` clears all of them.
- `-NoPrompt` for `-Install` (used by the settings window, which has no console).
- `-AdapterMatch`: only sync while a matching network adapter is Up (any provider).
- Log lines are tagged with the provider, e.g. `[PIA] In sync ...`.
- `-Diagnose` reports per provider (Proton logs, piactl states, NAT-PMP gateway public IP).
### Changed
- Script `Sync-VpnPort.ps1`, updater `Update-VpnPortSync.ps1`, task *VpnPortSync*,
  data folder `%LOCALAPPDATA%\VpnPortSync`.
- `-Install` and `-Uninstall` also remove the older task names (*Proton qBittorrent Port Sync*,
  and *VPN qBittorrent Port Sync* from pre-release builds); `-Install` copies ProtonPortSync's saved password / API key.
- The updater migrates a ProtonPortSync 1.x install in one step and keeps every setting,
  including log limits; options given on its command line override single settings. Switching
  `-Client` without `-ClientUrl` / `-ClientUser` uses the new client's default address and no user name.
- `-Install` stops a running copy before re-registering the task, so new settings take effect at once
  (before, the old copy kept running with the old settings until the next logon).
- Settings window **Theme**: System / Light / Dark, applied instantly and saved in
  `%LOCALAPPDATA%\VpnPortSync\gui.json`. Dark covers the title bar, scroll bars and the Test
  output window; System follows Windows' app mode while the window is open.
- Settings window hides login fields the chosen login doesn't use.
- Settings window stays responsive: Test and Apply run in the background; task status is read
  through Task Scheduler's COM interface instead of Get-ScheduledTask (WMI) and only every 10 s;
  the log view re-reads `sync.log` only when it changed.
- Client requests time out after 10 s (PowerShell's default is 100 s), so a wrong or silent
  address no longer stalls a check or the window's Test for over a minute.
- `NatPmp` caps `-IntervalSeconds` at 45 so the 60 s mapping never lapses.
