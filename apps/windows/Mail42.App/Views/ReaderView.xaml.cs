using Mail42.Core;
using Mail42.Services;
using Mail42.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace Mail42.Views;

/// <summary>Lesebereich. Die Mail selbst zeigt ein eingebetteter Browser ohne Skripte und ohne Internetbilder.</summary>
public sealed partial class ReaderView : UserControl
{
    private MessageItem? _item;
    private MessageDetail? _detail;
    private bool _webReady;
    private int _version;
    private long _shownId;

    /// <summary>
    /// Ein Knopf der Werkzeugleiste wurde gedrückt: reply, reply-all, forward, archive, delete, move, toggle-read, toggle-flag.
    /// Was damit geschieht, entscheidet die Liste (sie kennt die Auswahl).
    /// </summary>
    public event Action<string, FrameworkElement>? ActionRequested;

    public ReaderView()
    {
        InitializeComponent();
        ReplyButtons.RegisterPropertyChangedCallback(VisibilityProperty, (_, _) => UpdateToolbarLabels());
        PrintButton.RegisterPropertyChangedCallback(VisibilityProperty, (_, _) => UpdateToolbarLabels());
    }

    private void Toolbar_SizeChanged(object sender, SizeChangedEventArgs e) => UpdateToolbarLabels();

    /// <summary>
    /// Passt die Leiste mit ihren Beschriftungen nicht in die Breite (kleines Fenster, breite Liste),
    /// zeigen die Knöpfe nur ihr Symbol. Was sie tun, steht weiter im Hinweis beim Überfahren.
    /// </summary>
    private void UpdateToolbarLabels()
    {
        try
        {
            if (Toolbar.Visibility != Visibility.Visible || Toolbar.ActualWidth <= 0) return;
            var labels = new List<TextBlock>();
            void Collect(Panel panel)
            {
                foreach (var child in panel.Children)
                {
                    if (child is Panel inner) Collect(inner);
                    else if (child is Button { Content: Panel content })
                    {
                        labels.AddRange(content.Children.OfType<TextBlock>());
                    }
                }
            }
            Collect(ToolbarPanel);
            foreach (var label in labels) label.Visibility = Visibility.Visible;
            ToolbarPanel.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
            var compact = ToolbarPanel.DesiredSize.Width > Toolbar.ActualWidth;
            foreach (var label in labels) label.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
            ToolbarPanel.InvalidateMeasure();
        }
        catch (Exception ex)
        {
            Log.Write("Leiste über der Mail: " + ex.Message);
        }
    }

    private async Task EnsureWebAsync()
    {
        if (_webReady) return;
        await Web.EnsureCoreWebView2Async();
        var s = Web.CoreWebView2.Settings;
        s.IsScriptEnabled = false;
        s.AreDefaultScriptDialogsEnabled = false;
        s.IsWebMessageEnabled = false;
        s.AreDevToolsEnabled = false;
        s.IsStatusBarEnabled = false;
        s.AreBrowserAcceleratorKeysEnabled = false;
        s.IsZoomControlEnabled = true;
        Web.CoreWebView2.NavigationStarting += OnNavigationStarting;
        Web.CoreWebView2.NewWindowRequested += OnNewWindowRequested;
        _webReady = true;
    }

