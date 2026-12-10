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
      3. Saves the qBittorrent password or API key, encrypted to your Windows account.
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
$TaskName     = 'VPN qBittorrent Port Sync'
$OldTaskName  = 'Proton qBittorrent Port Sync'
$InstallDir   = Join-Path $env:LOCALAPPDATA 'Programs\VpnPortSync'
$DataDir      = Join-Path $env:LOCALAPPDATA 'VpnPortSync'
$OldDataDir   = Join-Path $env:LOCALAPPDATA 'ProtonPortSync'
$SyncLog      = Join-Path $DataDir 'sync.log'
$PasswordFile = Join-Path $DataDir 'qb-password.txt'
$ApiKeyFile   = Join-Path $DataDir 'qb-apikey.txt'
$Shortcut     = Join-Path ([Environment]::GetFolderPath('Programs')) 'VpnPortSync.lnk'
$AppFiles     = @('Sync-VpnPort.ps1', 'Update-VpnPortSync.ps1', 'VpnPortSync-GUI.ps1', 'VpnPortSync.cmd')
$Providers    = @('Auto', 'Proton', 'PIA', 'NatPmp', 'Static')
$ProviderHelp = @{
    Auto   = 'Proton VPN app or PIA app. Uses PIA when it is connected, otherwise Proton.'
    Proton = 'Proton VPN app. Reads the forwarded port from the app''s log.'
    PIA    = 'Private Internet Access app. Turn on Request Port Forwarding in PIA.'
    NatPmp = 'A VPN used without its app (e.g. Proton in the WireGuard app, config made with NAT-PMP on).'
    Static = 'A fixed port you reserved on the VPN website (AirVPN, Windscribe, TorGuard...).'
}
$Defaults = @{
    Provider = 'Auto'; StaticPort = 0; NatPmpGateway = '10.2.0.1'; AdapterMatch = ''; PiactlPath = ''
    QbUrl = 'http://127.0.0.1:8080'; QbUser = ''; IntervalSeconds = 15; MaxLogDays = 7; MaxLogKB = 512
}

# ================================================================ logic (no window code)
# Reads the settings out of an installed task's command line. Returns $null if no task.
# Falls back to the old ProtonPortSync task, which only ever used Proton.
function Get-InstalledSettings {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    $s = @{}
    foreach ($k in $Defaults.Keys) { $s[$k] = $Defaults[$k] }
    if (-not $task) {
        $task = Get-ScheduledTask -TaskName $OldTaskName -ErrorAction SilentlyContinue
        if (-not $task) { return $null }
        $s.Provider = 'Proton'
        $s.FromOld = $true
    }
    $a = $task.Actions[0].Arguments
    if ($a -match '-File\s+"([^"]+)"')          { $s.ScriptPath = $Matches[1] }
    if ($a -match '-Provider\s+(\w+)')          { $s.Provider = $Matches[1] }
    if ($a -match '-QbUrl\s+"([^"]+)"')         { $s.QbUrl = $Matches[1] }
    if ($a -match '-QbUser\s+"([^"]+)"')        { $s.QbUser = $Matches[1] }
    if ($a -match '-IntervalSeconds\s+(\d+)')   { $s.IntervalSeconds = [int]$Matches[1] }
    if ($a -match '-MaxLogDays\s+(\d+)')        { $s.MaxLogDays = [int]$Matches[1] }
    if ($a -match '-MaxLogKB\s+(\d+)')          { $s.MaxLogKB = [int]$Matches[1] }
    if ($a -match '-StaticPort\s+(\d+)')        { $s.StaticPort = [int]$Matches[1] }
    if ($a -match '-NatPmpGateway\s+"([^"]+)"') { $s.NatPmpGateway = $Matches[1] }
    if ($a -match '-AdapterMatch\s+"([^"]+)"')  { $s.AdapterMatch = $Matches[1] }
    if ($a -match '-PiactlPath\s+"([^"]+)"')    { $s.PiactlPath = $Matches[1] }
    return $s
}

