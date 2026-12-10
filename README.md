# VpnPortSync for Windows

![Platform: Windows](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D6?logo=windows)
![PowerShell 5.1+](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=powershell&logoColor=white)
![License: MIT](https://img.shields.io/badge/license-MIT-green)

Keeps your **torrent client's listening port** ("port used for incoming connections") matched to
the port your **VPN** forwards to you, automatically, every time the VPN reconnects or your PC restarts.

- **VPNs:** Proton VPN, Private Internet Access (PIA), any VPN that hands out ports with NAT-PMP,
  and VPNs where you reserve a fixed port (AirVPN, Windscribe, TorGuard...).
- **Torrent clients:** qBittorrent, Transmission, BiglyBT, Deluge, uTorrent / BitTorrent Classic.
- **Settings window** with one-click install, or plain command line.

> Successor to [ProtonPortSync for Windows](https://github.com/cjspncr/ProtonPortSync-Windows).
> Upgrading? See [Moving from ProtonPortSync](#moving-from-protonportsync). Your settings and saved login carry over.

---

## How it works

Every check (15–60 s) it asks the **VPN** which port it forwards, asks the **torrent client**
(through its own Web UI / remote-control interface) which port it listens on, and if they differ,
changes the client's port while it keeps running. Nothing is restarted.

### Supported VPNs (`-Provider`)

| Provider | Use it for | How the port is found |
|---|---|---|
| `Auto` *(default)* | Proton VPN app **or** PIA app, even if you switch between them | Each check: PIA if it's connected, otherwise Proton if its adapter is up |
| `Proton` | **Proton VPN app** for Windows | Reads the newest `Port pair N->N` line from Proton's log |
| `PIA` | **Private Internet Access app** | Asks the app with its own `piactl get portforward` command |
| `NatPmp` | A VPN connected **without its app** that supports NAT-PMP, e.g. **Proton through the official WireGuard app** | Asks the VPN gateway for a port and renews it every check (mappings expire after 60 s) |
| `Static` | **AirVPN**, **Windscribe** (ephemeral or static IP), **TorGuard**, any VPN with a port you reserve on their site | You give the port with `-StaticPort` |

Not supported because these services don't offer port forwarding in their apps: NordVPN,
ExpressVPN, Surfshark, CyberGhost, Mullvad (removed in 2023), IVPN (removed in 2023).

### Supported torrent clients (`-Client`)

| Client | Talks to | Default address | Login |
|---|---|---|---|
| `qBittorrent` *(default)* | Web UI API | `http://127.0.0.1:8080` | localhost bypass, user + password, or API key (5.2+) |
| `Transmission` | Remote-access RPC | `http://127.0.0.1:9091` | none, or user + password |
| `BiglyBT` | *BiglyBT Web Remote* plugin (speaks Transmission's RPC) | `http://127.0.0.1:9091` | none, or user + password |
| `Deluge` | Web UI JSON API (WebUi plugin) | `http://127.0.0.1:8112` | Web UI password (default `deluge`) |
| `uTorrent` | Web UI API (also **BitTorrent Classic**) | `http://127.0.0.1:8080` | user + password |

Not covered yet: other clients (e.g. Tixati, PicoTorrent, uTorrent Web) and non-BitTorrent P2P
apps such as Soulseek/Nicotine+ or eMule. Use
their own settings, or `-Provider Static` with a VPN that gives a fixed port and set it once.

## Features

- **Fully automatic.** Runs hidden at every Windows logon and checks on a timer.
- **No restarts.** Changes the port in the running client.
- **Never pushes a stale port.** Only syncs while the VPN is actually connected.
- **Stops the client moving the port itself:** turns off UPnP/NAT-PMP and "random port" where the client's interface allows it.
- **Secrets encrypted** with Windows DPAPI, so only your Windows account on that PC can read them.
- **Ban-safe login backoff.** After a rejected login it waits 60 s, then 120, 240, 480, up to 600 s.
- **Self-cleaning log**, **built-in diagnostics** (`-Diagnose` / **Test**), **zero dependencies** (PowerShell 5.1, built into Windows 10 and 11).

---

## Quick start

1. **Turn on your torrent client's Web UI / remote access** → [Client setup](#client-setup).
2. **Turn on port forwarding in your VPN** and connect → [VPN setup](#vpn-setup).
3. **Install**, with the settings window (easiest) or the command line.

### Install with the settings window

1. Download the repo (**Code → Download ZIP**) and extract it anywhere, e.g. Downloads.
2. Double-click **`VpnPortSync.cmd`** and accept the administrator prompt (needed to create the logon task).
3. Pick your **VPN provider** and **torrent client**, check the Web UI address and login, and
   click **Test** to see what the script finds. Test changes nothing.
4. Click **Install**. The window copies itself and the scripts to
   `%LOCALAPPDATA%\Programs\VpnPortSync`, adds a **VpnPortSync** Start Menu shortcut, saves your
   login encrypted, and starts the sync. You can delete the extracted ZIP afterwards.

To change settings later, open **VpnPortSync** from the Start Menu. Nothing changes until you
click **Apply**, which is only enabled after you edit something; it then saves the settings and
restarts the sync right away. Changing the client fills in that client's default address, and the
login choices change to the ones that client has. The bottom of the window shows the live
`sync.log`; **Uninstall...** removes everything. **Theme** (top right) switches the window between
**System** (follows Windows' light/dark app mode, also while the window is open), **Light** and
**Dark**; it applies immediately and is remembered. If you used ProtonPortSync, the window starts
from its settings and Install replaces it.

> Your Windows account needs to be an administrator. If the admin prompt asks for a *different*
> account's password, the settings and saved login would land in that account, so use the
> command line from your own admin account instead.

### Install from the command line

Put `Sync-VpnPort.ps1` and `Update-VpnPortSync.ps1` somewhere permanent, e.g. `C:\Scripts\VpnPortSync\`
(the task runs the script from there). Then test (changes nothing), with the same options you'll install with:
```powershell
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -Diagnose -Client Deluge
```
and install from PowerShell **as Administrator**:
```powershell
$S = 'C:\Scripts\VpnPortSync\Sync-VpnPort.ps1'

# qBittorrent (localhost bypass) + Proton or PIA app
powershell -ExecutionPolicy Bypass -File $S -Install -IntervalSeconds 15

# Transmission with remote-access login + PIA
powershell -ExecutionPolicy Bypass -File $S -Install -Provider PIA -Client Transmission -ClientUser me

# Deluge + Proton through the WireGuard app (asks for the Web UI password; Enter = 'deluge')
powershell -ExecutionPolicy Bypass -File $S -Install -Provider NatPmp -Client Deluge

# uTorrent (Web UI on alternative port 10000) + AirVPN reserved port 38472
powershell -ExecutionPolicy Bypass -File $S -Install -Client uTorrent -ClientUrl http://127.0.0.1:10000 -ClientUser admin -Provider Static -StaticPort 38472 -AdapterMatch "Eddie|AirVPN"
```
It runs now and at every logon. Watch it in `%LOCALAPPDATA%\VpnPortSync\sync.log`:
```
2026-12-10 16:32:40  VpnPortSync v2.0.0 started (provider Auto, client qBittorrent at http://127.0.0.1:8080, checking every 15 s, login: localhost bypass).
2026-12-10 16:32:40  [PIA] Updated qBittorrent listening port: 11111 -> 52345
2026-12-10 16:33:10  [PIA] In sync: qBittorrent is listening on 52345.
```
> `-ExecutionPolicy Bypass` lets this one unsigned script run without changing Windows'
> script policy for everything else.

---

## Client setup

In every client, also **turn off UPnP / NAT-PMP port forwarding** and **random port on start**:
they fight with the VPN's port. The script turns them off itself where noted.

### qBittorrent
**Tools → Options → Web UI**: check **Web User Interface (Remote control)**, **IP address**
`127.0.0.1`, port `8080`. For the simplest login, check **Bypass authentication for clients on
localhost**; or use the Web UI user name + password, or an **API key** (5.2+, created on the same page).
The script turns off UPnP and random port.

### Transmission
**Edit → Preferences → Remote**: check **Allow remote access**, port `9091`. Optional: **Use
authentication** (then use that user name + password), and **Only allow these IP addresses** →
`127.0.0.1`. The script turns off port forwarding (UPnP/NAT-PMP) and random port.

### BiglyBT
Install the **BiglyBT Web Remote** plugin (**Tools → Plugins → Installation Wizard**, or from
plugins.biglybt.com), then configure it in **Tools → Options → Plugins → BiglyBT Web Remote**
(default port `9091`). If you protect it with a password, use that login here. The script sets
the port and turns off random port; turn off UPnP/NAT-PMP in **Options → Connection** yourself.

### Deluge
**Preferences → Plugins**: enable **WebUi** (port `8112`). The Web UI's password starts as
`deluge`; change it in the Web UI under **Preferences → Interface** and enter it here. If the Web
UI shows **Connection Manager** when you open it, connect it to the local daemon once; the
script also tries to connect it automatically. The script sets both ends of the listen-port range
and turns off random port, UPnP and NAT-PMP.

### uTorrent / BitTorrent Classic
**Options → Preferences → Advanced → Web UI**: check **Enable Web UI**, set a **user name and
password**, and check **Alternative listening port** (e.g. `10000`). Use that port in the address.

> **Why the alternative port matters:** without it, uTorrent's Web UI shares the torrent port.
> Moving the torrent port would then move the Web UI too, and the script would lose contact.
> The script refuses to change the port in that case and says so in `sync.log`.

In **Preferences → Connection**, turn off **UPnP**, **NAT-PMP** and **Randomize port each start**
yourself (the script only sets the port). Test / `-Diagnose` shows their current values.

---

## VPN setup

### Proton VPN (app) → `Auto` or `Proton`
Paid plan. Connect to a **P2P** server (double-arrow icon) with **Port forwarding** turned on in
the app's settings. The script reads the port from `%LOCALAPPDATA%\Proton\Proton VPN\Logs`.

### Private Internet Access (app) → `Auto` or `PIA`
In the PIA app: **Settings → Network → Request Port Forwarding** on, then (re)connect. Not every
region supports it (PIA's US servers don't); with the setting on, the app shows which regions do.
The script calls `C:\Program Files\Private Internet Access\piactl.exe`; if PIA is elsewhere, add
`-PiactlPath "<path>\piactl.exe"`. The PIA app (or its background service, `piactl background enable`) must be running.

### Proton VPN through WireGuard (no Proton app) → `NatPmp`
In your Proton account, **Downloads → WireGuard configuration**: pick a **P2P** server and turn on
**NAT-PMP (port forwarding)** before you create the file. Import it into the WireGuard app and connect.
The script asks Proton's gateway (`10.2.0.1`) for a port every check, which also keeps the port
alive. For another NAT-PMP VPN, give its gateway with `-NatPmpGateway`.

> Don't use `NatPmp` while the **Proton app** is connected. The app already holds the mapping;
> use `Proton` or `Auto` for that.

### AirVPN → `Static`
Client Area → **Forwarded ports**: reserve a port, leave **Local port** blank (same number), TCP & UDP.
Install with `-StaticPort <that port>`.

### Windscribe → `Static`
**My Account → Port Forwarding**. *Ephemeral* port (Pro plan): request one so the **internal** and
**external** port are the same number (use the matching-port option if offered). The client listens
on the internal port but tells peers its own port number, so a mismatch blocks incoming peers. An
ephemeral port lasts 7 days; after renewing on the site, re-run Install with the new port if it
changed. *Static IP* port: permanent.

### TorGuard and others with a fixed port → `Static`
Reserve the port in your account and install with `-StaticPort`.

### `-AdapterMatch` (optional, any provider)
A regular expression matched against network adapter names and descriptions. When set, the
script only syncs while a matching adapter is **Up**. Find the name in **Control Panel → Network
Connections** or with `Get-NetAdapter` while connected. Examples: `"Eddie|AirVPN"`, `"Windscribe"`,
`"wg_proton"` (a WireGuard tunnel is named after its config file).

---

## Usage

| Command | What it does |
|---|---|
| `VpnPortSync.cmd` | Opens the settings window (`VpnPortSync-GUI.ps1`). |
| `Sync-VpnPort.ps1 -Diagnose [options]` | Shows what the provider and client report, the port it would use, and the login. Changes nothing. |
| `Sync-VpnPort.ps1 -Once [options]` | Syncs one time and exits. |
| `Sync-VpnPort.ps1 -Install [options]` | Creates/replaces the logon task and starts it. |
| `Sync-VpnPort.ps1 -Uninstall` | Removes the scheduled task. |
| `Sync-VpnPort.ps1 -ResetCredentials` | Deletes all saved passwords and the API key. |
| `Update-VpnPortSync.ps1 [options]` | Installs a newer version over the current one, keeping your settings. |

### Options

| Parameter | Default | Meaning |
|---|---|---|
| `-Provider` | `Auto` | `Auto`, `Proton`, `PIA`, `NatPmp` or `Static` |
| `-StaticPort` | | `Static` only: your reserved port |
| `-NatPmpGateway` | `10.2.0.1` | `NatPmp` only: the VPN gateway address (Proton's default) |
| `-AdapterMatch` | *(blank)* | Only sync while a matching adapter is Up |
| `-PiactlPath` | *(auto)* | `PIA` only: path to `piactl.exe` |
| `-Client` | `qBittorrent` | `qBittorrent`, `Transmission`, `BiglyBT`, `Deluge` or `uTorrent` |
| `-ClientUrl` | *(client's default)* | Web UI / RPC address, scheme + host + port, no path |
| `-ClientUser` | *(blank)* | Web UI user name. Blank = no login (qBittorrent: localhost bypass). Not used for Deluge. |
| `-ApiKey` | off | qBittorrent only, with `-Install`: prompt for and save an API key |
| `-IntervalSeconds` | `60` | How often to check (`NatPmp` caps it at 45) |
| `-MaxLogDays` | `7` | Delete `sync.log` when its first entry is this old (0 = never) |
| `-MaxLogKB` | `512` | Delete `sync.log` when it's bigger than this (0 = no limit) |

`-QbUrl` / `-QbUser` from ProtonPortSync still work as other names for `-ClientUrl` / `-ClientUser`.
More copy-paste examples: [examples/commands.md](examples/commands.md).

### Passwords

`-Install` asks for a password once when one is needed (`-ClientUser` set, or Deluge) and none is
saved; the window saves it when you Apply. They're stored per client in `%LOCALAPPDATA%\VpnPortSync\`
(`qb-password.txt`, `transmission-password.txt`, `deluge-password.txt`, ...), encrypted with Windows
DPAPI. A saved qBittorrent API key (`qb-apikey.txt`) is used before a password. To change a
password: `-ResetCredentials`, then install again (or just type the new one in the window and Apply).

## Moving from ProtonPortSync

Put the new `Sync-VpnPort.ps1` and `Update-VpnPortSync.ps1` in one folder and run, as **Administrator**:
```powershell
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1
```
It reads your old *Proton qBittorrent Port Sync* task, installs VpnPortSync next to the old
script with the same settings (`-Provider Proton`, `-Client qBittorrent`), copies your saved
password/API key, and removes the old task so the two don't fight. Or just open the settings
window: it starts from the old settings and Install replaces it. Afterwards you can delete
`Sync-ProtonPort.ps1` and `%LOCALAPPDATA%\ProtonPortSync\`.

## Updating

**Window:** extract the new version and double-click its `VpnPortSync.cmd`. It notices the
installed scripts are different and offers **Update**, which installs them with your current settings.

**Command line:** run `Update-VpnPortSync.ps1` as above from the folder with the new files. It keeps
your settings; any option you add (`-Client Deluge`, `-Provider PIA`, `-IntervalSeconds 15`, ...)
changes just that setting. Switching `-Client` without `-ClientUrl` uses the new client's default address.

## Uninstall

**Window:** **Uninstall...** (asks whether to keep the saved logins and log). **Command line:**
```powershell
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -ResetCredentials
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -Uninstall
```
Then delete the script folder and `%LOCALAPPDATA%\VpnPortSync\`.

## Recommended: bind the client to the VPN

Set your client to use only the VPN's network adapter, so that if the VPN drops, torrent traffic
stops instead of leaking over your real IP. With split tunneling most VPN kill switches are off,
so this setting takes their place. Examples: **qBittorrent → Tools → Options → Advanced → Network
interface**; **BiglyBT → Options → Connection → Advanced Network Settings** (or its VPN Helper
plugin). Other clients have similar settings; see their documentation.

## Troubleshooting

| `sync.log` / Test says | Fix |
|---|---|
| *[Proton] Waiting: Proton VPN adapter is not up* | Connect Proton VPN. |
| *[Proton] Waiting: no forwarded port in the Proton VPN logs* | P2P server + Port forwarding on. If still blank, Proton may have changed its log wording; open an issue with `-Diagnose` output. |
| *[PIA] Waiting: port forwarding is off in PIA* | Turn on **Request Port Forwarding**, reconnect. |
| *[PIA] Waiting: this PIA region has no port forwarding* | Pick a region the PIA app marks as supporting port forwarding. |
| *[PIA] Waiting: PIA app is not running* | Start the PIA app, or `piactl background enable`. |
| *[NatPmp] Waiting: no answer from 10.2.0.1* | VPN not connected, config made without NAT-PMP, or not a P2P server. |
| *[NatPmp] ... not authorized* | Re-create the WireGuard config with NAT-PMP turned on. |
| *[Auto] Waiting: neither PIA nor Proton VPN is connected* | Connect one, or choose a provider. |
| *<client> not reachable at ...* | The client isn't running, its Web UI / remote access is off, or the address doesn't match. |
| *qBittorrent refused the request (HTTP 403) using localhost bypass* | Turn on the bypass, or use a password / API key. |
| *... rejected the user name or password* / *refused the login (HTTP 401)* | Fix the login (window: type it and Apply; command line: `-ResetCredentials`, then `-Install` again). |
| *Deluge rejected the Web UI password* | Enter the Web UI password (window: Login → Password). |
| *Deluge Web UI is not connected to a Deluge daemon* | Open the Web UI once and connect it in Connection Manager. |
| *uTorrent's Web UI is on its torrent port* | Set an **Alternative listening port** for the Web UI and use it in the address. |
| A PowerShell window flashes at logon | Normal. That's the hidden task starting. |

## Limitations

- `Proton` depends on the wording of Proton's Windows log; `PIA` depends on `piactl`.
- `Static` can't know when a Windscribe ephemeral port is replaced; re-run Install with the new one.
- Each client is changed through its documented remote interface. Tested against simulations of
  each interface, not yet against every client version.
- Runs only while you're logged in, like the VPN apps and torrent clients.
- Not affiliated with Proton AG, Private Internet Access, AirVPN, Windscribe, TorGuard, or the
  qBittorrent, Transmission, BiglyBT, Deluge or uTorrent/BitTorrent projects.

## License

[MIT](LICENSE)