    /// <summary>Links öffnen im Standardbrowser, nie im Lesebereich.</summary>
    private void OnNavigationStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs args)
    {
        var uri = args.Uri ?? string.Empty;
        if (uri.StartsWith("data:", StringComparison.OrdinalIgnoreCase) || uri == "about:blank") return;
        args.Cancel = true;
        OpenExternal(uri);
    }

    private void OnNewWindowRequested(CoreWebView2 sender, CoreWebView2NewWindowRequestedEventArgs args)
    {
        args.Handled = true;
        OpenExternal(args.Uri);
    }

    private static void OpenExternal(string uri)
    {
        if (Uri.TryCreate(uri, UriKind.Absolute, out var u) && (u.Scheme is "http" or "https" or "mailto"))
        {
            Shell.Open(u.AbsoluteUri);
        }
    }

    public void Clear()
    {
        _item = null;
        _detail = null;
        _version++; // eine noch ladende Mail soll nicht mehr auftauchen
        Toolbar.Visibility = Visibility.Collapsed;
        Body.Visibility = Visibility.Collapsed;
        MultiState.Visibility = Visibility.Collapsed;
        EmptyState.Visibility = Visibility.Visible;
    }

    /// <summary>Mehrere Mails sind ausgewählt: statt einer Mail die Anzahl zeigen, die Leiste gilt für alle.</summary>
    public void ShowSelection(int count, bool anyUnread, bool allFlagged)
    {
        _item = null;
        _detail = null;
        _version++;
        Toolbar.Visibility = Visibility.Visible;
        Body.Visibility = Visibility.Collapsed;
        EmptyState.Visibility = Visibility.Collapsed;
        MultiState.Visibility = Visibility.Visible;
        ReplyButtons.Visibility = Visibility.Collapsed;
        PrintButton.Visibility = Visibility.Collapsed;
        MultiText.Text = $"{count} Mails ausgewählt";
        SetLabels(anyUnread, allFlagged);
    }

    /// <summary>Nachricht, die gerade angezeigt wird (0 = keine).</summary>
    public long CurrentId => _item?.Id ?? 0;

    /// <summary>Dieselbe Nachricht mit frischen Listendaten verknüpfen, ohne sie neu zu laden.</summary>
    public void Rebind(MessageItem item)
    {
        _item = item;
        UpdateState(item);
    }

    public async Task ShowAsync(MessageItem item)
    {
        _item = item;
        await LoadAsync();
    }

    public Task ReloadAsync() => _item == null ? Task.CompletedTask : LoadAsync();

    private async Task LoadAsync(bool withImages = false)
    {
        if (_item == null) return;
        var version = ++_version;
        var id = _item.Id;
        var dark = App.Window?.IsDark ?? false;
        EmptyState.Visibility = Visibility.Collapsed;
        MultiState.Visibility = Visibility.Collapsed;
        Toolbar.Visibility = Visibility.Visible;
        ReplyButtons.Visibility = Visibility.Visible;
        PrintButton.Visibility = Visibility.Visible;
        Body.Visibility = Visibility.Visible;
        ErrorText.Visibility = Visibility.Collapsed;
        try
        {
            var detail = await AppCore.Run(e => withImages ? e.MessageWithImages(id, dark) : e.Message(id, dark));
            if (version != _version) return;
            _detail = detail;
            Subject.Text = detail.subject;
            Sender.Text = detail.sender;
            SenderEmail.Text = detail.sender == detail.senderEmail ? string.Empty : $"<{detail.senderEmail}>";
            Avatar.Fill = Ui.Brush(detail.avatarColor);
            AvatarText.Text = detail.initials;
            var to = detail.to.Count > 0 ? "An: " + string.Join(", ", detail.to) : string.Empty;
            var cc = detail.cc.Count > 0 ? "   Kopie: " + string.Join(", ", detail.cc) : string.Empty;
            Recipients.Text = to + cc + (to.Length + cc.Length > 0 ? " · " : string.Empty) + detail.dateLong;
            BuildAttachments(detail);
            ShowNotices(detail);
            UpdateState(_item);

            await EnsureWebAsync();
            if (version != _version) return;
            var theme = ThemeService.For(dark ? ElementTheme.Dark : ElementTheme.Light);
            Web.DefaultBackgroundColor = Ui.ParseColor(theme.colors.background);
            Web.Visibility = Visibility.Visible;
            Web.NavigateToString(detail.htmlDocument);
            if (_shownId != detail.id) Ui.FadeIn(Body, 140);
            _shownId = detail.id;
        }
        catch (Exception ex)
        {
            if (version != _version) return;
            Log.Write("Nachricht: " + ex);
            Web.Visibility = Visibility.Collapsed;
            ErrorText.Text = "Diese Nachricht konnte nicht geladen werden: " + ex.Message;
            ErrorText.Visibility = Visibility.Visible;
        }
    }

    public void UpdateState(MessageItem item)
    {
        if (_item?.Id != item.Id) return;
        SetLabels(item.Unread, item.Flagged);
    }

    private void SetLabels(bool unread, bool flagged)
    {
        UnreadIcon.Glyph = unread ? "\uE8C3" : "\uE715";
        UnreadLabel.Text = unread ? "Gelesen" : "Ungelesen";
        FlagLabel.Text = flagged ? "Markiert" : "Markieren";
        ToolTipService.SetToolTip(UnreadButton, unread ? "Als gelesen markieren (Strg+U)" : "Als ungelesen markieren (Strg+U)");
        var colors = ThemeService.For(App.Window?.IsDark == true ? ElementTheme.Dark : ElementTheme.Light).colors;
        FlagIcon.Foreground = Ui.Brush(flagged ? colors.flag : colors.textSecondary);
        ToolTipService.SetToolTip(FlagButton, flagged ? "Markierung entfernen (Strg+Umschalt+G)" : "Markieren (Strg+Umschalt+G)");
    }

    private void Action_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string action } button) ActionRequested?.Invoke(action, button);
    }

    // ---------- Warnungen und Bilder aus dem Internet ----------

    private void ShowNotices(MessageDetail detail)
    {
        var colors = ThemeService.For(ActualTheme).colors;
        Warnings.Children.Clear();
        foreach (var warning in detail.warnings)
        {
            var row = new Grid { ColumnSpacing = 10 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.Children.Add(new FontIcon { Glyph = "\uE7BA", FontSize = 15, Foreground = Ui.Brush(colors.danger), VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 0, 0) });
            var text = new TextBlock { Text = warning, FontSize = 13, TextWrapping = TextWrapping.Wrap, Foreground = Ui.Brush(colors.textPrimary) };
            Grid.SetColumn(text, 1);
            row.Children.Add(text);
            Warnings.Children.Add(new Border
            {
                Child = row,
                Padding = new Thickness(12, 9, 12, 10),
                CornerRadius = new CornerRadius(8),
                Background = Ui.Brush(colors.danger, 26),
                BorderBrush = Ui.Brush(colors.danger, 90),
                BorderThickness = new Thickness(1),
            });
        }
        Warnings.Visibility = Ui.Visible(detail.warnings.Count > 0);

        // Bilder: gesperrt (mit Angebot zum Laden) oder geladen, weil dem Absender vertraut wird.
        var blocked = detail.remoteContentBlocked;
        RemoteNote.Visibility = Ui.Visible(blocked || (detail.remoteContentLoaded && detail.senderTrusted));
        RemoteText.Text = blocked
            ? "Bilder aus dem Internet wurden zu deinem Schutz nicht geladen."
            : "Bilder dieses Absenders werden immer geladen.";
        RemoteOnce.Visibility = Ui.Visible(blocked);
        RemoteAlways.Content = blocked ? "Von diesem Absender immer laden" : "Nicht mehr automatisch laden";
    }

    private async void RemoteOnce_Click(object sender, RoutedEventArgs e) => await LoadAsync(withImages: true);

    private async void RemoteAlways_Click(object sender, RoutedEventArgs e)
    {
        if (_detail == null) return;
        try
        {
            var email = _detail.senderEmail;
            var trust = !_detail.senderTrusted;
            await AppCore.Run(en => en.TrustImages(email, trust));
            await LoadAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Bilder freigeben: " + ex);
            Tell(ex.Message);
        }
    }

    private async void Print_Click(object sender, RoutedEventArgs e) => await PrintAsync();

    /// <summary>Die offene Mail drucken: Druckansicht mit Kopf, danach der Druckdialog.</summary>
    public async Task PrintAsync()
    {
        if (_detail == null) return;
        var id = _detail.id;
        var subject = _detail.subject;
        try
        {
            var html = await AppCore.Run(en => en.PrintDocument(id));
            await PrintWindow.ShowAsync(html, subject);
        }
        catch (Exception ex)
        {
            Log.Write("Drucken: " + ex);
            Tell("Die Mail ließ sich nicht drucken: " + ex.Message);
        }
    }

    // ---------- Anhänge ----------

    /// <summary>Dateiarten, die Programme ausführen können. Mail42 öffnet sie nicht direkt.</summary>
    private static readonly HashSet<string> Risky = new(StringComparer.OrdinalIgnoreCase)
    {
        ".exe", ".com", ".scr", ".pif", ".bat", ".cmd", ".ps1", ".vbs", ".vbe", ".js", ".jse", ".wsf", ".wsh", ".hta", ".msi", ".msp",
        ".lnk", ".jar", ".reg", ".cpl", ".dll", ".iso", ".img", ".vhd", ".docm", ".xlsm", ".pptm", ".dotm", ".xlam", ".html", ".htm", ".svg",
    };

    private void BuildAttachments(MessageDetail detail)
    {
        AttachmentList.Children.Clear();
        Attachments.Visibility = Ui.Visible(detail.attachments.Count > 0);
        var colors = ThemeService.For(ActualTheme).colors;
        for (var i = 0; i < detail.attachments.Count; i++)
        {
            var attachment = detail.attachments[i];
            var index = i;
            var pdf = PdfViewer.IsPdf(attachment.name, attachment.mimeType);

            var text = new StackPanel();
            text.Children.Add(new TextBlock { Text = attachment.name, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush(colors.textPrimary), MaxWidth = 260, TextTrimming = TextTrimming.CharacterEllipsis });
            text.Children.Add(new TextBlock { Text = attachment.sizeLabel, FontSize = 12, Foreground = Ui.Brush(colors.textSecondary) });
            var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
            content.Children.Add(new FontIcon { Glyph = pdf ? "\uEA90" : "\uE8A5", FontSize = 20, Foreground = Ui.Brush(colors.textSecondary) });
            content.Children.Add(text);

            var open = new MenuFlyoutItem { Text = pdf ? "In Mail42 ansehen" : "Öffnen", Icon = new FontIcon { Glyph = "\uE8E5" } };
            open.Click += async (_, _) => await OpenAttachmentAsync(index);
            var save = new MenuFlyoutItem { Text = "Speichern unter …", Icon = new FontIcon { Glyph = "\uE74E" } };
            save.Click += async (_, _) => await SaveAttachmentAsync(index);
            var menu = new MenuFlyout();
            menu.Items.Add(open);
            menu.Items.Add(save);

            var button = new SplitButton
            {
                Content = content,
                Flyout = menu,
                Padding = new Thickness(12, 8, 12, 8),
                CornerRadius = new CornerRadius(10),
            };
            ToolTipService.SetToolTip(button, pdf ? "Klick: ansehen. Pfeil: speichern." : "Klick: öffnen. Pfeil: speichern.");
            button.Click += async (_, _) => await OpenAttachmentAsync(index);
            // Für Vorlesehilfen und die automatischen Klicktests.
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(button, "Attachment" + index);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, "Anhang " + attachment.name);
            AttachmentList.Children.Add(button);
        }
    }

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

    private void Tell(string text)
    {
        if (App.Window != null) App.Window.ShowMessage(text);
        else
        {
            ErrorText.Text = text;
            ErrorText.Visibility = Visibility.Visible;
        }
    }

    /// <summary>Anhang öffnen: PDFs im eingebauten Betrachter, alles andere mit dem Programm von Windows.</summary>
    public async Task OpenAttachmentAsync(int index)
    {
        if (_detail == null || index < 0 || index >= _detail.attachments.Count) return;
        var id = _detail.id;
        var info = _detail.attachments[index];
        try
        {
            var name = SafeName(info.name);
            if (Risky.Contains(Path.GetExtension(name)))
            {
                var warn = new ContentDialog
                {
                    XamlRoot = XamlRoot,
                    RequestedTheme = ActualTheme,
                    Title = "Diese Datei öffnet Mail42 nicht direkt",
                    Content = $"„{name}“ kann Programme ausführen oder Inhalte nachladen. Solche Anhänge sind ein häufiger Weg für Schadsoftware. Wenn du dem Absender vertraust, kannst du die Datei speichern und selbst öffnen.",
                    PrimaryButtonText = "Speichern unter …",
                    CloseButtonText = "Abbrechen",
                    DefaultButton = ContentDialogButton.Close,
                };
                if (await warn.ShowAsync() == ContentDialogResult.Primary) await SaveAttachmentAsync(index, confirmed: true);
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

            if (PdfViewer.IsPdf(name, info.mimeType))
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
                Tell($"Für „{name}“ ist in Windows kein Programm eingerichtet. Die Datei liegt jetzt im geöffneten Ordner.");
            }
        }
        catch (Exception ex)
        {
            Log.Write("Anhang öffnen: " + ex);
            Tell("Der Anhang ließ sich nicht öffnen: " + ex.Message);
        }
    }

    /// <summary>Anhang an einem selbst gewählten Ort speichern. Klappt die Auswahl nicht, landet er in „Downloads“.</summary>
    public async Task SaveAttachmentAsync(int index, bool confirmed = false)
    {
        if (_detail == null || index < 0 || index >= _detail.attachments.Count) return;
        var id = _detail.id;
        var name = SafeName(_detail.attachments[index].name);
        try
        {
            if (!confirmed && Risky.Contains(Path.GetExtension(name)))
            {
                var warn = new ContentDialog
                {
                    XamlRoot = XamlRoot,
                    RequestedTheme = ActualTheme,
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
            Tell($"Gespeichert: {path}");
            if (!picked) Shell.Reveal(path);
        }
        catch (Exception ex)
        {
            Log.Write("Anhang speichern: " + ex);
            Tell("Der Anhang ließ sich nicht speichern: " + ex.Message);
        }
    }
}
