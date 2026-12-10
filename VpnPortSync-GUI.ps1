<#
.SYNOPSIS
    VpnPortSync for Windows - settings window and installer
    https://github.com/cjspncr/VpnPortSync-Windows

.DESCRIPTION
    Start it with VpnPortSync.cmd (double-click), or from the Start Menu after the first Apply.

    The window loads the settings currently in use. Changing anything enables Apply.
    Apply (Install, the first time):
      1. Stops the running sync.
      2. Copies the scripts to %LOCALAPPDATA%\Programs\VpnPortSync and adds a
         "VpnPortSync" Start Menu shortcut.
      3. Saves the torrent client's password (or qBittorrent API key), encrypted to your Windows account.
      4. Runs Sync-VpnPort.ps1 -Install with the window's settings, which (re)creates the
         logon task and starts it.
    Nothing changes until you click Apply.

    Needs administrator rights to create the logon task, so it asks (UAC) when it opens.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

# ================================================================ paths and names
$AppName      = 'VpnPortSync'
$TaskName     = 'VpnPortSync'
$InstallDir   = Join-Path $env:LOCALAPPDATA 'Programs\VpnPortSync'
$DataDir      = Join-Path $env:LOCALAPPDATA 'VpnPortSync'
$SyncLog      = Join-Path $DataDir 'sync.log'
$ApiKeyFile   = Join-Path $DataDir 'qbittorrent-apikey.txt'
$Shortcut     = Join-Path ([Environment]::GetFolderPath('Programs')) 'VpnPortSync.lnk'
$AppFiles     = @('Sync-VpnPort.ps1', 'Update-VpnPortSync.ps1', 'VpnPortSync-GUI.ps1', 'VpnPortSync.cmd', 'VpnPortSync.exe')
# Set by VpnPortSync.exe when it opens this window: the exe's own path. The exe keeps its
# scripts inside itself and writes them to a separate folder, so it isn't next to them.
$LauncherExe  = $env:VPNPORTSYNC_EXE
$Providers    = @('Auto', 'NatPmp', 'PIA', 'Proton', 'Static')
$ProviderHelp = @{
    ''     = 'Choose how your VPN gives you its forwarded port.'
    Auto   = 'Whichever supported VPN app is connected (PIA or Proton VPN).'
    NatPmp = 'A VPN used without its app that supports NAT-PMP (e.g. a WireGuard config with port forwarding on).'
    PIA    = 'Private Internet Access app, with Request Port Forwarding on.'
    Proton = 'Proton VPN app, with Port forwarding on.'
    Static = 'A fixed port you reserved on the VPN website (AirVPN, TorGuard, Windscribe...).'
}
$Clients      = @('BiglyBT', 'Deluge', 'qBittorrent', 'Transmission', 'uTorrent')
$ClientUrls   = @{
    qBittorrent = 'http://127.0.0.1:8080'; Transmission = 'http://127.0.0.1:9091'; BiglyBT = 'http://127.0.0.1:9091'
    Deluge = 'http://127.0.0.1:8112'; uTorrent = 'http://127.0.0.1:8080'
}
$ClientHelp   = @{
    ''           = 'Choose the torrent client to keep in sync.'
    qBittorrent  = 'Tools > Options > Web UI: turn it on, IP address 127.0.0.1.'
    Transmission = 'Edit > Preferences > Remote: allow remote access (port 9091).'
    BiglyBT      = 'Install the "BiglyBT Web Remote" plugin (Tools > Plugins); default port 9091.'
    Deluge       = 'Preferences > Plugins: enable WebUi (port 8112).'
    uTorrent     = 'Also BitTorrent Classic. Preferences > Advanced > Web UI: turn it on and set an Alternative listening port.'
}
# What each login radio button means for each client. $null = not offered for that client.
$LoginLabels  = @{
    qBittorrent  = @{ Bypass = 'Localhost bypass'; Password = 'User + password'; ApiKey = 'API key (5.2+)' }
    Transmission = @{ Bypass = 'No login';         Password = 'User + password'; ApiKey = $null }
    BiglyBT      = @{ Bypass = 'No login';         Password = 'User + password'; ApiKey = $null }
    Deluge       = @{ Bypass = 'Default (deluge)'; Password = 'Password';        ApiKey = $null }
    uTorrent     = @{ Bypass = $null;              Password = 'User + password'; ApiKey = $null }
}
$Defaults = @{
    Provider = ''; StaticPort = 0; NatPmpGateway = '10.2.0.1'; AdapterMatch = ''; PiactlPath = ''
    Client = ''; ClientUrl = ''; ClientUser = ''
    IntervalSeconds = 15; MaxLogDays = 7; MaxLogKB = 512
}

# ================================================================ logic (no window code)
# Same file names Sync-VpnPort.ps1 uses: <client>-password.txt, qbittorrent-apikey.txt.
function Get-PasswordFile([string]$Client) { return (Join-Path $DataDir "$($Client.ToLower())-password.txt") }


