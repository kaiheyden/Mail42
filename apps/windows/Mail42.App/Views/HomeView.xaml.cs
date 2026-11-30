using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace Mail42.Views;

/// <summary>Homescreen mit Kacheln. Inhalt und Regeln kommen komplett aus dem Kern.</summary>
public sealed partial class HomeView : UserControl
{
    public HomeView()
    {
        InitializeComponent();
        TileLayout.MinColumnSpacing = ThemeService.Light.metrics.tileSpacing;
        TileLayout.MinRowSpacing = ThemeService.Light.metrics.tileSpacing;
        Loaded += async (_, _) => await LoadAsync();
    }

    public async Task LoadAsync()
    {
        var dark = App.Window?.IsDark ?? false;
        try
        {
            var home = await AppCore.Run(e => e.Home(dark));
            Greeting.Text = home.greeting;
            DateLabel.Text = home.dateLabel;
            Brief.Text = home.brief;
            Note.Text = home.note;
            BuildColumns(home.columns);
            Tiles.ItemsSource = home.tiles.Select(t => new TileViewModel(t)).ToList();
        }
        catch (Exception ex)
        {
            Log.Write("Homescreen: " + ex);
            Note.Text = ex.Message;
        }
    }

    /// <summary>Die drei Spalten oben: Überschrift mit Zähler, darunter die Karten.</summary>
    private void BuildColumns(List<HomeColumn> columns)
    {
        Columns.Children.Clear();
        for (var i = 0; i < columns.Count && i < Columns.ColumnDefinitions.Count; i++)
        {
            var column = columns[i];
            var panel = new StackPanel();

            var header = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(0, 0, 0, 10) };
            header.Children.Add(new Ellipse { Width = 8, Height = 8, Fill = Ui.Brush(column.accent), VerticalAlignment = VerticalAlignment.Center });
            header.Children.Add(new TextBlock { Text = column.title, FontSize = 14, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
            header.Children.Add(new TextBlock { Text = column.count.ToString(), FontSize = 14, Opacity = 0.55 });
            panel.Children.Add(header);

            if (column.cards.Count == 0)
            {
                panel.Children.Add(new TextBlock { Text = column.emptyText, FontSize = 13, Opacity = 0.6, TextWrapping = TextWrapping.Wrap });
            }
            else
            {
                panel.Children.Add(new ItemsControl
                {
                    ItemsSource = column.cards,
                    ItemTemplate = (DataTemplate)Resources["CardTemplate"],
                    Tag = column.mailboxKey,
                });
                if (column.count > column.cards.Count)
                {
                    var more = new HyperlinkButton { Content = $"Alle {column.count} anzeigen", Padding = new Thickness(0), Tag = column.mailboxKey };
                    more.Click += (s, _) =>
                    {
                        if (s is HyperlinkButton { Tag: string key }) App.Window?.Navigate(key);
                    };
                    panel.Children.Add(more);
                }
            }
            Grid.SetColumn(panel, i);
            Columns.Children.Add(panel);
        }
    }

    private void Card_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: long id }) return;
        // Das Postfach der Spalte steht an der Liste, in der die Karte liegt.
        DependencyObject? d = sender as DependencyObject;
        string? key = null;
        while (d != null && key == null)
        {
            if (d is ItemsControl { Tag: string k }) key = k;
            d = VisualTreeHelper.GetParent(d);
        }
        App.Window?.Navigate(key ?? "all-inboxes", id);
    }

    private void Tile_Tapped(object sender, TappedRoutedEventArgs e)
    {
        if (IsInsideButton(e.OriginalSource as DependencyObject, (DependencyObject)sender)) return;
        if (sender is FrameworkElement { Tag: string key }) App.Window?.Navigate(key);
    }

    private void TileItem_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: long id }) return;
        var tile = FindTile(sender as DependencyObject);
        if (id == 0)
        {
            App.Window?.Navigate(tile ?? "all-inboxes");
        }
        else
        {
            App.Window?.Navigate(tile ?? "all-inboxes", id);
        }
    }

    private static string? FindTile(DependencyObject? d)
    {
        while (d != null)
        {
            if (d is Grid { Tag: string key }) return key;
            d = VisualTreeHelper.GetParent(d);
        }
        return null;
    }

    private static bool IsInsideButton(DependencyObject? d, DependencyObject stop)
    {
        while (d != null && d != stop)
        {
            if (d is ButtonBase) return true;
            d = VisualTreeHelper.GetParent(d);
        }
        return false;
    }

    private void Tile_PointerEntered(object sender, PointerRoutedEventArgs e) => SetHover(sender, 1);

    private void Tile_PointerExited(object sender, PointerRoutedEventArgs e) => SetHover(sender, 0);

    private static void SetHover(object sender, double opacity)
    {
        if (sender is Grid g && g.Children.Count > 1) g.Children[1].Opacity = opacity;
    }
}

public sealed class TileViewModel
{
    public TileViewModel(HomeTile tile)
    {
        Title = tile.title;
        Headline = tile.headline;
        Caption = tile.caption;
        Items = tile.items;
        MailboxKey = tile.mailboxKey;
        AiSummary = tile.aiSummary;
        Accent = Ui.Brush(tile.accent);
    }

    public string Title { get; }
    public string Headline { get; }
    public string Caption { get; }
    public List<TileItem> Items { get; }
    public string MailboxKey { get; }
    public string AiSummary { get; }
    public Visibility AiVisibility => Ui.VisibleIfText(AiSummary);
    public SolidColorBrush Accent { get; }
}
