using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Wochen- und Tagesansicht des Kalenders: oben die Tage mit den ganztägigen Terminen, darunter das
/// Stundenraster über 24 Stunden zum Rollen. Wo ein Termin steht und wie breit er ist, rechnet der Kern aus
/// (Minuten ab Mitternacht, Spalte bei Überschneidung); hier wird nur gezeichnet.
/// Maße, auf allen Plattformen gleich: Stunde 46, Spalte der Uhrzeiten 54, Kopf eines Tages 46.
/// </summary>
public sealed class WeekView
{
    private const double Hour = 46;
    private const double Times = 54;

    private readonly Grid _root = new();
    private readonly Grid _head = new();
    private readonly Grid _body = new() { Height = 24 * Hour };
    private readonly ScrollViewer _scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
    private bool _scrollPending = true;

    /// <summary>Ein Termin wurde angeklickt.</summary>
    public event Action<CalendarEvent>? OpenEvent;

    /// <summary>Eine freie Stelle wurde angeklickt: neuer Termin ab dieser Zeit (auf halbe Stunden gerundet).</summary>
    public event Action<long>? NewAt;

    /// <summary>Ein Termin wurde mit der Maus an eine andere Stelle gezogen: der Termin und sein neuer Beginn.</summary>
    public event Action<CalendarEvent, long>? MoveEvent;

    /// <summary>Die Zahl über einem Tag wurde angeklickt: diesen Tag einzeln zeigen.</summary>
    public event Action<long>? OpenDay;

    public WeekView()
    {
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _root.Children.Add(_head);
        _scroll.Content = _body;
        Grid.SetRow(_scroll, 1);
        _root.Children.Add(_scroll);
        AutomationProperties.SetAutomationId(_scroll, "WeekGrid");
    }

    public FrameworkElement Root => _root;

    /// <summary>Beim nächsten Zeichnen wieder zum Anfang des Arbeitstages rollen (nach einem Wechsel der Ansicht).</summary>
    public void ResetScroll() => _scrollPending = true;

