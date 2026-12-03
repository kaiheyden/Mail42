using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Web.WebView2.Core;
using Windows.Graphics;
using VirtualKey = Windows.System.VirtualKey;
using VirtualKeyModifiers = Windows.System.VirtualKeyModifiers;

namespace Browse42;

/// <summary>Ein Tab: Kopfeintrag in der Tableiste und (sobald eine Seite geladen wird) eine eigene WebView2.</summary>
internal sealed class BrowserTab
{
    public BrowserTab(TabViewItem item) => Item = item;

    public TabViewItem Item { get; }
    public WebView2? View { get; set; }
    public Task? Ready { get; set; }
    public string? Url { get; set; }
    public bool Loading { get; set; }
}

public sealed partial class MainWindow : Window
{
    private const string Grotesk = "ms-appx:///Assets/Fonts/SpaceGrotesk.ttf#Space Grotesk";
    private const string Inter = "ms-appx:///Assets/Fonts/Inter.ttf#Inter, Segoe UI Variable Text, Segoe UI";
    private const string SearchUrl = "https://www.google.com/search?q=";

    // Feste Kacheln für den Anfang. Später frei anpassbar und zentral aus dem Leitstand.
    private static readonly (string Name, string Url, string Color)[] DefaultTiles =
    {
        ("Google", "https://www.google.com", "#FF4285F4"),
        ("YouTube", "https://www.youtube.com", "#FFFF3B30"),
        ("Wikipedia", "https://de.wikipedia.org", "#FF8E8E93"),
        ("Maps", "https://maps.google.com", "#FF34C759"),
        ("Tagesschau", "https://www.tagesschau.de", "#FF0A84FF"),
    };

    private readonly List<BrowserTab> _tabs = new();
    private bool _serious;
    private ElementTheme _theme;
    private bool _fullScreen;

