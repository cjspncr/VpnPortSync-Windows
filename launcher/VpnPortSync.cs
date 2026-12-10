// VpnPortSync.exe - opens the VpnPortSync settings window.
// https://github.com/cjspncr/VpnPortSync-Windows
//
// What it does:
//   1. If it isn't running as administrator, starts itself again with the admin prompt (UAC)
//      and exits. The settings window needs admin to create the logon task.
//   2. Writes the scripts embedded in this exe to %LOCALAPPDATA%\VpnPortSync\launch\.
//   3. Starts Windows PowerShell with VpnPortSync-GUI.ps1 from there, with no console window,
//      and tells it where this exe is (VPNPORTSYNC_EXE) so Install can copy the exe and point
//      the Start Menu shortcut at it.
//
// Targets .NET Framework 4.x, which is part of Windows 10 and 11, so nothing extra is needed.
// Build: see build-exe.ps1 (Windows) or launcher/build.sh (mcs).

using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Principal;
using System.Windows.Forms;

[assembly: AssemblyTitle("VpnPortSync")]
[assembly: AssemblyDescription("Keeps your torrent client's listening port synced to your VPN's forwarded port.")]
[assembly: AssemblyProduct("VpnPortSync for Windows")]
[assembly: AssemblyCompany("cjspncr")]
[assembly: AssemblyCopyright("MIT License")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]
[assembly: AssemblyInformationalVersion("1.0.0")]

static class Launcher
{
    static readonly string[] Scripts = { "Sync-VpnPort.ps1", "Update-VpnPortSync.ps1", "VpnPortSync-GUI.ps1" };

    [STAThread]
    static int Main(string[] args)
    {
        string self = Assembly.GetExecutingAssembly().Location;
        try
        {
            if (!IsAdmin())
            {
                var elevate = new ProcessStartInfo(self) { UseShellExecute = true, Verb = "runas" };
                try { Process.Start(elevate); }
                catch (System.ComponentModel.Win32Exception)
                {
                    // The user said No at the admin prompt.
                    MessageBox.Show("VpnPortSync needs administrator rights to create its logon task.",
                        "VpnPortSync", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return 1;
                }
                return 0;
            }

            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                                      "VpnPortSync", "launch");
            Directory.CreateDirectory(dir);
            foreach (string name in Scripts) Extract(name, Path.Combine(dir, name));

            string powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
                                             @"WindowsPowerShell\v1.0\powershell.exe");
            var psi = new ProcessStartInfo(powershell,
                "-NoProfile -ExecutionPolicy Bypass -STA -File \"" + Path.Combine(dir, "VpnPortSync-GUI.ps1") + "\"")
            {
                UseShellExecute = false,   // needed for CreateNoWindow and the environment variable
                CreateNoWindow = true,     // no console window; the settings window still shows
                WorkingDirectory = dir
            };
            psi.EnvironmentVariables["VPNPORTSYNC_EXE"] = self;
            Process.Start(psi);
            return 0;
        }
        catch (Exception e)
        {
            MessageBox.Show("VpnPortSync could not start:\n\n" + e.Message, "VpnPortSync",
                MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    static bool IsAdmin()
    {
        using (var id = WindowsIdentity.GetCurrent())
            return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
    }

    // Writes an embedded script to disk, only when it differs, so a running copy isn't disturbed needlessly.
    static void Extract(string name, string path)
    {
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        {
            if (s == null) throw new FileNotFoundException("Missing embedded file " + name);
            var ms = new MemoryStream(); s.CopyTo(ms);
            byte[] bytes = ms.ToArray();
            if (File.Exists(path))
            {
                byte[] old = File.ReadAllBytes(path);
                if (old.Length == bytes.Length && System.Linq.Enumerable.SequenceEqual(old, bytes)) return;
            }
            File.WriteAllBytes(path, bytes);
        }
    }
}
