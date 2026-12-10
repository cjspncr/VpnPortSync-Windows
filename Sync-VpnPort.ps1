<#
.SYNOPSIS
    VpnPortSync for Windows v2.0.0  (successor to ProtonPortSync for Windows)
    https://github.com/cjspncr/VpnPortSync-Windows

    Keeps qBittorrent's "Port used for incoming connections" in sync with the
    port your VPN forwards to you. Works with several VPN services.

.DESCRIPTION
    Every check (60 s by default) the script:
      1. Asks the chosen VPN "provider" whether the VPN is up and which port it forwards.
      2. Asks qBittorrent's Web UI (WebUI) API which port it is listening on.
      3. If the two are different, sets qBittorrent's listening port to the VPN's port.

    Providers (-Provider):
      Auto     Default. Each check, uses PIA if the PIA app is connected, otherwise
               Proton VPN if a Proton adapter is up. Handles switching between the two.
      Proton   Proton VPN app for Windows. Reads the port from Proton's log file.
      PIA      Private Internet Access app. Asks the app with its piactl command.
      NatPmp   Any VPN connected WITHOUT its own app that hands out ports with NAT-PMP
               (NAT Port Mapping Protocol), e.g. Proton VPN through the official WireGuard
               app with a "NAT-PMP (port forwarding)" config. The script asks the VPN
               gateway for a port and keeps renewing it (the mapping expires after 60 s).
      Static   VPNs where you reserve one fixed port on their website: AirVPN,
               Windscribe (ephemeral or static IP), TorGuard, etc. You give the port
               with -StaticPort; the script keeps qBittorrent on it.

.NOTES
    One-time check, changes nothing:      .\Sync-VpnPort.ps1 -Diagnose
                                          .\Sync-VpnPort.ps1 -Diagnose -Provider PIA
    Sync one time and exit:               .\Sync-VpnPort.ps1 -Once
    Install to run at every logon:        .\Sync-VpnPort.ps1 -Install
       (pick a provider)                  .\Sync-VpnPort.ps1 -Install -Provider PIA
       (Proton through WireGuard app)     .\Sync-VpnPort.ps1 -Install -Provider NatPmp
       (AirVPN reserved port 38472)       .\Sync-VpnPort.ps1 -Install -Provider Static -StaticPort 38472 -AdapterMatch 'Eddie|AirVPN'
       (with a Web UI password)           .\Sync-VpnPort.ps1 -Install -QbUser admin
       (with a qBittorrent API key)       .\Sync-VpnPort.ps1 -Install -ApiKey
    Forget saved password / API key:      .\Sync-VpnPort.ps1 -ResetCredentials
    Remove the scheduled task:            .\Sync-VpnPort.ps1 -Uninstall

    -Install also removes the old "Proton qBittorrent Port Sync" task from ProtonPortSync
    (two tasks would fight over the port) and copies over its saved password / API key.

    Login order: API key (if saved) > user name + password > localhost bypass.
    After a rejected login it waits 60 s, then 120, 240, 480, capped at 600 s.

    Activity is logged to %LOCALAPPDATA%\VpnPortSync\sync.log
#>
[CmdletBinding()]
param(
    [switch]$Install,
    [switch]$Uninstall,
    [switch]$Once,
    [switch]$Diagnose,
    [switch]$ApiKey,
    [switch]$ResetCredentials,

    # Where the forwarded port comes from. See .DESCRIPTION.
    [ValidateSet('Auto', 'Proton', 'PIA', 'NatPmp', 'Static')]
    [string]$Provider = 'Auto',
    # Static: the port you reserved on the VPN's website.
    [ValidateRange(0, 65535)]
    [int]$StaticPort = 0,
    # NatPmp: the VPN gateway's address inside the tunnel. 10.2.0.1 is Proton's.
    [string]$NatPmpGateway = '10.2.0.1',
    # Optional: only sync while a network adapter whose name or description matches this
    # regular expression is Up (e.g. 'Eddie|AirVPN', 'Windscribe', 'wg0'). Blank = provider default.
    [string]$AdapterMatch = '',
    # PIA: full path to piactl.exe if PIA is installed somewhere unusual.
    [string]$PiactlPath = '',

    [string]$QbUrl = 'http://127.0.0.1:8080',
    [string]$QbUser = '',
    [int]$IntervalSeconds = 60,
    [int]$MaxLogDays = 7,
    [int]$MaxLogKB = 512
)

