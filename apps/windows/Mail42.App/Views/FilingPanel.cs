using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Einstellungen „Anhänge ablegen“ (Kai 13.12.2026; Windows 29.12.2026, wie Android FilingScreen): ein Schalter, das
/// Ziel und nur wenn nötig eine Frage. Ziele: Google Drive, ein Ordner auf dem PC, Nextcloud oder Strato HiDrive.
/// Darunter neue Ordner zum Bestätigen, „Alte Anhänge ablegen“ und was zuletzt abgelegt wurde.
/// </summary>
public sealed class FilingPanel : StackPanel
{
    /// <summary>Hellblau für Schalter und Links, Orange nur für „Achtung“ (Kais Farbregeln).</summary>
    public const string Blue = "#58B4FF";
    private const string Attention = "#FF7A1A";

    private FilingOverview? _over;
    private long _openItem;

    // „Alte Anhänge ablegen“
    private int _range = 365;
    private FilingScan? _scan;
    private FilingPlan? _plan;
    private bool _scanning;

    public FilingPanel()
    {
        Spacing = 10;
        Loaded += (_, _) =>
        {
            FilingService.Changed += Reload;
            Reload();
        };
        Unloaded += (_, _) => FilingService.Changed -= Reload;
    }

    private ThemeColors C => ThemeService.For(ActualTheme).colors;

    private async void Reload()
    {
        try
        {
            _over = await AppCore.Run(e => e.FilingOverview());
            Build();
        }
        catch (Exception ex)
        {
            Log.Write("Ablage laden: " + ex.Message);
        }
    }

