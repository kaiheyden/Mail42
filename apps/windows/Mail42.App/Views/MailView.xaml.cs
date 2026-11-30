using Mail42.Services;
using Mail42.ViewModels;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Data;
using Microsoft.UI.Xaml.Input;

namespace Mail42.Views;

/// <summary>Postfachansicht: Liste links, Lesebereich rechts (wie Mac Mail).</summary>
public sealed partial class MailView : UserControl
{
    private readonly DispatcherQueueTimer _markReadDelay;
    private string _key = "all-inboxes";
    private string? _search;
    private string _filter = "all";
    private List<MessageItem> _all = new();
    private List<MessageItem> _items = new();
    private int _loadVersion;

    public MailView()
    {
        InitializeComponent();
        // Gemerkte Breite der Liste wiederherstellen (sonst Standard aus den Design-Werten).
        var width = ThemeService.Light.metrics.listWidth;
        if (double.TryParse(AppCore.Engine.UiState("list_width"), System.Globalization.NumberStyles.Float,
                System.Globalization.CultureInfo.InvariantCulture, out var saved) && saved >= MinListWidth)
        {
            width = saved;
        }
        _preferredListWidth = width;
        ListColumn.Width = new GridLength(width);
        // Fenster schmaler oder breiter: Wunschbreite bleibt, wird nur vorübergehend begrenzt.
        SizeChanged += (_, _) => ApplyListWidth();

        // Wie in Mac Mail: Nach kurzem Lesen gilt die Mail als gelesen.
        _markReadDelay = DispatcherQueue.CreateTimer();
        _markReadDelay.Interval = TimeSpan.FromMilliseconds(600);
        _markReadDelay.IsRepeating = false;
        _markReadDelay.Tick += async (_, _) => await MarkSelectedReadAsync();

        Reader.FlagChanged += item => _ = SetFlaggedAsync(item);
        Reader.UnreadChanged += item => _ = SetUnreadAsync(item);
        Loaded += (_, _) => UpdateChips();
    }

    /// <summary>Postfach zeigen. <paramref name="search"/> kommt aus dem Suchfeld der Titelleiste.</summary>
    public async Task LoadAsync(string key, long selectMessage = 0, string? search = null)
    {
        if (key != _key)
        {
            _filter = "all";
            UpdateChips();
        }
        _key = key;
        _search = string.IsNullOrWhiteSpace(search) ? null : search.Trim();
        MailboxTitle.Text = await AppCore.Run(e => e.MailboxTitle(key));
        await RefreshAsync(selectMessage);
    }

    /// <summary>Liste neu laden, Auswahl möglichst behalten.</summary>
    public async Task RefreshAsync(long selectMessage = 0)
    {
        var version = ++_loadVersion;
        var key = _key;
        var search = _search;
        var keep = selectMessage != 0 ? selectMessage : (List.SelectedItem as MessageItem)?.Id ?? 0;
        try
        {
            var rows = await AppCore.Run(e => e.Messages(key, search));
            if (version != _loadVersion) return; // inzwischen neuere Anfrage
            var dark = ActualTheme == ElementTheme.Dark;
            _all = rows.Select(r => new MessageItem(r, dark)).ToList();
            ShowItems(keep);
        }
        catch (Exception ex)
        {
            Log.Write("Liste: " + ex);
            CountLabel.Text = ex.Message;
        }
    }

    /// <summary>Liste nach dem gewählten Filter (Alle, Ungelesen, Wichtig) und in Gruppen anzeigen.</summary>
    private void ShowItems(long keep)
    {
        _items = _filter switch
        {
            "unread" => _all.Where(i => i.Unread).ToList(),
            "important" => _all.Where(i => i.Row.important).ToList(),
            _ => _all,
        };
        // Der Kern liefert die Zeilen schon nach Gruppen sortiert; hier nur noch zusammenfassen.
        var groups = new List<MessageGroup>();
        foreach (var item in _items)
        {
            if (groups.Count == 0 || groups[^1].Key != item.Row.section)
            {
                groups.Add(new MessageGroup(item.Row.section));
            }
            groups[^1].Add(item);
        }
        List.ItemsSource = new CollectionViewSource { IsSourceGrouped = true, Source = groups }.View;

        var unread = _all.Count(i => i.Unread);
        CountLabel.Text = _search != null
            ? (_all.Count == 1 ? "1 Treffer" : $"{_all.Count} Treffer")
            : unread > 0 ? $"{unread} ungelesen" : string.Empty;
        EmptyLabel.Text = _search != null ? "Keine Treffer"
            : _filter == "unread" ? "Alles gelesen"
            : _filter == "important" ? "Nichts Wichtiges"
            : "Keine Nachrichten";
        EmptyLabel.Visibility = Ui.Visible(_items.Count == 0);

        var selected = _items.FirstOrDefault(i => i.Id == keep);
        if (selected != null)
        {
            List.SelectedItem = selected;
            List.ScrollIntoView(selected);
        }
        else
        {
            Reader.Clear();
        }
    }

