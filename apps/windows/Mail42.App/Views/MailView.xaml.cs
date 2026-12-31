using Mail42.Core;
using Mail42.Services;
using Mail42.ViewModels;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Data;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using CoreVirtualKeyStates = Windows.UI.Core.CoreVirtualKeyStates;
using VirtualKey = Windows.System.VirtualKey;

namespace Mail42.Views;

/// <summary>Postfachansicht: Liste links, Lesebereich rechts (wie Mac Mail).</summary>
public sealed partial class MailView : UserControl
{
    private readonly DispatcherQueueTimer _markReadDelay;
    private string _key = "all-inboxes";
    private string? _search;
    // Ein Postfach öffnet immer auf „Alle“ (Kai, 2026-12-05), nie auf einem gemerkten Filter.
    private string _filter = "everything";
    private bool _everythingPaused;
    private List<MessageItem> _all = new();
    private List<MessageItem> _items = new();
    private string _sort = "newest";
    private int _loadVersion;
    private bool _restoring; // Auswahl wird gerade vom Programm gesetzt, nicht vom Menschen
    private bool _fadeNext; // die nächste neu aufgebaute Liste blendet weich ein

    public MailView()
    {
        InitializeComponent();
        Loaded += (_, _) =>
        {
            FilingService.Changed += ShowFilingHint;
            ShowFilingHint();
        };
        Unloaded += (_, _) => FilingService.Changed -= ShowFilingHint;
        // Rechtsklick auf den Reiter „Angeheftet“: lösen, dann stehen die Mails wieder unter „Alle“.
        var unpinTab = new MenuFlyoutItem { Text = "Reiter lösen", Icon = new FontIcon { Glyph = "\uE77A" } };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(unpinTab, "ChipPinnedOff");
        unpinTab.Click += (_, _) =>
        {
            SetPinnedTab(false);
            ShowItems(Selected.Select(i => i.Id).ToHashSet());
        };
        var tabMenu = new MenuFlyout();
        tabMenu.Items.Add(unpinTab);
        ChipPinned.ContextFlyout = tabMenu;
        // Gemerkte Breite der Liste wiederherstellen (sonst Standard aus den Design-Werten).
        var width = ThemeService.Light.metrics.listWidth;
        if (double.TryParse(AppCore.Engine.UiState("list_width"), System.Globalization.NumberStyles.Float,
                System.Globalization.CultureInfo.InvariantCulture, out var saved) && saved >= MinListWidth)
        {
            width = saved;
        }
        _preferredListWidth = width;
        ListColumn.Width = new GridLength(width);
        if (double.TryParse(AppCore.Engine.UiState("list_height"), System.Globalization.NumberStyles.Float,
                System.Globalization.CultureInfo.InvariantCulture, out var savedHeight) && savedHeight >= MinListHeight)
        {
            _preferredListHeight = savedHeight;
        }
        ApplyReadingPane(AppCore.Engine.UiState("reading_pane") == "bottom");
        // „Morgen 1 Termin“ und „N ungelesen“ teilen sich den Platz: Steht der Hinweis da, tritt die Zahl zurück.
        TomorrowHint.RegisterPropertyChangedCallback(VisibilityProperty, (_, _) =>
            CountLabel.Visibility = TomorrowHint.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible);
        // Fenster schmaler oder breiter: Wunschbreite bleibt, wird nur vorübergehend begrenzt.
        SizeChanged += (_, _) => { ApplyListWidth(); ApplyListHeight(); };

        // Wie in Mac Mail: Nach kurzem Lesen gilt die Mail als gelesen.
        _markReadDelay = DispatcherQueue.CreateTimer();
        _markReadDelay.Interval = TimeSpan.FromMilliseconds(600);
        _markReadDelay.IsRepeating = false;
        _markReadDelay.Tick += async (_, _) => await MarkSelectedReadAsync();

        _sort = AppCore.Engine.UiState("sort") is { Length: > 0 } saved_sort ? saved_sort : "newest";
        (_sort switch { "oldest" => SortOldest, "sender" => SortSender, "subject" => SortSubject, _ => SortNewest }).IsChecked = true;
        _threads = AppCore.Engine.UiState("threads") == "1";
        ThreadsToggle.IsChecked = _threads;
        FocusToggle.IsChecked = AppCore.Engine.UiState("focus") != "0";
        MessageItem.Compact = ThemeService.Settings.density == Density.Compact;
        MessageItem.Medium = ThemeService.Settings.density == Density.Medium;
        WeekGroups = AppCore.Engine.UiState("week_groups") != "0";
        MessageItem.RowLines = int.TryParse(AppCore.Engine.UiState("row_lines"), out var rowLines) && rowLines is >= 0 and <= 2 ? rowLines : 0;
        AiList = AppCore.Engine.UiState("ai_list") != "0";
        if (ClosedWeeks.Count == 0) ClosedWeeks.AddRange(AppCore.Engine.UiState("weeks_closed").Split(',', StringSplitOptions.RemoveEmptyEntries));
        MessageItem.PreviewLineCount = int.TryParse(AppCore.Engine.UiState("preview_lines"), out var lines) && lines is >= 0 and <= 3 ? lines : 1;
        (MessageItem.PreviewLineCount switch { 0 => Preview0, 2 => Preview2, 3 => Preview3, _ => Preview1 }).IsChecked = true;
        // Auch dann mithören, wenn die Zeile den Druck schon selbst verarbeitet hat.
        List.AddHandler(PointerPressedEvent, new PointerEventHandler(List_PointerPressed), true);
        Reader.ActionRequested += (action, anchor) => _ = RunActionAsync(action, anchor);
        Loaded += (_, _) => BuildChips();
        // Die Zeilen sollen beim Neuaufbau nicht einzeln hereinspringen (das wirkt wie ein Blitzen).
        List.ItemContainerTransitions = new Microsoft.UI.Xaml.Media.Animation.TransitionCollection();
    }

    /// <summary>Der rote Punkt einer markierten Mail pulsiert sanft (im seriösen Modus steht er still).</summary>
    // Kai 19.12.2026 (Ruckeln beim Blättern): Der rote Punkt pulsiert nur an markierten Mails. Früher lief an jeder
    // sichtbaren Zeile eine Endlos-Animation (auch unsichtbar), das ließ die Liste ständig neu zeichnen.
    private readonly List<WeakReference<FrameworkElement>> _markDots = new();

    private void MarkDot_DataContextChanged(FrameworkElement sender, DataContextChangedEventArgs args)
    {
        if (!_markDots.Any(w => w.TryGetTarget(out var d) && d == sender))
        {
            _markDots.RemoveAll(w => !w.TryGetTarget(out _));
            _markDots.Add(new WeakReference<FrameworkElement>(sender));
        }
        SetPulse(sender, args.NewValue is MessageItem { Checked: true });
    }

    private void UpdatePulses()
    {
        foreach (var weak in _markDots)
            if (weak.TryGetTarget(out var dot)) SetPulse(dot, dot.DataContext is MessageItem { Checked: true });
    }

    private static void SetPulse(UIElement dot, bool on)
    {
        var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(dot);
        if (!on || !Ui.Playful)
        {
            visual.StopAnimation("Opacity");
            visual.Opacity = 1f;
            return;
        }
        var pulse = visual.Compositor.CreateScalarKeyFrameAnimation();
        pulse.InsertKeyFrame(0f, 1f);
        pulse.InsertKeyFrame(0.5f, 0.45f);
        pulse.InsertKeyFrame(1f, 1f);
        pulse.Duration = TimeSpan.FromMilliseconds(1400);
        pulse.IterationBehavior = Microsoft.UI.Composition.AnimationIterationBehavior.Forever;
        visual.StartAnimation("Opacity", pulse);
    }

    /// <summary>Postfach zeigen. <paramref name="search"/> kommt aus dem Suchfeld der Titelleiste.</summary>
    public async Task LoadAsync(string key, long selectMessage = 0, string? search = null)
    {
        var other = key != _key;
        _ = ShowTomorrowAsync(key);
        if (other)
        {
            _fadeNext = true;
            _filter = "everything";
            UpdateChips();
            _hereSearch = null;
        }
        _key = key;
        _search = string.IsNullOrWhiteSpace(search) ? null : search.Trim();
        // Läuft eine Suche „Hier“ im Ordner, gilt sie weiter (z. B. nach einem Abgleich).
        if (_search == null && key != "everything" && _hereSearch != null) _search = _hereSearch;
        if (_search == null) ClearSearchFilters();
        SearchFilters.Visibility = SearchScope.Visibility = Ui.Visible(_search != null);
        UpdateSearchFilters();
        var title = await AppCore.Run(e => e.MailboxTitle(key));
        MailboxTitle.Text = title;
        _title = title;
        UpdateSearchPlaceholder();
        // Anderes Postfach: Auswahl nicht mitnehmen und die Liste auf jeden Fall neu aufbauen.
        await RefreshAsync(selectMessage, replaceSelection: other, rebuild: other);
    }

    // ---------- Suche „Hier“ (Kai 15.12.2026: nur noch das Feld oben in der schwarzen Leiste) ----------

    /// <summary>Suchtext der Suche „Hier“ im offenen Ordner, null ohne Suche.</summary>
    private string? _hereSearch;

    /// <summary>Gilt die Suche oben für alle Konten („Überall“, Standard) oder nur für den offenen Ordner („Hier“)?</summary>
    public bool SearchEverywhere => _searchEverywhere;

    /// <summary>Hier · Überall wurde gewechselt; das Fenster wiederholt die Suche im neuen Bereich.</summary>
    public event Action? ScopeChanged;

    /// <summary>Schon beim Klick ins Suchfeld oben steht die Wahl „Hier · Überall“ da, noch vor dem Tippen.</summary>
    public void ShowSearchScope(bool on)
    {
        if (on)
        {
            UpdateSearchFilters();
            SearchScope.Visibility = Visibility.Visible;
            return;
        }
        if (_search != null) return;
        if (XamlRoot != null && FocusManager.GetFocusedElement(XamlRoot) is DependencyObject focused && Inside(focused, SearchScope)) return;
        SearchScope.Visibility = Visibility.Collapsed;
    }

    private static bool Inside(DependencyObject? element, DependencyObject parent)
    {
        for (; element != null; element = Microsoft.UI.Xaml.Media.VisualTreeHelper.GetParent(element))
            if (element == parent) return true;
        return false;
    }

    /// <summary>Im offenen Ordner suchen („Hier“), schon beim Tippen; leerer Text beendet die Suche.</summary>
    public async Task SearchHereAsync(string? text)
    {
        if (_key == "everything") return;
        text = string.IsNullOrWhiteSpace(text) ? null : text.Trim();
        if (text == _hereSearch && text == _search) return;
        _hereSearch = text;
        _search = text;
        if (_search == null) ClearSearchFilters();
        SearchFilters.Visibility = Ui.Visible(_search != null);
        if (_search != null) SearchScope.Visibility = Visibility.Visible;
        UpdateSearchFilters();
        await RefreshAsync(replaceSelection: true, rebuild: true);
        if (_search != null) _ = SearchServerLaterAsync(_search);
    }

    /// <summary>
    /// Nach kurzer Pause auch auf den Mailservern suchen (ältere Mails, deren Text Mail42 nicht gespeichert hat).
    /// Kommt etwas dazu und steht dieselbe Suche noch da, wird die Liste neu gezeigt.
    /// </summary>
    private async Task SearchServerLaterAsync(string text)
    {
        await Task.Delay(1200);
        if (_search != text) return;
        try
        {
            var found = await AppCore.Run(e => e.SearchServer(text));
            if (found > 0 && _search == text) await RefreshAsync(replaceSelection: false, rebuild: true);
        }
        catch (Exception ex)
        {
            Log.Write("Suche auf dem Server: " + ex.Message);
        }
    }

    /// <summary>Die ausgewählten Mails in der Reihenfolge der Liste.</summary>
    private List<MessageItem> Selected
    {
        get
        {
            var chosen = List.SelectedItems.OfType<MessageItem>().ToHashSet();
            return chosen.Count == 0 ? new List<MessageItem>() : _items.Where(chosen.Contains).ToList();
        }
    }

    /// <summary>
    /// Liste neu laden. Die Auswahl bleibt, außer es wird eine bestimmte Mail verlangt
    /// (<paramref name="selectMessage"/>) oder die Auswahl soll ersetzt werden.
    /// </summary>
    /// <summary>Die KI wurde ein- oder ausgeschaltet: die Helfer an der offenen Mail anpassen.</summary>
    public void RefreshSmart()
    {
        Reader.RefreshSmart();
        _ = LoadAiLinesAsync();
    }

