using Microsoft.UI.Xaml;

namespace Browse42;

public partial class App : Application
{
    public static MainWindow? Window { get; private set; }

    public App()
    {
        InitializeComponent();
        UnhandledException += (_, e) =>
        {
            Log.Write("Unbehandelter Fehler: " + e.Exception);
            e.Handled = true;
        };
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        // Cookies, Verlauf und Cache der Webseiten liegen im Benutzerprofil, nicht neben der Programmdatei.
        Environment.SetEnvironmentVariable("WEBVIEW2_USER_DATA_FOLDER", Path.Combine(Options.Current.DataDir, "Web"));
        Log.Write("Browse42 startet, Version " + typeof(App).Assembly.GetName().Version);
        Window = new MainWindow();
        Window.Activate();
    }
}

/// <summary>Startoptionen (für Tests und Bildschirmfotos): --url=, --theme=light|dark, --maximized, --data-dir=, --serioes.</summary>
public sealed class Options
{
    public static Options Current { get; } = Parse(Environment.GetCommandLineArgs().Skip(1));

    public string? StartUrl { get; private set; }
    public string? Theme { get; private set; }
    public bool Maximized { get; private set; }
    public bool Serious { get; private set; }
    public string DataDir { get; private set; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Browse42");

    private static Options Parse(IEnumerable<string> args)
    {
        var o = new Options();
        foreach (var a in args)
        {
            if (a.StartsWith("--url=")) o.StartUrl = a["--url=".Length..];
            else if (a.StartsWith("--theme=")) o.Theme = a["--theme=".Length..];
            else if (a == "--maximized") o.Maximized = true;
            else if (a == "--serioes") o.Serious = true;
            else if (a.StartsWith("--data-dir=") && a.Length > "--data-dir=".Length) o.DataDir = a["--data-dir=".Length..];
            else if (!a.StartsWith("--") && o.StartUrl is null) o.StartUrl = a; // z. B. ein Link, mit dem Windows uns startet
        }
        Directory.CreateDirectory(o.DataDir);
        return o;
    }
}

public static class Log
{
    private static readonly object Gate = new();

    public static void Write(string text)
    {
        try
        {
            lock (Gate)
            {
                File.AppendAllText(Path.Combine(Options.Current.DataDir, "browse42.log"),
                    $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {text}{Environment.NewLine}");
            }
        }
        catch
        {
            // Protokoll darf nie den Browser aufhalten.
        }
    }
}