$ErrorActionPreference = 'Stop'
$ScriptVersion = '2.0.0'
$TaskName      = 'VPN qBittorrent Port Sync'
$OldTaskName   = 'Proton qBittorrent Port Sync'            # ProtonPortSync 1.x
$DataDir       = Join-Path $env:LOCALAPPDATA 'VpnPortSync'
$OldDataDir    = Join-Path $env:LOCALAPPDATA 'ProtonPortSync'
$SyncLog       = Join-Path $DataDir 'sync.log'
$PasswordFile  = Join-Path $DataDir 'qb-password.txt'
$ApiKeyFile    = Join-Path $DataDir 'qb-apikey.txt'
New-Item -ItemType Directory -Path $DataDir -Force | Out-Null

if ($Provider -eq 'Static' -and $StaticPort -lt 1024 -and -not $Uninstall -and -not $ResetCredentials) {
    throw 'With -Provider Static, give the port you reserved on the VPN website: -StaticPort <1024-65535>.'
}
# A NAT-PMP mapping lasts 60 s, so it has to be renewed well before that.
if ($Provider -eq 'NatPmp' -and $IntervalSeconds -gt 45) { $IntervalSeconds = 45 }

# ================================================================ logging
$script:LastMessage = ''
function Write-Log([string]$Message, [switch]$Always) {
    # Writes a message only when it differs from the last one, so "in sync" isn't
    # repeated every check.
    if (-not $Always -and $Message -eq $script:LastMessage) { return }
    $script:LastMessage = $Message
    $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message
    Add-Content -Path $SyncLog -Value $line
    Write-Host $line
}

function Invoke-LogCleanup {
    # Deletes sync.log when it is too old or too big; the next entry starts a fresh file.
    # Age comes from the first line's timestamp (NTFS "file tunneling" can keep an old
    # creation date on a re-created file).
    if (-not (Test-Path $SyncLog)) { return }
    $reason = $null
    if ($MaxLogKB -gt 0 -and (Get-Item $SyncLog).Length -gt ($MaxLogKB * 1KB)) {
        $reason = "larger than $MaxLogKB KB"
    } elseif ($MaxLogDays -gt 0) {
        $first = Get-Content $SyncLog -TotalCount 1
        $started = [datetime]::MinValue
        if ($first -and $first.Length -ge 19 -and
            [datetime]::TryParseExact($first.Substring(0, 19), 'yyyy-MM-dd HH:mm:ss',
                [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$started) -and
            $started -lt (Get-Date).AddDays(-$MaxLogDays)) {
            $reason = "older than $MaxLogDays days"
        }
    }
    if ($reason) {
        Remove-Item $SyncLog -Force
        Write-Log "Deleted the previous sync.log ($reason); starting a new one." -Always
    }
}

# ================================================================ shared VPN helpers
# Every provider returns the same shape:
#   Up     $true / $false / $null ($null = can't tell, don't block the sync)
#   Port   forwarded port, or $null if none yet
#   Detail short text for the log when there's no port
#   Name   provider name for the log
function New-VpnStatus($Name, $Up, $Port, $Detail) {
    [pscustomobject]@{ Name = $Name; Up = $Up; Port = $Port; Detail = $Detail }
}

function Get-MatchingAdapters([string]$Pattern) {
    if (-not $Pattern) { return @() }
    @(Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match $Pattern -or $_.InterfaceDescription -match $Pattern })
}

