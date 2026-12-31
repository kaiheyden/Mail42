using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Windows.Graphics;

namespace Mail42.Services;

/// <summary>
/// Word, Excel, PowerPoint und Co. direkt in Mail42 lesen (Kai 15.12.2026). Der Kern macht aus dem Anhang eine ruhige
/// HTML-Seite ohne Skripte (Bilder als data:-Adressen); hier zeigt sie ein eigenes Fenster wie der PDF-Betrachter,
/// oben eine dunkle Leiste mit Schließen, Name, „Öffnen mit …“ und Speichern. Skripte aus, kein Netz.
/// </summary>
public static class OfficeViewer
{
    private static readonly List<Window> Open = new();

    /// <summary>Art der Ansicht laut Kern („“ = keine, dann wie bisher mit Windows öffnen).</summary>
    public static string Kind(string name, string mimeType)
    {
        try
        {
            return AppCore.Engine.OfficeKind(name, mimeType);
        }
        catch
        {
            return "";
        }
    }

    public static async Task ShowAsync(long id, int index, string name, string path, bool dark)
    {
        var html = await AppCore.Run(e => e.OfficeHtml(id, (uint)index, dark));
        await ShowPageAsync(html, id, index, name, path, dark);
    }

    /// <summary>Für die Klicktests: eine Beispieltabelle ohne Mail dahinter.</summary>
    public static async Task ShowExampleAsync()
    {
        var csv = "Objekt;Anlage;Letzte Wartung;Nächste Wartung;Kosten\nLagerhalle Süd;Videoüberwachung;12.03.2026;12.03.2027;480,00\n"
            + "Büro Nord;Alarmanlage;02.06.2026;02.06.2027;320,50\nKita Neubau;Brandmelder;—;15.01.2027;890,00\n";
        var dir = Path.Combine(AppCore.DataDir, "Anhaenge", "beispiel");
        Directory.CreateDirectory(dir);
        var path = Path.Combine(dir, "Wartungsplan.csv");
        var bytes = System.Text.Encoding.UTF8.GetBytes(csv);
        await File.WriteAllBytesAsync(path, bytes);
        var html = await AppCore.Run(e => e.OfficeHtmlBytes("Wartungsplan.csv", bytes, false));
        await ShowPageAsync(html, -1, 0, "Wartungsplan.csv", path, false);
    }

