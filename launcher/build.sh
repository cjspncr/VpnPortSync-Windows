#!/bin/sh
# Builds VpnPortSync.exe with Mono's C# compiler (Linux/macOS). On Windows use build-exe.ps1.
# The three scripts are embedded in the exe, so rebuild after changing any of them.
set -e
cd "$(dirname "$0")"
mcs -nologo -target:winexe -sdk:4.5 -optimize+ \
    -out:../VpnPortSync.exe -win32icon:VpnPortSync.ico \
    -r:System.Windows.Forms.dll -r:System.Core.dll \
    -resource:../Sync-VpnPort.ps1,Sync-VpnPort.ps1 \
    -resource:../Update-VpnPortSync.ps1,Update-VpnPortSync.ps1 \
    -resource:../VpnPortSync-GUI.ps1,VpnPortSync-GUI.ps1 \
    VpnPortSync.cs
echo "Built $(cd .. && pwd)/VpnPortSync.exe"
