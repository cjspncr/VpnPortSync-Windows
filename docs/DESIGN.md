# Design

VpnPortSync for Windows is one PowerShell script (`Sync-VpnPort.ps1`) plus an updater
(`Update-VpnPortSync.ps1`). It grew out of ProtonPortSync 1.2.0: the qBittorrent side is
unchanged, and the Proton-only port lookup became one of several **providers**.

## Goals

1. qBittorrent's listening port always equals the VPN's forwarded port, with no user action.
2. Never apply a port that isn't current.
3. Nothing to install beyond what ships with Windows 10/11.
4. No plain-text secrets; no hammering the Web UI with bad logins.
5. Easy to tell what it's doing (`sync.log`, `-Diagnose`).

## Non-goals

- Linux/macOS.
- Managing the VPN connection, kill switch, or split tunneling.
- Talking NAT-PMP while a VPN **app** already holds the mapping (Proton app, PIA app). A second
  client renewing the same mapping could conflict, so app users get the app-based providers.

## Providers

Every provider answers the same question and returns `Name`, `Up`, `Port`, `Detail`:

| Provider | Up? | Port |
|---|---|---|
| `Proton` | Adapter whose name/description matches `Proton` is Up (unknown if none found) | Last `Port pair N->N` / `Active port: N` in the 5 newest Proton logs, bottom-up |
| `PIA` | `piactl get connectionstate` = `Connected` | `piactl get portforward`: a number, or `Inactive` / `Attempting` / `Failed` / `Unavailable` |
| `NatPmp` | Gateway answers | Mapping response from the gateway |
| `Static` | `-AdapterMatch` adapter Up, or unknown if not set | `-StaticPort` |
| `Auto` | PIA if Connected, else Proton if its adapter is Up | from whichever was picked |

`Up = $null` means "can't tell" and does **not** block the sync; only `$false` does.

`Auto` checks PIA first because piactl gives a definite answer; Proton's adapter check can only
say "unknown" when no adapter is found. `Auto` is decided every cycle, so switching VPNs works
without reinstalling.

### NatPmp (RFC 6886)
UDP to `<gateway>:5351`, big-endian. Each cycle sends a UDP mapping request then a TCP one:
internal port 1, suggested external = last port we got (0 the first time), lifetime 60 s.
This matches Proton's manual-setup guide (`natpmpc -a 1 0 udp 60`, then `tcp`). Asking for
the previous port on renewal keeps the same port across cycles. The interval is capped at 45 s
so the mapping never lapses. The VPN is asked before the qBittorrent login-backoff check,
so renewals continue even while logins are backing off.

`-Diagnose` sends only opcode 0 (public address), which creates no mapping.

### Static
The port can't change, but qBittorrent's can (UPnP, random port, profile reset). With
`-AdapterMatch`, the port is only enforced while the VPN adapter is Up.

## Applying the port
`setPreferences` changes the port in the running qBittorrent instantly, together with
`upnp=false` and `random_port=false`. Editing `qBittorrent.ini` would need a restart.

## Authentication
API key (Bearer header, qBittorrent 5.2+) > user + password (session kept, re-login on 401/403,
one retry) > localhost bypass. Secrets are DPAPI-encrypted (`ConvertFrom-SecureString`).
All requests send a `Referer` matching `-QbUrl` for qBittorrent's CSRF check.

## Login backoff
Auth failures: wait 60 s, then 120, 240, 480, capped at 600 s; reset on success.
"Not reachable" does not back off.

## Scheduling
Task Scheduler, at logon, as the user, hidden; no time limit; `MultipleInstances IgnoreNew`;
3 restarts 1 min apart. One long-running loop keeps the login session, backoff and NAT-PMP
port in memory.

## Migration from ProtonPortSync 1.x
`-Install` copies `qb-password.txt` / `qb-apikey.txt` from `%LOCALAPPDATA%\ProtonPortSync` if the
new folder has none (DPAPI files stay valid for the same user on the same PC) and unregisters the
*Proton qBittorrent Port Sync* task. The updater reads the old task's arguments, sets
`-Provider Proton`, and installs `Sync-VpnPort.ps1` in the old script's folder.

## Settings window (`VpnPortSync-GUI.ps1`)
Windows Forms, so it runs on stock PowerShell 5.1. It holds no settings of its own: it reads them
back from the logon task's command line (the same parsing the updater uses), and **Apply** writes
them by calling `Sync-VpnPort.ps1 -Install` in-process. The task is therefore the single source
of truth for both the window and the command line.

- **Dirty tracking:** a text fingerprint of every control is taken after load/apply; Apply is
  enabled only when the current fingerprint differs (or nothing is installed yet).
- **Login:** the window writes the DPAPI files itself (same format as `Read-Host -AsSecureString`
  in the script), because `-Install` would otherwise prompt on a console nobody sees. Choosing
  password or bypass deletes the API-key file, since a saved key always wins.
- **Elevation:** relaunches itself with UAC on open. This keeps the same account (and so the same
  `%LOCALAPPDATA%` and DPAPI key) only when the user is an administrator.
- **Logic and window are split** at a marker comment, so the logic can be dot-sourced and tested
  without loading Windows Forms.

## Files written

| Path | Purpose |
|---|---|
| `%LOCALAPPDATA%\VpnPortSync\sync.log` | Activity log |
| `%LOCALAPPDATA%\VpnPortSync\qb-password.txt` | DPAPI-encrypted Web UI password (optional) |
| `%LOCALAPPDATA%\VpnPortSync\qb-apikey.txt` | DPAPI-encrypted API key (optional) |
| Task Scheduler: *VPN qBittorrent Port Sync* | Logon task |
| `%LOCALAPPDATA%\Programs\VpnPortSync\` | Installed scripts (window install) |
| Start Menu: *VpnPortSync* | Opens the settings window |

## Known risks

| Risk | Mitigation |
|---|---|
| Proton changes its log wording | Two patterns; `-Diagnose` prints recent "port" lines |
| PIA changes piactl output | Numbers and the four state names come from PIA's open-source CLI (`pia-foss/desktop`) |
| NAT-PMP used alongside a VPN app | Documented; app users should pick `Proton`/`PIA`/`Auto` |
| Windscribe ephemeral port replaced after 7 days | Documented; re-run `-Install -StaticPort` |
| Wrong credentials → Web UI ban | Exponential backoff, capped at 10 min |
