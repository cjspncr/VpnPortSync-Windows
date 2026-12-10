# Security

## What this tool stores
- An optional qBittorrent Web UI password and/or API key in `%LOCALAPPDATA%\VpnPortSync\`,
  encrypted with Windows DPAPI (readable only by the same Windows account on the same PC).
- Nothing is sent anywhere except to the qBittorrent Web UI address you configure (default `127.0.0.1`)
  and, with `-Provider NatPmp`, port-mapping requests to the VPN gateway inside the tunnel (default `10.2.0.1`).

## Recommendations
- Bind the qBittorrent Web UI to `127.0.0.1` so it isn't reachable from your network,
  especially if you use **Bypass authentication for clients on localhost**.
- Bind qBittorrent to your VPN's network interface (Tools → Options → Advanced) so torrent
  traffic can't leave outside the VPN if the tunnel drops.
- Never paste your password, API key, or the contents of `qb-*.txt` into an issue.

## Reporting a vulnerability
Please open a GitHub issue **without** sensitive details and ask for a private contact,
or use GitHub's *Report a vulnerability* button if it's enabled on this repository.
