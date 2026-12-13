using Microsoft.Win32;

namespace PadLink;

internal static class Paths
{
    public const string ServiceName = "ApolloService";

    public static string DataDir
    {
        get
        {
            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PadLink");
            Directory.CreateDirectory(dir);
            return dir;
        }
    }

    public static string CredsFile => Path.Combine(DataDir, "creds.bin");
    public static string SetupLog => Path.Combine(DataDir, "setup.log");

    public static string BundledInstaller => Path.Combine(AppContext.BaseDirectory, "engine", "VibepolloSetup.exe");

    /// <summary>Folder the streaming engine is installed in, or null if it isn't installed.</summary>
    public static string? EngineRoot()
    {
        // The service points at <root>\tools\sunshinesvc.exe
        using (var key = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\" + ServiceName))
        {
            if (key?.GetValue("ImagePath") is string image)
            {
                string exe = image.Trim();
                if (exe.StartsWith('"'))
                {
                    int end = exe.IndexOf('"', 1);
                    exe = end > 0 ? exe.Substring(1, end - 1) : exe.Trim('"');
                }
                else
                {
                    int sp = exe.IndexOf(".exe", StringComparison.OrdinalIgnoreCase);
                    if (sp > 0) exe = exe.Substring(0, sp + 4);
                }
                string? tools = Path.GetDirectoryName(exe);
                string? root = tools != null ? Path.GetDirectoryName(tools) : null;
                if (root != null && File.Exists(Path.Combine(root, "sunshine.exe")))
                {
                    return root;
                }
            }
        }

        string fallback = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Apollo");
        return File.Exists(Path.Combine(fallback, "sunshine.exe")) ? fallback : null;
    }
}
