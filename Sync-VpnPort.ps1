<#
.SYNOPSIS
    VpnPortSync for Windows v2.0.0  (successor to ProtonPortSync for Windows)
    https://github.com/cjspncr/VpnPortSync-Windows

    Keeps your torrent client's listening port ("port used for incoming connections")
    in sync with the port your VPN forwards to you. Works with several VPN services
    and several torrent clients.

.DESCRIPTION
    Every check (60 s by default) the script:
      1. Asks the chosen VPN "provider" whether the VPN is up and which port it forwards.
      2. Asks the torrent client, through its remote-control (Web UI / RPC) interface,
         which port it is listening on.
      3. If the two are different, sets the client's listening port to the VPN's port.
         The client keeps running; nothing is restarted.

    VPN providers (-Provider):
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
               with -StaticPort; the script keeps the client on it.

    Torrent clients (-Client), each through its own remote-control interface:
      qBittorrent   Web UI API          default http://127.0.0.1:8080
      Transmission  RPC                 default http://127.0.0.1:9091
      BiglyBT       "BiglyBT Web Remote" plugin (speaks Transmission's RPC), default :9091
      Deluge        Web UI JSON API     default http://127.0.0.1:8112
      uTorrent      Web UI API (also BitTorrent Classic), default http://127.0.0.1:8080
                    Needs Web UI "Alternative listening port" set; see README.

.NOTES
    One-time check, changes nothing:      .\Sync-VpnPort.ps1 -Diagnose
                                          .\Sync-VpnPort.ps1 -Diagnose -Provider PIA -Client Deluge
    Sync one time and exit:               .\Sync-VpnPort.ps1 -Once
    Install to run at every logon:        .\Sync-VpnPort.ps1 -Install
       (pick a provider)                  .\Sync-VpnPort.ps1 -Install -Provider PIA
       (AirVPN reserved port 38472)       .\Sync-VpnPort.ps1 -Install -Provider Static -StaticPort 38472 -AdapterMatch 'Eddie|AirVPN'
       (qBittorrent with a password)      .\Sync-VpnPort.ps1 -Install -ClientUser admin
       (qBittorrent API key)              .\Sync-VpnPort.ps1 -Install -ApiKey
       (Transmission with a login)        .\Sync-VpnPort.ps1 -Install -Client Transmission -ClientUser me
       (Deluge; asks for its password)    .\Sync-VpnPort.ps1 -Install -Client Deluge
       (uTorrent, Web UI on port 10000)   .\Sync-VpnPort.ps1 -Install -Client uTorrent -ClientUrl http://127.0.0.1:10000 -ClientUser admin
    Forget saved passwords / API key:     .\Sync-VpnPort.ps1 -ResetCredentials
    Remove the scheduled task:            .\Sync-VpnPort.ps1 -Uninstall

    -QbUrl and -QbUser (from ProtonPortSync and early 2.0 installs) still work; they are
    the same as -ClientUrl and -ClientUser.

    -Install also removes older tasks ("Proton qBittorrent Port Sync" from ProtonPortSync,
    "VPN qBittorrent Port Sync" from early 2.0 builds) so two tasks never fight over the
    port, and copies over a saved qBittorrent password / API key from ProtonPortSync.

    After a rejected login it waits 60 s, then 120, 240, 480, capped at 600 s, so a wrong
    password can't get this PC banned by the client's Web UI.

    Activity is logged to %LOCALAPPDATA%\VpnPortSync\sync.log
#>
[CmdletBinding()]
param(
    [switch]$Install,
    [switch]$Uninstall,
    [switch]$Once,
    [switch]$Diagnose,
    # qBittorrent only, with -Install: ask for an API key (qBittorrent 5.2+) and save it encrypted.
    [switch]$ApiKey,
    [switch]$ResetCredentials,
    # With -Install: never ask for a password at the console (used by the settings window,
    # which saves passwords itself). A missing password is reported in sync.log instead.
    [switch]$NoPrompt,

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

    # Which torrent client to keep in sync. See .DESCRIPTION.
    [ValidateSet('qBittorrent', 'Transmission', 'BiglyBT', 'Deluge', 'uTorrent')]
    [string]$Client = 'qBittorrent',
    # The client's Web UI / RPC address, scheme + host + port only. Blank = the client's default.
    [Alias('QbUrl')]
    [string]$ClientUrl = '',
    # Web UI / RPC user name. Blank = no login (qBittorrent localhost bypass, Transmission
    # without authentication). Deluge has no user name, only a password.
    [Alias('QbUser')]
    [string]$ClientUser = '',

    [int]$IntervalSeconds = 60,
    [int]$MaxLogDays = 7,
    [int]$MaxLogKB = 512
)

$ErrorActionPreference = 'Stop'
$ScriptVersion = '2.0.0'
$TaskName      = 'VpnPortSync'
$OldTaskNames  = @('Proton qBittorrent Port Sync',       # ProtonPortSync 1.x
                   'VPN qBittorrent Port Sync')          # VpnPortSync 2.0 pre-release builds
$DataDir       = Join-Path $env:LOCALAPPDATA 'VpnPortSync'
$OldDataDir    = Join-Path $env:LOCALAPPDATA 'ProtonPortSync'
$SyncLog       = Join-Path $DataDir 'sync.log'
New-Item -ItemType Directory -Path $DataDir -Force | Out-Null

$ClientDefaults = @{
    qBittorrent  = 'http://127.0.0.1:8080'
    Transmission = 'http://127.0.0.1:9091'
    BiglyBT      = 'http://127.0.0.1:9091'
    Deluge       = 'http://127.0.0.1:8112'
    uTorrent     = 'http://127.0.0.1:8080'
}
if (-not $ClientUrl) { $ClientUrl = $ClientDefaults[$Client] }
$ClientUrl = $ClientUrl.TrimEnd('/')
# Give up on a client request after this long. PowerShell's own default is 100 s, which made a
# wrong or firewalled address stall every check (and the window's Test) for over a minute.
$HttpTimeoutSec = 10
# Deluge's Web UI has a password but no user name.
if ($Client -eq 'Deluge') { $ClientUser = '' }

# Saved secrets, DPAPI-encrypted to this Windows account. qBittorrent keeps the 1.x file
# names so an upgrade finds them; every other client gets its own file.
function Get-PasswordFile([string]$ForClient) {
    if ($ForClient -eq 'qBittorrent') { return (Join-Path $DataDir 'qb-password.txt') }
    return (Join-Path $DataDir "$($ForClient.ToLower())-password.txt")
}
$PasswordFile = Get-PasswordFile $Client
$ApiKeyFile   = Join-Path $DataDir 'qb-apikey.txt'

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


# ================================================================ torrent clients: shared
# Every client module provides the same two calls:
#   Get-<Client>Port          -> the port the client listens on now (int)
#   Set-<Client>Port <port>   -> changes it in the running client
# Login problems are thrown as 'AUTH: <text>' so Sync-Once can back off; anything else
# counts as "client not reachable" (not running, Web UI off, wrong address).

function Save-Secret([string]$Path, [string]$Prompt) {
    $sec = Read-Host $Prompt -AsSecureString
    $sec | ConvertFrom-SecureString | Set-Content $Path
}
function Read-Secret([string]$Path) {
    $sec = Get-Content $Path | ConvertTo-SecureString
    return [System.Net.NetworkCredential]::new('', $sec).Password
}
function Get-SavedPassword {
    if (Test-Path $PasswordFile) { return (Read-Secret $PasswordFile) }
    return $null
}

# Describes the login that will be used, for the log and -Diagnose.
function Get-AuthMode {
    switch ($Client) {
        'qBittorrent' {
            if (Test-Path $ApiKeyFile) { return 'API key' }
            if ($ClientUser)           { return 'user + password' }
            return 'localhost bypass'
        }
        'Deluge' {
            if (Test-Path $PasswordFile) { return 'saved password' }
            return "Deluge's default password"
        }
        default {
            if ($ClientUser) { return 'user + password' }
            return 'no login'
        }
    }
}

function Get-HttpStatus($ErrorRecord) {
    $resp = $ErrorRecord.Exception.Response
    if ($resp) { try { return [int]$resp.StatusCode } catch { } }
    return 0
}

# Reads one header from a failed request (Windows PowerShell 5.1 and PowerShell 7 store
# the response differently).
function Get-ErrorHeader($ErrorRecord, [string]$Name) {
    $resp = $ErrorRecord.Exception.Response
    if (-not $resp) { return $null }
    try { $v = $resp.Headers[$Name]; if ($v -is [string] -and $v) { return $v } } catch { }
    try { return ($resp.Headers.GetValues($Name) | Select-Object -First 1) } catch { }
    return $null
}

# A response's body as text. PowerShell 7 hands back raw bytes when the server sends no
# Content-Type header; Windows PowerShell 5.1 always gives a string.
function Get-ResponseText($Response) {
    if ($Response.Content -is [byte[]]) { return [Text.Encoding]::UTF8.GetString($Response.Content) }
    return [string]$Response.Content
}

function Get-BasicAuthHeader {
    if (-not $ClientUser) { return @{} }
    $pw = Get-SavedPassword
    if ($null -eq $pw) { throw "AUTH: No saved password for '$ClientUser'. Run -Install -Client $Client -ClientUser $ClientUser to save one." }
    $token = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${ClientUser}:$pw"))
    return @{ Authorization = "Basic $token" }
}

$script:Session     = $null      # web session (cookies) for clients that use one
$script:Headers     = $null
$script:ClientToken = $null      # Transmission session id / uTorrent token
$script:AuthBackoff = 0
$script:AuthRetryAt = [datetime]::MinValue

function Reset-ClientSession { $script:Session = $null; $script:Headers = $null; $script:ClientToken = $null }

# ================================================================ client: qBittorrent (Web UI API v2)
function Connect-Qb {
    $script:Session = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $script:Headers = @{ Referer = $ClientUrl }   # qBittorrent's cross-site request check wants this
    switch (Get-AuthMode) {
        'API key' { $script:Headers.Authorization = "Bearer $(Read-Secret $ApiKeyFile)" }
        'user + password' {
            $pw = Get-SavedPassword
            if ($null -eq $pw) {
                Reset-ClientSession
                throw 'AUTH: No saved Web UI password. Run -Install -ClientUser <name> to save one.'
            }
            try {
                $r = Invoke-WebRequest -TimeoutSec $HttpTimeoutSec -Uri "$ClientUrl/api/v2/auth/login" -Method Post -UseBasicParsing `
                     -Body @{ username = $ClientUser; password = $pw } -Headers $script:Headers -WebSession $script:Session
            } catch {
                Reset-ClientSession
                if ((Get-HttpStatus $_) -eq 403) {
                    throw 'AUTH: qBittorrent refused the login (HTTP 403). This PC is probably temporarily banned after failed logins.'
                }
                throw
            }
            if ((Get-ResponseText $r) -notmatch '^Ok') {
                Reset-ClientSession
                throw 'AUTH: qBittorrent rejected the user name or password.'
            }
        }
    }
}

function Invoke-Qb([string]$Path, [hashtable]$Body, [switch]$NoRetry) {
    if (-not $script:Session) { Connect-Qb }
    $p = @{ Uri = "$ClientUrl$Path"; TimeoutSec = $HttpTimeoutSec; WebSession = $script:Session; Headers = $script:Headers; UseBasicParsing = $true }
    if ($Body) { $p.Method = 'Post'; $p.Body = $Body }
    try { return Invoke-RestMethod @p }
    catch {
        $status = Get-HttpStatus $_
        if ($status -eq 401 -or $status -eq 403) {
            # With a password, this usually means the session expired (qBittorrent restarted).
            if ((Get-AuthMode) -eq 'user + password' -and -not $NoRetry) {
                Connect-Qb
                return Invoke-Qb -Path $Path -Body $Body -NoRetry
            }
            Reset-ClientSession
            throw "AUTH: qBittorrent refused the request (HTTP $status) using $(Get-AuthMode). Check the API key or password, or the localhost bypass setting."
        }
        Reset-ClientSession
        throw
    }
}

function Get-qBittorrentPort { return [int](Invoke-Qb '/api/v2/app/preferences').listen_port }
function Set-qBittorrentPort([int]$Port) {
    # upnp=false and random_port=false keep qBittorrent from changing the port on its own.
    $json = @{ listen_port = $Port; upnp = $false; random_port = $false } | ConvertTo-Json -Compress
    Invoke-Qb '/api/v2/app/setPreferences' -Body @{ json = $json } | Out-Null
}
function Get-qBittorrentInfo { $p = Invoke-Qb '/api/v2/app/preferences'; "listening on $($p.listen_port)  (UPnP/NAT-PMP: $($p.upnp), random port: $($p.random_port))" }

# ================================================================ client: Transmission / BiglyBT (RPC)
# POST JSON to /transmission/rpc. The first call answers HTTP 409 with an
# X-Transmission-Session-Id header that must be sent back (cross-site request protection).
function Invoke-TrRpc([string]$Method, [hashtable]$Arguments, [int]$Attempt = 0) {
    $headers = Get-BasicAuthHeader
    if ($script:ClientToken) { $headers['X-Transmission-Session-Id'] = $script:ClientToken }
    $body = @{ method = $Method; arguments = $Arguments } | ConvertTo-Json -Depth 5 -Compress
    try {
        $r = Invoke-WebRequest -TimeoutSec $HttpTimeoutSec -Uri "$ClientUrl/transmission/rpc" -Method Post -UseBasicParsing `
             -ContentType 'application/json' -Body $body -Headers $headers
    } catch {
        $status = Get-HttpStatus $_
        if ($status -eq 409 -and $Attempt -lt 2) {
            $script:ClientToken = Get-ErrorHeader $_ 'X-Transmission-Session-Id'
            return Invoke-TrRpc $Method $Arguments ($Attempt + 1)
        }
        Reset-ClientSession
        if ($status -eq 401 -or $status -eq 403) {
            throw "AUTH: $Client refused the login (HTTP $status). Check the user name / password, or turn authentication off in its remote settings."
        }
        throw
    }
    $res = (Get-ResponseText $r) | ConvertFrom-Json
    if ($res.result -ne 'success') { throw "$Client RPC said: $($res.result)" }
    return $res.arguments
}

function Get-TransmissionPort { return [int](Invoke-TrRpc 'session-get' @{ fields = @('peer-port') }).'peer-port' }
function Set-TransmissionPort([int]$Port) {
    # Also turns off "random port on start" and UPnP/NAT-PMP so the client can't move the
    # port itself. BiglyBT ignores the keys it doesn't support.
    Invoke-TrRpc 'session-set' @{ 'peer-port' = $Port; 'peer-port-random-on-start' = $false; 'port-forwarding-enabled' = $false } | Out-Null
}
function Get-TransmissionInfo {
    $a = Invoke-TrRpc 'session-get' @{ fields = @('peer-port', 'port-forwarding-enabled', 'peer-port-random-on-start', 'version') }
    "listening on $($a.'peer-port')  (UPnP/NAT-PMP: $($a.'port-forwarding-enabled'), random port: $($a.'peer-port-random-on-start'), version: $($a.version))"
}
function Get-BiglyBTPort { Get-TransmissionPort }
function Set-BiglyBTPort([int]$Port) { Set-TransmissionPort $Port }
function Get-BiglyBTInfo { Get-TransmissionInfo }

# ================================================================ client: Deluge (Web UI JSON-RPC)
# POST {"method","params","id"} to /json with the session cookie from auth.login.
# The Web UI must also be connected to a Deluge daemon; the script connects it to the
# first daemon in its list if it isn't.
$script:DelugeId = 0
function Invoke-DelugeRaw([string]$Method, [object[]]$Params) {
    $script:DelugeId++
    $body = @{ method = $Method; params = $Params; id = $script:DelugeId } | ConvertTo-Json -Depth 6 -Compress
    $r = Invoke-WebRequest -TimeoutSec $HttpTimeoutSec -Uri "$ClientUrl/json" -Method Post -UseBasicParsing -ContentType 'application/json' `
         -Body $body -WebSession $script:Session
    return ((Get-ResponseText $r) | ConvertFrom-Json)
}

function Connect-Deluge {
    $script:Session = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $pw = Get-SavedPassword
    if ($null -eq $pw) { $pw = 'deluge' }     # Deluge Web UI's out-of-the-box password
    try { $res = Invoke-DelugeRaw 'auth.login' @($pw) } catch { Reset-ClientSession; throw }
    if ($res.result -ne $true) {
        Reset-ClientSession
        throw "AUTH: Deluge rejected the Web UI password ($(Get-AuthMode))."
    }
    if ((Invoke-DelugeRaw 'web.connected' @()).result -ne $true) {
        $hosts = @((Invoke-DelugeRaw 'web.get_hosts' @()).result)
        foreach ($h in $hosts) {
            [void](Invoke-DelugeRaw 'web.connect' @($h[0]))
            if ((Invoke-DelugeRaw 'web.connected' @()).result -eq $true) { return }
        }
        Reset-ClientSession
        throw 'Deluge Web UI is not connected to a Deluge daemon. Open the Web UI once and connect it in Connection Manager.'
    }
}

function Invoke-Deluge([string]$Method, [object[]]$Params, [switch]$NoRetry) {
    if (-not $script:Session) { Connect-Deluge }
    try { $res = Invoke-DelugeRaw $Method $Params } catch { Reset-ClientSession; throw }
    if ($res.error) {
        # Code 1 = not authenticated: the Web UI restarted or the session timed out.
        if ($res.error.code -eq 1 -and -not $NoRetry) { Reset-ClientSession; return Invoke-Deluge $Method $Params -NoRetry }
        Reset-ClientSession
        throw "Deluge said: $($res.error.message)"
    }
    return $res.result
}

function Get-DelugePort {
    $ports = @(Invoke-Deluge 'core.get_config_value' @('listen_ports'))
    return [int]$ports[0]
}
function Set-DelugePort([int]$Port) {
    # listen_ports is a [first, last] range; both ends set to the one forwarded port.
    $cfg = @{ listen_ports = @($Port, $Port); random_port = $false; upnp = $false; natpmp = $false }
    [void](Invoke-Deluge 'core.set_config' @($cfg))
}
function Get-DelugeInfo {
    $c = Invoke-Deluge 'core.get_config_values' @(, @('listen_ports', 'random_port', 'upnp', 'natpmp'))
    "listen_ports $($c.listen_ports -join '-')  (random port: $($c.random_port), UPnP: $($c.upnp), NAT-PMP: $($c.natpmp))"
}

# ================================================================ client: uTorrent / BitTorrent Classic (Web UI API)
# Basic-auth login; each request also needs a token from /gui/token.html, which is tied
# to the GUID cookie, so one web session is kept.
function Connect-uTorrent {
    if (-not $ClientUser) { throw 'AUTH: uTorrent needs the Web UI user name (-ClientUser) and password.' }
    $script:Session = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $script:Headers = Get-BasicAuthHeader
    try {
        $r = Invoke-WebRequest -TimeoutSec $HttpTimeoutSec -Uri "$ClientUrl/gui/token.html" -UseBasicParsing -Headers $script:Headers -WebSession $script:Session
    } catch {
        $status = Get-HttpStatus $_
        Reset-ClientSession
        if ($status -eq 401) { throw 'AUTH: uTorrent rejected the Web UI user name or password.' }
        throw
    }
    if ((Get-ResponseText $r) -notmatch "id=['""]token['""][^>]*>([^<]+)<") { Reset-ClientSession; throw 'uTorrent Web UI did not return a token.' }
    $script:ClientToken = $Matches[1]
}

function Invoke-uTorrent([string]$Query, [switch]$NoRetry) {
    if (-not $script:Session) { Connect-uTorrent }
    try {
        $r = Invoke-WebRequest -TimeoutSec $HttpTimeoutSec -Uri "$ClientUrl/gui/?token=$($script:ClientToken)&$Query" -UseBasicParsing `
             -Headers $script:Headers -WebSession $script:Session
        return ((Get-ResponseText $r) | ConvertFrom-Json)
    } catch {
        $status = Get-HttpStatus $_
        Reset-ClientSession
        # 400 "invalid request" = the token expired; get a new one once.
        if ($status -eq 400 -and -not $NoRetry) { return Invoke-uTorrent $Query -NoRetry }
        if ($status -eq 401) { throw 'AUTH: uTorrent rejected the Web UI user name or password.' }
        throw
    }
}

function Get-uTorrentSettings {
    $s = @{}
    foreach ($row in (Invoke-uTorrent 'action=getsettings').settings) { $s[[string]$row[0]] = $row[2] }
    return $s
}
function Get-uTorrentPort { return [int](Get-uTorrentSettings)['bind_port'] }
function Set-uTorrentPort([int]$Port) {
    # If the Web UI has no alternative port it shares the torrent port, and moving that
    # port would cut this script off from uTorrent.
    $webPort = ([Uri]$ClientUrl).Port
    if ($webPort -eq (Get-uTorrentPort)) {
        throw "uTorrent's Web UI is on its torrent port ($webPort). Set Preferences > Advanced > Web UI > Alternative listening port (e.g. 10000) and use that in the address."
    }
    [void](Invoke-uTorrent "action=setsetting&s=bind_port&v=$Port")
}
function Get-uTorrentInfo {
    $s = Get-uTorrentSettings
    "listening on $($s['bind_port'])  (UPnP: $($s['upnp']), NAT-PMP: $($s['natpmp']), random port on start: $($s['rand_port_on_start']))"
}

# ================================================================ client dispatcher
function Get-ClientPort            { & "Get-$($Client)Port" }
function Set-ClientPort([int]$Port) { & "Set-$($Client)Port" $Port }
function Get-ClientInfo            { & "Get-$($Client)Info" }

# ================================================================ one check
function Sync-Once {
    # The VPN is asked first, every check, even while client logins are backing off,
    # because the NatPmp provider renews its port mapping during this call.
    $vpn = Get-VpnStatus
    if ($vpn.Up -eq $false -or -not $vpn.Port) {
        Write-Log "[$($vpn.Name)] Waiting: $($vpn.Detail.TrimEnd('.'))."
        return
    }

    if ((Get-Date) -lt $script:AuthRetryAt) { return }

    try { $current = Get-ClientPort }
    catch {
        $msg = $_.Exception.Message
        if ($msg -like 'AUTH:*') {
            $script:AuthBackoff = if ($script:AuthBackoff -eq 0) { 60 } else { [Math]::Min(600, $script:AuthBackoff * 2) }
            $script:AuthRetryAt = (Get-Date).AddSeconds($script:AuthBackoff)
            Write-Log "$($msg.Substring(5).Trim()) Next try in $($script:AuthBackoff) s." -Always
        } else {
            Write-Log "$Client not reachable at $ClientUrl ($msg); waiting."
        }
        return
    }
    $script:AuthBackoff = 0

    if ($current -eq $vpn.Port) { Write-Log "[$($vpn.Name)] In sync: $Client is listening on $($vpn.Port)."; return }

    Set-ClientPort $vpn.Port
    Write-Log "[$($vpn.Name)] Updated $Client listening port: $current -> $($vpn.Port)" -Always
}

# ================================================================ modes
if ($Uninstall) {
    foreach ($t in @($TaskName) + $OldTaskNames) {
        if (Get-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue) {
            Stop-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $t -Confirm:$false
            Write-Host "Removed scheduled task '$t'."
        }
    }
    return
}

if ($ResetCredentials) {
    Remove-Item (Join-Path $DataDir 'qb-apikey.txt'), (Join-Path $DataDir '*-password.txt') -Force -ErrorAction SilentlyContinue
    Write-Host 'Deleted all saved passwords and the API key. Run -Install again to save new ones.'
    return
}

if ($Install) {
    # Moving up from ProtonPortSync 1.x: take over its saved qBittorrent login.
    foreach ($name in 'qb-password.txt', 'qb-apikey.txt') {
        $old = Join-Path $OldDataDir $name; $new = Join-Path $DataDir $name
        if ((Test-Path $old) -and -not (Test-Path $new)) {
            Copy-Item $old $new
            Write-Host "Copied saved $name from ProtonPortSync."
        }
    }
    # Remove older tasks so two copies never set the port at the same time.
    foreach ($t in $OldTaskNames) {
        if (Get-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue) {
            Stop-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $t -Confirm:$false
            Write-Host "Removed the older task '$t' (this one replaces it)."
        }
    }

    if ($ApiKey -and $NoPrompt) { throw '-ApiKey asks for the key at the console, so it cannot be used with -NoPrompt.' }
    if ($ApiKey) {
        if ($Client -ne 'qBittorrent') { throw '-ApiKey is only for qBittorrent.' }
        Save-Secret $ApiKeyFile 'qBittorrent API key (Tools > Options > Web UI)'
        Write-Host "API key saved (encrypted to your Windows account) at $ApiKeyFile"
    }
    # Asks for a password only if one isn't saved yet (-ResetCredentials to change it).
    $needPassword = ($ClientUser -and -not ($Client -eq 'qBittorrent' -and (Test-Path $ApiKeyFile)))
    if ($needPassword -and -not (Test-Path $PasswordFile) -and -not $NoPrompt) {
        Save-Secret $PasswordFile "$Client Web UI password for '$ClientUser'"
        Write-Host "Password saved (encrypted to your Windows account) at $PasswordFile"
    }
    if ($Client -eq 'Deluge' -and -not (Test-Path $PasswordFile) -and -not $NoPrompt) {
        $sec = Read-Host "Deluge Web UI password (press Enter to keep Deluge's default, 'deluge')" -AsSecureString
        if ($sec.Length -gt 0) {
            $sec | ConvertFrom-SecureString | Set-Content $PasswordFile
            Write-Host "Password saved (encrypted to your Windows account) at $PasswordFile"
        }
    }
    Write-Host "Provider: $Provider    Client: $Client at $ClientUrl    Login: $(Get-AuthMode)"

    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Provider $Provider" +
           " -Client $Client -ClientUrl `"$ClientUrl`" -IntervalSeconds $IntervalSeconds -MaxLogDays $MaxLogDays -MaxLogKB $MaxLogKB"
    if ($ClientUser)                                { $arg += " -ClientUser `"$ClientUser`"" }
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
        -Description "Keeps $Client's listening port on the VPN's forwarded port ($Provider)." -Force | Out-Null
    Start-ScheduledTask -TaskName $TaskName
    Write-Host "Installed and started '$TaskName'. It will run every time you log on."
    Write-Host "Watch it work in: $SyncLog"
    return
}

if ($Diagnose) {
    Write-Host "== VpnPortSync for Windows v$ScriptVersion   provider: $Provider   client: $Client =="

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
    Write-Host "== $Client at $ClientUrl, login: $(Get-AuthMode) =="
    try   { Write-Host "== $Client is $(Get-ClientInfo) ==" }
    catch { Write-Host "== $Client problem at ${ClientUrl}: $($_.Exception.Message -replace '^AUTH:\s*', '') ==" }
    return
}

if ($Once) { Sync-Once; return }

Invoke-LogCleanup
Write-Log "VpnPortSync v$ScriptVersion started (provider $Provider, client $Client at $ClientUrl, checking every $IntervalSeconds s, login: $(Get-AuthMode))." -Always
while ($true) {
    try   { Invoke-LogCleanup; Sync-Once }
    catch { Write-Log "Error: $($_.Exception.Message)" }
    Start-Sleep -Seconds $IntervalSeconds
}
