using Mail42.Core;

namespace Mail42.Services;

/// <summary>
/// Zugriff auf den gemeinsamen Rust-Kern. Alle Aufrufe laufen im Hintergrund,
/// damit das Fenster nie hängt.
/// </summary>
public static class AppCore
{
    private static MailEngine? _engine;

    public static MailEngine Engine => _engine ?? throw new InvalidOperationException("Kern nicht gestartet");

    public static string DataDir { get; } = string.IsNullOrWhiteSpace(LaunchOptions.Current.DataDir)
        ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Mail42")
        : Path.GetFullPath(LaunchOptions.Current.DataDir);

    public static void Initialize()
    {
        Directory.CreateDirectory(DataDir);
        // WebView2 braucht einen beschreibbaren Ordner, auch wenn die App unter „Programme“ liegt.
        Environment.SetEnvironmentVariable("WEBVIEW2_USER_DATA_FOLDER", Path.Combine(DataDir, "WebView2"));
        _engine = MailEngine.Open(DataDir);

        // Nur für Tests und Bildschirmfotos (siehe LaunchOptions).
        var options = LaunchOptions.Current;
        if (options.Demo) _engine.AddDemoAccount();
        if (options.Theme is "light" or "dark")
        {
            var mode = options.Theme == "dark" ? ThemeMode.Dark : ThemeMode.Light;
            _engine.SaveSettings(_engine.Settings() with { themeMode = mode });
        }
    }

    public static Task<T> Run<T>(Func<MailEngine, T> work) => Task.Run(() => work(Engine));

    public static Task Run(Action<MailEngine> work) => Task.Run(() => work(Engine));
}

public static class Shell
{
    /// <summary>Datei oder Link mit dem Standardprogramm von Windows öffnen. Liefert, ob das geklappt hat.</summary>
    public static bool Open(string target)
    {
        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(target) { UseShellExecute = true });
            return true;
        }
        catch (Exception e)
        {
            Log.Write($"Öffnen von {target}: {e.Message}");
            return false;
        }
    }

    /// <summary>Die Datei im Explorer zeigen und markieren.</summary>
    public static void Reveal(string path)
    {
        try
        {
            System.Diagnostics.Process.Start("explorer.exe", $"/select,\"{path}\"");
        }
        catch (Exception e)
        {
            Log.Write($"Im Ordner zeigen {path}: {e.Message}");
        }
    }
}

public static class Log
{
    public static void Write(string text)
    {
        try
        {
            File.AppendAllText(Path.Combine(AppCore.DataDir, "mail42.log"), $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {text}{Environment.NewLine}");
        }
        catch
        {
            // Protokoll ist nur eine Hilfe, nie ein Grund für einen Absturz.
        }
    }
}