# $true if a matching adapter is Up, $false if matching adapters exist but none is Up,
# $null if nothing matches (unknown, so the sync isn't blocked forever).
function Test-AdapterUp([string]$Pattern) {
    $a = @(Get-MatchingAdapters $Pattern)
    if ($a.Count -eq 0) { return $null }
    return [bool]($a | Where-Object Status -eq 'Up')
}

function Read-FileTail([string]$Path, [long]$Bytes = 2MB) {
    # ReadWrite sharing because the VPN app keeps its log open.
    $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
    try {
        $start = [Math]::Max(0, $fs.Length - $Bytes)
        $null  = $fs.Seek($start, 'Begin')
        $buf   = New-Object byte[] ($fs.Length - $start)
        $read  = $fs.Read($buf, 0, $buf.Length)
        return [System.Text.Encoding]::UTF8.GetString($buf, 0, $read)
    } finally { $fs.Dispose() }
}

# ================================================================ provider: Proton (app log)
$ProtonLogFolders = @(
    (Join-Path $env:LOCALAPPDATA 'Proton\Proton VPN\Logs'),
    (Join-Path $env:ProgramData  'Proton\Proton VPN\Logs'),
    (Join-Path $env:ProgramData  'ProtonVPN\Logs')
)
# "Port pair 51234->51234" (mapping renewals, every ~10 s) and "Active port: 51234" (notification text)
$ProtonPortPatterns = @(
    'Port pair\s+(\d{4,5})\s*->\s*\d{4,5}',
    'Active port(?: number)?\s*(?:is|:)?\s*(\d{4,5})'
)
$ProtonAdapterPattern = 'Proton'

function Get-ProtonLogFiles {
    foreach ($dir in $ProtonLogFolders) {
        if (Test-Path $dir) { Get-ChildItem -Path $dir -Recurse -File -Include *.txt, *.log -ErrorAction SilentlyContinue }
    }
}

function Get-ProtonLogPort {
    # Newest log file first; within a file, the last matching line wins.
    $files = Get-ProtonLogFiles | Sort-Object LastWriteTime -Descending | Select-Object -First 5
    foreach ($f in $files) {
        $lines = (Read-FileTail $f.FullName) -split "`r?`n"
        for ($i = $lines.Count - 1; $i -ge 0; $i--) {
            foreach ($p in $ProtonPortPatterns) {
                if ($lines[$i] -match $p) {
                    $port = [int]$Matches[1]
                    if ($port -ge 1024 -and $port -le 65535) { return $port }
                }
            }
        }
    }
    return $null
}

function Get-ProtonStatus {
    $pattern = if ($AdapterMatch) { $AdapterMatch } else { $ProtonAdapterPattern }
    $up = Test-AdapterUp $pattern
    if ($up -eq $false) { return New-VpnStatus 'Proton' $false $null 'Proton VPN adapter is not up' }
    $port = Get-ProtonLogPort
    $detail = if ($port) { '' } else { 'no forwarded port in the Proton VPN logs yet (P2P server + port forwarding on?)' }
    return New-VpnStatus 'Proton' $up $port $detail
}

# ================================================================ provider: PIA (piactl)
# piactl is PIA's own command-line tool. "get portforward" prints the port number, or a
# state: Inactive (off / not connected), Attempting, Failed, Unavailable (region has no PF).
function Get-PiactlPath {
    if ($PiactlPath) { if (Test-Path $PiactlPath) { return $PiactlPath } else { return $null } }
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $base) { continue }
        $p = Join-Path $base 'Private Internet Access\piactl.exe'
        if (Test-Path $p) { return $p }
    }
    return $null
}

