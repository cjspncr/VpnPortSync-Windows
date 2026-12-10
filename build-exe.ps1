<#
.SYNOPSIS
    Builds VpnPortSync.exe on Windows with the C# compiler that ships with .NET Framework 4.x.
    The three scripts are embedded in the exe, so rebuild after changing any of them.

        powershell -ExecutionPolicy Bypass -File .\build-exe.ps1
#>
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
& $csc /nologo /target:winexe /optimize+ /out:VpnPortSync.exe /win32icon:launcher\VpnPortSync.ico `
    /r:System.Windows.Forms.dll /r:System.Core.dll `
    /resource:Sync-VpnPort.ps1,Sync-VpnPort.ps1 `
    /resource:Update-VpnPortSync.ps1,Update-VpnPortSync.ps1 `
    /resource:VpnPortSync-GUI.ps1,VpnPortSync-GUI.ps1 `
    launcher\VpnPortSync.cs
if ($LASTEXITCODE -ne 0) { throw "csc failed ($LASTEXITCODE)" }
Write-Host "Built $PSScriptRoot\VpnPortSync.exe"
