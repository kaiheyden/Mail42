using Mail42.Core;
using Mail42.Services;
using Mail42.Views;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Graphics;

namespace Mail42;

public sealed partial class MainWindow : Window
{
    private readonly DispatcherQueueTimer _syncTimer;
    private MailView? _mailView;
    private bool _suppressSelection;
    private bool _syncing;
    private string _currentKey = "home";

    public MainWindow()
    {
        InitializeComponent();
        Title = "Mail42";
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(AppTitleBar);
        AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;
        try
        {
            AppWindow.SetIcon(System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "Mail42.ico"));
        }
        catch (Exception e)
        {
            Log.Write("Symbol: " + e.Message);
        }
        PlaceWindow();

        var sidebar = ThemeService.Light.metrics.sidebarWidth;
        Nav.OpenPaneLength = sidebar;
        TitleSidebarColumn.Width = new GridLength(sidebar);

        Root.RequestedTheme = ThemeService.RequestedTheme;
        Root.ActualThemeChanged += (_, _) => OnThemeChanged();
        UpdateCaptionButtons();

        _syncTimer = DispatcherQueue.CreateTimer();
        _syncTimer.Interval = TimeSpan.FromMinutes(3);
        _syncTimer.Tick += async (_, _) => await SyncAsync();

        _ = StartAsync();
    }

    /// <summary>true, wenn gerade der dunkle Modus aktiv ist.</summary>
    public bool IsDark => Root.ActualTheme == ElementTheme.Dark;

    public XamlRoot XamlRootForDialogs => Root.XamlRoot;

    private void PlaceWindow()
    {
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        var width = Math.Min(1360, (int)(area.Width * 0.9));
        var height = Math.Min(860, (int)(area.Height * 0.9));
        AppWindow.MoveAndResize(new RectInt32(area.X + (area.Width - width) / 2, area.Y + (area.Height - height) / 2, width, height));
    }

    private async Task StartAsync()
    {
        try
        {
            var accounts = await AppCore.Run(e => e.Accounts());
            await RefreshSidebarAsync();
            if (accounts.Count == 0)
            {
                ShowWelcome();
                return;
            }
            Navigate(ThemeService.Settings.startOnHome ? "home" : "all-inboxes");
            _syncTimer.Start();
            await SyncAsync();
        }
        catch (Exception e)
        {
            Log.Write("Start: " + e);
            SyncStatus.Text = e.Message;
        }
    }

    // ---------- Seitenleiste ----------

    public async Task RefreshSidebarAsync()
    {
        var sections = await AppCore.Run(e => e.Sidebar());
        _suppressSelection = true;
        Nav.MenuItems.Clear();
        foreach (var section in sections)
        {
            if (!string.IsNullOrEmpty(section.title))
            {
                Nav.MenuItems.Add(new NavigationViewItemHeader { Content = SectionHeader(section) });
            }
            foreach (var item in section.items)
            {
                Nav.MenuItems.Add(MakeItem(item));
            }
        }
        SelectKey(_currentKey);
        _suppressSelection = false;
    }

    private static UIElement SectionHeader(SidebarSection section)
    {
        var panel = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(0, 10, 0, 0) };
        if (!string.IsNullOrEmpty(section.color))
        {
            panel.Children.Add(new Ellipse { Width = 8, Height = 8, Fill = Ui.Brush(section.color), VerticalAlignment = VerticalAlignment.Center });
        }
        panel.Children.Add(new TextBlock { Text = section.title, FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Opacity = 0.6 });
        return panel;
    }

    private static NavigationViewItem MakeItem(SidebarItem item)
    {
        var grid = new Grid { ColumnSpacing = 8 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(new TextBlock { Text = item.title, TextTrimming = TextTrimming.CharacterEllipsis });
        if (item.unread > 0)
        {
            var count = new TextBlock { Text = item.unread.ToString(), Opacity = 0.55, FontSize = 12, VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(count, 1);
            grid.Children.Add(count);
        }
        return new NavigationViewItem
        {
            Content = grid,
            Tag = item.key,
            Icon = new FontIcon { Glyph = Ui.Glyph(item.icon), FontSize = 15 },
            Margin = new Thickness(item.depth * 16, 0, 0, 0),
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
    }

    private void SelectKey(string key)
    {
        var match = Nav.MenuItems.OfType<NavigationViewItem>().FirstOrDefault(i => (string)i.Tag == key);
        if (match != null)
        {
            Nav.SelectedItem = match;
        }
    }

    private void Nav_SelectionChanged(NavigationView sender, NavigationViewSelectionChangedEventArgs args)
    {
        if (_suppressSelection) return;
        if (args.IsSettingsSelected)
        {
            _currentKey = "settings";
            Nav.Content = new SettingsView();
            return;
        }
        if (args.SelectedItem is NavigationViewItem { Tag: string key })
        {
            Show(key, 0);
        }
    }

    // ---------- Navigation ----------

    /// <summary>Zeigt ein Postfach (oder den Homescreen) und wählt es in der Seitenleiste aus.</summary>
    public void Navigate(string key, long selectMessage = 0)
    {
        _suppressSelection = true;
        SelectKey(key);
        if (!Nav.MenuItems.OfType<NavigationViewItem>().Any(i => (string)i.Tag == key))
        {
            Nav.SelectedItem = null; // z. B. Kachel-Ansichten ohne eigenen Eintrag
        }
        _suppressSelection = false;
        Show(key, selectMessage);
    }

    private void Show(string key, long selectMessage)
    {
        _currentKey = key;
        if (key == "home")
        {
            Nav.Content = new HomeView();
            return;
        }
        _mailView ??= new MailView();
        if (Nav.Content != _mailView)
        {
            Nav.Content = _mailView;
        }
        _ = _mailView.LoadAsync(key, selectMessage);
    }

    public void ShowWelcome()
    {
        _currentKey = "welcome";
        _suppressSelection = true;
        Nav.SelectedItem = null;
        _suppressSelection = false;
        Nav.Content = new WelcomeView();
    }

    /// <summary>Nach Konto- oder Einstellungsänderungen alles neu aufbauen.</summary>
    public async Task ReloadAllAsync(string? key = null)
    {
        _mailView = null;
        var accounts = await AppCore.Run(e => e.Accounts());
        await RefreshSidebarAsync();
        if (accounts.Count == 0)
        {
            _syncTimer.Stop();
            ShowWelcome();
            return;
        }
        if (!_syncTimer.IsRunning) _syncTimer.Start();
        Navigate(key ?? (_currentKey is "welcome" or "settings" ? "home" : _currentKey));
    }

    public async void AddAccount_Click(object sender, RoutedEventArgs e) => await AddAccountAsync();

    public async Task AddAccountAsync()
    {
        var dialog = new AccountDialog { XamlRoot = Root.XamlRoot, RequestedTheme = Root.ActualTheme };
        await dialog.ShowAsync();
        if (dialog.CreatedAccountId != 0)
        {
            await ReloadAllAsync("all-inboxes");
            await SyncAsync();
        }
    }

    // ---------- Abgleich ----------

    public async Task SyncAsync()
    {
        if (_syncing) return;
        _syncing = true;
        SyncStatus.Text = "Neue Mails werden abgerufen …";
        _mailView?.SetBusy(true);
        try
        {
            var report = await AppCore.Run(e => e.SyncAll());
            SyncStatus.Text = report.errors.Count > 0
                ? string.Join("\n", report.errors)
                : $"Aktualisiert um {DateTime.Now:HH:mm}";
            if (report.newMessages > 0 || report.errors.Count == 0)
            {
                await RefreshSidebarAsync();
                if (_currentKey == "home" && Nav.Content is HomeView home) await home.LoadAsync();
                else if (Nav.Content == _mailView && _mailView != null) await _mailView.RefreshAsync();
            }
        }
        catch (Exception ex)
        {
            Log.Write("Abgleich: " + ex);
            SyncStatus.Text = ex.Message;
        }
        finally
        {
            _syncing = false;
            _mailView?.SetBusy(false);
        }
    }

    /// <summary>Lokale Änderungen (gelesen, markiert) im Hintergrund zum Server schicken.</summary>
    public void PushChangesSoon()
    {
        _ = AppCore.Run(e => e.PushChanges());
    }

    public void SetUnreadCountsChanged() => _ = RefreshSidebarAsync();

    // ---------- Aussehen ----------

    private void OnThemeChanged()
    {
        UpdateCaptionButtons();
        if (Nav.Content is HomeView home) _ = home.LoadAsync();
        _mailView?.OnThemeChanged();
    }

    public void ApplySettings()
    {
        ThemeService.Apply();
        _mailView = null; // mit neuen Schriften und Abständen neu aufbauen
        Root.RequestedTheme = ThemeService.RequestedTheme;
        UpdateCaptionButtons();
    }

    private void UpdateCaptionButtons()
    {
        var theme = ThemeService.For(Root.ActualTheme);
        var bar = AppWindow.TitleBar;
        bar.ButtonBackgroundColor = Colors.Transparent;
        bar.ButtonInactiveBackgroundColor = Colors.Transparent;
        bar.ButtonForegroundColor = Ui.ParseColor(theme.colors.textPrimary);
        bar.ButtonInactiveForegroundColor = Ui.ParseColor(theme.colors.textTertiary);
        bar.ButtonHoverBackgroundColor = Ui.ParseColor(theme.colors.hover);
        bar.ButtonHoverForegroundColor = Ui.ParseColor(theme.colors.textPrimary);
        bar.ButtonPressedBackgroundColor = Ui.ParseColor(theme.colors.selection);
    }
}