    private void Build()
    {
        Children.Clear();
        if (_over is not { } o) return;
        var s = o.setup;
        Children.Add(Text("Mail42 legt Anhänge von selbst in passende Ordner, zum Beispiel Rechnungen je Projekt. Gefragt wird nur bei einem ganz neuen Ordner. Der Anhang bleibt immer auch in der Mail.",
            13, C.textSecondary));

        var toggle = new ToggleSwitch { IsOn = s.enabled, OnContent = string.Empty, OffContent = string.Empty, MinWidth = 0, Margin = new Thickness(0, 0, -8, 0) };
        AutomationProperties.SetAutomationId(toggle, "FilingEnabled");
        AutomationProperties.SetName(toggle, "Automatisch ablegen");
        toggle.Toggled += async (_, _) =>
        {
            if (toggle.IsOn == s.enabled) return;
            if (toggle.IsOn && !HasTarget(s))
            {
                toggle.IsOn = false;
                await AskWhereAsync(s);
                return;
            }
            await ChangeAsync(enabled: toggle.IsOn);
        };
        Children.Add(Card(Line("Automatisch ablegen",
            s.enabled ? (s.aiReady ? "Die KI ordnet ein" : "Ordnet nach Stichwörtern ein, mit KI genauer") : "Aus", toggle)));

        if (o.problem.Length > 0 && s.enabled)
        {
            var row = new Grid { ColumnSpacing = 8 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var problem = Text(o.problem, 13, Attention);
            AutomationProperties.SetAutomationId(problem, "FilingProblem");
            row.Children.Add(problem);
            if (o.problem.Contains("verbinden") && !FilingService.DriveWaiting)
            {
                var again = Small("Neu verbinden", "FilingReconnect", async () =>
                {
                    if (o.problem.Contains("Cloud")) await DavAsync(s);
                    else await FilingService.ConnectDriveAsync();
                });
                Grid.SetColumn(again, 1);
                row.Children.Add(again);
            }
            Children.Add(row);
        }

        Children.Add(Caps("Wohin"));
        var where = new StackPanel();
        // Google Drive
        FrameworkElement driveTrailing;
        if (s.driveConnected) driveTrailing = Switch(s.driveOn, "FilingDriveOn", "Google Drive", on => ChangeAsync(drive: on));
        else if (FilingService.DriveWaiting) driveTrailing = Small("Abbrechen", "FilingDriveCancel", () => { FilingService.CancelDrive(); return Task.CompletedTask; });
        else driveTrailing = Small("Verbinden", "FilingDriveConnect", () => FilingService.ConnectDriveAsync());
        where.Children.Add(Line("Google Drive",
            FilingService.DriveWaiting ? "Warte auf die Anmeldung im Browser …"
            : s.driveConnected ? "Ordner „Mail42“" + (s.driveEmail.Length > 0 ? " · " + s.driveEmail : string.Empty)
            : "Noch nicht verbunden", driveTrailing));
        if (s.driveConnected)
            where.Children.Add(SubAction("Trennen", "FilingDriveDisconnect", async () =>
            {
                await AppCore.Run(e => e.FilingDriveDisconnect());
                FilingService.NoteChanged();
            }));
        where.Children.Add(Divider());
        // Ordner auf dem PC
        var hasFolder = s.localPath.Length > 0;
        where.Children.Add(Line("Ordner auf dem PC", hasFolder ? s.localPath : "Zum Beispiel Dokumente › Mail42. OneDrive, Dropbox und iCloud über deren Ordner.",
            hasFolder ? Switch(s.localOn, "FilingLocalOn", "Ordner auf dem PC", on => ChangeAsync(local: on))
                      : Small("Ordner wählen", "FilingLocalPick", () => PickFolderAsync(s, enable: false))));
        if (hasFolder) where.Children.Add(SubAction("Anderen Ordner wählen", "FilingLocalOther", () => PickFolderAsync(s, enable: false)));
        where.Children.Add(Divider());
        // Nextcloud / HiDrive
        where.Children.Add(Line("Nextcloud · HiDrive", s.davConnected ? "Ordner „Mail42“ · " + Host(s.davUrl) : "Eigene Cloud über WebDAV",
            s.davConnected ? Switch(s.davOn, "FilingDavOn", "Nextcloud · HiDrive", async on =>
                {
                    await AppCore.Run(e => e.SetFilingDav(on));
                    FilingService.NoteChanged();
                })
                : Small("Verbinden", "FilingDavConnect", () => DavAsync(s))));
        if (s.davConnected)
            where.Children.Add(SubAction("Trennen", "FilingDavDisconnect", async () =>
            {
                await AppCore.Run(e => e.FilingDavDisconnect());
                FilingService.NoteChanged();
            }));
        Children.Add(Card(where));

        // Die einzige Frage: ein ganz neuer Hauptordner.
        foreach (var w in o.waiting)
        {
            var box = new StackPanel { Spacing = 4, Padding = new Thickness(16, 14, 16, 14) };
            box.Children.Add(Text($"Neuer Ordner „{w.category}“?", 15, C.textPrimary, bold: true));
            box.Children.Add(Text((w.count == 1 ? "1 Datei wartet" : $"{w.count} Dateien warten") + ", z. B. " + string.Join(", ", w.examples), 12.5, C.textSecondary));
            var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(0, 6, 0, 0) };
            var category = w.category;
            buttons.Children.Add(Pill("Anlegen", "FilingAccept_" + category, true, () => AnswerAsync(category, true)));
            buttons.Children.Add(Pill("Nein, Sonstiges", "FilingDecline_" + category, false, () => AnswerAsync(category, false)));
            box.Children.Add(buttons);
            Children.Add(Card(box));
        }

        Children.Add(Caps("Alte Anhänge ablegen"));
        Children.Add(Card(OldAttachments()));

        if (o.recent.Count > 0)
        {
            Children.Add(Caps("Zuletzt abgelegt" + (o.filed > 0 ? " · " + o.filed : string.Empty)));
            var list = new StackPanel();
            for (var i = 0; i < o.recent.Count; i++)
            {
                if (i > 0) list.Children.Add(Divider());
                list.Children.Add(FiledRow(o.recent[i]));
            }
            Children.Add(Card(list));
        }
        if (o.queued > 0) Children.Add(Text($"{o.queued} warten auf das Hochladen, z. B. bis wieder Netz da ist.", 12.5, C.textTertiary));
        if (s.categories.Count > 0) Children.Add(Text("Ordner: " + string.Join(" · ", s.categories), 12.5, C.textTertiary));
    }

    private static bool HasTarget(FilingSetup s) =>
        (s.driveConnected && s.driveOn) || (s.localPath.Length > 0 && s.localOn) || (s.davConnected && s.davOn);

