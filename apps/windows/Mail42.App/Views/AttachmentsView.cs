using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Alle Anhänge auf einen Blick: Dateiname, von wem, aus welcher Mail, wie groß und wann.
/// Ein Klick öffnet den Anhang (PDFs im eingebauten Betrachter), daneben Speichern und „Zur Mail“.
/// </summary>
public sealed class AttachmentsView : UserControl
{
    private static readonly (string Key, string Title)[] Kinds =
    {
        ("all", "Alle"), ("pdf", "PDF"), ("image", "Bilder"), ("document", "Dokumente"), ("other", "Sonstiges"),
    };

    private readonly Grid _root = new();
    private readonly TextBlock _title = new() { Text = "Anhänge", FontSize = 22, FontWeight = FontWeights.SemiBold };
    private readonly TextBlock _count = new() { FontSize = 13, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(12, 0, 0, 4) };
    private readonly TextBlock _empty = new() { FontSize = 14, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 60, 0, 0), Visibility = Visibility.Collapsed };
    private readonly StackPanel _chips = new() { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBox _search = new()
    {
        PlaceholderText = "In Anhängen suchen: Name, Absender, Betreff",
        Width = 320,
        Height = 30,
        MinHeight = 30,
        FontSize = 13,
        Padding = new Thickness(12, 5, 8, 5),
        CornerRadius = new CornerRadius(15),
        BorderThickness = new Thickness(0),
        HorizontalAlignment = HorizontalAlignment.Right,
    };
    private readonly ListView _list = new() { SelectionMode = ListViewSelectionMode.None, IsItemClickEnabled = true };
    private readonly DispatcherQueueTimer _delay;

    private List<AttachmentEntry> _all = new();
    private string _kind = "all";
    private int _version;

    public AttachmentsView()
    {
        _root.Padding = new Thickness(28, 22, 28, 0);
        _root.RowSpacing = 14;
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var head = new StackPanel { Orientation = Orientation.Horizontal };
        head.Children.Add(_title);
        head.Children.Add(_count);
        _root.Children.Add(head);

        var tools = new Grid();
        tools.Children.Add(_chips);
        tools.Children.Add(_search);
        Grid.SetRow(tools, 1);
        _root.Children.Add(tools);

        var body = new Grid();
        body.Children.Add(_list);
        body.Children.Add(_empty);
        Grid.SetRow(body, 2);
        _root.Children.Add(body);
        Content = _root;

        AutomationProperties.SetAutomationId(_list, "AttachmentOverview");
        AutomationProperties.SetAutomationId(_search, "AttachmentSearch");
        _list.ItemClick += async (_, e) =>
        {
            if ((e.ClickedItem as FrameworkElement)?.Tag is AttachmentEntry entry) await OpenAsync(entry);
        };

        _delay = DispatcherQueue.CreateTimer();
        _delay.Interval = TimeSpan.FromMilliseconds(250);
        _delay.IsRepeating = false;
        _delay.Tick += (_, _) => _ = LoadAsync();
        _search.TextChanged += (_, _) =>
        {
            _delay.Stop();
            _delay.Start();
        };

        Loaded += (_, _) =>
        {
            ApplyColors();
            _ = LoadAsync();
        };
        ActualThemeChanged += (_, _) =>
        {
            ApplyColors();
            Fill();
        };
    }

    private ThemeColors Colors => ThemeService.For(ActualTheme).colors;

    private void ApplyColors()
    {
        var c = Colors;
        _root.Background = Ui.Brush(c.list);
        _title.Foreground = Ui.Brush(c.textPrimary);
        _count.Foreground = Ui.Brush(c.textSecondary);
        _empty.Foreground = Ui.Brush(c.textSecondary);
        _search.Background = Ui.Brush(c.surface);
        BuildChips();
    }

    private void BuildChips()
    {
        var c = Colors;
        _chips.Children.Clear();
        foreach (var (key, title) in Kinds)
        {
            var active = key == _kind;
            var chip = new Button
            {
                Content = title,
                Tag = key,
                Height = 26,
                MinHeight = 26,
                Padding = new Thickness(12, 0, 12, 0),
                CornerRadius = new CornerRadius(13),
                FontSize = 12,
                BorderThickness = new Thickness(1),
                BorderBrush = Ui.Brush(c.separator),
                Background = Ui.Brush(active ? c.surfaceStrong : c.list),
                Foreground = Ui.Brush(active ? c.textPrimary : c.textSecondary),
                FontWeight = active ? FontWeights.SemiBold : FontWeights.Normal,
            };
            AutomationProperties.SetAutomationId(chip, "AttachmentKind_" + key);
            chip.Click += (_, _) =>
            {
                _kind = key;
                BuildChips();
                Fill();
            };
            _chips.Children.Add(chip);
        }
    }

    private async Task LoadAsync()
    {
        var version = ++_version;
        var search = _search.Text.Trim();
        try
        {
            var entries = await AppCore.Run(en => search.Length > 0 ? en.FindAttachments(search) : en.AttachmentOverview(null));
            if (version != _version) return; // inzwischen wurde weitergetippt
            _all = entries;
            Fill();
        }
        catch (Exception e)
        {
            Log.Write("Anhang-Übersicht: " + e);
            _empty.Text = "Die Anhänge ließen sich nicht laden: " + e.Message;
            _empty.Visibility = Visibility.Visible;
        }
    }

    private void Fill()
    {
        var c = Colors;
        var shown = _kind == "all" ? _all : _all.Where(a => a.kind == _kind).ToList();
        _list.Items.Clear();
        for (var i = 0; i < shown.Count; i++)
        {
            _list.Items.Add(Row(shown[i], i, c));
        }
        _count.Text = shown.Count == 1 ? "1 Datei" : $"{shown.Count} Dateien";
        _empty.Text = _search.Text.Trim().Length > 0 ? "Keine Treffer" : "Hier erscheinen die Anhänge deiner Mails.";
        _empty.Visibility = Ui.Visible(shown.Count == 0);
    }

    private static string Glyph(string kind) => kind switch
    {
        "pdf" => "",
        "image" => "",
        "document" => "",
        _ => "",
    };

    private FrameworkElement Row(AttachmentEntry entry, int index, ThemeColors c)
    {
        var grid = new Grid { Tag = entry, Padding = new Thickness(4, 10, 4, 10), ColumnSpacing = 14 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var icon = new FontIcon { Glyph = Glyph(entry.kind), FontSize = 22, Foreground = Ui.Brush(c.textSecondary), VerticalAlignment = VerticalAlignment.Center };
        grid.Children.Add(icon);

        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 2 };
        text.Children.Add(new TextBlock
        {
            Text = entry.name,
            FontSize = 14,
            FontWeight = FontWeights.SemiBold,
            Foreground = Ui.Brush(c.textPrimary),
            TextTrimming = TextTrimming.CharacterEllipsis,
        });
        text.Children.Add(new TextBlock
        {
            Text = $"{entry.sender}  ·  {entry.subject}",
            FontSize = 12.5,
            Foreground = Ui.Brush(c.textSecondary),
            TextTrimming = TextTrimming.CharacterEllipsis,
        });
        Grid.SetColumn(text, 1);
        grid.Children.Add(text);

        var meta = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 2 };
        meta.Children.Add(new TextBlock { Text = entry.dateLabel, FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), HorizontalAlignment = HorizontalAlignment.Right });
        meta.Children.Add(new TextBlock { Text = entry.sizeLabel, FontSize = 12, Foreground = Ui.Brush(c.textTertiary), HorizontalAlignment = HorizontalAlignment.Right });
        Grid.SetColumn(meta, 2);
        grid.Children.Add(meta);

        var pdf = entry.kind == "pdf";
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        buttons.Children.Add(IconButton("", pdf ? "In Mail42 ansehen" : "Öffnen", "AttachmentOpen" + index, c, async () => await OpenAsync(entry)));
        buttons.Children.Add(IconButton("", "Speichern unter …", "AttachmentSave" + index, c,
            async () => await AttachmentActions.SaveAsync(XamlRoot, ActualTheme, entry.messageId, (int)entry.index, entry.name, Tell)));
        buttons.Children.Add(IconButton("", "Zur Mail", "AttachmentMail" + index, c, () =>
        {
            App.Window?.Navigate("everything", entry.messageId);
            return Task.CompletedTask;
        }));
        Grid.SetColumn(buttons, 3);
        grid.Children.Add(buttons);

        AutomationProperties.SetName(grid, $"{entry.name}, {entry.sender}, {entry.subject}");
        return grid;
    }

    private static Button IconButton(string glyph, string tip, string id, ThemeColors c, Func<Task> run)
    {
        var button = new Button
        {
            Content = new FontIcon { Glyph = glyph, FontSize = 15, Foreground = Ui.Brush(c.textSecondary) },
            Width = 34,
            Height = 32,
            MinHeight = 32,
            Padding = new Thickness(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            BorderThickness = new Thickness(0),
        };
        ToolTipService.SetToolTip(button, tip);
        AutomationProperties.SetAutomationId(button, id);
        AutomationProperties.SetName(button, tip);
        button.Click += async (_, _) =>
        {
            try
            {
                await run();
            }
            catch (Exception e)
            {
                Log.Write("Anhang-Übersicht: " + e);
            }
        };
        return button;
    }

    private Task OpenAsync(AttachmentEntry entry) =>
        AttachmentActions.OpenAsync(XamlRoot, ActualTheme, entry.messageId, (int)entry.index, entry.name, entry.mimeType, Tell);

    private static void Tell(string text) => App.Window?.ShowMessage(text);
}
