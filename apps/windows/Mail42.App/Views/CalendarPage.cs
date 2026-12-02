using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Der Kalender: links der Monat mit sechs Wochen, rechts „Als Nächstes“ und die Liste der Kalender.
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
        head.Children.Add(_add);
        Grid.SetColumnSpan(head, 2);
        _root.Children.Add(head);

        for (var i = 0; i < 7; i++)
        {
            _weekdays.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            _grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        }
        for (var i = 0; i < 6; i++) _grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var month = new Grid();
        month.RowDefinitions.Add(new RowDefinition { Height = new GridLength(34) });
        month.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        month.Children.Add(_weekdays);
        Grid.SetRow(_grid, 1);
        month.Children.Add(_grid);
        _monthFrame.Child = month;
        Grid.SetRow(_monthFrame, 1);
        _root.Children.Add(_monthFrame);

        var sideContent = new StackPanel { Spacing = 18 };
        sideContent.Children.Add(_agenda);
        sideContent.Children.Add(_calendars);
        _side.Child = new ScrollViewer { Content = sideContent, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(0, 0, 8, 0) };
        Grid.SetRow(_side, 1);
        Grid.SetColumn(_side, 1);
        _root.Children.Add(_side);
        Content = _root;
        AutomationProperties.SetAutomationId(_grid, "CalendarGrid");
        AutomationProperties.SetAutomationId(_agenda, "CalendarAgenda");

        _previous.Click += (_, _) => { if (_month != null) Go(_month.prevYear, _month.prevMonth); };
        _next.Click += (_, _) => { if (_month != null) Go(_month.nextYear, _month.nextMonth); };
        _today.Click += (_, _) => Go(0, 0);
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
    }

    private void Go(int year, uint month)
    {
        _year = year;
        _monthNumber = month;
        _ = LoadAsync();
    }

    /// <summary>Lädt den Monat neu (nach dem Speichern, Löschen oder einer beantworteten Einladung).</summary>
    public Task Reload() => LoadAsync();

    private async Task LoadAsync()
    {
        var version = ++_version;
        var (year, month) = (_year, _monthNumber);
        try
        {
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
        }
        catch (Exception e)
        {
            Log.Write("Kalender: " + e);
            App.Window?.ShowMessage("Der Kalender ließ sich nicht laden: " + e.Message);
        }
    }

    private void Draw()
    {
        if (_month == null) return;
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
        chip.Click += async (_, _) => await EditAsync(ev.id, 0);
        return chip;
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
                var id = ev.id;
                button.Click += async (_, _) => await EditAsync(id, 0);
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
    private async Task EditAsync(long eventId, long start)
    {
        try
        {
            var draft = await AppCore.Run(en => eventId != 0 ? en.EditEvent(eventId) : en.NewEvent(start));
            if (await EventDialog.ShowAsync(XamlRoot, ActualTheme, draft)) await LoadAsync();
        }
        catch (Exception e)
        {
            Log.Write("Termin öffnen: " + e);
            App.Window?.ShowMessage(e.Message);
        }
    }
}