    private static async Task ShowPageAsync(string html, long id, int index, string name, string path, bool dark)
    {
        // Als Datei neben den Anhang legen: NavigateToString schafft nur 2 MB, Bilder machen die Seite schnell größer.
        var page = Path.Combine(Path.GetDirectoryName(path) ?? AppCore.DataDir, $".ansicht-{index}.html");
        await File.WriteAllTextAsync(page, html);

        var bar = Ui.Brush("#0B0B0D");
        var white = new SolidColorBrush(Colors.White);
        var quiet = Ui.Brush("#A6FFFFFF");
        Button Head(string glyph, string text, string automationId)
        {
            var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7 };
            if (glyph.Length > 0) line.Children.Add(new FontIcon { Glyph = glyph, FontSize = 13, Foreground = white });
            if (text.Length > 0) line.Children.Add(new TextBlock { Text = text, FontSize = 13, Foreground = white, VerticalAlignment = VerticalAlignment.Center });
            var button = new Button
            {
                Content = line,
                Background = new SolidColorBrush(Colors.Transparent),
                BorderThickness = new Thickness(0),
                Padding = new Thickness(10, 6, 10, 6),
                CornerRadius = new CornerRadius(6),
                RequestedTheme = ElementTheme.Dark,
                VerticalAlignment = VerticalAlignment.Center,
            };
            AutomationProperties.SetAutomationId(button, automationId);
            AutomationProperties.SetName(button, text.Length > 0 ? text : "Schließen");
            return button;
        }
        var close = Head("", "", "OfficeClose");
        ToolTipService.SetToolTip(close, "Schließen");
        var title = new TextBlock
        {
            Text = name,
            FontSize = 14,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = white,
            VerticalAlignment = VerticalAlignment.Center,
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        AutomationProperties.SetAutomationId(title, "OfficeTitle");
        var status = new TextBlock { FontSize = 12, Foreground = quiet, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = 320 };
        var openWith = Head("", "Öffnen mit …", "OfficeOpenWith");
        var save = Head("", "Speichern", "OfficeSave");

        var head = new Grid { Background = bar, Padding = new Thickness(8, 6, 10, 6), ColumnSpacing = 6 };
        foreach (var w in new[] { GridLength.Auto, new GridLength(1, GridUnitType.Star), GridLength.Auto, GridLength.Auto, GridLength.Auto })
            head.ColumnDefinitions.Add(new ColumnDefinition { Width = w });
        void Put(FrameworkElement e, int column) { Grid.SetColumn(e, column); head.Children.Add(e); }
        Put(close, 0);
        Put(title, 1);
        Put(status, 2);
        Put(openWith, 3);
        Put(save, 4);

        var web = new WebView2 { DefaultBackgroundColor = dark ? Windows.UI.Color.FromArgb(255, 24, 24, 27) : Colors.White };
        var root = new Grid { Background = bar };
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.Children.Add(head);
        Grid.SetRow(web, 1);
        root.Children.Add(web);

        var window = new Window { Title = name + " · Mail42", Content = root };
        Open.Add(window);
        window.Closed += (_, _) => Open.Remove(window);
        try
        {
            window.AppWindow.Resize(new SizeInt32(1100, 1000));
            if (window.AppWindow.TitleBar is { } t)
            {
                t.BackgroundColor = Windows.UI.Color.FromArgb(255, 11, 11, 13);
                t.ForegroundColor = Colors.White;
                t.ButtonBackgroundColor = Windows.UI.Color.FromArgb(255, 11, 11, 13);
                t.ButtonForegroundColor = Colors.White;
            }
        }
        catch (Exception ex)
        {
            Log.Write("Office-Fenster: " + ex.Message);
        }

        close.Click += (_, _) => window.Close();
        openWith.Click += async (_, _) =>
        {
            try
            {
                var file = await Windows.Storage.StorageFile.GetFileFromPathAsync(path);
                var options = new Windows.System.LauncherOptions { DisplayApplicationPicker = true };
                WinRT.Interop.InitializeWithWindow.Initialize(options, WinRT.Interop.WindowNative.GetWindowHandle(window));
                if (!await Windows.System.Launcher.LaunchFileAsync(file, options) && !Shell.Open(path)) Shell.Reveal(path);
            }
            catch (Exception ex)
            {
                Log.Write("Öffnen mit: " + ex.Message);
                if (!Shell.Open(path)) Shell.Reveal(path);
            }
        };
        save.IsEnabled = id >= 0;
        save.Click += async (_, _) =>
            await AttachmentActions.SaveAsync(root.XamlRoot, dark ? ElementTheme.Dark : ElementTheme.Light, id, index, name, text => status.Text = text);
        window.Activate();

        await web.EnsureCoreWebView2Async();
        var s = web.CoreWebView2.Settings;
        s.IsScriptEnabled = false;
        s.AreDevToolsEnabled = false;
        s.IsStatusBarEnabled = false;
        s.IsWebMessageEnabled = false;
        s.AreDefaultScriptDialogsEnabled = false;
        s.AreDefaultContextMenusEnabled = true;
        var allowed = new Uri(page);
        // Kein Netz: Anfragen nach außen bekommen eine leere Antwort. Links gehen auf Wunsch in den Standardbrowser.
        web.CoreWebView2.AddWebResourceRequestedFilter("http*", CoreWebView2WebResourceContext.All);
        web.CoreWebView2.WebResourceRequested += (_, args) =>
            args.Response = web.CoreWebView2.Environment.CreateWebResourceResponse(null, 403, "Blocked", "");
        web.CoreWebView2.NavigationStarting += (_, args) =>
        {
            if (Uri.TryCreate(args.Uri, UriKind.Absolute, out var target) && target.IsFile && string.Equals(target.LocalPath, allowed.LocalPath, StringComparison.OrdinalIgnoreCase)) return;
            args.Cancel = true;
            if (args.IsUserInitiated && (args.Uri.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || args.Uri.StartsWith("https://", StringComparison.OrdinalIgnoreCase))) Shell.Open(args.Uri);
        };
        web.CoreWebView2.NewWindowRequested += (_, args) =>
        {
            args.Handled = true;
            if (args.Uri.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || args.Uri.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) Shell.Open(args.Uri);
        };
        web.CoreWebView2.NavigationCompleted += (_, args) =>
        {
            if (!args.IsSuccess) Log.Write($"Office-Ansicht: Seite lädt nicht ({args.WebErrorStatus})");
        };
        web.CoreWebView2.Navigate(allowed.AbsoluteUri);
    }
}
