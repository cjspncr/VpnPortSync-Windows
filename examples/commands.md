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

## Login variations (Admin)

```powershell
powershell -ExecutionPolicy Bypass -File $S -Install -QbUser admin          # password, asked once
powershell -ExecutionPolicy Bypass -File $S -Install -ApiKey                # qBittorrent 5.2+ API key
powershell -ExecutionPolicy Bypass -File $S -Install -QbUrl http://127.0.0.1:9090
powershell -ExecutionPolicy Bypass -File $S -ResetCredentials               # forget saved login
```

## Updating / moving from ProtonPortSync (Admin)

From the folder holding the new `Sync-VpnPort.ps1` and `Update-VpnPortSync.ps1`:

```powershell
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1                       # keep everything
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1 -Provider Auto        # also watch PIA
powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1 -StaticPort 41000     # new reserved port
```

## Everyday

```powershell
powershell -ExecutionPolicy Bypass -File $S -Once                           # sync now, once
Get-Content "$env:LOCALAPPDATA\VpnPortSync\sync.log" -Tail 20 -Wait          # watch the log
Get-ScheduledTask -TaskName 'VPN qBittorrent Port Sync' | Select TaskName, State
powershell -ExecutionPolicy Bypass -File $S -Uninstall
```
