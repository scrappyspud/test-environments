namespace PadLink;

/// <summary>Dialogs that always appear in front (a tray app has no window, so plain message boxes can open behind others).</summary>
internal static class Ui
{
    public static DialogResult Show(string text, MessageBoxButtons buttons = MessageBoxButtons.OK, MessageBoxIcon icon = MessageBoxIcon.Information)
    {
        using var owner = new Form
        {
            TopMost = true,
            ShowInTaskbar = false,
            FormBorderStyle = FormBorderStyle.None,
            StartPosition = FormStartPosition.CenterScreen,
            Size = new Size(1, 1),
            Opacity = 0,
        };
        owner.Show();
        owner.Activate();
        try
        {
            return MessageBox.Show(owner, text, "PadLink", buttons, icon);
        }
        finally
        {
            owner.Close();
        }
    }
}

/// <summary>Plain-text log Sir can send: %LOCALAPPDATA%\PadLink\padlink.log</summary>
internal static class Log
{
    private static readonly object Gate = new();

    public static string FilePath => Path.Combine(Paths.DataDir, "padlink.log");

    public static void Write(string line)
    {
        try
        {
            lock (Gate)
            {
                var f = new FileInfo(FilePath);
                if (f.Exists && f.Length > 512 * 1024) f.Delete();
                File.AppendAllText(FilePath, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {line}{Environment.NewLine}");
            }
        }
        catch
        {
            // logging must never break the app
        }
    }
}
