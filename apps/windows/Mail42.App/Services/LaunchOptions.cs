namespace Mail42.Services;

/// <summary>
/// Startoptionen für Tests und Bildschirmfotos, z. B.
/// <c>Mail42.exe --data-dir=C:\\Temp\\m42 --demo --view=message --theme=dark --no-intro</c>.
/// Im normalen Betrieb werden keine Optionen übergeben.
/// </summary>
public sealed class LaunchOptions
{
    public string? DataDir { get; private set; }
    public bool Demo { get; private set; }
    /// <summary>home, inbox, message, selection, compose, settings, intro</summary>
    public string? View { get; private set; }
    public string? Theme { get; private set; }
    public bool NoIntro { get; private set; }
    public bool Maximized { get; private set; }
    /// <summary>Nur für die automatischen Klicktests: die Startseite schreibt auf, wo ihre Knöpfe liegen.</summary>
    public bool TestHooks { get; private set; }
    /// <summary>
    /// Nur für Tests: Animationen laufen, auch wenn Windows sie abgeschaltet hat (wie auf den Testrechnern).
    /// Ohne das bliebe ein Fehler in einer Animation unbemerkt, bis ihn ein Mensch sieht.
    /// </summary>
    public bool ForceAnimations { get; private set; }

    public static LaunchOptions Current { get; } = Parse(Environment.GetCommandLineArgs().Skip(1));

    public static LaunchOptions Parse(IEnumerable<string> args)
    {
        var o = new LaunchOptions();
        foreach (var arg in args)
        {
            var parts = arg.Split('=', 2);
            var value = parts.Length > 1 ? parts[1].Trim('"') : null;
            switch (parts[0].ToLowerInvariant())
            {
                case "--data-dir": o.DataDir = value; break;
                case "--demo": o.Demo = true; break;
                case "--view": o.View = value?.ToLowerInvariant(); break;
                case "--theme": o.Theme = value?.ToLowerInvariant(); break;
                case "--no-intro": o.NoIntro = true; break;
                case "--maximized": o.Maximized = true; break;
                case "--test-hooks": o.TestHooks = true; break;
                case "--animations": o.ForceAnimations = true; break;
            }
        }
        return o;
    }
}
