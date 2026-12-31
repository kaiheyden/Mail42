using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Geplante Mails: was wann rausgeht. Jede Mail lässt sich sofort senden oder zum Ändern zurückholen.
/// Kai 30.12.2026 (wie Android): „Geplant“ zeigt nur „Später senden“, „Postausgang“ das Gescheiterte.
/// </summary>
public sealed class OutboxView : UserControl
{
    private readonly Grid _root = new();
    private readonly TextBlock _title = new() { Text = "Geplant", FontSize = 22, FontWeight = FontWeights.SemiBold };
    private readonly TextBlock _hint = new()
    {
        Text = "Diese Mails gehen zum gewählten Zeitpunkt raus, solange Mail42 läuft. Ist Mail42 dann geschlossen, gehen sie beim nächsten Start raus.",
        FontSize = 13,
        TextWrapping = TextWrapping.Wrap,
    };
    private readonly TextBlock _empty = new() { Text = "Nichts geplant", FontSize = 14, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 60, 0, 0), Visibility = Visibility.Collapsed };
    private readonly StackPanel _rows = new() { Spacing = 2 };

    /// <summary>Geplant = „Später senden“ ohne Fehler. Alles andere Wartende ist Postausgang.</summary>
    public static bool IsPlanned(OutboxEntry e) => !e.undo && e.error.Length == 0;

    private readonly bool _planned;

    public OutboxView(bool planned = true)
    {
        _planned = planned;
        if (!planned)
        {
            _title.Text = "Postausgang";
            _hint.Text = "Diese Mails sind noch nicht verschickt, weil das Senden gescheitert ist. Mail42 versucht es weiter.";
            _empty.Text = "Der Postausgang ist leer. Alles, was du gesendet hast, ist verschickt und liegt in „Gesendet“.";
        }
        _root.Padding = new Thickness(28, 22, 28, 0);
        _root.RowSpacing = 10;
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _root.Children.Add(_title);
        Grid.SetRow(_hint, 1);
        _root.Children.Add(_hint);
        var body = new Grid();
        body.Children.Add(new ScrollViewer { Content = _rows, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled });
        body.Children.Add(_empty);
        Grid.SetRow(body, 2);
        _root.Children.Add(body);
        Content = _root;
        AutomationProperties.SetAutomationId(_rows, "OutboxList");

        Loaded += (_, _) => Reload();
        ActualThemeChanged += (_, _) => Reload();
    }

    /// <summary>Liste neu aufbauen, etwa nachdem eine Mail rausgegangen ist.</summary>
    public async void Reload()
    {
        try
        {
            var c = ThemeService.For(ActualTheme).colors;
            _root.Background = Ui.Brush(c.list);
            _title.Foreground = Ui.Brush(c.textPrimary);
            _hint.Foreground = Ui.Brush(c.textSecondary);
            _empty.Foreground = Ui.Brush(c.textSecondary);
            var entries = (await AppCore.Run(en => en.Outbox())).Where(e => !e.undo && IsPlanned(e) == _planned).ToList();
            _rows.Children.Clear();
            for (var i = 0; i < entries.Count; i++)
            {
                _rows.Children.Add(Row(entries[i], i, c));
            }
            _empty.Visibility = Ui.Visible(entries.Count == 0);
        }
        catch (Exception e)
        {
            Log.Write("Geplant: " + e);
        }
    }

    private FrameworkElement Row(OutboxEntry entry, int index, ThemeColors c)
    {
        var grid = new Grid { Padding = new Thickness(4, 12, 4, 12), ColumnSpacing = 14, BorderBrush = Ui.Brush(c.separator), BorderThickness = new Thickness(0, 0, 0, 1) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        grid.Children.Add(new FontIcon { Glyph = "", FontSize = 20, Foreground = Ui.Brush(c.textSecondary), VerticalAlignment = VerticalAlignment.Center });

        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 2 };
        text.Children.Add(new TextBlock { Text = entry.subject, FontSize = 14, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), TextTrimming = TextTrimming.CharacterEllipsis });
        text.Children.Add(new TextBlock { Text = $"An: {entry.to}  ·  {entry.dueLabel}", FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextTrimming = TextTrimming.CharacterEllipsis });
        if (entry.error.Length > 0)
        {
            text.Children.Add(new TextBlock { Text = "Letzter Versuch gescheitert: " + entry.error, FontSize = 12, Foreground = Ui.Brush(c.danger), TextWrapping = TextWrapping.Wrap });
        }
        Grid.SetColumn(text, 1);
        grid.Children.Add(text);

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        buttons.Children.Add(TextButton("Jetzt senden", "OutboxNow" + index, async () =>
        {
            await AppCore.Run(en => en.SendOutboxNow(entry.id));
            if (App.Window != null) await App.Window.SendDueAsync();
            Reload();
        }));
        buttons.Children.Add(TextButton("Zurückholen und ändern", "OutboxEdit" + index, async () =>
        {
            if (App.Window != null) await App.Window.ReopenFromOutboxAsync(entry.id);
            Reload();
        }));
        Grid.SetColumn(buttons, 2);
        grid.Children.Add(buttons);
        AutomationProperties.SetName(grid, $"{entry.subject}, {entry.to}, {entry.dueLabel}");
        return grid;
    }

    private static Button TextButton(string label, string id, Func<Task> run)
    {
        var button = new Button { Content = label, Height = 32, MinHeight = 32, Padding = new Thickness(12, 0, 12, 0), FontSize = 13 };
        AutomationProperties.SetAutomationId(button, id);
        button.Click += async (_, _) =>
        {
            try
            {
                button.IsEnabled = false;
                await run();
            }
            catch (Exception e)
            {
                Log.Write("Geplant: " + e);
                App.Window?.ShowMessage(e.Message);
            }
            finally
            {
                button.IsEnabled = true;
            }
        };
        return button;
    }
}