# Looks up one task. Uses Task Scheduler's COM interface, which answers in milliseconds;
# Get-ScheduledTask goes through WMI and can take a large part of a second per call, which
# froze the window when it ran on every refresh. Falls back to Get-ScheduledTask if COM fails.
$script:TaskService = $null
function Get-TaskInfo([string]$Name) {
    if ($null -eq $script:TaskService) {
        try { $svc = New-Object -ComObject Schedule.Service; $svc.Connect(); $script:TaskService = $svc }
        catch { $script:TaskService = $false }
    }
    if ($script:TaskService) {
        try { $t = $script:TaskService.GetFolder('\').GetTask($Name) } catch { return $null }   # not found
        $states = @{ 0 = 'Unknown'; 1 = 'Disabled'; 2 = 'Queued'; 3 = 'Ready'; 4 = 'Running' }
        return [pscustomobject]@{ TaskName = $Name; State = $states[[int]$t.State]; Arguments = $t.Definition.Actions.Item(1).Arguments }
    }
    $t = Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue
    if (-not $t) { return $null }
    return [pscustomobject]@{ TaskName = $t.TaskName; State = [string]$t.State; Arguments = $t.Actions[0].Arguments }
}

function Get-InstalledTask { return (Get-TaskInfo $TaskName) }

# Reads the settings out of the installed task's command line. Returns $null if no task.
function Get-InstalledSettings {
    $task = Get-InstalledTask
    if (-not $task) { return $null }
    $s = @{}
    foreach ($k in $Defaults.Keys) { $s[$k] = $Defaults[$k] }
    $a = $task.Arguments
    if ($a -match '-File\s+"([^"]+)"')                 { $s.ScriptPath = $Matches[1] }
    if ($a -match '-Provider\s+(\w+)')                 { $s.Provider = $Matches[1] }
    if ($a -match '-Client\s+(\w+)')                   { $s.Client = $Matches[1] }
    if ($a -match '-ClientUrl\s+"([^"]+)"')            { $s.ClientUrl = $Matches[1] }
    if ($a -match '-ClientUser\s+"([^"]+)"')           { $s.ClientUser = $Matches[1] }
    if ($a -match '-IntervalSeconds\s+(\d+)')          { $s.IntervalSeconds = [int]$Matches[1] }
    if ($a -match '-MaxLogDays\s+(\d+)')               { $s.MaxLogDays = [int]$Matches[1] }
    if ($a -match '-MaxLogKB\s+(\d+)')                 { $s.MaxLogKB = [int]$Matches[1] }
    if ($a -match '-StaticPort\s+(\d+)')               { $s.StaticPort = [int]$Matches[1] }
    if ($a -match '-NatPmpGateway\s+"([^"]+)"')        { $s.NatPmpGateway = $Matches[1] }
    if ($a -match '-AdapterMatch\s+"([^"]+)"')         { $s.AdapterMatch = $Matches[1] }
    if ($a -match '-PiactlPath\s+"([^"]+)"')           { $s.PiactlPath = $Matches[1] }
    return $s
}

# Which logins are saved for a client. For qBittorrent an API key wins over a password
# (same order the sync script uses).
function Get-SavedLogin([string]$Client) {
    if (-not $Client) { return [pscustomobject]@{ ApiKey = $false; Password = $false } }
    $key = ($Client -eq 'qBittorrent') -and (Test-Path $ApiKeyFile)
    [pscustomobject]@{ ApiKey = [bool]$key; Password = [bool](Test-Path (Get-PasswordFile $Client)) }
}

# Same encryption the sync script uses (Windows DPAPI, current user only).
function Save-SecretText([string]$Path, [string]$Plain) {
    New-Item -ItemType Directory -Path (Split-Path $Path) -Force | Out-Null
    # Build the SecureString one character at a time; the result is the same as
    # Read-Host -AsSecureString in the sync script, without passing plain text to a cmdlet.
    $sec = New-Object System.Security.SecureString
    foreach ($ch in $Plain.ToCharArray()) { $sec.AppendChar($ch) }
    $sec.MakeReadOnly()
    $sec | ConvertFrom-SecureString | Set-Content $Path
}

# Returns a list of problems with the settings; empty = OK.
function Test-Settings($s) {
    $err = @()
    if (-not $s.Provider) { $err += 'Choose your VPN provider.' }
    if (-not $s.Client)   { $err += 'Choose your torrent client.'; return , $err }
    if ($s.Provider -eq 'Static' -and ($s.StaticPort -lt 1024 -or $s.StaticPort -gt 65535)) {
        $err += 'Static needs the port you reserved on the VPN website (1024-65535).'
    }
    if ($s.Provider -eq 'NatPmp' -and $s.NatPmpGateway -notmatch '^\d{1,3}(\.\d{1,3}){3}$') {
        $err += 'NAT-PMP gateway must be an IPv4 address like 10.2.0.1.'
    }
    if ($s.ClientUrl -notmatch '^https?://[^/\s]+$') {
        $err += 'Client address must look like http://127.0.0.1:8080 (no path at the end).'
    }
    if ($s.AdapterMatch) {
        try { [void][regex]::new($s.AdapterMatch) } catch { $err += 'Adapter name match is not a valid pattern.' }
    }
    $saved = Get-SavedLogin $s.Client
    if ($s.Client -eq 'uTorrent' -and $s.Login -ne 'Password') { $err += 'uTorrent needs its Web UI user name and password.' }
    if ($s.Login -eq 'Password') {
        if ($s.Client -ne 'Deluge' -and -not $s.ClientUser) { $err += 'Enter the Web UI user name.' }
        if (-not $s.Secret -and -not $saved.Password) { $err += 'Enter the password (none is saved yet).' }
    }
    if ($s.Login -eq 'ApiKey' -and -not $s.Secret -and -not $saved.ApiKey) {
        $err += 'Paste the qBittorrent API key (none is saved yet).'
    }
    if ($s.Client -eq 'uTorrent' -and $s.ClientUrl -match ':(\d+)$' -and [int]$Matches[1] -eq [int]$s.StaticPort -and $s.Provider -eq 'Static') {
        $err += 'uTorrent''s Web UI port can''t be the same as the torrent port. Set an Alternative listening port in uTorrent.'
    }
    return , $err
}

# Turns the window's settings into the parameters for Sync-VpnPort.ps1.
function Get-SyncParameters($s) {
    $p = @{
        Provider = $s.Provider; Client = $s.Client; ClientUrl = $s.ClientUrl; IntervalSeconds = [int]$s.IntervalSeconds
        MaxLogDays = [int]$s.MaxLogDays; MaxLogKB = [int]$s.MaxLogKB
    }
    if ($s.Login -eq 'Password' -and $s.Client -ne 'Deluge') { $p.ClientUser = $s.ClientUser }
    if ($s.Provider -eq 'Static')                      { $p.StaticPort = [int]$s.StaticPort }
    if ($s.NatPmpGateway -and $s.NatPmpGateway -ne '10.2.0.1') { $p.NatPmpGateway = $s.NatPmpGateway }
    if ($s.AdapterMatch)                               { $p.AdapterMatch = $s.AdapterMatch }
    if ($s.PiactlPath)                                 { $p.PiactlPath = $s.PiactlPath }
    return $p
}

# Saves the login the user picked, for the chosen client.
function Save-Login($s) {
    $pwFile = Get-PasswordFile $s.Client
    $oldKeys = @($ApiKeyFile)
    switch ($s.Login) {
        'ApiKey'   { if ($s.Secret) { Save-SecretText $ApiKeyFile $s.Secret } }
        'Password' {
            if ($s.Secret) { Save-SecretText $pwFile $s.Secret }
            # A saved qBittorrent API key always wins, so it has to go to switch to a password.
            if ($s.Client -eq 'qBittorrent') { Remove-Item $oldKeys -Force -ErrorAction SilentlyContinue }
        }
        'Bypass' {
            if ($s.Client -eq 'qBittorrent') { Remove-Item $oldKeys -Force -ErrorAction SilentlyContinue }
            # Deluge's "Default password" means: no saved password.
            if ($s.Client -eq 'Deluge') { Remove-Item $pwFile -Force -ErrorAction SilentlyContinue }
        }
    }
}

# Copies the app into the install folder (skipped for files already there) and makes the shortcut.
# Where an app file comes from: the scripts from the window's own folder, the exe from where
# it was started.
function Get-SourcePath([string]$SourceDir, [string]$Name) {
    if ($Name -eq 'VpnPortSync.exe' -and $LauncherExe) { return $LauncherExe }
    return (Join-Path $SourceDir $Name)
}

function Install-AppFiles([string]$SourceDir) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
    $lines = @()
    foreach ($f in $AppFiles) {
        $src = Get-SourcePath $SourceDir $f
        $dst = Join-Path $InstallDir $f
        if (-not (Test-Path $src)) { continue }
        if ([IO.Path]::GetFullPath($src) -ne [IO.Path]::GetFullPath($dst)) {
            Copy-Item $src $dst -Force
            $lines += "Copied $f to $InstallDir"
        }
        Unblock-File $dst -ErrorAction SilentlyContinue   # removes the "downloaded from the internet" mark
    }
    if (-not (Test-Path (Join-Path $InstallDir 'Sync-VpnPort.ps1'))) {
        throw "Sync-VpnPort.ps1 must be in the same folder as this window's script ($SourceDir)."
    }
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut($Shortcut)
    $exe = Join-Path $InstallDir 'VpnPortSync.exe'
    if (Test-Path $exe) {
        # Installed from the exe: the shortcut opens the exe (its icon, no console window).
        $lnk.TargetPath = $exe
        $lnk.Arguments  = ''
        $lnk.IconLocation = "$exe,0"
    } else {
        $lnk.TargetPath  = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $lnk.Arguments   = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$(Join-Path $InstallDir 'VpnPortSync-GUI.ps1')`""
    }
    $lnk.Description = 'VpnPortSync settings'
    $lnk.WorkingDirectory = $InstallDir
    $lnk.Save()
    return $lines
}

# Runs Sync-VpnPort.ps1 in this process and returns everything it printed.
function Invoke-SyncScript([string]$Path, [hashtable]$Params) {
    return (& $Path @Params *>&1 | Out-String).Trim()
}

# Starts Sync-VpnPort.ps1 on a background thread (its own runspace) so the window keeps
# responding while Test or Apply waits on the network or Task Scheduler.
function Start-SyncJob([string]$Path, [hashtable]$Params) {
    $ps = [powershell]::Create()
    [void]$ps.AddScript({ param($p, $a) (& $p @a *>&1 | Out-String).Trim() }).AddArgument($Path).AddArgument($Params)
    return [pscustomobject]@{ PS = $ps; Handle = $ps.BeginInvoke() }
}

# Collects a finished job: Output = what the script printed, Error = why it stopped, if it did.
function Receive-SyncJob($Job) {
    $out = ''; $err = $null
    try {
        $out = ($Job.PS.EndInvoke($Job.Handle) | Out-String).Trim()
        if ($Job.PS.HadErrors -and $Job.PS.Streams.Error.Count) { $err = ($Job.PS.Streams.Error | ForEach-Object { $_.ToString() }) -join "`n" }
    } catch {
        $err = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
    } finally { $Job.PS.Dispose() }
    return [pscustomobject]@{ Output = $out; Error = $err }
}

# $true when this window was opened from a downloaded copy whose scripts differ from the
# installed ones, i.e. Apply would install a new version.
function Test-NewerFiles([string]$SourceDir) {
    if ([IO.Path]::GetFullPath($SourceDir).TrimEnd('\', '/') -eq [IO.Path]::GetFullPath($InstallDir).TrimEnd('\', '/')) { return $false }
    foreach ($f in $AppFiles) {
        $src = Get-SourcePath $SourceDir $f; $dst = Join-Path $InstallDir $f
        if (-not (Test-Path $src)) { continue }
        if (-not (Test-Path $dst)) { return $true }
        if ((Get-FileHash $src).Hash -ne (Get-FileHash $dst).Hash) { return $true }
    }
    return $false
}

# Short on purpose: the status line is one row, about 55 characters of bold text.
# NotRunning is also read by the window to offer a Start button.
$script:NotRunning = $false
function Get-TaskStatus {
    $t = Get-InstalledTask
    $script:NotRunning = [bool]($t -and [string]$t.State -ne 'Running')
    if (-not $t) { return 'Not installed: choose settings, then Install.' }
    switch ([string]$t.State) {
        'Running' { return 'Running (starts at every logon).' }
        'Ready'   { return 'Installed but stopped. Click Start (see the log).' }
        default   { return "Installed, state: $($t.State)." }
    }
}

# ---- theme preference (window only; not a sync setting)
$GuiPrefsFile = Join-Path $DataDir 'gui.json'
$Themes = @('System', 'Light', 'Dark')

function Get-ThemeChoice {
    try {
        $t = (Get-Content $GuiPrefsFile -Raw -ErrorAction Stop | ConvertFrom-Json).Theme
        if ($Themes -contains $t) { return $t }
    } catch { }
    return 'System'
}
function Save-ThemeChoice([string]$Theme) {
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
    @{ Theme = $Theme } | ConvertTo-Json | Set-Content $GuiPrefsFile
}
# Windows' own "Choose your app mode": AppsUseLightTheme = 0 means dark. Missing (older
# Windows) means light.
function Test-SystemDark {
    try { return ((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop).AppsUseLightTheme -eq 0) }
    catch { return $false }
}
function Test-DarkWanted([string]$Theme) {
    switch ($Theme) { 'Dark' { $true } 'Light' { $false } default { Test-SystemDark } }
}

# ================================================================ window
# Stop here when the file is only being loaded for its functions (tests, other scripts).
if ($MyInvocation.InvocationName -eq '.') { return }

# The logon task needs administrator rights. Re-open elevated (same Windows account if
# it is an administrator, so the saved login and log stay in the same place).
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    try {
        Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$PSCommandPath`""
    } catch {
        Add-Type -AssemblyName System.Windows.Forms
        [void][System.Windows.Forms.MessageBox]::Show('VpnPortSync needs administrator rights to create its logon task.', $AppName, 'OK', 'Warning')
    }
    return
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = "$AppName settings"
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$form.AutoScaleMode = 'Font'
$form.ClientSize = New-Object System.Drawing.Size(620, 784)
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.StartPosition = 'CenterScreen'
# The exe's icon when opened from VpnPortSync.exe, otherwise PowerShell's.
$iconSource = if ($LauncherExe -and (Test-Path $LauncherExe)) { $LauncherExe } else { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
try { $form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon($iconSource) } catch { }
$tip = New-Object System.Windows.Forms.ToolTip

function Add-Control($Parent, $Type, $X, $Y, $W, $H, $Text) {
    $c = New-Object "System.Windows.Forms.$Type"
    $c.Location = New-Object System.Drawing.Point($X, $Y)
    $c.Size = New-Object System.Drawing.Size($W, $H)
    if ($null -ne $Text) { $c.Text = $Text }
    $Parent.Controls.Add($c)
    return $c
}
function Add-Label($Parent, $X, $Y, $Text, $W = 115) {
    $l = Add-Control $Parent 'Label' $X ($Y + 3) $W 20 $Text
    return $l
}
function New-Number($Parent, $X, $Y, $Min, $Max, $W = 80) {
    $n = Add-Control $Parent 'NumericUpDown' $X $Y $W 23 $null
    $n.Minimum = $Min; $n.Maximum = $Max
    return $n
}

# ---- status line
$lblStatus = Add-Control $form 'Label' 12 10 440 22 ''
$lblTheme = Add-Control $form 'Label' 462 11 48 20 'Theme'
$lblTheme.TextAlign = 'MiddleRight'
$cbTheme = Add-Control $form 'ComboBox' 512 8 96 23 $null
$cbTheme.DropDownStyle = 'DropDownList'
[void]$cbTheme.Items.AddRange($Themes)
$lblStatus.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$lblStatus.AutoEllipsis = $true   # never wrap into a half-hidden second line; full text on hover

# ---- VPN
$gVpn = Add-Control $form 'GroupBox' 12 38 596 200 'VPN'
Add-Label $gVpn 12 26 'Provider' | Out-Null
$cbProvider = Add-Control $gVpn 'ComboBox' 135 26 120 23 $null
$cbProvider.DropDownStyle = 'DropDownList'
[void]$cbProvider.Items.AddRange($Providers)
$lblHelp = Add-Control $gVpn 'Label' 265 22 320 36 ''
$lblHelp.ForeColor = [System.Drawing.Color]::DimGray

Add-Label $gVpn 12 64 'Reserved port' | Out-Null
$numStatic = New-Number $gVpn 135 64 0 65535
$tip.SetToolTip($numStatic, 'Static only: the port reserved on the VPN website.')

Add-Label $gVpn 12 98 'NAT-PMP gateway' | Out-Null
$txtGateway = Add-Control $gVpn 'TextBox' 135 98 120 23 $null
$tip.SetToolTip($txtGateway, 'NatPmp only: the VPN gateway inside the tunnel. 10.2.0.1 is Proton''s.')

Add-Label $gVpn 12 132 'Adapter name match' | Out-Null
$txtAdapter = Add-Control $gVpn 'TextBox' 135 132 200 23 $null
$lblAdapterHint = Add-Control $gVpn 'Label' 342 135 245 20 'optional, e.g.  Eddie|AirVPN'
$l = $lblAdapterHint
$l.ForeColor = [System.Drawing.Color]::DimGray
$tip.SetToolTip($txtAdapter, 'Only sync while a network adapter whose name or description matches this is connected.')

Add-Label $gVpn 12 166 'piactl.exe path' | Out-Null
$txtPiactl = Add-Control $gVpn 'TextBox' 135 166 400 23 $null
$btnBrowse = Add-Control $gVpn 'Button' 541 165 42 25 '...'
$tip.SetToolTip($txtPiactl, 'PIA only. Leave blank if PIA is in C:\Program Files\Private Internet Access.')

# ---- torrent client
$gQb = Add-Control $form 'GroupBox' 12 246 596 194 'Torrent client'
Add-Label $gQb 12 26 'Client' | Out-Null
$cbClient = Add-Control $gQb 'ComboBox' 135 26 120 23 $null
$cbClient.DropDownStyle = 'DropDownList'
[void]$cbClient.Items.AddRange($Clients)
$lblClientHelp = Add-Control $gQb 'Label' 265 22 320 36 ''
$lblClientHelp.ForeColor = [System.Drawing.Color]::DimGray

Add-Label $gQb 12 60 'Web UI address' | Out-Null
$txtUrl = Add-Control $gQb 'TextBox' 135 60 250 23 $null
$tip.SetToolTip($txtUrl, 'The client''s Web UI / remote-control address: http://127.0.0.1:<port>, no path.')

Add-Label $gQb 12 94 'Login' | Out-Null
$rbBypass = Add-Control $gQb 'RadioButton' 135 94 130 23 'Localhost bypass'
$rbPass   = Add-Control $gQb 'RadioButton' 270 94 140 23 'User + password'
$rbKey    = Add-Control $gQb 'RadioButton' 415 94 160 23 'API key (5.2+)'

$lblUser = Add-Label $gQb 12 128 'User name'
$txtUser = Add-Control $gQb 'TextBox' 135 128 160 23 $null

$lblSecret = Add-Label $gQb 12 162 'Password'
$txtSecret = Add-Control $gQb 'TextBox' 135 162 250 23 $null
$txtSecret.UseSystemPasswordChar = $true
$lblSaved = Add-Control $gQb 'Label' 392 165 195 20 ''
$lblSaved.ForeColor = [System.Drawing.Color]::DimGray

# ---- options
$gOpt = Add-Control $form 'GroupBox' 12 448 596 92 'Options'
Add-Label $gOpt 12 26 'Check every' | Out-Null
$numInterval = New-Number $gOpt 135 26 5 3600 70
$lblSeconds = Add-Control $gOpt 'Label' 212 29 370 20 'seconds'
Add-Label $gOpt 12 60 'Restart the log after' | Out-Null
$numDays = New-Number $gOpt 135 60 0 365 70
Add-Control $gOpt 'Label' 212 63 60 20 'days, or' | Out-Null
$numKB = New-Number $gOpt 275 60 0 102400 80
Add-Control $gOpt 'Label' 362 63 220 20 'KB   (0 = no limit)' | Out-Null

# ---- buttons
$btnTest   = Add-Control $form 'Button' 12  550 110 30 'Test'
$btnApply  = Add-Control $form 'Button' 128 550 110 30 'Apply'
$btnLog    = Add-Control $form 'Button' 244 550 110 30 'Open log'
$btnRemove = Add-Control $form 'Button' 360 550 110 30 'Uninstall...'
$btnClose  = Add-Control $form 'Button' 498 550 110 30 'Close'
$tip.SetToolTip($btnTest, 'Shows what the script sees with these settings. Changes nothing. Uses the saved login.')
$tip.SetToolTip($btnApply, 'Saves these settings and restarts the sync.')
$form.AcceptButton = $btnApply
$form.CancelButton = $btnClose

# ---- live log
Add-Control $form 'Label' 12 590 300 20 'Live log (sync.log)' | Out-Null
$txtLog = Add-Control $form 'TextBox' 12 610 596 162 $null
$txtLog.Multiline = $true; $txtLog.ReadOnly = $true; $txtLog.ScrollBars = 'Vertical'; $txtLog.WordWrap = $false
$txtLog.Font = New-Object System.Drawing.Font('Consolas', 8.5)
$txtLog.BackColor = [System.Drawing.Color]::White

# ================================================================ theme
# Windows Forms has no built-in dark mode, so colors are set control by control. Light uses
# Color.Empty, which puts each control back on its normal Windows colors.
$HintLabels = @($lblHelp, $lblAdapterHint, $lblClientHelp, $lblSaved)
$C = { param($hex) [System.Drawing.ColorTranslator]::FromHtml($hex) }
$Palette = @{
    Form = & $C '#202020'; Panel = & $C '#202020'; Text = & $C '#F0F0F0'; Hint = & $C '#A8A8A8'
    Input = & $C '#2D2D2D'; Log = & $C '#1A1A1A'; Button = & $C '#333333'; Border = & $C '#5A5A5A'
}
$script:IsDark = $false
$script:NativeReady = $null

# Title bar and scroll bars are drawn by Windows itself, so they need two Windows calls.
# Compiled only the first time dark mode is used, so light mode starts as fast as before.
function Initialize-Native {
    if ($null -ne $script:NativeReady) { return $script:NativeReady }
    try {
        Add-Type -Namespace VpnPortSync -Name Native -MemberDefinition @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
[DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] public static extern int SetWindowTheme(IntPtr hwnd, string app, string idList);
'@
        $script:NativeReady = $true
    } catch { $script:NativeReady = $false }
    return $script:NativeReady
}

function Set-NativeTheme($Ctl, [bool]$Dark) {
    if (-not $Dark -and -not $script:NativeReady) { return }   # nothing dark was ever applied
    if (-not (Initialize-Native)) { return }
    $v = [int]$Dark
    if ($Ctl -is [System.Windows.Forms.Form]) {
        # 20 = DWMWA_USE_IMMERSIVE_DARK_MODE (Windows 10 20H1+ and 11); 19 on older Windows 10 builds.
        if ([VpnPortSync.Native]::DwmSetWindowAttribute($Ctl.Handle, 20, [ref]$v, 4) -ne 0) {
            [void][VpnPortSync.Native]::DwmSetWindowAttribute($Ctl.Handle, 19, [ref]$v, 4)
        }
    } else {
        [void][VpnPortSync.Native]::SetWindowTheme($Ctl.Handle, $(if ($Dark) { 'DarkMode_Explorer' } else { 'Explorer' }), $null)
    }
}

function Set-ControlColors($Ctl, [bool]$Dark) {
    $empty = [System.Drawing.Color]::Empty
    switch ($Ctl.GetType().Name) {
        { $_ -in 'TextBox', 'NumericUpDown' } {
            $Ctl.BackColor = if ($Dark) { if ($Ctl -eq $txtLog -or $Ctl.Multiline) { $Palette.Log } else { $Palette.Input } } elseif ($Ctl -eq $txtLog -or ($Ctl -is [System.Windows.Forms.TextBox] -and $Ctl.Multiline)) { [System.Drawing.Color]::White } else { $empty }
            $Ctl.ForeColor = if ($Dark) { $Palette.Text } else { $empty }
            if ($Ctl -is [System.Windows.Forms.TextBox] -and $Ctl.Multiline) { Set-NativeTheme $Ctl $Dark }   # scroll bars
        }
        'ComboBox' {
            # A drop-down list only takes custom colors when it is flat.
            $Ctl.FlatStyle = if ($Dark) { 'Flat' } else { 'Standard' }
            $Ctl.BackColor = if ($Dark) { $Palette.Input } else { $empty }
            $Ctl.ForeColor = if ($Dark) { $Palette.Text } else { $empty }
        }
        'Button' {
            $Ctl.FlatStyle = if ($Dark) { 'Flat' } else { 'Standard' }
            $Ctl.FlatAppearance.BorderColor = if ($Dark) { $Palette.Border } else { $empty }
            $Ctl.BackColor = if ($Dark) { $Palette.Button } else { $empty }
            $Ctl.ForeColor = if ($Dark) { $Palette.Text } else { $empty }
            $Ctl.UseVisualStyleBackColor = -not $Dark
        }
        default {
            # Form, GroupBox, Label, RadioButton: the background follows the parent.
            $Ctl.BackColor = if ($Dark) { $Palette.Panel } else { $empty }
            $Ctl.ForeColor = if ($HintLabels -contains $Ctl) {
                if ($Dark) { $Palette.Hint } else { [System.Drawing.Color]::DimGray }
            } elseif ($Dark) { $Palette.Text } else { $empty }
        }
    }
    # A number box and a drop-down color their own inner parts from the colors set above;
    # walking into those parts would paint them with the wrong color.
    if ($Ctl -is [System.Windows.Forms.NumericUpDown] -or $Ctl -is [System.Windows.Forms.ComboBox]) { return }
    foreach ($child in $Ctl.Controls) { Set-ControlColors $child $Dark }
}

function Set-WindowTheme($Window, [bool]$Dark) {
    $Window.SuspendLayout()
    Set-ControlColors $Window $Dark
    $Window.ResumeLayout()
    Set-NativeTheme $Window $Dark
    $Window.Invalidate($true)
}

# Applies the chosen theme if it changed (or always with -Force).
function Update-Theme([switch]$Force) {
    $dark = Test-DarkWanted ([string]$cbTheme.SelectedItem)
    if (-not $Force -and $dark -eq $script:IsDark) { return }
    $script:IsDark = $dark
    Set-WindowTheme $form $dark
}

# ================================================================ window behaviour
function Get-Login {
    if ($rbKey.Checked) { return 'ApiKey' }
    if ($rbPass.Checked) { return 'Password' }
    return 'Bypass'
}

function Get-FormSettings {
    @{
        Provider = [string]$cbProvider.SelectedItem; StaticPort = [int]$numStatic.Value
        NatPmpGateway = $txtGateway.Text.Trim(); AdapterMatch = $txtAdapter.Text.Trim(); PiactlPath = $txtPiactl.Text.Trim()
        Client = [string]$cbClient.SelectedItem; ClientUrl = $txtUrl.Text.Trim().TrimEnd('/'); ClientUser = $txtUser.Text.Trim()
        Login = (Get-Login); Secret = $txtSecret.Text
        IntervalSeconds = [int]$numInterval.Value; MaxLogDays = [int]$numDays.Value; MaxLogKB = [int]$numKB.Value
    }
}

# A text fingerprint of every setting; Apply is enabled when it differs from the last applied one.
function Get-Fingerprint {
    $s = Get-FormSettings
    ($s.Keys | Sort-Object | ForEach-Object { "$_=$($s[$_])" }) -join '|'
}

$script:Loading = $false
$script:Baseline = ''
$script:Installed = $false
$script:NewFiles = $false
$script:LastClient = ''

function Update-Controls {
    if ($script:Loading) { return }
    $p = [string]$cbProvider.SelectedItem
    $lblHelp.Text       = $ProviderHelp[$p]
    $numStatic.Enabled  = ($p -eq 'Static')
    $txtGateway.Enabled = ($p -eq 'NatPmp')
    $txtPiactl.Enabled  = ($p -in 'Auto', 'PIA')
    $btnBrowse.Enabled  = $txtPiactl.Enabled
    $lblSeconds.Text    = if ($p -eq 'NatPmp' -and $numInterval.Value -gt 45) { 'seconds   (NatPmp checks every 45 s at most)' } else { 'seconds' }

    # Login buttons: relabel for the client, hide the ones it doesn't have, and move the
    # selection if it landed on a hidden one.
    $c = [string]$cbClient.SelectedItem
    $lblClientHelp.Text = $ClientHelp[$c]
    # Before a client is chosen there are no login choices to show.
    $labels = if ($c) { $LoginLabels[$c] } else { @{ Bypass = $null; Password = $null; ApiKey = $null } }
    $txtUrl.Enabled = [bool]$c
    foreach ($pair in @(@($rbBypass, 'Bypass'), @($rbPass, 'Password'), @($rbKey, 'ApiKey'))) {
        $rb = $pair[0]; $text = $labels[$pair[1]]
        $rb.Visible = [bool]$text
        if ($text) { $rb.Text = $text } elseif ($rb.Checked -and $c) { $rbPass.Checked = $true }
    }

    $login = Get-Login
    $saved = Get-SavedLogin $c
    # Show only the rows this login uses: User name for user + password (Deluge has none),
    # the secret row for a password or API key. When User name is hidden, the secret row
    # moves up into its place so there's no gap.
    $showUser   = ($c -and $login -eq 'Password' -and $c -ne 'Deluge')
    $showSecret = ($c -and $login -ne 'Bypass')
    $lblUser.Visible = $showUser; $txtUser.Visible = $showUser
    $lblSecret.Visible = $showSecret; $txtSecret.Visible = $showSecret; $lblSaved.Visible = $showSecret
    $y = if ($showUser) { 162 } else { 128 }
    $lblSecret.Top = $y + 3; $txtSecret.Top = $y; $lblSaved.Top = $y + 3
    switch ($login) {
        'Password' { $lblSecret.Text = 'Password'; $lblSaved.Text = if ($saved.Password) { 'saved; leave blank to keep it' } else { 'none saved yet' } }
        'ApiKey'   { $lblSecret.Text = 'API key';  $lblSaved.Text = if ($saved.ApiKey)   { 'saved; leave blank to keep it' } else { 'none saved yet' } }
        default    { $lblSecret.Text = 'Password'; $lblSaved.Text = '' }
    }

    $dirty = (Get-Fingerprint) -ne $script:Baseline
    $btnApply.Text    = if (-not $script:Installed) { 'Install' }
                        elseif ($dirty) { 'Apply' }
                        elseif ($script:NewFiles) { 'Update' }
                        elseif ($script:NotRunning) { 'Start' }
                        else { 'Apply' }
    $btnApply.Enabled = $dirty -or $script:NewFiles -or $script:NotRunning -or -not $script:Installed
    $form.Text = if ($dirty -and $script:Installed) { "$AppName settings  (unsaved changes)" } else { "$AppName settings" }
}

function Import-Settings {
    $script:Loading = $true
    $s = Get-InstalledSettings
    $script:Installed = [bool]$s
    $script:NewFiles = $script:Installed -and (Test-NewerFiles $PSScriptRoot)
    if (-not $s) { $s = $Defaults.Clone() }
    if ($Providers -contains $s.Provider) { $cbProvider.SelectedItem = $s.Provider } else { $cbProvider.SelectedIndex = -1 }
    $numStatic.Value   = [Math]::Max(0, [Math]::Min(65535, [int]$s.StaticPort))
    $txtGateway.Text   = $s.NatPmpGateway
    $txtAdapter.Text   = $s.AdapterMatch
    $txtPiactl.Text    = $s.PiactlPath
    if ($Clients -contains $s.Client) { $cbClient.SelectedItem = $s.Client } else { $cbClient.SelectedIndex = -1 }
    $script:LastClient = [string]$cbClient.SelectedItem
    $txtUrl.Text       = $s.ClientUrl
    $txtUser.Text      = $s.ClientUser
    $txtSecret.Text    = ''
    $numInterval.Value = [Math]::Max(5, [Math]::Min(3600, [int]$s.IntervalSeconds))
    $numDays.Value     = [Math]::Min(365, [int]$s.MaxLogDays)
    $numKB.Value       = [Math]::Min(102400, [int]$s.MaxLogKB)
    $saved = Get-SavedLogin $s.Client
    if ($s.Client -eq 'qBittorrent' -and $saved.ApiKey)            { $rbKey.Checked = $true }
    elseif ($s.ClientUser -or $s.Client -eq 'uTorrent')            { $rbPass.Checked = $true }
    elseif ($s.Client -eq 'Deluge' -and $saved.Password)           { $rbPass.Checked = $true }
    else                                                           { $rbBypass.Checked = $true }
    $script:Loading = $false
    # Before the first install there is nothing to compare against, so Install stays enabled.
    $script:Baseline = if ($script:Installed) { Get-Fingerprint } else { '' }
    Update-Controls
}

$script:LogStamp = ''
function Update-Status([switch]$Log) {
    if (-not $Log) {
        if ($script:Job) { return }    # the status line says "Working..." during Test / Apply
        $wasStopped = $script:NotRunning
        $lblStatus.Text = if ($script:NewFiles) { 'A different version is open: click Update.' } else { Get-TaskStatus }
        if ($script:NewFiles) { [void](Get-TaskStatus) }          # still refresh the running state
        if ($wasStopped -ne $script:NotRunning) { Update-Controls }   # Start button appears / goes away
    }
    $item = Get-Item $SyncLog -ErrorAction SilentlyContinue
    if ($item) {
        # Re-read only when the file changed since the last look.
        $stamp = "$($item.LastWriteTimeUtc.Ticks)/$($item.Length)"
        if ($stamp -eq $script:LogStamp) { return }
        $script:LogStamp = $stamp
        try {
            $text = (Get-Content $SyncLog -Tail 40 -ErrorAction Stop) -join "`r`n"
            if ($text -ne $txtLog.Text) {
                $txtLog.Text = $text
                $txtLog.SelectionStart = $txtLog.TextLength
                $txtLog.ScrollToCaret()
            }
        } catch { }
    } elseif (-not $txtLog.Text) {
        $txtLog.Text = 'No log yet. It appears here once the sync is running.'
    }
}

# Runs Sync-VpnPort.ps1 in the background; $OnDone gets the result when it finishes.
$script:Job = $null
function Start-Work([string]$Path, [hashtable]$Params, [string]$Message, [scriptblock]$OnDone) {
    foreach ($b in $btnTest, $btnApply, $btnRemove) { $b.Enabled = $false }
    $lblStatus.Text = $Message
    $form.UseWaitCursor = $true
    $script:JobDone = $OnDone
    $script:Job = Start-SyncJob $Path $Params
    $jobTimer.Start()
}
function Complete-Work {
    if (-not $script:Job -or -not $script:Job.Handle.IsCompleted) { return }
    $jobTimer.Stop()
    $result = Receive-SyncJob $script:Job
    $script:Job = $null
    $form.UseWaitCursor = $false
    $btnTest.Enabled = $true; $btnRemove.Enabled = $true
    Update-Controls                  # sets Apply's enabled state
    & $script:JobDone $result
}

function Show-Output([string]$Title, [string]$Text) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $Title; $f.Font = $form.Font; $f.StartPosition = 'CenterParent'
    $f.ClientSize = New-Object System.Drawing.Size(760, 480)
    $t = New-Object System.Windows.Forms.TextBox
    $t.Multiline = $true; $t.ReadOnly = $true; $t.ScrollBars = 'Both'; $t.WordWrap = $false
    $t.Dock = 'Fill'; $t.Font = New-Object System.Drawing.Font('Consolas', 9); $t.BackColor = [System.Drawing.Color]::White
    $t.Text = $Text -replace "(?<!`r)`n", "`r`n"
    $f.Controls.Add($t)
    if ($script:IsDark) { Set-WindowTheme $f $true }
    [void]$f.ShowDialog($form)
}

function Show-Problems($Problems) {
    [void][System.Windows.Forms.MessageBox]::Show(($Problems -join "`r`n"), $AppName, 'OK', 'Warning')
}

# ---- events
foreach ($c in @($txtGateway, $txtAdapter, $txtPiactl, $txtUrl, $txtUser, $txtSecret)) { $c.Add_TextChanged({ Update-Controls }) }
foreach ($c in @($numStatic, $numInterval, $numDays, $numKB)) { $c.Add_ValueChanged({ Update-Controls }); $c.Add_KeyUp({ Update-Controls }) }
foreach ($c in @($rbBypass, $rbPass, $rbKey)) { $c.Add_CheckedChanged({ $txtSecret.Text = ''; Update-Controls }) }
$cbProvider.Add_SelectedIndexChanged({ Update-Controls })
# Theme changes only how this window looks, so it applies at once and is saved at once;
# it isn't part of the sync settings and doesn't enable Apply.
$cbTheme.Add_SelectedIndexChanged({
    if ($script:Loading) { return }
    try { Save-ThemeChoice ([string]$cbTheme.SelectedItem) } catch { }
    Update-Theme
})
$cbClient.Add_SelectedIndexChanged({
    if ($script:Loading) { return }
    $new = [string]$cbClient.SelectedItem
    # Swap the address only if it is still the previous client's default, so a custom
    # address the user typed is kept.
    $url = $txtUrl.Text.Trim().TrimEnd('/')
    if (-not $url -or ($script:LastClient -and $url -eq $ClientUrls[$script:LastClient])) { $txtUrl.Text = $ClientUrls[$new] }
    $script:LastClient = $new
    $txtSecret.Text = ''
    Update-Controls
})

$btnBrowse.Add_Click({
    $d = New-Object System.Windows.Forms.OpenFileDialog
    $d.Filter = 'piactl.exe|piactl.exe|Programs (*.exe)|*.exe'
    if ($d.ShowDialog($form) -eq 'OK') { $txtPiactl.Text = $d.FileName }
})

$btnTest.Add_Click({
    $s = Get-FormSettings
    $problems = Test-Settings $s
    # Test uses the saved login, so a password that isn't saved yet isn't a reason to block it.
    $problems = @($problems | Where-Object { $_ -notlike '*none is saved yet*' -and $_ -notlike 'Paste the*' })
    if ($problems.Count) { Show-Problems $problems; return }
    $syncPath = Join-Path $PSScriptRoot 'Sync-VpnPort.ps1'
    if (-not (Test-Path $syncPath)) { $syncPath = Join-Path $InstallDir 'Sync-VpnPort.ps1' }
    $p = Get-SyncParameters $s
    $p.Diagnose = $true
    $script:TestNote = if ($s.Secret) { "Note: Test uses the SAVED login. The password/key you typed is saved by Apply.`r`n`r`n" } else { '' }
    Start-Work $syncPath $p 'Testing... (asking the VPN and the torrent client)' {
        param($r)
        Update-Status
        if ($r.Error) { Show-Output 'Test failed' (($r.Output + "`r`n`r`n" + $r.Error).Trim()) }
        else { Show-Output 'Test result (nothing was changed)' ($script:TestNote + $r.Output) }
    }
})

$btnApply.Add_Click({
    $s = Get-FormSettings
    $problems = Test-Settings $s
    if ($problems.Count) { Show-Problems $problems; return }
    try {
        # Copying files and saving the login take a moment; -Install (which also stops the
        # running copy) runs in the background.
        $script:ApplyLog = @(Install-AppFiles $PSScriptRoot)
        Save-Login $s
    } catch { Show-Output 'Apply failed' $_.Exception.Message; return }
    $p = Get-SyncParameters $s
    $p.Install = $true
    $p.NoPrompt = $true    # this window has no console to answer a prompt
    Start-Work (Join-Path $InstallDir 'Sync-VpnPort.ps1') $p 'Applying... (restarting the sync)' {
        param($r)
        $text = (($script:ApplyLog -join "`r`n") + "`r`n" + $r.Output).Trim()
        if ($r.Error) { Show-Output 'Apply failed' (($text + "`r`n`r`n" + $r.Error).Trim()); Update-Status; return }
        $txtSecret.Text = ''
        Import-Settings
        Update-Status
        $lblStatus.Text = "Applied at $(Get-Date -Format 'HH:mm'). $(Get-TaskStatus)"
    }
})

$btnLog.Add_Click({
    if (Test-Path $SyncLog) { Start-Process notepad.exe -ArgumentList "`"$SyncLog`"" }
    else { [void][System.Windows.Forms.MessageBox]::Show('No log yet.', $AppName) }
})

$btnRemove.Add_Click({
    $a = [System.Windows.Forms.MessageBox]::Show(
        "Remove the logon task, the Start Menu shortcut and the installed files?`r`n`r`nYes = also delete the saved login and the log`r`nNo = keep the saved login and the log",
        "Uninstall $AppName", 'YesNoCancel', 'Question')
    if ($a -eq 'Cancel') { return }
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item $Shortcut -Force -ErrorAction SilentlyContinue
    Remove-Item $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
    if ($a -eq 'Yes') { Remove-Item $DataDir -Recurse -Force -ErrorAction SilentlyContinue }
    [void][System.Windows.Forms.MessageBox]::Show("$AppName was removed.", $AppName)
    $script:Installed = $false
    $form.Close()
})

$btnClose.Add_Click({ $form.Close() })

$form.Add_FormClosing({
    param($formSender, $e)
    if ($script:Job) {
        [void][System.Windows.Forms.MessageBox]::Show('Wait for Test / Apply to finish.', $AppName)
        $e.Cancel = $true; return
    }
    if ($script:Installed -and (Get-Fingerprint) -ne $script:Baseline) {
        $a = [System.Windows.Forms.MessageBox]::Show('You have changes that were not applied. Close anyway?', $AppName, 'YesNo', 'Question')
        if ($a -eq 'No') { $e.Cancel = $true }
    }
})

# Log view: every 2 s, re-read only if the file changed. Task state: every 10 s.
$script:Tick = 0
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 2000
$timer.Add_Tick({
    $script:Tick++
    if ($script:Tick % 5 -eq 0) {
        Update-Status
        if ([string]$cbTheme.SelectedItem -eq 'System') { Update-Theme }   # follow Windows' app mode
    } else { Update-Status -Log }
})
# Checks whether a background Test / Apply has finished.
$jobTimer = New-Object System.Windows.Forms.Timer
$jobTimer.Interval = 150
$jobTimer.Add_Tick({ Complete-Work })

$script:Loading = $true
$cbTheme.SelectedItem = Get-ThemeChoice
$script:Loading = $false
[void]$form.Handle        # the title-bar call needs the window to exist
if (Test-DarkWanted ([string]$cbTheme.SelectedItem)) { Update-Theme -Force }
Import-Settings
Update-Status
$timer.Start()
[void]$form.ShowDialog()
$timer.Stop()