# Which login is saved. An API key wins over a password (same order the sync script uses).
function Get-SavedLogin {
    $key = (Test-Path $ApiKeyFile) -or (Test-Path (Join-Path $OldDataDir 'qb-apikey.txt'))
    $pw  = (Test-Path $PasswordFile) -or (Test-Path (Join-Path $OldDataDir 'qb-password.txt'))
    [pscustomobject]@{ ApiKey = [bool]$key; Password = [bool]$pw }
}

# Same encryption the sync script uses (Windows DPAPI, current user only).
function Save-SecretText([string]$Path, [string]$Plain) {
    New-Item -ItemType Directory -Path (Split-Path $Path) -Force | Out-Null
    ConvertTo-SecureString $Plain -AsPlainText -Force | ConvertFrom-SecureString | Set-Content $Path
}

# Returns a list of problems with the settings; empty = OK.
function Test-Settings($s) {
    $err = @()
    if ($s.Provider -eq 'Static' -and ($s.StaticPort -lt 1024 -or $s.StaticPort -gt 65535)) {
        $err += 'Static needs the port you reserved on the VPN website (1024-65535).'
    }
    if ($s.Provider -eq 'NatPmp' -and $s.NatPmpGateway -notmatch '^\d{1,3}(\.\d{1,3}){3}$') {
        $err += 'NAT-PMP gateway must be an IPv4 address like 10.2.0.1.'
    }
    if ($s.QbUrl -notmatch '^https?://[^/\s]+$') {
        $err += 'Web UI address must look like http://127.0.0.1:8080 (no path at the end).'
    }
    if ($s.AdapterMatch) {
        try { [void][regex]::new($s.AdapterMatch) } catch { $err += 'Adapter name match is not a valid pattern.' }
    }
    $saved = Get-SavedLogin
    if ($s.Login -eq 'Password') {
        if (-not $s.QbUser) { $err += 'Enter the Web UI user name.' }
        if (-not $s.Secret -and -not $saved.Password) { $err += 'Enter the Web UI password (none is saved yet).' }
    }
    if ($s.Login -eq 'ApiKey' -and -not $s.Secret -and -not $saved.ApiKey) {
        $err += 'Paste the qBittorrent API key (none is saved yet).'
    }
    return , $err
}

# Turns the window's settings into the parameters for Sync-VpnPort.ps1.
function Get-SyncParameters($s) {
    $p = @{
        Provider = $s.Provider; QbUrl = $s.QbUrl; IntervalSeconds = [int]$s.IntervalSeconds
        MaxLogDays = [int]$s.MaxLogDays; MaxLogKB = [int]$s.MaxLogKB
    }
    if ($s.Login -eq 'Password')                       { $p.QbUser = $s.QbUser }
    if ($s.Provider -eq 'Static')                      { $p.StaticPort = [int]$s.StaticPort }
    if ($s.NatPmpGateway -and $s.NatPmpGateway -ne '10.2.0.1') { $p.NatPmpGateway = $s.NatPmpGateway }
    if ($s.AdapterMatch)                               { $p.AdapterMatch = $s.AdapterMatch }
    if ($s.PiactlPath)                                 { $p.PiactlPath = $s.PiactlPath }
    return $p
}

# Saves the login the user picked. Removing the API key file is what switches the sync
# script away from API-key login, because a saved key always wins.
function Save-Login($s) {
    switch ($s.Login) {
        'ApiKey'   { if ($s.Secret) { Save-SecretText $ApiKeyFile $s.Secret } }
        'Password' {
            if ($s.Secret) { Save-SecretText $PasswordFile $s.Secret }
            Remove-Item $ApiKeyFile, (Join-Path $OldDataDir 'qb-apikey.txt') -Force -ErrorAction SilentlyContinue
        }
        'Bypass'   { Remove-Item $ApiKeyFile, (Join-Path $OldDataDir 'qb-apikey.txt') -Force -ErrorAction SilentlyContinue }
    }
}

