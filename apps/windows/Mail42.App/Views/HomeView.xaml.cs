using Mail42.Core;
using Mail42.Services;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Startseite: Begrüßung, ein Satz und Kacheln. Über „Anpassen“ lassen sich Kacheln hinzufügen,
/// entfernen, verschieben und in der Größe ändern. Inhalt und Regeln kommen komplett aus dem Kern.
/// </summary>
public sealed partial class HomeView : UserControl
{
    private List<HomeWidget> _widgets = new();
    private List<HomeChoice> _available = new();
    private bool _editing;
    private bool _shown;

    public HomeView()
    {
        InitializeComponent();
        Loaded += async (_, _) => await LoadAsync();
    }

    public async Task LoadAsync()
    {
        try
        {
            var home = await AppCore.Run(e => e.Home(false));
            Greeting.Text = home.greeting;
            DateLabel.Text = home.dateLabel;
            Brief.Text = home.brief;
            Note.Text = home.note;
            _widgets = home.widgets;
            _available = home.available;
            Build();
            if (!_shown) Ui.FadeIn(Tiles, 220);
            _shown = true;
        }
        catch (Exception ex)
        {
            Log.Write("Startseite: " + ex);
            Note.Text = ex.Message;
        }
    }

    /// <summary>Den Anpassen-Modus ein- oder ausschalten (auch für die Bildschirmfotos).</summary>
    public void SetEditing(bool on)
    {
        _editing = on;
        Build();
    }

    private void Edit_Click(object sender, RoutedEventArgs e) => SetEditing(!_editing);

