using System.Diagnostics;
using System.Management;
using System.ServiceProcess;

namespace PadLink;

/// <summary>
/// One-time setup that needs admin rights: installs the bundled streaming engine,
/// points it at the Intel GPU's Quick Sync encoder, and gives it a login only PadLink knows.
/// </summary>
internal static class Setup
{
    private static StreamWriter? _log;

    public static int Run(string secretFile)
    {
        string logPath = Path.Combine(Path.GetDirectoryName(secretFile) ?? Path.GetTempPath(), "setup.log");
        try
        {
            _log = new StreamWriter(logPath, append: false) { AutoFlush = true };
            Log("PadLink setup " + DateTime.Now.ToString("u"));

            string[] secret = File.ReadAllLines(secretFile);
            File.Delete(secretFile);
            if (secret.Length < 2) throw new InvalidOperationException("bad secret file");
            string user = secret[0].Trim(), pass = secret[1].Trim();

            string? root = Paths.EngineRoot();
            string bundledHash = File.Exists(Paths.BundledInstaller) ? HashFile(Paths.BundledInstaller) : "";
            string installedHash = root != null && File.Exists(Path.Combine(root, "padlink-engine.sha256"))
                ? File.ReadAllText(Path.Combine(root, "padlink-engine.sha256")).Trim() : "";
            if (root == null || (bundledHash.Length > 0 && bundledHash != installedHash))
            {
                // Missing, or a different (newer) engine came with this PadLink download
                StopService();
                InstallEngine();
                root = Paths.EngineRoot() ?? throw new InvalidOperationException("Engine install finished but it wasn't found.");
                if (bundledHash.Length > 0) File.WriteAllText(Path.Combine(root, "padlink-engine.sha256"), bundledHash);
            }
            Log("Engine folder: " + root);

            string adapter = FindIntelAdapter();
            Log("Encoder GPU: " + (adapter.Length > 0 ? adapter : "(automatic)"));

            StopService();
            WriteConfig(root, adapter);
            SetCredentials(root, user, pass);
            StartService();
            if (!WaitForEngine(TimeSpan.FromSeconds(30)))
            {
                Log("Engine service started but its local port 47990 never opened. See " + Path.Combine(root, "config", "sunshine.log"));
                return 2;
            }
            Log("Engine answering on port 47990");
            Log("Done");
            return 0;
        }
        catch (Exception e)
        {
            Log("FAILED: " + e);
            return 1;
        }
        finally
        {
            _log?.Dispose();
        }
    }

    private static void Log(string line) => _log?.WriteLine(line);

