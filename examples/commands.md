# Command examples

All examples assume the scripts are in `C:\Scripts\VpnPortSync\`. Commands marked **(Admin)**
need PowerShell opened with *Run as administrator*. `-Provider` and `-Client` are required.
`$S` below stands for:

```powershell
$S = 'C:\Scripts\VpnPortSync\Sync-VpnPort.ps1'
```

## Check first (changes nothing)

```powershell
powershell -ExecutionPolicy Bypass -File $S -Diagnose -Provider Auto                        # VPN side only
powershell -ExecutionPolicy Bypass -File $S -Diagnose -Provider NatPmp -Client Deluge
powershell -ExecutionPolicy Bypass -File $S -Diagnose -Provider Static -StaticPort 38472 -Client BiglyBT -AdapterMatch "Eddie|AirVPN"
```

## Install: VPN side (Admin)

Pair any of these with any `-Client` line below.

```powershell
# Whichever supported VPN app is connected (PIA or Proton VPN)
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client Transmission

# WireGuard/OpenVPN config with NAT-PMP; gateway from your VPN's instructions
powershell -ExecutionPolicy Bypass -File $S -Install -Provider NatPmp -NatPmpGateway 10.2.0.1 -Client Deluge -AdapterMatch "wg0"

# PIA app installed in a non-default folder
powershell -ExecutionPolicy Bypass -File $S -Install -Provider PIA -PiactlPath "D:\Apps\PIA\piactl.exe" -Client uTorrent -ClientUrl http://127.0.0.1:10000 -ClientUser admin

# Proton VPN app, check every 15 s
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Proton -Client qBittorrent -IntervalSeconds 15

# Fixed port: AirVPN, TorGuard, Windscribe...
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Static -StaticPort 38472 -Client BiglyBT -AdapterMatch "Eddie|AirVPN"
```

## Install: client side (Admin)

```powershell
# BiglyBT (BiglyBT Web Remote plugin), with or without a login
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client BiglyBT
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client BiglyBT -ClientUser me

# Deluge (WebUi plugin; asks for its password, Enter keeps the default 'deluge')
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client Deluge

# qBittorrent: localhost bypass, password, API key, or Web UI on another port
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client qBittorrent
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client qBittorrent -ClientUser admin
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client qBittorrent -ApiKey
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client qBittorrent -ClientUrl http://127.0.0.1:9090

# Transmission (remote access on), with or without authentication
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client Transmission
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client Transmission -ClientUser me

# uTorrent / BitTorrent Classic, Web UI on alternative port 10000
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client uTorrent -ClientUrl http://127.0.0.1:10000 -ClientUser admin
```

## Logs and passwords

```powershell
# Keep the log 30 days, no size limit (Admin)
powershell -ExecutionPolicy Bypass -File $S -Install -Provider Auto -Client Deluge -MaxLogDays 30 -MaxLogKB 0

# Forget every saved password and the API key
powershell -ExecutionPolicy Bypass -File $S -ResetCredentials
```

## Updating (Admin)

Double-click the new `VpnPortSync.cmd` and click **Update**, or from the folder holding the new
`Sync-VpnPort.ps1` and `Update-VpnPortSync.ps1`:

```powershell
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1                       # keep everything
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1 -Provider PIA         # change the VPN
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1 -Client Transmission  # change the client (default address)
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1 -StaticPort 41000     # new reserved port
```

## Everyday

```powershell
powershell -ExecutionPolicy Bypass -File $S -Once -Provider Auto -Client Deluge     # sync now, once
Get-Content "$env:LOCALAPPDATA\VpnPortSync\sync.log" -Tail 20 -Wait                 # watch the log
Get-ScheduledTask -TaskName 'VpnPortSync' | Select TaskName, State
powershell -ExecutionPolicy Bypass -File $S -Uninstall
```