function Invoke-Piactl([string[]]$Arguments) {
    $exe = Get-PiactlPath
    if (-not $exe) { return $null }
    try {
        $out = & $exe @Arguments 2>$null
        if ($LASTEXITCODE -ne 0) { return $null }      # e.g. PIA app/daemon not running
        return (($out | Out-String).Trim())
    } catch { return $null }
}

function Get-PiaStatus {
    if (-not (Get-PiactlPath)) { return New-VpnStatus 'PIA' $false $null 'PIA app (piactl.exe) not found' }
    $state = Invoke-Piactl @('get', 'connectionstate')
    if (-not $state) { return New-VpnStatus 'PIA' $false $null 'PIA app is not running' }
    if ($state -ne 'Connected') { return New-VpnStatus 'PIA' $false $null "PIA is $state" }

    $pf = Invoke-Piactl @('get', 'portforward')
    if ($pf -match '^\d+$' -and [int]$pf -ge 1024 -and [int]$pf -le 65535) {
        return New-VpnStatus 'PIA' $true ([int]$pf) ''
    }
    $why = switch ($pf) {
        'Inactive'    { 'port forwarding is off in PIA (Settings > Network > Request Port Forwarding, then reconnect)' }
        'Attempting'  { 'PIA is still requesting a port' }
        'Failed'      { 'PIA failed to get a forwarded port (try reconnecting)' }
        'Unavailable' { 'this PIA region has no port forwarding (pick a region that supports it)' }
        default       { "PIA port forward state '$pf'" }
    }
    return New-VpnStatus 'PIA' $true $null $why
}

# ================================================================ provider: NatPmp (RFC 6886)
# Packets are big-endian. A mapping request is 12 bytes:
#   version(0) opcode(1=UDP,2=TCP) reserved(2) internalPort(2) suggestedExternal(2) lifetime(4)
# The answer is 16 bytes:
#   version opcode+128 resultCode(2) epoch(4) internalPort(2) mappedExternal(2) lifetime(4)
$script:NatPmpPort = 0       # last port the gateway gave us; asked for again on renewal

function ConvertTo-BigEndian([long]$Value, [int]$Size) {
    $b = [BitConverter]::GetBytes($Value)[0..($Size - 1)]
    [Array]::Reverse($b)
    return , $b
}
function Read-BigEndian([byte[]]$Buf, [int]$Offset, [int]$Size) {
    [long]$v = 0
    for ($i = 0; $i -lt $Size; $i++) { $v = ($v -shl 8) -bor $Buf[$Offset + $i] }
    return $v
}

function New-NatPmpRequest([int]$Opcode, [int]$InternalPort = 0, [int]$ExternalPort = 0, [int]$Lifetime = 0) {
    if ($Opcode -eq 0) { return [byte[]](0, 0) }       # "what is my public address?"
    $pkt = [byte[]](0, $Opcode, 0, 0) +
           (ConvertTo-BigEndian $InternalPort 2) +
           (ConvertTo-BigEndian $ExternalPort 2) +
           (ConvertTo-BigEndian $Lifetime 4)
    return , ([byte[]]$pkt)
}

function Read-NatPmpResponse([byte[]]$Buf, [int]$Opcode) {
    if ($Buf.Length -lt 8 -or $Buf[1] -ne (128 + $Opcode)) { throw 'NAT-PMP: unexpected reply from the gateway.' }
    $result = Read-BigEndian $Buf 2 2
    if ($result -ne 0) {
        $names = @{ 1 = 'unsupported version'; 2 = 'not authorized (is NAT-PMP enabled in the VPN config?)'; 3 = 'gateway network failure'; 4 = 'out of resources'; 5 = 'unsupported opcode' }
        throw "NAT-PMP: gateway refused ($($names[[int]$result]))."
    }
    if ($Opcode -eq 0) { return [pscustomobject]@{ PublicIP = ('{0}.{1}.{2}.{3}' -f $Buf[8], $Buf[9], $Buf[10], $Buf[11]) } }
    if ($Buf.Length -lt 16) { throw 'NAT-PMP: reply too short.' }
    return [pscustomobject]@{
        InternalPort = [int](Read-BigEndian $Buf 8 2)
        ExternalPort = [int](Read-BigEndian $Buf 10 2)
        Lifetime     = [int](Read-BigEndian $Buf 12 4)
    }
}

