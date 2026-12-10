# VpnPortSync for Windows

![Platform: Windows](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D6?logo=windows)
![PowerShell 5.1+](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=powershell&logoColor=white)
![License: MIT](https://img.shields.io/badge/license-MIT-green)

Keeps your **torrent client's listening port** matched to the port your **VPN** forwards to you,
automatically, every time the VPN reconnects or your PC restarts. Pick any supported VPN with any
supported client; there's no built-in favorite.

| VPNs | Torrent clients |
|---|---|
| AirVPN, PIA, Proton VPN, TorGuard, Windscribe, and any VPN that supports NAT-PMP | BiglyBT, Deluge, qBittorrent, Transmission, uTorrent / BitTorrent Classic |

Comes as one **VpnPortSync.exe** that opens a settings window and installs everything, or use the
scripts from the **command line**.

---

## Why

Port forwarding through a VPN lets other peers connect to you, which means more peers and better
speeds. But many VPNs hand out a **different port on each connection**, and the torrent client
keeps listening on the old one until someone changes it by hand. VpnPortSync does that for you.

## How it works

Every check (15–60 s) it asks the **VPN** which port it forwards, asks the **torrent client**
(through its own Web UI / remote-control interface) which port it listens on, and if they differ,
changes the client's port while it keeps running. Nothing is restarted.

### VPN providers (`-Provider`)

How your VPN reports its forwarded port decides which provider to pick:

| Provider | Use it for | How the port is found |
|---|---|---|
| `Auto` | Whichever supported VPN **app** is connected (PIA or Proton VPN), even if you switch between them | Checks the PIA app, then the Proton VPN app, every time |
| `NatPmp` | A VPN used **without its app** that supports NAT-PMP, e.g. a WireGuard or OpenVPN config with port forwarding on | Asks the VPN's gateway for a port and keeps renewing it (mappings expire after 60 s) |
| `PIA` | **Private Internet Access** app | Asks the app with its own `piactl` command |
| `Proton` | **Proton VPN** app | Reads the port from the app's log |
| `Static` | **AirVPN**, **TorGuard**, **Windscribe**, and any VPN where you reserve a fixed port on their website | You enter the port |

Not supported because these services don't offer port forwarding in their apps: CyberGhost,
ExpressVPN, IVPN (removed in 2023), Mullvad (removed in 2023), NordVPN, Surfshark.

### Torrent clients (`-Client`)

| Client | Talks to | Default address | Login |
|---|---|---|---|
| `BiglyBT` | *BiglyBT Web Remote* plugin (Transmission-style RPC) | `http://127.0.0.1:9091` | none, or user + password |
| `Deluge` | WebUi plugin (JSON API) | `http://127.0.0.1:8112` | Web UI password (Deluge's default is `deluge`) |
| `qBittorrent` | Web UI (API v2) | `http://127.0.0.1:8080` | localhost bypass, user + password, or API key (5.2+) |
| `Transmission` | Remote access (RPC) | `http://127.0.0.1:9091` | none, or user + password |
| `uTorrent` | Web UI (also **BitTorrent Classic**) | `http://127.0.0.1:8080` | user + password |

Not covered yet: other clients (e.g. PicoTorrent, Tixati, uTorrent Web) and non-BitTorrent P2P
apps such as eMule or Soulseek/Nicotine+.

## Features

- **Fully automatic.** Runs hidden at every Windows logon and checks on a timer.
- **No restarts.** Changes the port in the running client.
- **Never pushes a stale port.** Only syncs while the VPN is actually connected.
- **Stops the client moving the port itself:** turns off UPnP/NAT-PMP and "random port" where the client's interface allows it.
- **Secrets encrypted** with Windows DPAPI, so only your Windows account on that PC can read them.
- **Ban-safe login backoff.** After a rejected login it waits 60 s, then 120, 240, 480, up to 600 s.
- **Self-cleaning log**, **built-in diagnostics** (Test / `-Diagnose`), **zero dependencies** (PowerShell 5.1, built into Windows 10 and 11).

---

## Quick start

1. **Turn on your torrent client's Web UI / remote access** → [Client setup](#client-setup).
2. **Turn on port forwarding in your VPN** and connect → [VPN setup](#vpn-setup).
3. **Install** with the settings window (easiest) or the command line.

### Install with the settings window

1. Get **`VpnPortSync.exe`** from the **Releases** page (or build it, see [Building the exe](#building-the-exe)).
   Without the exe: download the repo (**Code → Download ZIP**), extract it, and use **`VpnPortSync.cmd`** instead.
2. Double-click it and accept the administrator prompt (needed to create the logon task).
3. Choose your **VPN provider** and **torrent client**. The client's default address fills in, and
   the login choices change to the ones that client has. Click **Test** to see what the script
   finds; Test changes nothing.
4. Click **Install**. The window copies the exe and the scripts to
   `%LOCALAPPDATA%\Programs\VpnPortSync`, adds a **VpnPortSync** Start Menu shortcut, saves your
   login encrypted, and starts the sync. You can delete the download afterwards.

> **"Windows protected your PC"?** The exe isn't code-signed (signing certificates cost money),
> so SmartScreen may warn the first time. Click **More info → Run anyway**. The exe only opens
> the settings window; its source is `launcher/VpnPortSync.cs`, and the scripts it carries are
> the same files as in this repo.

To change settings later, open **VpnPortSync** from the Start Menu. Nothing changes until you
click **Apply**, which is only enabled after you edit something; it then saves the settings and
restarts the sync right away. The bottom of the window shows the live `sync.log`;
**Uninstall...** removes everything. **Theme** (top right) switches the window between **System**
(follows Windows' light/dark app mode), **Light** and **Dark**; it applies immediately and is remembered.

> Your Windows account needs to be an administrator. If the admin prompt asks for a *different*
> account's password, the settings and saved login would land in that account, so use the
> command line from your own admin account instead.

### Install from the command line

Put `Sync-VpnPort.ps1` and `Update-VpnPortSync.ps1` somewhere permanent, e.g. `C:\Scripts\VpnPortSync\`
(the task runs the script from there). `-Provider` and `-Client` are both required. Test first
(changes nothing), with the same options you'll install with:
```powershell
$S = 'C:\Scripts\VpnPortSync\Sync-VpnPort.ps1'
powershell -ExecutionPolicy Bypass -File $S -Diagnose -Provider PIA -Client Deluge
```
Then install from PowerShell **as Administrator**. Some combinations:
```powershell
# AirVPN reserved port 38472 + BiglyBT, only while the AirVPN (Eddie) adapter is up
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Static -StaticPort 38472 -Client BiglyBT -AdapterMatch "Eddie|AirVPN"

# WireGuard config with NAT-PMP + Deluge (asks for the Web UI password; Enter = 'deluge')
powershell -ExecutionPolicy Bypass -File $S -Install -Provider NatPmp -NatPmpGateway 10.2.0.1 -Client Deluge

# PIA app + Transmission with remote-access login
powershell -ExecutionPolicy Bypass -File $S -Install -Provider PIA -Client Transmission -ClientUser me

# Proton VPN app + qBittorrent with localhost bypass, checking every 15 s
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Proton -Client qBittorrent -IntervalSeconds 15

# Windscribe port 25252 + uTorrent (Web UI on alternative port 10000)
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Static -StaticPort 25252 -Client uTorrent -ClientUrl http://127.0.0.1:10000 -ClientUser admin
```
It runs now and at every logon. Watch it in `%LOCALAPPDATA%\VpnPortSync\sync.log`:
```
2026-12-10 16:32:40  VpnPortSync v1.0.0 started (provider PIA, client Transmission at http://127.0.0.1:9091, checking every 15 s, login: user + password).
2026-12-10 16:32:40  [PIA] Updated Transmission listening port: 51413 -> 52345
2026-12-10 16:33:10  [PIA] In sync: Transmission is listening on 52345.
```
> `-ExecutionPolicy Bypass` lets this one unsigned script run without changing Windows'
> script policy for everything else.

---

## Client setup

In every client, also **turn off UPnP / NAT-PMP port forwarding** and **random port on start**:
they fight with the VPN's port. The script turns them off itself where noted.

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

### qBittorrent
**Tools → Options → Web UI**: check **Web User Interface (Remote control)**, **IP address**
`127.0.0.1`, port `8080`. For the simplest login, check **Bypass authentication for clients on
localhost**; or use the Web UI user name + password, or an **API key** (5.2+, created on the same page).
The script turns off UPnP and random port.

### Transmission
**Edit → Preferences → Remote**: check **Allow remote access**, port `9091`. Optional: **Use
authentication** (then use that user name + password), and **Only allow these IP addresses** →
`127.0.0.1`. The script turns off port forwarding (UPnP/NAT-PMP) and random port.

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

### AirVPN → `Static`
Client Area → **Forwarded ports**: reserve a port, leave **Local port** blank (same number), TCP & UDP.
Use that port as the static port.

### NAT-PMP without the VPN's app → `NatPmp`
Some VPNs let you download a WireGuard or OpenVPN config with port forwarding (NAT-PMP) turned on
and use it in the official WireGuard / OpenVPN app. Make the config on a server that allows P2P,
with port forwarding enabled, then connect. Give the script the **gateway address** from your
VPN's port-forwarding instructions with `-NatPmpGateway` (default `10.2.0.1`, the address Proton VPN
uses). The script asks that gateway for a port every check, which also keeps the port alive.

> Don't use `NatPmp` while the VPN's own **app** is connected and already holding a forwarded
> port; pick that app's provider instead.

### Private Internet Access (app) → `PIA` or `Auto`
In the PIA app: **Settings → Network → Request Port Forwarding** on, then (re)connect. Not every
region supports it (PIA's US servers don't); with the setting on, the app shows which regions do.
The script calls `C:\Program Files\Private Internet Access\piactl.exe`; if PIA is elsewhere, add
`-PiactlPath "<path>\piactl.exe"`. The PIA app (or its background service, `piactl background enable`) must be running.

### Proton VPN (app) → `Proton` or `Auto`
Paid plan. Connect to a **P2P** server (double-arrow icon) with **Port forwarding** turned on in
the app's settings. The script reads the port from `%LOCALAPPDATA%\Proton\Proton VPN\Logs`.

### TorGuard and other fixed-port VPNs → `Static`
Reserve the port in your account and use it as the static port.

### Windscribe → `Static`
**My Account → Port Forwarding**. *Ephemeral* port (Pro plan): request one so the **internal** and
**external** port are the same number (use the matching-port option if offered). The client listens
on the internal port but tells peers its own port number, so a mismatch blocks incoming peers. An
ephemeral port lasts 7 days; after renewing on the site, update the static port if it changed.
*Static IP* port: permanent.

### `-AdapterMatch` (optional, any provider)
A regular expression matched against network adapter names and descriptions. When set, the
script only syncs while a matching adapter is **Up**. Find the name in **Control Panel → Network
Connections** or with `Get-NetAdapter` while connected. Examples: `"Eddie|AirVPN"`, `"Windscribe"`,
`"wg0"` (a WireGuard tunnel is named after its config file).

---

## Usage

| Command | What it does |
|---|---|
| `VpnPortSync.exe` | Opens the settings window. Carries the three scripts inside it. |
| `VpnPortSync.cmd` | Opens the settings window from the extracted scripts (when you don't use the exe). |
| `Sync-VpnPort.ps1 -Diagnose -Provider ... [-Client ...]` | Shows what the VPN and client report, the port it would use, and the login. Changes nothing. |
| `Sync-VpnPort.ps1 -Once -Provider ... -Client ...` | Syncs one time and exits. |
| `Sync-VpnPort.ps1 -Install -Provider ... -Client ...` | Creates/replaces the logon task and starts it. |
| `Sync-VpnPort.ps1 -Uninstall` | Removes the scheduled task. |
| `Sync-VpnPort.ps1 -ResetCredentials` | Deletes all saved passwords and the API key. |
| `Update-VpnPortSync.ps1 [options]` | Installs a newer version over the current one, keeping your settings. |

### Options

| Parameter | Default | Meaning |
|---|---|---|
| `-Provider` | **required** | `Auto`, `NatPmp`, `PIA`, `Proton` or `Static` |
| `-Client` | **required** | `BiglyBT`, `Deluge`, `qBittorrent`, `Transmission` or `uTorrent` |
| `-ClientUrl` | *(client's default)* | Web UI / RPC address, scheme + host + port, no path |
| `-ClientUser` | *(blank)* | Web UI user name. Blank = no login. Not used for Deluge. |
| `-StaticPort` | | `Static` only: your reserved port |
| `-NatPmpGateway` | `10.2.0.1` | `NatPmp` only: the VPN gateway address from your VPN's instructions |
| `-AdapterMatch` | *(blank)* | Only sync while a matching adapter is Up |
| `-PiactlPath` | *(auto)* | `PIA` only: path to `piactl.exe` |
| `-ApiKey` | off | qBittorrent only, with `-Install`: prompt for and save an API key |
| `-IntervalSeconds` | `60` | How often to check (`NatPmp` caps it at 45) |
| `-MaxLogDays` | `7` | Delete `sync.log` when its first entry is this old (0 = never) |
| `-MaxLogKB` | `512` | Delete `sync.log` when it's bigger than this (0 = no limit) |

More copy-paste examples: [examples/commands.md](examples/commands.md).

### Passwords

`-Install` asks for a password once when one is needed (`-ClientUser` set, or Deluge) and none is
saved; the window saves it when you Apply. Each client has its own file in `%LOCALAPPDATA%\VpnPortSync\`
(`<client>-password.txt`, plus `qbittorrent-apikey.txt`), encrypted with Windows DPAPI. To change a
password: type the new one in the window and Apply, or `-ResetCredentials` and install again.

## Updating

**Window:** run the new `VpnPortSync.exe` (or the new ZIP's `VpnPortSync.cmd`). It notices the
installed files are different and offers **Update**, which installs them with your current settings.

**Command line:** from the folder with the new files, as **Administrator**:
```powershell
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1
```
It keeps your settings; any option you add (`-Client Deluge`, `-Provider PIA`, `-IntervalSeconds 15`,
...) changes just that setting. Switching `-Client` without `-ClientUrl` uses the new client's default address.

## Uninstall

**Window:** **Uninstall...** (asks whether to keep the saved logins and log). **Command line:**
```powershell
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -ResetCredentials
powershell -ExecutionPolicy Bypass -File C:\Scripts\VpnPortSync\Sync-VpnPort.ps1 -Uninstall
```
Then delete the script folder and `%LOCALAPPDATA%\VpnPortSync\`.

## Building the exe

`VpnPortSync.exe` is a small launcher (`launcher/VpnPortSync.cs`, .NET Framework 4.x, which is part of
Windows 10 and 11) with the three scripts embedded. When run it asks for admin rights, writes the
scripts to `%LOCALAPPDATA%\VpnPortSync\launch\`, and opens the settings window with no console window.
Rebuild it after changing a script:

- **Windows:** `powershell -ExecutionPolicy Bypass -File .\build-exe.ps1` (uses the C# compiler built into Windows).
- **Linux/macOS:** `launcher/build.sh` (needs Mono's `mcs`).
- **GitHub:** every push builds it (Actions → the run → *VpnPortSync.exe* artifact). Publishing a
  release (Releases → *Draft a new release*, tag like `v1.0.0`) builds it and attaches it, plus a
  ZIP of the scripts, to that release.

## Recommended: bind the client to the VPN

Set your client to use only the VPN's network adapter, so that if the VPN drops, torrent traffic
stops instead of leaking over your real IP. With split tunneling most VPN kill switches are off,
so this setting takes their place. Most clients have it in their connection or advanced network
settings (e.g. BiglyBT: **Options → Connection → Advanced Network Settings**; qBittorrent:
**Tools → Options → Advanced → Network interface**); see your client's documentation.

## Troubleshooting

| `sync.log` / Test says | Fix |
|---|---|
| *Choose your VPN with -Provider* / *Choose your torrent client with -Client* | Add the missing option (both are required). |
| *[Auto] Waiting: neither PIA nor Proton VPN is connected* | Connect a supported VPN app, or choose a specific provider. |
| *[NatPmp] Waiting: no answer from ...* | VPN not connected, config made without port forwarding / NAT-PMP, wrong gateway address, or not a P2P server. |
| *[NatPmp] ... not authorized* | Re-create the config with port forwarding (NAT-PMP) turned on. |
| *[PIA] Waiting: port forwarding is off in PIA* | Turn on **Request Port Forwarding**, reconnect. |
| *[PIA] Waiting: this PIA region has no port forwarding* | Pick a region the PIA app marks as supporting port forwarding. |
| *[PIA] Waiting: PIA app is not running* | Start the PIA app, or `piactl background enable`. |
| *[Proton] Waiting: Proton VPN adapter is not up* | Connect Proton VPN. |
| *[Proton] Waiting: no forwarded port in the Proton VPN logs* | P2P server + Port forwarding on. If still blank, the app's log wording may have changed; open an issue with Test / `-Diagnose` output. |
| *[Static] Waiting: adapter matching ... is not up* | Connect the VPN, or check the `-AdapterMatch` pattern. |
| *<client> not reachable at ...* | The client isn't running, its Web UI / remote access is off, or the address doesn't match. |
| *... rejected the user name or password* / *refused the login (HTTP 401)* | Fix the login (window: type it and Apply; command line: `-ResetCredentials`, then `-Install` again). |
| *Deluge rejected the Web UI password* | Enter the Web UI password (window: Login → Password). |
| *Deluge Web UI is not connected to a Deluge daemon* | Open the Web UI once and connect it in Connection Manager. |
| *qBittorrent refused the request (HTTP 403) using localhost bypass* | Turn on the bypass, or use a password / API key. |
| *uTorrent's Web UI is on its torrent port* | Set an **Alternative listening port** for the Web UI and use it in the address. |
| A PowerShell window flashes at logon | Normal. That's the hidden task starting. |

## Limitations

- App-based providers depend on the app's interface: `PIA` on `piactl`, `Proton` on the wording of its Windows log.
- `Static` can't know when a Windscribe ephemeral port is replaced; update the port after renewing it.
- Each client is changed through its documented remote interface. Tested against simulations of
  each interface, not yet against every client version.
- Runs only while you're logged in, like the VPN apps and torrent clients.
- Not affiliated with any of the VPN services or torrent clients named here.

## License

[MIT](LICENSE)
