using System.Collections.ObjectModel;
using Mail42.Core;
using Mail42.Services;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.Graphics;
using Windows.Storage;
using CoreVirtualKeyStates = Windows.UI.Core.CoreVirtualKeyStates;
using VirtualKey = Windows.System.VirtualKey;

namespace Mail42.Views;

/// <summary>Auswahl im Feld „Von“.</summary>
public sealed record SenderChoice(long Id, string Label);

/// <summary>
/// Fenster zum Schreiben. Was verschickt wird, baut der Kern: Hier tippt man nur den eigenen Text,
/// der bisherige Verlauf wird beim Senden unverändert angehängt.
/// </summary>
public sealed partial class ComposeWindow : Window
{
    private static readonly List<ComposeWindow> Open = new(); // hält die Fenster am Leben

    private Draft _draft;
    private readonly ObservableCollection<DraftAttachment> _attachments = new();
    private string _initial;
    private bool _sending;
    private bool _done;

    /// <summary>Die Mail ist raus (oder im Demo-Postfach abgelegt).</summary>
    public event Action<SendOutcome>? Sent;

    /// <summary>Die Mail liegt im Postausgang (Bedenkzeit nach „Senden“ oder „Später senden“).</summary>
    public event Action<OutboxEntry>? Queued;

    /// <summary>Der Entwurf wurde im Ordner „Entwürfe“ gespeichert.</summary>
    public event Action? DraftSaved;

    public ComposeWindow(Draft draft, List<Account> accounts)
    {
        InitializeComponent();
        _draft = draft;
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(TitleBar);
        Root.RequestedTheme = ThemeService.RequestedTheme;
        Root.ActualThemeChanged += (_, _) => UpdateCaptionButtons();
        Root.Loaded += (_, _) =>
        {
            UpdateCaptionButtons();
            // Beim Antworten gleich losschreiben, sonst zuerst den Empfänger eintragen.
            if (string.IsNullOrWhiteSpace(To.Text)) To.Focus(FocusState.Programmatic);
            else
            {
                Body.Focus(FocusState.Programmatic);
                Body.SelectionStart = 0;
            }
        };
        try
        {
            AppWindow.SetIcon(System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "Mail42.ico"));
        }
        catch (Exception e)
        {
            Log.Write("Symbol: " + e.Message);
        }
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        var width = Math.Min(920, (int)(area.Width * 0.9));
        var height = Math.Min(780, (int)(area.Height * 0.9));
        AppWindow.MoveAndResize(new RectInt32(area.X + (area.Width - width) / 2, area.Y + (area.Height - height) / 2, width, height));

        foreach (var a in accounts)
        {
            From.Items.Add(new SenderChoice(a.id, a.kind == AccountKind.Demo ? a.label : $"{a.label} · {a.email}"));
        }
        From.SelectedItem = From.Items.OfType<SenderChoice>().FirstOrDefault(c => c.Id == draft.accountId) ?? From.Items.FirstOrDefault();
        From.Visibility = Ui.Visible(accounts.Count > 1);

        To.Text = draft.to;
        Cc.Text = draft.cc;
        Bcc.Text = draft.bcc;
        if (draft.cc.Length + draft.bcc.Length > 0) ShowCopyFields();
        Subject.Text = draft.subject;
        Body.Text = draft.body;
        foreach (var a in draft.attachments) _attachments.Add(a);
        Attachments.ItemsSource = _attachments;
        _attachments.CollectionChanged += (_, _) => Attachments.Visibility = Ui.Visible(_attachments.Count > 0);
        Attachments.Visibility = Ui.Visible(_attachments.Count > 0);
        History.Visibility = Ui.VisibleIfText(draft.historyLabel);
        HistoryLabel.Text = draft.historyLabel;
        // Der Verlauf geht vollständig mit; hier nur ruhig angezeigt: ohne lange Links und Leerblöcke, nach sechs Zeilen hinter „···“.
        var quote = TidyQuote(draft.historyText);
        var lines = quote.Split('\n');
        HistoryText.Text = lines.Length <= 6 ? quote : string.Join("\n", lines.Take(6));
        HistoryMore.Visibility = Ui.Visible(lines.Length > 6);
        HistoryMore.Click += (_, _) =>
        {
            HistoryText.Text = quote;
            HistoryMore.Visibility = Visibility.Collapsed;
        };
        UpdateTitle();

