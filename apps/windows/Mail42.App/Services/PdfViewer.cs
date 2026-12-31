using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Windows.Graphics;

namespace Mail42.Services;

/// <summary>
/// Eingebauter PDF-Betrachter: ein eigenes Fenster, das die Datei mit der PDF-Anzeige von Windows (WebView2) zeigt.
/// Blättern, Zoomen, Suchen und Drucken bringt die Anzeige selbst mit. Links im PDF öffnen im Standardbrowser.
/// </summary>
public static class PdfViewer
{
    // Offene Fenster festhalten, sonst räumt die Laufzeit sie weg.
    private static readonly List<Window> Open = new();

    public static bool IsPdf(string name, string mimeType) =>
        name.EndsWith(".pdf", StringComparison.OrdinalIgnoreCase) || mimeType.Equals("application/pdf", StringComparison.OrdinalIgnoreCase);

    public static async Task ShowAsync(string path, string title)
    {
        var web = new WebView2();
        var window = new Window { Title = title + " · Mail42", Content = web };
        Open.Add(window);
        window.Closed += (_, _) => Open.Remove(window);
        try
        {
            window.AppWindow.Resize(new SizeInt32(1000, 1100));
        }
        catch (Exception ex)
        {
            Log.Write("PDF-Fenster Größe: " + ex.Message);
        }
        window.Activate();

        await web.EnsureCoreWebView2Async();
        var file = new Uri(path);
        var s = web.CoreWebView2.Settings;
        s.AreDevToolsEnabled = false;
        s.IsStatusBarEnabled = false;
        s.IsWebMessageEnabled = false;
        s.AreDefaultScriptDialogsEnabled = false;
        // Nur die Datei selbst darf geladen werden; alles andere geht in den Standardbrowser.
        web.CoreWebView2.NavigationStarting += (_, args) =>
        {
            if (Uri.TryCreate(args.Uri, UriKind.Absolute, out var target) && target.IsFile && string.Equals(target.LocalPath, file.LocalPath, StringComparison.OrdinalIgnoreCase)) return;
            args.Cancel = true;
            if (args.Uri.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || args.Uri.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) Shell.Open(args.Uri);
        };
        web.CoreWebView2.NewWindowRequested += (_, args) =>
        {
            args.Handled = true;
            if (args.Uri.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || args.Uri.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) Shell.Open(args.Uri);
        };
        web.CoreWebView2.Navigate(file.AbsoluteUri);
    }
}
