using Mail42.Services;
using Mail42.ViewModels;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace Mail42.Views;

/// <summary>Postfachansicht: Liste links, Lesebereich rechts (wie Mac Mail).</summary>
public sealed partial class MailView : UserControl
{
    private readonly DispatcherQueueTimer _searchDelay;
    private readonly DispatcherQueueTimer _markReadDelay;
    private string _key = "all-inboxes";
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

        _searchDelay = DispatcherQueue.CreateTimer();
        _searchDelay.Interval = TimeSpan.FromMilliseconds(250);
        _searchDelay.IsRepeating = false;
        _searchDelay.Tick += async (_, _) => await RefreshAsync();

        // Wie in Mac Mail: Nach kurzem Lesen gilt die Mail als gelesen.
        _markReadDelay = DispatcherQueue.CreateTimer();
        _markReadDelay.Interval = TimeSpan.FromMilliseconds(600);
        _markReadDelay.IsRepeating = false;
        _markReadDelay.Tick += async (_, _) => await MarkSelectedReadAsync();

        Reader.FlagChanged += item => _ = SetFlaggedAsync(item);
        Reader.UnreadChanged += item => _ = SetUnreadAsync(item);
    }

    public async Task LoadAsync(string key, long selectMessage = 0)
    {
        if (key != _key)
        {
            SearchBox.Text = string.Empty;
        }
        _key = key;
        MailboxTitle.Text = await AppCore.Run(e => e.MailboxTitle(key));
        await RefreshAsync(selectMessage);
    }

    /// <summary>Liste neu laden, Auswahl möglichst behalten.</summary>
    public async Task RefreshAsync(long selectMessage = 0)
    {
        var version = ++_loadVersion;
        var key = _key;
        var search = string.IsNullOrWhiteSpace(SearchBox.Text) ? null : SearchBox.Text.Trim();
        var keep = selectMessage != 0 ? selectMessage : (List.SelectedItem as MessageItem)?.Id ?? 0;
        try
        {
            var rows = await AppCore.Run(e => e.Messages(key, search));
            if (version != _loadVersion) return; // inzwischen neuere Anfrage
            _items = rows.Select(r => new MessageItem(r)).ToList();
            List.ItemsSource = _items;
            var unread = _items.Count(i => i.Unread);
            CountLabel.Text = _items.Count == 0
                ? string.Empty
                : unread > 0 ? $"{_items.Count} Nachrichten, {unread} ungelesen" : $"{_items.Count} Nachrichten";
            EmptyLabel.Text = search != null ? "Keine Treffer" : "Keine Nachrichten";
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
        catch (Exception ex)
        {
            Log.Write("Liste: " + ex);
            CountLabel.Text = ex.Message;
        }
    }

    public void SetBusy(bool busy)
    {
        Busy.IsActive = busy;
        RefreshButton.Opacity = busy ? 0 : 1;
        RefreshButton.IsEnabled = !busy;
    }

    public void OnThemeChanged()
    {
        SetSplitterHighlight(false);
        _ = Reader.ReloadAsync();
    }

    private async void List_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        _markReadDelay.Stop();
        if (List.SelectedItem is MessageItem item)
        {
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

    private void Search_TextChanged(AutoSuggestBox sender, AutoSuggestBoxTextChangedEventArgs args)
    {
        if (args.Reason != AutoSuggestionBoxTextChangeReason.UserInput) return;
        _searchDelay.Stop();
        _searchDelay.Start();
    }

    private void FocusSearch_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        SearchBox.Focus(FocusState.Keyboard);
        args.Handled = true;
    }

    private async void Refresh_Click(object sender, RoutedEventArgs e)
    {
        if (App.Window != null) await App.Window.SyncAsync();
    }
}