    private void Chip_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: string filter } || filter == _filter) return;
        _filter = filter;
        UpdateChips();
        ShowItems((List.SelectedItem as MessageItem)?.Id ?? 0);
    }

    private void UpdateChips()
    {
        var colors = ThemeService.For(ActualTheme).colors;
        foreach (var chip in new[] { ChipAll, ChipUnread, ChipImportant })
        {
            var active = (string)chip.Tag == _filter;
            chip.Background = Ui.Brush(active ? colors.surfaceStrong : colors.list);
            chip.BorderBrush = Ui.Brush(active ? colors.surfaceStrong : colors.separator);
            chip.Foreground = Ui.Brush(active ? colors.textPrimary : colors.textSecondary);
            chip.FontWeight = Ui.Weight(active);
        }
    }

    public void SetBusy(bool busy)
    {
        RefreshButton.IsEnabled = !busy;
    }

    public void OnThemeChanged()
    {
        SetSplitterHighlight(false);
        UpdateChips();
        _ = RefreshAsync(); // Kategorie-Farben passen sich an hell/dunkel an
        _ = Reader.ReloadAsync();
    }

    private async void List_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        _markReadDelay.Stop();
        if (List.SelectedItem is MessageItem item)
        {
            if (item.Id == Reader.CurrentId)
            {
                // Dieselbe Mail nach einem Abgleich: nicht neu laden, das würde flackern.
                Reader.Rebind(item);
                return;
            }
            await Reader.ShowAsync(item);
            if (item.Unread) _markReadDelay.Start();
        }
    }

    private async Task MarkSelectedReadAsync()
    {
        if (List.SelectedItem is MessageItem { Unread: true } item)
        {
            item.Unread = false;
            Reader.UpdateState(item);
            await AppCore.Run(e => e.SetRead(item.Id, true));
            App.Window?.PushChangesSoon();
            App.Window?.SetUnreadCountsChanged();
        }
    }

    private async Task SetFlaggedAsync(MessageItem item)
    {
        item.Flagged = !item.Flagged;
        Reader.UpdateState(item);
        await AppCore.Run(e => e.SetFlagged(item.Id, item.Flagged));
        App.Window?.PushChangesSoon();
        App.Window?.SetUnreadCountsChanged();
    }

    private async Task SetUnreadAsync(MessageItem item)
    {
        _markReadDelay.Stop();
        item.Unread = !item.Unread;
        Reader.UpdateState(item);
        await AppCore.Run(e => e.SetRead(item.Id, !item.Unread));
        App.Window?.PushChangesSoon();
        App.Window?.SetUnreadCountsChanged();
    }

    // ---------- Trennlinie zwischen Liste und Lesebereich ----------

    private const double MinListWidth = 260;
    private const double MinReaderWidth = 360;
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
        if (ActualWidth <= 0) return;
        // Der Lesebereich behält immer genug Platz, auch in einem schmalen Fenster.
        var clamped = Math.Clamp(_preferredListWidth, MinListWidth, MaxListWidth);
        if (Math.Abs(clamped - ListColumn.Width.Value) > 0.5) ListColumn.Width = new GridLength(clamped);
    }

    private void SaveListWidth()
    {
        var value = _preferredListWidth.ToString("0", System.Globalization.CultureInfo.InvariantCulture);
        _ = AppCore.Run(e => e.SetUiState("list_width", value));
    }

    private void Splitter_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        _dragging = Splitter.CapturePointer(e.Pointer);
        _dragStartX = e.GetCurrentPoint(this).Position.X;
        _dragStartWidth = ListColumn.Width.Value;
        e.Handled = true;
    }

    private void Splitter_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_dragging) return;
        SetListWidth(_dragStartWidth + e.GetCurrentPoint(this).Position.X - _dragStartX);
        e.Handled = true;
    }

    private void Splitter_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        if (!_dragging) return;
        _dragging = false;
        Splitter.ReleasePointerCapture(e.Pointer);
        SetSplitterHighlight(false);
        SaveListWidth();
    }

    private void Splitter_DoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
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
        SplitterLine.Width = on ? 2 : 1;
    }

    private async void Refresh_Click(object sender, RoutedEventArgs e)
    {
        if (App.Window != null) await App.Window.SyncAsync();
    }
}
