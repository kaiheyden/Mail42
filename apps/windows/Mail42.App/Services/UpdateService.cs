using System.Diagnostics;
using Mail42.Core;

namespace Mail42.Services;

/// <summary>
/// Updates vom eigenen Server. Suchen, Laden und Prüfen der Unterschrift macht der Kern;
/// hier wird nur die geprüfte Installationsdatei gestartet und Mail42 beendet.
/// </summary>
public static class UpdateService
{
    public static string CurrentVersion => typeof(App).Assembly.GetName().Version?.ToString(3) ?? "0.0.0";

    /// <summary>Wahr, wenn eine Adresse eingetragen ist und diese Ausgabe den Schlüssel der Firma enthält.</summary>
    public static bool Ready(UpdateSetup setup) => setup.available && setup.url.Length > 0;

    public static Task<UpdateInfo> CheckAsync() => AppCore.Run(e => e.CheckUpdate(CurrentVersion));

    /// <summary>
    /// Lädt die freigegebene Version, startet das Installationsprogramm und beendet Mail42.
    /// Das Installationsprogramm läuft ohne Rückfragen und startet Mail42 danach wieder.
    /// </summary>
    public static async Task InstallAsync()
    {
        var path = await AppCore.Run(e => e.DownloadUpdate(CurrentVersion));
        Log.Write("Update wird installiert: " + path);
        Process.Start(new ProcessStartInfo(path, "/SILENT /SUPPRESSMSGBOXES /NORESTART /RELAUNCH") { UseShellExecute = true });
        Microsoft.UI.Xaml.Application.Current.Exit();
    }
}
