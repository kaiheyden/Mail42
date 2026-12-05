using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Windows.Graphics;

namespace Mail42.Services;

/// <summary>
/// Drucken: zeigt die Mail als Druckansicht (hell, mit Kopf aus Absender, Empfängern, Datum und Betreff)
/// in einem eigenen Fenster und öffnet den Druckdialog. Skripte bleiben aus, Internetbilder gesperrt.
/// </summary>
public static class PrintWindow
{
    private static readonly List<Window> Open = new();

    public static async Task ShowAsync(string html, string title)
    {
        var web = new WebView2();
        var window = new Window { Title = "Drucken: " + title + " · Mail42", Content = web };
        Open.Add(window);
        window.Closed += (_, _) => Open.Remove(window);
        try
        {
            window.AppWindow.SetIcon(System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "Mail42.ico"));
            window.AppWindow.Resize(new SizeInt32(1000, 1000));
        }
        catch (Exception ex)
        {
            Log.Write("Druckfenster: " + ex.Message);
        }
        window.Activate();

        await web.EnsureCoreWebView2Async();
        var s = web.CoreWebView2.Settings;
        s.IsScriptEnabled = false;
        s.AreDefaultScriptDialogsEnabled = false;
        s.IsWebMessageEnabled = false;
        s.AreDevToolsEnabled = false;
        s.IsStatusBarEnabled = false;
        var loaded = false;
        // Links führen aus der Druckansicht nirgendwohin.
        web.CoreWebView2.NavigationStarting += (_, args) =>
        {
            if (loaded) args.Cancel = true;
        };
        web.CoreWebView2.NewWindowRequested += (_, args) => args.Handled = true;
        web.CoreWebView2.NavigationCompleted += (_, _) =>
        {
            if (loaded) return;
            loaded = true;
            try
            {
                web.CoreWebView2.ShowPrintUI(CoreWebView2PrintDialogKind.Browser);
            }
            catch (Exception ex)
            {
                Log.Write("Druckdialog: " + ex);
                App.Window?.ShowMessage("Der Druckdialog ließ sich nicht öffnen: " + ex.Message);
            }
        };
        web.NavigateToString(html);
    }
}
