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

    public static string DataDir { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Mail42");

    public static void Initialize()
    {
        Directory.CreateDirectory(DataDir);
        // WebView2 braucht einen beschreibbaren Ordner, auch wenn die App unter „Programme“ liegt.
        Environment.SetEnvironmentVariable("WEBVIEW2_USER_DATA_FOLDER", Path.Combine(DataDir, "WebView2"));
        _engine = MailEngine.Open(DataDir);
    }

    public static Task<T> Run<T>(Func<MailEngine, T> work) => Task.Run(() => work(Engine));

    public static Task Run(Action<MailEngine> work) => Task.Run(() => work(Engine));
}

public static class Shell
{
    /// <summary>Datei oder Link mit dem Standardprogramm von Windows öffnen.</summary>
    public static void Open(string target)
    {
        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(target) { UseShellExecute = true });
        }
        catch (Exception e)
        {
            Log.Write($"Öffnen von {target}: {e.Message}");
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