# Copies the app into the install folder (skipped for files already there) and makes the shortcut.
function Install-AppFiles([string]$SourceDir) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
    $lines = @()
    foreach ($f in $AppFiles) {
        $src = Join-Path $SourceDir $f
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
    $lnk.TargetPath  = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $lnk.Arguments   = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$(Join-Path $InstallDir 'VpnPortSync-GUI.ps1')`""
    $lnk.Description = 'VpnPortSync settings'
    $lnk.WorkingDirectory = $InstallDir
    $lnk.Save()
    return $lines
}

# Runs Sync-VpnPort.ps1 in this process and returns everything it printed.
function Invoke-SyncScript([string]$Path, [hashtable]$Params) {
    return (& $Path @Params *>&1 | Out-String).Trim()
}

# $true when this window was opened from a downloaded copy whose scripts differ from the
# installed ones, i.e. Apply would install a new version.
function Test-NewerFiles([string]$SourceDir) {
    if ([IO.Path]::GetFullPath($SourceDir).TrimEnd('\', '/') -eq [IO.Path]::GetFullPath($InstallDir).TrimEnd('\', '/')) { return $false }
    foreach ($f in $AppFiles) {
        $src = Join-Path $SourceDir $f; $dst = Join-Path $InstallDir $f
        if (-not (Test-Path $src)) { continue }
        if (-not (Test-Path $dst)) { return $true }
        if ((Get-FileHash $src).Hash -ne (Get-FileHash $dst).Hash) { return $true }
    }
    return $false
}

function Get-TaskStatus {
    $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $t) {
        if (Get-ScheduledTask -TaskName $OldTaskName -ErrorAction SilentlyContinue) {
            return 'Not installed yet. The old ProtonPortSync task is running; Install replaces it.'
        }
        return 'Not installed. Choose your settings and click Install.'
    }
    switch ([string]$t.State) {
        'Running' { return 'Running. It starts automatically at every logon.' }
        'Ready'   { return 'Installed but not running right now. Click Apply to restart it.' }
        default   { return "Installed, state: $($t.State)." }
    }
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
$form.ClientSize = New-Object System.Drawing.Size(620, 750)
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.StartPosition = 'CenterScreen'
try { $form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon((Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')) } catch { }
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
$lblStatus = Add-Control $form 'Label' 12 10 596 22 ''
$lblStatus.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)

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
$l = Add-Control $gVpn 'Label' 342 135 245 20 'optional, e.g.  Eddie|AirVPN'
$l.ForeColor = [System.Drawing.Color]::DimGray
$tip.SetToolTip($txtAdapter, 'Only sync while a network adapter whose name or description matches this is connected.')

Add-Label $gVpn 12 166 'piactl.exe path' | Out-Null
$txtPiactl = Add-Control $gVpn 'TextBox' 135 166 400 23 $null
$btnBrowse = Add-Control $gVpn 'Button' 541 165 42 25 '...'
$tip.SetToolTip($txtPiactl, 'PIA only. Leave blank if PIA is in C:\Program Files\Private Internet Access.')

# ---- qBittorrent
$gQb = Add-Control $form 'GroupBox' 12 246 596 160 'qBittorrent Web UI'
Add-Label $gQb 12 26 'Address' | Out-Null
$txtUrl = Add-Control $gQb 'TextBox' 135 26 250 23 $null

Add-Label $gQb 12 60 'Login' | Out-Null
$rbBypass = Add-Control $gQb 'RadioButton' 135 60 130 23 'Localhost bypass'
$rbPass   = Add-Control $gQb 'RadioButton' 270 60 140 23 'User + password'
$rbKey    = Add-Control $gQb 'RadioButton' 415 60 160 23 'API key (5.2+)'

Add-Label $gQb 12 94 'User name' | Out-Null
$txtUser = Add-Control $gQb 'TextBox' 135 94 160 23 $null

$lblSecret = Add-Label $gQb 12 128 'Password'
$txtSecret = Add-Control $gQb 'TextBox' 135 128 250 23 $null
$txtSecret.UseSystemPasswordChar = $true
$lblSaved = Add-Control $gQb 'Label' 392 131 195 20 ''
$lblSaved.ForeColor = [System.Drawing.Color]::DimGray

# ---- options
$gOpt = Add-Control $form 'GroupBox' 12 414 596 92 'Options'
Add-Label $gOpt 12 26 'Check every' | Out-Null
$numInterval = New-Number $gOpt 135 26 5 3600 70
$lblSeconds = Add-Control $gOpt 'Label' 212 29 370 20 'seconds'
Add-Label $gOpt 12 60 'Restart the log after' | Out-Null
$numDays = New-Number $gOpt 135 60 0 365 70
Add-Control $gOpt 'Label' 212 63 60 20 'days, or' | Out-Null
$numKB = New-Number $gOpt 275 60 0 102400 80
Add-Control $gOpt 'Label' 362 63 220 20 'KB   (0 = no limit)' | Out-Null

# ---- buttons
$btnTest   = Add-Control $form 'Button' 12  516 110 30 'Test'
$btnApply  = Add-Control $form 'Button' 128 516 110 30 'Apply'
$btnLog    = Add-Control $form 'Button' 244 516 110 30 'Open log'
$btnRemove = Add-Control $form 'Button' 360 516 110 30 'Uninstall...'
$btnClose  = Add-Control $form 'Button' 498 516 110 30 'Close'
$tip.SetToolTip($btnTest, 'Shows what the script sees with these settings. Changes nothing. Uses the saved login.')
$tip.SetToolTip($btnApply, 'Saves these settings and restarts the sync.')
$form.AcceptButton = $btnApply
$form.CancelButton = $btnClose

# ---- live log
Add-Control $form 'Label' 12 556 300 20 'Live log (sync.log)' | Out-Null
$txtLog = Add-Control $form 'TextBox' 12 576 596 162 $null
$txtLog.Multiline = $true; $txtLog.ReadOnly = $true; $txtLog.ScrollBars = 'Vertical'; $txtLog.WordWrap = $false
$txtLog.Font = New-Object System.Drawing.Font('Consolas', 8.5)
$txtLog.BackColor = [System.Drawing.Color]::White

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
        QbUrl = $txtUrl.Text.Trim().TrimEnd('/'); QbUser = $txtUser.Text.Trim(); Login = (Get-Login); Secret = $txtSecret.Text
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

function Update-Controls {
    if ($script:Loading) { return }
    $p = [string]$cbProvider.SelectedItem
    $lblHelp.Text       = $ProviderHelp[$p]
    $numStatic.Enabled  = ($p -eq 'Static')
    $txtGateway.Enabled = ($p -eq 'NatPmp')
    $txtPiactl.Enabled  = ($p -in 'Auto', 'PIA')
    $btnBrowse.Enabled  = $txtPiactl.Enabled
    $lblSeconds.Text    = if ($p -eq 'NatPmp' -and $numInterval.Value -gt 45) { 'seconds   (NatPmp checks every 45 s at most)' } else { 'seconds' }

    $login = Get-Login
    $saved = Get-SavedLogin
    $txtUser.Enabled   = ($login -eq 'Password')
    $txtSecret.Enabled = ($login -ne 'Bypass')
    switch ($login) {
        'Password' { $lblSecret.Text = 'Password'; $lblSaved.Text = if ($saved.Password) { 'saved; leave blank to keep it' } else { 'none saved yet' } }
        'ApiKey'   { $lblSecret.Text = 'API key';  $lblSaved.Text = if ($saved.ApiKey)   { 'saved; leave blank to keep it' } else { 'none saved yet' } }
        default    { $lblSecret.Text = 'Password'; $lblSaved.Text = '' }
    }

    $dirty = (Get-Fingerprint) -ne $script:Baseline
    $btnApply.Text    = if (-not $script:Installed) { 'Install' } elseif ($script:NewFiles -and -not $dirty) { 'Update' } else { 'Apply' }
    $btnApply.Enabled = $dirty -or $script:NewFiles -or -not $script:Installed
    $form.Text = if ($dirty -and $script:Installed) { "$AppName settings  (unsaved changes)" } else { "$AppName settings" }
}

function Import-Settings {
    $script:Loading = $true
    $s = Get-InstalledSettings
    $script:Installed = [bool]($s -and -not $s.FromOld)
    $script:NewFiles = $script:Installed -and (Test-NewerFiles $PSScriptRoot)
    if (-not $s) { $s = $Defaults.Clone() }
    $cbProvider.SelectedItem = if ($Providers -contains $s.Provider) { $s.Provider } else { 'Auto' }
    $numStatic.Value   = [Math]::Max(0, [Math]::Min(65535, [int]$s.StaticPort))
    $txtGateway.Text   = $s.NatPmpGateway
    $txtAdapter.Text   = $s.AdapterMatch
    $txtPiactl.Text    = $s.PiactlPath
    $txtUrl.Text       = $s.QbUrl
    $txtUser.Text      = $s.QbUser
    $txtSecret.Text    = ''
    $numInterval.Value = [Math]::Max(5, [Math]::Min(3600, [int]$s.IntervalSeconds))
    $numDays.Value     = [Math]::Min(365, [int]$s.MaxLogDays)
    $numKB.Value       = [Math]::Min(102400, [int]$s.MaxLogKB)
    $saved = Get-SavedLogin
    if ($saved.ApiKey) { $rbKey.Checked = $true }
    elseif ($s.QbUser) { $rbPass.Checked = $true }
    else               { $rbBypass.Checked = $true }
    $script:Loading = $false
    # Before the first install there is nothing to compare against, so Install stays enabled.
    $script:Baseline = if ($script:Installed) { Get-Fingerprint } else { '' }
    Update-Controls
}

function Update-Status {
    $lblStatus.Text = Get-TaskStatus
    if ($script:NewFiles) { $lblStatus.Text += '  A different version is open: click Update to install it.' }
    if (Test-Path $SyncLog) {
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

function Show-Output([string]$Title, [string]$Text) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $Title; $f.Font = $form.Font; $f.StartPosition = 'CenterParent'
    $f.ClientSize = New-Object System.Drawing.Size(760, 480)
    $t = New-Object System.Windows.Forms.TextBox
    $t.Multiline = $true; $t.ReadOnly = $true; $t.ScrollBars = 'Both'; $t.WordWrap = $false
    $t.Dock = 'Fill'; $t.Font = New-Object System.Drawing.Font('Consolas', 9); $t.BackColor = [System.Drawing.Color]::White
    $t.Text = $Text -replace "(?<!`r)`n", "`r`n"
    $f.Controls.Add($t)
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
    $form.UseWaitCursor = $true; $form.Refresh()
    try {
        $p = Get-SyncParameters $s
        $p.Diagnose = $true
        $out = Invoke-SyncScript $syncPath $p
        if ($s.Secret) { $out = "Note: Test uses the SAVED login. The password/key you typed is saved by Apply.`r`n`r`n$out" }
        Show-Output 'Test result (nothing was changed)' $out
    } catch { Show-Output 'Test failed' $_.Exception.Message }
    finally { $form.UseWaitCursor = $false }
})

$btnApply.Add_Click({
    $s = Get-FormSettings
    $problems = Test-Settings $s
    if ($problems.Count) { Show-Problems $problems; return }
    $form.UseWaitCursor = $true; $form.Refresh()
    $log = @()
    try {
        Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        $log += Install-AppFiles $PSScriptRoot
        Save-Login $s
        $p = Get-SyncParameters $s
        $p.Install = $true
        $log += Invoke-SyncScript (Join-Path $InstallDir 'Sync-VpnPort.ps1') $p
        $txtSecret.Text = ''
        Import-Settings
        Update-Status
        if (($log -join "`n") -match 'Removed the old ProtonPortSync') {
            Show-Output 'Installed' (($log -join "`r`n") + "`r`n`r`nYou can delete the old Sync-ProtonPort.ps1 and %LOCALAPPDATA%\ProtonPortSync.")
        } else {
            $lblStatus.Text = "Applied at $(Get-Date -Format 'HH:mm:ss'). $(Get-TaskStatus)"
        }
    } catch {
        Show-Output 'Apply failed' ((($log -join "`r`n") + "`r`n`r`n" + $_.Exception.Message).Trim())
    } finally { $form.UseWaitCursor = $false }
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
    if ($script:Installed -and (Get-Fingerprint) -ne $script:Baseline) {
        $a = [System.Windows.Forms.MessageBox]::Show('You have changes that were not applied. Close anyway?', $AppName, 'YesNo', 'Question')
        if ($a -eq 'No') { $e.Cancel = $true }
    }
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 3000
$timer.Add_Tick({ Update-Status })

Import-Settings
Update-Status
$timer.Start()
[void]$form.ShowDialog()
$timer.Stop()
