# Design

VpnPortSync for Windows is one PowerShell script (`Sync-VpnPort.ps1`) plus an updater
(`Update-VpnPortSync.ps1`), plus a settings window. It grew out of ProtonPortSync 1.2.0: the
Proton-only port lookup became one of several **VPN providers**, and the qBittorrent code became
one of several **client modules**.

## Goals

1. The torrent client's listening port always equals the VPN's forwarded port, with no user action.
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
so the mapping never lapses. The VPN is asked before the client login-backoff check,
so renewals continue even while logins are backing off.

`-Diagnose` sends only opcode 0 (public address), which creates no mapping.

### Static
The port can't change, but the client's can (UPnP, random port, profile reset). With
`-AdapterMatch`, the port is only enforced while the VPN adapter is Up.

## Torrent clients
Each client module exposes `Get-<Client>Port`, `Set-<Client>Port` and `Get-<Client>Info`; a
dispatcher calls the one named by `-Client`. All of them change the port in the **running**
client through its own remote interface, because editing a client's config file would need a
restart and race with the client's own writes. Login failures are thrown as `AUTH: ...` so the
shared backoff applies; anything else is treated as "not reachable" and retried next cycle.

| Client | Interface | Read | Write | Login |
|---|---|---|---|---|
| qBittorrent | `/api/v2/app/preferences` | `listen_port` | `setPreferences` `listen_port`, `upnp=false`, `random_port=false` | API key (Bearer) > user + password (cookie, re-login once on 401/403) > localhost bypass; `Referer` header for its CSRF check |
| Transmission | POST `/transmission/rpc` | `session-get` `peer-port` | `session-set` `peer-port`, `peer-port-random-on-start=false`, `port-forwarding-enabled=false` | optional HTTP basic auth; HTTP 409 returns `X-Transmission-Session-Id`, which is stored and the call retried |
| BiglyBT | same as Transmission (BiglyBT Web Remote plugin) | same | `peer-port` sets BiglyBT's TCP and UDP ports; unknown keys are ignored | same |
| Deluge | POST `/json` (JSON-RPC v1) | `core.get_config_value listen_ports` | `core.set_config` `listen_ports=[p,p]`, `random_port`, `upnp`, `natpmp` = false | `auth.login` (cookie; default password `deluge`); `web.connected` / `web.get_hosts` / `web.connect` if the Web UI isn't attached to a daemon; re-login once on error code 1 |
| uTorrent | GET `/gui/?token=...` | `action=getsettings` `bind_port` | `action=setsetting&s=bind_port&v=p` | HTTP basic auth + token from `/gui/token.html` tied to the `GUID` cookie; new token once on HTTP 400 |

The old `-QbUrl` / `-QbUser` names are kept as parameter aliases, so tasks written by
ProtonPortSync and early 2.0 builds still run.

**uTorrent guard.** uTorrent's Web UI listens on the torrent port unless an "alternative
listening port" is set. If the Web UI port in `-ClientUrl` equals the current `bind_port`, the
script refuses to change it, because doing so would move the Web UI and cut the script off.

**Turning off UPnP / random port** is done where the interface allows it. uTorrent's boolean
setting format through `setsetting` isn't documented consistently, so for uTorrent the script only
sets `bind_port` and `-Diagnose` reports the UPnP / NAT-PMP / random-port values for the user to fix.

Responses are read through `Get-ResponseText` because PowerShell 7 returns bytes, not a string,
when a server omits `Content-Type`.

## Secrets
DPAPI-encrypted (`ConvertFrom-SecureString`), one file per client: `qb-password.txt` (the 1.x name,
so upgrades find it), `transmission-password.txt`, `biglybt-password.txt`, `deluge-password.txt`,
`utorrent-password.txt`, plus `qb-apikey.txt`. `-Install -NoPrompt` never asks at the console; the
settings window uses it and writes the files itself.

## Login backoff
Auth failures: wait 60 s, then 120, 240, 480, capped at 600 s; reset on success.
"Not reachable" does not back off.

## Scheduling
Task Scheduler, at logon, as the user, hidden; no time limit; `MultipleInstances IgnoreNew`;
3 restarts 1 min apart. One long-running loop keeps the login session, backoff and NAT-PMP
port in memory.

## Migration
`-Install` copies `qb-password.txt` / `qb-apikey.txt` from `%LOCALAPPDATA%\ProtonPortSync` if the
new folder has none (DPAPI files stay valid for the same user on the same PC) and unregisters the
older tasks (*Proton qBittorrent Port Sync* from 1.x, *VPN qBittorrent Port Sync* from 2.0
pre-release builds). The updater and the window read whichever task exists, newest name first;
from 1.x they set `-Provider Proton -Client qBittorrent`. Switching `-Client` in the updater drops
the old address and user name unless new ones are given.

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
- **Responsiveness:** Test and Apply run `Sync-VpnPort.ps1` in a separate runspace
  (`Start-SyncJob`), polled by a 150 ms timer, so the window never blocks on the network or Task
  Scheduler. Task state comes from the `Schedule.Service` COM object (milliseconds) rather than
  `Get-ScheduledTask` (WMI, a large part of a second per call), checked every 10 s; the log view
  checks `sync.log`'s size and timestamp every 2 s and re-reads it only when they change.
- **Theme:** Windows Forms has no dark mode, so colors are set per control (light = `Color.Empty`,
  i.e. normal Windows colors). The title bar uses `DwmSetWindowAttribute` (attribute 20, or 19
  on older Windows 10) and multi-line text boxes use `SetWindowTheme(..., "DarkMode_Explorer")`
  for dark scroll bars; that small P/Invoke is compiled only the first time dark is used, so light
  mode starts no slower. *System* reads `AppsUseLightTheme` under
  `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize` and re-checks every 10 s.
  The choice lives in `gui.json`, not in the task, because it isn't a sync setting.
- **Logic and window are split** at a marker comment, so the logic can be dot-sourced and tested
  without loading Windows Forms.

## Files written

| Path | Purpose |
|---|---|
| `%LOCALAPPDATA%\VpnPortSync\sync.log` | Activity log |
| `%LOCALAPPDATA%\VpnPortSync\<client>-password.txt` | DPAPI-encrypted Web UI password per client (optional; qBittorrent's is `qb-password.txt`) |
| `%LOCALAPPDATA%\VpnPortSync\qb-apikey.txt` | DPAPI-encrypted API key (optional) |
| Task Scheduler: *VpnPortSync* | Logon task |
| `%LOCALAPPDATA%\Programs\VpnPortSync\` | Installed scripts (window install) |
| Start Menu: *VpnPortSync* | Opens the settings window |
| `%LOCALAPPDATA%\VpnPortSync\gui.json` | Settings window theme |

## Known risks

| Risk | Mitigation |
|---|---|
| Proton changes its log wording | Two patterns; `-Diagnose` prints recent "port" lines |
| PIA changes piactl output | Numbers and the four state names come from PIA's open-source CLI (`pia-foss/desktop`) |
| NAT-PMP used alongside a VPN app | Documented; app users should pick `Proton`/`PIA`/`Auto` |
| Windscribe ephemeral port replaced after 7 days | Documented; re-run `-Install -StaticPort` |
| Wrong credentials → Web UI ban | Exponential backoff, capped at 10 min |
| A client changes its remote API | Each module is small and isolated; Test / `-Diagnose` shows the client's answer |
| uTorrent Web UI shares the torrent port | Guard refuses the change and explains the fix |