        _initial = Fingerprint();
        AppWindow.Closing += OnClosing;
        Closed += (_, _) => Open.Remove(this);
        Open.Add(this);
    }

    private void UpdateTitle()
    {
        var subject = Subject.Text.Trim();
        var title = subject.Length > 0 ? subject : _draft.kind switch
        {
            DraftKind.Forward => "Weiterleiten",
            DraftKind.Reply or DraftKind.ReplyAll => "Antwort",
            _ => "Neue Mail",
        };
        TitleText.Text = title;
        Title = title + " · Mail42";
    }

    private void Subject_TextChanged(object sender, TextChangedEventArgs e) => UpdateTitle();

    private void UpdateCaptionButtons()
    {
        var colors = ThemeService.For(Root.ActualTheme).colors;
        var bar = AppWindow.TitleBar;
        bar.ButtonBackgroundColor = Colors.Transparent;
        bar.ButtonInactiveBackgroundColor = Colors.Transparent;
        bar.ButtonForegroundColor = Ui.ParseColor(colors.textPrimary);
        bar.ButtonHoverForegroundColor = Ui.ParseColor(colors.textPrimary);
        bar.ButtonHoverBackgroundColor = Ui.ParseColor(colors.surface);
        bar.ButtonPressedForegroundColor = Ui.ParseColor(colors.textPrimary);
        bar.ButtonPressedBackgroundColor = Ui.ParseColor(colors.surfaceStrong);
        bar.ButtonInactiveForegroundColor = Ui.ParseColor(colors.textTertiary);
    }

    private void ShowCopyFields()
    {
        CcLabel.Visibility = Cc.Visibility = BccLabel.Visibility = Bcc.Visibility = Visibility.Visible;
        MoreButton.Visibility = Visibility.Collapsed;
    }

    private void More_Click(object sender, RoutedEventArgs e)
    {
        ShowCopyFields();
        Cc.Focus(FocusState.Programmatic);
    }

    // ---------- Empfänger mit Vorschlägen ----------

    private static readonly char[] Separators = { ',', ';' };

    /// <summary>Das, was nach dem letzten Komma oder Semikolon getippt wurde.</summary>
    private static string LastToken(string text)
    {
        var cut = text.LastIndexOfAny(Separators);
        return text[(cut + 1)..].Trim();
    }

    private async void Recipients_TextChanged(AutoSuggestBox sender, AutoSuggestBoxTextChangedEventArgs args)
    {
        if (args.Reason != AutoSuggestionBoxTextChangeReason.UserInput) return;
        var token = LastToken(sender.Text);
        if (token.Length < 2)
        {
            sender.ItemsSource = null;
            return;
        }
        try
        {
            var found = await AppCore.Run(e => e.SuggestContacts(token));
            if (LastToken(sender.Text) == token) sender.ItemsSource = found;
        }
        catch (Exception ex)
        {
            Log.Write("Vorschläge: " + ex.Message);
        }
    }

    private void Recipients_SuggestionChosen(AutoSuggestBox sender, AutoSuggestBoxSuggestionChosenEventArgs args)
    {
        if (args.SelectedItem is not string chosen) return;
        var cut = sender.Text.LastIndexOfAny(Separators);
        var before = cut < 0 ? string.Empty : sender.Text[..(cut + 1)].TrimEnd() + " ";
        sender.Text = before + chosen + "; ";
        sender.ItemsSource = null;
        // Schreibmarke ans Ende, damit man gleich den nächsten Namen tippen kann.
        if (FindChild<TextBox>(sender) is { } box) box.SelectionStart = box.Text.Length;
    }

    private static T? FindChild<T>(DependencyObject parent) where T : DependencyObject
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
        {
            var child = VisualTreeHelper.GetChild(parent, i);
            if (child is T hit) return hit;
            if (FindChild<T>(child) is { } deeper) return deeper;
        }
        return null;
    }

    // ---------- Anhänge ----------

    private async void Attach_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var picker = new Windows.Storage.Pickers.FileOpenPicker();
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(this));
            picker.FileTypeFilter.Add("*");
            var files = await picker.PickMultipleFilesAsync();
            foreach (var file in files) AddFile(file.Path);
        }
        catch (Exception ex)
        {
            Log.Write("Anhang wählen: " + ex);
            ShowError("Die Dateiauswahl ließ sich nicht öffnen. Zieh die Datei stattdessen ins Fenster.");
        }
    }

    private void AddFile(string path)
    {
        try
        {
            if (string.IsNullOrEmpty(path) || _attachments.Any(a => a.path == path)) return;
            var info = new FileInfo(path);
            if (!info.Exists) return;
            _attachments.Add(new DraftAttachment(info.Name, path, -1, SizeLabel(info.Length)));
        }
        catch (Exception ex)
        {
            Log.Write("Anhang: " + ex.Message);
        }
    }

    private static string SizeLabel(long bytes) => bytes switch
    {
        < 1024 => $"{bytes} B",
        < 1024 * 1024 => $"{bytes / 1024} KB",
        _ => $"{bytes / 1024.0 / 1024.0:0.#} MB",
    };

    private void RemoveAttachment_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { DataContext: DraftAttachment attachment }) _attachments.Remove(attachment);
    }

    private void Root_DragOver(object sender, DragEventArgs e)
    {
        if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
        e.AcceptedOperation = DataPackageOperation.Copy;
        e.DragUIOverride.Caption = "Anhängen";
    }

    private async void Root_Drop(object sender, DragEventArgs e)
    {
        try
        {
            if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
            var items = await e.DataView.GetStorageItemsAsync();
            foreach (var file in items.OfType<StorageFile>()) AddFile(file.Path);
        }
        catch (Exception ex)
        {
            Log.Write("Ablegen: " + ex.Message);
        }
    }

    // ---------- Senden und Schließen ----------

    /// <summary>Menü mit allen Textbausteinen, darunter „verwalten“.</summary>
    private async void Snippet_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var snippets = await AppCore.Run(en => en.Snippets());
            var menu = new MenuFlyout();
            for (var i = 0; i < snippets.Count; i++)
            {
                var snippet = snippets[i];
                var item = new MenuFlyoutItem { Text = snippet.title };
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(item, "Snippet" + i);
                item.Click += async (_, _) => await InsertSnippetAsync(snippet.id);
                menu.Items.Add(item);
            }
            if (snippets.Count > 0) menu.Items.Add(new MenuFlyoutSeparator());
            var manage = new MenuFlyoutItem { Text = "Textbausteine bearbeiten …" };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(manage, "SnippetManage");
            manage.Click += async (_, _) =>
            {
                try
                {
                    await SnippetsDialog.ShowAsync(Root.XamlRoot, Root.ActualTheme);
                }
                catch (Exception ex)
                {
                    Log.Write("Textbausteine: " + ex);
                }
            };
            menu.Items.Add(manage);
            menu.ShowAt(SnippetButton, new Microsoft.UI.Xaml.Controls.Primitives.FlyoutShowOptions
            {
                Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedLeft,
            });
        }
        catch (Exception ex)
        {
            Log.Write("Textbausteine: " + ex);
            ShowError(ex.Message);
        }
    }

    /// <summary>Fügt den Baustein an der Schreibmarke ein, mit dem Namen des Empfängers.</summary>
    private async Task InsertSnippetAsync(string id)
    {
        try
        {
            var to = To.Text;
            var text = (await AppCore.Run(en => en.SnippetText(id, to))).Replace("\n", "\r");
            var at = Math.Clamp(Body.SelectionStart, 0, Body.Text.Length);
            var length = Math.Clamp(Body.SelectionLength, 0, Body.Text.Length - at);
            // Steht direkt dahinter schon Text (etwa die Signatur), kommt eine Leerzeile dazwischen.
            var rest = Body.Text[(at + length)..];
            if (rest.Length > 0 && !rest.StartsWith('\r') && !rest.StartsWith('\n')) text += "\r\r";
            else if (rest.Length > 0 && !rest.StartsWith("\r\r")) text += "\r";
            Body.Focus(FocusState.Programmatic);
            Body.Select(at, length);
            Body.SelectedText = text; // wie getippt: Strg+Z nimmt den Baustein wieder heraus
            Body.Select(at + text.Length, 0);
        }
        catch (Exception ex)
        {
            Log.Write("Textbaustein: " + ex);
            ShowError(ex.Message);
        }
    }

    private Draft Collect() => _draft with
    {
        accountId = (From.SelectedItem as SenderChoice)?.Id ?? _draft.accountId,
        to = To.Text,
        cc = Cc.Text,
        bcc = Bcc.Text,
        subject = Subject.Text,
        // Das Textfeld trennt Zeilen mit einem Wagenrücklauf.
        body = Body.Text.Replace("\r\n", "\n").Replace('\r', '\n'),
        attachments = _attachments.ToList(),
    };

    /// <summary>Zum Erkennen, ob etwas geschrieben wurde.</summary>
    private string Fingerprint() =>
        string.Join("\u0001", To.Text, Cc.Text, Bcc.Text, Subject.Text, Body.Text, string.Join("|", _attachments.Select(a => a.name + a.path)));

    private void ShowError(string text)
    {
        Error.Message = text;
        Error.IsOpen = true;
    }

    private async void Send_Click(object sender, RoutedEventArgs e) => await SendAsync();

    private async Task ResetSaveLabelAsync()
    {
        await Task.Delay(2500);
        if (!_done) SaveDraftLabel.Text = "Entwurf speichern";
    }

    private async void SaveDraft_Click(object sender, RoutedEventArgs e) => await SaveDraftAsync();

    /// <summary>
    /// Speichert den Stand im Ordner „Entwürfe“ des Kontos. Liefert, ob es geklappt hat.
    /// Das Fenster bleibt offen, man kann weiterschreiben und später erneut speichern.
    /// </summary>
    private async Task<bool> SaveDraftAsync()
    {
        if (_sending) return false;
        _sending = true;
        Progress.IsActive = true;
        Error.IsOpen = false;
        try
        {
            var draft = Collect();
            _draft = await AppCore.Run(en => en.SaveDraft(draft));
            _initial = Fingerprint();
            SaveDraftLabel.Text = "Gespeichert";
            DraftSaved?.Invoke();
            _ = ResetSaveLabelAsync();
            return true;
        }
        catch (Exception ex)
        {
            Log.Write("Entwurf speichern: " + ex);
            ShowError("Der Entwurf ließ sich nicht speichern: " + ex.Message);
            return false;
        }
        finally
        {
            _sending = false;
            Progress.IsActive = false;
        }
    }

    /// <summary>Strg+Eingabe sendet auch aus dem Textfeld heraus (dort wäre es sonst ein Zeilenumbruch).</summary>
    private async void Body_PreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != VirtualKey.Enter) return;
        if (!InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down)) return;
        e.Handled = true;
        await SendAsync();
    }

    /// <summary>Menü am Uhr-Knopf: die Mail zu einem späteren Zeitpunkt senden.</summary>
    private async void Later_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var options = await AppCore.Run(en => en.SendLaterOptions());
            var menu = new MenuFlyout();
            for (var i = 0; i < options.Count; i++)
            {
                var option = options[i];
                var item = new MenuFlyoutItem { Text = option.label };
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(item, "Later" + i);
                item.Click += async (_, _) => await SendAsync(option.at);
                menu.Items.Add(item);
            }
            menu.ShowAt(LaterButton, new Microsoft.UI.Xaml.Controls.Primitives.FlyoutShowOptions
            {
                Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedLeft,
            });
        }
        catch (Exception ex)
        {
            Log.Write("Später senden: " + ex);
            ShowError(ex.Message);
        }
    }

    private async Task SendAsync(long laterAt = 0)
    {
        if (_sending) return;
        var draft = Collect();
        if (string.IsNullOrWhiteSpace(draft.subject))
        {
            var ask = new ContentDialog
            {
                XamlRoot = Root.XamlRoot,
                RequestedTheme = Root.ActualTheme,
                Title = "Ohne Betreff senden?",
                PrimaryButtonText = "Senden",
                CloseButtonText = "Abbrechen",
                DefaultButton = ContentDialogButton.Close,
            };
            if (await ask.ShowAsync() != ContentDialogResult.Primary)
            {
                Subject.Focus(FocusState.Programmatic);
                return;
            }
        }
        _sending = true;
        SendButton.IsEnabled = false;
        Progress.IsActive = true;
        Error.IsOpen = false;
        try
        {
            // Mit Bedenkzeit oder Zeitpunkt wartet die Mail im Postausgang, sonst geht sie sofort raus.
            var wait = laterAt == 0 ? await AppCore.Run(en => en.UndoSendSeconds()) : 0;
            if (laterAt != 0)
            {
                var entry = await AppCore.Run(en => en.SendLater(draft, laterAt));
                _done = true;
                Queued?.Invoke(entry);
            }
            else if (wait > 0)
            {
                var entry = await AppCore.Run(en => en.SendWithUndo(draft));
                _done = true;
                Queued?.Invoke(entry);
            }
            else
            {
                var outcome = await AppCore.Run(en => en.Send(draft));
                _done = true;
                Sent?.Invoke(outcome);
            }
            Close();
        }
        catch (Exception ex)
        {
            Log.Write("Senden: " + ex);
            ShowError(ex.Message);
        }
        finally
        {
            _sending = false;
            SendButton.IsEnabled = true;
            Progress.IsActive = false;
        }
    }

    /// <summary>Nicht versehentlich Geschriebenes verlieren.</summary>
    private async void OnClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (_done || Fingerprint() == _initial) return;
        args.Cancel = true;
        if (_sending) return;
        try
        {
            var ask = new ContentDialog
            {
                XamlRoot = Root.XamlRoot,
                RequestedTheme = Root.ActualTheme,
                Title = "Als Entwurf speichern?",
                Content = "Die Mail ist noch nicht gesendet. Als Entwurf liegt sie im Ordner „Entwürfe“ und du kannst später weiterschreiben.",
                PrimaryButtonText = "Entwurf speichern",
                SecondaryButtonText = "Verwerfen",
                CloseButtonText = "Weiter schreiben",
                DefaultButton = ContentDialogButton.Primary,
            };
            var answer = await ask.ShowAsync();
            if (answer == ContentDialogResult.Primary && !await SaveDraftAsync()) return;
            if (answer != ContentDialogResult.None)
            {
                _done = true;
                Close();
            }
        }
        catch (Exception ex)
        {
            Log.Write("Schließen: " + ex.Message);
        }
    }

    /// <summary>Diktat: einmal zuhören, den Text vom Kern säubern lassen und an der Schreibmarke einfügen.</summary>
    private async void Dictate_Click(object sender, RoutedEventArgs e)
    {
        if (Listen.Busy)
        {
            Listen.Stop();
            return;
        }
        var normal = DictateIcon.Foreground;
        DictateIcon.Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["M42Brand"];
        try
        {
            var (spoken, problem) = await Listen.OnceAsync();
            if (spoken.Length == 0)
            {
                if (problem.Length > 0) App.Window?.ShowMessage(problem);
                return;
            }
            var original = _draft.originalId;
            string text;
            try
            {
                text = (await AppCore.Run(en => en.AiDictation(original, spoken))).text;
            }
            catch
            {
                text = spoken;
            }
            if (text.Trim().Length == 0) text = spoken;
            var at = Math.Clamp(Body.SelectionStart, 0, Body.Text.Length);
            Body.Select(at, Math.Clamp(Body.SelectionLength, 0, Body.Text.Length - at));
            Body.SelectedText = text.Trim() + "\n";
            Body.Select(at + text.Trim().Length + 1, 0);
            Body.Focus(FocusState.Programmatic);
        }
        finally
        {
            DictateIcon.Foreground = normal;
        }
    }

    /// <summary>Zitat nur für die Anzeige aufräumen: Links in Klammern weg, nackte Links auf die Domain kürzen, Leerblöcke raus.</summary>
    private static string TidyQuote(string text)
    {
        var t = text.Replace("\r", string.Empty);
        t = System.Text.RegularExpressions.Regex.Replace(t, @"\s*\(\s*https?://[^)\s]+\s*\)", string.Empty);
        t = System.Text.RegularExpressions.Regex.Replace(t, @"<https?://[^>\s]+>", string.Empty);
        t = System.Text.RegularExpressions.Regex.Replace(t, @"https?://([^/\s)]+)[^\s)]*", m => m.Groups[1].Value.StartsWith("www.") ? m.Groups[1].Value[4..] : m.Groups[1].Value);
        t = string.Join("\n", t.Split('\n').Select(l => System.Text.RegularExpressions.Regex.Replace(l, @"[ \t\u00A0]+", " ").Trim()));
        t = System.Text.RegularExpressions.Regex.Replace(t, @"\n{3,}", "\n\n");
        return t.Trim();
    }
}
