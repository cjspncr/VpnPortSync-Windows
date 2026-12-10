<#
.SYNOPSIS
    VpnPortSync for Windows - updater
    https://github.com/cjspncr/VpnPortSync-Windows

    Installs a new version of Sync-VpnPort.ps1 over the one in use, keeping your settings.
    Also moves you up from ProtonPortSync 1.x (Sync-ProtonPort.ps1) in one step.

.DESCRIPTION
    Put this file in the same folder as the NEW Sync-VpnPort.ps1, then run it from
    PowerShell opened as Administrator:

        powershell -ExecutionPolicy Bypass -File .\Update-VpnPortSync.ps1

    What it does, in order:
      1. Finds the installed copy from the "VpnPortSync" task, or from an older task
         ("VPN qBittorrent Port Sync", or ProtonPortSync's "Proton qBittorrent Port Sync").
      2. Keeps your settings (provider, torrent client, Web UI address, user name,
         interval, ports...). Coming from ProtonPortSync: provider Proton, client qBittorrent.
      3. Stops the running sync so the file isn't in use.
      4. Copies the new Sync-VpnPort.ps1 into the installed folder.
      5. Re-registers and restarts the task. -Install removes the older tasks and copies
         ProtonPortSync's saved password / API key.

    Change settings while updating (anything left out keeps its current value):
        .\Update-VpnPortSync.ps1 -Provider PIA
        .\Update-VpnPortSync.ps1 -Provider Static -StaticPort 38472
        .\Update-VpnPortSync.ps1 -Client Deluge -ClientUrl http://127.0.0.1:8112
        .\Update-VpnPortSync.ps1 -IntervalSeconds 15 -MaxLogDays 14
        .\Update-VpnPortSync.ps1 -ApiKey
#>
[CmdletBinding()]
param(
    [ValidateSet('Auto', 'Proton', 'PIA', 'NatPmp', 'Static')]
    [string]$Provider,
    [int]$StaticPort,
    [string]$NatPmpGateway,
    [string]$AdapterMatch,
    [string]$PiactlPath,
    [ValidateSet('qBittorrent', 'Transmission', 'BiglyBT', 'Deluge', 'uTorrent')]
    [string]$Client,
    [string]$ClientUrl,
    [string]$ClientUser,
    [int]$IntervalSeconds,
    [int]$MaxLogDays,
    [int]$MaxLogKB,
    [switch]$ApiKey,
    # Only needed for a fresh install somewhere specific.
    [string]$InstallPath
)

$ErrorActionPreference = 'Stop'
$TaskNames   = @('VpnPortSync', 'VPN qBittorrent Port Sync', 'Proton qBittorrent Port Sync')   # newest first

$newScript = Join-Path $PSScriptRoot 'Sync-VpnPort.ps1'
if (-not (Test-Path $newScript)) {
    throw "Put Update-VpnPortSync.ps1 in the same folder as the new Sync-VpnPort.ps1 (looked in $PSScriptRoot)."
}

# 1-2. Read the installed location and settings from whichever task exists.
$keep = @{}
$task = $null
foreach ($n in $TaskNames) {
    $task = Get-ScheduledTask -TaskName $n -ErrorAction SilentlyContinue
    if ($task) { break }
}
$fromOld = [bool]($task -and $task.TaskName -eq 'Proton qBittorrent Port Sync')
if ($fromOld) { $keep.Provider = 'Proton' }
if ($task) {
    $a = $task.Actions[0].Arguments
    if (-not $InstallPath -and $a -match '-File\s+"([^"]+)"') {
        # Same folder as before; the file name changes when coming from ProtonPortSync.
        $InstallPath = Join-Path (Split-Path $Matches[1]) 'Sync-VpnPort.ps1'
    }
    if ($a -match '-Provider\s+(\w+)')              { $keep.Provider = $Matches[1] }
    if ($a -match '-Client\s+(\w+)')                { $keep.Client = $Matches[1] }
    if ($a -match '-(?:Qb|Client)Url\s+"([^"]+)"')  { $keep.ClientUrl = $Matches[1] }   # -QbUrl in older installs
    if ($a -match '-(?:Qb|Client)User\s+"([^"]+)"') { $keep.ClientUser = $Matches[1] }
    if ($a -match '-IntervalSeconds\s+(\d+)')       { $keep.IntervalSeconds = [int]$Matches[1] }
    if ($a -match '-MaxLogDays\s+(\d+)')            { $keep.MaxLogDays = [int]$Matches[1] }
    if ($a -match '-MaxLogKB\s+(\d+)')              { $keep.MaxLogKB = [int]$Matches[1] }
    if ($a -match '-StaticPort\s+(\d+)')            { $keep.StaticPort = [int]$Matches[1] }
    if ($a -match '-NatPmpGateway\s+"([^"]+)"')     { $keep.NatPmpGateway = $Matches[1] }
    if ($a -match '-AdapterMatch\s+"([^"]+)"')      { $keep.AdapterMatch = $Matches[1] }
    if ($a -match '-PiactlPath\s+"([^"]+)"')        { $keep.PiactlPath = $Matches[1] }
    Write-Host "Found task '$($task.TaskName)'. New script location: $InstallPath"
} else {
    Write-Host 'No existing task found; this will do a fresh install.'
}
if (-not $InstallPath) { $InstallPath = $newScript }

# Anything given on the command line overrides what was installed.
$installedClient = if ($keep.Client) { $keep.Client } else { 'qBittorrent' }
if ($PSBoundParameters.ContainsKey('Client') -and $Client -ne $installedClient -and -not $PSBoundParameters.ContainsKey('ClientUrl')) {
    # Switching clients: the old address and user name belong to the old client, so use
    # the new one's default address and no user name unless they were given.
    $keep.Remove('ClientUrl')
    if (-not $PSBoundParameters.ContainsKey('ClientUser')) { $keep.Remove('ClientUser') }
}
foreach ($k in 'Provider', 'Client', 'ClientUrl', 'ClientUser', 'StaticPort', 'NatPmpGateway', 'AdapterMatch', 'PiactlPath', 'IntervalSeconds', 'MaxLogDays', 'MaxLogKB') {
    if ($PSBoundParameters.ContainsKey($k)) { $keep[$k] = $PSBoundParameters[$k] }
}
if ($ApiKey) { $keep.ApiKey = $true }

# 3. Stop the running copy.
if ($task) {
    Stop-ScheduledTask -TaskName $task.TaskName -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
}

# 4. Copy the new version into place.
$src = [IO.Path]::GetFullPath($newScript)
$dst = [IO.Path]::GetFullPath($InstallPath)
if ($src -ne $dst) {
    New-Item -ItemType Directory -Path (Split-Path $dst) -Force | Out-Null
    Copy-Item -Path $src -Destination $dst -Force
    Write-Host "Copied new script to $dst"
}
Unblock-File -Path $dst    # removes the "downloaded from the internet" mark

# 5. Re-register and start.
& $dst -Install @keep

Write-Host ''
Write-Host 'Update complete.'
if ($fromOld) {
    Write-Host 'You can delete the old Sync-ProtonPort.ps1 and %LOCALAPPDATA%\ProtonPortSync once the new log shows it working:'
    Write-Host "  $env:LOCALAPPDATA\VpnPortSync\sync.log"
}