    public async Task RefreshAsync(long selectMessage = 0, bool replaceSelection = false, bool rebuild = false)
    {
        var version = ++_loadVersion;
        var search = SearchWithFilters();
        var key = SearchKey(search);
        try
        {
            // Tempo (Kai 14.12.2026): Neues Postfach oder neue Suche zeigt erst die neuesten 200 sofort,
            // die ganze Liste kommt gleich danach. Beim Auffrischen derselben Liste nicht.
            if (rebuild)
            {
                var first = await AppCore.Run(e => e.MessagesFirst(key, search, 200));
                if (version != _loadVersion) return;
                var firstKeep = selectMessage != 0 || replaceSelection
                    ? new HashSet<long> { selectMessage }
                    : Selected.Select(i => i.Id).ToHashSet();
                var darkFirst = ActualTheme == ElementTheme.Dark;
                _all = first.Select(r => new MessageItem(r, darkFirst)).ToList();
                ShowItems(firstKeep);
                if (_fadeNext) Ui.FadeIn(List, 220);
                _fadeNext = false;
                if (first.Count < 200) return; // alles schon da
                rebuild = false;
            }
            var rows = await AppCore.Run(e => e.Messages(key, search));
            if (version != _loadVersion) return; // inzwischen neuere Anfrage
            var keep = selectMessage != 0 || replaceSelection
                ? new HashSet<long> { selectMessage }
                : Selected.Select(i => i.Id).ToHashSet();
            // Hat sich nichts geändert (häufig nach einem Abgleich), bleibt die Liste, wie sie ist:
            // kein Flackern, die Stelle beim Blättern bleibt erhalten.
            var same = !rebuild && rows.Count == _all.Count && rows.Zip(_all).All(p => SameRow(p.First, p.Second));
            if (same)
            {
                if (!keep.SetEquals(Selected.Select(i => i.Id))) SelectIds(keep);
                return;
            }
            var dark = ActualTheme == ElementTheme.Dark;
            _all = rows.Select(r => new MessageItem(r, dark)).ToList();
            ShowItems(keep);
            // Anderes Postfach: Die Liste blendet weich ein, statt aufzublitzen.
            if (_fadeNext) Ui.FadeIn(List, 220);
            _fadeNext = false;
        }
        catch (Exception ex)
        {
            Log.Write("Liste: " + ex);
            CountLabel.Text = ex.Message;
        }
    }

    private static bool SameRow(MessageRow row, MessageItem item) =>
        row.id == item.Id && row.unread == item.Unread && row.flagged == item.Flagged && row.answered == item.Row.answered
        && row.section == item.Row.section && row.pinned == item.Row.pinned && row.dateLabel == item.Row.dateLabel && row.important == item.Row.important && row.bulk == item.Row.bulk
        && row.categories.Select(c => c.name).SequenceEqual(item.Row.categories.Select(c => c.name))
        && row.workState == item.Row.workState && row.handler == item.Row.handler && row.handledByMe == item.Row.handledByMe;

    /// <summary>Reiter „Fokus“ zeigen (UiState tab_focus, wie Android).</summary>
    public static bool FocusTabOn { get; set; } = Read("tab_focus");

    /// <summary>Reiter „Sonstige“ zeigen (UiState tab_other).</summary>
    public static bool OtherTabOn { get; set; } = Read("tab_other");

    /// <summary>
    /// Reiter „Angeheftet“ fest eingeblendet (UiState tab_pins enthält „f:PINNED“, wie Android).
    /// Dann stehen angeheftete Mails nur dort und nicht mehr unter „Alle“ und „Fokus“.
    /// </summary>
    public static bool PinnedTabOn { get; private set; } = ReadPins().Contains("f:PINNED");