    private async Task ChangeAsync(bool? enabled = null, bool? drive = null, bool? local = null, string? path = null)
    {
        if (_over is not { } o) return;
        var s = o.setup;
        try
        {
            await AppCore.Run(e => e.SetFiling(enabled ?? s.enabled, drive ?? s.driveOn, local ?? s.localOn, path ?? s.localPath));
        }
        catch (Exception ex)
        {
            App.Window?.ShowMessage(ex.Message);
        }
        FilingService.NoteChanged();
    }

    private async Task AnswerAsync(string category, bool accept)
    {
        try
        {
            await AppCore.Run(e => e.FilingAnswer(category, accept));
        }
        catch (Exception ex)
        {
            App.Window?.ShowMessage(ex.Message);
        }
        FilingService.NoteChanged();
    }

    /// <summary>Ordner auf dem PC wählen. In den Klicktests wählt niemand: dann ein Ordner im Datenverzeichnis.</summary>
    private async Task PickFolderAsync(FilingSetup s, bool enable)
    {
        string? folder;
        if (LaunchOptions.Current.TestHooks)
        {
            folder = System.IO.Path.Combine(AppCore.DataDir, "ablage-beispiel");
        }
        else
        {
            var picker = new Windows.Storage.Pickers.FolderPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary };
            picker.FileTypeFilter.Add("*");
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(App.Window));
            var picked = await picker.PickSingleFolderAsync();
            folder = picked?.Path;
        }
        if (string.IsNullOrEmpty(folder)) return;
        System.IO.Directory.CreateDirectory(folder);
        await ChangeAsync(enabled: enable ? true : null, local: true, path: folder);
    }

    /// <summary>Kai 28.12.2026: Beim Einschalten ohne Ziel fragen „Wo sollen Anhänge hin?“ – drei Wege, ohne Fachwörter.</summary>
    private async Task AskWhereAsync(FilingSetup s)
    {
        string? choice = null;
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = "Wo sollen Anhänge hin?",
            CloseButtonText = "Abbrechen",
        };
        var panel = new StackPanel { Spacing = 8, Width = 380 };
        void Choice(string key, string title, string line)
        {
            var content = new StackPanel { Spacing = 2 };
            content.Children.Add(new TextBlock { Text = title, FontSize = 15, FontWeight = FontWeights.Medium });
            content.Children.Add(new TextBlock { Text = line, FontSize = 12.5, Foreground = Ui.Brush(C.textTertiary) });
            var button = new Button
            {
                Content = content,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left,
                Padding = new Thickness(14, 10, 14, 11),
                CornerRadius = new CornerRadius(12),
            };
            AutomationProperties.SetAutomationId(button, "FilingWhere_" + key);
            AutomationProperties.SetName(button, title);
            button.Click += (_, _) =>
            {
                choice = key;
                dialog.Hide();
            };
            panel.Children.Add(button);
        }
        Choice("drive", "Google Drive", "Anmelden mit Google");
        Choice("folder", "Ordner auf dem PC", "Zum Beispiel Dokumente › Mail42");
        Choice("cloud", "Nextcloud oder Strato HiDrive", "Nur Adresse, Benutzer und Passwort");
        dialog.Content = panel;
        await dialog.ShowAsync();
        switch (choice)
        {
            case "drive":
                await ChangeAsync(enabled: true, drive: true);
                if (!s.driveConnected) await FilingService.ConnectDriveAsync();
                break;
            case "folder":
                await PickFolderAsync(s, enable: true);
                break;
            case "cloud":
                await DavAsync(s);
                break;
        }
    }

    /// <summary>Eigene Cloud verbinden: Adresse, Benutzer, (App-)Passwort. Mail42 prüft und legt den Ordner „Mail42“ an.</summary>
    private async Task DavAsync(FilingSetup s)
    {
        var url = new TextBox { Header = "Adresse", PlaceholderText = "cloud.firma.de oder hidrive.strato.com" };
        AutomationProperties.SetAutomationId(url, "DavUrl");
        var user = new TextBox { Header = "Benutzer" };
        AutomationProperties.SetAutomationId(user, "DavUser");
        var pass = new PasswordBox { Header = "Passwort" };
        AutomationProperties.SetAutomationId(pass, "DavPassword");
        var error = new TextBlock { Foreground = Ui.Brush(Attention), FontSize = 13, TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        AutomationProperties.SetAutomationId(error, "DavError");
        var panel = new StackPanel { Spacing = 10, Width = 400 };
        panel.Children.Add(new TextBlock
        {
            Text = "Bei Nextcloud reicht die Adresse, z. B. cloud.firma.de. Bei HiDrive: hidrive.strato.com. Am besten ein App-Passwort nehmen.",
            FontSize = 13,
            TextWrapping = TextWrapping.Wrap,
            Foreground = Ui.Brush(C.textSecondary),
        });
        panel.Children.Add(url);
        panel.Children.Add(user);
        panel.Children.Add(pass);
        panel.Children.Add(error);
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = "Nextcloud · HiDrive",
            Content = panel,
            PrimaryButtonText = "Verbinden",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
        };
        var connected = false;
        dialog.PrimaryButtonClick += async (_, args) =>
        {
            args.Cancel = true;
            if (url.Text.Trim().Length == 0 || user.Text.Trim().Length == 0 || pass.Password.Length == 0)
            {
                error.Text = "Bitte Adresse, Benutzer und Passwort eintragen.";
                error.Visibility = Visibility.Visible;
                return;
            }
            var deferral = args.GetDeferral();
            dialog.PrimaryButtonText = "Prüfe …";
            dialog.IsPrimaryButtonEnabled = false;
            string a = url.Text.Trim(), b = user.Text.Trim(), c = pass.Password;
            try
            {
                var setup = await AppCore.Run(e => e.FilingDavConnect(a, b, c));
                if (!setup.enabled) await AppCore.Run(e => e.SetFiling(true, setup.driveOn, setup.localOn, setup.localPath));
                connected = true;
                args.Cancel = false;
            }
            catch (Exception ex)
            {
                error.Text = ex.Message;
                error.Visibility = Visibility.Visible;
            }
            finally
            {
                dialog.PrimaryButtonText = "Verbinden";
                dialog.IsPrimaryButtonEnabled = true;
                deferral.Complete();
            }
        };
        await dialog.ShowAsync();
        if (connected)
        {
            App.Window?.ShowMessage("Cloud verbunden. Anhänge kommen in den Ordner „Mail42“.");
            FilingService.NoteChanged();
        }
    }

    private FrameworkElement OldAttachments()
    {
        var box = new StackPanel { Spacing = 8, Padding = new Thickness(16, 14, 16, 14) };
        if (_scanning)
        {
            var s = _scan;
            box.Children.Add(Text(s == null || s.total == 0 ? "Sieht nach …" : $"Sieht nach … {s.done} von {s.total} Mails", 13.5, C.textSecondary));
            return box;
        }
        if (_plan is { } plan)
        {
            if (plan.files == 0)
            {
                box.Children.Add(Text(plan.duplicates > 0 ? "Alles schon abgelegt." : "Keine weiteren Anhänge gefunden.", 13.5, C.textSecondary));
                box.Children.Add(Pill("OK", "FilingScanOk", false, CancelScanAsync));
                return box;
            }
            var summary = Text($"{plan.files} Dateien in {plan.groups.Count} Ordner", 15, C.textPrimary, bold: true);
            AutomationProperties.SetAutomationId(summary, "FilingPlanSummary");
            box.Children.Add(summary);
            if (plan.duplicates > 0) box.Children.Add(Text($"{plan.duplicates} doppelte bleiben weg", 12.5, C.textTertiary));
            foreach (var g in plan.groups.Take(12))
            {
                var row = new Grid { ColumnSpacing = 8 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.Children.Add(new FontIcon { Glyph = "\uE8B7", FontSize = 14, Foreground = Ui.Brush(C.textTertiary) });
                var name = Text(g.folder.Replace("/", " › "), 13.5, C.textPrimary);
                name.TextWrapping = TextWrapping.NoWrap;
                name.TextTrimming = TextTrimming.CharacterEllipsis;
                Grid.SetColumn(name, 1);
                row.Children.Add(name);
                if (g.newCategory)
                {
                    var fresh = Text("neu", 11.5, Blue);
                    Grid.SetColumn(fresh, 2);
                    row.Children.Add(fresh);
                }
                var count = Text(g.count.ToString(), 13, C.textSecondary);
                Grid.SetColumn(count, 3);
                row.Children.Add(count);
                box.Children.Add(row);
            }
            if (plan.groups.Count > 12) box.Children.Add(Text($"und {plan.groups.Count - 12} weitere", 12.5, C.textTertiary));
            var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(0, 4, 0, 0) };
            buttons.Children.Add(Pill("Ablegen", "FilingScanApply", true, async () =>
            {
                try
                {
                    await AppCore.Run(e => e.FilingScanApply());
                    App.Window?.ShowMessage("Wird abgelegt. Das läuft im Hintergrund weiter.");
                }
                catch (Exception ex)
                {
                    App.Window?.ShowMessage(ex.Message);
                }
                _plan = null;
                FilingService.NoteChanged();
                _ = FilingService.RunAsync();
            }));
            buttons.Children.Add(Pill("Verwerfen", "FilingScanDiscard", false, CancelScanAsync));
            box.Children.Add(buttons);
            return box;
        }
        box.Children.Add(Text("Mail42 sieht das Postfach durch und zeigt vorher, was wohin kommt.", 13, C.textSecondary));
        var ranges = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        foreach (var (days, label) in new[] { (30, "1 Monat"), (365, "1 Jahr"), (0, "Alles") })
        {
            var on = _range == days;
            var chip = new Button
            {
                Content = label,
                FontSize = 13,
                FontWeight = on ? FontWeights.SemiBold : FontWeights.Normal,
                Padding = new Thickness(12, 5, 12, 6),
                CornerRadius = new CornerRadius(14),
                BorderThickness = new Thickness(0),
                Background = on ? Ui.Brush(C.surface) : new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                Foreground = Ui.Brush(on ? C.textPrimary : C.textSecondary),
            };
            AutomationProperties.SetAutomationId(chip, "FilingRange" + days);
            var d = days;
            chip.Click += (_, _) =>
            {
                _range = d;
                Build();
            };
            ranges.Children.Add(chip);
        }
        box.Children.Add(ranges);
        box.Children.Add(Pill("Durchsehen", "FilingScanStart", false, ScanAsync));
        return box;
    }

    private async Task ScanAsync()
    {
        _scanning = true;
        _plan = null;
        _scan = null;
        Build();
        try
        {
            var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            var from = _range == 0 ? 0 : now - _range * 86_400L;
            _scan = await AppCore.Run(e => e.FilingScanStart(from, now + 60));
            while (_scan is { finished: false })
            {
                _scan = await AppCore.Run(e => e.FilingScanStep(10));
                Build();
                await Task.Delay(30);
            }
            _plan = await AppCore.Run(e => e.FilingScanPlan());
        }
        catch (Exception ex)
        {
            App.Window?.ShowMessage(ex.Message);
        }
        _scanning = false;
        Build();
    }

    private async Task CancelScanAsync()
    {
        _plan = null;
        try
        {
            await AppCore.Run(e => e.FilingScanCancel());
        }
        catch (Exception ex)
        {
            Log.Write("Durchsehen abbrechen: " + ex.Message);
        }
        Build();
    }

    private FrameworkElement FiledRow(FiledItem item)
    {
        var box = new StackPanel { Spacing = 4, Padding = new Thickness(16, 10, 16, 10), Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        var head = new Grid { ColumnSpacing = 10 };
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.Children.Add(new FontIcon { Glyph = "\uE753", FontSize = 15, Foreground = Ui.Brush(item.state == "error" ? Attention : Blue), VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 0, 0) });
        var texts = new StackPanel();
        var name = Text(item.name, 13.5, C.textPrimary);
        name.TextWrapping = TextWrapping.NoWrap;
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        texts.Children.Add(name);
        texts.Children.Add(Text(item.state == "error" ? "Ging nicht, wird nicht mehr versucht" : item.place, 12, C.textTertiary));
        Grid.SetColumn(texts, 1);
        head.Children.Add(texts);
        var date = Text(item.dateLabel, 12, C.textTertiary);
        Grid.SetColumn(date, 2);
        head.Children.Add(date);
        var toggle = new Button
        {
            Content = head,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Padding = new Thickness(0),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
        };
        AutomationProperties.SetAutomationId(toggle, "Filed" + item.id);
        AutomationProperties.SetName(toggle, item.name + ", " + item.place);
        toggle.Click += (_, _) =>
        {
            _openItem = _openItem == item.id ? 0 : item.id;
            Build();
        };
        box.Children.Add(toggle);
        if (_openItem == item.id)
        {
            box.Children.Add(new TextBlock { Text = item.reason, FontSize = 12, Foreground = Ui.Brush(C.textTertiary), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(25, 0, 0, 0) });
            var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2, Margin = new Thickness(17, 0, 0, 0) };
            var target = item.driveLink.Length > 0 ? item.driveLink : item.localPath;
            if (target.Length > 0) actions.Children.Add(Small("Öffnen", "FiledOpen" + item.id, () => { Shell.Open(target); return Task.CompletedTask; }));
            actions.Children.Add(Small("Verschieben", "FiledMove" + item.id, () => MoveAsync(XamlRoot, ActualTheme, item)));
            actions.Children.Add(Small("Rückgängig", "FiledUndo" + item.id, () => UndoAsync(item), C.textSecondary));
            box.Children.Add(actions);
        }
        return box;
    }

    /// <summary>Ablage zurücknehmen. Der Anhang bleibt in der Mail.</summary>
    public static async Task UndoAsync(FiledItem item)
    {
        try
        {
            await AppCore.Run(e => e.FilingUndo(item.id));
            App.Window?.ShowMessage("Ablage zurückgenommen. Der Anhang bleibt in der Mail.");
        }
        catch (Exception ex)
        {
            App.Window?.ShowMessage(ex.Message);
        }
        FilingService.NoteChanged();
    }

    /// <summary>Ordner wählen: vorhandene oder einen neuen eintippen („Auto/Werkstatt“). Mail42 merkt sich das.</summary>
    public static async Task MoveAsync(XamlRoot root, ElementTheme theme, FiledItem item)
    {
        List<string> folders;
        try
        {
            folders = await AppCore.Run(e => e.FilingFolders());
        }
        catch (Exception ex)
        {
            App.Window?.ShowMessage(ex.Message);
            return;
        }
        var colors = ThemeService.For(theme).colors;
        string? picked = null;
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = $"„{item.name}“ ablegen in",
            CloseButtonText = "Abbrechen",
        };
        var list = new StackPanel { Spacing = 2 };
        foreach (var f in folders)
        {
            var here = f == item.folder;
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
            row.Children.Add(new FontIcon { Glyph = "\uE8B7", FontSize = 15, Foreground = Ui.Brush(here ? Blue : colors.textTertiary) });
            row.Children.Add(new TextBlock { Text = f.Replace("/", " › "), FontSize = 14, Foreground = Ui.Brush(here ? Blue : colors.textPrimary) });
            var button = new Button
            {
                Content = row,
                IsEnabled = !here,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left,
                BorderThickness = new Thickness(0),
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                Padding = new Thickness(4, 7, 4, 7),
            };
            AutomationProperties.SetName(button, f);
            var folder = f;
            button.Click += (_, _) =>
            {
                picked = folder;
                dialog.Hide();
            };
            list.Children.Add(button);
        }
        var typed = new TextBox { PlaceholderText = "Neuer Ordner, z. B. Auto/Werkstatt", MaxLength = 80, Margin = new Thickness(0, 8, 0, 0) };
        AutomationProperties.SetAutomationId(typed, "FilingNewFolder");
        list.Children.Add(typed);
        dialog.Content = new ScrollViewer { Content = list, MaxHeight = 420, Width = 380 };
        dialog.PrimaryButtonText = "Ablegen";
        dialog.IsPrimaryButtonEnabled = false;
        typed.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = typed.Text.Trim().Length > 0;
        dialog.PrimaryButtonClick += (_, _) => picked = typed.Text.Trim();
        await dialog.ShowAsync();
        if (string.IsNullOrEmpty(picked)) return;
        try
        {
            var target = picked;
            var moved = await AppCore.Run(e => e.FilingMove(item.id, target));
            App.Window?.ShowMessage($"Verschoben nach {moved.folder.Replace("/", " › ")}. Mail42 merkt sich das.");
        }
        catch (Exception ex)
        {
            App.Window?.ShowMessage(ex.Message);
        }
        FilingService.NoteChanged();
    }

    // ---------- Bausteine ----------

    private Border Card(UIElement child) => new()
    {
        Child = child,
        CornerRadius = new CornerRadius(12),
        BorderThickness = new Thickness(1),
        BorderBrush = Ui.Brush(C.separator),
        Background = Ui.Brush(C.card),
    };

    private Grid Line(string title, string summary, FrameworkElement trailing)
    {
        var row = new Grid { ColumnSpacing = 12, MinHeight = 52, Padding = new Thickness(16, 8, 16, 8) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var texts = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        texts.Children.Add(new TextBlock { Text = title, FontSize = 14.5, Foreground = Ui.Brush(C.textPrimary) });
        if (summary.Length > 0) texts.Children.Add(new TextBlock { Text = summary, FontSize = 12.5, Foreground = Ui.Brush(C.textTertiary), TextWrapping = TextWrapping.Wrap });
        row.Children.Add(texts);
        trailing.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(trailing, 1);
        row.Children.Add(trailing);
        return row;
    }

    private Border Divider() => new() { Height = 1, Margin = new Thickness(16, 0, 0, 0), Background = Ui.Brush(C.separator) };

    private FrameworkElement SubAction(string text, string id, Func<Task> click)
    {
        var button = Small(text, id, click, C.textTertiary);
        button.HorizontalAlignment = HorizontalAlignment.Right;
        button.Margin = new Thickness(0, -6, 8, 2);
        return button;
    }

    private ToggleSwitch Switch(bool on, string id, string name, Func<bool, Task> changed)
    {
        var toggle = new ToggleSwitch { IsOn = on, OnContent = string.Empty, OffContent = string.Empty, MinWidth = 0, Margin = new Thickness(0, 0, -8, 0) };
        AutomationProperties.SetAutomationId(toggle, id);
        AutomationProperties.SetName(toggle, name);
        toggle.Toggled += async (_, _) =>
        {
            if (toggle.IsOn != on) await changed(toggle.IsOn);
        };
        return toggle;
    }

    private Button Small(string text, string id, Func<Task> click, string? color = null)
    {
        var button = new Button
        {
            Content = text,
            FontSize = 13,
            FontWeight = FontWeights.Medium,
            Foreground = Ui.Brush(color ?? Blue),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            BorderThickness = new Thickness(0),
            Padding = new Thickness(8, 6, 8, 6),
            CornerRadius = new CornerRadius(8),
        };
        AutomationProperties.SetAutomationId(button, id);
        button.Click += async (_, _) => await click();
        return button;
    }

    private Button Pill(string text, string id, bool filled, Func<Task> click)
    {
        var button = new Button
        {
            Content = text,
            FontSize = 13,
            Padding = new Thickness(14, 6, 14, 7),
            CornerRadius = new CornerRadius(15),
            BorderThickness = new Thickness(filled ? 0 : 1),
            BorderBrush = Ui.Brush(C.separator),
            Background = filled ? Ui.Brush(Blue) : new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            Foreground = filled ? Ui.Brush("#0B1E4A") : Ui.Brush(C.textPrimary),
        };
        AutomationProperties.SetAutomationId(button, id);
        button.Click += async (_, _) => await click();
        return button;
    }

    private TextBlock Caps(string text) => new()
    {
        Text = text.ToUpperInvariant(),
        FontSize = 11.5,
        CharacterSpacing = 80,
        FontWeight = FontWeights.SemiBold,
        Foreground = Ui.Brush(C.textTertiary),
        Margin = new Thickness(4, 8, 0, 0),
    };

    private static TextBlock Text(string text, double size, string color, bool bold = false) => new()
    {
        Text = text,
        FontSize = size,
        Foreground = Ui.Brush(color),
        FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        TextWrapping = TextWrapping.Wrap,
    };

    private static string Host(string url) => Uri.TryCreate(url, UriKind.Absolute, out var u) ? u.Host : url;
}
