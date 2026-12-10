@echo off
rem Opens the VpnPortSync settings window (it asks for administrator rights).
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%~dp0VpnPortSync-GUI.ps1"
