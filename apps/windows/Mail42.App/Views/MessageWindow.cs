using Mail42.Services;
using Mail42.ViewModels;
using Microsoft.UI.Xaml;
using Windows.Graphics;

namespace Mail42.Views;

/// <summary>
/// Eine Mail in einem eigenen Fenster (Doppelklick in der Liste), mit derselben Leiste wie im Lesebereich:
/// Antworten, Weiterleiten, Archivieren, Löschen, Verschieben. Verschwindet die Mail, schließt das Fenster.
/// </summary>
public static class MessageWindow
{
    // Offene Fenster festhalten, sonst räumt die Laufzeit sie weg.
    private static readonly List<Window> Open = new();

    public static async void Show(MailView owner, MessageItem item)
    {
        try
        {
            var reader = new ReaderView { RequestedTheme = ThemeService.RequestedTheme };
            var window = new Window { Title = (string.IsNullOrWhiteSpace(item.Subject) ? "(Kein Betreff)" : item.Subject) + " · Mail42", Content = reader };
            Open.Add(window);

            void OnRelocated(IReadOnlyCollection<long> ids)
            {
                if (ids.Contains(item.Id)) window.Close();
            }

            owner.Relocated += OnRelocated;
            window.Closed += (_, _) =>
            {
                owner.Relocated -= OnRelocated;
                Open.Remove(window);
            };
            reader.ActionRequested += async (action, anchor) =>
            {
                await owner.RunActionForAsync(action, item, anchor);
                reader.UpdateState(item);
            };

            try
            {
                window.AppWindow.SetIcon(System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "Mail42.ico"));
                window.AppWindow.Resize(new SizeInt32(1100, 900));
            }
            catch (Exception ex)
            {
                Log.Write("Mail-Fenster: " + ex.Message);
            }
            // Der Doppelklick endet erst nach dem Öffnen: Die Liste im Hauptfenster bekommt dann noch einmal
            // den Fokus und würde das neue Fenster verdecken. Darum kurz warten und es danach nach vorn holen.
            await Task.Delay(250);
            window.Activate();
            await reader.ShowAsync(item);
            if (Open.Contains(window)) window.Activate();
        }
        catch (Exception ex)
        {
            Log.Write("Mail im eigenen Fenster: " + ex);
            App.Window?.ShowMessage("Die Mail ließ sich nicht in einem eigenen Fenster öffnen: " + ex.Message);
        }
    }
}
