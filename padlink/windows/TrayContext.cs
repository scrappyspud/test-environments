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
        menu.Items.Add("Open logs folder", null, (_, _) => Open(Paths.DataDir));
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
        Log.Write($"PadLink started from {AppContext.BaseDirectory} (engine: {Paths.EngineRoot() ?? "not installed"}, login saved: {Creds.Load() != null})");

        // First run, or this download carries a different engine than the one installed: set up
        if (Creds.Load() == null || EngineNeedsUpdate())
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
        if (_busy)
        {
            Log.Write("Setup requested while setup is already running");
            _icon.ShowBalloonTip(3000, "PadLink", "Setup is still running. Give it a minute.", ToolTipIcon.Info);
            return;
        }
        _busy = true;
        Log.Write($"Setup start (force={force}, engine={(Paths.EngineRoot() ?? "not installed")})");
        try
        {
            if (!force)
            {
                var answer = Ui.Show(
                    "PadLink needs to set itself up once. Windows will ask for permission.\n\nThis installs the display engine and sets it to use your Intel graphics, which keeps the battery happy.",
                    MessageBoxButtons.OKCancel);
                if (answer != DialogResult.OK) { Log.Write("Setup cancelled by user"); return; }
            }

            if (Paths.EngineRoot() == null && !File.Exists(Paths.BundledInstaller))
            {
                Log.Write("Engine installer missing at " + Paths.BundledInstaller);
                Ui.Show("The engine installer is missing. Keep PadLink.exe next to its \"engine\" folder from the download.", icon: MessageBoxIcon.Error);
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
                Log.Write("Admin prompt declined");
                File.Delete(secretFile);
                _icon.ShowBalloonTip(4000, "PadLink", "Setup needs admin permission once. Choose Repair setup to try again.", ToolTipIcon.Warning);
                return;
            }
            finally
            {
                if (File.Exists(secretFile)) File.Delete(secretFile);
            }

            Log.Write("Setup finished with exit code " + code);
            if (code == 2)
            {
                creds.Save();
                Ui.Show("Setup finished, but the display engine didn't start.\n\nPlease send me these files:\nC:\\Program Files\\Apollo\\config\\sunshine.log\nand engine-install.log from the PadLink logs folder", icon: MessageBoxIcon.Warning);
                return;
            }
            if (code != 0)
            {
                Ui.Show("Setup didn't finish. Choose \"Open logs folder\" from the tray menu and send me setup.log.", icon: MessageBoxIcon.Warning);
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
        Log.Write("Pair iPad clicked");
        if (_pairForm != null && !_pairForm.IsDisposed)
        {
            _pairForm.Activate();
            return;
        }

        var creds = Creds.Load();
        if (creds == null)
        {
            Log.Write("No saved engine login yet: running setup first");
            await RunSetupAsync(force: false);
            creds = Creds.Load();
            if (creds == null)
            {
                if (!_busy)
                {
                    Ui.Show("PadLink isn't set up yet, so there's nothing to pair with.\n\nChoose \"Repair setup\" from the tray menu and say yes to the admin prompt.", icon: MessageBoxIcon.Warning);
                }
                return;
            }
        }

        _icon.ShowBalloonTip(2000, "PadLink", "Getting a pairing code...", ToolTipIcon.None);
        try
        {
            using var api = new EngineApi();
            // The engine can take a few seconds to start after boot or setup
            bool up = false;
            for (int i = 0; i < 15 && !(up = await api.IsRunningAsync()); i++) await Task.Delay(1000);
            Log.Write("Engine reachable: " + up);
            if (!up)
            {
                var again = Ui.Show("The display engine isn't running on this laptop.\n\nRepair setup now? (Windows will ask for permission.)", MessageBoxButtons.YesNo, MessageBoxIcon.Warning);
                if (again == DialogResult.Yes) await RunSetupAsync(force: true);
                return;
            }
            await api.LoginAsync(creds);
            Log.Write("Engine login OK");
            var code = await api.CreatePairingCodeAsync();
            Log.Write($"Pairing code created for {code.Address}");
            _pairForm = new PairForm(code);
            _pairForm.FormClosed += (_, _) => _pairForm = null;
            _pairForm.Show();
            _pairForm.Activate();
        }
        catch (Exception e)
        {
            Log.Write("Pairing failed: " + e);
            Ui.Show("Couldn't start pairing.\n\n" + e.Message + "\n\nIf this keeps happening, choose \"Open logs folder\" and send me padlink.log.", icon: MessageBoxIcon.Warning);
        }
    }

    private static bool EngineNeedsUpdate()
    {
        try
        {
            string? root = Paths.EngineRoot();
            if (root == null || !File.Exists(Paths.BundledInstaller)) return root == null;
            string marker = Path.Combine(root, "padlink-engine.sha256");
            string installed = File.Exists(marker) ? File.ReadAllText(marker).Trim() : "";
            using var f = File.OpenRead(Paths.BundledInstaller);
            string bundled = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(f));
            bool update = installed != bundled;
            if (update) Log.Write("Bundled engine differs from the installed one: will update");
            return update;
        }
        catch (Exception e)
        {
            Log.Write("Engine version check failed: " + e.Message);
            return false;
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