    public void Show(CalendarWeek week, ThemeColors c)
    {
        var none = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        var line = Ui.Brush(c.separator);
        var count = week.days.Count;

        // ---------- Kopf: Wochentag, Zahl, ganztägige Termine ----------
        _head.Children.Clear();
        _head.ColumnDefinitions.Clear();
        _head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Times) });
        for (var i = 0; i < count; i++) _head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _head.BorderBrush = line;
        _head.BorderThickness = new Thickness(0, 0, 0, 1);
        var kw = new TextBlock
        {
            Text = "KW " + week.week,
            FontSize = 10.5,
            Foreground = Ui.Brush(c.textTertiary),
            HorizontalAlignment = HorizontalAlignment.Center,
            Margin = new Thickness(0, 17, 0, 0),
        };
        _head.Children.Add(kw);
        for (var i = 0; i < count; i++)
        {
            var day = week.days[i];
            var column = new StackPanel { Margin = new Thickness(0, 0, 0, 6) };
            var top = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7, Height = 46, Margin = new Thickness(10, 0, 0, 0) };
            top.Children.Add(new TextBlock
            {
                Text = day.weekday,
                FontSize = 12,
                FontWeight = FontWeights.SemiBold,
                Foreground = Ui.Brush(day.weekend ? c.textTertiary : c.textSecondary),
                VerticalAlignment = VerticalAlignment.Center,
            });
            var number = new Button
            {
                Content = new TextBlock
                {
                    Text = day.day.ToString(),
                    FontSize = 14,
                    FontWeight = day.today ? FontWeights.SemiBold : FontWeights.Normal,
                    Foreground = Ui.Brush(day.today ? c.list : c.textPrimary),
                },
                Width = 28,
                Height = 28,
                MinHeight = 28,
                MinWidth = 28,
                Padding = new Thickness(0),
                CornerRadius = new CornerRadius(14),
                BorderThickness = new Thickness(0),
                Background = day.today ? Ui.Brush(c.accent) : none,
                VerticalAlignment = VerticalAlignment.Center,
            };
            if (day.today)
            {
                number.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(c.accent);
                number.Resources["ButtonBackgroundPressed"] = Ui.Brush(c.accent);
            }
            AutomationProperties.SetAutomationId(number, "WeekDay_" + day.dateKey);
            AutomationProperties.SetName(number, day.label);
            ToolTipService.SetToolTip(number, day.label);
            number.Click += (_, _) => OpenDay?.Invoke(day.start);
            top.Children.Add(number);
            column.Children.Add(top);

            var shown = day.allDay.Count > 3 ? 2 : day.allDay.Count;
            for (var n = 0; n < shown; n++) column.Children.Add(AllDayChip(day.allDay[n], day, n));
            if (day.allDay.Count > shown)
            {
                column.Children.Add(new TextBlock
                {
                    Text = $"+{day.allDay.Count - shown} weitere",
                    FontSize = 11,
                    Foreground = Ui.Brush(c.textSecondary),
                    Margin = new Thickness(10, 1, 0, 0),
                });
            }
            Grid.SetColumn(column, i + 1);
            _head.Children.Add(column);
        }

        // ---------- Stundenraster ----------
        _body.Children.Clear();
        _body.ColumnDefinitions.Clear();
        _body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Times) });
        for (var i = 0; i < count; i++) _body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var labels = new Canvas { IsHitTestVisible = false };
        for (var h = 1; h < 24; h++)
        {
            var label = new TextBlock { Text = $"{h:00}:00", FontSize = 10.5, Foreground = Ui.Brush(c.textTertiary), Width = Times - 10, TextAlignment = TextAlignment.Right };
            Canvas.SetTop(label, h * Hour - 7);
            labels.Children.Add(label);
        }
        _body.Children.Add(labels);

        var lines = new Canvas { IsHitTestVisible = false };
        Grid.SetColumn(lines, 1);
        Grid.SetColumnSpan(lines, Math.Max(1, count));
        var rules = new List<Border>();
        for (var h = 1; h < 24; h++)
        {
            var rule = new Border { Height = 1, Background = line, Opacity = 0.6 };
            Canvas.SetTop(rule, h * Hour);
            lines.Children.Add(rule);
            rules.Add(rule);
        }
        lines.SizeChanged += (_, e) =>
        {
            foreach (var rule in rules) rule.Width = e.NewSize.Width;
        };
        _body.Children.Add(lines);

        for (var i = 0; i < count; i++)
        {
            var day = week.days[i];
            var canvas = new Canvas { Background = day.weekend ? Ui.Brush(c.surface, 90) : none };
            var frame = new Border { BorderBrush = line, BorderThickness = new Thickness(1, 0, 0, 0), Child = canvas };
            Grid.SetColumn(frame, i + 1);

            var blocks = new List<(Button Block, TimedEvent Timed)>();
            for (var n = 0; n < day.timed.Count; n++)
            {
                var block = Block(day.timed[n], day, n, c);
                Draggable(block, day.timed[n], week, i, canvas);
                Canvas.SetTop(block, day.timed[n].startMinute / 60.0 * Hour + 1);
                canvas.Children.Add(block);
                blocks.Add((block, day.timed[n]));
            }

            Border? now = null;
            if (day.today)
            {
                // Die feine Linie für „jetzt“.
                now = new Border { Height = 2, CornerRadius = new CornerRadius(1), Background = Ui.Brush("#E5484D"), IsHitTestVisible = false };
                Canvas.SetTop(now, week.nowMinute / 60.0 * Hour - 1);
                Canvas.SetZIndex(now, 5);
                canvas.Children.Add(now);
            }

            canvas.SizeChanged += (_, e) =>
            {
                // Rechts bleibt ein schmaler Streifen frei, damit sich daneben noch ein neuer Termin anklicken lässt.
                var room = Math.Max(20, e.NewSize.Width - 10);
                foreach (var (block, timed) in blocks)
                {
                    var lanes = Math.Max(1u, timed.lanes);
                    var width = room / lanes;
                    block.Width = Math.Max(12, width - 2);
                    Canvas.SetLeft(block, 2 + timed.lane * width);
                }
                if (now != null) now.Width = e.NewSize.Width;
            };
            canvas.Tapped += (_, e) =>
            {
                if (!ReferenceEquals(e.OriginalSource, canvas)) return;
                var minute = (int)(e.GetPosition(canvas).Y / Hour * 60);
                minute = Math.Clamp(minute / 30 * 30, 0, 23 * 60 + 30);
                NewAt?.Invoke(day.start + minute * 60L);
            };
            _body.Children.Add(frame);
        }

        if (_scrollPending)
        {
            _scrollPending = false;
            var target = Math.Max(0, week.firstMinute / 60.0 * Hour - 10);
            // Erst nach dem Auslegen kennt die Rollfläche ihre Höhe.
            _scroll.DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => _scroll.ChangeView(null, target, null, true));
        }
    }

    /// <summary>
    /// Macht einen Termin im Raster verschiebbar: mit gedrückter Maustaste ziehen, in Schritten von einer
    /// Viertelstunde nach oben und unten und tageweise zur Seite. Ein Klick ohne Ziehen öffnet ihn wie bisher.
    /// </summary>
    private void Draggable(Button block, TimedEvent timed, CalendarWeek week, int dayIndex, Canvas canvas)
    {
        var move = new Microsoft.UI.Xaml.Media.TranslateTransform();
        block.RenderTransform = move;
        var pressed = false;
        var dragging = false;
        var origin = new Windows.Foundation.Point();
        var (dayShift, minuteShift) = (0, 0);
        var opacity = block.Opacity;

        void Reset()
        {
            pressed = false;
            dragging = false;
            _dragging = false;
            (move.X, move.Y) = (0, 0);
            block.Opacity = opacity;
            Canvas.SetZIndex(block, 0);
        }

        block.AddHandler(UIElement.PointerPressedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, e) =>
        {
            var point = e.GetCurrentPoint(_body);
            if (e.Pointer.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Mouse && !point.Properties.IsLeftButtonPressed) return;
            pressed = true;
            dragging = false;
            (dayShift, minuteShift) = (0, 0);
            origin = point.Position;
            Log.Write($"Termin ziehen: gedrückt bei {origin.X:0},{origin.Y:0}");
        }), true);
        block.AddHandler(UIElement.PointerMovedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, e) =>
        {
            if (!pressed) return;
            var now = e.GetCurrentPoint(_body).Position;
            var (dx, dy) = (now.X - origin.X, now.Y - origin.Y);
            if (!dragging)
            {
                if (Math.Abs(dx) < 10 && Math.Abs(dy) < 10) return;
                dragging = true;
                _dragging = true;
                block.Opacity = 0.8;
                Canvas.SetZIndex(block, 10);
            }
            var column = Math.Max(1, canvas.ActualWidth + 1);
            dayShift = Math.Clamp((int)Math.Round(dx / column), -dayIndex, week.days.Count - 1 - dayIndex);
            var length = Math.Max(15, (int)timed.endMinute - (int)timed.startMinute);
            minuteShift = (int)Math.Round(dy / Hour * 4) * 15;
            minuteShift = Math.Clamp(minuteShift, -(int)timed.startMinute, Math.Max(-(int)timed.startMinute, 24 * 60 - length - (int)timed.startMinute));
            move.X = dayShift * column;
            move.Y = minuteShift / 60.0 * Hour;
        }), true);
        block.AddHandler(UIElement.PointerReleasedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) =>
        {
            if (!pressed) return;
            var (wasDragging, days, minutes) = (dragging, dayShift, minuteShift);
            Log.Write($"Termin ziehen: losgelassen, gezogen={wasDragging}, Tage={days}, Minuten={minutes}");
            pressed = false;
            _dragging = false;
            if (!wasDragging) return;
            // Der Klick, der auf das Loslassen folgt, soll den Termin nicht auch noch öffnen.
            _dragEnded = Environment.TickCount64;
            if (days == 0 && minutes == 0)
            {
                Reset();
                return;
            }
            dragging = false;
            var target = week.days[dayIndex + days].start - week.days[dayIndex].start + minutes * 60L;
            MoveEvent?.Invoke(timed.@event, timed.@event.start + target);
        }), true);
        block.PointerCaptureLost += (_, _) =>
        {
            // Der Knopf gibt die Maus beim Loslassen selbst frei, noch bevor das Loslassen hier ankommt.
            // Deshalb erst danach aufräumen: Nur wenn dann noch gezogen wird, ging die Maus wirklich verloren.
            block.DispatcherQueue.TryEnqueue(() =>
            {
                if (pressed) Log.Write("Termin ziehen: Maus verloren");
                if (pressed) Reset();
            });
        };
        block.PointerCanceled += (_, _) => Reset();
    }

    // Der Knopf meldet seinen Klick, bevor das Loslassen hier ankommt: deshalb beides merken.
    private bool _dragging;
    private long _dragEnded;

    private Button AllDayChip(CalendarEvent ev, WeekDay day, int index)
    {
        var chip = new Button
        {
            Content = new TextBlock
            {
                Text = ev.title,
                FontSize = 11.5,
                FontWeight = FontWeights.SemiBold,
                TextTrimming = TextTrimming.CharacterEllipsis,
                Foreground = new SolidColorBrush(Microsoft.UI.Colors.White),
            },
            Height = 21,
            MinHeight = 21,
            MinWidth = 0,
            Margin = new Thickness(4, 0, 6, 2),
            Padding = new Thickness(7, 0, 6, 0),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Left,
            CornerRadius = new CornerRadius(5),
            BorderThickness = new Thickness(0),
            Background = Ui.Brush(ev.color),
            Opacity = ev.myStatus == "tentative" ? 0.65 : 1,
        };
        chip.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(ev.color, 225);
        chip.Resources["ButtonBackgroundPressed"] = Ui.Brush(ev.color, 200);
        ToolTipService.SetToolTip(chip, $"{ev.title}\n{ev.whenLabel}");
        AutomationProperties.SetAutomationId(chip, $"WeekAllDay_{day.dateKey}_{index}");
        AutomationProperties.SetName(chip, $"{ev.title}, {ev.timeLabel}");
        chip.Click += (_, _) => OpenEvent?.Invoke(ev);
        return chip;
    }

    private Button Block(TimedEvent timed, WeekDay day, int index, ThemeColors c)
    {
        var ev = timed.@event;
        var height = Math.Max(14, (timed.endMinute - timed.startMinute) / 60.0 * Hour - 2);
        var row = new Grid { ColumnSpacing = 6 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(new Border { Width = 3, CornerRadius = new CornerRadius(1.5), Background = Ui.Brush(ev.color) });
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, height < 24 ? 0 : 2, 0, 0) };
        text.Children.Add(new TextBlock
        {
            Text = ev.title,
            FontSize = height < 24 ? 10.5 : 11.5,
            FontWeight = FontWeights.SemiBold,
            Foreground = Ui.Brush(c.textPrimary),
            TextTrimming = TextTrimming.CharacterEllipsis,
            TextWrapping = height >= 60 ? TextWrapping.Wrap : TextWrapping.NoWrap,
            MaxLines = 2,
        });
        if (height >= 36)
        {
            text.Children.Add(new TextBlock
            {
                Text = ev.location.Length > 0 && height >= 52 ? $"{ev.timeLabel}\n{ev.location}" : ev.timeLabel,
                FontSize = 10.5,
                Foreground = Ui.Brush(c.textSecondary),
                TextTrimming = TextTrimming.CharacterEllipsis,
            });
        }
        Grid.SetColumn(text, 1);
        row.Children.Add(text);
        var block = new Button
        {
            Content = row,
            Height = height,
            MinHeight = 0,
            MinWidth = 0,
            Padding = new Thickness(3, 2, 5, 2),
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Stretch,
            CornerRadius = new CornerRadius(6),
            BorderThickness = new Thickness(0),
            Background = Ui.Brush(ev.color, 40),
            Opacity = ev.myStatus == "tentative" ? 0.65 : 1,
        };
        block.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(ev.color, 64);
        block.Resources["ButtonBackgroundPressed"] = Ui.Brush(ev.color, 84);
        ToolTipService.SetToolTip(block, ev.location.Length > 0 ? $"{ev.title}\n{ev.timeLabel} · {ev.location}" : $"{ev.title}\n{ev.timeLabel}");
        AutomationProperties.SetAutomationId(block, $"WeekEvent_{day.dateKey}_{index}");
        AutomationProperties.SetName(block, $"{ev.title}, {ev.timeLabel}");
        block.Click += (_, _) =>
        {
            if (_dragging || Environment.TickCount64 - _dragEnded < 400) return;
            OpenEvent?.Invoke(ev);
        };
        return block;
    }
}