function Send-NatPmp([byte[]]$Packet, [int]$Opcode) {
    # NAT-PMP listens on UDP 5351 at the gateway. Two tries, 2 s apart.
    $udp = New-Object System.Net.Sockets.UdpClient
    try {
        $udp.Client.ReceiveTimeout = 2000
        $udp.Connect($NatPmpGateway, 5351)
        for ($try = 1; $try -le 2; $try++) {
            [void]$udp.Send($Packet, $Packet.Length)
            try {
                $from = New-Object System.Net.IPEndPoint ([System.Net.IPAddress]::Any, 0)
                $buf = $udp.Receive([ref]$from)
                return Read-NatPmpResponse $buf $Opcode
            } catch [System.Net.Sockets.SocketException] { if ($try -eq 2) { throw "NAT-PMP: no answer from $NatPmpGateway (VPN not connected, or NAT-PMP off in the config)." } }
        }
    } finally { $udp.Close() }
}

function Get-NatPmpStatus {
    if ($AdapterMatch -and (Test-AdapterUp $AdapterMatch) -eq $false) {
        return New-VpnStatus 'NatPmp' $false $null "adapter matching '$AdapterMatch' is not up"
    }
    try {
        # Proton's manual-setup guide maps internal port 1, external 0 ("any"), lifetime 60 s,
        # for both UDP and TCP. Asking for the previous port keeps the same one on renewal.
        $udpMap = Send-NatPmp (New-NatPmpRequest 1 1 $script:NatPmpPort 60) 1
        $tcpMap = Send-NatPmp (New-NatPmpRequest 2 1 $udpMap.ExternalPort 60) 2
        if ($tcpMap.ExternalPort -ne $udpMap.ExternalPort) {
            Write-Log "NAT-PMP: gateway gave UDP $($udpMap.ExternalPort) but TCP $($tcpMap.ExternalPort); using TCP." -Always
        }
        $script:NatPmpPort = $tcpMap.ExternalPort
        return New-VpnStatus 'NatPmp' $true $tcpMap.ExternalPort ''
    } catch {
        $script:NatPmpPort = 0
        return New-VpnStatus 'NatPmp' $false $null $_.Exception.Message
    }
}

# ================================================================ provider: Static
function Get-StaticStatus {
    $up = Test-AdapterUp $AdapterMatch           # $null when no -AdapterMatch: always sync
    if ($up -eq $false) { return New-VpnStatus 'Static' $false $null "adapter matching '$AdapterMatch' is not up" }
    return New-VpnStatus 'Static' $up $StaticPort ''
}

# ================================================================ provider: Auto + dispatcher
function Get-VpnStatus {
    switch ($Provider) {
        'Proton' { return Get-ProtonStatus }
        'PIA'    { return Get-PiaStatus }
        'NatPmp' { return Get-NatPmpStatus }
        'Static' { return Get-StaticStatus }
        'Auto' {
            # PIA first: piactl answers "Connected" or not, which is definite. Proton's
            # check falls back to "unknown" when no adapter is found.
            if (Get-PiactlPath) {
                $pia = Get-PiaStatus
                if ($pia.Up) { return $pia }
            }
            if ((Test-AdapterUp $ProtonAdapterPattern) -eq $true) { return Get-ProtonStatus }
            return New-VpnStatus 'Auto' $false $null 'neither PIA nor Proton VPN is connected'
        }
    }
}

