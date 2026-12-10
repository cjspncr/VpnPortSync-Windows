# VpnPortSync for Windows

![Platform: Windows](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D6?logo=windows)
![PowerShell 5.1+](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=powershell&logoColor=white)
![License: MIT](https://img.shields.io/badge/license-MIT-green)

Keeps **qBittorrent's listening port** ("Port used for incoming connections") matched to the port
your **VPN** forwards to you, automatically, every time the VPN reconnects or your PC restarts.

Works with **Proton VPN**, **Private Internet Access (PIA)**, any VPN that hands out ports with
**NAT-PMP**, and VPNs where you reserve a **fixed port** on their website (AirVPN, Windscribe,
TorGuard, etc.).

> Successor to [ProtonPortSync for Windows](https://github.com/cjspncr/ProtonPortSync-Windows).
> Upgrading? See [Moving from ProtonPortSync](#moving-from-protonportsync). Your settings and saved login carry over.

---

## Supported VPNs

You choose where the port comes from with `-Provider`:

| Provider | Use it for | How the port is found |
|---|---|---|
| `Auto` *(default)* | Proton VPN app **or** PIA app, even if you switch between them | Each check: PIA if it's connected, otherwise Proton if its adapter is up |
| `Proton` | **Proton VPN app** for Windows | Reads the newest `Port pair N->N` line from Proton's log |
| `PIA` | **Private Internet Access app** | Asks the app with its own `piactl get portforward` command |
| `NatPmp` | A VPN connected **without its app** that supports NAT-PMP, e.g. **Proton through the official WireGuard app** | Asks the VPN gateway for a port and renews it every check (mappings expire after 60 s) |
| `Static` | **AirVPN**, **Windscribe** (ephemeral or static IP), **TorGuard**, any VPN with a port you reserve on their site | You give the port with `-StaticPort`; the script keeps qBittorrent on it |

**Not supported** because these services don't offer port forwarding in their apps: NordVPN,
ExpressVPN, Surfshark, CyberGhost, Mullvad (removed in 2023), IVPN (removed in 2023).

> **Why bother with Static?** The port never changes, but qBittorrent can still drift off it
> (UPnP, "random port at startup", a settings reset, a second profile). Static mode puts it back
> and, with `-AdapterMatch`, only does so while the VPN is up.

## Features

- **Fully automatic.** Runs hidden at every Windows logon and checks on a timer (60 s default, 15 s recommended; NatPmp uses 45 s at most).
- **No restarts.** Changes the port in the running qBittorrent through its Web UI API.
- **Never pushes a stale port.** Only syncs while the VPN is actually connected.
- **Works with split tunneling** (only qBittorrent in the tunnel).
- **Three login options:** localhost bypass, user name + password, or a qBittorrent **API key** (5.2+).
- **Secrets encrypted** with Windows DPAPI, so only your Windows account on that PC can read them.
- **Ban-safe login backoff.** After a rejected login it waits 60 s, then 120, 240, 480, up to 600 s.
- **Self-cleaning log.** `sync.log` is deleted and restarted by age (7 days) or size (512 KB).
- **Built-in diagnostics.** `-Diagnose` shows what it sees without changing anything.
- **Zero dependencies.** Plain PowerShell 5.1, which ships with Windows 10 and 11.

## Requirements

| | |
|---|---|
| OS | Windows 10 or 11 |
| PowerShell | 5.1 (built in) or 7.x |
| VPN | A paid plan with port forwarding on (see [VPN setup](#vpn-setup)) |
| qBittorrent | 4.1+ with **Web UI** enabled (5.2+ for API-key login) |

## Quick start

Set up qBittorrent and your VPN (steps 1 and 3 below), then use either the window or the command line.

## Easiest: the settings window

1. Download the repo (**Code → Download ZIP**) and extract it anywhere, e.g. Downloads.
2. Double-click **`VpnPortSync.cmd`** and accept the administrator prompt (needed to create the logon task).
3. Pick your VPN provider, enter qBittorrent's Web UI address and login, and click **Test** to see
   what the script finds. Test changes nothing.
4. Click **Install**. The window copies itself and the scripts to
   `%LOCALAPPDATA%\Programs\VpnPortSync`, adds a **VpnPortSync** Start Menu shortcut, saves your
   login encrypted, and starts the sync. You can delete the extracted ZIP afterwards.

To change settings later, open **VpnPortSync** from the Start Menu. Nothing changes until you
click **Apply**, which is only enabled after you edit something; it then saves the settings and
restarts the sync right away. The bottom of the window shows the live `sync.log`, and
**Uninstall...** removes everything. If you used ProtonPortSync, the window starts from its
settings and Install replaces it.

> Your Windows account needs to be an administrator. If the admin prompt asks for a *different*
> account's password, the settings and saved login would land in that account, so use the
> command-line install below from your own admin account instead.

## Command-line install

### Steps

### 1. Turn on qBittorrent's Web UI
**Tools → Options → Web UI**
1. Check **Web User Interface (Remote control)**.
2. **IP address:** `127.0.0.1` (only this PC can reach it).
3. **Port:** `8080`.
4. Check **Bypass authentication for clients on localhost**. Simplest option; see [Login options](#login-options) for the others.
5. Click **Apply**.

Also go to **Tools → Options → Connection** and **uncheck** *Use UPnP / NAT-PMP port forwarding
from my router*. It fights with the VPN's port. The script turns it off too.

### 2. Download the scripts
Put `Sync-VpnPort.ps1` and `Update-VpnPortSync.ps1` somewhere permanent, for example
`C:\Scripts\VpnPortSync\`. The scheduled task runs the script from there, so don't move it later.

### 3. Set up your VPN's port forwarding
See [VPN setup](#vpn-setup) for your provider, then connect.

### 4. Test it (changes nothing)
```powershell
# Proton or PIA app
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -Diagnose

# Other providers: add the same options you'll install with
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -Diagnose -Provider NatPmp
```
Check that **"port the script would use"** matches the port your VPN shows.

### 5. Install
Open PowerShell **as Administrator** and run the line for your VPN:
```powershell
# Proton VPN app or PIA app
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -Install -IntervalSeconds 15

# Proton through the WireGuard app (NAT-PMP)
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -Install -Provider NatPmp

# AirVPN with reserved port 38472, only while the AirVPN (Eddie) adapter is up
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -Install -Provider Static -StaticPort 38472 -AdapterMatch "Eddie|AirVPN"
```
It runs now and at every logon. Watch it in `%LOCALAPPDATA%\VpnPortSync\sync.log`:
```
2026-12-10 16:32:40  VpnPortSync v2.0.0 started (provider Auto, checking every 15 s, login: localhost bypass).
2026-12-10 16:32:40  [PIA] Updated qBittorrent listening port: 11111 -> 52345
2026-12-10 16:33:10  [PIA] In sync: qBittorrent is listening on 52345.
```

> `-ExecutionPolicy Bypass` lets this one unsigned script run without changing Windows'
> script policy for everything else.

## VPN setup

### Proton VPN (app) → `Auto` or `Proton`
Paid plan. Connect to a **P2P** server (double-arrow icon) with **Port forwarding** turned on in
the app's settings. The script reads the port from `%LOCALAPPDATA%\Proton\Proton VPN\Logs`.

### Private Internet Access (app) → `Auto` or `PIA`
In the PIA app: **Settings → Network → Request Port Forwarding** on, then (re)connect.
Not every region supports it (PIA's US servers don't); with the setting on, the app shows which regions do. The script calls
`C:\Program Files\Private Internet Access\piactl.exe`; if PIA is elsewhere, add `-PiactlPath "<path>\piactl.exe"`.
The PIA app (or its background service, `piactl background enable`) must be running.

### Proton VPN through WireGuard (no Proton app) → `NatPmp`
In your Proton account, **Downloads → WireGuard configuration**: pick a **P2P** server and turn on
**NAT-PMP (port forwarding)** before you create the file. Import it into the WireGuard app and connect.
The script asks Proton's gateway (`10.2.0.1`) for a port every check, which also keeps the
port alive. For another NAT-PMP VPN, give its gateway with `-NatPmpGateway`.

> Don't use `NatPmp` while the **Proton app** is connected. The app already holds the mapping;
> use `Proton` or `Auto` for that.

### AirVPN → `Static`
Client Area → **Forwarded ports**: reserve a port, leave **Local port** blank (same number), TCP & UDP.
Install with `-StaticPort <that port>`.

### Windscribe → `Static`
**My Account → Port Forwarding**. *Ephemeral* port (Pro plan): request one so the **internal** and
**external** port are the same number (use the matching-port option if offered). qBittorrent
listens on the internal port but tells peers that number, so a mismatch blocks incoming peers. It lasts 7 days, so after renewing on the site,
re-run `-Install` with the new port if it changed. *Static IP* port: permanent.

### TorGuard and others with a fixed port → `Static`
Reserve the port in your account and install with `-StaticPort`.

### `-AdapterMatch` (optional, any provider)
A regular expression matched against network adapter names and descriptions. When set, the
script only syncs while a matching adapter is **Up**. Find the name in **Control Panel → Network
Connections** or with `Get-NetAdapter` while connected. Examples: `"Eddie|AirVPN"`, `"Windscribe"`,
`"wg_proton"` (a WireGuard tunnel is named after its config file).

## Usage

| Command | What it does |
|---|---|
| `Sync-VpnPort.ps1 -Diagnose [-Provider ...]` | Shows what each provider sees, the port it would use, qBittorrent's port and login method. Changes nothing. |
| `Sync-VpnPort.ps1 -Once [options]` | Syncs one time and exits. |
| `Sync-VpnPort.ps1 -Install [options]` | Creates/replaces the logon task and starts it. |
| `Sync-VpnPort.ps1 -Uninstall` | Removes the scheduled task. |
| `Sync-VpnPort.ps1 -ResetCredentials` | Deletes the saved password and API key. |
| `Update-VpnPortSync.ps1 [options]` | Installs a newer version over the current one, keeping your settings. |
| `VpnPortSync.cmd` | Opens the settings window (`VpnPortSync-GUI.ps1`). |

### Options

| Parameter | Default | Meaning |
|---|---|---|
| `-Provider` | `Auto` | `Auto`, `Proton`, `PIA`, `NatPmp` or `Static` |
| `-StaticPort` | | `Static` only: your reserved port |
| `-NatPmpGateway` | `10.2.0.1` | `NatPmp` only: the VPN gateway address (Proton's default) |
| `-AdapterMatch` | *(blank)* | Only sync while a matching adapter is Up |
| `-PiactlPath` | *(auto)* | `PIA` only: path to `piactl.exe` |
| `-QbUrl` | `http://127.0.0.1:8080` | qBittorrent Web UI address |
| `-QbUser` | *(blank)* | Web UI user name. Blank = localhost bypass. |
| `-ApiKey` | off | With `-Install`: prompt for and save an API key |
| `-IntervalSeconds` | `60` | How often to check (`NatPmp` caps it at 45) |
| `-MaxLogDays` | `7` | Delete `sync.log` when its first entry is this old (0 = never) |
| `-MaxLogKB` | `512` | Delete `sync.log` when it's bigger than this (0 = no limit) |

More copy-paste examples: [examples/commands.md](examples/commands.md).

## Login options

The script uses the first one that applies:

1. **API key** (qBittorrent 5.2+). Create one in **Tools → Options → Web UI**, then
   `-Install -ApiKey` and paste it when asked.
2. **User name + password.** `-Install -QbUser admin` asks for the password once and saves it encrypted.
3. **Localhost bypass.** No credentials. Safe only when the Web UI IP address is `127.0.0.1`.

Saved secrets live in `%LOCALAPPDATA%\VpnPortSync\`, encrypted with Windows DPAPI.
Remove them with `-ResetCredentials`.

## Moving from ProtonPortSync

Put the new `Sync-VpnPort.ps1` and `Update-VpnPortSync.ps1` in one folder and run, as **Administrator**:
```powershell
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1
```
It reads your old *Proton qBittorrent Port Sync* task, installs VpnPortSync next to the old
script with the same settings and `-Provider Proton`, copies your saved password/API key, and
removes the old task so the two don't fight. Add `-Provider Auto` to that command if you also use PIA.
Afterwards you can delete `Sync-ProtonPort.ps1` and `%LOCALAPPDATA%\ProtonPortSync\`.

## Updating

**Window:** extract the new version and double-click its `VpnPortSync.cmd`. It notices the
installed scripts are different and offers **Update**, which installs them with your current settings.

**Command line:** same command as above, from the folder with the new files. It keeps your settings; any option you
add (`-Provider PIA`, `-IntervalSeconds 15`, ...) changes just that setting.

## Uninstall

```powershell
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -ResetCredentials
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -Uninstall
```
Then delete the script folder and `%LOCALAPPDATA%\VpnPortSync\`.

## Recommended: bind qBittorrent to the VPN

**qBittorrent → Tools → Options → Advanced → Network interface** → pick your VPN's adapter
(`ProtonVPN`, the WireGuard tunnel name, `Eddie`, etc.). If the VPN drops, torrent traffic stops
instead of leaking over your real IP. With split tunneling most VPN kill switches are off, so this
setting takes their place.

## Troubleshooting

| `sync.log` / `-Diagnose` says | Fix |
|---|---|
| *[Proton] Waiting: Proton VPN adapter is not up* | Connect Proton VPN. |
| *[Proton] Waiting: no forwarded port in the Proton VPN logs* | P2P server + Port forwarding on. If still blank, Proton may have changed its log wording; open an issue with `-Diagnose` output. |
| *[PIA] Waiting: port forwarding is off in PIA* | Turn on **Request Port Forwarding**, reconnect. |
| *[PIA] Waiting: this PIA region has no port forwarding* | Pick a region the PIA app marks as supporting port forwarding. |
| *[PIA] Waiting: PIA app is not running* | Start the PIA app, or `piactl background enable`. |
| *[NatPmp] Waiting: no answer from 10.2.0.1* | VPN not connected, config made without NAT-PMP, or not a P2P server. |
| *[NatPmp] ... not authorized* | Re-create the WireGuard config with NAT-PMP turned on. |
| *[Auto] Waiting: neither PIA nor Proton VPN is connected* | Connect one, or choose a provider with `-Provider`. |
| *Web UI not reachable* | qBittorrent isn't running, the Web UI is off, or `-QbUrl` doesn't match. |
| *refused the request (HTTP 403) using localhost bypass* | Turn on the bypass, or install with `-QbUser` / `-ApiKey`. |
| *rejected the user name or password* | `-ResetCredentials`, then `-Install -QbUser <name>` again. |
| A PowerShell window flashes at logon | Normal. That's the hidden task starting. |

## How it works

Each check: ask the provider whether the VPN is up and which port it forwards → read
qBittorrent's `listen_port` from `/api/v2/app/preferences` → if different, send
`/api/v2/app/setPreferences` with the new port, `upnp=false`, `random_port=false`.
Details: [docs/DESIGN.md](docs/DESIGN.md).

## Limitations

- `Proton` depends on the wording of Proton's Windows log; `PIA` depends on `piactl`.
- `Static` can't know when a Windscribe ephemeral port is replaced; re-run `-Install` with the new one.
- Runs only while you're logged in, like the VPN apps and qBittorrent.
- Not affiliated with Proton AG, Private Internet Access, AirVPN, Windscribe, TorGuard or the qBittorrent project.

## License

[MIT](LICENSE)
