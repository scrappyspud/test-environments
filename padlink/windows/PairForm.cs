using QRCoder;

namespace PadLink;

/// <summary>Small window with the QR code the iPad scans. The code works once, for 3 minutes.</summary>
internal sealed class PairForm : Form
{
    private readonly Label _countdown;
    private readonly System.Windows.Forms.Timer _timer;
    private int _secondsLeft = 180;

    public PairForm(PairingCode code)
    {
        Text = "Pair your iPad";
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        TopMost = true;
        AutoScaleMode = AutoScaleMode.Dpi;
        BackColor = Color.White;
        Font = new Font("Segoe UI", 10f);
        ClientSize = new Size(420, 560);

        var title = new Label
        {
            Text = "Open PadLink on your iPad and scan this",
            Font = new Font("Segoe UI Semibold", 13f),
            AutoSize = false,
            TextAlign = ContentAlignment.MiddleCenter,
            Dock = DockStyle.Top,
            Height = 56,
        };

        using var gen = new QRCodeGenerator();
        using var data = gen.CreateQrCode(code.Url, QRCodeGenerator.ECCLevel.M);
        byte[] png = new PngByteQRCode(data).GetGraphic(10);
        var qr = new PictureBox
        {
            Image = Image.FromStream(new MemoryStream(png)),
            SizeMode = PictureBoxSizeMode.Zoom,
            Dock = DockStyle.Top,
            Height = 330,
        };

        var manual = new Label
        {
            Text = $"No camera? Tap \"Type the code\" and enter:\nAddress  {code.Address}\nCode  {code.Pin}     Word  {code.Word}",
            AutoSize = false,
            TextAlign = ContentAlignment.MiddleCenter,
            Dock = DockStyle.Top,
            Height = 90,
            ForeColor = Color.FromArgb(70, 70, 70),
        };

        _countdown = new Label
        {
            AutoSize = false,
            TextAlign = ContentAlignment.MiddleCenter,
            Dock = DockStyle.Top,
            Height = 30,
            ForeColor = Color.Gray,
        };

        var close = new Button { Text = "Done", Dock = DockStyle.Bottom, Height = 40 };
        close.Click += (_, _) => Close();

        Controls.Add(close);
        Controls.Add(_countdown);
        Controls.Add(manual);
        Controls.Add(qr);
        Controls.Add(title);

        _timer = new System.Windows.Forms.Timer { Interval = 1000 };
        _timer.Tick += (_, _) => Tick();
        _timer.Start();
        Tick();
    }

    private void Tick()
    {
        if (_secondsLeft <= 0)
        {
            _timer.Stop();
            Close();
            return;
        }
        _countdown.Text = $"This code expires in {_secondsLeft / 60}:{_secondsLeft % 60:00}";
        _secondsLeft--;
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        _timer.Dispose();
        base.OnFormClosed(e);
    }
}
