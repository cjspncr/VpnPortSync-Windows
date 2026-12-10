# Changelog

All notable changes to this project. Versions follow [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-10
First release.
### VPN providers (`-Provider`, required)
- `Auto`: whichever supported VPN app is connected (PIA or Proton VPN).
- `NatPmp`: built-in NAT-PMP (RFC 6886) client for VPNs used without their app (WireGuard /
  OpenVPN configs with port forwarding). Requests and renews UDP + TCP mappings each check.
- `PIA`: Private Internet Access app, via `piactl get portforward`.
- `Proton`: Proton VPN app, from its log.
- `Static`: a fixed port reserved on the VPN's website (AirVPN, TorGuard, Windscribe, ...).
- `-AdapterMatch`: only sync while a matching network adapter is Up.
### Torrent clients (`-Client`, required)
- BiglyBT (BiglyBT Web Remote plugin), Deluge (WebUi JSON API; connects the Web UI to its daemon
  if needed), qBittorrent (Web UI API v2; localhost bypass, password or API key), Transmission
  (RPC with session-id handshake and optional basic auth), uTorrent / BitTorrent Classic (Web UI
  API with token). The port is changed in the running client; UPnP/NAT-PMP and random port are
  turned off where the interface allows it.
- uTorrent guard: refuses to move the torrent port when the Web UI shares it.
### Everything else
- `VpnPortSync.exe`: one-file launcher with the scripts embedded; opens the settings window
  without a console window, asks for admin rights itself, and is what the Start Menu shortcut
  opens after Install. Built by CI on every push and attached to each published release.
- Logon scheduled task *VpnPortSync* (`-Install` / `-Uninstall`), `-Once`, `-Diagnose`.
- Settings window and installer (`VpnPortSync.cmd`): per-client login choices, Test, Apply
  (enabled only after a change), live log, Uninstall, Update detection, System / Light / Dark theme.
  Test and Apply run in the background so the window stays responsive.
- `Update-VpnPortSync.ps1` installs a new version and keeps the current settings.
- DPAPI-encrypted passwords per client; login backoff 60 → 600 s; client requests time out after 10 s.
- `sync.log` with automatic cleanup by age and size.