    private async void Reset_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            await AppCore.Run(en => en.ResetHomeLayout());
            await LoadAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Startseite zurücksetzen: " + ex);
        }
    }

    // ---------- Aufbau ----------

    private static int Span(HomeSize size) => size switch
    {
        HomeSize.Small => 2,
        HomeSize.Medium => 3,
        _ => 6,
    };

    /// <summary>Kacheln der Reihe nach in Zeilen mit sechs Spalten legen: klein 2, mittel 3, groß 6.</summary>
    private void Build()
    {
        var colors = ThemeService.For(ActualTheme).colors;
        EditButton.Content = _editing ? "Fertig" : "Anpassen";
        ResetButton.Visibility = Ui.Visible(_editing);
        AddButton.Visibility = Ui.Visible(_editing && _available.Count > 0);
        EmptyHint.Visibility = Ui.Visible(_widgets.Count == 0);

        var add = new MenuFlyout();
        foreach (var choice in _available)
        {
            var item = new MenuFlyoutItem { Text = choice.title, Tag = choice.kind };
            item.Click += Add_Click;
            add.Items.Add(item);
        }
        AddButton.Flyout = add;

        Tiles.Children.Clear();
        Grid? row = null;
        var used = 0;
        for (var i = 0; i < _widgets.Count; i++)
        {
            var widget = _widgets[i];
            var span = Span(widget.size);
            if (row == null || used + span > 6)
            {
                row = new Grid { ColumnSpacing = 12 };
                for (var c = 0; c < 6; c++) row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                Tiles.Children.Add(row);
                used = 0;
            }
            var tile = MakeTile(widget, i, colors);
            Grid.SetColumn(tile, used);
            Grid.SetColumnSpan(tile, span);
            row.Children.Add(tile);
            used += span;
        }
    }

    private FrameworkElement MakeTile(HomeWidget widget, int index, ThemeColors colors)
    {
        var primary = Ui.Brush(colors.textPrimary);
        var secondary = Ui.Brush(colors.textSecondary);
        var separator = Ui.Brush(colors.separator);
        var stack = new StackPanel { Spacing = 6, VerticalAlignment = VerticalAlignment.Top };

        if (widget.size == HomeSize.Small)
        {
            var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
            content.Children.Add(new TextBlock { Text = widget.count.ToString(), FontSize = 20, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = primary, VerticalAlignment = VerticalAlignment.Center });
            content.Children.Add(new TextBlock { Text = widget.title, FontSize = 13, Foreground = secondary, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis });
            var button = new Button
            {
                Content = content,
                Tag = widget.mailboxKey,
                Padding = new Thickness(16, 10, 16, 11),
                HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left,
                Background = Ui.Brush(colors.surface),
                BorderThickness = new Thickness(0),
                CornerRadius = new CornerRadius(12),
            };
            button.Click += Open_Click;
            stack.Children.Add(button);
        }
        else
        {
            var header = new Grid { Margin = new Thickness(20, 12, 12, 8) };
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            header.Children.Add(new TextBlock { Text = widget.title, FontSize = 15, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = primary, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis });
            if (widget.count > 0)
            {
                var more = new HyperlinkButton { Content = widget.count > widget.cards.Count ? $"Alle {widget.count} anzeigen" : "Öffnen", Tag = widget.mailboxKey, Padding = new Thickness(6, 2, 6, 2), FontSize = 12 };
                more.Click += Open_Click;
                Grid.SetColumn(more, 1);
                header.Children.Add(more);
            }

            var body = new StackPanel();
            body.Children.Add(header);
            if (widget.cards.Count == 0)
            {
                body.Children.Add(new TextBlock { Text = widget.emptyText, Margin = new Thickness(20, 0, 20, 16), FontSize = 14, Foreground = secondary, TextWrapping = TextWrapping.Wrap });
            }
            foreach (var card in widget.cards)
            {
                var text = new StackPanel { Spacing = 2 };
                text.Children.Add(new TextBlock { Text = card.sender, FontSize = 14, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = primary, TextTrimming = TextTrimming.CharacterEllipsis });
                text.Children.Add(new TextBlock { Text = card.title, FontSize = 13.5, Foreground = primary, TextTrimming = TextTrimming.CharacterEllipsis });
                if (widget.size == HomeSize.Large)
                    text.Children.Add(new TextBlock { Text = card.line, FontSize = 12.5, Foreground = secondary, MaxLines = 1, TextTrimming = TextTrimming.CharacterEllipsis });

                var line = new Grid { ColumnSpacing = 16 };
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                line.Children.Add(text);
                var time = new TextBlock { Text = card.time, FontSize = 12, Foreground = secondary, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 1, 0, 0) };
                Grid.SetColumn(time, 1);
                line.Children.Add(time);

                var button = new Button
                {
                    Content = line,
                    Tag = new CardTarget(widget.mailboxKey, card.messageId),
                    Padding = new Thickness(20, 10, 20, 11),
                    HorizontalAlignment = HorizontalAlignment.Stretch,
                    HorizontalContentAlignment = HorizontalAlignment.Stretch,
                    Background = new SolidColorBrush(Colors.Transparent),
                    BorderBrush = separator,
                    BorderThickness = new Thickness(0, 1, 0, 0),
                    CornerRadius = new CornerRadius(0),
                };
                button.Click += Card_Click;
                body.Children.Add(button);
            }
            stack.Children.Add(new Border { Child = body, BorderBrush = separator, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(12) });
        }

        if (_editing) stack.Children.Add(MakeEditBar(widget, index));
        return stack;
    }

    /// <summary>Leiste unter jeder Kachel im Anpassen-Modus: nach vorn, nach hinten, Größe, entfernen.</summary>
    private FrameworkElement MakeEditBar(HomeWidget widget, int index)
    {
        var bar = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };

        Button Small(string glyph, string tip, RoutedEventHandler click, bool enabled = true)
        {
            var b = new Button
            {
                Content = new FontIcon { Glyph = glyph, FontSize = 11 },
                Tag = index,
                Width = 28,
                Height = 26,
                MinHeight = 26,
                Padding = new Thickness(0),
                IsEnabled = enabled,
            };
            ToolTipService.SetToolTip(b, tip);
            b.Click += click;
            return b;
        }

        bar.Children.Add(Small("", "Nach vorn", MoveBack_Click, index > 0));
        bar.Children.Add(Small("", "Nach hinten", MoveForward_Click, index < _widgets.Count - 1));

        var sizes = new MenuFlyout();
        foreach (var (size, name) in new[] { (HomeSize.Small, "Klein"), (HomeSize.Medium, "Mittel"), (HomeSize.Large, "Groß") })
        {
            var item = new RadioMenuFlyoutItem { Text = name, GroupName = "size" + index, IsChecked = widget.size == size, Tag = new SizeTarget(index, size) };
            item.Click += Size_Click;
            sizes.Items.Add(item);
        }
        var current = widget.size switch { HomeSize.Small => "Klein", HomeSize.Medium => "Mittel", _ => "Groß" };
        bar.Children.Add(new DropDownButton { Content = current, Flyout = sizes, FontSize = 12, Height = 26, MinHeight = 26, Padding = new Thickness(8, 0, 6, 0) });
        bar.Children.Add(Small("", "Entfernen", Remove_Click));
        return bar;
    }

    // ---------- Anordnung ändern ----------

    private async Task SaveAsync(List<HomeLayoutItem> items)
    {
        try
        {
            await AppCore.Run(en => en.SetHomeLayout(items));
            await LoadAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Startseite anpassen: " + ex);
            App.Window?.ShowMessage(ex.Message);
        }
    }

    private List<HomeLayoutItem> CurrentLayout() => _widgets.Select(w => new HomeLayoutItem(w.kind, w.size)).ToList();

    private async void Add_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not MenuFlyoutItem { Tag: string kind }) return;
        var items = CurrentLayout();
        items.Add(new HomeLayoutItem(kind, HomeSize.Medium));
        await SaveAsync(items);
    }

    private async void Remove_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: int index }) return;
        var items = CurrentLayout();
        if (index < 0 || index >= items.Count) return;
        items.RemoveAt(index);
        await SaveAsync(items);
    }

    private async void MoveBack_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: int index }) await MoveAsync(index, -1);
    }

    private async void MoveForward_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: int index }) await MoveAsync(index, 1);
    }

    private async Task MoveAsync(int index, int step)
    {
        var items = CurrentLayout();
        var target = index + step;
        if (index < 0 || index >= items.Count || target < 0 || target >= items.Count) return;
        (items[index], items[target]) = (items[target], items[index]);
        await SaveAsync(items);
    }

    private async void Size_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not RadioMenuFlyoutItem { Tag: SizeTarget target }) return;
        var items = CurrentLayout();
        if (target.Index < 0 || target.Index >= items.Count) return;
        items[target.Index] = new HomeLayoutItem(items[target.Index].kind, target.Size);
        await SaveAsync(items);
    }

    // ---------- Öffnen ----------

    private void Card_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: CardTarget target }) App.Window?.Navigate(target.Key, target.Id);
    }

    private void Open_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string key }) App.Window?.Navigate(key);
    }

    private sealed record CardTarget(string Key, long Id);

    private sealed record SizeTarget(int Index, HomeSize Size);
}
