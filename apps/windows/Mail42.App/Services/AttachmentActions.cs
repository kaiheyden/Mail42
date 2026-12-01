using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Services;

/// <summary>
/// Anhänge öffnen und speichern, für den Lesebereich und die Übersicht aller Anhänge.
/// Dateien, die Programme ausführen können, öffnet Mail42 nie direkt.
/// </summary>
public static class AttachmentActions
{
    /// <summary>Dateiarten, die Programme ausführen können. Mail42 öffnet sie nicht direkt.</summary>
    private static readonly HashSet<string> Risky = new(StringComparer.OrdinalIgnoreCase)
    {
        ".exe", ".com", ".scr", ".pif", ".bat", ".cmd", ".ps1", ".vbs", ".vbe", ".js", ".jse", ".wsf", ".wsh", ".hta", ".msi", ".msp",
        ".lnk", ".jar", ".reg", ".cpl", ".dll", ".iso", ".img", ".vhd", ".docm", ".xlsm", ".pptm", ".dotm", ".xlam", ".html", ".htm", ".svg",
    };

    private static string SafeName(string name)
    {
        var safe = string.Concat(Path.GetFileName(name).Split(Path.GetInvalidFileNameChars())).Trim().TrimEnd('.');
        return string.IsNullOrWhiteSpace(safe) ? "Anhang" : safe;
    }

    /// <summary>Freier Dateiname im Ordner: „Rechnung.pdf“, sonst „Rechnung (2).pdf“ und so weiter.</summary>
    private static string FreePath(string dir, string name)
    {
        var path = Path.Combine(dir, name);
        for (var n = 2; File.Exists(path) && n < 500; n++)
            path = Path.Combine(dir, $"{Path.GetFileNameWithoutExtension(name)} ({n}){Path.GetExtension(name)}");
        return path;
    }

    /// <summary>Anhang öffnen: PDFs im eingebauten Betrachter, alles andere mit dem Programm von Windows.</summary>
    public static async Task OpenAsync(XamlRoot root, ElementTheme theme, long id, int index, string fileName, string mimeType, Action<string> tell)
    {
        try
        {
            var name = SafeName(fileName);
            if (Risky.Contains(Path.GetExtension(name)))
            {
                var warn = new ContentDialog
                {
                    XamlRoot = root,
                    RequestedTheme = theme,
                    Title = "Diese Datei öffnet Mail42 nicht direkt",
                    Content = $"„{name}“ kann Programme ausführen oder Inhalte nachladen. Solche Anhänge sind ein häufiger Weg für Schadsoftware. Wenn du dem Absender vertraust, kannst du die Datei speichern und selbst öffnen.",
                    PrimaryButtonText = "Speichern unter …",
                    CloseButtonText = "Abbrechen",
                    DefaultButton = ContentDialogButton.Close,
                };
                if (await warn.ShowAsync() == ContentDialogResult.Primary) await SaveAsync(root, theme, id, index, fileName, tell, confirmed: true);
                return;
            }

            var data = await AppCore.Run(en => en.Attachment(id, (uint)index));
            var dir = Path.Combine(AppCore.DataDir, "Anhaenge", id.ToString());
            Directory.CreateDirectory(dir);
            var path = Path.Combine(dir, name);
            try
            {
                await File.WriteAllBytesAsync(path, data.data);
            }
            catch (IOException)
            {
                // Die Datei ist noch in einem anderen Programm offen: unter neuem Namen ablegen.
                path = FreePath(dir, name);
                await File.WriteAllBytesAsync(path, data.data);
            }

            if (PdfViewer.IsPdf(name, mimeType))
            {
                try
                {
                    await PdfViewer.ShowAsync(path, name);
                    return;
                }
                catch (Exception ex)
                {
                    Log.Write("PDF-Betrachter: " + ex);
                }
            }
            if (!Shell.Open(path))
            {
                Shell.Reveal(path);
                tell($"Für „{name}“ ist in Windows kein Programm eingerichtet. Die Datei liegt jetzt im geöffneten Ordner.");
            }
        }
        catch (Exception ex)
        {
            Log.Write("Anhang öffnen: " + ex);
            tell("Der Anhang ließ sich nicht öffnen: " + ex.Message);
        }
    }

    /// <summary>Anhang an einem selbst gewählten Ort speichern. Klappt die Auswahl nicht, landet er in „Downloads“.</summary>
    public static async Task SaveAsync(XamlRoot root, ElementTheme theme, long id, int index, string fileName, Action<string> tell, bool confirmed = false)
    {
        var name = SafeName(fileName);
        try
        {
            if (!confirmed && Risky.Contains(Path.GetExtension(name)))
            {
                var warn = new ContentDialog
                {
                    XamlRoot = root,
                    RequestedTheme = theme,
                    Title = "Wirklich speichern?",
                    Content = $"„{name}“ kann Programme ausführen oder Inhalte nachladen. Speichere die Datei nur, wenn du dem Absender vertraust.",
                    PrimaryButtonText = "Speichern",
                    CloseButtonText = "Abbrechen",
                    DefaultButton = ContentDialogButton.Close,
                };
                if (await warn.ShowAsync() != ContentDialogResult.Primary) return;
            }

            var data = await AppCore.Run(en => en.Attachment(id, (uint)index));
            string? path = null;
            var picked = false;
            try
            {
                var picker = new Windows.Storage.Pickers.FileSavePicker { SuggestedFileName = Path.GetFileNameWithoutExtension(name) };
                WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(App.Window));
                picker.SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.Downloads;
                var extension = Path.GetExtension(name);
                picker.FileTypeChoices.Add("Datei", new List<string> { string.IsNullOrEmpty(extension) ? "." : extension });
                var file = await picker.PickSaveFileAsync();
                picked = true;
                if (file == null) return; // abgebrochen
                path = file.Path;
            }
            catch (Exception ex) when (!picked)
            {
                Log.Write("Speichern-Dialog: " + ex);
            }

            if (path == null)
            {
                var downloads = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
                Directory.CreateDirectory(downloads);
                path = FreePath(downloads, name);
            }
            await File.WriteAllBytesAsync(path, data.data);
            tell($"Gespeichert: {path}");
            if (!picked) Shell.Reveal(path);
        }
        catch (Exception ex)
        {
            Log.Write("Anhang speichern: " + ex);
            tell("Der Anhang ließ sich nicht speichern: " + ex.Message);
        }
    }
}