    public MainWindow()
    {
        InitializeComponent();
        Title = "Browse42";
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(DragRegion);
        AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;
        try
        {
            AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "Browse42.ico"));
        }
        catch (Exception e)
        {
            Log.Write("Symbol: " + e.Message);
        }
        StyleCaptionButtons();
        PlaceWindow();

        Root.FontFamily = new FontFamily(Inter);
        StartMark.FontFamily = new FontFamily(Grotesk);
        HomeMarkText.FontFamily = new FontFamily(Grotesk);

        _theme = Options.Current.Theme switch
        {
            "light" => ElementTheme.Light,
            "dark" => ElementTheme.Dark,
            _ => ElementTheme.Default,
        };
        ApplyTheme();
        _serious = Options.Current.Serious;
        ApplyMode();
        BuildTiles();
        AddShortcuts();

        Root.Loaded += (_, _) =>
        {
            OpenTab(Options.Current.StartUrl);
            if (string.IsNullOrWhiteSpace(Options.Current.StartUrl)) StartSearch.Focus(FocusState.Programmatic);
        };
    }

    private BrowserTab? Current =>
        Tabs.SelectedItem is TabViewItem item ? _tabs.FirstOrDefault(t => t.Item == item) : null;

    // ---------- Fenster ----------

    private void PlaceWindow()
    {
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = 640;
            presenter.PreferredMinimumHeight = 420;
        }
        try
        {
            var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
            var width = Math.Min(1360, area.Width - 80);
            var height = Math.Min(880, area.Height - 60);
            AppWindow.MoveAndResize(new RectInt32(area.X + (area.Width - width) / 2, area.Y + (area.Height - height) / 2, width, height));
        }
        catch (Exception e)
        {
            Log.Write("Fenster: " + e.Message);
        }
        if (Options.Current.Maximized && AppWindow.Presenter is OverlappedPresenter p) p.Maximize();
    }

    private void StyleCaptionButtons()
    {
        // Der Kopf ist immer schwarz, darum bleiben die Fensterknöpfe hell.
        var bar = AppWindow.TitleBar;
        bar.ButtonBackgroundColor = Colors.Transparent;
        bar.ButtonInactiveBackgroundColor = Colors.Transparent;
        bar.ButtonForegroundColor = Colors.White;
        bar.ButtonInactiveForegroundColor = Colors.Gray;
        bar.ButtonHoverBackgroundColor = Windows.UI.Color.FromArgb(40, 255, 255, 255);
        bar.ButtonHoverForegroundColor = Colors.White;
        bar.ButtonPressedBackgroundColor = Windows.UI.Color.FromArgb(70, 255, 255, 255);
    }

    private void SetFullScreen(bool on)
    {
        if (_fullScreen == on) return;
        _fullScreen = on;
        Header.Visibility = on ? Visibility.Collapsed : Visibility.Visible;
        ContentFrame.CornerRadius = on ? new CornerRadius(0) : new CornerRadius(14, 14, 0, 0);
        Grid.SetRow(ContentFrame, on ? 0 : 2);
        Grid.SetRowSpan(ContentFrame, on ? 3 : 1);
        AppWindow.SetPresenter(on ? AppWindowPresenterKind.FullScreen : AppWindowPresenterKind.Overlapped);
    }

    // ---------- Tabs ----------

    private BrowserTab OpenTab(string? url, bool select = true)
    {
        var item = new TabViewItem
        {
            Header = "Neuer Tab",
            IconSource = new FontIconSource { Glyph = "\uE774" },
        };
        var tab = new BrowserTab(item);
        _tabs.Add(tab);
        Tabs.TabItems.Add(item);
        if (select) Tabs.SelectedItem = item;
        if (!string.IsNullOrWhiteSpace(url)) Navigate(tab, url);
        else ShowCurrent();
        return tab;
    }

    private void CloseTab(BrowserTab tab)
    {
        var index = _tabs.IndexOf(tab);
        _tabs.Remove(tab);
        Tabs.TabItems.Remove(tab.Item);
        if (tab.View is not null)
        {
            Host.Children.Remove(tab.View);
            try { tab.View.Close(); } catch (Exception e) { Log.Write("Tab schließen: " + e.Message); }
        }
        if (_tabs.Count == 0)
        {
            // Wie in Chrome: Der letzte Tab schließt das Fenster.
            Close();
            return;
        }
        Tabs.SelectedItem = _tabs[Math.Clamp(index, 0, _tabs.Count - 1)].Item;
    }

    private void OnAddTab(TabView sender, object args)
    {
        OpenTab(null);
        StartSearch.Focus(FocusState.Programmatic);
    }

    private void OnTabClose(TabView sender, TabViewTabCloseRequestedEventArgs args)
    {
        var tab = _tabs.FirstOrDefault(t => t.Item == args.Tab);
        if (tab is not null) CloseTab(tab);
    }

    private void OnTabSelected(object sender, SelectionChangedEventArgs e) => ShowCurrent();

    private void SelectNeighbour(int step)
    {
        if (_tabs.Count < 2) return;
        var order = Tabs.TabItems.OfType<TabViewItem>().ToList();
        var index = order.IndexOf(Tabs.SelectedItem as TabViewItem ?? order[0]);
        Tabs.SelectedItem = order[(index + step + order.Count) % order.Count];
    }

    // ---------- Navigation ----------

    /// <summary>Aus einer Eingabe wird eine Adresse: echte Adressen direkt, alles andere als Suche.</summary>
    internal static Uri? ToUri(string input)
    {
        var text = input.Trim();
        if (text.Length == 0) return null;
        if (Uri.TryCreate(text, UriKind.Absolute, out var direct)
            && direct.Scheme is "http" or "https" or "file" or "about")
            return direct;
        if (!text.Contains(' '))
        {
            var host = text.Split('/', '?', '#')[0];
            if (host.StartsWith("localhost", StringComparison.OrdinalIgnoreCase)
                && Uri.TryCreate("http://" + text, UriKind.Absolute, out var local))
                return local;
            if (host.Contains('.') && !host.StartsWith('.') && !host.EndsWith('.')
                && Uri.TryCreate("https://" + text, UriKind.Absolute, out var web))
                return web;
        }
        return new Uri(SearchUrl + Uri.EscapeDataString(text));
    }

    private async void Navigate(BrowserTab tab, string input)
    {
        var uri = ToUri(input);
        if (uri is null) return;
        tab.Url = uri.ToString();
        tab.Loading = true;
        ShowCurrent();
        try
        {
            await EnsureView(tab);
            tab.View!.CoreWebView2.Navigate(uri.ToString());
            tab.View.Focus(FocusState.Programmatic);
        }
        catch (Exception e)
        {
            Log.Write("Navigation: " + e);
            tab.Url = null;
            tab.Loading = false;
            EngineMissing.Visibility = Visibility.Visible;
            ShowCurrent();
        }
    }

    private Task EnsureView(BrowserTab tab)
    {
        if (tab.Ready is not null) return tab.Ready;
        var view = new WebView2 { Visibility = Visibility.Collapsed };
        tab.View = view;
        Host.Children.Add(view);
        tab.Ready = SetUpView(tab, view);
        return tab.Ready;
    }

    private async Task SetUpView(BrowserTab tab, WebView2 view)
    {
        await view.EnsureCoreWebView2Async();
        var core = view.CoreWebView2;
        ApplyPageTheme(core);
        try
        {
            core.Profile.PreferredTrackingPreventionLevel = CoreWebView2TrackingPreventionLevel.Balanced;
        }
        catch (Exception e)
        {
            Log.Write("Tracking-Schutz: " + e.Message);
        }
        core.Settings.IsStatusBarEnabled = true;
        core.Settings.AreDefaultContextMenusEnabled = true;

        core.DocumentTitleChanged += (_, _) =>
        {
            var title = string.IsNullOrWhiteSpace(core.DocumentTitle) ? core.Source : core.DocumentTitle;
            tab.Item.Header = title;
            ToolTipService.SetToolTip(tab.Item, title);
            if (tab == Current) Title = title + " – Browse42";
        };
        core.SourceChanged += (_, _) =>
        {
            tab.Url = core.Source;
            if (tab == Current) UpdateAddress(tab);
        };
        core.NavigationStarting += (_, _) =>
        {
            tab.Loading = true;
            if (tab == Current) UpdateChrome(tab);
        };
        core.NavigationCompleted += (_, args) =>
        {
            tab.Loading = false;
            if (!args.IsSuccess) Log.Write($"Seite nicht geladen ({args.WebErrorStatus}): {core.Source}");
            if (tab == Current) UpdateChrome(tab);
        };
        core.HistoryChanged += (_, _) =>
        {
            if (tab == Current) UpdateChrome(tab);
        };
        core.NewWindowRequested += (_, args) =>
        {
            // Links, die ein neues Fenster wollen, öffnen wir als neuen Tab daneben.
            args.Handled = true;
            OpenTab(args.Uri);
        };
        core.FaviconChanged += async (_, _) =>
        {
            try
            {
                using var stream = await core.GetFaviconAsync(CoreWebView2FaviconImageFormat.Png);
                if (stream is null || stream.Size == 0)
                {
                    tab.Item.IconSource = new FontIconSource { Glyph = "\uE774" };
                    return;
                }
                var image = new BitmapImage();
                await image.SetSourceAsync(stream);
                tab.Item.IconSource = new ImageIconSource { ImageSource = image };
            }
            catch (Exception e)
            {
                Log.Write("Symbol der Seite: " + e.Message);
            }
        };
        core.ContainsFullScreenElementChanged += (_, _) => SetFullScreen(core.ContainsFullScreenElement);
        core.ProcessFailed += (_, args) => Log.Write("Web-Prozess ausgefallen: " + args.ProcessFailedKind);
    }

    private void ShowCurrent()
    {
        var current = Current;
        foreach (var tab in _tabs)
        {
            if (tab.View is not null)
                tab.View.Visibility = tab == current && tab.Url is not null ? Visibility.Visible : Visibility.Collapsed;
        }
        StartPage.Visibility = current?.Url is null ? Visibility.Visible : Visibility.Collapsed;
        if (current is null) return;
        Title = current.Url is null ? "Browse42" : $"{current.Item.Header} – Browse42";
        UpdateAddress(current);
        UpdateChrome(current);
    }

    private void UpdateAddress(BrowserTab tab)
    {
        if (Address.FocusState != FocusState.Unfocused) return;
        Address.Text = tab.Url ?? "";
    }

    private void UpdateChrome(BrowserTab tab)
    {
        var core = tab.View?.CoreWebView2;
        BackButton.IsEnabled = core?.CanGoBack ?? false;
        ForwardButton.IsEnabled = core?.CanGoForward ?? false;
        ReloadButton.IsEnabled = tab.Url is not null;
        ReloadIcon.Glyph = tab.Loading ? "\uE711" : "\uE72C";
        Loading.Visibility = tab.Loading ? Visibility.Visible : Visibility.Collapsed;
    }

    private void OnBack(object sender, RoutedEventArgs e) => Current?.View?.CoreWebView2?.GoBack();

    private void OnForward(object sender, RoutedEventArgs e) => Current?.View?.CoreWebView2?.GoForward();

    private void OnReload(object sender, RoutedEventArgs e)
    {
        var core = Current?.View?.CoreWebView2;
        if (core is null) return;
        if (Current!.Loading) core.Stop();
        else core.Reload();
    }

    private void OnHome(object sender, RoutedEventArgs e) => OpenTab(null);

    // ---------- Adresszeile und Startseite ----------

    private void OnAddressKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == VirtualKey.Enter)
        {
            e.Handled = true;
            var tab = Current ?? OpenTab(null);
            Navigate(tab, Address.Text);
        }
        else if (e.Key == VirtualKey.Escape)
        {
            e.Handled = true;
            Address.Text = Current?.Url ?? "";
            Current?.View?.Focus(FocusState.Programmatic);
        }
    }

    private void OnAddressFocus(object sender, RoutedEventArgs e) =>
        DispatcherQueue.TryEnqueue(() => Address.SelectAll());

    private void OnAddressLostFocus(object sender, RoutedEventArgs e)
    {
        if (Current is { } tab) Address.Text = tab.Url ?? "";
    }

    private void OnStartSearchKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != VirtualKey.Enter || string.IsNullOrWhiteSpace(StartSearch.Text)) return;
        e.Handled = true;
        var text = StartSearch.Text;
        StartSearch.Text = "";
        Navigate(Current ?? OpenTab(null), text);
    }

    private void BuildTiles()
    {
        foreach (var (name, url, color) in DefaultTiles)
        {
            var mark = new Border
            {
                Width = 44,
                Height = 44,
                CornerRadius = new CornerRadius(12),
                Background = new SolidColorBrush(ParseColor(color)) { Opacity = 0.14 },
                HorizontalAlignment = HorizontalAlignment.Center,
                Child = new TextBlock
                {
                    Text = name[..1],
                    FontFamily = new FontFamily(Grotesk),
                    FontSize = 20,
                    FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                    Foreground = new SolidColorBrush(ParseColor(color)),
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center,
                },
            };
            var label = new TextBlock
            {
                Text = name,
                FontSize = 12,
                HorizontalAlignment = HorizontalAlignment.Center,
                TextTrimming = TextTrimming.CharacterEllipsis,
            };
            var button = new Button
            {
                Width = 96,
                Height = 96,
                Padding = new Thickness(6),
                CornerRadius = new CornerRadius(18),
                BorderThickness = new Thickness(1),
                Content = new StackPanel { Spacing = 8, Children = { mark, label } },
            };
            button.SetValue(AutomationPropertiesName, name);
            ToolTipService.SetToolTip(button, url);
            button.Click += (_, _) => Navigate(Current ?? OpenTab(null), url);
            TileList.Items.Add(button);
        }
        ApplyTileBrushes();
    }

    private static readonly DependencyProperty AutomationPropertiesName =
        Microsoft.UI.Xaml.Automation.AutomationProperties.NameProperty;

    private void ApplyTileBrushes()
    {
        // Die Kachelfarben kommen aus den Hell/Dunkel-Wörterbüchern des Fensters.
        var dark = IsDark;
        var background = new SolidColorBrush(dark ? ParseColor("#FF1C1C1E") : Colors.White);
        var border = new SolidColorBrush(dark ? ParseColor("#FF2C2C2E") : ParseColor("#FFE5E5EA"));
        var text = new SolidColorBrush(dark ? ParseColor("#FFF2F2F7") : ParseColor("#FF1C1C1E"));
        foreach (var button in TileList.Items.OfType<Button>())
        {
            button.Background = background;
            button.BorderBrush = border;
            if (button.Content is StackPanel { Children.Count: 2 } panel && panel.Children[1] is TextBlock label)
                label.Foreground = text;
        }
    }

    private static Windows.UI.Color ParseColor(string hex)
    {
        var v = Convert.ToUInt32(hex.TrimStart('#'), 16);
        return Windows.UI.Color.FromArgb((byte)(v >> 24), (byte)(v >> 16), (byte)(v >> 8), (byte)v);
    }

    // ---------- Hell/Dunkel und Panik/Seriös ----------

    private void OnToggleTheme(object sender, RoutedEventArgs e)
    {
        _theme = IsDark ? ElementTheme.Light : ElementTheme.Dark;
        ApplyTheme();
    }

    private bool IsDark => _theme == ElementTheme.Dark
        || (_theme == ElementTheme.Default && Application.Current.RequestedTheme == ApplicationTheme.Dark);

    private void ApplyTheme()
    {
        Root.RequestedTheme = _theme;
        Header.RequestedTheme = ElementTheme.Dark; // Der Kopf bleibt immer schwarz.
        ThemeIcon.Glyph = IsDark ? "\uE706" : "\uE708";
        ApplyTileBrushes();
        foreach (var tab in _tabs)
        {
            if (tab.View?.CoreWebView2 is { } core) ApplyPageTheme(core);
        }
    }

    private void ApplyPageTheme(CoreWebView2 core)
    {
        try
        {
            core.Profile.PreferredColorScheme = _theme switch
            {
                ElementTheme.Light => CoreWebView2PreferredColorScheme.Light,
                ElementTheme.Dark => CoreWebView2PreferredColorScheme.Dark,
                _ => CoreWebView2PreferredColorScheme.Auto,
            };
        }
        catch (Exception e)
        {
            Log.Write("Farbschema: " + e.Message);
        }
    }

    private void OnToggleMode(object sender, RoutedEventArgs e)
    {
        _serious = !_serious;
        ApplyMode();
    }

    private void ApplyMode()
    {
        // Seriös: keine Späße. Panik: ein leises „Keine Panik.“ auf der Startseite.
        ModeText.Text = _serious ? "Seriös" : "Panik";
        Joke.Visibility = _serious ? Visibility.Collapsed : Visibility.Visible;
        ToolTipService.SetToolTip(ModeButton, _serious ? "Seriös-Modus: keine Späße" : "Panik-Modus: mit kleinen Späßen");
    }

    // ---------- Tastenkürzel wie in Chrome ----------

    private void AddShortcuts()
    {
        void Add(VirtualKey key, VirtualKeyModifiers modifiers, Action action)
        {
            var accelerator = new KeyboardAccelerator { Key = key, Modifiers = modifiers };
            accelerator.Invoked += (_, args) =>
            {
                args.Handled = true;
                action();
            };
            Root.KeyboardAccelerators.Add(accelerator);
        }

        var ctrl = VirtualKeyModifiers.Control;
        Add(VirtualKey.T, ctrl, () => { OpenTab(null); StartSearch.Focus(FocusState.Programmatic); });
        Add(VirtualKey.W, ctrl, () => { if (Current is { } t) CloseTab(t); });
        Add(VirtualKey.L, ctrl, () => Address.Focus(FocusState.Keyboard));
        Add(VirtualKey.F6, VirtualKeyModifiers.None, () => Address.Focus(FocusState.Keyboard));
        Add(VirtualKey.F5, VirtualKeyModifiers.None, () => Current?.View?.CoreWebView2?.Reload());
        Add(VirtualKey.R, ctrl, () => Current?.View?.CoreWebView2?.Reload());
        Add(VirtualKey.Left, VirtualKeyModifiers.Menu, () => Current?.View?.CoreWebView2?.GoBack());
        Add(VirtualKey.Right, VirtualKeyModifiers.Menu, () => Current?.View?.CoreWebView2?.GoForward());
        Add(VirtualKey.Tab, ctrl, () => SelectNeighbour(1));
        Add(VirtualKey.Tab, ctrl | VirtualKeyModifiers.Shift, () => SelectNeighbour(-1));
    }
}