    private static List<string> ReadPins()
    {
        try
        {
            return AppCore.Engine.UiState("tab_pins").Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).ToList();
        }
        catch
        {
            return new List<string>();
        }
    }

    public static void SetPinnedTab(bool on)
    {
        var pins = ReadPins();
        pins.Remove("f:PINNED");
        if (on) pins.Add("f:PINNED");
        PinnedTabOn = on;
        try
        {
            AppCore.Engine.SetUiState("tab_pins", string.Join(",", pins));
        }
        catch (Exception ex)
        {
            Log.Write("Reiter Angeheftet: " + ex.Message);
        }
    }

    private static bool Read(string key)
    {
        try
        {
            return AppCore.Engine.UiState(key) != "0";
        }
        catch
        {
            return true;
        }
    }

    /// <summary>Liste nach dem gewählten Filter (Alle, Ungelesen, Wichtig) und in Gruppen anzeigen.</summary>
    private void ShowItems(ICollection<long> keep)
    {
        // Fokus-Posteingang: Der Kern kennzeichnet Newsletter und Werbung, sie liegen unter „Sonstige“.
        var other = _all.Count(i => i.Row.bulk);
        if (_filter is "other" or "everything" && other == 0)
        {
            // Ohne Newsletter gibt es nur „Alle“. Kommen wieder welche dazu (z. B. nach „Rückgängig“), gilt wieder „Alle“ statt „Fokus“.
            _everythingPaused = _filter == "everything";
            _filter = "all";
        }
        else if (_everythingPaused && other > 0)
        {
            if (_filter == "all") _filter = "everything";
            _everythingPaused = false;
        }
        // Kai 13.12.2026: Fokus und Sonstige lassen sich im Filter-Editor ausblenden, nur „Alle“ bleibt immer.
        var focusOn = FocusTabOn;
        var otherOn = OtherTabOn;
        if (other > 0 && !focusOn && _filter == "all") _filter = "everything";
        if (other > 0 && !otherOn && _filter == "other") _filter = "everything";
        var apart = PinnedTabOn && !(_search != null && _searchEverywhere);
        if (!PinnedTabOn && _filter == "pinned") _filter = other > 0 ? "everything" : "all";
        ChipPinned.Visibility = Ui.Visible(PinnedTabOn);
        ChipEverything.Visibility = Ui.Visible(other > 0);
        ChipAll.Visibility = Ui.Visible(other == 0 || focusOn);
        ChipOther.Visibility = Ui.Visible(other > 0 && otherOn);
        ChipOther.Content = other > 0 ? $"Sonstige {other}" : "Sonstige";
        ChipAll.Content = other > 0 ? "Fokus" : "Alle";
        UpdateChips();
        _items = _filter switch
        {
            "unread" => _all.Where(i => i.Unread).ToList(),
            "important" => _all.Where(i => i.Row.important).ToList(),
            "other" => _all.Where(i => i.Row.bulk).ToList(),
            "pinned" => _all.Where(i => i.Pinned).ToList(),
            "everything" => _all.Where(i => !(apart && i.Pinned)).ToList(),
            { } chip when chip.StartsWith("chip:") => _all.Where(i => i.Row.chips.Contains(chip[5..])).ToList(),
            _ => (other > 0 ? _all.Where(i => !i.Row.bulk) : _all).Where(i => !(apart && i.Pinned)).ToList(),
        };
        // Der Kern liefert die Zeilen nach Gruppen und neueste zuerst. Andere Reihenfolgen entstehen hier.
        Func<MessageItem, string> section = i => i.Row.section;
        // Nur „Fokus“ teilt in Wichtig, Datum und Newsletter. „Alle“, „Ungelesen“ und „Wichtig“ zeigen jede Mail
        // schlicht nach Datum (Heute, Gestern, Diese Woche, Früher), wie auf dem Mac und unter Android.
        if ((_filter is "everything" or "unread" or "important" || _filter.StartsWith("chip:")) && _items.Any(i => FocusSections.Contains(i.Row.section)))
        {
            // Angeheftete bleiben oben, darunter alles nach Datum.
            _items = _items.OrderByDescending(i => i.Pinned).ThenByDescending(i => i.Row.timestamp).ToList();
            // Leise Wochen-Überschriften wie im Leitstand (abschaltbar): Angeheftete stehen ohne Überschrift oben,
            // die orange Nadel zeigt sie. Ohne Wochen gibt es gar keine Überschriften, das Datum steht in der Zeile.
            if (WeekGroups) section = i => i.Pinned ? string.Empty : WeekSection(i.Row.timestamp);
            else section = _ => string.Empty;
        }
        switch (_sort)
        {
            case "oldest":
                _items = _items.AsEnumerable().Reverse().OrderByDescending(i => i.Pinned).ToList();
                break;
            case "sender":
                _items = _items.OrderBy(i => i.Sender, StringComparer.CurrentCultureIgnoreCase).ThenByDescending(i => i.Row.timestamp).ToList();
                section = i => i.Sender;
                break;
            case "subject":
                _items = _items.OrderBy(i => PlainSubject(i.Subject), StringComparer.CurrentCultureIgnoreCase).ThenByDescending(i => i.Row.timestamp).ToList();
                section = _ => string.Empty;
                break;
        }
        if (_threads && _sort is "newest" or "oldest")
        {
            _items = ArrangeThreads(_items, section, out section);
        }
        else
        {
            foreach (var item in _all) item.SetThread(0, false);
        }
        var groups = new List<MessageGroup>();
        var perSection = _items.GroupBy(section).ToDictionary(g => g.Key, g => g.Count());
        var shown = new List<MessageItem>();
        foreach (var item in _items)
        {
            var key = section(item);
            if (groups.Count == 0 || groups[^1].Key != key)
            {
                var week = key.StartsWith("W:") && key.Contains('|') ? key[2..key.IndexOf('|')] : string.Empty;
                groups.Add(new MessageGroup(key, perSection[key], week.Length > 0 && ClosedWeeks.Contains(week)));
            }
            // Eingeklappte Woche: Nur die Überschrift bleibt stehen.
            if (groups[^1].Closed) continue;
            groups[^1].Add(item);
            shown.Add(item);
        }
        _items = shown;
        PreloadSoon();
        _ = LoadAiLinesAsync();
        _restoring = true;
        try
        {
            List.ItemsSource = new CollectionViewSource { IsSourceGrouped = true, Source = groups }.View;
            RestoreFolded();
        }
        finally
        {
            _restoring = false;
        }

        var unread = _all.Count(i => i.Unread);
        CountLabel.Text = _search != null
            ? (_all.Count == 1 ? "1 Treffer" : $"{_all.Count} Treffer")
            : unread > 0 ? $"{unread} ungelesen" : string.Empty;
        EmptyLabel.Text = _search != null ? "Keine Treffer"
            : _filter == "unread" ? "Alles gelesen"
            : _filter == "important" ? "Nichts Wichtiges"
            : _filter == "pinned" ? "Nichts angeheftet"
            : "Keine Nachrichten";
        EmptyLabel.Visibility = Ui.Visible(groups.Count == 0);
        SelectIds(keep);
    }

    /// <summary>Mailliste nach Wochen gruppieren (UiState „week_groups“, Standard an; auf allen Plattformen gleich).</summary>
    public static bool WeekGroups { get; set; } = true;

    /// <summary>Eingeklappte Wochen (Schlüssel wie „2026-47“), gemerkt in UiState „weeks_closed“.</summary>
    private static readonly List<string> ClosedWeeks = new();

    /// <summary>„W:2026-48|Diese Woche“: Schlüssel der Woche (ISO) und die leise Überschrift dazu.</summary>
    private static string WeekSection(long timestamp)
    {
        var day = DateTimeOffset.FromUnixTimeSeconds(timestamp).LocalDateTime.Date;
        var monday = day.AddDays(-(((int)day.DayOfWeek + 6) % 7));
        var today = DateTime.Today;
        var thisMonday = today.AddDays(-(((int)today.DayOfWeek + 6) % 7));
        var number = System.Globalization.ISOWeek.GetWeekOfYear(day);
        var key = $"{System.Globalization.ISOWeek.GetYear(day)}-{number}";
        var weeksAgo = (int)Math.Round((thisMonday - monday).TotalDays / 7);
        string label;
        if (weeksAgo <= 0) label = "Diese Woche";
        else if (weeksAgo == 1) label = "Letzte Woche";
        else
        {
            var german = System.Globalization.CultureInfo.GetCultureInfo("de-DE");
            var sunday = monday.AddDays(6);
            var from = monday.Month == sunday.Month ? $"{monday.Day}." : monday.ToString("d. MMM", german);
            label = $"KW {number} · {from}–{sunday.ToString("d. MMM", german)}" + (monday.Year != today.Year ? " " + monday.Year : string.Empty);
        }
        return $"W:{key}|{label}";
    }

    private void WeekHeader_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: string week } || week.Length == 0) return;
        if (!ClosedWeeks.Remove(week)) ClosedWeeks.Add(week);
        while (ClosedWeeks.Count > 60) ClosedWeeks.RemoveAt(0);
        var value = string.Join(",", ClosedWeeks);
        _ = AppCore.Run(en => en.SetUiState("weeks_closed", value));
        ShowItems(Selected.Select(i => i.Id).ToHashSet());
    }

    /// <summary>Liste mit KI vereinfachen (UiState „ai_list“, Standard an, Schalter in den Pro-Einstellungen).</summary>
    public static bool AiList { get; set; } = true;

    private int _aiLinesVersion;

    /// <summary>
    /// Statt der Vorschau eine kurze Einordnung der KI, wie im Leitstand. Gemerkte Zeilen kommen sofort; für die
    /// obersten Mails ohne Zeile fragt der Kern die KI in wenigen Sammelaufrufen. Ohne KI bleibt die Vorschau.
    /// </summary>
    private async Task LoadAiLinesAsync()
    {
        var version = ++_aiLinesVersion;
        try
        {
            if (!AiList || !ThemeService.Settings.aiEnabled)
            {
                foreach (var item in _all) item.SetAiLine(string.Empty);
                return;
            }
            var top = _items.Take(60).ToList();
            if (top.Count == 0) return;
            var byId = top.ToDictionary(i => i.Id);
            void Apply(List<ListLine> lines)
            {
                foreach (var line in lines)
                {
                    if (byId.TryGetValue(line.id, out var item)) item.SetAiLine(line.text);
                }
            }
            var ids = top.Select(i => i.Id).ToList();
            var known = await AppCore.Run(en => en.AiListLines(ids, false));
            if (version != _aiLinesVersion) return;
            Apply(known);
            var have = known.Select(l => l.id).ToHashSet();
            var missing = ids.Where(id => !have.Contains(id)).ToList();
            for (var round = 0; round < 3 && missing.Count > 0; round++)
            {
                var batch = missing.Take(20).ToList();
                missing = missing.Skip(20).ToList();
                var got = await AppCore.Run(en => en.AiListLines(batch, true));
                if (version != _aiLinesVersion) return;
                if (got.Count == 0) break;
                Apply(got);
            }
        }
        catch (Exception ex)
        {
            Log.Write("KI-Zeilen der Liste: " + ex.Message);
        }
    }

    private static readonly HashSet<string> FocusSections = new() { "Wichtig", "Newsletter und Werbung", "Braucht dich", "Alles andere" };

    /// <summary>Wie format::date_group im Kern.</summary>
    private static string DateGroup(long timestamp)
    {
        var day = DateTimeOffset.FromUnixTimeSeconds(timestamp).ToLocalTime().Date;
        var days = (DateTime.Now.Date - day).Days;
        return days <= 0 ? "Heute" : days == 1 ? "Gestern" : days <= 6 ? "Diese Woche" : "Früher";
    }

    /// <summary>Genau diese Mails auswählen (soweit sie in der Liste stehen) und den Lesebereich nachziehen.</summary>
    private void SelectIds(ICollection<long> ids)
    {
        var wanted = ids.Count == 0 ? new List<MessageItem>() : _items.Where(i => ids.Contains(i.Id)).ToList();
        _restoring = true;
        try
        {
            List.SelectedItems.Clear();
            foreach (var item in wanted) List.SelectedItems.Add(item);
        }
        finally
        {
            _restoring = false;
        }
        if (wanted.Count > 0) List.ScrollIntoView(wanted[0]);
        _ = ApplySelectionAsync();
    }

    /// <summary>Lesebereich an die Auswahl anpassen: keine, eine oder mehrere Mails.</summary>
    private long _lastSelect;
    private int _selectTurn;

    private async Task ApplySelectionAsync()
    {
        _markReadDelay.Stop();
        UpdateSelectionUi();
        var items = Selected;
        if (items.Count == 0)
        {
            Reader.Clear();
            return;
        }
        if (items.Count > 1)
        {
            Reader.ShowSelection(items.Count, items.Any(i => i.Unread), items.All(i => i.Flagged));
            return;
        }
        var item = items[0];
        if (item.Id == Reader.CurrentId)
        {
            // Dieselbe Mail nach einem Abgleich: nicht neu laden, das würde flackern.
            Reader.Rebind(item);
            return;
        }
        // Kai 19.12.2026: Pfeiltaste gedrückt halten soll ruhig durch die Liste laufen. Kommt der nächste Schritt
        // schnell hinterher, lädt die Mail erst, wenn die Auswahl kurz stehen bleibt (wie Outlook).
        var now = Environment.TickCount64;
        var quick = now - _lastSelect < 160;
        _lastSelect = now;
        var turn = ++_selectTurn;
        if (quick)
        {
            await Task.Delay(140);
            if (turn != _selectTurn || Selected.Count != 1 || Selected[0] != item) return;
        }
        if (item.Unread) _markReadDelay.Start();
        await Reader.ShowAsync(item);
    }

    /// <summary>Betreff ohne „AW:“, „WG:“ und Ähnliches, damit ein Gespräch beim Sortieren zusammenbleibt.</summary>
    private static string PlainSubject(string subject)
    {
        var s = subject.TrimStart();
        while (true)
        {
            var cut = s.IndexOf(':');
            if (cut is < 2 or > 3) return s;
            var prefix = s[..cut].ToLowerInvariant();
            if (prefix is not ("aw" or "re" or "wg" or "fw" or "fwd")) return s;
            s = s[(cut + 1)..].TrimStart();
        }
    }


    /// <summary>Für die Bildschirmfotos: die erste Mail in einem eigenen Fenster öffnen.</summary>
    public void OpenFirstInWindow()
    {
        if (_items.Count > 0) MessageWindow.Show(this, _items[0]);
    }

    /// <summary>Die Mail, die gerade rechts offen ist (0 = keine).</summary>
    public long OpenMailId => Reader.CurrentId;

    /// <summary>Für die Bildschirmfotos: die offene Mail drucken.</summary>
    public Task PrintOpenMailAsync() => Reader.PrintAsync();

    /// <summary>Für die Bildschirmfotos: den ersten Anhang der offenen Mail öffnen.</summary>
    public Task OpenFirstAttachmentAsync() => Reader.OpenAttachmentAsync(0);

    /// <summary>„Alle auswählen“ über der Liste: markiert alle Mails, ein zweiter Klick hebt die Auswahl auf.</summary>
    private void SelectAll_Click(object sender, RoutedEventArgs e)
    {
        if (_items.Count > 0 && List.SelectedItems.Count == _items.Count) List.SelectedItems.Clear();
        else List.SelectAll();
    }

    private void ClearSelection_Click(object sender, RoutedEventArgs e) => List.SelectedItems.Clear();

    private bool _towelSelect;

    /// <summary>Das Handtuch vorn an einer Mail: nimmt sie zur Auswahl dazu oder wieder heraus, ohne die anderen zu verlieren.</summary>
    private void RowCheck_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.DataContext is not MessageItem item) return;
        var index = List.Items.IndexOf(item);
        if (index < 0) return;
        _towelSelect = true;
        var range = new Microsoft.UI.Xaml.Data.ItemIndexRange(index, 1);
        if (List.SelectedItems.Contains(item)) List.DeselectRange(range);
        else List.SelectRange(range);
    }

    /// <summary>Kompakte Liste: eine Mail auf- oder zuklappen, ohne die Auswahl zu ändern.</summary>
    private void RowExpand_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.DataContext is MessageItem item) item.Expanded = !item.Expanded;
    }

    /// <summary>Schnellaktionen an der Zeile: gelten für genau diese Mail, die Auswahl bleibt, wie sie ist.</summary>
    private async void RowQuick_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { DataContext: MessageItem item } button || button.Tag is not string action) return;
        await RunActionAsync(action, button, new List<MessageItem> { item });
    }

    private void Row_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.DataContext is MessageItem item) item.Hover = true;
    }

    private void Row_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.DataContext is MessageItem item) item.Hover = false;
    }

    /// <summary>Kreise an den Mails und die Zeile „Alle auswählen“ an die Auswahl anpassen.</summary>
    private void UpdateSelectionUi()
    {
        var selected = List.SelectedItems.OfType<MessageItem>().ToHashSet();
        var multi = selected.Count >= 2;
        // Eine einzelne Mail gilt nur dann als markiert, wenn sie über ihr Handtuch gewählt wurde (nicht beim Öffnen).
        if (selected.Count == 0) _towelSelect = false;
        var marked = multi || _towelSelect;
        foreach (var item in _items)
        {
            item.Checked = marked && selected.Contains(item);
            item.Marking = marked;
        }
        UpdatePulses();
        var all = _items.Count > 0 && selected.Count == _items.Count;
        SelectAllMark.Opacity = all ? 1 : 0;
        SelectAllLabel.Text = multi ? (selected.Count == 42 && Ui.Playful ? "42 markiert · die Antwort" : $"{selected.Count} markiert") : "Alle auswählen";
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(SelectAllButton, SelectAllLabel.Text);
        ShowMarking(marked && selected.Count > 0, selected.Count, all);
    }

    private bool _markingShown;

    /// <summary>Markier-Modus: oben nur X, „N markiert“, „Alle“; unten schwebt die Leiste mit den Aktionen herein.</summary>
    private void ShowMarking(bool on, int count, bool all)
    {
        MarkCount.Text = count == 42 && Ui.Playful ? "42 markiert · die Antwort" : $"{count} markiert";
        MarkAll.Content = all ? "Keine" : "Alle";
        if (on == _markingShown) return;
        _markingShown = on;
        MarkHeader.Visibility = Ui.Visible(on);
        ListHeader.Visibility = Ui.Visible(!on);
        List.Padding = new Thickness(8, 0, 8, on ? 84 : 12);
        if (!on)
        {
            // Kai 14.12.2026: kein harter Wechsel nach dem Löschen oder Verschieben, die Kopfzeile blendet weich ein.
            BulkBar.Visibility = Visibility.Collapsed;
            Ui.FadeIn(ListHeader, 300);
            return;
        }
        BulkBar.Visibility = Visibility.Visible;
        StyleBulkBar();
        Ui.FadeIn(MarkHeader, 160);
        if (!Ui.AnimationsEnabled) return;
        var board = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
        var rise = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
        {
            From = 90,
            To = 0,
            Duration = TimeSpan.FromMilliseconds(260),
            EasingFunction = new Microsoft.UI.Xaml.Media.Animation.CubicEase { EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut },
        };
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(rise, BulkBarMove);
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(rise, "Y");
        board.Children.Add(rise);
        board.Begin();
    }

    private bool _bulkShadow;

    /// <summary>
    /// Kai 13.12.2026: Die Leiste ist immer dunkelgrau wie die aufgeklappten Menüs (#18181B),
    /// helle Symbole und Schrift, Löschen rot; dazu ein weicher Schatten.
    /// </summary>
    private void StyleBulkBar()
    {
        if (_bulkShadow) return;
        _bulkShadow = true;
        try
        {
            var shadow = new ThemeShadow();
            shadow.Receivers.Add(List);
            BulkBar.Shadow = shadow;
            BulkBar.Translation = new System.Numerics.Vector3(0, 0, 40);
        }
        catch (Exception ex)
        {
            Log.Write("Schatten der Leiste: " + ex.Message);
        }
    }

    /// <summary>Knöpfe der schwebenden Leiste und ihres Menüs „Mehr“.</summary>
    private async void Bulk_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: string action } button) return;
        var items = Selected;
        if (items.Count == 0) return;
        var ids = items.Select(i => i.Id).ToList();
        try
        {
            switch (action)
            {
                case "archive":
                case "delete":
                    var flight = action == "delete" ? await CrumpleIntoAsync(items, BulkDeleteIcon) : await LettersIntoAsync(items, BulkArchiveIcon);
                    try
                    {
                        if (action == "delete") await RelocateAsync(items, en => en.DeleteMessages(ids));
                        else await RelocateAsync(items, en => en.ArchiveMessages(ids));
                    }
                    finally
                    {
                        flight?.Stop();
                        RestoreFolded();
                    }
                    break;
                case "move":
                    PopIcon(BulkMoveIcon, -8);
                    var targets = new MenuFlyout { Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.Top };
                    await AddMoveTargetsAsync(targets.Items, items, () => LettersIntoAsync(items, BulkMoveIcon));
                    if (targets.Items.Count > 0) targets.ShowAt(BulkMove);
                    break;
                case "forward":
                    await RunActionAsync("forward", null, items);
                    break;
                case "read":
                case "unread":
                    var read = action == "read";
                    _markReadDelay.Stop();
                    foreach (var i in items) i.Unread = !read;
                    UpdateReaderState();
                    await AppCore.Run(en => en.SetReadMany(ids, read));
                    App.Window?.PushChangesSoon();
                    App.Window?.SetUnreadCountsChanged();
                    App.Window?.ShowMessage(read ? $"{ids.Count} als gelesen markiert" : $"{ids.Count} als ungelesen markiert");
                    break;
                default:
                    await RunActionAsync(action, button);
                    break;
            }
        }
        catch (Exception ex)
        {
            Log.Write($"Leiste {action}: {ex}");
            App.Window?.ShowMessage(ex.Message);
        }
    }

    /// <summary>Das Zeichen im Knopf geht kurz auf (Papierkorb kippt den Deckel, Ordner öffnet sich).</summary>
    private static void PopIcon(FrameworkElement icon, double tilt)
    {
        if (!Ui.AnimationsEnabled || !Ui.Playful || icon.RenderTransform is not CompositeTransform t) return;
        var board = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
        void Add(string prop, double to)
        {
            var a = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
            {
                To = to,
                Duration = TimeSpan.FromMilliseconds(180),
                AutoReverse = true,
                EasingFunction = new Microsoft.UI.Xaml.Media.Animation.BackEase { EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut, Amplitude = 0.5 },
            };
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(a, t);
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(a, prop);
            board.Children.Add(a);
        }
        Add("ScaleX", 1.3);
        Add("ScaleY", 1.3);
        Add("Rotation", tilt);
        board.Begin();
    }

    private static Microsoft.UI.Xaml.Media.Animation.DoubleAnimation Anim(DependencyObject on, string prop, double? from, double to, int begin, int ms,
        Microsoft.UI.Xaml.Media.Animation.EasingFunctionBase? ease = null)
    {
        var a = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
        {
            To = to,
            BeginTime = TimeSpan.FromMilliseconds(begin),
            Duration = TimeSpan.FromMilliseconds(ms),
            EasingFunction = ease,
        };
        if (from.HasValue) a.From = from.Value;
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(a, on);
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(a, prop);
        return a;
    }

    /// <summary>Die Zeilen selbst falten sich zusammen und blenden aus (Stop setzt sie zurück, wiederverwendete Zeilen bleiben sichtbar).</summary>
    private List<FrameworkElement> FoldRows(List<MessageItem> items, Microsoft.UI.Xaml.Media.Animation.Storyboard board, double scaleX, double scaleY, int ms)
    {
        var rows = items.Select(i => List.ContainerFromItem(i) as FrameworkElement)
            .Where(c => c != null && c.ActualHeight > 0).Select(c => c!).Take(16).ToList();
        foreach (var row in rows)
        {
            if (row.RenderTransform is not CompositeTransform t)
            {
                t = new CompositeTransform();
                row.RenderTransform = t;
            }
            row.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
            var ease = new Microsoft.UI.Xaml.Media.Animation.CubicEase { EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseIn };
            board.Children.Add(Anim(t, "ScaleX", null, scaleX, 0, ms, ease));
            board.Children.Add(Anim(t, "ScaleY", null, scaleY, 0, ms, ease));
            board.Children.Add(Anim(row, "Opacity", null, 0, 0, ms));
        }
        return rows;
    }

    /// <summary>Ein Teil fliegt im Bogen von `from` zum Knopf, wird kleiner, dreht sich und verschwindet dort.</summary>
    private void FlyPiece(Microsoft.UI.Xaml.Media.Animation.Storyboard board, FrameworkElement piece, Windows.Foundation.Point from,
        Windows.Foundation.Point to, int begin, int ms, double spin, double startScale, double endScale)
    {
        var t = new CompositeTransform { TranslateX = from.X, TranslateY = from.Y, ScaleX = startScale, ScaleY = startScale };
        piece.RenderTransform = t;
        piece.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        piece.Opacity = 0;
        RowDust.Children.Add(piece);
        board.Children.Add(Anim(piece, "Opacity", 0, 1, begin, 90));
        board.Children.Add(Anim(t, "TranslateX", from.X, to.X, begin, ms, new Microsoft.UI.Xaml.Media.Animation.SineEase { EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseInOut }));
        // Bogen: erst etwas hoch, dann in den Knopf hinein.
        var arc = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimationUsingKeyFrames { BeginTime = TimeSpan.FromMilliseconds(begin) };
        var peak = Math.Min(from.Y, to.Y) - 60;
        arc.KeyFrames.Add(new Microsoft.UI.Xaml.Media.Animation.DiscreteDoubleKeyFrame { KeyTime = TimeSpan.Zero, Value = from.Y });
        arc.KeyFrames.Add(new Microsoft.UI.Xaml.Media.Animation.EasingDoubleKeyFrame
        {
            KeyTime = TimeSpan.FromMilliseconds(ms * 0.4),
            Value = peak,
            EasingFunction = new Microsoft.UI.Xaml.Media.Animation.QuadraticEase { EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut },
        });
        arc.KeyFrames.Add(new Microsoft.UI.Xaml.Media.Animation.EasingDoubleKeyFrame
        {
            KeyTime = TimeSpan.FromMilliseconds(ms),
            Value = to.Y,
            EasingFunction = new Microsoft.UI.Xaml.Media.Animation.QuadraticEase { EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseIn },
        });
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(arc, t);
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(arc, "TranslateY");
        board.Children.Add(arc);
        board.Children.Add(Anim(t, "Rotation", 0, spin, begin, ms));
        board.Children.Add(Anim(t, "ScaleX", startScale, endScale, begin, ms));
        board.Children.Add(Anim(t, "ScaleY", startScale, endScale, begin, ms));
        board.Children.Add(Anim(piece, "Opacity", 1, 0, begin + ms - 90, 90));
    }

    private Windows.Foundation.Point CenterIn(FrameworkElement e, double w, double h) =>
        e.TransformToVisual(RowDust).TransformPoint(new Windows.Foundation.Point(e.ActualWidth / 2 - w / 2, e.ActualHeight / 2 - h / 2));

    /// <summary>Ein zerknülltes Blatt: helle Kugel mit ein paar Knickfalten.</summary>
    private static FrameworkElement PaperBall()
    {
        var ball = new Grid { Width = 28, Height = 28 };
        ball.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse
        {
            Fill = new LinearGradientBrush
            {
                StartPoint = new Windows.Foundation.Point(0.2, 0.1),
                EndPoint = new Windows.Foundation.Point(0.9, 1),
                GradientStops =
                {
                    new GradientStop { Color = Microsoft.UI.ColorHelper.FromArgb(255, 0xFF, 0xFF, 0xFC), Offset = 0 },
                    new GradientStop { Color = Microsoft.UI.ColorHelper.FromArgb(255, 0xD8, 0xD3, 0xC8), Offset = 1 },
                },
            },
            Stroke = Ui.Brush("#A39C8E"),
            StrokeThickness = 1,
        });
        var creases = new Microsoft.UI.Xaml.Shapes.Path
        {
            Stroke = Ui.Brush("#9A9284"),
            StrokeThickness = 1,
            Data = (Geometry)Microsoft.UI.Xaml.Markup.XamlBindingHelper.ConvertValue(typeof(Geometry), "M6,10 L12,13 L10,19 M14,5 L16,12 L23,14 M12,13 L16,12 M16,21 L18,16 L23,18"),
        };
        ball.Children.Add(creases);
        return ball;
    }

    /// <summary>Ein kleiner Brief: Umschlag mit Klappe.</summary>
    private static FrameworkElement Letter()
    {
        var letter = new Grid { Width = 26, Height = 18 };
        letter.Children.Add(new Microsoft.UI.Xaml.Shapes.Rectangle
        {
            Fill = Ui.Brush("#FFFFFF"),
            Stroke = Ui.Brush("#8A8F98"),
            StrokeThickness = 1,
            RadiusX = 2.5,
            RadiusY = 2.5,
        });
        letter.Children.Add(new Microsoft.UI.Xaml.Shapes.Path
        {
            Stroke = Ui.Brush("#FF7A1A"),
            StrokeThickness = 1.3,
            Data = (Geometry)Microsoft.UI.Xaml.Markup.XamlBindingHelper.ConvertValue(typeof(Geometry), "M2,3 L13,10 L24,3"),
        });
        return letter;
    }

    /// <summary>
    /// Kai 13.12.2026, Löschen: Die Mails knüllen sich zusammen und fliegen als Papierkugeln in den Papierkorb,
    /// der Deckel kippt kurz. Langsamer als vorher, nur im Panik-Modus und wenn Animationen an sind.
    /// </summary>
    private async Task<Microsoft.UI.Xaml.Media.Animation.Storyboard?> CrumpleIntoAsync(List<MessageItem> items, FrameworkElement icon)
    {
        if (!Ui.AnimationsEnabled || !Ui.Playful)
        {
            return null;
        }
        try
        {
            var board = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
            var rows = FoldRows(items, board, 0.35, 0.2, 340);
            if (rows.Count == 0) return null;
            var target = CenterIn(icon, 28, 28);
            var begin = 260;
            foreach (var row in rows.Take(8))
            {
                FlyPiece(board, PaperBall(), CenterIn(row, 28, 28), target, begin, 700, 540, 1.5, 0.35);
                begin += 90;
            }
            board.Begin();
            var landing = begin - 90 + 700;
            _ = PopIconLaterAsync(icon, -18, landing - 120);
            await Task.Delay(landing + 60);
            RowDust.Children.Clear();
            await CloseFoldedAsync(board, rows);
            return null;
        }
        catch (Exception ex)
        {
            Log.Write("Zerknüllen: " + ex.Message);
            RowDust.Children.Clear();
            return null;
        }
    }

    /// <summary>Kai 13.12.2026, Einsortieren (Archiv, Verschieben): kleine Briefe fliegen in den Ordner, der kurz aufgeht.</summary>
    private async Task<Microsoft.UI.Xaml.Media.Animation.Storyboard?> LettersIntoAsync(List<MessageItem> items, FrameworkElement icon)
    {
        if (!Ui.AnimationsEnabled || !Ui.Playful) return null;
        try
        {
            var board = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
            var rows = FoldRows(items, board, 0.6, 0.3, 260);
            if (rows.Count == 0) return null;
            var target = CenterIn(icon, 26, 18);
            var begin = 120;
            foreach (var row in rows.Take(8))
            {
                FlyPiece(board, Letter(), CenterIn(row, 26, 18), target, begin, 620, 25, 1.2, 0.3);
                begin += 80;
            }
            board.Begin();
            var landing = begin - 80 + 620;
            _ = PopIconLaterAsync(icon, 8, landing - 120);
            await Task.Delay(landing + 60);
            RowDust.Children.Clear();
            await CloseFoldedAsync(board, rows);
            return null;
        }
        catch (Exception ex)
        {
            Log.Write("Briefe: " + ex.Message);
            RowDust.Children.Clear();
            return null;
        }
    }

    private readonly List<FrameworkElement> _folded = new();

    /// <summary>
    /// Kai 14.12.2026: sauberer Abschluss ohne Zucken. Die zusammengefalteten Zeilen schließen ihre Lücke weich
    /// (die Mails darunter rücken nach) und bleiben unsichtbar, bis die Liste ohne sie neu steht.
    /// </summary>
    private async Task CloseFoldedAsync(Microsoft.UI.Xaml.Media.Animation.Storyboard fold, List<FrameworkElement> rows)
    {
        var close = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
        foreach (var row in rows)
        {
            var shrink = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
            {
                From = row.ActualHeight,
                To = 0,
                Duration = TimeSpan.FromMilliseconds(220),
                EnableDependentAnimation = true,
                EasingFunction = new Microsoft.UI.Xaml.Media.Animation.CubicEase { EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseInOut },
            };
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(shrink, row);
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(shrink, "Height");
            close.Children.Add(shrink);
        }
        close.Begin();
        await Task.Delay(240);
        // Endzustand fest setzen, dann die Animationen beenden: so springt nichts zurück.
        foreach (var row in rows)
        {
            row.Opacity = 0;
            row.Height = 0;
            row.MinHeight = 0;
            _folded.Add(row);
        }
        close.Stop();
        fold.Stop();
    }

    /// <summary>Zusammengefaltete Zeilen wieder normal machen (die Liste steht neu oder das Verschieben ging schief).</summary>
    private void RestoreFolded()
    {
        foreach (var row in _folded)
        {
            row.Opacity = 1;
            row.ClearValue(FrameworkElement.HeightProperty);
            row.ClearValue(FrameworkElement.MinHeightProperty);
        }
        _folded.Clear();
    }

    private async Task PopIconLaterAsync(FrameworkElement icon, double tilt, int delay)
    {
        await Task.Delay(Math.Max(0, delay));
        PopIcon(icon, tilt);
    }

    // ---------- Morgen stehen Termine an ----------

    private List<CalendarEvent> _tomorrow = new();
    private Microsoft.UI.Xaml.Media.Animation.Storyboard? _tomorrowPulse;

    private static string TomorrowKey => DateTime.Now.AddDays(1).ToString("yyyy-MM-dd");

    /// <summary>Beim Betreten eines Eingangs: Stehen morgen Termine an und wurde das noch nicht gesehen, pulsiert der Funke.</summary>
    private async Task ShowTomorrowAsync(string key)
    {
        try
        {
            var inbox = key == "all-inboxes" || key.EndsWith(":inbox") || key.StartsWith("account:") || key.Contains("INBOX");
            if (!inbox || AppCore.Engine.UiState("tomorrow_seen") == TomorrowKey)
            {
                HideTomorrow(false);
                return;
            }
            var days = await AppCore.Run(en => en.CalendarAgenda(2));
            _tomorrow = days.FirstOrDefault(d => d.dateKey == TomorrowKey)?.events ?? new List<CalendarEvent>();
            if (_tomorrow.Count == 0)
            {
                HideTomorrow(false);
                return;
            }
            TomorrowText.Text = _tomorrow.Count == 1 ? "Morgen 1 Termin" : $"Morgen {_tomorrow.Count} Termine";
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(TomorrowHint, TomorrowText.Text);
            ToolTipService.SetToolTip(TomorrowHint, "Termine für morgen ansehen");
            if (TomorrowHint.Visibility == Visibility.Visible) return;
            TomorrowHint.Opacity = 1;
            TomorrowHint.Visibility = Visibility.Visible;
            Ui.FadeIn(TomorrowHint, 300);
            PulseTomorrow();
        }
        catch (Exception ex)
        {
            Log.Write("Morgen-Termine: " + ex.Message);
        }
    }

    // Kai 19.12.2026: kein Nebel hinter dem Funken und keine Dauer-Animation (die ließ die Liste ruckeln).
    // Der Funke steht still; die Methode bleibt nur zum Anhalten alter Animationen.
    private void PulseTomorrow()
    {
        _tomorrowPulse?.Stop();
        _tomorrowPulse = null;
    }

    /// <summary>Text und Pulsieren lösen sich auf: der Nebel weitet sich und verblasst, der Text blendet aus.</summary>
    private void HideTomorrow(bool dissolve)
    {
        _tomorrowPulse?.Stop();
        _tomorrowPulse = null;
        if (!dissolve || !Ui.AnimationsEnabled || TomorrowHint.Visibility != Visibility.Visible)
        {
            TomorrowHint.Visibility = Visibility.Collapsed;
            return;
        }
        var board = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
        board.Children.Add(Anim(TomorrowMistScale, "ScaleX", null, 2.4, 0, 700));
        board.Children.Add(Anim(TomorrowMistScale, "ScaleY", null, 2.4, 0, 700));
        board.Children.Add(Anim(TomorrowHint, "Opacity", 1, 0, 0, 700));
        board.Completed += (_, _) =>
        {
            TomorrowHint.Visibility = Visibility.Collapsed;
            TomorrowHint.Opacity = 1;
            TomorrowMistScale.ScaleX = TomorrowMistScale.ScaleY = 1;
        };
        board.Begin();
    }

    /// <summary>Klick: die Termine von morgen kurz zeigen; beim Schließen gilt der Hinweis als gesehen.</summary>
    private void TomorrowHint_Click(object sender, RoutedEventArgs e)
    {
        var panel = new StackPanel { Spacing = 10, MinWidth = 240, MaxWidth = 340 };
        panel.Children.Add(new TextBlock { Text = "Morgen", FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush("#FF8A3D") });
        for (var i = 0; i < _tomorrow.Count; i++)
        {
            var ev = _tomorrow[i];
            var row = new StackPanel { Spacing = 1 };
            row.Children.Add(new TextBlock { Text = ev.timeLabel, FontSize = 12, Opacity = 0.7 });
            var title = new TextBlock { Text = ev.title, FontSize = 14, TextWrapping = TextWrapping.Wrap };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(title, "TomorrowEvent" + i);
            row.Children.Add(title);
            if (ev.location.Length > 0) row.Children.Add(new TextBlock { Text = ev.location, FontSize = 12, Opacity = 0.7, TextWrapping = TextWrapping.Wrap });
            panel.Children.Add(row);
        }
        var open = new HyperlinkButton { Content = "Im Kalender öffnen", Padding = new Thickness(0) };
        var flyout = new Flyout { Content = panel, Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedRight };
        open.Click += (_, _) =>
        {
            flyout.Hide();
            App.Window?.Navigate("calendar");
        };
        panel.Children.Add(open);
        flyout.Closed += (_, _) =>
        {
            AppCore.Engine.SetUiState("tomorrow_seen", TomorrowKey);
            HideTomorrow(true);
        };
        flyout.ShowAt(TomorrowHint);
    }

    private bool _threads;

    /// <summary>„Unterhaltungen zusammenfassen“: Mails mit demselben Betreff (ohne AW:, WG: …) stehen beieinander.</summary>
    private void Threads_Click(object sender, RoutedEventArgs e)
    {
        _threads = ThreadsToggle.IsChecked;
        var value = _threads ? "1" : "0";
        _ = AppCore.Run(en => en.SetUiState("threads", value));
        ShowItems(Selected.Select(i => i.Id).ToHashSet());
    }

    /// <summary>Wie viele Zeilen Vorschau unter dem Betreff stehen (0 = nur der Betreff).</summary>
    private void Preview_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not RadioMenuFlyoutItem { Tag: string tag } || !int.TryParse(tag, out var lines)) return;
        MessageItem.PreviewLineCount = lines;
        _ = AppCore.Run(en => en.SetUiState("preview_lines", tag));
        foreach (var item in _all) item.RefreshPreview();
    }

    /// <summary>
    /// Unterhaltungen bilden: Die neueste Mail bleibt an ihrem Platz und zeigt die Anzahl, die älteren
    /// Mails derselben Unterhaltung rücken eingerückt direkt darunter.
    /// </summary>
    private static List<MessageItem> ArrangeThreads(List<MessageItem> items, Func<MessageItem, string> section, out Func<MessageItem, string> sectionOut)
    {
        // Was zusammengehört, bestimmt der Kern: Mails, die aufeinander antworten (nicht bloß derselbe Betreff).
        var threads = new Dictionary<string, List<MessageItem>>();
        var order = new List<List<MessageItem>>();
        foreach (var item in items)
        {
            var key = item.Row.threadId;
            if (key.Length == 0 || !threads.TryGetValue(key, out var thread))
            {
                thread = new List<MessageItem>();
                order.Add(thread);
                if (key.Length > 0) threads[key] = thread;
            }
            thread.Add(item);
        }
        var result = new List<MessageItem>(items.Count);
        var sections = new Dictionary<long, string>();
        foreach (var thread in order)
        {
            for (var i = 0; i < thread.Count; i++)
            {
                thread[i].SetThread(thread.Count, i > 0);
                // Die ganze Unterhaltung steht in der Gruppe (Heute, Gestern …) ihrer ersten Mail.
                sections[thread[i].Id] = section(thread[0]);
                result.Add(thread[i]);
            }
        }
        sectionOut = i => sections.TryGetValue(i.Id, out var s) ? s : section(i);
        return result;
    }

    private void Sort_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not RadioMenuFlyoutItem { Tag: string sort } || sort == _sort) return;
        SetSort(sort);
    }

    private void Chip_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: string filter } || filter == _filter) return;
        _filter = filter;
        _everythingPaused = false;
        UpdateChips();
        ShowItems(Selected.Select(i => i.Id).ToHashSet());
    }

    // ---------- Suche eingrenzen ----------

    private bool _withAttachment;
    private string _period = string.Empty;
    private string _periodTitle = string.Empty;
    private string _searchSender = string.Empty;
    private long _searchAccount;
    private string _searchAccountTitle = string.Empty;

    /// <summary>Der Suchtext samt den gewählten Eingrenzungen, so wie der Kern ihn versteht.</summary>
    private string? SearchWithFilters()
    {
        if (_search == null) return null;
        var query = _search;
        if (_withAttachment) query += " hat:anhang";
        if (_period.Length > 0) query += " seit:" + _period;
        if (_searchAccount != 0) query += " konto:" + _searchAccount;
        if (_searchSender.Length > 0) query += " von:\"" + _searchSender.Replace("\"", string.Empty) + "\"";
        return query;
    }

    private void ClearSearchFilters()
    {
        _withAttachment = false;
        _period = _periodTitle = _searchSender = _searchAccountTitle = string.Empty;
        _searchAccount = 0;
    }

    // ---------- Suche „Hier · Überall“ und Mit KI suchen (Kai 13.12.2026) ----------

    private bool _searchEverywhere = true;
    private bool _searchTrash;

    /// <summary>Welche Liste die Suche durchsucht: der Ordner („Hier“) oder alle Ordner aller Konten.</summary>
    private string SearchKey(string? search)
    {
        if (search == null) return _key;
        var everywhere = _key == "everything" || _searchEverywhere;
        if (!everywhere) return _key;
        return _searchTrash ? "everything-trash" : "everything";
    }

    private string _title = string.Empty;

    private void UpdateSearchPlaceholder() => App.Window?.UpdateSearchPlaceholder();

    private async Task ScopeChangedAsync()
    {
        UpdateSearchPlaceholder();
        UpdateSearchFilters();
        if (ScopeChanged != null)
        {
            // Das Fenster sucht im neuen Bereich weiter (oder legt nur die Wahl fest, solange nichts getippt ist).
            ScopeChanged.Invoke();
            return;
        }
        await RefreshAsync(replaceSelection: true, rebuild: true);
    }

    private async void ScopeHere_Click(object sender, RoutedEventArgs e)
    {
        _searchEverywhere = false;
        _searchTrash = false;
        await ScopeChangedAsync();
    }

    private async void ScopeEverywhere_Click(object sender, RoutedEventArgs e)
    {
        _searchEverywhere = true;
        await ScopeChangedAsync();
    }

    private async void ScopeTrash_Click(object sender, RoutedEventArgs e)
    {
        _searchTrash = !_searchTrash;
        if (_searchTrash) _searchEverywhere = true;
        await ScopeChangedAsync();
    }

    private async void AiSearch_Click(object sender, RoutedEventArgs e)
    {
        if (_search is not { Length: >= 3 } question)
        {
            App.Window?.ShowMessage("Bitte erst ein paar Worte ins Suchfeld schreiben.");
            return;
        }
        var row = await AiSearchDialog.ShowAsync(XamlRoot, ActualTheme, question, _searchTrash);
        if (row != null) MessageWindow.Show(this, new MessageItem(row, ActualTheme == ElementTheme.Dark));
    }

    private void UpdateSearchFilters()
    {
        var colors = ThemeService.For(ActualTheme).colors;
        void Paint(Button chip, bool active, string text)
        {
            chip.Content = text;
            chip.Background = Ui.Brush(active ? colors.surfaceStrong : colors.list);
            chip.BorderBrush = Ui.Brush(active ? colors.surfaceStrong : colors.separator);
            chip.Foreground = Ui.Brush(active ? colors.textPrimary : colors.textSecondary);
            chip.FontWeight = Ui.Weight(active);
        }
        var everywhere = _key == "everything" || _searchEverywhere;
        Paint(ScopeHere, !everywhere, "Hier");
        Paint(ScopeEverywhere, everywhere, "Überall");
        Paint(ScopeTrash, _searchTrash, _searchTrash ? "Mit Papierkorb ✓" : "Mit Papierkorb");
        Paint(FilterAttachment, _withAttachment, "Mit Anhang");
        Paint(FilterPeriod, _period.Length > 0, _period.Length > 0 ? _periodTitle : "Zeitraum");
        Paint(FilterSender, _searchSender.Length > 0, _searchSender.Length > 0 ? _searchSender : "Absender");
        Paint(FilterAccount, _searchAccount != 0, _searchAccount != 0 ? _searchAccountTitle : "Konto");
    }

    private async Task SearchFiltersChangedAsync()
    {
        UpdateSearchFilters();
        await RefreshAsync(replaceSelection: true, rebuild: true);
    }

    private async void FilterAttachment_Click(object sender, RoutedEventArgs e)
    {
        _withAttachment = !_withAttachment;
        await SearchFiltersChangedAsync();
    }

    private void FilterPeriod_Click(object sender, RoutedEventArgs e)
    {
        var menu = new MenuFlyout();
        foreach (var (value, title) in new[] { ("", "Jederzeit"), ("heute", "Heute"), ("7", "Letzte 7 Tage"), ("30", "Letzte 30 Tage"), ("jahr", "Dieses Jahr") })
        {
            var entry = new RadioMenuFlyoutItem { Text = title, IsChecked = _period == value, GroupName = "m42period" };
            entry.Click += async (_, _) =>
            {
                _period = value;
                _periodTitle = title;
                await SearchFiltersChangedAsync();
            };
            menu.Items.Add(entry);
        }
        menu.ShowAt(FilterPeriod);
    }

    /// <summary>Die häufigsten Absender unter den Treffern zur Auswahl.</summary>
    private void FilterSender_Click(object sender, RoutedEventArgs e)
    {
        var menu = new MenuFlyout();
        var all = new MenuFlyoutItem { Text = "Alle Absender" };
        all.Click += async (_, _) =>
        {
            _searchSender = string.Empty;
            await SearchFiltersChangedAsync();
        };
        menu.Items.Add(all);
        var names = _all.GroupBy(i => i.Sender).OrderByDescending(g => g.Count()).ThenBy(g => g.Key).Take(10).Select(g => g.Key).ToList();
        if (_searchSender.Length > 0 && !names.Contains(_searchSender)) names.Insert(0, _searchSender);
        if (names.Count > 0) menu.Items.Add(new MenuFlyoutSeparator());
        foreach (var name in names)
        {
            var entry = new MenuFlyoutItem { Text = name };
            entry.Click += async (_, _) =>
            {
                _searchSender = name;
                await SearchFiltersChangedAsync();
            };
            menu.Items.Add(entry);
        }
        menu.ShowAt(FilterSender);
    }

    private async void FilterAccount_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var accounts = await AppCore.Run(en => en.Accounts());
            var menu = new MenuFlyout();
            var all = new MenuFlyoutItem { Text = "Alle Konten" };
            all.Click += async (_, _) =>
            {
                _searchAccount = 0;
                await SearchFiltersChangedAsync();
            };
            menu.Items.Add(all);
            menu.Items.Add(new MenuFlyoutSeparator());
            foreach (var account in accounts)
            {
                var title = account.label.Length > 0 ? account.label : account.email;
                var entry = new MenuFlyoutItem { Text = title };
                var id = account.id;
                entry.Click += async (_, _) =>
                {
                    _searchAccount = id;
                    _searchAccountTitle = title;
                    await SearchFiltersChangedAsync();
                };
                menu.Items.Add(entry);
            }
            menu.ShowAt(FilterAccount);
        }
        catch (Exception ex)
        {
            Log.Write("Suche nach Konto: " + ex);
        }
    }

    /// <summary>Fokus-Posteingang ein- oder ausschalten; der Kern sortiert, die Liste lädt neu.</summary>
    private async void Focus_Click(object sender, RoutedEventArgs e)
    {
        var value = FocusToggle.IsChecked ? "1" : "0";
        try
        {
            await AppCore.Run(en => en.SetUiState("focus", value));
            await RefreshAsync(rebuild: true);
        }
        catch (Exception ex)
        {
            Log.Write("Fokus-Posteingang: " + ex);
        }
    }

    private void UpdateChips()
    {
        var colors = ThemeService.For(ActualTheme).colors;
        // Kai 13.12.2026: Reiter statt Pillen. Aktiv dunkel mit orangem Strich, die anderen leise grau.
        var orange = Ui.Brush("#FF7A1A");
        var none = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent);
        foreach (var chip in new[] { ChipEverything, ChipAll, ChipPinned, ChipOther, ChipUnread, ChipImportant }.Concat(CustomChips.Children.OfType<Button>()))
        {
            var active = (string)chip.Tag == _filter;
            chip.Background = none;
            chip.BorderBrush = active ? orange : none;
            chip.Foreground = Ui.Brush(active ? colors.textPrimary : colors.textSecondary);
            chip.FontWeight = Ui.Weight(active);
        }
    }

    // ---------- Vorladen ----------

    private readonly HashSet<long> _preloaded = new();
    private int _preloadRound;

    /// <summary>
    /// Die obersten 20 Mails leise vorbereiten (Inhalt holen und aufbereiten), damit das Öffnen sofort geht.
    /// Jede Mail nur einmal; ein neuer Listenstand löst den alten Durchlauf ab.
    /// </summary>
    private void PreloadSoon()
    {
        var ids = _items.Take(20).Select(i => i.Id).Where(id => !_preloaded.Contains(id)).ToList();
        if (ids.Count == 0) return;
        var round = ++_preloadRound;
        var dark = ActualTheme == ElementTheme.Dark;
        foreach (var id in ids) _preloaded.Add(id);
        _ = Task.Run(async () =>
        {
            await Task.Delay(600);
            foreach (var id in ids)
            {
                if (round != _preloadRound) return;
                try
                {
                    AppCore.Engine.Message(id, dark);
                }
                catch
                {
                    // Vorladen ist nur Komfort: Beim Öffnen wird ohnehin noch einmal geladen.
                }
            }
        });
    }

    // ---------- Frei bestimmbare Filter über der Liste ----------

    private List<ListChip> _chips = new();

    /// <summary>Die Filter aus dem Kern über die Liste setzen. „Ungelesen“ und „Wichtig“ haben feste Knöpfe.</summary>
    private void BuildChips()
    {
        try
        {
            _chips = AppCore.Engine.ListChips();
        }
        catch (Exception ex)
        {
            Log.Write("Filter: " + ex.Message);
            _chips = new();
        }
        ChipUnread.Visibility = Ui.Visible(_chips.FirstOrDefault(c => c.id == "unread")?.visible ?? true);
        ChipImportant.Visibility = Ui.Visible(_chips.FirstOrDefault(c => c.id == "important")?.visible ?? true);
        CustomChips.Children.Clear();
        foreach (var chip in _chips.Where(c => c.visible && c.id is not ("unread" or "important")))
        {
            var button = new Button { Content = chip.name, Tag = "chip:" + chip.id, Style = (Style)Resources["Tab"] };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(button, "Chip_" + chip.id);
            button.Click += Chip_Click;
            CustomChips.Children.Add(button);
        }
        var shown = _filter switch
        {
            "unread" => ChipUnread.Visibility == Visibility.Visible,
            "important" => ChipImportant.Visibility == Visibility.Visible,
            { } f when f.StartsWith("chip:") => _chips.Any(c => c.visible && "chip:" + c.id == f),
            _ => true,
        };
        if (!shown) _filter = "everything";
        UpdateChips();
    }

    private async void ChipEdit_Click(object sender, RoutedEventArgs e)
    {
        if (await ChipEditor.ShowAsync(XamlRoot, ActualTheme))
        {
            BuildChips();
            await RefreshAsync(rebuild: true);
        }
    }

    /// <summary>Rechtsklick-Menü: den Absender der Mails in einen Filter aufnehmen oder dort nicht mehr zeigen.</summary>
    private void AddChipMenu(MenuFlyout menu, List<MessageItem> items)
    {
        var own = _chips.Where(c => c.id is not ("unread" or "important")).ToList();
        if (own.Count == 0) return;
        var into = new MenuFlyoutSubItem { Text = "In Filter aufnehmen", Icon = new FontIcon { Glyph = "\uE71C" } };
        foreach (var chip in own)
        {
            var entry = new MenuFlyoutItem { Text = chip.name };
            entry.Click += (_, _) => _ = ChipSendersAsync(chip, items, true);
            into.Items.Add(entry);
        }
        menu.Items.Add(into);
        if (_filter.StartsWith("chip:") && own.FirstOrDefault(c => "chip:" + c.id == _filter) is { } current)
        {
            var remove = new MenuFlyoutItem { Text = $"Nicht mehr in „{current.name}“", Icon = new FontIcon { Glyph = "\uE8D9" } };
            remove.Click += (_, _) => _ = ChipSendersAsync(current, items, false);
            menu.Items.Add(remove);
        }
    }

    private async Task ChipSendersAsync(ListChip chip, List<MessageItem> items, bool include)
    {
        try
        {
            var kept = new List<string>();
            foreach (var email in items.Select(i => i.Row.senderEmail).Where(a => a.Length > 0).Distinct(StringComparer.OrdinalIgnoreCase))
            {
                kept.Add(await AppCore.Run(en => en.ChipSender(chip.id, email, include)));
            }
            BuildChips();
            await RefreshAsync(rebuild: true);
            var what = string.Join(", ", kept.Where(k => k.Length > 0).Distinct());
            if (what.Length > 0) App.Window?.ShowMessage(include ? $"„{chip.name}“ zeigt jetzt auch {what}." : $"„{chip.name}“ zeigt {what} nicht mehr.");
        }
        catch (Exception ex)
        {
            App.Window?.ShowMessage(ex.Message);
        }
    }

    /// <summary>Leise Zeile über der Liste, wenn Konten länger nicht erreichbar sind (leer = ausblenden).</summary>
    public void SetOfflineLine(string text)
    {
        OfflineText.Text = text;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(OfflineLine, text);
        ToolTipService.SetToolTip(OfflineLine, string.IsNullOrEmpty(text) ? null : text.Replace(" · ", "\n"));
        OfflineLine.Visibility = string.IsNullOrEmpty(text) ? Visibility.Collapsed : Visibility.Visible;
    }

    private void ShowFilingHint()
    {
        var hint = FilingService.Hint;
        FilingText.Text = hint;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(FilingLine, hint);
        FilingLine.Visibility = Ui.Visible(hint.Length > 0);
    }

    private void FilingLine_Click(object sender, RoutedEventArgs e) => App.Window?.OpenSettings("Anhänge ablegen");

    public void SetBusy(bool busy)
    {
        RefreshButton.IsEnabled = !busy;
    }

    public void OnThemeChanged()
    {
        SetSplitterHighlight(false);
        UpdateChips();
        UpdateSearchFilters();
        _ = RefreshAsync(rebuild: true); // Kategorie-Farben passen sich an hell/dunkel an
        _ = Reader.ReloadAsync();
    }

    private async void List_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_restoring) return;
        await ApplySelectionAsync();
    }

    private async Task MarkSelectedReadAsync()
    {
        var items = Selected;
        if (items.Count == 1 && items[0] is { Unread: true } item)
        {
            item.Unread = false;
            UpdateReaderState();
            await AppCore.Run(e => e.SetRead(item.Id, true));
            App.Window?.PushChangesSoon();
            App.Window?.SetUnreadCountsChanged();
        }
    }

    // ---------- Aktionen: Löschen, Archivieren, Verschieben, Gelesen, Markieren ----------

    /// <summary>
    /// Führt eine Aktion für alle ausgewählten Mails aus. Kommt von der Werkzeugleiste,
    /// vom Rechtsklick-Menü oder von der Tastatur.
    /// </summary>
    /// <summary>Wird gemeldet, wenn Mails gelöscht, archiviert oder verschoben wurden (für offene Mail-Fenster).</summary>
    public event Action<IReadOnlyCollection<long>>? Relocated;

    /// <summary>Dieselbe Aktion für genau eine Mail, die in einem eigenen Fenster offen ist.</summary>
    public Task RunActionForAsync(string action, MessageItem item, FrameworkElement? anchor) =>
        RunActionAsync(action, anchor, new List<MessageItem> { item });

    /// <summary>Doppelklick: die Mail in einem eigenen Fenster öffnen.</summary>
    private void List_DoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if ((e.OriginalSource as FrameworkElement)?.DataContext is not MessageItem item) return;
        e.Handled = true;
        // Ein Entwurf öffnet sich zum Weiterschreiben, alles andere zum Lesen.
        if (AppCore.Engine.IsDraft(item.Id) && App.Window != null) _ = App.Window.ComposeAsync("draft", item.Id);
        else MessageWindow.Show(this, item);
    }

    private async Task RunActionAsync(string action, FrameworkElement? anchor = null, List<MessageItem>? only = null)
    {
        var items = only ?? Selected;
        if (items.Count == 0) return;
        var ids = items.Select(i => i.Id).ToList();
        try
        {
            switch (action)
            {
                case "reply":
                case "reply-all":
                case "forward":
                    // Antworten geht von genau einer Mail aus. Weiterleiten auch von mehreren (Kai 21.12.2026):
                    // dann hängt jede Mail als .eml an einer neuen Mail.
                    if (App.Window == null) break;
                    if (items.Count == 1) await App.Window.ComposeAsync(action, ids[0]);
                    else if (action == "forward") await App.Window.ComposeAsync(action, ids[0], ids);
                    break;
                case "delete":
                    var dust = await RowDustAsync(items);
                    try
                    {
                        await RelocateAsync(items, e => e.DeleteMessages(ids));
                    }
                    finally
                    {
                        dust?.Stop();
                    }
                    break;
                case "archive":
                    await RelocateAsync(items, e => e.ArchiveMessages(ids));
                    break;
                case "snooze":
                    if (_key == "smart:snoozed")
                    {
                        await AppCore.Run(e => e.UnsnoozeMessages(ids));
                        await AfterLeavingAsync(items);
                        App.Window?.ShowMessage(items.Count == 1 ? "Wieder im Eingang" : $"{items.Count} Mails wieder im Eingang");
                        break;
                    }
                    var times = new MenuFlyout();
                    foreach (var option in await AppCore.Run(e => e.SendLaterOptions()))
                    {
                        var entry = new MenuFlyoutItem { Text = option.label };
                        var at = option.at;
                        entry.Click += async (_, _) =>
                        {
                            try
                            {
                                var said = await AppCore.Run(e => e.SnoozeMessages(ids, at));
                                await AfterLeavingAsync(items);
                                App.Window?.ShowMessage(said);
                            }
                            catch (Exception ex)
                            {
                                Log.Write("Zurückstellen: " + ex);
                                App.Window?.ShowMessage(ex.Message);
                            }
                        };
                        times.Items.Add(entry);
                    }
                    times.ShowAt(anchor ?? List);
                    break;
                case "move":
                    var flyout = new MenuFlyout();
                    await AddMoveTargetsAsync(flyout.Items, items);
                    if (flyout.Items.Count > 0) flyout.ShowAt(anchor ?? List);
                    break;
                case "toggle-read":
                    // Ist etwas ungelesen, wird alles gelesen; sonst alles ungelesen.
                    _markReadDelay.Stop();
                    var read = items.Any(i => i.Unread);
                    foreach (var i in items) i.Unread = !read;
                    UpdateReaderState();
                    await AppCore.Run(e => e.SetReadMany(ids, read));
                    App.Window?.PushChangesSoon();
                    App.Window?.SetUnreadCountsChanged();
                    break;
                case "toggle-pin":
                    var pin = items.Any(i => !i.Pinned);
                    await AppCore.Run(e => e.SetPinned(ids, pin));
                    App.Window?.PushChangesSoon();
                    await RefreshAsync(rebuild: true);
                    App.Window?.ShowMessage(pin ? (ids.Count == 1 ? "Angeheftet: Die Mail bleibt oben in der Liste." : $"{ids.Count} Mails angeheftet.") : (ids.Count == 1 ? "Gelöst: Die Mail steht wieder nach Datum." : $"{ids.Count} Mails gelöst."));
                    break;
                case "toggle-flag":
                    var flag = items.Any(i => !i.Flagged);
                    foreach (var i in items) i.Flagged = flag;
                    UpdateReaderState();
                    await AppCore.Run(e => e.SetFlaggedMany(ids, flag));
                    App.Window?.PushChangesSoon();
                    App.Window?.SetUnreadCountsChanged();
                    break;
            }
        }
        catch (Exception ex)
        {
            Log.Write($"Aktion {action}: {ex}");
            App.Window?.ShowMessage(ex.Message);
            await RefreshAsync(rebuild: true);
        }
    }

    /// <summary>
    /// Gelöschte Mails zerfallen zu Pixelstaub (wie unter Android und auf dem Mac): Die Zeile blendet aus, Körnchen
    /// treiben nach rechts oben. Nur im Panik-Modus und wenn Windows Animationen zeigt. Liefert die laufende
    /// Ausblendung, die nach dem Löschen angehalten wird, damit wiederverwendete Zeilen nicht unsichtbar bleiben.
    /// </summary>
    private async Task<Microsoft.UI.Xaml.Media.Animation.Storyboard?> RowDustAsync(List<MessageItem> items)
    {
        if (!Ui.AnimationsEnabled || !Ui.Playful) return null;
        try
        {
            var rows = items.Select(i => List.ContainerFromItem(i) as FrameworkElement)
                .Where(c => c != null && c.ActualHeight > 0).Select(c => c!).Take(12).ToList();
            if (rows.Count == 0) return null;
            var color = Ui.Brush(ThemeService.For(ActualTheme).colors.textSecondary);
            var grains = Math.Max(40, 220 / rows.Count);
            var board = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
            foreach (var row in rows)
            {
                var box = row.TransformToVisual(RowDust).TransformBounds(new Windows.Foundation.Rect(0, 0, row.ActualWidth, row.ActualHeight));
                PixelDust.Burst(RowDust, box, color, grains, 500);
                var fade = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation { From = 1, To = 0, Duration = TimeSpan.FromMilliseconds(220) };
                Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(fade, row);
                Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(fade, "Opacity");
                board.Children.Add(fade);
            }
            board.Begin();
            await Task.Delay(360);
            return board;
        }
        catch (Exception ex)
        {
            Log.Write("Pixelstaub Liste: " + ex.Message);
            return null;
        }
    }

    private void UpdateReaderState()
    {
        var items = Selected;
        if (items.Count == 1) Reader.UpdateState(items[0]);
        else if (items.Count > 1) Reader.ShowSelection(items.Count, items.Any(i => i.Unread), items.All(i => i.Flagged));
        var unread = _all.Count(i => i.Unread);
        if (_search == null) CountLabel.Text = unread > 0 ? $"{unread} ungelesen" : string.Empty;
    }

    /// <summary>
    /// Löschen, Archivieren oder Verschieben. Die Mails verschwinden sofort, danach ist die
    /// nächste Mail ausgewählt, und unten rechts steht „Rückgängig“.
    /// </summary>
    private async Task RelocateAsync(List<MessageItem> items, Func<MailEngine, MoveOutcome> work)
    {
        var stay = StayAfter(items);
        var outcome = await AppCore.Run(work);
        if (outcome.ids.Count == 0)
        {
            App.Window?.ShowMessage(outcome.message);
            return;
        }
        await RefreshAsync(stay, replaceSelection: true);
        FocusSelection();
        App.Window?.ShowMoved(outcome);
        Relocated?.Invoke(items.Select(i => i.Id).ToHashSet());
    }

    /// <summary>
    /// Welche Mail ausgewählt sein soll, wenn `items` gleich aus der Liste verschwinden: die bisherige,
    /// wenn sie bleibt (Schnellaktion an einer anderen Zeile), sonst die nächste darunter.
    /// </summary>
    private long StayAfter(List<MessageItem> items)
    {
        var gone = items.Select(i => i.Id).ToHashSet();
        var selected = Selected;
        if (selected.Count > 0 && !selected.Any(i => gone.Contains(i.Id))) return selected[0].Id;
        // Nichts war geöffnet (Schnellaktion an der Zeile): Dann öffnet sich auch danach nichts von selbst.
        if (selected.Count == 0) return 0;
        var last = _items.FindLastIndex(i => gone.Contains(i.Id));
        var next = _items.Skip(last + 1).FirstOrDefault() ?? _items.Take(Math.Max(last, 0)).LastOrDefault(i => !gone.Contains(i.Id));
        return next?.Id ?? 0;
    }

    /// <summary>Nach dem Zurückstellen oder Zurückholen: Liste und Seitenleiste neu, Auswahl sinnvoll weiter.</summary>
    private async Task AfterLeavingAsync(List<MessageItem> items)
    {
        var stay = StayAfter(items);
        await RefreshAsync(stay, replaceSelection: true);
        FocusSelection();
        Relocated?.Invoke(items.Select(i => i.Id).ToHashSet());
        // Ist „Zurückgestellt“ leer, verschwindet der Eintrag links: dann zurück in den Eingang.
        if (_key == "smart:snoozed" && _all.Count == 0 && App.Window != null)
        {
            await App.Window.RefreshSidebarAsync();
            App.Window.Navigate("all-inboxes");
            return;
        }
        App.Window?.SetUnreadCountsChanged();
    }

    /// <summary>Tastatur bleibt in der Liste, damit man mit Pfeiltasten und Entf weiterarbeiten kann.</summary>
    private void FocusSelection()
    {
        try
        {
            var item = Selected.FirstOrDefault();
            if (item == null)
            {
                List.Focus(FocusState.Programmatic);
                return;
            }
            List.UpdateLayout();
            if (List.ContainerFromItem(item) is Control container) container.Focus(FocusState.Programmatic);
            else List.Focus(FocusState.Programmatic);
        }
        catch (Exception ex)
        {
            Log.Write("Fokus: " + ex.Message);
        }
    }

    /// <summary>Ordner des Kontos als Menüpunkte, eingerückt wie in der Seitenleiste.</summary>
    private async Task AddMoveTargetsAsync(IList<MenuFlyoutItemBase> into, List<MessageItem> items,
        Func<Task<Microsoft.UI.Xaml.Media.Animation.Storyboard?>>? fly = null)
    {
        var first = items[0].Id;
        var ids = items.Select(i => i.Id).ToList();
        var targets = await AppCore.Run(e => e.MoveTargets(first));
        foreach (var target in targets)
        {
            var key = target.key;
            var entry = new MenuFlyoutItem
            {
                Text = new string('\u2003', (int)target.depth) + target.title,
                Icon = new FontIcon { Glyph = Ui.Glyph(target.icon) },
            };
            entry.Click += async (_, _) =>
            {
                Microsoft.UI.Xaml.Media.Animation.Storyboard? flight = null;
                try
                {
                    if (fly != null) flight = await fly();
                    await RelocateAsync(items, e => e.MoveMessages(ids, key));
                }
                catch (Exception ex)
                {
                    Log.Write("Verschieben: " + ex);
                    App.Window?.ShowMessage(ex.Message);
                }
                finally
                {
                    flight?.Stop();
                    RestoreFolded();
                }
            };
            into.Add(entry);
        }
    }

    // ---------- Ziehen in einen Ordner ----------

    /// <summary>Mails, die gerade mit der Maus gezogen werden (sonst null). Die Seitenleiste fragt danach.</summary>
    public static IReadOnlyList<long>? DraggedIds { get; private set; }

    private void List_DragItemsStarting(object sender, DragItemsStartingEventArgs e)
    {
        var dragged = e.Items.OfType<MessageItem>().ToList();
        if (dragged.Count == 0)
        {
            e.Cancel = true;
            return;
        }
        DraggedIds = dragged.Select(i => i.Id).ToList();
        e.Data.SetText(string.Join("\n", dragged.Select(i => i.Subject)));
        e.Data.RequestedOperation = Windows.ApplicationModel.DataTransfer.DataPackageOperation.Move;
    }

    private void List_DragItemsCompleted(ListViewBase sender, DragItemsCompletedEventArgs args) => DraggedIds = null;

    /// <summary>
    /// Eine Mail ist schon beim Drücken der Maustaste ausgewählt, wie in Outlook. Die Liste selbst wählt erst
    /// beim Loslassen aus. Rutscht die Maus dazwischen ein Stück oder baut sich die Liste gerade neu auf,
    /// ging der Klick sonst verloren.
    /// </summary>
    private void List_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        try
        {
            if (!e.GetCurrentPoint(List).Properties.IsLeftButtonPressed) return;
            if (e.KeyModifiers != Windows.System.VirtualKeyModifiers.None) return; // Strg und Umschalt erweitern die Auswahl
            MessageItem? item = null;
            for (var node = e.OriginalSource as DependencyObject; node != null && node != List; node = VisualTreeHelper.GetParent(node))
            {
                if (node is ButtonBase) return; // der Kreis zum Markieren hat seine eigene Aufgabe
                if (node is ListViewItem container)
                {
                    item = container.Content as MessageItem ?? List.ItemFromContainer(container) as MessageItem;
                    break;
                }
            }
            if (item == null || List.SelectedItems.Contains(item)) return;
            _towelSelect = false;
            _restoring = true;
            try
            {
                List.SelectedItems.Clear();
                List.SelectedItems.Add(item);
            }
            finally
            {
                _restoring = false;
            }
            _ = ApplySelectionAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Auswahl: " + ex.Message);
        }
    }

    /// <summary>Mails in einen Ordner der Seitenleiste verschieben (nach dem Ziehen dorthin).</summary>
    public async Task MoveToFolderAsync(List<long> ids, string folderKey)
    {
        try
        {
            var items = _items.Where(i => ids.Contains(i.Id)).ToList();
            if (items.Count == 0) return;
            await RelocateAsync(items, e => e.MoveMessages(ids, folderKey));
        }
        catch (Exception ex)
        {
            Log.Write("Ziehen: " + ex);
            App.Window?.ShowMessage(ex.Message);
        }
    }

    /// <summary>Rechtsklick auf eine Mail: Menü für diese Mail oder, wenn sie zur Auswahl gehört, für alle ausgewählten.</summary>
    private async void List_RightTapped(object sender, RightTappedRoutedEventArgs e)
    {
        try
        {
            var element = e.OriginalSource as DependencyObject;
            while (element != null && element is not ListViewItem) element = VisualTreeHelper.GetParent(element);
            if (element is not ListViewItem row || List.ItemFromContainer(row) is not MessageItem clicked) return;
            e.Handled = true;
            var position = e.GetPosition(List);
            if (!List.SelectedItems.Contains(clicked)) SelectIds(new HashSet<long> { clicked.Id });
            var items = Selected;
            if (items.Count == 0) return;

            var menu = new MenuFlyout();
            void Add(string text, string glyph, string action)
            {
                var entry = new MenuFlyoutItem { Text = text, Icon = new FontIcon { Glyph = glyph } };
                entry.Click += (_, _) => _ = RunActionAsync(action);
                menu.Items.Add(entry);
            }
            if (items.Count == 1)
            {
                Add("Antworten", "\uE97A", "reply");
                Add("Allen antworten", "\uEE0A", "reply-all");
                Add("Weiterleiten", "\uE89C", "forward");
                menu.Items.Add(new MenuFlyoutSeparator());
            }
            else
            {
                Add($"{items.Count} Mails weiterleiten", "\uE89C", "forward");
                menu.Items.Add(new MenuFlyoutSeparator());
            }
            Add(items.Any(i => i.Unread) ? "Als gelesen markieren" : "Als ungelesen markieren", items.Any(i => i.Unread) ? "\uE8C3" : "\uE715", "toggle-read");
            Add(items.Any(i => !i.Flagged) ? "Markieren" : "Markierung entfernen", "\uE7C1", "toggle-flag");
            Add(items.Any(i => !i.Pinned) ? "Anheften" : "Lösen", items.Any(i => !i.Pinned) ? "\uE718" : "\uE77A", "toggle-pin");
            AddChipMenu(menu, items);
            menu.Items.Add(new MenuFlyoutSeparator());
            Add("Archivieren", "\uE7B8", "archive");
            Add(_key == "smart:snoozed" ? "Jetzt zurückholen" : "Zurückstellen", "\uE823", "snooze");
            var move = new MenuFlyoutSubItem { Text = "Verschieben nach", Icon = new FontIcon { Glyph = "\uE8DE" } };
            await AddMoveTargetsAsync(move.Items, items);
            if (move.Items.Count > 0) menu.Items.Add(move);
            // Kategorien und Bearbeitungsstand liegen auf dem Server, alle im Team sehen sie.
            var ids = items.Select(i => i.Id).ToList();
            var categories = new MenuFlyoutSubItem { Text = "Kategorie", Icon = new FontIcon { Glyph = "\uE8EC" } };
            foreach (var name in await AppCore.Run(en => en.CategoryNames()))
            {
                var has = items.All(i => i.Row.categories.Any(c => c.name == name));
                var entry = new ToggleMenuFlyoutItem { Text = name, IsChecked = has };
                entry.Click += (_, _) => _ = TeamAsync(en => { en.SetCategory(ids, name, !has); return string.Empty; });
                categories.Items.Add(entry);
            }
            categories.Items.Add(new MenuFlyoutSeparator());
            var fresh = new MenuFlyoutItem { Text = "Neue Kategorie …" };
            fresh.Click += (_, _) => _ = NewCategoryAsync(ids);
            categories.Items.Add(fresh);
            menu.Items.Add(categories);
            var work = new MenuFlyoutSubItem { Text = "Bearbeitung", Icon = new FontIcon { Glyph = "\uE77B" } };
            void Work(string text, WorkState state)
            {
                var entry = new MenuFlyoutItem { Text = text };
                entry.Click += (_, _) => _ = TeamAsync(en => en.SetWorkState(ids, state));
                work.Items.Add(entry);
            }
            Work("Ich übernehme (in Arbeit)", WorkState.InProgress);
            Work("Erledigt", WorkState.Done);
            Work("Wieder offen", WorkState.Open);
            work.Items.Add(new MenuFlyoutSeparator());
            var assign = new MenuFlyoutItem { Text = "Zuweisen an …" };
            assign.Click += (_, _) => _ = AssignAsync(ids);
            work.Items.Add(assign);
            menu.Items.Add(work);
            menu.Items.Add(new MenuFlyoutSeparator());
            Add(items.Count == 1 ? "Löschen" : $"{items.Count} Mails löschen", "\uE74D", "delete");
            menu.ShowAt(List, new FlyoutShowOptions { Position = position });
        }
        catch (Exception ex)
        {
            Log.Write("Menü: " + ex);
        }
    }

    /// <summary>Kategorie oder Bearbeitungsstand ändern, Liste neu laden, kurze Meldung zeigen.</summary>
    private async Task TeamAsync(Func<MailEngine, string> change)
    {
        try
        {
            var said = await AppCore.Run(change);
            App.Window?.PushChangesSoon();
            await RefreshAsync();
            if (said.Length > 0) App.Window?.ShowMessage(said);
        }
        catch (Exception ex)
        {
            Log.Write("Kategorie oder Bearbeitung: " + ex);
            App.Window?.ShowMessage(ex.Message);
        }
    }

    /// <summary>Mail einer Kollegin oder einem Kollegen zuweisen: bekannte Namen zum Anklicken, neue zum Eintippen.</summary>
    private async Task AssignAsync(List<long> ids)
    {
        try
        {
            var known = await AppCore.Run(en => en.TeamMembers());
            var box = new TextBox { PlaceholderText = "Name, z. B. Simone", MaxLength = 30, Width = 320 };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(box, "AssignName");
            var panel = new StackPanel { Spacing = 10 };
            panel.Children.Add(new TextBlock
            {
                Text = "Die Mail steht dann bei allen im Team als „In Arbeit“ mit diesem Namen.",
                TextWrapping = TextWrapping.Wrap,
                Width = 320,
                Opacity = 0.7,
            });
            panel.Children.Add(box);
            if (known.Count > 0)
            {
                var names = new StackPanel { Spacing = 6 };
                foreach (var name in known.Take(6))
                {
                    var pick = new Button { Content = name, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left };
                    pick.Click += (_, _) => { box.Text = name; box.SelectionStart = name.Length; };
                    names.Children.Add(pick);
                }
                panel.Children.Add(names);
            }
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot,
                RequestedTheme = ActualTheme,
                Title = ids.Count == 1 ? "Mail zuweisen" : $"{ids.Count} Mails zuweisen",
                Content = panel,
                PrimaryButtonText = "Zuweisen",
                CloseButtonText = "Abbrechen",
                DefaultButton = ContentDialogButton.Primary,
                IsPrimaryButtonEnabled = false,
            };
            box.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = box.Text.Trim().Length > 0;
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            var who = box.Text.Trim();
            if (who.Length == 0) return;
            await TeamAsync(en => en.AssignMessages(ids, who));
        }
        catch (Exception ex)
        {
            Log.Write("Zuweisen: " + ex);
            App.Window?.ShowMessage(ex.Message);
        }
    }

    private async Task NewCategoryAsync(List<long> ids)
    {
        var box = new TextBox { PlaceholderText = "Name, z. B. Angebot", MaxLength = 40, Width = 320 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(box, "NewCategoryName");
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = "Neue Kategorie",
            Content = box,
            PrimaryButtonText = "Anlegen",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        var name = box.Text.Trim();
        if (name.Length == 0) return;
        await TeamAsync(en => { en.SetCategory(ids, name, true); return string.Empty; });
    }

    /// <summary>Tastatur wie in Outlook: Entf löscht, Rücktaste archiviert, Strg+Umschalt+V verschiebt, Strg+R antwortet, Strg+Z nimmt zurück.</summary>
    private void OnKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.OriginalSource is TextBox) return;
        static bool Down(VirtualKey key) => InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);
        var ctrl = Down(VirtualKey.Control);
        var shift = Down(VirtualKey.Shift);
        if (e.Key == VirtualKey.A && ctrl && !shift)
        {
            e.Handled = true;
            List.SelectAll();
            return;
        }
        if (e.Key == VirtualKey.Z && ctrl && !shift)
        {
            e.Handled = true;
            _ = App.Window?.UndoLastMoveAsync();
            return;
        }
        var action = e.Key switch
        {
            VirtualKey.Delete when !ctrl => "delete",
            VirtualKey.Back when !ctrl => "archive",
            VirtualKey.V when ctrl && shift => "move",
            VirtualKey.R when ctrl && shift => "reply-all",
            VirtualKey.R when ctrl => "reply",
            VirtualKey.F when ctrl && shift => "forward",
            _ => null,
        };
        if (action == null) return;
        e.Handled = true;
        _ = RunActionAsync(action, List);
    }

    /// <summary>Nur für Bildschirmfotos: mehrere Mails auswählen und eine löschen, damit „Rückgängig“ zu sehen ist.</summary>
    public async Task ShowTestSelectionAsync(List<long> select, long delete)
    {
        await LoadAsync("all-inboxes");
        SelectIds(new HashSet<long> { delete });
        await RunActionAsync("delete");
        SelectIds(select.ToHashSet());
    }

    // ---------- Trennlinie zwischen Liste und Lesebereich ----------

    private const double MinListWidth = 260;
    private const double MinReaderWidth = 440;
    private bool _dragging;
    private double _dragStartX;
    private double _dragStartWidth;

    private double _preferredListWidth;

    private double MaxListWidth => Math.Max(MinListWidth, ActualWidth - MinReaderWidth);

    private void SetListWidth(double width)
    {
        if (ActualWidth <= 0) return;
        _preferredListWidth = Math.Clamp(width, MinListWidth, MaxListWidth);
        ApplyListWidth();
    }

    private void ApplyListWidth()
    {
        if (ActualWidth <= 0 || ReadingBottom) return;
        // Der Lesebereich behält immer genug Platz, auch in einem schmalen Fenster.
        var clamped = Math.Clamp(_preferredListWidth, MinListWidth, MaxListWidth);
        if (Math.Abs(clamped - ListColumn.Width.Value) > 0.5) ListColumn.Width = new GridLength(clamped);
    }

    private void SaveListWidth()
    {
        var value = _preferredListWidth.ToString("0", System.Globalization.CultureInfo.InvariantCulture);
        _ = AppCore.Run(e => e.SetUiState("list_width", value));
    }

    // ---------- Lesebereich rechts oder unten (Kai 14.12.2026, wie Outlook und Thunderbird) ----------

    private const double MinListHeight = 140;
    private const double MinReaderHeight = 200;
    private double _preferredListHeight = -1; // -1: noch nie gezogen, dann gut vier Zehntel für die Liste

    /// <summary>Lesebereich unten: Liste oben, Mail darunter, Griff dazwischen hoch und runter ziehbar.</summary>
    public bool ReadingBottom { get; private set; }

    private double MaxListHeight => Math.Max(MinListHeight, ActualHeight - MinReaderHeight);

    public void ApplyReadingPane(bool bottom)
    {
        ReadingBottom = bottom;
        // Lesebereich unten: Liste in Spalten wie Outlook (Absender | Betreff | Datum), sonst gestapelt.
        if (MessageItem.Columns != bottom)
        {
            MessageItem.Columns = bottom;
            if (_all.Count > 0) ShowItems(Selected.Select(i => i.Id).ToHashSet());
        }
        ShowColumnHeader(bottom);
        if (bottom)
        {
            ListColumn.Width = new GridLength(1, GridUnitType.Star);
            ReaderColumn.Width = new GridLength(0);
            ReaderRow.Height = new GridLength(1, GridUnitType.Star);
            Place(ListPane, 0, 0, 3, 1);
            Place(Splitter, 1, 0, 3, 1);
            Place(Reader, 2, 0, 3, 1);
            Splitter.Width = double.NaN;
            Splitter.Height = 14;
            Splitter.Margin = new Thickness(0, -7, 0, -6);
            SplitterLine.Width = double.NaN;
            SplitterLine.Height = 1;
            SplitterLine.HorizontalAlignment = HorizontalAlignment.Stretch;
            SplitterLine.VerticalAlignment = VerticalAlignment.Center;
            SplitterGrip.Width = 30;
            SplitterGrip.Height = 6;
            SplitterDots.Orientation = Orientation.Horizontal;
            ToolTipService.SetToolTip(Splitter, "Ziehen, um die Höhe zu ändern");
            Splitter.SetUpDown(true);
            ApplyListHeight(force: true);
        }
        else
        {
            ReaderColumn.Width = new GridLength(1, GridUnitType.Star);
            ListRow.Height = new GridLength(1, GridUnitType.Star);
            ReaderRow.Height = GridLength.Auto;
            Place(ListPane, 0, 0, 1, 3);
            Place(Splitter, 0, 1, 1, 3);
            Place(Reader, 0, 2, 1, 3);
            Splitter.Height = double.NaN;
            Splitter.Width = 14;
            Splitter.Margin = new Thickness(-7, 0, -6, 0);
            SplitterLine.Height = double.NaN;
            SplitterLine.Width = 1;
            SplitterLine.HorizontalAlignment = HorizontalAlignment.Center;
            SplitterLine.VerticalAlignment = VerticalAlignment.Stretch;
            SplitterGrip.Width = 6;
            SplitterGrip.Height = 30;
            SplitterDots.Orientation = Orientation.Vertical;
            ToolTipService.SetToolTip(Splitter, "Ziehen, um die Breite zu ändern");
            Splitter.SetUpDown(false);
            ListColumn.Width = new GridLength(_preferredListWidth > 0 ? _preferredListWidth : ThemeService.Light.metrics.listWidth);
            ApplyListWidth();
        }
        // Das Zeichen zeigt, wohin ein Klick den Lesebereich legt.
        PaneToggleIcon.Data = (Geometry)Microsoft.UI.Xaml.Markup.XamlBindingHelper.ConvertValue(typeof(Geometry),
            bottom ? "M1,1 H14 V12 H1 Z M6,1 V12" : "M1,1 H14 V12 H1 Z M1,6.5 H14");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(PaneToggle, bottom ? "Lesebereich rechts" : "Lesebereich unten");
        ToolTipService.SetToolTip(PaneToggle, bottom ? "Lesebereich rechts" : "Lesebereich unten");
        // Die Webansicht zeichnet nach dem Umstellen sonst manchmal nichts: die offene Mail neu laden.
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, Reader.KickWeb);
    }

    private static void Place(FrameworkElement element, int row, int column, int columnSpan, int rowSpan)
    {
        Grid.SetRow(element, row);
        Grid.SetColumn(element, column);
        Grid.SetColumnSpan(element, columnSpan);
        Grid.SetRowSpan(element, rowSpan);
    }

    private void ApplyListHeight(bool force = false)
    {
        if (!ReadingBottom) return;
        if (_preferredListHeight < 0)
        {
            ListRow.Height = new GridLength(0.8, GridUnitType.Star);
            return;
        }
        var height = ActualHeight > 0 ? Math.Clamp(_preferredListHeight, MinListHeight, MaxListHeight) : _preferredListHeight;
        if (force || Math.Abs(height - ListRow.Height.Value) > 0.5 || ListRow.Height.IsStar) ListRow.Height = new GridLength(height);
    }

    private void SetListHeight(double height)
    {
        if (ActualHeight <= 0) return;
        _preferredListHeight = Math.Clamp(height, MinListHeight, MaxListHeight);
        ApplyListHeight();
    }

    /// <summary>Knopf über der Liste und Schalter in den Einstellungen: Lesebereich rechts oder unten.</summary>
    private void PaneToggle_Click(object sender, RoutedEventArgs e) => SetReadingPane(!ReadingBottom);

    public void SetReadingPane(bool bottom)
    {
        ApplyReadingPane(bottom);
        var value = bottom ? "bottom" : "right";
        _ = AppCore.Run(en => en.SetUiState("reading_pane", value));
    }

    private void Splitter_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        _dragging = Splitter.CapturePointer(e.Pointer);
        _dragStartX = ReadingBottom ? e.GetCurrentPoint(this).Position.Y : e.GetCurrentPoint(this).Position.X;
        _dragStartWidth = ReadingBottom ? ListPane.ActualHeight : ListColumn.Width.Value;
        _dragWidth = null;
        if (_dragging) Microsoft.UI.Xaml.Media.CompositionTarget.Rendering += Splitter_Frame;
        e.Handled = true;
    }

    /// <summary>Die Breite, die beim nächsten Bild gilt. Eine schnelle Maus meldet sich viel öfter, als gezeichnet wird.</summary>
    private double? _dragWidth;

    private void Splitter_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_dragging) return;
        // Nur merken: Jede Meldung sofort umzusetzen hieße, Liste und Mail mehrmals pro Bild neu anzuordnen, und das ruckelt.
        var at = e.GetCurrentPoint(this).Position;
        _dragWidth = _dragStartWidth + (ReadingBottom ? at.Y : at.X) - _dragStartX;
        e.Handled = true;
    }

    /// <summary>Einmal pro Bild: die zuletzt gemeldete Breite übernehmen.</summary>
    private void Splitter_Frame(object? sender, object e)
    {
        if (_dragWidth is not { } width) return;
        _dragWidth = null;
        if (ReadingBottom) SetListHeight(width);
        else SetListWidth(width);
    }

    private void Splitter_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        if (!_dragging) return;
        _dragging = false;
        Microsoft.UI.Xaml.Media.CompositionTarget.Rendering -= Splitter_Frame;
        if (_dragWidth is { } last)
        {
            if (ReadingBottom) SetListHeight(last);
            else SetListWidth(last);
        }
        _dragWidth = null;
        Splitter.ReleasePointerCapture(e.Pointer);
        SetSplitterHighlight(false);
        if (ReadingBottom)
        {
            var value = _preferredListHeight.ToString("0", System.Globalization.CultureInfo.InvariantCulture);
            _ = AppCore.Run(en => en.SetUiState("list_height", value));
        }
        else SaveListWidth();
    }

    private void Splitter_DoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (ReadingBottom)
        {
            SetListHeight(ActualHeight * 0.42);
            var value = _preferredListHeight.ToString("0", System.Globalization.CultureInfo.InvariantCulture);
            _ = AppCore.Run(en => en.SetUiState("list_height", value));
            return;
        }
        SetListWidth(ThemeService.Light.metrics.listWidth);
        SaveListWidth();
    }

    private void Splitter_PointerEntered(object sender, PointerRoutedEventArgs e) => SetSplitterHighlight(true);

    private void Splitter_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        if (!_dragging) SetSplitterHighlight(false);
    }

    private void SetSplitterHighlight(bool on)
    {
        var theme = ThemeService.For(ActualTheme);
        SplitterLine.Fill = Ui.Brush(on ? theme.colors.accent : theme.colors.separator);
        if (ReadingBottom) SplitterLine.Height = on ? 2 : 1;
        else SplitterLine.Width = on ? 2 : 1;
        SplitterGrip.Background = Ui.Brush(on ? theme.colors.accent : theme.colors.textTertiary, on ? (byte)255 : (byte)150);
        var dots = Ui.Brush(theme.colors.background);
        SplitterDot1.Fill = SplitterDot2.Fill = SplitterDot3.Fill = dots;
    }

    private async void Refresh_Click(object sender, RoutedEventArgs e)
    {
        if (App.Window != null) await App.Window.SyncAsync();
    }
}
