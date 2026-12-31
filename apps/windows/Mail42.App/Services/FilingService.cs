using Mail42.Core;

namespace Mail42.Services;

/// <summary>
/// Anhänge automatisch ablegen (Kai 13.12.2026, unter Windows seit 29.12.2026, wie Android): Im Hintergrund ordnet der
/// Kern neue Anhänge ein und legt sie in Google Drive, einen Ordner auf dem PC oder Nextcloud/HiDrive. Die Oberfläche
/// hört auf <see cref="Changed"/> (Einstellungen, Lesebereich, die leise Zeile über der Liste).
/// </summary>
public static class FilingService
{
    /// <summary>Die eine leise Zeile über der Liste, leer wenn nichts zu tun ist.</summary>
    public static string Hint { get; private set; } = string.Empty;

    /// <summary>Die Anmeldung bei Google Drive läuft im Browser.</summary>
    public static bool DriveWaiting { get; private set; }

    /// <summary>Etwas wurde abgelegt, verschoben oder eingestellt: Ansichten laden neu.</summary>
    public static event Action? Changed;

    private static bool _running;

    /// <summary>Nach jedem Abholen: neue Anhänge einordnen und ablegen. Ist die Ablage aus, kostet das nichts.</summary>
    public static async Task RunAsync()
    {
        if (_running) return;
        _running = true;
        var filed = 0;
        try
        {
            for (var round = 0; round < 40; round++)
            {
                var step = await AppCore.Run(e => e.FilingStep(5));
                filed += (int)step.filed;
                if (!step.more) break;
            }
            Hint = await AppCore.Run(e => e.FilingHint());
        }
        catch (Exception ex)
        {
            Log.Write("Anhänge ablegen: " + ex.Message);
        }
        finally
        {
            _running = false;
        }
        App.Window?.DispatcherQueue.TryEnqueue(() => Changed?.Invoke());
        if (filed > 0) Log.Write($"Anhänge abgelegt: {filed}");
    }

    /// <summary>Nach jeder Änderung an der Ablage: Ansichten neu laden und gleich ablegen, was ansteht.</summary>
    public static void NoteChanged()
    {
        Changed?.Invoke();
        _ = RunAsync();
    }

    /// <summary>Google Drive verbinden: Anmeldung im Browser, danach legt Mail42 seinen Ordner „Mail42“ an.</summary>
    public static async Task ConnectDriveAsync()
    {
        if (DriveWaiting) return;
        try
        {
            var url = await AppCore.Run(e => e.FilingDriveBegin());
            DriveWaiting = true;
            Changed?.Invoke();
            if (!Shell.Open(url))
            {
                await AppCore.Run(e => e.FilingDriveCancel());
                App.Window?.ShowMessage("Der Browser ließ sich nicht öffnen.");
                return;
            }
            var setup = await AppCore.Run(e => e.FilingDriveFinish());
            App.Window?.ShowMessage(setup.driveEmail.Length > 0 ? $"Google Drive verbunden ({setup.driveEmail})" : "Google Drive verbunden");
            App.Window?.Activate();
        }
        catch (Exception ex)
        {
            Log.Write("Drive verbinden: " + ex.Message);
            App.Window?.ShowMessage(ex.Message);
        }
        finally
        {
            DriveWaiting = false;
            NoteChanged();
        }
    }

    public static void CancelDrive()
    {
        try
        {
            AppCore.Engine.FilingDriveCancel();
        }
        catch (Exception ex)
        {
            Log.Write("Drive abbrechen: " + ex.Message);
        }
        DriveWaiting = false;
        Changed?.Invoke();
    }
}
