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
        Log("Installing engine (silent)...");
        using var p = Process.Start(new ProcessStartInfo(installer, "/S") { UseShellExecute = false })!;
        if (!p.WaitForExit(15 * 60 * 1000)) throw new System.TimeoutException("Engine installer took too long");
        Log("Installer exit code " + p.ExitCode);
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
