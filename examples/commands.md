# Command examples

All examples assume the scripts are in `C:\Scripts\VpnPortSync\`. Commands marked **(Admin)**
need PowerShell opened with *Run as administrator*. `$S` below stands for:

```powershell
$S = 'C:\Scripts\VpnPortSync\Sync-VpnPort.ps1'
```

## Check first (changes nothing)

```powershell
powershell -ExecutionPolicy Bypass -File $S -Diagnose                        # Proton app / PIA app
powershell -ExecutionPolicy Bypass -File $S -Diagnose -Provider NatPmp       # Proton via WireGuard
powershell -ExecutionPolicy Bypass -File $S -Diagnose -Client Deluge         # another torrent client
powershell -ExecutionPolicy Bypass -File $S -Diagnose -Provider Static -StaticPort 38472 -AdapterMatch "Eddie|AirVPN"
```

## Install per VPN (Admin)

```powershell
# Proton app and/or PIA app, check every 15 s
powershell -ExecutionPolicy Bypass -File $S -Install -IntervalSeconds 15

# Only PIA, installed in a non-default folder
powershell -ExecutionPolicy Bypass -File $S -Install -Provider PIA -PiactlPath "D:\Apps\PIA\piactl.exe"

# Proton through the official WireGuard app (config made with NAT-PMP on)
powershell -ExecutionPolicy Bypass -File $S -Install -Provider NatPmp -AdapterMatch "wg_proton"

# AirVPN reserved port
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Static -StaticPort 38472 -AdapterMatch "Eddie|AirVPN"

# Windscribe ephemeral port (re-run with the new port when you renew it)
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Static -StaticPort 25252 -AdapterMatch "Windscribe"
```

## Torrent clients and logins (Admin)

```powershell
# qBittorrent
powershell -ExecutionPolicy Bypass -File $S -Install -ClientUser admin                  # password, asked once
powershell -ExecutionPolicy Bypass -File $S -Install -ApiKey                            # 5.2+ API key
powershell -ExecutionPolicy Bypass -File $S -Install -ClientUrl http://127.0.0.1:9090   # Web UI on another port

# Transmission (remote access on, with or without authentication)
powershell -ExecutionPolicy Bypass -File $S -Install -Client Transmission
powershell -ExecutionPolicy Bypass -File $S -Install -Client Transmission -ClientUser me

# BiglyBT with the BiglyBT Web Remote plugin
powershell -ExecutionPolicy Bypass -File $S -Install -Client BiglyBT

# Deluge with the WebUi plugin (asks for its password; Enter keeps the default 'deluge')
powershell -ExecutionPolicy Bypass -File $S -Install -Client Deluge

# uTorrent / BitTorrent Classic, Web UI on alternative port 10000
powershell -ExecutionPolicy Bypass -File $S -Install -Client uTorrent -ClientUrl http://127.0.0.1:10000 -ClientUser admin

# Forget every saved password and the API key
powershell -ExecutionPolicy Bypass -File $S -ResetCredentials
```

## Updating / moving from ProtonPortSync (Admin)

Or double-click the new `VpnPortSync.cmd` and click **Update**.

From the folder holding the new `Sync-VpnPort.ps1` and `Update-VpnPortSync.ps1`:

```powershell
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1                       # keep everything
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1 -Provider Auto        # also watch PIA
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1 -StaticPort 41000     # new reserved port
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1 -Client Transmission  # switch client (default address)
```

## Everyday

```powershell
powershell -ExecutionPolicy Bypass -File $S -Once                           # sync now, once
Get-Content "$env:LOCALAPPDATA\VpnPortSync\sync.log" -Tail 20 -Wait          # watch the log
Get-ScheduledTask -TaskName 'VpnPortSync' | Select TaskName, State
powershell -ExecutionPolicy Bypass -File $S -Uninstall
```
