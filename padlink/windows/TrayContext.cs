using System.ComponentModel;
using System.Diagnostics;
using System.Drawing.Drawing2D;
using Microsoft.Win32;

namespace PadLink;

/// <summary>The tray icon: quiet until you want to pair an iPad.</summary>
internal sealed class TrayContext : ApplicationContext
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private readonly NotifyIcon _icon;
    private readonly ToolStripMenuItem _startWithWindows;
    private PairForm? _pairForm;
    private bool _busy;

    public TrayContext()
    {
        _startWithWindows = new ToolStripMenuItem("Start with Windows") { CheckOnClick = true, Checked = IsStartWithWindows() };
        _startWithWindows.Click += (_, _) => SetStartWithWindows(_startWithWindows.Checked);

        var menu = new ContextMenuStrip();
        menu.Items.Add("Pair iPad...", null, async (_, _) => await PairAsync());
        menu.Items.Add("Arrange displays...", null, (_, _) => Open("ms-settings:display"));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(_startWithWindows);
        menu.Items.Add("Repair setup", null, async (_, _) => await RunSetupAsync(force: true));
        menu.Items.Add("Open setup log", null, (_, _) => Open(Paths.SetupLog));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Quit PadLink", null, (_, _) => ExitThread());

        _icon = new NotifyIcon
        {
            Icon = MakeIcon(),
            Text = "PadLink",
            ContextMenuStrip = menu,
            Visible = true,
        };
        _icon.DoubleClick += async (_, _) => await PairAsync();

        // First run: set things up and add ourselves to startup
        if (Creds.Load() == null)
        {
            if (!IsStartWithWindows())
            {
                SetStartWithWindows(true);
                _startWithWindows.Checked = true;
            }
            // Wait for the message loop to start, then run setup on the UI thread
            var once = new System.Windows.Forms.Timer { Interval = 500 };
            once.Tick += async (_, _) =>
            {
                once.Stop();
                once.Dispose();
                await RunSetupAsync(force: false);
            };
            once.Start();
        }
    }

    private async Task RunSetupAsync(bool force)
    {
        if (_busy) return;
        _busy = true;
        try
        {
            if (!force)
            {
                var answer = MessageBox.Show(
                    "PadLink needs to set itself up once. Windows will ask for permission.\n\nThis installs the display engine and sets it to use your Intel graphics, which keeps the battery happy.",
                    "PadLink", MessageBoxButtons.OKCancel, MessageBoxIcon.Information);
                if (answer != DialogResult.OK) return;
            }

            if (Paths.EngineRoot() == null && !File.Exists(Paths.BundledInstaller))
            {
                MessageBox.Show("The engine installer is missing. Keep PadLink.exe next to its \"engine\" folder from the download.",
                    "PadLink", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }

            var creds = Creds.Generate();
            string secretFile = Path.Combine(Paths.DataDir, "setup-" + Guid.NewGuid().ToString("N") + ".tmp");
            await File.WriteAllLinesAsync(secretFile, new[] { creds.User, creds.Password });

            _icon.ShowBalloonTip(3000, "PadLink", "Setting up... this can take a minute.", ToolTipIcon.Info);
            int code;
            try
            {
                var psi = new ProcessStartInfo(Environment.ProcessPath!)
                {
                    UseShellExecute = true,
                    Verb = "runas",
                    WindowStyle = ProcessWindowStyle.Hidden,
                };
                psi.ArgumentList.Add("--setup");
                psi.ArgumentList.Add(secretFile);
                using var p = Process.Start(psi)!;
                await p.WaitForExitAsync();
                code = p.ExitCode;
            }
            catch (Win32Exception)
            {
                // User said no to the permission prompt
                File.Delete(secretFile);
                return;
            }
            finally
            {
                if (File.Exists(secretFile)) File.Delete(secretFile);
            }

            if (code != 0)
            {
                MessageBox.Show("Setup didn't finish. Choose \"Open setup log\" from the tray menu to see why.",
                    "PadLink", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            creds.Save();
            _icon.ShowBalloonTip(4000, "PadLink is ready", "Double-click the tray icon to pair your iPad.", ToolTipIcon.Info);
        }
        finally
        {
            _busy = false;
        }
    }

    private async Task PairAsync()
    {
        if (_pairForm != null && !_pairForm.IsDisposed)
        {
            _pairForm.Activate();
            return;
        }

        var creds = Creds.Load();
        if (creds == null)
        {
            await RunSetupAsync(force: false);
            creds = Creds.Load();
            if (creds == null) return;
        }

        try
        {
            using var api = new EngineApi();
            // The engine can take a few seconds to start after boot or setup
            for (int i = 0; i < 10 && !await api.IsRunningAsync(); i++) await Task.Delay(1000);
            await api.LoginAsync(creds);
            var code = await api.CreatePairingCodeAsync();
            _pairForm = new PairForm(code);
            _pairForm.FormClosed += (_, _) => _pairForm = null;
            _pairForm.Show();
            _pairForm.Activate();
        }
        catch (Exception e)
        {
            MessageBox.Show("Couldn't start pairing.\n\n" + e.Message, "PadLink", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private static bool IsStartWithWindows()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKey);
        return key?.GetValue("PadLink") is string;
    }

    private static void SetStartWithWindows(bool on)
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKey);
        if (on) key.SetValue("PadLink", "\"" + Environment.ProcessPath + "\"");
        else key.DeleteValue("PadLink", throwOnMissingValue: false);
    }

    private static void Open(string target)
    {
        try { Process.Start(new ProcessStartInfo(target) { UseShellExecute = true }); }
        catch { /* nothing to open */ }
    }

    /// <summary>A little tablet glyph so we don't ship an icon file.</summary>
    private static Icon MakeIcon()
    {
        using var bmp = new Bitmap(32, 32);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.Transparent);
            using var body = new GraphicsPath();
            var r = new Rectangle(4, 2, 24, 28);
            int d = 8;
            body.AddArc(r.X, r.Y, d, d, 180, 90);
            body.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            body.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            body.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            body.CloseFigure();
            using var fill = new SolidBrush(Color.FromArgb(40, 40, 46));
            g.FillPath(fill, body);
            using var screen = new SolidBrush(Color.FromArgb(56, 189, 248));
            g.FillRectangle(screen, 7, 5, 18, 22);
        }
        return Icon.FromHandle(bmp.GetHicon());
    }

    protected override void ExitThreadCore()
    {
        _icon.Visible = false;
        _icon.Dispose();
        base.ExitThreadCore();
    }
}