# ================================================================ qBittorrent login
function Save-Secret([string]$Path, [string]$Prompt) {
    $sec = Read-Host $Prompt -AsSecureString
    $sec | ConvertFrom-SecureString | Set-Content $Path
}
function Read-Secret([string]$Path) {
    $sec = Get-Content $Path | ConvertTo-SecureString
    return [System.Net.NetworkCredential]::new('', $sec).Password
}
function Get-AuthMode {
    if (Test-Path $ApiKeyFile) { return 'API key' }
    if ($QbUser)               { return 'user + password' }
    return 'localhost bypass'
}
function Get-HttpStatus($ErrorRecord) {
    $resp = $ErrorRecord.Exception.Response
    if ($resp) { try { return [int]$resp.StatusCode } catch { } }
    return 0
}

$script:Session     = $null
$script:Headers     = $null
$script:AuthBackoff = 0
$script:AuthRetryAt = [datetime]::MinValue

function Connect-Qb {
    $script:Session = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $script:Headers = @{ Referer = $QbUrl }   # qBittorrent's cross-site request check wants this
    switch (Get-AuthMode) {
        'API key' { $script:Headers.Authorization = "Bearer $(Read-Secret $ApiKeyFile)" }
        'user + password' {
            if (-not (Test-Path $PasswordFile)) {
                $script:Session = $null
                throw 'AUTH: No saved Web UI password. Run -Install -QbUser <name> to save one.'
            }
            try {
                $r = Invoke-WebRequest -Uri "$QbUrl/api/v2/auth/login" -Method Post -UseBasicParsing `
                     -Body @{ username = $QbUser; password = (Read-Secret $PasswordFile) } `
                     -Headers $script:Headers -WebSession $script:Session
            } catch {
                $script:Session = $null
                if ((Get-HttpStatus $_) -eq 403) {
                    throw 'AUTH: qBittorrent refused the login (HTTP 403). This PC is probably temporarily banned after failed logins.'
                }
                throw
            }
            if ($r.Content -notmatch '^Ok') {
                $script:Session = $null
                throw 'AUTH: qBittorrent rejected the user name or password.'
            }
        }
    }
}

function Invoke-Qb([string]$Path, [hashtable]$Body, [switch]$NoRetry) {
    if (-not $script:Session) { Connect-Qb }
    $p = @{ Uri = "$QbUrl$Path"; WebSession = $script:Session; Headers = $script:Headers }
    if ($Body) { $p.Method = 'Post'; $p.Body = $Body }
    try { return Invoke-RestMethod @p }
    catch {
        $status = Get-HttpStatus $_
        if ($status -eq 401 -or $status -eq 403) {
            if ((Get-AuthMode) -eq 'user + password' -and -not $NoRetry) {
                Connect-Qb
                return Invoke-Qb -Path $Path -Body $Body -NoRetry
            }
            $script:Session = $null
            throw "AUTH: qBittorrent refused the request (HTTP $status) using $(Get-AuthMode). Check the API key or password, or the localhost bypass setting."
        }
        $script:Session = $null
        throw
    }
}

# ================================================================ one check
function Sync-Once {
    # The VPN is asked first, every check, even while qBittorrent logins are backing off,
    # because the NatPmp provider renews its port mapping during this call.
    $vpn = Get-VpnStatus
    if ($vpn.Up -eq $false -or -not $vpn.Port) {
        Write-Log "[$($vpn.Name)] Waiting: $($vpn.Detail.TrimEnd('.'))."
        return
    }

    if ((Get-Date) -lt $script:AuthRetryAt) { return }

    try { $prefs = Invoke-Qb '/api/v2/app/preferences' }
    catch {
        $msg = $_.Exception.Message
        if ($msg -like 'AUTH:*') {
            $script:AuthBackoff = if ($script:AuthBackoff -eq 0) { 60 } else { [Math]::Min(600, $script:AuthBackoff * 2) }
            $script:AuthRetryAt = (Get-Date).AddSeconds($script:AuthBackoff)
            Write-Log "$($msg.Substring(5).Trim()) Next try in $($script:AuthBackoff) s." -Always
        } else {
            Write-Log "qBittorrent Web UI not reachable at $QbUrl ($msg); waiting."
        }
        return
    }
    $script:AuthBackoff = 0

    if ([int]$prefs.listen_port -eq $vpn.Port) { Write-Log "[$($vpn.Name)] In sync: qBittorrent is listening on $($vpn.Port)."; return }

    # upnp=false and random_port=false keep qBittorrent from changing the port on its own.
    $json = @{ listen_port = $vpn.Port; upnp = $false; random_port = $false } | ConvertTo-Json -Compress
    Invoke-Qb '/api/v2/app/setPreferences' -Body @{ json = $json } | Out-Null
    Write-Log "[$($vpn.Name)] Updated qBittorrent listening port: $($prefs.listen_port) -> $($vpn.Port)" -Always
}

