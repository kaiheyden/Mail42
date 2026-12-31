using Mail42.Core;
using Mail42.Services;
using Mail42.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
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
        // Wird ein Anhang abgelegt, verschoben oder zurückgenommen, zeigt die Kachel das gleich.
        void Filed() { if (_detail is { } d) _ = ShowFiledAsync(d.id); }
        Loaded += (_, _) => FilingService.Changed += Filed;
        Unloaded += (_, _) => FilingService.Changed -= Filed;
        // Auch wenn der Text darunter den Klick schon verbraucht hat (Text markieren), zählt er für den Absenderblock.
        SenderBlock.AddHandler(TappedEvent, new Microsoft.UI.Xaml.Input.TappedEventHandler(SenderBlock_Tapped), true);
        ReplyButtons.RegisterPropertyChangedCallback(VisibilityProperty, (_, _) => UpdateToolbarLabels());
        PrintButton.RegisterPropertyChangedCallback(VisibilityProperty, (_, _) => UpdateToolbarLabels());
        // Kai 20.12.2026: Mausrad und Touchpad über dem Mailkopf (Betreff, Absender, Anhänge, Hinweise) scrollen die Mail.
        Body.AddHandler(PointerWheelChangedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler(Body_Wheel), true);
    }

    /// <summary>
    /// Der Kopf über der Mail steht fest; nur die Mail darunter scrollt. Dreht man das Rad über dem Kopf, gibt es
    /// nichts zu scrollen, und gerade mit dem Lesebereich unten ist der Kopf oft der größte Teil. Darum geht das Rad
    /// dort an die Mail weiter: an die aufbereitete Fassung oder an die Webansicht.
    /// </summary>
    private async void Body_Wheel(object sender, Microsoft.UI.Xaml.Input.PointerRoutedEventArgs e)
    {
        if (e.Handled) return;
        var point = e.GetCurrentPoint(Body).Properties;
        if (point.IsHorizontalMouseWheel) return;
        var delta = point.MouseWheelDelta;
        if (delta == 0) return;
        e.Handled = true;
        try
        {
            if (TidyView.Visibility == Visibility.Visible)
            {
                TidyView.ChangeView(null, Math.Max(0, TidyView.VerticalOffset - delta), null, true);
                WheelNote(TidyView.VerticalOffset - delta, TidyView.ScrollableHeight);
            }
            else if (_webReady && Web.Visibility == Visibility.Visible)
            {
                var result = await Web.CoreWebView2.ExecuteScriptAsync(
                    "(function(){var e=document.scrollingElement||document.documentElement;e.scrollTop+=" + (-delta) +
                    ";return Math.round(e.scrollTop)+'/'+Math.max(0,e.scrollHeight-e.clientHeight);})()");
                var parts = result.Trim('"').Split('/');
                if (parts.Length == 2 && double.TryParse(parts[0], out var top) && double.TryParse(parts[1], out var max)) WheelNote(top, max);
            }
        }
        catch (Exception ex)
        {
            Log.Write("Mausrad über dem Mailkopf: " + ex.Message);
        }
    }

    /// <summary>Für den Klicktest: wie weit die Mail nach dem Rad über dem Kopf steht („gescrollt 120 von 900“).</summary>
    private void WheelNote(double top, double max) =>
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetHelpText(Sender, $"gescrollt {Math.Max(0, Math.Round(top))} von {Math.Round(max)}");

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
            labels.Remove(OriginalText); // „Original“ bleibt immer lesbar (Kai 14.12.2026)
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
        Web.CoreWebView2.ContextMenuRequested += OnContextMenuRequested;
        // Skripte aus der Mail bleiben gesperrt (Einstellung oben und die Sicherheitsregel der Seite). Mail42 selbst
        // klappt nach dem Laden Verlauf und Signatur ein und passt breite Mails an die Breite des Lesebereichs an.
        Web.NavigationCompleted += async (_, _) =>
        {
            await TidyMailAsync(fold: true);
            await Task.Delay(600);
            await TidyMailAsync(fold: false);
        };
        Web.SizeChanged += async (_, _) => await TidyMailAsync(fold: false);
        _webReady = true;
    }

    /// <summary>Misst die Mail und verkleinert sie per CSS-Zoom auf die Breite des Lesebereichs (nie vergrößern).</summary>
    private const string FitScript = """
        (function(){
          var w = document.querySelector('.m42-wrap'); if (!w) return;
          w.style.zoom = 1;
          var avail = document.documentElement.clientWidth;
          var need = Math.max(w.scrollWidth, document.documentElement.scrollWidth);
          if (need > avail + 2) w.style.zoom = Math.max(0.35, avail / need);
        })();
        """;

    /// <summary>
    /// HTML-Mails: den zitierten Verlauf (Gmail, Outlook, Apple Mail, Thunderbird) und lange Signaturen hinter einen Knopf
    /// („Früheren Verlauf anzeigen ▼“, „Signatur anzeigen ▼“) legen, aber nur, wenn davor eigener Text steht. Textmails klappt schon der Kern ein. Derselbe Code wie unter Android.
    /// </summary>
    private const string FoldScript = """
        (function(){
          if (window.__m42f) return; window.__m42f = 1;
          var w = document.querySelector('.m42-wrap'); if (!w || w.querySelector('details.m42-more')) return;
          function before(el){ var r = document.createRange(); r.setStart(w, 0); r.setEndBefore(el); return r.toString().replace(/\s+/g,'').length; }
          // Kai 31.12.2026: Knopf mit Text statt „···“; das Aussehen kommt aus dem CSS des Kerns.
          function box(label){
            var d = document.createElement('details'); d.className = 'm42-more';
            var s = document.createElement('summary');
            s.innerHTML = '<span class="m42-c"></span><span class="m42-o">Ausblenden<span class="m42-v">\u25B2</span></span>';
            s.firstChild.textContent = label;
            var v = document.createElement('span'); v.className = 'm42-v'; v.textContent = '\u25BC'; s.firstChild.appendChild(v);
            d.appendChild(s); return d;
          }
          function fold(el){
            var d = box('Früheren Verlauf anzeigen');
            el.parentNode.insertBefore(d, el);
            var n = el; while (n) { var next = n.nextSibling; d.appendChild(n); n = next; }
          }
          var q = w.querySelector('.gmail_quote, blockquote[type="cite"], #divRplyFwdMsg, #appendonsend, .moz-cite-prefix, #mail-editor-reference-message-container, .yahoo_quoted, div[name="quote"], div[style*="border-top:solid #E1E1E1"], div[style*="border-top: solid #E1E1E1"], div[style*="border-top:solid #B5C4DF"], div[style*="border-top: solid #B5C4DF"]');
          if (q) {
            if (q.previousElementSibling && q.previousElementSibling.tagName == 'HR') q = q.previousElementSibling;
            if (before(q) > 0) fold(q);
          }
          var sig = w.querySelector('.gmail_signature, .moz-signature, [data-smartmail="gmail_signature"]');
          // Nur die Signatur selbst einklappen, nicht alles danach: Bei Thunderbird steht eine Weiterleitung
          // unter der Signatur (Kai 30.12.2026: Inhalt und Download-Links fehlten).
          if (sig && !sig.closest('details') && sig.offsetHeight > 140 && before(sig) > 0) {
            var d = box('Signatur anzeigen');
            sig.parentNode.insertBefore(d, sig); d.appendChild(sig);
          }
        })();
        """;

    private async Task TidyMailAsync(bool fold)
    {
        if (!_webReady) return;
        try
        {
            if (fold) await Web.CoreWebView2.ExecuteScriptAsync(FoldScript);
            await Web.CoreWebView2.ExecuteScriptAsync(FitScript);
        }
        catch (Exception ex)
        {
            Log.Write("Mail einpassen: " + ex.Message);
        }
    }

    /// <summary>Links öffnen im Standardbrowser, nie im Lesebereich.</summary>
    /// <summary>Kai 13.12.2026: beim Markieren nur Kopieren und Alles markieren, keine Extras wie Übersetzen, Suchen oder Teilen.</summary>
    private static readonly HashSet<string> SlimMenu = new() { "cut", "copy", "paste", "selectAll" };

    private void OnContextMenuRequested(CoreWebView2 sender, CoreWebView2ContextMenuRequestedEventArgs args)
    {
        var items = args.MenuItems;
        for (var i = items.Count - 1; i >= 0; i--)
        {
            if (!SlimMenu.Contains(items[i].Name)) items.RemoveAt(i);
        }
        if (items.Count == 0) args.Handled = true;
    }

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
        EventButton.Visibility = Visibility.Collapsed;
        OrderButton.Visibility = Visibility.Collapsed;
        RuleButton.Visibility = Visibility.Collapsed;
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

    /// <summary>
    /// Nach dem Umstellen des Lesebereichs zieht die Webansicht ihre Zeichenfläche nicht immer mit:
    /// einmal kurz aus- und wieder einblenden, dann sitzt sie richtig.
    /// </summary>
    public async void KickWeb()
    {
        if (Web.Visibility != Visibility.Visible) return;
        Web.Visibility = Visibility.Collapsed;
        await Task.Delay(80);
        Web.Visibility = Visibility.Visible;
        Web.UpdateLayout();
    }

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
        EventButton.Visibility = Visibility.Visible;
        OrderButton.Visibility = Visibility.Visible;
        RuleButton.Visibility = Visibility.Visible;
        Body.Visibility = Visibility.Visible;
        ErrorText.Visibility = Visibility.Collapsed;
        try
        {
            var detail = await AppCore.Run(e => withImages ? e.MessageWithImages(id, dark) : e.Message(id, dark));
            if (version != _version) return;
            _detail = detail;
            Subject.Text = detail.subject;
            Sender.Text = detail.sender;
            _showAddresses = AppCore.Engine.UiState("header_addresses") == "1";
            _ownAddresses = AppCore.Engine.Accounts().Select(a => a.email.Trim().ToLowerInvariant()).Where(a => a.Length > 0).ToHashSet();
            Avatar.Fill = Ui.Brush(detail.avatarColor);
            AvatarText.Text = detail.initials;
            ShowAddresses(detail);
            BuildAttachments(detail);
            ShowNotices(detail);
            UpdateState(_item);

            await EnsureWebAsync();
            if (version != _version) return;
            var theme = ThemeService.For(dark ? ElementTheme.Dark : ElementTheme.Light);
            Web.DefaultBackgroundColor = Ui.ParseColor(theme.colors.background);
            Web.Visibility = _tidy != null && !_tidyOriginal && _shownId == detail.id ? Visibility.Collapsed : Visibility.Visible;
            if (_shownId != detail.id) _original = false;
            var clean = detail.cleanDocument.Length > 0;
            OriginalButton.Visibility = Ui.Visible(clean);
            UpdateToolbarLabels();
            OriginalText.Text = _original ? "Aufgeräumt" : "Original";
            PaintOriginalButton();
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(OriginalButton, _original ? "Aufgeräumt anzeigen" : "Original anzeigen");
            Web.NavigateToString(clean && !_original ? detail.cleanDocument : detail.htmlDocument);
            _ = LoadSmartAsync(detail);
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
        var protection = detail.protection;
        if (protection.encrypted)
        {
            // Grün nur, wenn auch die Unterschrift geprüft ist. Nicht lesbar ist rot, alles andere ruhig.
            var tone = !protection.readable ? colors.danger : protection.signer.Length > 0 ? "#2E9E5B" : colors.textSecondary;
            var line = new Grid { ColumnSpacing = 10 };
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            line.Children.Add(new FontIcon { Glyph = protection.readable ? "\uE72E" : "\uE785", FontSize = 15, Foreground = Ui.Brush(tone), VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 0, 0) });
            var note = new TextBlock { Text = protection.note, FontSize = 13, TextWrapping = TextWrapping.Wrap, Foreground = Ui.Brush(colors.textPrimary) };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(note, "ProtectionText");
            Grid.SetColumn(note, 1);
            line.Children.Add(note);
            ProtectionNote.Child = line;
            ProtectionNote.Background = Ui.Brush(tone, 22);
            ProtectionNote.BorderBrush = Ui.Brush(tone, 80);
        }
        ProtectionNote.Visibility = Ui.Visible(protection.encrypted);
        ShowInvitation(detail);
        ShowEventHint(detail.id, detail.eventHint);
        ShowContactHint(detail.id, detail.contactHint);

        // Bilder: gesperrt (mit Angebot zum Laden) oder geladen, weil dem Absender vertraut wird.
        var blocked = detail.remoteContentBlocked;
        RemoteNote.Visibility = Ui.Visible(blocked || (detail.remoteContentLoaded && detail.senderTrusted));
        RemoteText.Text = blocked
            ? "Bilder aus dem Internet wurden zu deinem Schutz nicht geladen."
            : "Bilder dieses Absenders werden immer geladen.";
        RemoteOnce.Visibility = Ui.Visible(blocked);
        RemoteAlways.Content = blocked ? "Von diesem Absender immer laden" : "Nicht mehr automatisch laden";

        // Newsletter: Abmelden anbieten, wenn der Absender das in seinen Kopfzeilen vorsieht.
        var way = detail.unsubscribe;
        UnsubscribeNote.Visibility = Ui.Visible(way != UnsubscribeWay.None);
        UnsubscribeText.Text = way == UnsubscribeWay.Done ? "Von diesem Newsletter hast du dich abgemeldet." : "Das ist ein Newsletter.";
        UnsubscribeButton.Visibility = Ui.Visible(way is UnsubscribeWay.OneClick or UnsubscribeWay.Mail or UnsubscribeWay.Web);
        UnsubscribeButton.IsEnabled = true;
        ToolTipService.SetToolTip(UnsubscribeButton, way switch
        {
            UnsubscribeWay.OneClick => "Meldet dich direkt beim Absender ab.",
            UnsubscribeWay.Mail => "Schickt dem Absender in deinem Namen eine Abmelde-Mail.",
            _ => "Öffnet die Abmeldeseite des Absenders im Browser.",
        });
    }

    /// <summary>Die Karte für eine Termineinladung: was, wann, wo, von wem, und die Antwort mit einem Klick.</summary>
    private void ShowInvitation(MessageDetail detail)
    {
        var invite = detail.invitation;
        InviteCard.Visibility = Ui.Visible(invite != null);
        if (invite == null)
        {
            InviteCard.Child = null;
            return;
        }
        var c = ThemeService.For(ActualTheme).colors;
        InviteCard.Background = Ui.Brush(c.surface);
        var grid = new Grid { ColumnSpacing = 14 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.Children.Add(new Border
        {
            Width = 40,
            Height = 40,
            CornerRadius = new CornerRadius(10),
            Background = Ui.Brush(c.accent, 30),
            VerticalAlignment = VerticalAlignment.Top,
            Child = new FontIcon { Glyph = "\uE787", FontSize = 18, Foreground = Ui.Brush(c.accent) },
        });
        var text = new StackPanel { Spacing = 3 };
        var title = new TextBlock { Text = invite.title, FontSize = 15, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(title, "InviteTitle");
        text.Children.Add(title);
        var when = invite.repeatLabel.Length > 0 ? $"{invite.whenLabel} · {invite.repeatLabel}" : invite.whenLabel;
        text.Children.Add(new TextBlock { Text = when, FontSize = 13, Foreground = Ui.Brush(c.textPrimary), TextWrapping = TextWrapping.Wrap });
        var where = new List<string>();
        if (invite.location.Length > 0) where.Add(invite.location);
        if (invite.organizer.Length > 0) where.Add("Einladung von " + invite.organizer);
        if (where.Count > 0)
        {
            text.Children.Add(new TextBlock { Text = string.Join(" · ", where), FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap });
        }
        if (invite.conflicts.Count > 0)
        {
            text.Children.Add(new TextBlock
            {
                Text = "Zur selben Zeit: " + string.Join(", ", invite.conflicts),
                FontSize = 12.5,
                Foreground = Ui.Brush(c.danger),
                TextWrapping = TextWrapping.Wrap,
                Margin = new Thickness(0, 2, 0, 0),
            });
        }
        if (invite.statusText.Length > 0)
        {
            var status = new TextBlock { Text = invite.statusText, FontSize = 12.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), Margin = new Thickness(0, 4, 0, 0) };
            AutomationProperties.SetAutomationId(status, "InviteStatus");
            text.Children.Add(status);
        }
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(0, 8, 0, 0) };
        Button Answer(string label, string id, InviteAnswer answer, bool chosen)
        {
            var button = new Button
            {
                Content = label,
                Height = 30,
                MinHeight = 30,
                Padding = new Thickness(14, 0, 14, 0),
                CornerRadius = new CornerRadius(15),
                FontSize = 13,
                FontWeight = chosen ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal,
                BorderThickness = new Thickness(chosen ? 0 : 1),
                BorderBrush = Ui.Brush(c.separator),
                Background = Ui.Brush(chosen ? c.textPrimary : c.list),
                Foreground = Ui.Brush(chosen ? c.list : c.textPrimary),
            };
            AutomationProperties.SetAutomationId(button, id);
            button.Click += async (_, _) => await AnswerInvitationAsync(answer, buttons);
            return button;
        }
        if (invite.canAnswer)
        {
            buttons.Children.Add(Answer("Zusagen", "InviteAccept", InviteAnswer.Accept, invite.myStatus == "accepted"));
            buttons.Children.Add(Answer("Vielleicht", "InviteTentative", InviteAnswer.Tentative, invite.myStatus == "tentative"));
            buttons.Children.Add(Answer("Absagen", "InviteDecline", InviteAnswer.Decline, invite.myStatus == "declined"));
        }
        if (invite.canRemove) buttons.Children.Add(Answer("Aus dem Kalender entfernen", "InviteRemove", InviteAnswer.Remove, false));
        if (invite.eventId != 0)
        {
            var open = new HyperlinkButton { Content = "Im Kalender zeigen", FontSize = 13, Padding = new Thickness(8, 4, 8, 5) };
            AutomationProperties.SetAutomationId(open, "InviteOpenCalendar");
            open.Click += (_, _) => App.Window?.Navigate("calendar");
            buttons.Children.Add(open);
        }
        if (buttons.Children.Count > 0) text.Children.Add(buttons);
        Grid.SetColumn(text, 1);
        grid.Children.Add(text);
        InviteCard.Child = grid;
    }

    /// <summary>
    /// Die Mail handelt von einem Termin: eine schmale Leiste fragt, ob er in den Kalender soll.
    /// Links die Frage, wann er wäre und ob da schon etwas steht; rechts „Ja, eintragen“, „Anpassen“ und „Nein“.
    /// Ist er eingetragen, bleibt nur ein ruhiger Hinweis mit „Öffnen“.
    /// </summary>
    private void ShowEventHint(long messageId, EventHint? hint)
    {
        EventHintBar.Visibility = Ui.Visible(hint != null);
        if (hint == null)
        {
            EventHintBar.Child = null;
            return;
        }
        var c = ThemeService.For(ActualTheme).colors;
        EventHintBar.Background = Ui.Brush(c.surface);
        var grid = new Grid { ColumnSpacing = 11 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(new FontIcon
        {
            Glyph = hint.entered ? "\uE73E" : "\uE734", // eingetragen: Haken, sonst der KI-Stern: Mail42 fragt von sich aus
            FontSize = 15,
            Foreground = Ui.Brush(hint.entered ? c.textSecondary : c.accent),
            VerticalAlignment = VerticalAlignment.Center,
        });

        var text = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        if (!hint.entered)
        {
            // Mail42 fragt direkt, wie auf dem Mac und unter Android.
            var question = new TextBlock
            {
                Text = hint.undated
                    ? "Klingt nach einer Anfrage für einen Termin vor Ort. Soll ich einen Kalendereintrag anlegen?"
                    : "Termin gefunden. Soll ich ihn in deinen Kalender eintragen?",
                FontSize = 13,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                Foreground = Ui.Brush(c.textPrimary),
                TextTrimming = TextTrimming.CharacterEllipsis,
            };
            AutomationProperties.SetAutomationId(question, "EventHintQuestion");
            text.Children.Add(question);
        }
        var first = new TextBlock { FontSize = hint.entered ? 13 : 12.5, TextTrimming = TextTrimming.CharacterEllipsis, Foreground = Ui.Brush(c.textPrimary) };
        if (hint.undated && !hint.entered)
        {
            // Ohne Datum steht dort, worum es geht (und wo), kein erfundener Zeitpunkt.
            first.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = hint.draft.location.Length > 0 ? hint.headline + "  ·  " + hint.draft.location : hint.headline, Foreground = Ui.Brush(c.textSecondary) });
        }
        else
        {
            first.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = hint.entered ? hint.headline : hint.whenLabel, FontWeight = hint.entered ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal });
            first.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = "  ·  " + (hint.entered ? hint.whenLabel : hint.headline), Foreground = Ui.Brush(c.textSecondary) });
        }
        AutomationProperties.SetAutomationId(first, "EventHintWhen");
        AutomationProperties.SetName(first, $"{hint.headline}: {hint.whenLabel}");
        if (!hint.entered && hint.quote.Length > 0) ToolTipService.SetToolTip(first, $"„{hint.quote}“");
        text.Children.Add(first);
        if (!hint.entered && hint.conflict.Length > 0)
        {
            var second = new TextBlock
            {
                Text = hint.conflict,
                FontSize = 12,
                Foreground = Ui.Brush(c.danger),
                TextTrimming = TextTrimming.CharacterEllipsis,
            };
            AutomationProperties.SetAutomationId(second, "EventHintNote");
            text.Children.Add(second);
        }
        Grid.SetColumn(text, 1);
        grid.Children.Add(text);

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        Button Pill(string label, string id, bool strong)
        {
            var button = new Button
            {
                Content = label,
                Height = 28,
                MinHeight = 28,
                Padding = new Thickness(13, 0, 13, 0),
                CornerRadius = new CornerRadius(14),
                FontSize = 12.5,
                BorderThickness = new Thickness(strong ? 0 : 1),
                BorderBrush = Ui.Brush(c.separator),
                Background = Ui.Brush(strong ? c.textPrimary : c.list),
                Foreground = Ui.Brush(strong ? c.list : c.textPrimary),
            };
            AutomationProperties.SetAutomationId(button, id);
            return button;
        }
        void Busy(bool on)
        {
            foreach (var b in buttons.Children.OfType<Button>()) b.IsEnabled = !on;
        }
        async Task Do(Func<Task> work, string what)
        {
            Busy(true); // kein doppelter Termin durch Doppelklick
            try
            {
                await work();
            }
            catch (Exception ex)
            {
                Log.Write(what + ": " + ex);
                Tell(ex.Message);
                Busy(false);
            }
        }
        if (hint.entered)
        {
            var open = Pill("Öffnen", "EventHintOpen", false);
            open.Click += async (_, _) => await Do(async () =>
            {
                var draft = await AppCore.Run(en => en.EditEvent(hint.eventId));
                await EventDialog.ShowAsync(XamlRoot, ActualTheme, draft);
                // Der Termin kann jetzt anders liegen oder gelöscht sein: neu nachsehen.
                var dark = ActualTheme == ElementTheme.Dark;
                var detail = await AppCore.Run(en => en.Message(messageId, dark));
                if (_detail?.id == messageId) ShowEventHint(messageId, detail.eventHint);
            }, "Termin öffnen");
            buttons.Children.Add(open);
        }
        else
        {
            var enter = Pill("Ja, eintragen", "EventHintEnter", true);
            enter.Click += async (_, _) => await Do(async () =>
            {
                var done = await CalendarChoice.EnterAsync(XamlRoot, ActualTheme, messageId);
                if (done is null)
                {
                    Busy(false);
                    return;
                }
                if (_detail?.id == messageId) ShowEventHint(messageId, done);
                App.Window?.CheckReminders();
            }, "Termin eintragen");
            // Ohne Datum gibt es nichts blind einzutragen: Dann öffnet der starke Knopf gleich den Termin-Dialog.
            var adjust = Pill(hint.undated ? "Termin anlegen" : "Anpassen", "EventHintAdjust", hint.undated);
            ToolTipService.SetToolTip(adjust, "Vor dem Eintragen Zeit, Titel oder Ort ändern");
            adjust.Click += async (_, _) => await Do(async () =>
            {
                if (await EventDialog.ShowAsync(XamlRoot, ActualTheme, hint.draft))
                {
                    await AppCore.Run(en => en.DismissEventHint(messageId));
                    if (_detail?.id == messageId) ShowEventHint(messageId, null);
                    Tell("Termin im Kalender eingetragen");
                    App.Window?.CheckReminders();
                }
                else
                {
                    Busy(false);
                }
            }, "Termin anpassen");
            var dismiss = Pill("Nein", "EventHintDismiss", false);
            AutomationProperties.SetName(dismiss, "Nicht eintragen");
            ToolTipService.SetToolTip(dismiss, "Nicht eintragen und bei dieser Mail nicht mehr fragen");
            dismiss.Click += async (_, _) => await Do(async () =>
            {
                await AppCore.Run(en => en.DismissEventHint(messageId));
                if (_detail?.id == messageId) ShowEventHint(messageId, null);
            }, "Terminfrage ausblenden");
            if (!hint.undated) buttons.Children.Add(enter);
            buttons.Children.Add(adjust);
            buttons.Children.Add(dismiss);
        }
        Grid.SetColumn(buttons, 2);
        grid.Children.Add(buttons);
        EventHintBar.Child = grid;
    }

    /// <summary>
    /// Kai, 7.12.2026: Geht es in der Mail um einen Termin, fragt Mail42 auch, ob der Absender als Kontakt gespeichert
    /// werden soll. Name, Firma, Telefon und Anschrift liest der Kern aus Mail und Signatur.
    /// </summary>
    private void ShowContactHint(long messageId, ContactHint? hint)
    {
        ContactHintBar.Visibility = Ui.Visible(hint != null);
        if (hint == null)
        {
            ContactHintBar.Child = null;
            return;
        }
        var c = ThemeService.For(ActualTheme).colors;
        var saved = hint.savedId != 0;
        ContactHintBar.Background = Ui.Brush(c.surface);
        var grid = new Grid { ColumnSpacing = 11 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(new FontIcon
        {
            Glyph = saved ? "\uE73E" : "\uE734",
            FontSize = 15,
            Foreground = Ui.Brush(saved ? c.textSecondary : c.accent),
            VerticalAlignment = VerticalAlignment.Center,
        });
        var text = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        var question = new TextBlock
        {
            Text = saved ? "Als Kontakt gespeichert" : "Soll ich den Absender als Kontakt anlegen?",
            FontSize = 13,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = Ui.Brush(c.textPrimary),
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        AutomationProperties.SetAutomationId(question, "ContactHintQuestion");
        text.Children.Add(question);
        var address = hint.contact.address.Replace("\r", string.Empty).Replace("\n", ", ");
        var summary = new TextBlock
        {
            Text = address.Length > 0 ? hint.summary + "  ·  " + address : hint.summary,
            FontSize = 12.5,
            Foreground = Ui.Brush(c.textSecondary),
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        AutomationProperties.SetAutomationId(summary, "ContactHintSummary");
        ToolTipService.SetToolTip(summary, summary.Text);
        text.Children.Add(summary);
        Grid.SetColumn(text, 1);
        grid.Children.Add(text);

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
        Button Pill(string label, string id, bool strong)
        {
            var button = new Button
            {
                Content = label,
                Height = 28,
                MinHeight = 28,
                Padding = new Thickness(13, 0, 13, 0),
                CornerRadius = new CornerRadius(14),
                FontSize = 12.5,
                BorderThickness = new Thickness(strong ? 0 : 1),
                BorderBrush = Ui.Brush(c.separator),
                Background = Ui.Brush(strong ? c.textPrimary : c.list),
                Foreground = Ui.Brush(strong ? c.list : c.textPrimary),
            };
            AutomationProperties.SetAutomationId(button, id);
            return button;
        }
        if (!saved)
        {
            var save = Pill("Ja, speichern", "ContactHintSave", true);
            save.Click += async (_, _) =>
            {
                save.IsEnabled = false; // kein doppelter Kontakt durch Doppelklick
                try
                {
                    var done = await AppCore.Run(en => en.SaveContactHint(messageId, hint.contact));
                    if (_detail?.id == messageId) ShowContactHint(messageId, done);
                    Tell("Kontakt gespeichert");
                }
                catch (Exception ex)
                {
                    Log.Write("Kontakt speichern: " + ex);
                    Tell(ex.Message);
                    save.IsEnabled = true;
                }
            };
            buttons.Children.Add(save);
        }
        var dismiss = Pill(saved ? "Ausblenden" : "Nein", "ContactHintDismiss", false);
        dismiss.Click += async (_, _) =>
        {
            try
            {
                await AppCore.Run(en => en.DismissContactHint(messageId));
            }
            catch (Exception ex)
            {
                Log.Write("Kontaktfrage ausblenden: " + ex);
            }
            if (_detail?.id == messageId) ShowContactHint(messageId, null);
        };
        buttons.Children.Add(dismiss);
        Grid.SetColumn(buttons, 2);
        grid.Children.Add(buttons);
        ContactHintBar.Child = grid;
    }

    private async Task AnswerInvitationAsync(InviteAnswer answer, Panel buttons)
    {
        if (_detail == null) return;
        var id = _detail.id;
        foreach (var b in buttons.Children.OfType<Button>()) b.IsEnabled = false; // keine doppelte Antwort
        try
        {
            var outcome = await AppCore.Run(en => en.AnswerInvitation(id, answer));
            Tell(outcome.warning.Length > 0 ? $"{outcome.message}. {outcome.warning}" : outcome.message);
            if (_detail?.id == id) await LoadAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Einladung beantworten: " + ex);
            Tell(ex.Message);
            foreach (var b in buttons.Children.OfType<Button>()) b.IsEnabled = true;
        }
    }

    private async void Unsubscribe_Click(object sender, RoutedEventArgs e)
    {
        if (_detail == null) return;
        var id = _detail.id;
        UnsubscribeButton.IsEnabled = false; // kein doppeltes Abmelden durch Doppelklick
        try
        {
            var outcome = await AppCore.Run(en => en.Unsubscribe(id));
            if (outcome.openUrl.Length > 0 && !Shell.Open(outcome.openUrl))
            {
                Tell("Die Abmeldeseite ließ sich nicht öffnen.");
                UnsubscribeButton.IsEnabled = true;
                return;
            }
            Tell(outcome.message);
            if (outcome.openUrl.Length == 0 && _detail?.id == id) await LoadAsync();
            else UnsubscribeButton.IsEnabled = true;
        }
        catch (Exception ex)
        {
            Log.Write("Abmelden: " + ex);
            Tell(ex.Message);
            UnsubscribeButton.IsEnabled = true;
        }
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

    /// <summary>Aus der offenen Mail einen Termin machen: Betreff und erkanntes Datum sind schon eingetragen.</summary>
    private async void Event_Click(object sender, RoutedEventArgs e)
    {
        if (_detail == null) return;
        var id = _detail.id;
        try
        {
            var draft = await AppCore.Run(en => en.EventFromMessage(id));
            if (await EventDialog.ShowAsync(XamlRoot, ActualTheme, draft)) Tell("Termin im Kalender eingetragen");
        }
        catch (Exception ex)
        {
            Log.Write("Termin aus Mail: " + ex);
            Tell(ex.Message);
        }
    }

    /// <summary>„Auftrag aus Mail“: Kunde und Anliegen herauslesen, dann an den Leitstand oder für ES Office kopieren.</summary>
    /// <summary>„Regel erstellen …“: Absender und Konto aus dieser Mail sind vorausgefüllt (wie Android).</summary>
    private async void Rule_Click(object sender, RoutedEventArgs e)
    {
        if (_detail == null) return;
        try
        {
            await RulesDialog.ShowAsync(XamlRoot, ActualTheme, _detail.id);
        }
        catch (Exception ex)
        {
            Log.Write("Regel aus Mail: " + ex);
            App.Window?.ShowMessage(ex.Message);
        }
    }

    private async void Order_Click(object sender, RoutedEventArgs e)
    {
        if (_detail == null) return;
        var id = _detail.id;
        try
        {
            var draft = await AppCore.Run(en => en.OrderFromMessage(id));
            var said = await OrderDialog.ShowAsync(XamlRoot, ActualTheme, draft);
            if (said.Length > 0) Tell(said);
        }
        catch (Exception ex)
        {
            Log.Write("Auftrag aus Mail: " + ex);
            Tell(ex.Message);
        }
    }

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

    /// <summary>Ob der Kopf dieser Mail gerade die Mailadressen zeigt (Einstellung „Adressen im Mailkopf“, pro Mail per Klick umschaltbar).</summary>
    private bool _showAddresses;

    private HashSet<string> _ownAddresses = new();

    private static string AddressOf(string person)
    {
        var cut = person.LastIndexOf('<');
        return (cut < 0 ? person : person[(cut + 1)..].TrimEnd('>')).Trim().ToLowerInvariant();
    }

    /// <summary>
    /// Füllt den kompakten Kopf: „an dich + 2“ neben dem Absender, rechts die Uhrzeit. Aufgeklappt stehen darunter
    /// Absender, Empfänger und Kopie mit Adressen und das volle Datum.
    /// </summary>
    private void ShowAddresses(MessageDetail detail)
    {
        var people = detail.to.Concat(detail.cc).ToList();
        var first = people.FirstOrDefault(p => _ownAddresses.Contains(AddressOf(p))) ?? people.FirstOrDefault();
        var line = first == null ? string.Empty : _ownAddresses.Contains(AddressOf(first)) ? "an dich" : "an " + NameOnly(first);
        if (people.Count > 1) line += $" + {people.Count - 1}";
        Recipients.Text = line.Length > 0 ? "·  " + line : string.Empty;
        HeadTime.Text = _item is { } item && item.Id == detail.id && item.Date.Length > 0 ? item.Date : detail.dateLong;

        var named = detail.senderEmail.Length > 0 && detail.sender != detail.senderEmail;
        var lines = new List<string> { "Von: " + (named ? $"{detail.sender} <{detail.senderEmail}>" : detail.sender.Length > 0 ? detail.sender : detail.senderEmail) };
        if (detail.to.Count > 0) lines.Add("An: " + string.Join(", ", detail.to));
        if (detail.cc.Count > 0) lines.Add("Kopie: " + string.Join(", ", detail.cc));
        lines.Add(detail.dateLong);
        HeadDetails.Text = string.Join("\n", lines);
        HeadDetails.Visibility = Ui.Visible(_showAddresses);
        ToolTipService.SetToolTip(SenderBlock, _showAddresses ? "Klicken klappt Adressen und Datum wieder ein" : "Klicken zeigt Adressen, Empfänger und das volle Datum");
    }

    /// <summary>Aus „Name &lt;adresse&gt;“ wird „Name“; eine nackte Adresse bleibt, wie sie ist.</summary>
    private static string NameOnly(string person)
    {
        var cut = person.LastIndexOf('<');
        if (cut <= 0) return person;
        var name = person[..cut].Trim().Trim('"').Trim();
        return name.Length > 0 ? name : person;
    }

    private void SenderBlock_Tapped(object sender, Microsoft.UI.Xaml.Input.TappedRoutedEventArgs e)
    {
        if (_detail == null) return;
        _showAddresses = !_showAddresses;
        ShowAddresses(_detail);
        if (_showAddresses) Ui.FadeIn(HeadDetails, 180);
    }

    // ---------- Smarte Helfer: „Worum geht's“ und Antwort-Bausteine ----------

    private string _smartFor = string.Empty;

    /// <summary>
    /// Über langen Verläufen ein Satz, worum es geht, und unter der Mail drei Antwort-Bausteine. Von selbst fragt
    /// Mail42 die KI nur, wenn sie mitlesen darf (eigene KI oder ausdrücklich eingeschaltet); sonst gibt es einen Knopf.
    /// </summary>
    private async Task LoadSmartAsync(MessageDetail detail)
    {
        // Dieselbe Mail nicht zweimal fragen; nach dem Ein- oder Ausschalten der KI aber neu aufbauen.
        var key = detail.id + ":" + ThemeService.Settings.aiEnabled;
        if (_smartFor == key) return;
        _smartFor = key;
        GistBar.Visibility = Visibility.Collapsed;
        ReplyOptionList.Children.Clear();
        ReplyOptions.Visibility = Visibility.Collapsed;
        _tidy = null;
        _tidyOriginal = false;
        ShowTidy();
        try
        {
            if (!ThemeService.Settings.aiEnabled) return;
            var auto = await AppCore.Run(e => e.AiAuto());
            if (_detail?.id != detail.id) return;
            ReplyOptions.Visibility = Visibility.Visible;
            if (auto) _ = LoadReplyOptionsAsync(detail.id);
            else ReplyOptionList.Children.Add(Pill("Vorschläge holen", "ReplyOptionsLoad", () => _ = LoadReplyOptionsAsync(detail.id)));
            // KI-aufbereitete Fassung (in Pro abschaltbar): ein Aufruf pro Mail, der Kern merkt sie sich.
            // Geht es nicht, bleibt die normale Ansicht.
            if (await AppCore.Run(e => e.UiState("ai_tidy")) != "0")
            {
                if (_detail?.id != detail.id) return;
                TidyToggle.Content = "Wird aufbereitet …";
                TidyToggle.IsEnabled = false;
                TidyToggle.Visibility = Visibility.Visible;
                AiTidy? tidy = null;
                try
                {
                    tidy = await AppCore.Run(e => e.AiTidy(detail.id));
                }
                catch (Exception ex)
                {
                    Log.Write("Aufbereiten: " + ex.Message);
                }
                if (_detail?.id != detail.id) return;
                _tidy = tidy != null && !string.IsNullOrWhiteSpace(tidy.text) ? tidy : null;
                ShowTidy();
                if (_tidy != null) return; // die Einordnung steht schon über dem Text
            }
            if (auto && detail.cleanDocument.Length > 0)
            {
                var gist = await AppCore.Run(e => e.AiGist(detail.id));
                if (_detail?.id != detail.id || string.IsNullOrWhiteSpace(gist.text)) return;
                GistText.Text = "Worum geht's: " + gist.text.Trim();
                GistBar.Visibility = Visibility.Visible;
            }
        }
        catch (Exception ex)
        {
            Log.Write("Worum geht's: " + ex.Message);
        }
    }

    /// <summary>Nach dem Ein- oder Ausschalten der KI: Bausteine und „Worum geht's“ zur offenen Mail neu aufbauen.</summary>
    public void RefreshSmart()
    {
        if (_detail != null) _ = LoadSmartAsync(_detail);
    }

    private async Task LoadReplyOptionsAsync(long id)
    {
        var colors = ThemeService.For(ActualTheme).colors;
        ReplyOptionList.Children.Clear();
        ReplyOptionList.Children.Add(new TextBlock { Text = "Deep Thought überlegt …", FontSize = 13, Foreground = Ui.Brush(colors.textSecondary), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 6, 0, 6) });
        try
        {
            var options = await AppCore.Run(e => e.AiReplyOptions(id));
            if (_detail?.id != id) return;
            ReplyOptionList.Children.Clear();
            for (var i = 0; i < options.Count; i++)
            {
                var option = options[i];
                ReplyOptionList.Children.Add(Pill(option.label, "ReplyOption" + i, () =>
                {
                    if (App.Window is { } window) _ = window.ReplyWithAsync(id, option.text);
                }));
            }
        }
        catch (Exception ex)
        {
            if (_detail?.id != id) return;
            ReplyOptionList.Children.Clear();
            ReplyOptionList.Children.Add(Pill("Vorschläge holen", "ReplyOptionsLoad", () => _ = LoadReplyOptionsAsync(id)));
            Tell(ex.Message);
        }
    }

    private Button Pill(string text, string automationId, Action onClick)
    {
        var colors = ThemeService.For(ActualTheme).colors;
        var pill = new Button
        {
            Content = new TextBlock { Text = text, FontSize = 13, Foreground = Ui.Brush(colors.textPrimary) },
            Height = 32,
            Padding = new Thickness(14, 0, 14, 0),
            CornerRadius = new CornerRadius(16),
            BorderThickness = new Thickness(1),
            BorderBrush = Ui.Brush(colors.separator),
            Background = Ui.Brush(colors.surface),
        };
        pill.Click += (_, _) => onClick();
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(pill, automationId);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(pill, text);
        return pill;
    }

    private AiTidy? _tidy;
    private bool _tidyOriginal;

    /// <summary>Aufbereitete Fassung über die Webansicht legen oder wieder das Original zeigen.</summary>
    private void ShowTidy()
    {
        var tidy = _tidy;
        if (tidy == null)
        {
            TidyView.Visibility = Visibility.Collapsed;
            TidyToggle.Visibility = Visibility.Collapsed;
            if (_detail != null) Web.Visibility = Visibility.Visible;
            return;
        }
        var show = !_tidyOriginal;
        TidyGist.Text = tidy.gist.Trim();
        TidyGistBox.Visibility = Ui.Visible(tidy.gist.Trim().Length > 0);
        TidyText.Text = tidy.text;
        TidyNote.Text = tidy.note;
        TidyNote.Visibility = Ui.Visible(tidy.note.Length > 0);
        TidyView.Visibility = Ui.Visible(show);
        Web.Visibility = Ui.Visible(!show);
        TidyToggle.Content = show ? "Aufbereitet · Original zeigen" : "Original · Aufbereitet zeigen";
        // Kai 14.12.2026: Die aufbereitete Fassung lässt Teile weg, das Original zeigt alles. Darum deutlich in Orange.
        TidyToggle.Foreground = show ? Ui.Brush("#FF7A1A") : Ui.Brush(ThemeService.For(ActualTheme).colors.textTertiary);
        TidyToggle.FontWeight = show ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
        TidyToggle.IsEnabled = true;
        TidyToggle.Visibility = Visibility.Visible;
        if (show) Ui.FadeIn(TidyView, 180);
    }

    private void TidyToggle_Click(object sender, RoutedEventArgs e)
    {
        if (_tidy == null) return;
        _tidyOriginal = !_tidyOriginal;
        ShowTidy();
    }

    /// <summary>Kai 14.12.2026: Solange die aufgeräumte Fassung zu sehen ist, steht „Original“ orange und hervorgehoben da.</summary>
    private void PaintOriginalButton()
    {
        var colors = ThemeService.For(ActualTheme).colors;
        var hint = !_original;
        var fore = Ui.Brush(hint ? "#FF7A1A" : colors.textSecondary);
        OriginalIcon.Foreground = fore;
        OriginalText.Foreground = fore;
        OriginalText.FontWeight = hint ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
        OriginalButton.Background = hint ? Ui.Brush("#FF7A1A", 30) : new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent);
        OriginalButton.CornerRadius = new CornerRadius(8);
    }

    /// <summary>Antwortketten aufgeräumt oder im Original zeigen.</summary>
    private bool _original;

    private async void Original_Click(object sender, RoutedEventArgs e)
    {
        if (_detail == null) return;
        _original = !_original;
        await LoadAsync();
    }

    /// <summary>So viele Anhang-Kacheln stehen gleich da; der Rest wartet hinter „+N“.</summary>
    private const int TilesShown = 4;
    private bool _allTiles;
    private long _tilesFor;
    private readonly Dictionary<int, Image> _tilePreviews = new();
    private readonly Dictionary<int, FontIcon> _tileIcons = new();
    private readonly Dictionary<int, Grid> _tileStages = new();

    /// <summary>
    /// Anhänge als kleine Kacheln wie auf Android: oben die Vorschau (Bild oder erste PDF-Seite, sonst ein Symbol),
    /// unten Name und Größe, daneben Speichern. Ein Klick auf die Kachel öffnet den Anhang in Mail42.
    /// </summary>
    private void BuildAttachments(MessageDetail detail)
    {
        if (_tilesFor != detail.id) { _allTiles = false; _tilesFor = detail.id; }
        AttachmentList.Children.Clear();
        _tilePreviews.Clear();
        _tileIcons.Clear();
        _tileStages.Clear();
        Attachments.Visibility = Ui.Visible(detail.attachments.Count > 0);
        var colors = ThemeService.For(ActualTheme).colors;
        var folded = !_allTiles && detail.attachments.Count > TilesShown;
        for (var i = 0; i < detail.attachments.Count; i++)
        {
            if (folded && i >= TilesShown) break;
            var attachment = detail.attachments[i];
            var index = i;
            var pdf = PdfViewer.IsPdf(attachment.name, attachment.mimeType);
            var picture = IsPicture(attachment);

            var icon = new FontIcon { Glyph = pdf ? "\uEA90" : picture ? "\uEB9F" : "\uE8A5", FontSize = 26, Foreground = Ui.Brush(colors.textTertiary) };
            var preview = new Image { Stretch = Microsoft.UI.Xaml.Media.Stretch.UniformToFill, VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Center };
            _tilePreviews[index] = preview;
            _tileIcons[index] = icon;
            var stage = new Grid { Width = 168, Height = 92 };
            stage.Children.Add(icon);
            stage.Children.Add(preview);
            _tileStages[index] = stage;
            var open = new Button
            {
                Content = stage,
                Padding = new Thickness(0),
                BorderThickness = new Thickness(0),
                CornerRadius = new CornerRadius(11, 11, 0, 0),
                Background = Ui.Brush(colors.surface),
                HorizontalContentAlignment = HorizontalAlignment.Stretch,
                VerticalContentAlignment = VerticalAlignment.Stretch,
            };
            ToolTipService.SetToolTip(open, attachment.name + (pdf || picture ? " · Klick: in Mail42 ansehen" : " · Klick: öffnen"));
            open.Click += async (_, _) =>
            {
                // Bilder öffnen im eigenen Betrachter, sobald sie geladen sind; alles andere wie gewohnt.
                var at = _pictureIndexes.IndexOf(index);
                if (at >= 0 && at < _pictures.Count && _detail?.id == detail.id) ImageViewer.Show(XamlRoot, _pictures, at);
                else await OpenAttachmentAsync(index);
            };
            // Für Vorlesehilfen und die automatischen Klicktests.
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(open, "Attachment" + index);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(open, "Anhang " + attachment.name);

            var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            text.Children.Add(new TextBlock { Text = attachment.name, FontSize = 12.5, Foreground = Ui.Brush(colors.textPrimary), TextTrimming = TextTrimming.CharacterEllipsis });
            text.Children.Add(new TextBlock { Text = attachment.sizeLabel, FontSize = 11, Foreground = Ui.Brush(colors.textTertiary) });
            var save = new Button
            {
                Content = new FontIcon { Glyph = "\uE896", FontSize = 14, Foreground = Ui.Brush(colors.accent) },
                Width = 32,
                Height = 32,
                Padding = new Thickness(0),
                BorderThickness = new Thickness(0),
                Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent),
                CornerRadius = new CornerRadius(8),
            };
            ToolTipService.SetToolTip(save, "Speichern unter …");
            save.Click += async (_, _) => await SaveAttachmentAsync(index);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(save, "AttachmentSave" + index);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(save, "„" + attachment.name + "“ speichern");
            var foot = new Grid { Padding = new Thickness(10, 4, 3, 4), ColumnSpacing = 4 };
            foot.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            foot.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            foot.Children.Add(text);
            Grid.SetColumn(save, 1);
            foot.Children.Add(save);

            var column = new StackPanel { Width = 168 };
            column.Children.Add(open);
            column.Children.Add(foot);
            AttachmentList.Children.Add(new Border
            {
                Child = column,
                BorderThickness = new Thickness(1),
                BorderBrush = Ui.Brush(colors.separator),
                CornerRadius = new CornerRadius(12),
            });
        }
        if (folded)
        {
            var more = new Button
            {
                Content = new TextBlock { Text = "+" + (detail.attachments.Count - TilesShown), FontSize = 16, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush(colors.textSecondary) },
                Width = 64,
                VerticalAlignment = VerticalAlignment.Stretch,
                BorderThickness = new Thickness(0),
                Background = Ui.Brush(colors.surface),
                CornerRadius = new CornerRadius(12),
            };
            ToolTipService.SetToolTip(more, "Alle Anhänge zeigen");
            more.Click += (_, _) => { _allTiles = true; if (_detail?.id == detail.id) BuildAttachments(detail); };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(more, "AttachmentsMore");
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(more, "Weitere Anhänge zeigen");
            AttachmentList.Children.Add(more);
        }
        if (detail.attachments.Count > 0) AttachmentList.Children.Add(SaveAllButton(detail));
        _ = BuildPicturesAsync(detail);
        _ = ShowFiledAsync(detail.id);
    }

    /// <summary>
    /// Abgelegt-Marke oben rechts auf der Anhang-Kachel (wie Android): kleine Wolke mit Haken; ein Klick zeigt, wo die
    /// Datei liegt, und bietet Öffnen, Woanders ablegen und Rückgängig.
    /// </summary>
    private async Task ShowFiledAsync(long messageId)
    {
        List<FiledItem> filed;
        try
        {
            filed = await AppCore.Run(e => e.FilingForMessage(messageId));
        }
        catch (Exception ex)
        {
            Log.Write("Abgelegte Anhänge: " + ex.Message);
            return;
        }
        if (_detail?.id != messageId) return;
        foreach (var stage in _tileStages.Values)
            foreach (var old in stage.Children.OfType<Button>().Where(b => b.Tag as string == "filed").ToList()) stage.Children.Remove(old);
        var colors = ThemeService.For(ActualTheme).colors;
        foreach (var item in filed)
        {
            if (!_tileStages.TryGetValue((int)item.index, out var stage)) continue;
            var done = item.state == "done";
            var text = done ? "Abgelegt in " + item.place
                : item.state == "wait" ? $"Wartet auf ein Ja zum Ordner „{item.folder.Split('/')[0]}“"
                : "Wird abgelegt in " + item.folder.Replace("/", " › ");
            var badge = new Button
            {
                Tag = "filed",
                Width = 24,
                Height = 24,
                MinWidth = 0,
                MinHeight = 0,
                Padding = new Thickness(0),
                Margin = new Thickness(0, 6, 6, 0),
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Top,
                CornerRadius = new CornerRadius(12),
                BorderThickness = new Thickness(0),
                Background = Ui.Brush(colors.card, 235),
                Content = new FontIcon { Glyph = "\uE753", FontSize = 13, Foreground = Ui.Brush(done ? FilingPanel.Blue : colors.textTertiary) },
            };
            AutomationProperties.SetAutomationId(badge, "FiledBadge" + item.index);
            AutomationProperties.SetName(badge, text);
            ToolTipService.SetToolTip(badge, text);
            var menu = new MenuFlyout();
            menu.Items.Add(new MenuFlyoutItem { Text = text, IsEnabled = false });
            var link = item.driveLink.Length > 0 ? item.driveLink : item.localPath;
            if (link.Length > 0)
            {
                var open = new MenuFlyoutItem { Text = item.driveLink.Length > 0 ? "In Drive öffnen" : "Datei öffnen", Icon = new FontIcon { Glyph = "\uE8E5" } };
                open.Click += (_, _) => Shell.Open(link);
                menu.Items.Add(open);
            }
            var move = new MenuFlyoutItem { Text = "Woanders ablegen", Icon = new FontIcon { Glyph = "\uE8B7" } };
            AutomationProperties.SetAutomationId(move, "FiledBadgeMove");
            var it = item;
            move.Click += async (_, _) => await FilingPanel.MoveAsync(XamlRoot, ActualTheme, it);
            menu.Items.Add(move);
            var undo = new MenuFlyoutItem { Text = "Rückgängig", Icon = new FontIcon { Glyph = "\uE7A7" } };
            AutomationProperties.SetAutomationId(undo, "FiledBadgeUndo");
            undo.Click += async (_, _) => await FilingPanel.UndoAsync(it);
            menu.Items.Add(undo);
            badge.Flyout = menu;
            stage.Children.Add(badge);
        }
    }

    /// <summary>Eine fertige Vorschau in ihre Kachel setzen; das Symbol darunter verschwindet.</summary>
    private void ShowTilePreview(int index, Microsoft.UI.Xaml.Media.ImageSource source)
    {
        if (!_tilePreviews.TryGetValue(index, out var image)) return;
        image.Source = source;
        if (_tileIcons.TryGetValue(index, out var icon)) icon.Visibility = Visibility.Collapsed;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(image, "AttachmentPreview" + index);
    }

    /// <summary>
    /// „Alle speichern“: legt alle Anhänge der Mail in einen Ordner. Der Ordner wird beim ersten Mal gewählt und
    /// gemerkt; über den Pfeil lässt sich ein anderer wählen.
    /// </summary>
    private FrameworkElement SaveAllButton(MessageDetail detail)
    {
        var many = detail.attachments.Count > 1;
        var label = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        label.Children.Add(new FontIcon { Glyph = "\uE74E", FontSize = 14 });
        label.Children.Add(new TextBlock { Text = many ? "Alle speichern" : "In Ordner speichern", FontSize = 13, VerticalAlignment = VerticalAlignment.Center });
        var other = new MenuFlyoutItem { Text = "Anderen Ordner wählen …", Icon = new FontIcon { Glyph = "\uE8B7" } };
        other.Click += async (_, _) => await SaveAllAsync(detail, choose: true);
        var menu = new MenuFlyout();
        menu.Items.Add(other);
        var button = new SplitButton { Content = label, Flyout = menu, Padding = new Thickness(12, 8, 12, 8), CornerRadius = new CornerRadius(10), VerticalAlignment = VerticalAlignment.Bottom };
        var folder = AttachmentActions.RememberedFolder();
        ToolTipService.SetToolTip(button, folder == null ? "Alle Anhänge in einen Ordner speichern, den du wählst." : $"Alle Anhänge speichern in „{folder}“. Pfeil: anderen Ordner wählen.");
        button.Click += async (_, _) => await SaveAllAsync(detail, choose: false);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(button, "AttachmentsSaveAll");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, many ? "Alle speichern" : "In Ordner speichern");
        return button;
    }

    private async Task SaveAllAsync(MessageDetail detail, bool choose)
    {
        await AttachmentActions.SaveAllAsync(XamlRoot, ActualTheme, detail.id, detail.attachments.Select(a => a.name).ToList(), Tell, choose);
        if (_detail?.id == detail.id) BuildAttachments(detail);
    }

    private static bool IsPicture(Attachment attachment)
    {
        if (attachment.mimeType.StartsWith("image/", StringComparison.OrdinalIgnoreCase) && !attachment.mimeType.Contains("svg", StringComparison.OrdinalIgnoreCase)) return true;
        return System.IO.Path.GetExtension(attachment.name).ToLowerInvariant() is ".png" or ".jpg" or ".jpeg" or ".gif" or ".bmp" or ".webp";
    }

    /// <summary>
    /// Bilder aus den Anhängen direkt in der Mail zeigen (höchstens zwölf): kleine Vorschau, ein Klick öffnet das
    /// Bild im Vollbild mit Zoom. Lässt sich ein Bild nicht lesen, fehlt nur seine Vorschau.
    /// </summary>
    private List<ImageViewer.Picture> _pictures = new();
    private List<int> _pictureIndexes = new();

    /// <summary>Die erste Seite eines PDFs als kleines Bild, für die Vorschau-Kachel. Null, wenn es sich nicht zeichnen lässt.</summary>
    private static async Task<Microsoft.UI.Xaml.Media.Imaging.BitmapImage?> PdfPreviewAsync(byte[] data)
    {
        try
        {
            var source = new Windows.Storage.Streams.InMemoryRandomAccessStream();
            await source.WriteAsync(System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions.AsBuffer(data));
            source.Seek(0);
            var document = await Windows.Data.Pdf.PdfDocument.LoadFromStreamAsync(source);
            if (document.PageCount == 0) return null;
            using var page = document.GetPage(0);
            var rendered = new Windows.Storage.Streams.InMemoryRandomAccessStream();
            await page.RenderToStreamAsync(rendered, new Windows.Data.Pdf.PdfPageRenderOptions { DestinationWidth = 420 });
            rendered.Seek(0);
            var bitmap = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage();
            await bitmap.SetSourceAsync(rendered);
            return bitmap;
        }
        catch (Exception ex)
        {
            Log.Write("PDF-Vorschau: " + ex.Message);
            return null;
        }
    }

    /// <summary>Vorschau-Kacheln für PDFs: die erste Seite, ein Klick öffnet das PDF in Mail42.</summary>
    private async Task AddPdfPreviewsAsync(MessageDetail detail)
    {
        var indexes = Enumerable.Range(0, detail.attachments.Count)
            .Where(i => PdfViewer.IsPdf(detail.attachments[i].name, detail.attachments[i].mimeType)).Take(4).ToList();
        foreach (var index in indexes)
        {
            try
            {
                var data = await AppCore.Run(en => en.Attachment(detail.id, (uint)index));
                if (_detail?.id != detail.id) return;
                if (data.data.Length == 0 || data.data.Length > 20 * 1024 * 1024) continue;
                var preview = await PdfPreviewAsync(data.data);
                if (preview == null || _detail?.id != detail.id) continue;
                ShowTilePreview(index, preview);
            }
            catch (Exception ex)
            {
                Log.Write("PDF-Vorschau: " + ex.Message);
            }
        }
    }

    private async Task BuildPicturesAsync(MessageDetail detail)
    {
        _pictures = new();
        _pictureIndexes = new();
        await BuildPictureTilesAsync(detail);
        if (_detail?.id == detail.id) await AddPdfPreviewsAsync(detail);
    }

    private async Task BuildPictureTilesAsync(MessageDetail detail)
    {
        var indexes = Enumerable.Range(0, detail.attachments.Count).Where(i => IsPicture(detail.attachments[i])).Take(12).ToList();
        if (indexes.Count == 0) return;
        var pictures = new List<ImageViewer.Picture>();
        foreach (var index in indexes)
        {
            try
            {
                var data = await AppCore.Run(en => en.Attachment(detail.id, (uint)index));
                if (_detail?.id != detail.id) return; // inzwischen eine andere Mail
                if (data.data.Length == 0 || data.data.Length > 20 * 1024 * 1024) continue;
                var stream = new Windows.Storage.Streams.InMemoryRandomAccessStream();
                await stream.WriteAsync(System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions.AsBuffer(data.data));
                stream.Seek(0);
                var bitmap = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage();
                await bitmap.SetSourceAsync(stream);
                if (_detail?.id != detail.id) return;
                var at = index;
                pictures.Add(new ImageViewer.Picture(detail.attachments[index].name, bitmap, () => SaveAttachmentAsync(at)));
                _pictureIndexes.Add(index);
            }
            catch (Exception ex)
            {
                Log.Write("Bildvorschau: " + ex.Message);
            }
        }
        if (pictures.Count == 0 || _detail?.id != detail.id) return;
        _pictures = pictures;
        for (var i = 0; i < pictures.Count && i < _pictureIndexes.Count; i++) ShowTilePreview(_pictureIndexes[i], pictures[i].Source);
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
        var info = _detail.attachments[index];
        await AttachmentActions.OpenAsync(XamlRoot, ActualTheme, _detail.id, index, info.name, info.mimeType, Tell);
    }

    /// <summary>Anhang an einem selbst gewählten Ort speichern. Klappt die Auswahl nicht, landet er in „Downloads“.</summary>
    public async Task SaveAttachmentAsync(int index)
    {
        if (_detail == null || index < 0 || index >= _detail.attachments.Count) return;
        await AttachmentActions.SaveAsync(XamlRoot, ActualTheme, _detail.id, index, _detail.attachments[index].name, Tell);
    }
}
