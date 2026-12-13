namespace PadLink;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        // Elevated one-time setup, started by the tray app itself
        if (args.Length >= 2 && args[0] == "--setup")
        {
            return Setup.Run(args[1]);
        }

        using var single = new Mutex(true, @"Local\PadLink.Tray", out bool first);
        if (!first)
        {
            return 0;
        }

        ApplicationConfiguration.Initialize();
        Application.Run(new TrayContext());
        return 0;
    }
}
