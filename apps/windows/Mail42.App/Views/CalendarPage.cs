using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Der Kalender: links der Monat mit sechs Wochen, die Woche oder ein einzelner Tag mit Stundenraster,
/// rechts „Als Nächstes“ und die Liste der Kalender.
/// Ein Klick auf einen Tag legt einen Termin an, ein Klick auf einen Termin öffnet ihn.
/// Was wo steht, rechnet der Kern aus; hier wird nur gezeichnet.
/// </summary>
public sealed class CalendarPage : UserControl
{
    private readonly Grid _root = new();
    private readonly TextBlock _title = new() { FontSize = 22, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center, MinWidth = 210 };
    private readonly Grid _weekdays = new();
    private readonly Grid _grid = new();
    private readonly StackPanel _agenda = new() { Spacing = 4 };
    private readonly StackPanel _calendars = new() { Spacing = 2 };
    // Suche: Solange etwas im Feld steht, zeigt die Seitenspalte die Treffer statt „Als Nächstes“.
    private readonly TextBox _search = new() { PlaceholderText = "Termine suchen", FontSize = 13, CornerRadius = new CornerRadius(8) };
    private readonly StackPanel _results = new() { Spacing = 4, Visibility = Visibility.Collapsed };
    private int _searchVersion;
    private readonly Border _monthFrame = new() { CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1) };
    private readonly Border _side = new() { CornerRadius = new CornerRadius(12), Padding = new Thickness(18, 16, 14, 16) };
    private readonly Button _previous;
    private readonly Button _next;
    private readonly Button _today;
    private readonly Button _add;

    private CalendarMonth? _month;
    private int _year;
    private uint _monthNumber;
    private int _chips = 3;
    private int _version;

    // Ansicht: „month“, „week“ oder „day“. Woche und Tag zeichnet WeekView.
    private string _mode = "month";
    private readonly Grid _monthGrid = new();
    private readonly WeekView _weekView = new();
    private CalendarWeek? _week;
    /// <summary>Ein Zeitpunkt in der gezeigten Woche oder am gezeigten Tag; 0 = heute.</summary>
    private long _anchor;
    private readonly StackPanel _modes = new() { Orientation = Orientation.Horizontal, Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
    private readonly Dictionary<string, Button> _modeButtons = new();

    public CalendarPage()
    {
        _root.Padding = new Thickness(28, 22, 28, 24);
        _root.RowSpacing = 16;
        _root.ColumnSpacing = 20;
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(300) });

        _previous = RoundButton("", "Vorheriger Monat", "CalendarPrevious");
        _next = RoundButton("", "Nächster Monat", "CalendarNext");
        _today = new Button { Content = "Heute", Height = 30, MinHeight = 30, Padding = new Thickness(14, 0, 14, 0), CornerRadius = new CornerRadius(15), FontSize = 13, BorderThickness = new Thickness(1), Margin = new Thickness(8, 0, 0, 0) };
        _add = new Button { Height = 32, MinHeight = 32, Padding = new Thickness(14, 0, 16, 0), CornerRadius = new CornerRadius(16), BorderThickness = new Thickness(0), HorizontalAlignment = HorizontalAlignment.Right };
        AutomationProperties.SetAutomationId(_today, "CalendarToday");
        AutomationProperties.SetAutomationId(_add, "CalendarAdd");
        AutomationProperties.SetAutomationId(_title, "CalendarTitle");
        AutomationProperties.SetName(_add, "Neuer Termin");

        var head = new Grid();
        var left = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        left.Children.Add(_title);
        left.Children.Add(_previous);
        left.Children.Add(_next);
        left.Children.Add(_today);
        head.Children.Add(left);
        // Tag, Woche, Monat: schlichte Wörter, das gewählte ist hinterlegt.
        foreach (var (key, label, id) in new[] { ("day", "Tag", "CalendarModeDay"), ("week", "Woche", "CalendarModeWeek"), ("month", "Monat", "CalendarModeMonth") })
        {
            var button = new Button { Content = label, Height = 30, MinHeight = 30, MinWidth = 0, Padding = new Thickness(12, 0, 12, 0), CornerRadius = new CornerRadius(8), FontSize = 13, BorderThickness = new Thickness(0) };
            AutomationProperties.SetAutomationId(button, id);
            button.Click += (_, _) => SetMode(key);
            _modeButtons[key] = button;
            _modes.Children.Add(button);
        }
        var right = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 14, HorizontalAlignment = HorizontalAlignment.Right };
        right.Children.Add(_modes);
        right.Children.Add(_add);
        head.Children.Add(right);
        Grid.SetColumnSpan(head, 2);
        _root.Children.Add(head);

        for (var i = 0; i < 7; i++)
        {
            _weekdays.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            _grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        }
        for (var i = 0; i < 6; i++) _grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var month = _monthGrid;
        month.RowDefinitions.Add(new RowDefinition { Height = new GridLength(34) });
        month.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        month.Children.Add(_weekdays);
        Grid.SetRow(_grid, 1);
        month.Children.Add(_grid);
        _monthFrame.Child = month;
        Grid.SetRow(_monthFrame, 1);
        _root.Children.Add(_monthFrame);

        var sideContent = new StackPanel { Spacing = 18 };
        sideContent.Children.Add(_search);
        sideContent.Children.Add(_results);
        sideContent.Children.Add(_agenda);
        AutomationProperties.SetAutomationId(_search, "CalendarSearch");
        AutomationProperties.SetName(_search, "Termine suchen");
        _search.TextChanged += (_, _) => _ = SearchAsync();
        sideContent.Children.Add(_calendars);
        _side.Child = new ScrollViewer { Content = sideContent, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(0, 0, 8, 0) };
        Grid.SetRow(_side, 1);
        Grid.SetColumn(_side, 1);
        _root.Children.Add(_side);
        Content = _root;
        AutomationProperties.SetAutomationId(_grid, "CalendarGrid");
        AutomationProperties.SetAutomationId(_agenda, "CalendarAgenda");

        _previous.Click += (_, _) =>
        {
            if (_mode == "month") { if (_month != null) Go(_month.prevYear, _month.prevMonth); }
            else if (_week != null) GoTo(_week.prevStart);
        };
        _next.Click += (_, _) =>
        {
            if (_mode == "month") { if (_month != null) Go(_month.nextYear, _month.nextMonth); }
            else if (_week != null) GoTo(_week.nextStart);
        };
        _today.Click += (_, _) =>
        {
            if (_mode == "month") Go(0, 0);
            else GoTo(0);
        };
        _weekView.OpenEvent += async ev => await OpenAsync(ev);
        _weekView.NewAt += async start => await EditAsync(0, start);
        _weekView.OpenDay += start => SetMode("day", start);
        _weekView.MoveEvent += async (ev, start) => await MoveAsync(ev, start);
        try
        {
            var saved = AppCore.Engine.UiState("calendar_mode");
            if (saved is "week" or "day") _mode = saved;
        }
        catch (Exception e)
        {
            Log.Write("Kalenderansicht: " + e.Message);
        }
        ApplyMode();
        _add.Click += async (_, _) => await EditAsync(0, 0);

        Loaded += (_, _) =>
        {
            ApplyColors();
            _ = LoadAsync();
        };
        ActualThemeChanged += (_, _) =>
        {
            ApplyColors();
            Draw();
            if (_week != null && _mode != "month") _weekView.Show(_week, Colors);
        };
        _grid.SizeChanged += (_, e) =>
        {
            // So viele Termine, wie in ein Kästchen passen; der Rest steht als „+2 weitere“ darunter.
            var chips = Math.Clamp((int)((e.NewSize.Height / 6 - 52) / 23), 1, 5);
            if (chips == _chips) return;
            _chips = chips;
            Draw();
        };
    }

    private ThemeColors Colors => ThemeService.For(ActualTheme).colors;

    private Button RoundButton(string glyph, string tip, string id)
    {
        var button = new Button
        {
            Content = new FontIcon { Glyph = glyph, FontSize = 12 },
            Width = 30,
            Height = 30,
            MinHeight = 30,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(15),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
        };
        ToolTipService.SetToolTip(button, tip);
        AutomationProperties.SetAutomationId(button, id);
        AutomationProperties.SetName(button, tip);
        return button;
    }

    private void ApplyColors()
    {
        var c = Colors;
        _root.Background = Ui.Brush(c.list);
        _title.Foreground = Ui.Brush(c.textPrimary);
        _monthFrame.BorderBrush = Ui.Brush(c.separator);
        _monthFrame.Background = Ui.Brush(c.list);
        _side.Background = Ui.Brush(c.surface);
        foreach (var b in new[] { _previous, _next }) ((FontIcon)b.Content).Foreground = Ui.Brush(c.textSecondary);
        _today.Background = Ui.Brush(c.list);
        _today.BorderBrush = Ui.Brush(c.separator);
        _today.Foreground = Ui.Brush(c.textPrimary);
        _add.Background = Ui.Brush(c.textPrimary);
        var plus = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        plus.Children.Add(new FontIcon { Glyph = "", FontSize = 11, Foreground = Ui.Brush(c.list) });
        plus.Children.Add(new TextBlock { Text = "Neuer Termin", FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.list) });
        _add.Content = plus;
        var none = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        foreach (var (key, button) in _modeButtons)
        {
            var on = key == _mode;
            var back = on ? Ui.Brush(c.surface) : none;
            var text = Ui.Brush(on ? c.textPrimary : c.textSecondary);
            button.Background = back;
            button.Foreground = text;
            button.FontWeight = on ? FontWeights.SemiBold : FontWeights.Normal;
            button.Resources["ButtonBackground"] = back;
            button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(c.surface);
            button.Resources["ButtonBackgroundPressed"] = Ui.Brush(c.surface);
            button.Resources["ButtonForeground"] = text;
            button.Resources["ButtonForegroundPointerOver"] = Ui.Brush(c.textPrimary);
            button.Resources["ButtonForegroundPressed"] = Ui.Brush(c.textPrimary);
        }
    }

    /// <summary>Zeigt Monat, Woche oder Tag und merkt sich die Wahl. `day`: genau diesen Tag zeigen.</summary>
    private void SetMode(string mode, long? day = null)
    {
        if (mode == _mode && day == null) return;
        if (day != null)
        {
            _anchor = day.Value;
        }
        else if (_mode == "month")
        {
            // Aus dem Monat heraus: heute, wenn der Monat heute enthält, sonst der Erste dieses Monats.
            var days = _month?.days.Where(d => d.inMonth).ToList();
            _anchor = days != null && days.Count > 0 && !days.Any(d => d.today) ? days[0].start : 0;
        }
        else if (mode == "month" && _week != null && _week.days.Count > 0)
        {
            // Zurück in den Monat, in dem die Mitte der gezeigten Woche liegt.
            var key = _week.days[_week.days.Count / 2].dateKey.Split('-');
            if (key.Length == 3 && int.TryParse(key[0], out var y) && uint.TryParse(key[1], out var m))
            {
                _year = y;
                _monthNumber = m;
            }
        }
        else if (mode == "day" && _week != null && _week.days.Count > 0)
        {
            // Aus der Woche in den Tag: heute, wenn er in der Woche liegt, sonst ihr erster Tag.
            _anchor = (_week.days.FirstOrDefault(d => d.today) ?? _week.days[0]).start;
        }
        else if (mode == "week" && _week != null && _week.days.Count > 0)
        {
            _anchor = _week.days[0].start;
        }
        _mode = mode;
        _weekView.ResetScroll();
        ApplyMode();
        ApplyColors();
        var store = mode;
        _ = AppCore.Run(en => en.SetUiState("calendar_mode", store));
        _ = LoadAsync();
    }

    private void ApplyMode()
    {
        var month = _mode == "month";
        var wanted = month ? (UIElement)_monthGrid : _weekView.Root;
        if (!ReferenceEquals(_monthFrame.Child, wanted)) _monthFrame.Child = wanted;
        _title.MinWidth = _mode switch { "month" => 210, "week" => 290, _ => 350 };
        var (before, after) = _mode switch
        {
            "month" => ("Vorheriger Monat", "Nächster Monat"),
            "week" => ("Vorherige Woche", "Nächste Woche"),
            _ => ("Vorheriger Tag", "Nächster Tag"),
        };
        foreach (var (button, tip) in new[] { (_previous, before), (_next, after) })
        {
            ToolTipService.SetToolTip(button, tip);
            AutomationProperties.SetName(button, tip);
        }
    }

    private void GoTo(long start)
    {
        _anchor = start;
        _ = LoadAsync();
    }

    private void Go(int year, uint month)
    {
        _year = year;
        _monthNumber = month;
        _ = LoadAsync();
    }

    /// <summary>Lädt den Monat neu (nach dem Speichern, Löschen oder einer beantworteten Einladung).</summary>
    public Task Reload() => LoadAsync();

    private bool _loadedOnce;

    private async Task LoadAsync()
    {
        // Nach jeder Änderung im Kalender zieht die Vorschau in der Seitenleiste nach.
        if (_loadedOnce && App.Window != null) _ = App.Window.RefreshAgendaAsync();
        _loadedOnce = true;
        var version = ++_version;
        var (year, month) = (_year, _monthNumber);
        var (mode, anchor) = (_mode, _anchor);
        try
        {
            if (mode != "month")
            {
                var (week, soon, list) = await AppCore.Run(en => (
                    en.CalendarWeek(anchor, mode == "day" ? 1u : 7u),
                    en.CalendarAgenda(30),
                    en.Calendars()));
                if (version != _version) return;
                _week = week;
                _title.Text = week.title;
                _weekView.Show(week, Colors);
                DrawAgenda(soon);
                DrawCalendars(list);
                if (_search.Text.Trim().Length > 0) _ = SearchAsync();
                return;
            }
            var (data, agenda, calendars) = await AppCore.Run(en => (
                year == 0 ? en.CalendarToday() : en.CalendarMonth(year, month),
                en.CalendarAgenda(30),
                en.Calendars()));
            if (version != _version) return;
            _month = data;
            _year = data.year;
            _monthNumber = data.month;
            Draw();
            DrawAgenda(agenda);
            DrawCalendars(calendars);
            if (_search.Text.Trim().Length > 0) _ = SearchAsync();
        }
        catch (Exception e)
        {
            Log.Write("Kalender: " + e);
            App.Window?.ShowMessage("Der Kalender ließ sich nicht laden: " + e.Message);
        }
    }

    private void Draw()
    {
        if (_month == null || _mode != "month") return;
        var c = Colors;
        _title.Text = _month.title;
        _weekdays.Children.Clear();
        for (var i = 0; i < _month.weekdays.Count && i < 7; i++)
        {
            var name = new TextBlock
            {
                Text = _month.weekdays[i],
                FontSize = 12,
                FontWeight = FontWeights.SemiBold,
                Foreground = Ui.Brush(i >= 5 ? c.textTertiary : c.textSecondary),
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(12, 0, 0, 0),
            };
            Grid.SetColumn(name, i);
            _weekdays.Children.Add(name);
        }
        _grid.Children.Clear();
        for (var i = 0; i < _month.days.Count && i < 42; i++)
        {
            var cell = Cell(_month.days[i], c);
            Grid.SetRow(cell, i / 7);
            Grid.SetColumn(cell, i % 7);
            _grid.Children.Add(cell);
        }
    }

    private FrameworkElement Cell(CalendarDay day, ThemeColors c)
    {
        var cell = new Grid();
        // Der ganze Tag ist ein Knopf: Klick legt einen Termin an diesem Tag an.
        var whole = new Button
        {
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Left,
            VerticalContentAlignment = VerticalAlignment.Top,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(0),
            BorderThickness = new Thickness(0, 1, 1, 0),
            BorderBrush = Ui.Brush(c.separator),
            Background = day.weekend && day.inMonth ? Ui.Brush(c.surface, 110) : new SolidColorBrush(Microsoft.UI.Colors.Transparent),
        };
        AutomationProperties.SetAutomationId(whole, "CalDay_" + day.dateKey);
        AutomationProperties.SetName(whole, day.events.Count == 0 ? day.label : $"{day.label}, {day.events.Count} {(day.events.Count == 1 ? "Termin" : "Termine")}");
        whole.Click += async (_, _) => await EditAsync(0, day.start);

        var number = new TextBlock
        {
            Text = day.day.ToString(),
            FontSize = 12.5,
            FontWeight = day.today ? FontWeights.SemiBold : FontWeights.Normal,
            Foreground = Ui.Brush(day.today ? c.list : day.inMonth ? c.textPrimary : c.textTertiary),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        whole.Content = new Border
        {
            Child = number,
            Width = 24,
            Height = 24,
            CornerRadius = new CornerRadius(12),
            Margin = new Thickness(6, 5, 0, 0),
            Background = day.today ? Ui.Brush(c.accent) : new SolidColorBrush(Microsoft.UI.Colors.Transparent),
        };
        cell.Children.Add(whole);

        var list = new StackPanel { Spacing = 2, Margin = new Thickness(5, 32, 6, 0), VerticalAlignment = VerticalAlignment.Top };
        var shown = day.events.Count > _chips ? _chips - 1 : day.events.Count;
        for (var i = 0; i < shown; i++) list.Children.Add(Chip(day.events[i], day, i, c));
        if (day.events.Count > shown)
        {
            var more = new TextBlock
            {
                Text = $"+{day.events.Count - shown} weitere",
                FontSize = 11,
                Foreground = Ui.Brush(c.textSecondary),
                Margin = new Thickness(6, 1, 0, 0),
                IsHitTestVisible = false,
            };
            list.Children.Add(more);
        }
        if (!day.inMonth) list.Opacity = 0.55;
        cell.Children.Add(list);
        return cell;
    }

    private Button Chip(CalendarEvent ev, CalendarDay day, int index, ThemeColors c)
    {
        var row = new Grid { ColumnSpacing = 5 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var solid = ev.allDay;
        if (!solid)
        {
            row.Children.Add(new Border { Width = 3, CornerRadius = new CornerRadius(1.5), Background = Ui.Brush(ev.color), Margin = new Thickness(0, 2, 0, 2) });
        }
        var text = new TextBlock
        {
            FontSize = 11.5,
            TextTrimming = TextTrimming.CharacterEllipsis,
            Foreground = solid ? new SolidColorBrush(Microsoft.UI.Colors.White) : Ui.Brush(c.textPrimary),
            VerticalAlignment = VerticalAlignment.Center,
        };
        if (!solid) text.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = ev.startLabel + "  ", Foreground = Ui.Brush(c.textSecondary) });
        text.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = ev.title, FontWeight = FontWeights.SemiBold });
        Grid.SetColumn(text, 1);
        row.Children.Add(text);
        var chip = new Button
        {
            Content = row,
            Height = 21,
            MinHeight = 21,
            Padding = new Thickness(solid ? 2 : 4, 0, 6, 0),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            CornerRadius = new CornerRadius(5),
            BorderThickness = new Thickness(0),
            Background = solid ? Ui.Brush(ev.color) : Ui.Brush(ev.color, 34),
            Opacity = ev.myStatus == "tentative" ? 0.65 : 1,
        };
        ToolTipService.SetToolTip(chip, ev.location.Length > 0 ? $"{ev.title}\n{ev.timeLabel} · {ev.location}" : $"{ev.title}\n{ev.timeLabel}");
        AutomationProperties.SetAutomationId(chip, $"CalEvent_{day.dateKey}_{index}");
        AutomationProperties.SetName(chip, $"{ev.title}, {ev.timeLabel}");
        chip.Click += async (_, _) => await OpenAsync(ev);
        return chip;
    }

    /// <summary>Sucht, was im Feld steht, und zeigt die Treffer: Bevorstehendes zuerst, dann Vergangenes.</summary>
    private async Task SearchAsync()
    {
        var version = ++_searchVersion;
        var query = _search.Text.Trim();
        if (query.Length == 0)
        {
            _results.Visibility = Visibility.Collapsed;
            _agenda.Visibility = Visibility.Visible;
            return;
        }
        try
        {
            var found = await AppCore.Run(en => en.SearchEvents(query, 30));
            if (version != _searchVersion) return;
            var c = Colors;
            _results.Children.Clear();
            _results.Children.Add(new TextBlock
            {
                Text = found.Count == 0 ? "Keine Treffer" : found.Count == 1 ? "1 Treffer" : $"{found.Count} Treffer",
                FontSize = 15,
                FontWeight = FontWeights.SemiBold,
                Foreground = Ui.Brush(c.textPrimary),
                Margin = new Thickness(0, 0, 0, 4),
            });
            AutomationProperties.SetAutomationId(_results.Children[0], "CalendarSearchCount");
            var now = DateTimeOffset.Now.ToUnixTimeSeconds();
            for (var i = 0; i < found.Count; i++)
            {
                var ev = found[i];
                var row = new Grid { ColumnSpacing = 10 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.Children.Add(new Border { Width = 3, CornerRadius = new CornerRadius(1.5), Background = Ui.Brush(ev.color), Margin = new Thickness(0, 3, 0, 3) });
                var text = new StackPanel();
                text.Children.Add(new TextBlock { Text = ev.title, FontSize = 13.5, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), TextTrimming = TextTrimming.CharacterEllipsis });
                text.Children.Add(new TextBlock
                {
                    Text = ev.repeatLabel.Length > 0 ? $"{ev.whenLabel} · {ev.repeatLabel}" : ev.whenLabel,
                    FontSize = 12,
                    Foreground = Ui.Brush(c.textSecondary),
                    TextWrapping = TextWrapping.Wrap,
                });
                if (ev.location.Length > 0)
                {
                    text.Children.Add(new TextBlock { Text = ev.location, FontSize = 12, Foreground = Ui.Brush(c.textSecondary), TextTrimming = TextTrimming.CharacterEllipsis });
                }
                Grid.SetColumn(text, 1);
                row.Children.Add(text);
                var button = new Button
                {
                    Content = row,
                    HorizontalAlignment = HorizontalAlignment.Stretch,
                    HorizontalContentAlignment = HorizontalAlignment.Stretch,
                    Padding = new Thickness(6, 6, 6, 7),
                    Margin = new Thickness(-6, 0, 0, 0),
                    CornerRadius = new CornerRadius(8),
                    BorderThickness = new Thickness(0),
                    Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                    // Vergangenes tritt zurück.
                    Opacity = ev.end < now ? 0.6 : 1,
                };
                AutomationProperties.SetAutomationId(button, "SearchEvent" + i);
                AutomationProperties.SetName(button, $"{ev.title}, {ev.whenLabel}");
                button.Click += async (_, _) => await OpenAsync(ev);
                _results.Children.Add(button);
            }
            _agenda.Visibility = Visibility.Collapsed;
            _results.Visibility = Visibility.Visible;
        }
        catch (Exception e)
        {
            Log.Write("Termine suchen: " + e.Message);
        }
    }

    private void DrawAgenda(List<AgendaDay> days)
    {
        var c = Colors;
        _agenda.Children.Clear();
        _agenda.Children.Add(new TextBlock { Text = "Als Nächstes", FontSize = 15, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), Margin = new Thickness(0, 0, 0, 4) });
        if (days.Count == 0)
        {
            _agenda.Children.Add(new TextBlock { Text = "In den nächsten 30 Tagen steht nichts an.", FontSize = 13, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap });
            return;
        }
        var rows = 0;
        foreach (var day in days)
        {
            if (rows >= 12) break;
            _agenda.Children.Add(new TextBlock
            {
                Text = day.title.ToUpperInvariant(),
                FontSize = 11,
                FontWeight = FontWeights.SemiBold,
                CharacterSpacing = 40,
                Foreground = Ui.Brush(day.title == "Heute" ? c.accent : c.textTertiary),
                Margin = new Thickness(0, 10, 0, 2),
            });
            foreach (var ev in day.events)
            {
                var row = new Grid { ColumnSpacing = 10 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.Children.Add(new Border { Width = 4, CornerRadius = new CornerRadius(2), Background = Ui.Brush(ev.color), Margin = new Thickness(0, 3, 0, 3) });
                var text = new StackPanel { Spacing = 1 };
                text.Children.Add(new TextBlock { Text = ev.title, FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), TextTrimming = TextTrimming.CharacterEllipsis });
                text.Children.Add(new TextBlock
                {
                    Text = ev.location.Length > 0 ? $"{ev.timeLabel} · {ev.location}" : ev.timeLabel,
                    FontSize = 12,
                    Foreground = Ui.Brush(c.textSecondary),
                    TextTrimming = TextTrimming.CharacterEllipsis,
                });
                Grid.SetColumn(text, 1);
                row.Children.Add(text);
                var button = new Button
                {
                    Content = row,
                    HorizontalAlignment = HorizontalAlignment.Stretch,
                    HorizontalContentAlignment = HorizontalAlignment.Stretch,
                    Padding = new Thickness(6, 6, 6, 7),
                    Margin = new Thickness(-6, 0, 0, 0),
                    CornerRadius = new CornerRadius(8),
                    BorderThickness = new Thickness(0),
                    Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                };
                AutomationProperties.SetAutomationId(button, "AgendaEvent" + rows);
                AutomationProperties.SetName(button, $"{ev.title}, {day.title}, {ev.timeLabel}");
                var opened = ev;
                button.Click += async (_, _) => await OpenAsync(opened);
                _agenda.Children.Add(button);
                rows++;
            }
        }
    }

    private void DrawCalendars(List<CalendarInfo> calendars)
    {
        var c = Colors;
        _calendars.Children.Clear();
        _calendars.Children.Add(new TextBlock { Text = "Kalender", FontSize = 15, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), Margin = new Thickness(0, 0, 0, 6) });
        foreach (var calendar in calendars)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
            row.Children.Add(new Border
            {
                Width = 14,
                Height = 14,
                CornerRadius = new CornerRadius(4),
                BorderThickness = new Thickness(1.5),
                BorderBrush = Ui.Brush(calendar.color),
                Background = calendar.visible ? Ui.Brush(calendar.color) : new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                VerticalAlignment = VerticalAlignment.Center,
            });
            row.Children.Add(new TextBlock { Text = calendar.name, FontSize = 13, Foreground = Ui.Brush(calendar.visible ? c.textPrimary : c.textSecondary), VerticalAlignment = VerticalAlignment.Center });
            if (calendar.remote)
            {
                row.Children.Add(new TextBlock { Text = calendar.source, FontSize = 11.5, Foreground = Ui.Brush(c.textTertiary), VerticalAlignment = VerticalAlignment.Center });
            }
            var button = new Button
            {
                Content = row,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left,
                Padding = new Thickness(6, 5, 6, 6),
                Margin = new Thickness(-6, 0, 0, 0),
                CornerRadius = new CornerRadius(8),
                BorderThickness = new Thickness(0),
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            };
            ToolTipService.SetToolTip(button, calendar.visible ? "Ausblenden" : "Einblenden");
            AutomationProperties.SetAutomationId(button, "CalendarToggle_" + calendar.name);
            AutomationProperties.SetName(button, calendar.visible ? $"{calendar.name}, eingeblendet" : $"{calendar.name}, ausgeblendet");
            var (id, visible) = (calendar.id, calendar.visible);
            button.Click += async (_, _) =>
            {
                try
                {
                    await AppCore.Run(en => en.SetCalendarVisible(id, !visible));
                    await LoadAsync();
                }
                catch (Exception e)
                {
                    Log.Write("Kalender ein-/ausblenden: " + e);
                }
            };
            _calendars.Children.Add(button);
        }
        var servers = new Button
        {
            Content = new TextBlock { Text = "Server verbinden …", FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary) },
            Padding = new Thickness(6, 5, 8, 6),
            Margin = new Thickness(-6, 8, 0, 0),
            CornerRadius = new CornerRadius(8),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
        };
        ToolTipService.SetToolTip(servers, "Kalender von einem Server einbinden und abgleichen");
        AutomationProperties.SetAutomationId(servers, "CalendarServers");
        servers.Click += async (_, _) =>
        {
            try
            {
                if (await ServerDialog.ShowAsync(XamlRoot, ActualTheme)) await LoadAsync();
            }
            catch (Exception e)
            {
                Log.Write("Server-Dialog: " + e);
            }
        };
        _calendars.Children.Add(servers);
    }

    /// <summary>Öffnet den Termin (oder einen neuen ab `start`) und lädt danach neu, wenn sich etwas geändert hat.</summary>
    private Task EditAsync(long eventId, long start) => ShowAsync(en => eventId != 0 ? en.EditEvent(eventId) : en.NewEvent(start));

    /// <summary>
    /// Öffnet einen Termin aus einer der Ansichten. Gehört er zu einer Serie, wird erst gefragt:
    /// nur dieser eine Termin oder die ganze Serie.
    /// </summary>
    private async Task OpenAsync(CalendarEvent ev)
    {
        if (!ev.series)
        {
            await EditAsync(ev.id, 0);
            return;
        }
        var ask = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = "Termin einer Serie",
            Content = new TextBlock { Text = $"„{ev.title}“ gehört zu einer Serie. Was möchtest du öffnen?", TextWrapping = TextWrapping.Wrap },
            PrimaryButtonText = "Nur diesen Termin",
            SecondaryButtonText = "Ganze Serie",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
        };
        var choice = await ask.ShowAsync();
        if (choice == ContentDialogResult.Primary) await ShowAsync(en => en.EditOccurrence(ev.id, ev.start));
        else if (choice == ContentDialogResult.Secondary) await ShowAsync(en => en.EditSeries(ev.id));
    }

    /// <summary>Ein Termin wurde im Raster an eine andere Stelle gezogen. Bei einer Serie wandert nur dieser eine.</summary>
    private async Task MoveAsync(CalendarEvent ev, long start)
    {
        try
        {
            var outcome = await AppCore.Run(en => en.MoveEvent(ev.id, ev.start, start));
            var text = outcome.warning == "" ? outcome.message : $"{outcome.message}. {outcome.warning}";
            if (outcome.message != "Gespeichert" || outcome.warning != "") App.Window?.ShowMessage(text);
            App.Window?.CheckReminders();
        }
        catch (Exception e)
        {
            Log.Write("Termin verschieben: " + e);
            App.Window?.ShowMessage(e.Message);
        }
        // Auch nach einem Fehler neu zeichnen: Der Termin springt dann an seinen alten Platz zurück.
        await LoadAsync();
    }

    private async Task ShowAsync(Func<MailEngine, EventDraft> load)
    {
        try
        {
            var draft = await AppCore.Run(load);
            if (await EventDialog.ShowAsync(XamlRoot, ActualTheme, draft))
            {
                await LoadAsync();
                // Ein Termin, der gleich anfängt, erinnert sofort.
                App.Window?.CheckReminders();
            }
        }
        catch (Exception e)
        {
            Log.Write("Termin öffnen: " + e);
            App.Window?.ShowMessage(e.Message);
        }
    }
}