    private static string HashFile(string path)
    {
        using var f = File.OpenRead(path);
        return Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(f));
    }

    private static bool WaitForEngine(TimeSpan timeout)
    {
        var until = DateTime.UtcNow + timeout;
        while (DateTime.UtcNow < until)
        {
            try
            {
                using var c = new System.Net.Sockets.TcpClient();
                if (c.ConnectAsync("127.0.0.1", 47990).Wait(1000) && c.Connected) return true;
            }
            catch
            {
                // not up yet
            }
            Thread.Sleep(1000);
        }
        return false;
    }

    private static void InstallEngine()
    {
        string installer = Paths.BundledInstaller;
        if (!File.Exists(installer)) throw new FileNotFoundException("Bundled engine installer is missing", installer);

        // An older Apollo (NSIS installer) uses the same folder and service name: remove it first
        string? old = Paths.EngineRoot();
        if (old != null && File.Exists(Path.Combine(old, "Uninstall.exe")))
        {
            Log("Removing older engine in " + old);
            var un = new ProcessStartInfo(Path.Combine(old, "Uninstall.exe")) { UseShellExecute = false };
            un.ArgumentList.Add("/S");
            un.ArgumentList.Add("_?=" + old); // makes the uninstaller wait until it's done
            using (var u = Process.Start(un)!)
            {
                if (!u.WaitForExit(10 * 60 * 1000)) throw new System.TimeoutException("Removing the old engine took too long");
                Log("Old engine uninstall exit code " + u.ExitCode);
            }
            try { File.Delete(Path.Combine(old, "Uninstall.exe")); } catch { }
            try { File.Delete(Path.Combine(old, "padlink-engine.sha256")); } catch { }
        }

        string msiLog = Path.Combine(Path.GetDirectoryName(Paths.SetupLog)!, "engine-install.log");
        Log("Installing engine (silent)... log: " + msiLog);
        // Vibepollo's setup passes these through to its embedded MSI and waits for it.
        // Its own virtual display driver is installed by default; the game controller driver isn't needed.
        var psi = new ProcessStartInfo(installer) { UseShellExecute = false };
        foreach (var a in new[] { "/qn", "/norestart", "INSTALL_VIRTUAL_GAMEPAD_DRIVER=0", "/l*v", msiLog }) psi.ArgumentList.Add(a);
        using var p = Process.Start(psi)!;
        if (!p.WaitForExit(15 * 60 * 1000)) throw new System.TimeoutException("Engine installer took too long");
        Log("Installer exit code " + p.ExitCode);
        // 0 = done, 3010/1641 = done but Windows wants a restart
        if (p.ExitCode != 0 && p.ExitCode != 3010 && p.ExitCode != 1641)
            throw new InvalidOperationException("Engine installer failed with code " + p.ExitCode + ". See " + msiLog);
        // The service can take a moment to register
        for (int i = 0; i < 30 && Paths.EngineRoot() == null; i++) Thread.Sleep(1000);
    }

    /// <summary>Name of the Intel GPU, so encoding and the virtual screen stay on it (not the discrete GPU).</summary>
    private static string FindIntelAdapter()
    {
        try
        {
            using var searcher = new ManagementObjectSearcher("SELECT Name FROM Win32_VideoController");
            foreach (var o in searcher.Get())
            {
                string name = o["Name"] as string ?? "";
                Log("GPU found: " + name);
                if (name.Contains("Intel", StringComparison.OrdinalIgnoreCase)) return name.Trim();
            }
        }
        catch (Exception e)
        {
            Log("GPU lookup failed: " + e.Message);
        }
        return "";
    }

    private static void WriteConfig(string root, string adapter)
    {
        string dir = Path.Combine(root, "config");
        Directory.CreateDirectory(dir);
        string conf = Path.Combine(dir, "sunshine.conf");

        var wanted = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            // Hardware encoding on the Intel GPU (Quick Sync): low latency, low power
            ["encoder"] = adapter.Length > 0 ? "quicksync" : "",
            ["adapter_name"] = adapter,
            ["qsv_preset"] = "fast",
            // The settings web page is reachable only from this laptop
            ["origin_web_ui_allowed"] = "pc",
            // Only PadLink's tray icon, not the engine's
            ["system_tray"] = "disabled",
        };

        var lines = File.Exists(conf) ? File.ReadAllLines(conf).ToList() : new List<string>();
        var done = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        for (int i = 0; i < lines.Count; i++)
        {
            int eq = lines[i].IndexOf('=');
            if (eq <= 0) continue;
            string key = lines[i].Substring(0, eq).Trim();
            if (wanted.TryGetValue(key, out string? val))
            {
                lines[i] = val.Length > 0 ? $"{key} = {val}" : "";
                done.Add(key);
            }
        }
        foreach (var kv in wanted)
        {
            if (!done.Contains(kv.Key) && kv.Value.Length > 0) lines.Add($"{kv.Key} = {kv.Value}");
        }
        File.WriteAllLines(conf, lines.Where(l => l.Length > 0));
        Log("Config written: " + string.Join(", ", wanted.Where(kv => kv.Value.Length > 0).Select(kv => kv.Key)));
    }

    private static void SetCredentials(string root, string user, string pass)
    {
        var psi = new ProcessStartInfo(Path.Combine(root, "sunshine.exe"))
        {
            WorkingDirectory = root,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        psi.ArgumentList.Add("--creds");
        psi.ArgumentList.Add(user);
        psi.ArgumentList.Add(pass);
        using var p = Process.Start(psi)!;
        p.StandardOutput.ReadToEnd();
        p.StandardError.ReadToEnd();
        if (!p.WaitForExit(60_000)) throw new System.TimeoutException("Setting the engine login took too long");
        Log("Engine login set (exit code " + p.ExitCode + ")");
    }

    private static void StopService()
    {
        try
        {
            using var sc = new ServiceController(Paths.ServiceName);
            if (sc.Status != ServiceControllerStatus.Stopped)
            {
                sc.Stop();
                sc.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(30));
            }
        }
        catch (Exception e)
        {
            Log("Stop service: " + e.Message);
        }
    }

    private static void StartService()
    {
        // Start with Windows so the iPad can always connect
        using (var p = Process.Start(new ProcessStartInfo("sc.exe", $"config {Paths.ServiceName} start= auto") { UseShellExecute = false, CreateNoWindow = true })!)
        {
            p.WaitForExit(30_000);
        }
        using var sc = new ServiceController(Paths.ServiceName);
        sc.Refresh();
        if (sc.Status != ServiceControllerStatus.Running)
        {
            sc.Start();
            sc.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(30));
        }
        Log("Engine service running");
    }
}
