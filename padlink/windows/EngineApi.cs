using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace PadLink;

internal sealed record PairingCode(string Url, string Address, string Pin, string Word, string Name);

/// <summary>Talks to the engine's local settings API (localhost only).</summary>
internal sealed class EngineApi : IDisposable
{
    private const string Base = "https://127.0.0.1:47990";
    private readonly CookieContainer _cookies = new();
    private readonly HttpClient _http;

    public EngineApi()
    {
        var handler = new HttpClientHandler
        {
            CookieContainer = _cookies,
            // The engine uses its own self-signed certificate; we only ever talk to this laptop
            ServerCertificateCustomValidationCallback = (req, cert, chain, errors) =>
                req.RequestUri != null && req.RequestUri.IsLoopback,
        };
        _http = new HttpClient(handler) { BaseAddress = new Uri(Base), Timeout = TimeSpan.FromSeconds(10) };
    }

    public async Task<bool> IsRunningAsync()
    {
        try
        {
            using var r = await _http.GetAsync("/");
            return true;
        }
        catch (Exception e)
        {
            Log.Write("Engine check: " + e.GetBaseException().Message);
            return false;
        }
    }

    /// <summary>Uses PadLink's private engine login on every request (HTTP Basic, sent only to this laptop).</summary>
    public async Task LoginAsync(Creds creds)
    {
        string basic = Convert.ToBase64String(Encoding.UTF8.GetBytes(creds.User + ":" + creds.Password));
        _http.DefaultRequestHeaders.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Basic", basic);
        // Cheap authenticated call to confirm the login works before asking for a code
        using var r = await _http.GetAsync("/api/config");
        Log.Write("Engine login check HTTP " + (int)r.StatusCode);
        if (r.StatusCode == HttpStatusCode.Unauthorized || r.StatusCode == HttpStatusCode.Forbidden)
            throw new InvalidOperationException("The engine rejected PadLink's login. Choose \"Repair setup\" from the tray menu.");
    }

    /// <summary>Asks for a one-time pairing code (valid 3 minutes) and builds the QR link for the iPad.</summary>
    public async Task<PairingCode> CreatePairingCodeAsync()
    {
        string word = RandomWord(6);
        using var r = await _http.PostAsJsonAsync("/api/otp", new { passphrase = word, deviceName = "iPad" });
        string body = await r.Content.ReadAsStringAsync();
        Log.Write("Pairing code HTTP " + (int)r.StatusCode);
        if (!r.IsSuccessStatusCode)
            throw new InvalidOperationException("Couldn't create a pairing code: " + body);

        using var doc = JsonDocument.Parse(body);
        var root = doc.RootElement;
        string pin = root.GetProperty("otp").GetString() ?? throw new InvalidOperationException("No code returned");
        string ip = root.TryGetProperty("ip", out var ipEl) ? ipEl.GetString() ?? "" : "";
        string name = root.TryGetProperty("name", out var nEl) ? nEl.GetString() ?? Environment.MachineName : Environment.MachineName;
        if (string.IsNullOrWhiteSpace(ip)) ip = LocalIp() ?? "";
        if (ip.Length == 0) throw new InvalidOperationException("This laptop doesn't seem to be on a network.");

        string url = $"art://{ip}:47989?pin={Uri.EscapeDataString(pin)}&passphrase={Uri.EscapeDataString(word)}&name={Uri.EscapeDataString(name)}";
        return new PairingCode(url, ip, pin, word, name);
    }

    private static string RandomWord(int length)
    {
        // Letters that are hard to misread
        const string letters = "abcdefghjkmnpqrstuvwxyz";
        var sb = new StringBuilder(length);
        for (int i = 0; i < length; i++) sb.Append(letters[RandomNumberGenerator.GetInt32(letters.Length)]);
        return sb.ToString();
    }

    private static string? LocalIp()
    {
        try
        {
            using var s = new System.Net.Sockets.Socket(System.Net.Sockets.AddressFamily.InterNetwork, System.Net.Sockets.SocketType.Dgram, 0);
            s.Connect("192.0.2.1", 9); // no packet is sent; this just picks the outgoing interface
            return (s.LocalEndPoint as IPEndPoint)?.Address.ToString();
        }
        catch
        {
            return null;
        }
    }

    public void Dispose() => _http.Dispose();
}

internal sealed record Creds(string User, string Password)
{
    public static Creds Generate()
    {
        static string R(int n) => Convert.ToHexString(RandomNumberGenerator.GetBytes(n)).ToLowerInvariant();
        return new Creds("padlink-" + R(3), R(24));
    }

    public static Creds? Load()
    {
        try
        {
            if (!File.Exists(Paths.CredsFile)) return null;
            byte[] plain = ProtectedData.Unprotect(File.ReadAllBytes(Paths.CredsFile), null, DataProtectionScope.CurrentUser);
            string[] parts = Encoding.UTF8.GetString(plain).Split('\n');
            return parts.Length >= 2 ? new Creds(parts[0], parts[1]) : null;
        }
        catch
        {
            return null;
        }
    }

    public void Save()
    {
        byte[] plain = Encoding.UTF8.GetBytes(User + "\n" + Password);
        File.WriteAllBytes(Paths.CredsFile, ProtectedData.Protect(plain, null, DataProtectionScope.CurrentUser));
    }
}