# ================================================================ modes
if ($Uninstall) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-Host "Removed scheduled task '$TaskName'."
    return
}

if ($ResetCredentials) {
    Remove-Item $PasswordFile, $ApiKeyFile -Force -ErrorAction SilentlyContinue
    Write-Host 'Deleted the saved password and API key. Run -Install again to save new ones.'
    return
}

if ($Install) {
    # Moving up from ProtonPortSync 1.x: take over its saved login and remove its task,
    # otherwise both tasks would keep setting qBittorrent's port.
    foreach ($name in 'qb-password.txt', 'qb-apikey.txt') {
        $old = Join-Path $OldDataDir $name; $new = Join-Path $DataDir $name
        if ((Test-Path $old) -and -not (Test-Path $new)) {
            Copy-Item $old $new
            Write-Host "Copied saved $name from ProtonPortSync."
        }
    }
    if (Get-ScheduledTask -TaskName $OldTaskName -ErrorAction SilentlyContinue) {
        Stop-ScheduledTask -TaskName $OldTaskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $OldTaskName -Confirm:$false
        Write-Host "Removed the old ProtonPortSync task '$OldTaskName' (this one replaces it)."
    }

    if ($ApiKey) {
        Save-Secret $ApiKeyFile 'qBittorrent API key (Tools > Options > Web UI)'
        Write-Host "API key saved (encrypted to your Windows account) at $ApiKeyFile"
    }
    if ($QbUser -and -not (Test-Path $ApiKeyFile) -and -not (Test-Path $PasswordFile)) {
        Save-Secret $PasswordFile "qBittorrent Web UI password for '$QbUser'"
        Write-Host "Password saved (encrypted to your Windows account) at $PasswordFile"
    }
    Write-Host "Provider: $Provider    Login method: $(Get-AuthMode)"

    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Provider $Provider" +
           " -QbUrl `"$QbUrl`" -IntervalSeconds $IntervalSeconds -MaxLogDays $MaxLogDays -MaxLogKB $MaxLogKB"
    if ($QbUser)                                    { $arg += " -QbUser `"$QbUser`"" }
    if ($Provider -eq 'Static')                     { $arg += " -StaticPort $StaticPort" }
    if ($NatPmpGateway -ne '10.2.0.1')              { $arg += " -NatPmpGateway `"$NatPmpGateway`"" }
    if ($AdapterMatch)                              { $arg += " -AdapterMatch `"$AdapterMatch`"" }
    if ($PiactlPath)                                { $arg += " -PiactlPath `"$PiactlPath`"" }

    # Stop a copy that's already running: the task ignores a second start while one runs,
    # so without this the old settings would stay in effect until the next logon.
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    $action   = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg
    $trigger  = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                  -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew `
                  -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings `
        -Description "Syncs qBittorrent's listening port to the VPN's forwarded port ($Provider)." -Force | Out-Null
    Start-ScheduledTask -TaskName $TaskName
    Write-Host "Installed and started '$TaskName'. It will run every time you log on."
    Write-Host "Watch it work in: $SyncLog"
    return
}

if ($Diagnose) {
    Write-Host "== VpnPortSync for Windows v$ScriptVersion   provider: $Provider =="

    if ($Provider -in 'Auto', 'Proton') {
        Write-Host "`n== Proton VPN =="
        Get-MatchingAdapters $ProtonAdapterPattern | Format-Table Name, InterfaceDescription, Status -AutoSize | Out-String | Write-Host
        $files = Get-ProtonLogFiles | Sort-Object LastWriteTime -Descending | Select-Object -First 5
        if (-not $files) { Write-Host "No log files in: $($ProtonLogFolders -join '; ')" }
        $files | ForEach-Object { Write-Host ("{0:yyyy-MM-dd HH:mm}  {1}" -f $_.LastWriteTime, $_.FullName) }
        if ($files) {
            Write-Host "-- last 15 lines mentioning 'port' in the newest log --"
            (Read-FileTail $files[0].FullName) -split "`r?`n" | Where-Object { $_ -match 'port' } |
                Select-Object -Last 15 | ForEach-Object { Write-Host $_ }
        }
        Write-Host "Port found in the log: $(Get-ProtonLogPort)"
    }
    if ($Provider -in 'Auto', 'PIA') {
        Write-Host "`n== Private Internet Access =="
        $exe = Get-PiactlPath
        if (-not $exe) { Write-Host 'piactl.exe not found (PIA not installed, or use -PiactlPath).' }
        else {
            Write-Host "piactl:              $exe"
            Write-Host "connectionstate:     $(Invoke-Piactl @('get','connectionstate'))"
            Write-Host "requestportforward:  $(Invoke-Piactl @('get','requestportforward'))"
            Write-Host "portforward:         $(Invoke-Piactl @('get','portforward'))"
        }
    }
    if ($Provider -eq 'NatPmp') {
        Write-Host "`n== NAT-PMP gateway $NatPmpGateway =="
        # Only asks for the public address; this creates no port mapping.
        try   { Write-Host "Gateway answered. VPN public IP: $((Send-NatPmp (New-NatPmpRequest 0) 0).PublicIP)" }
        catch { Write-Host $_.Exception.Message }
    }
    if ($Provider -eq 'Static') { Write-Host "`n== Static port: $StaticPort ==" }
    if ($AdapterMatch) {
        Write-Host "`n== Adapters matching '$AdapterMatch' =="
        Get-MatchingAdapters $AdapterMatch | Format-Table Name, InterfaceDescription, Status -AutoSize | Out-String | Write-Host
    }

    if ($Provider -ne 'NatPmp') {
        $s = Get-VpnStatus
        Write-Host "`n== Result: provider $($s.Name), VPN up: $(if ($null -eq $s.Up) { 'unknown (no adapter to check)' } else { $s.Up }), port the script would use: $($s.Port) $(if ($s.Detail) { "($($s.Detail))" }) =="
    } else {
        Write-Host "`n== Result: NAT-PMP port is requested only when syncing (run -Once to try it) =="
    }
    Write-Host "== qBittorrent login method: $(Get-AuthMode) =="
    try {
        $p = Invoke-Qb '/api/v2/app/preferences'
        Write-Host "== qBittorrent is listening on: $($p.listen_port)  (UPnP: $($p.upnp)) =="
    } catch { Write-Host "== qBittorrent Web UI problem at ${QbUrl}: $($_.Exception.Message) ==" }
    return
}

if ($Once) { Sync-Once; return }

Invoke-LogCleanup
Write-Log "VpnPortSync v$ScriptVersion started (provider $Provider, checking every $IntervalSeconds s, login: $(Get-AuthMode))." -Always
while ($true) {
    try   { Invoke-LogCleanup; Sync-Once }
    catch { Write-Log "Error: $($_.Exception.Message)" }
    Start-Sleep -Seconds $IntervalSeconds
}
