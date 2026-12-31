using Mail42.Core;
using Mail42.Services;
using Mail42.Views;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Shapes;
using Windows.Graphics;

namespace Mail42;

public sealed partial class MainWindow : Window
{
    private readonly DispatcherQueueTimer _syncTimer;
    private readonly DispatcherQueueTimer _retryTimer;
    private readonly DispatcherQueueTimer _statusTimer;
    private readonly DispatcherQueueTimer _searchDelay;
    private readonly DispatcherQueueTimer _moveTimer;
    private readonly DispatcherQueueTimer _outboxTimer;
    private MailView? _mailView;
    private IntroView? _intro;
    private GameView? _game;
    private bool _suppressSelection;
    private bool _suppressSearch;
    private bool _syncing;
    private bool _active = true;
    private bool _buildingSidebar;
    private readonly Dictionary<string, NavigationViewItem> _navItems = new();
    private readonly HashSet<string> _expanded = new();
    private string _currentKey = "home";
    private string _keyBeforeSearch = "all-inboxes";

    // „Deep Thought“-Anzeige in der Titelleiste
    private DateTime? _lastSync;
    private DateTime _statusHoldUntil = DateTime.MinValue;
    private bool _syncFailed;

    public MainWindow()
    {
        InitializeComponent();
        Title = "Mail42";
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(AppTitleBar);
        AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Standard;
        try
        {
            AppWindow.SetIcon(System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "Mail42.ico"));
        }
        catch (Exception e)
        {
            Log.Write("Symbol: " + e.Message);
        }
        PlaceWindow();
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            // Kleiner lässt sich das Fenster nicht ziehen: Darunter hätten Liste und Lesebereich keinen Platz mehr.
            presenter.PreferredMinimumWidth = 940;
            presenter.PreferredMinimumHeight = 600;
            if (LaunchOptions.Current.Maximized) presenter.Maximize();
        }
        Root.SizeChanged += (_, _) => UpdateCompactLayout();
        Root.SizeChanged += (_, _) =>
        {
            if (_accountPanelOpen) SizeAccountPanel();
        };
        _sidebarCollapsed = AppCore.Engine.UiState("sidebar_view") != "d";
        ApplySidebarCollapsed();

        var sidebar = ThemeService.Light.metrics.sidebarWidth;
        Nav.OpenPaneLength = _sidebarCollapsed ? CollapsedSidebarWidth : sidebar;

        ApplyRootTheme();
        Root.ActualThemeChanged += (_, _) => OnThemeChanged();
        AppTitleBar.Loaded += (_, _) => UpdateTitleBarLayout();
        AppTitleBar.Loaded += (_, _) => UpdateBranding();
        Nav.Loaded += (_, _) =>
        {
            if (Nav.SettingsItem is NavigationViewItem settings)
            {
                // Kai 13.12.2026: nur das Zahnrad, kein Wort (wie Android); der Name bleibt für Bildschirmleser.
                settings.Content = string.Empty;
                ToolTipService.SetToolTip(settings, "Einstellungen");
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(settings, "Einstellungen");
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(settings, "Nav_settings");
            }
            // Der Fokus soll beim Start nicht im Suchfeld stehen.
            Nav.Focus(FocusState.Programmatic);
            ApplySidebarLook();
        };
        AppTitleBar.SizeChanged += (_, _) => UpdateTitleBarLayout();
        AccountSwitchLabel.SizeChanged += (_, _) => UpdateTitleBarLayout();
        CompanyLabel.SizeChanged += (_, _) => UpdateTitleBarLayout();
        _headerName = AppCore.Engine.UiState("header_name") == "1";
        Ui.Playful = AppCore.Engine.UiState("fun_mode") != "0";
        Ui.AnimationsOff = AppCore.Engine.UiState("anim_off") == "1";
        AddTestKeys();
        UpdateCaptionButtons();
        UpdateAiButton();

        // Welche Ordner aufgeklappt sind, merkt sich die App (zugeklappt ist der Normalfall).
        foreach (var key in AppCore.Engine.UiState("expanded_folders").Split('|', StringSplitOptions.RemoveEmptyEntries))
        {
            _expanded.Add(key);
        }
        Nav.Expanding += (_, a) =>
        {
            SetExpanded(a.ExpandingItemContainer, true);
            // Wer in der schmalen Leiste eine Gruppe öffnet, will ihre Ordner sehen: Die Leiste klappt dafür aus.
            if (_sidebarCollapsed && !_buildingSidebar) DispatcherQueue.TryEnqueue(() => SetSidebarCollapsed(false));
        };
        Nav.Collapsed += (_, a) => SetExpanded(a.CollapsedItemContainer, false);

        _syncTimer = DispatcherQueue.CreateTimer();
        _syncTimer.Interval = TimeSpan.FromMinutes(3);
        _syncTimer.Tick += async (_, _) => await SyncAsync();

        // Nach einem Fehler (z. B. kein Netz) versucht es Mail42 nach 30 Sekunden noch einmal.
        _retryTimer = DispatcherQueue.CreateTimer();
        _retryTimer.Interval = TimeSpan.FromSeconds(30);
        _retryTimer.IsRepeating = false;
        _retryTimer.Tick += async (_, _) => await SyncAsync();

        _statusTimer = DispatcherQueue.CreateTimer();
        _statusTimer.Interval = TimeSpan.FromSeconds(20);
        _statusTimer.Tick += (_, _) => ShowIdleStatus();
        _statusTimer.Start();

        // Postausgang: „Senden rückgängig“ und „Später senden“. Läuft nur, solange etwas wartet.
        _outboxTimer = DispatcherQueue.CreateTimer();
        _outboxTimer.Interval = TimeSpan.FromSeconds(2);
        _outboxTimer.Tick += async (_, _) => await SendDueAsync();

        _moveTimer = DispatcherQueue.CreateTimer();
        _moveTimer.IsRepeating = false;
        _moveTimer.Tick += async (_, _) => await PushMovesAsync();
        // Beim Schließen noch kurz versuchen, Verschobenes zum Server zu bringen.
        // Klappt das nicht, holt es der nächste Start nach, verloren geht nichts.
        Activated += (_, args) => _active = args.WindowActivationState != WindowActivationState.Deactivated;
        if (string.IsNullOrEmpty(LaunchOptions.Current.View) || LaunchOptions.Current.TestHooks) StartReminders();
        if (string.IsNullOrEmpty(LaunchOptions.Current.View))
        {
            Notifier.Start();
            Notifier.Clicked += () => DispatcherQueue.TryEnqueue(() =>
            {
                try
                {
                    if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } minimized) minimized.Restore();
                    Activate();
                    Navigate("all-inboxes");
                }
                catch (Exception ex)
                {
                    Log.Write("Benachrichtigung angeklickt: " + ex.Message);
                }
            });
        }
        Closed += (_, _) =>
        {
            CloseGame(); // sonst hielte das Spielfenster die App am Leben
            StopPush();
            Notifier.Stop();
            try
            {
                // Mails in der kurzen Bedenkzeit gehen vor dem Beenden noch raus. Geplante bleiben liegen.
                Task.Run(() =>
                {
                    var hurried = false;
                    foreach (var entry in AppCore.Engine.Outbox().Where(o => o.undo))
                    {
                        AppCore.Engine.SendOutboxNow(entry.id);
                        hurried = true;
                    }
                    if (hurried) AppCore.Engine.SendDue();
                }).Wait(8000);
                Task.Run(() => AppCore.Engine.FlushChanges()).Wait(2500);
            }
            catch (Exception e)
            {
                Log.Write("Beenden: " + e.Message);
            }
        };

        _searchDelay = DispatcherQueue.CreateTimer();
        _searchDelay.Interval = TimeSpan.FromMilliseconds(250);
        _searchDelay.IsRepeating = false;
        _searchDelay.Tick += (_, _) => ApplySearch();

        StartIntro();
        _ = StartAsync();
    }

    /// <summary>true, wenn gerade der dunkle Modus aktiv ist.</summary>
    public bool IsDark => Root.ActualTheme == ElementTheme.Dark;

    public XamlRoot XamlRootForDialogs => Root.XamlRoot;

    /// <summary>
    /// Im kleinen Fenster rücken Seitenleiste und Titelleiste zusammen, damit Liste und Lesebereich
    /// genug Platz behalten.
    /// </summary>
    private void UpdateCompactLayout()
    {
        var width = Root.ActualWidth;
        if (width <= 0) return;
        var full = ThemeService.Light.metrics.sidebarWidth;
        var pane = _sidebarCollapsed ? CollapsedSidebarWidth : width < 1100 ? Math.Min(full, 188) : width < 1300 ? Math.Min(full, 208) : full;
        if (Math.Abs(Nav.OpenPaneLength - pane) > 0.5) Nav.OpenPaneLength = pane;
        ContentCorner.Margin = new Thickness(pane, 0, 0, 0);
        PaneBack.Width = pane;
        CompanyLabel.MaxWidth = width < 1200 ? 130 : 260;
        StatusText.MaxWidth = width < 1200 ? 130 : 220;
        AccountSwitchLabel.MaxWidth = width < 1200 ? 120 : 220;
    }

    /// <summary>
    /// Die Ordnerliste ist immer tiefschwarz mit heller Schrift, auch wenn der Rest der App hell ist (wie der Kopf,
    /// auf allen Plattformen gleich). Sie tritt zurück und der Blick bleibt bei den Mails.
    /// </summary>
    public void ApplySidebarLook(bool rebuild = false)
    {
        try
        {
            var black = true;
            if (FindChild(Nav, "PaneContentGrid") is not Panel pane)
            {
                Log.Write("Seitenleiste: Bereich nicht gefunden, Schwarz lässt sich nicht einstellen.");
                return;
            }
            pane.RequestedTheme = black ? ElementTheme.Dark : ElementTheme.Default;
            // Markierung und Überfahren der Einträge: auf Schwarz ein zartes Weiß statt der hellen Fläche.
            var marks = new (string Key, byte Alpha)[]
            {
                ("NavigationViewItemBackgroundSelected", 36),
                ("NavigationViewItemBackgroundSelectedPointerOver", 44),
                ("NavigationViewItemBackgroundSelectedPressed", 30),
                ("NavigationViewItemBackgroundPointerOver", 22),
                ("NavigationViewItemBackgroundPressed", 16),
            };
            foreach (var (key, alpha) in marks)
            {
                if (black) pane.Resources[key] = new SolidColorBrush(Windows.UI.Color.FromArgb(alpha, 255, 255, 255));
                else pane.Resources.Remove(key);
            }
            // Die Schrift des markierten Eintrags käme sonst aus der hellen Darstellung und wäre auf Schwarz nicht lesbar.
            foreach (var state in new[] { "Selected", "SelectedPointerOver", "SelectedPressed", "PointerOver", "Pressed" })
            {
                var key = "NavigationViewItemForeground" + state;
                if (black) pane.Resources[key] = new SolidColorBrush(Colors.White);
                else pane.Resources.Remove(key);
            }
            // Nach dem Umschalten in den Einstellungen die Einträge neu aufbauen, damit sie die Farben sicher
            // übernehmen. Beim Start ist das nicht nötig, dort werden sie ohnehin gerade aufgebaut.
            if (rebuild) _ = RefreshSidebarAsync();
            if (black) pane.Background = new SolidColorBrush(Colors.Black);
            else pane.ClearValue(Panel.BackgroundProperty);
        }
        catch (Exception e)
        {
            Log.Write("Seitenleiste in Schwarz: " + e);
        }
    }

    /// <summary>
    /// Schwarze Seitenleiste: Jeder Eintrag bringt seine Farben selbst mit. Nur über den umgebenden Bereich
    /// gesetzt, griffen sie beim Überfahren nicht überall, und die Schrift wurde schwarz auf schwarz.
    /// </summary>
    private static void ApplyBlackLook(NavigationViewItem item)
    {
        var white = new SolidColorBrush(Colors.White);
        foreach (var state in new[] { "", "PointerOver", "Pressed", "Selected", "SelectedPointerOver", "SelectedPressed" })
        {
            item.Resources["NavigationViewItemForeground" + state] = white;
        }
        item.Resources["NavigationViewItemBackgroundPointerOver"] = new SolidColorBrush(Windows.UI.Color.FromArgb(30, 255, 255, 255));
        item.Resources["NavigationViewItemBackgroundPressed"] = new SolidColorBrush(Windows.UI.Color.FromArgb(20, 255, 255, 255));
        item.Resources["NavigationViewItemBackgroundSelected"] = new SolidColorBrush(Windows.UI.Color.FromArgb(40, 255, 255, 255));
        item.Resources["NavigationViewItemBackgroundSelectedPointerOver"] = new SolidColorBrush(Windows.UI.Color.FromArgb(50, 255, 255, 255));
        item.Resources["NavigationViewItemBackgroundSelectedPressed"] = new SolidColorBrush(Windows.UI.Color.FromArgb(34, 255, 255, 255));
        item.Foreground = white;
    }

    private static FrameworkElement? FindChild(DependencyObject parent, string name)
    {
        var count = VisualTreeHelper.GetChildrenCount(parent);
        for (var i = 0; i < count; i++)
        {
            var child = VisualTreeHelper.GetChild(parent, i);
            if (child is FrameworkElement { Name: var n } element && n == name) return element;
            if (FindChild(child, name) is { } deeper) return deeper;
        }
        return null;
    }

    private bool _sidebarCollapsed;
    /// <summary>
    /// Zwei Ansichten (Kai, 6.12.2026, UiState <c>sidebar_view</c>): „G“ ganz ohne Ordnerleiste, die Orte stehen im
    /// Menü im Kopf (Standard), und „D“ mit der Ordnerleiste. Eingeklappt heißt hier: Ansicht G, die Leiste ist weg.
    /// </summary>
    private const double CollapsedSidebarWidth = 0;

    private void SidebarToggle_Click(object sender, RoutedEventArgs e)
    {
        SetSidebarCollapsed(!_sidebarCollapsed);
        PopFolderIcon();
    }

    /// <summary>Der Ordner springt beim Klick kurz auf und federt zurück, dann gleitet die Ordnerliste.</summary>
    private void PopFolderIcon()
    {
        if (!Ui.AnimationsEnabled) return;
        try
        {
            var board = new Storyboard();
            foreach (var axis in new[] { "ScaleX", "ScaleY" })
            {
                var pop = new DoubleAnimationUsingKeyFrames();
                pop.KeyFrames.Add(new DiscreteDoubleKeyFrame { KeyTime = TimeSpan.Zero, Value = 0.78 });
                pop.KeyFrames.Add(new EasingDoubleKeyFrame
                {
                    KeyTime = TimeSpan.FromMilliseconds(420),
                    Value = 1,
                    EasingFunction = new ElasticEase { EasingMode = EasingMode.EaseOut, Oscillations = 2, Springiness = 5 },
                });
                Storyboard.SetTarget(pop, SidebarToggleScale);
                Storyboard.SetTargetProperty(pop, axis);
                board.Children.Add(pop);
            }
            board.Begin();
        }
        catch (Exception e)
        {
            Log.Write("Ordner-Symbol: " + e.Message);
        }
    }

    private void SetSidebarCollapsed(bool collapsed)
    {
        _sidebarCollapsed = collapsed;
        ApplySidebarCollapsed();
        // Unterordner zuklappen (eingeklappt) oder so wiederherstellen, wie sie vorher offen waren.
        _ = RefreshSidebarAsync();
        var value = _sidebarCollapsed ? "g" : "d";
        _ = AppCore.Run(en => en.SetUiState("sidebar_view", value));
    }

    /// <summary>
    /// Eingeklappt bleibt von der Seitenleiste nur eine schmale Leiste mit Symbolen; Liste und Mail
    /// bekommen den Platz. Die App merkt sich die Wahl.
    /// </summary>
    private void ApplySidebarCollapsed()
    {
        try
        {
            // Die Leiste wird nur schmal gestellt. Die eingebaute Umschaltung auf die schmale Darstellung
            // (PaneDisplayMode) verträgt sich nicht mit den aufklappbaren Einträgen und schlägt fehl.
            UpdateCompactLayout();
            NewMailLabel.Visibility = Ui.Visible(!_sidebarCollapsed);
            NewMailButton.Margin = _sidebarCollapsed ? new Thickness(4, 8, 4, 2) : new Thickness(12, 8, 12, 2);
            NewMailButton.Padding = _sidebarCollapsed ? new Thickness(13, 0, 13, 0) : new Thickness(12, 0, 14, 0);
            PaneFooterPanel.Visibility = Ui.Visible(!_sidebarCollapsed);
            SidebarToggleIcon.Glyph = _sidebarCollapsed ? "\uE8B7" : "\uE838"; // Ordner zu oder offen
            UpdatePlaceButton();
        }
        catch (Exception e)
        {
            Log.Write("Seitenleiste einklappen: " + e);
        }
    }

    private void PlaceWindow()
    {
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        var width = Math.Min(1440, (int)(area.Width * 0.92));
        var height = Math.Min(900, (int)(area.Height * 0.92));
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
            var view = LaunchOptions.Current.View;
            if (view != null)
            {
                await ShowTestViewAsync(view);
                return;
            }
            Navigate(ThemeService.Settings.startOnHome || _introShown ? "home" : "all-inboxes");
            _started = true;
            _syncTimer.Start();
            StartPush();
            _outboxTimer.Start(); // holt nach, was beim letzten Mal noch wartete
            _ = OfferUpdateAsync();
            await SyncAsync();
        }
        catch (Exception e)
        {
            Log.Write("Start: " + e);
            SetStatus(OrbitState.Error, e.Message);
        }
    }

    /// <summary>
    /// Kurz nach dem Start still nachsehen, ob die Firma eine andere Version freigegeben hat, und sie dann anbieten.
    /// Fehler (Server nicht erreichbar, keine Adresse) stören niemanden und landen nur im Protokoll.
    /// </summary>
    private async Task OfferUpdateAsync()
    {
        try
        {
            await Task.Delay(TimeSpan.FromSeconds(20));
            var setup = await AppCore.Run(e => e.UpdateSetup());
            if (!UpdateService.Ready(setup)) return;
            var info = await UpdateService.CheckAsync();
            if (!info.install || Root.XamlRoot == null) return;
            var dialog = new ContentDialog
            {
                XamlRoot = Root.XamlRoot,
                RequestedTheme = Root.ActualTheme,
                Title = "Neue Version von Mail42",
                Content = new TextBlock { Text = info.notes.Length > 0 ? info.message + "\n\n" + info.notes : info.message, TextWrapping = TextWrapping.Wrap },
                PrimaryButtonText = "Installieren und neu starten",
                CloseButtonText = "Später",
                DefaultButton = ContentDialogButton.Primary,
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            SetStatus(OrbitState.Busy, "Die neue Version wird geladen und geprüft …");
            await UpdateService.InstallAsync();
        }
        catch (Exception e)
        {
            Log.Write("Update: " + e.Message);
        }
    }

    /// <summary>Ansicht für Tests und Bildschirmfotos direkt öffnen (siehe LaunchOptions).</summary>
    private async Task ShowTestViewAsync(string view)
    {
        switch (view)
        {
            case "inbox":
                Navigate("all-inboxes");
                break;
            case "message":
                var rows = await AppCore.Run(e => e.Messages("all-inboxes", null));
                Navigate("all-inboxes", rows.Count > 0 ? rows[0].id : 0);
                break;
            case "selection":
                // Drei Mails markiert, eine davon gerade gelöscht: zeigt Mehrfachauswahl und „Rückgängig“.
                var all = await AppCore.Run(e => e.Messages("all-inboxes", null));
                Navigate("all-inboxes");
                await Task.Delay(4000); // damit die Meldung „Rückgängig“ beim Foto noch steht
                if (_mailView != null && all.Count > 4) await _mailView.ShowTestSelectionAsync(all.Skip(1).Take(3).Select(r => r.id).ToList(), all[0].id);
                break;
            case "compose":
                // Antwort auf die neueste Mail, damit das Schreibfenster mit Verlauf zu sehen ist.
                var newest = await AppCore.Run(e => e.Messages("all-inboxes", null));
                Navigate("all-inboxes", newest.Count > 0 ? newest[0].id : 0);
                if (newest.Count > 0) await ComposeAsync("reply", newest[0].id);
                break;
            case "pictures":
                // Der Bildbetrachter mit zwei Beispielbildern über der Mailansicht.
                Navigate("all-inboxes");
                await Task.Delay(1500);
                ImageViewer.ShowExamples(Root.XamlRoot);
                break;
            case "bigthought":
                // Deep Thought mit einem Beispielgespräch und einer Rückfrage.
                Navigate("home");
                BigThoughtView.UseExample();
                await OpenBigThoughtAsync(false);
                break;
            case "widgets":
                // Startseite im Anpassen-Modus mit einer zusätzlichen Kachel.
                await AppCore.Run(e => e.SetHomeLayout(new List<HomeLayoutItem>
                {
                    new("reply", HomeSize.Large), new("unread", HomeSize.Small), new("waiting", HomeSize.Small),
                    new("flagged", HomeSize.Small), new("invoices", HomeSize.Medium), new("invites", HomeSize.Medium),
                }));
                Navigate("home");
                await Task.Delay(1500);
                Home?.SetEditing(true);
                break;
            case "signature":
                // Signatur-Assistent über den Einstellungen.
                _currentKey = "settings";
                var settingsView = new SettingsView();
                Nav.Content = settingsView;
                await Task.Delay(1500);
                var firstAccount = (await AppCore.Run(e => e.Accounts())).FirstOrDefault();
                if (firstAccount != null) _ = settingsView.ShowSignatureDialogAsync(firstAccount);
                break;
            case "print":
                // Druckansicht der neuesten Mail mit Druckdialog.
                var toPrint = await AppCore.Run(e => e.Messages("all-inboxes", null));
                Navigate("all-inboxes", toPrint.Count > 0 ? toPrint[0].id : 0);
                await Task.Delay(3000);
                if (_mailView != null) await _mailView.PrintOpenMailAsync();
                break;
            case "window":
                // Doppelklick: Mail im eigenen Fenster.
                Navigate("all-inboxes");
                await Task.Delay(2500);
                _mailView?.OpenFirstInWindow();
                break;
            case "pdf":
                // Mail mit PDF-Anhang öffnen und den eingebauten Betrachter zeigen.
                var withPdf = (await AppCore.Run(e => e.Messages("all-inboxes", null))).FirstOrDefault(r => r.hasAttachments);
                if (withPdf == null) break;
                Navigate("all-inboxes", withPdf.id);
                await Task.Delay(3000);
                if (_mailView != null) await _mailView.OpenFirstAttachmentAsync();
                break;
            case "sort":
                // Der Dialog „Mails in Ordner sortieren“ über dem Posteingang.
                Navigate("all-inboxes");
                await Task.Delay(1500);
                _ = ShowFolderSortAsync();
                break;
            case "game":
                Navigate("home");
                OpenGame(demo: true);
                break;
            case "settings":
                _currentKey = "settings";
                Nav.Content = new SettingsView();
            Ui.FadeIn(Nav.Content as UIElement);
                break;
            default:
                Navigate("home");
                break;
        }
        _lastSync = DateTime.Now;
        ShowIdleStatus();
    }

    // ---------- Intro ----------

    private void StartIntro()
    {
        var options = LaunchOptions.Current;
        var hold = options.View == "intro";
        if (!hold && (options.NoIntro || !ThemeService.Settings.showIntro)) return;
        try
        {
            _intro = new IntroView(AppCore.Engine.Intro());
            Grid.SetRowSpan(_intro, 2);
            Canvas.SetZIndex(_intro, 100);
            _intro.Finished += EndIntro;
            // Performance gewählt: Die Startseite steht schon unter dem zerfallenden Startbild.
            _intro.Reveal += () => { if (_started && _currentKey != "home") Navigate("home"); };
            _introShown = !hold;
            Root.Children.Add(_intro);
            UpdateCaptionButtons();
        }
        catch (Exception e)
        {
            // Das Intro ist Schmuck; die App startet auch ohne.
            Log.Write("Intro: " + e);
            EndIntro();
        }
    }

    /// <summary>Nach dem Startbild kommt immer zuerst die Startseite, auch über den Start-Knopf.</summary>
    private bool _introShown;

    private bool _started;

    private void EndIntro()
    {
        if (_intro == null) return;
        Root.Children.Remove(_intro);
        _intro = null;
        UpdateCaptionButtons();
        UpdateRemindersVisible();
        if (_started && LaunchOptions.Current.View == null && _currentKey != "home") Navigate("home");
    }

    // ---------- Deep Thought ----------

    /// <summary>
    /// Nur mit --test-hooks: Liegt im Datenordner die Datei „test-command.txt“ mit dem Wort „pictures“, öffnet sich
    /// der Bildbetrachter mit zwei Beispielbildern. Das Beispielpostfach enthält keine Bilder als Anhang, die
    /// Klicktests könnten den Betrachter sonst nicht erreichen.
    /// </summary>
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _testTimer;

    private void AddTestKeys()
    {
        if (!LaunchOptions.Current.TestHooks) return;
        var file = System.IO.Path.Combine(AppCore.DataDir, "test-command.txt");
        // Der Zeitgeber hängt am Fenster, sonst räumt ihn die Laufzeit weg, bevor er zum ersten Mal läuft.
        var timer = _testTimer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(400);
        timer.Tick += (_, _) =>
        {
            try
            {
                if (!System.IO.File.Exists(file)) return;
                var command = System.IO.File.ReadAllText(file).Trim();
                System.IO.File.Delete(file);
                Log.Write("Testbefehl: " + command);
                if (command == "pictures") ImageViewer.ShowExamples(Root.XamlRoot);
                else if (command == "office") _ = OfficeViewer.ShowExampleAsync();
                // „offline:Name“ = Konto seit 20 Minuten nicht erreichbar, „offline:“ = alle wieder da.
                else if (command.StartsWith("offline:", StringComparison.Ordinal))
                {
                    var name = command["offline:".Length..].Trim();
                    NoteOffline(name.Length > 0 ? new[] { name + ": Zeitüberschreitung" } : Array.Empty<string>(), longAgo: true);
                }
            }
            catch (Exception e)
            {
                Log.Write("Testbefehl: " + e.Message);
            }
        };
        timer.Start();
    }

    private BigThoughtView? _bigThought;

    public void OpenBigThought() => _ = OpenBigThoughtAsync(true);

    /// <summary>
    /// Öffnet den Vollbild-Chat mit der KI. Im Panik-Modus zerfällt dabei der ganze Bildschirm in Pixel.
    /// Die Ansicht kommt erst jetzt ins Fenster (wie das Startbild), damit Bildschirmleser und Klicktests sie finden.
    /// </summary>
    private async Task OpenBigThoughtAsync(bool dissolve)
    {
        if (_bigThought != null || _intro != null) return;
        try
        {
            var shot = dissolve && Ui.Playful && Ui.AnimationsEnabled ? await PixelDissolve.CaptureAsync(Root) : null;
            if (_bigThought != null) return;
            var view = new BigThoughtView();
            Grid.SetRowSpan(view, 2);
            Canvas.SetZIndex(view, 90);
            view.Closed += CloseBigThought;
            _bigThought = view;
            Root.Children.Add(view);
            if (shot != null) PixelDissolve.Play(Root, shot);
        }
        catch (Exception e)
        {
            Log.Write("Deep Thought: " + e);
            CloseBigThought();
        }
    }

    private void CloseBigThought()
    {
        if (_bigThought == null) return;
        Root.Children.Remove(_bigThought);
        _bigThought = null;
    }

    // ---------- Mini-Spiel hinter der 42 ----------

    private void Orbit_Click(object sender, RoutedEventArgs e) => OpenGame();

    private Window? _gameWindow;

    /// <summary>Das Spiel läuft in einem eigenen, handlichen Fenster neben den Mails.</summary>
    private void OpenGame(bool demo = false)
    {
        if (_intro != null || (!Ui.Playful && !demo)) return;
        if (_gameWindow != null)
        {
            _gameWindow.Activate();
            return;
        }
        try
        {
            _game = new GameView(AppCore.Engine.Game(), demo);
            var window = new Window { Title = "Keine Panik · Mail42", Content = _game };
            _gameWindow = window;
            _game.Closed += CloseGame;
            window.Closed += (_, _) =>
            {
                _game = null;
                _gameWindow = null;
            };
            try
            {
                window.AppWindow.SetIcon(System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "Mail42.ico"));
                // Etwas größer als das Spielfeld, mittig über dem Hauptfenster.
                var scale = Root.XamlRoot?.RasterizationScale ?? 1.0;
                var size = new SizeInt32((int)(1000 * scale), (int)(780 * scale));
                window.AppWindow.Resize(size);
                var main = AppWindow;
                window.AppWindow.Move(new PointInt32(
                    main.Position.X + Math.Max(0, (main.Size.Width - size.Width) / 2),
                    main.Position.Y + Math.Max(0, (main.Size.Height - size.Height) / 2)));
            }
            catch (Exception e)
            {
                Log.Write("Spiel-Fenster: " + e.Message);
            }
            window.Activate();
        }
        catch (Exception e)
        {
            // Das Spiel ist ein Spaß; die App läuft auch ohne.
            Log.Write("Spiel: " + e);
            CloseGame();
        }
    }

    private void CloseGame()
    {
        var window = _gameWindow;
        _game = null;
        _gameWindow = null;
        try
        {
            window?.Close();
        }
        catch (Exception e)
        {
            Log.Write("Spiel schließen: " + e.Message);
        }
    }

    // ---------- Seitenleiste ----------

    /// <summary>Die Abschnitte der Seitenleiste, wie der Kern sie zuletzt geliefert hat (für den Kontowechsel im Kopf).</summary>
    private IReadOnlyList<SidebarSection> _sections = Array.Empty<SidebarSection>();

    private Dictionary<long, string> _accountEmails = new();

    /// <summary>Anbieter je Konto, wie der Kern ihn erkennt: "google", "microsoft", "strato", "klug" oder leer.</summary>
    private Dictionary<long, string> _accountBrands = new();

    private string BrandOf(long accountId) => _accountBrands.TryGetValue(accountId, out var brand) ? brand : string.Empty;

    /// <summary>Der Posteingang eines Kontos: dorthin führt der Kontowechsel im Kopf.</summary>
    private static string? InboxKey(SidebarSection section) =>
        (section.items.FirstOrDefault(i => i.icon == SidebarIcon.Inbox) ?? section.items.FirstOrDefault())?.key;

    /// <summary>Zeigt im schwarzen Kopf, welches Konto gerade zu sehen ist.</summary>
    private void UpdateAccountSwitch()
    {
        try
        {
            var accounts = _sections.Where(s => s.accountId != 0).ToList();
            // Auf der Startseite und ohne Konto steht dort die Wortmarke, sonst das Konto (wie auf dem Mac).
            var show = accounts.Count > 0 && _currentKey is not ("home" or "welcome");
            AccountHost.Visibility = Ui.Visible(show);
            WordmarkHost.Visibility = Ui.Visible(!show);
            // Kai, 6. und 8.12.2026: Der Kalender-Knopf steht links neben dem Haus. Die Startseite hat die große
            // Kalenderkachel, dort und im Kalender selbst braucht es ihn nicht.
            CalendarButton.Visibility = Ui.Visible(_currentKey is not ("home" or "welcome" or "calendar"));
            UpdatePlaceButton();
            if (!show && _accountPanelOpen) SetAccountPanel(false);
            AccountSwitchLabel.Visibility = Ui.Visible(_accountPanelOpen);
            ShowCompany();
            var current = accounts.FirstOrDefault(s => s.items.Any(i => i.key == _currentKey));
            var title = current?.title ?? "Alle Konten";
            AccountSwitchLabel.Text = title.ToUpperInvariant();
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(AccountLogoButton, "Konto: " + title);
            AccountAllIcon.Visibility = Ui.Visible(current == null);
            AccountMarkHost.Child = current == null ? null : BrandMark.Make(BrandOf(current.accountId), current.logo, current.title, current.color, 20);
            TitleBarChangedSoon();
        }
        catch (Exception e)
        {
            Log.Write("Konto im Kopf: " + e.Message);
        }
    }

    // ---------- „Konto wählen“ ----------

    private bool _accountPanelOpen;
    private Storyboard? _accountPanelBoard;

    private void AccountLogo_Click(object sender, RoutedEventArgs e) => SetAccountPanel(!_accountPanelOpen);

    private void AccountPanelClose_Click(object sender, RoutedEventArgs e) => SetAccountPanel(false);

    private void AccountPanelShade_Tapped(object sender, TappedRoutedEventArgs e) => SetAccountPanel(false);

    /// <summary>
    /// „Konto wählen“ fährt unter dem Kopf herunter oder wieder hinauf. Solange es offen ist, steht der Name des
    /// Kontos neben seinem Zeichen im Kopf.
    /// </summary>
    private void SetAccountPanel(bool open)
    {
        if (open == _accountPanelOpen) return;
        _accountPanelOpen = open;
        void Hide()
        {
            if (_accountPanelOpen) return;
            AccountPanelHost.IsOpen = false;
            AccountCards.Children.Clear();
        }
        try
        {
            _accountPanelBoard?.Stop();
            _accountPanelBoard = null;
            if (open)
            {
                BuildAccountCards();
                SizeAccountPanel();
                AccountPanelHost.IsOpen = true;
            }
            AccountSwitchLabel.Visibility = Ui.Visible(open);
            if (open) Ui.FadeIn(AccountSwitchLabel, 260);
            WriteAccountPanelState();
            TitleBarChangedSoon();
            if (!Ui.AnimationsEnabled)
            {
                AccountPanelMove.Y = 0;
                AccountPanelShade.Opacity = 1;
                Hide();
                return;
            }
            const double hidden = -230;
            var board = new Storyboard();
            var slide = new DoubleAnimation
            {
                From = open ? hidden : 0,
                To = open ? 0 : hidden,
                Duration = TimeSpan.FromMilliseconds(open ? 280 : 200),
                EasingFunction = new CubicEase { EasingMode = open ? EasingMode.EaseOut : EasingMode.EaseIn },
            };
            Storyboard.SetTarget(slide, AccountPanelMove);
            Storyboard.SetTargetProperty(slide, "Y");
            board.Children.Add(slide);
            var fade = new DoubleAnimation { From = open ? 0 : 1, To = open ? 1 : 0, Duration = slide.Duration };
            Storyboard.SetTarget(fade, AccountPanelShade);
            Storyboard.SetTargetProperty(fade, "Opacity");
            board.Children.Add(fade);
            if (!open) board.Completed += (_, _) => Hide();
            _accountPanelBoard = board;
            board.Begin();
        }
        catch (Exception e)
        {
            Log.Write("Konto wählen: " + e);
            AccountPanelHost.IsOpen = open;
            Hide();
        }
    }

    /// <summary>
    /// Schreibt auf, wo die Karten von „Konto wählen“ auf dem Bildschirm liegen (nur mit --test-hooks), wie die
    /// Startseite es für ihre Kacheln tut. Die Klicktests klicken dann mit der echten Maus genau dorthin.
    /// Zeile: Kennung;links;oben;rechts;unten;Name. Ist es zu, bleibt die Datei leer.
    /// </summary>
    private async void WriteAccountPanelState()
    {
        if (!LaunchOptions.Current.TestHooks) return;
        try
        {
            await Task.Delay(_accountPanelOpen ? 450 : 300); // erst wenn es ganz herunter- oder hinaufgefahren ist
            var lines = new List<string>();
            if (_accountPanelOpen && AccountPanelHost.IsOpen && Root.XamlRoot != null)
            {
                var window = WinRT.Interop.WindowNative.GetWindowHandle(this);
                var scale = Root.XamlRoot.RasterizationScale;
                void Add(string name, FrameworkElement element, string label)
                {
                    if (element.ActualWidth <= 0) return;
                    var box = element.TransformToVisual(null).TransformBounds(new Windows.Foundation.Rect(0, 0, element.ActualWidth, element.ActualHeight));
                    var a = new PointInt32((int)Math.Round(box.Left * scale), (int)Math.Round(box.Top * scale));
                    var b = new PointInt32((int)Math.Round(box.Right * scale), (int)Math.Round(box.Bottom * scale));
                    ClientToScreen(window, ref a);
                    ClientToScreen(window, ref b);
                    lines.Add($"{name};{a.X};{a.Y};{b.X};{b.Y};{label}");
                }
                Add("AccountPanelClose", AccountPanelClose, "Schließen");
                foreach (var card in AccountCards.Children.OfType<Button>())
                {
                    Add(Microsoft.UI.Xaml.Automation.AutomationProperties.GetAutomationId(card), card, Microsoft.UI.Xaml.Automation.AutomationProperties.GetName(card));
                }
            }
            File.WriteAllText(System.IO.Path.Combine(AppCore.DataDir, "account-panel.txt"), string.Join("\n", lines));
        }
        catch (Exception e)
        {
            Log.Write("Konto wählen, Testpositionen: " + e.Message);
        }
    }

    /// <summary>„Konto wählen“ deckt genau den Bereich unter dem Kopf ab.</summary>
    private void SizeAccountPanel()
    {
        var width = Math.Max(0, Root.ActualWidth);
        var height = Math.Max(0, Root.ActualHeight - AppTitleBar.ActualHeight);
        AccountPanelRoot.Width = width;
        AccountPanelRoot.Height = height;
        AccountPanelClip.Rect = new Windows.Foundation.Rect(0, 0, width, height);
    }

    private void BuildAccountCards()
    {
        AccountCards.Children.Clear();
        var accounts = _sections.Where(s => s.accountId != 0).ToList();
        var current = accounts.FirstOrDefault(s => s.items.Any(i => i.key == _currentKey));
        uint Unread(SidebarSection section) => (section.items.FirstOrDefault(i => i.icon == SidebarIcon.Inbox) ?? section.items.FirstOrDefault())?.unread ?? 0;

        if (accounts.Count > 1)
        {
            var total = (uint)accounts.Sum(a => (long)Unread(a));
            var icon = new FontIcon { Glyph = "\uE715", FontSize = 20, Foreground = Ui.Brush("#C7C7CC") };
            AccountCards.Children.Add(AccountCard("AccountPick_all", "Alle Konten", $"{accounts.Count} Konten in einem Eingang", icon, "#8E8E93", total,
                current == null, () => Navigate("all-inboxes")));
        }
        foreach (var section in accounts)
        {
            var key = InboxKey(section);
            if (key == null) continue;
            var brand = BrandOf(section.accountId);
            _accountEmails.TryGetValue(section.accountId, out var email);
            AccountCards.Children.Add(AccountCard("AccountPick_" + section.accountId, section.title, email ?? string.Empty,
                BrandMark.Make(brand, section.logo, section.title, section.color, 24), BrandMark.Color(brand, section.color), Unread(section),
                ReferenceEquals(section, current) || (accounts.Count == 1 && current == null), () => Navigate(key)));
        }
        var plus = new FontIcon { Glyph = "\uE710", FontSize = 18, Foreground = Ui.Brush("#8E8E93") };
        AccountCards.Children.Add(AccountCard("AccountPanelAdd", "Konto hinzufügen", "Google, Microsoft, eigener Server", plus, "#8E8E93", 0, false,
            () => _ = AddAccountAsync()));
    }

    /// <summary>Eine Kontokarte: oben das Zeichen und die Zahl ungelesener Mails, unten Name und Adresse.</summary>
    private Button AccountCard(string id, string title, string detail, FrameworkElement mark, string color, uint unread, bool selected, Action pick)
    {
        var content = new Grid { Width = 230, Height = 118, CornerRadius = new CornerRadius(17) };
        if (selected)
        {
            // Die gewählte Karte leuchtet oben links in der Farbe ihres Anbieters.
            var glow = Ui.ParseColor(color);
            var brush = new RadialGradientBrush { Center = new Windows.Foundation.Point(0.5, 0.5), RadiusX = 0.5, RadiusY = 0.5, GradientOrigin = new Windows.Foundation.Point(0.5, 0.5) };
            brush.GradientStops.Add(new GradientStop { Color = Windows.UI.Color.FromArgb(120, glow.R, glow.G, glow.B), Offset = 0 });
            brush.GradientStops.Add(new GradientStop { Color = Windows.UI.Color.FromArgb(0, glow.R, glow.G, glow.B), Offset = 1 });
            content.Children.Add(new Ellipse
            {
                Width = 240,
                Height = 240,
                Fill = brush,
                HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(-110, -130, 0, 0),
                IsHitTestVisible = false,
            });
        }
        var inner = new Grid { Padding = new Thickness(16, 14, 16, 14) };
        mark.HorizontalAlignment = HorizontalAlignment.Left;
        mark.VerticalAlignment = VerticalAlignment.Top;
        inner.Children.Add(mark);
        if (unread > 0)
        {
            inner.Children.Add(new TextBlock
            {
                Text = unread == 1 ? "1 ungelesen" : $"{unread} ungelesen",
                FontSize = 12,
                Foreground = Ui.Brush("#C7C7CC"),
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(0, 3, 0, 0),
            });
        }
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom, Spacing = 2 };
        text.Children.Add(new TextBlock { Text = title, FontSize = 15, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(Colors.White), TextTrimming = TextTrimming.CharacterEllipsis });
        text.Children.Add(new TextBlock { Text = detail, FontSize = 12, Foreground = Ui.Brush("#8E8E93"), TextTrimming = TextTrimming.CharacterEllipsis });
        inner.Children.Add(text);
        content.Children.Add(inner);

        var fill = Ui.Brush("#0E0E10");
        var over = Ui.Brush("#17171A");
        var edge = selected ? Ui.Brush(color) : new SolidColorBrush(Windows.UI.Color.FromArgb(36, 255, 255, 255));
        var button = new Button
        {
            Content = content,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(18),
            Background = fill,
            BorderBrush = edge,
            BorderThickness = new Thickness(selected ? 1.5 : 1),
        };
        button.Resources["ButtonBackground"] = fill;
        button.Resources["ButtonBackgroundPointerOver"] = over;
        button.Resources["ButtonBackgroundPressed"] = over;
        button.Resources["ButtonBorderBrush"] = edge;
        button.Resources["ButtonBorderBrushPointerOver"] = edge;
        button.Resources["ButtonBorderBrushPressed"] = edge;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(button, id);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, selected ? title + ", gewählt" : title);
        button.Click += (_, _) =>
        {
            SetAccountPanel(false);
            pick();
        };
        return button;
    }

    private void Overview_Click(object sender, RoutedEventArgs e) => Navigate("home");

    /// <summary>
    /// Name der Firma neben dem Schriftzug im Kopf: Standard aus. Ein Klick auf den Schriftzug blendet ihn ein oder
    /// aus. Gemeinsamer Wert im Kern unter „header_name“, wie auf dem Mac und unter Android.
    /// </summary>
    private bool _headerName;

    private void HeaderName_Click(object sender, RoutedEventArgs e)
    {
        _headerName = !_headerName;
        var value = _headerName ? "1" : "0";
        _ = AppCore.Run(x => x.SetUiState("header_name", value));
        UpdateAccountSwitch();
        TitleBarChangedSoon();
    }

    /// <summary>Der Firmenname steht nur neben dem Schriftzug, und nur wenn der Name eingeblendet ist.</summary>
    private void ShowCompany()
    {
        var company = ThemeService.Settings.companyName.Trim();
        var show = _headerName && company.Length > 0 && WordmarkHost.Visibility == Visibility.Visible;
        CompanyLabel.Visibility = CompanyDivider.Visibility = Ui.Visible(show);
        ToolTipService.SetToolTip(WordmarkHost, company.Length == 0 ? null : _headerName ? "Firmennamen ausblenden" : "Firmennamen einblenden");
    }

    /// <summary>Nach dem nächsten Layout neu melden, welche Stellen der Titelleiste bedienbar sind.</summary>
    private void TitleBarChangedSoon() =>
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, UpdateTitleBarLayout);

    // ---------- Panik-Modus oder seriöser Modus ----------

    /// <summary>Schaltet zwischen Panik-Modus und seriösem Modus um (der Schalter steht in den Einstellungen).</summary>
    public void SetPlayful(bool on, bool quiet = false)
    {
        if (Ui.Playful == on) return;
        Ui.Playful = on;
        var value = on ? "1" : "0";
        _ = AppCore.Run(x => x.SetUiState("fun_mode", value));
        if (!on) CloseGame();
        ShowIdleStatus();
        if (!quiet) ShowToast(on ? "Panik-Modus: alles Verspielte ist an" : "Performance-Modus: schlicht und schnell", 2500);
    }

    /// <summary>Öffnet „Konto bearbeiten“ und frischt danach Seitenleiste und Kopf auf.</summary>
    public async Task<bool> EditAccountAsync(long accountId)
    {
        try
        {
            var account = (await AppCore.Run(en => en.Accounts())).FirstOrDefault(a => a.id == accountId);
            if (account == null) return false;
            if (!await AccountEditDialog.ShowAsync(Root.XamlRoot, Root.ActualTheme, account)) return false;
            await RefreshSidebarAsync();
            ShowMessage("Gespeichert");
            return true;
        }
        catch (Exception ex)
        {
            Log.Write("Konto bearbeiten: " + ex);
            ShowMessage(ex.Message);
            return false;
        }
    }

    /// <summary>
    /// Kai 30.12.2026 (wie Android): „Geplant“ (Später senden) ist ein eigener Eintrag, „Postausgang“ nur noch, was beim
    /// Senden gescheitert ist. Der Kern liefert beides als einen Eintrag „outbox“.
    /// </summary>
    private static async Task SplitOutboxAsync(List<SidebarSection> sections)
    {
        foreach (var section in sections)
        {
            var at = section.items.FindIndex(i => i.key == "outbox");
            if (at < 0) continue;
            var item = section.items[at];
            section.items.RemoveAt(at);
            List<OutboxEntry> all;
            try
            {
                all = (await AppCore.Run(e => e.Outbox())).Where(o => !o.undo).ToList();
            }
            catch (Exception ex)
            {
                Log.Write("Postausgang zählen: " + ex.Message);
                return;
            }
            var planned = (uint)all.Count(OutboxView.IsPlanned);
            var failed = (uint)all.Count - planned;
            if (planned > 0) section.items.Insert(at, item with { key = "planned", title = "Geplant", unread = planned });
            if (failed > 0) section.items.Insert(at, item with { key = "outbox", title = "Postausgang", unread = failed });
            return;
        }
    }

    public async Task RefreshSidebarAsync()
    {
        var sections = await AppCore.Run(e => e.Sidebar());
        await SplitOutboxAsync(sections);
        _sections = sections;
        try
        {
            _favorites = await AppCore.Run(e => e.SidebarFavorites());
            _places = await AppCore.Run(e => e.SidebarPlaces());
        }
        catch (Exception e)
        {
            Log.Write("Favoriten der Leiste: " + e.Message);
        }
        try
        {
            var accounts = await AppCore.Run(e => e.Accounts());
            _accountEmails = accounts.ToDictionary(a => a.id, a => a.email);
            _accountBrands = await AppCore.Run(e => accounts.ToDictionary(a => a.id, a => e.AccountBrand(a.id)));
        }
        catch (Exception e)
        {
            Log.Write("Konten für den Kopf: " + e.Message);
        }
        _suppressSelection = true;
        _buildingSidebar = true;
        Nav.MenuItems.Clear();
        _navItems.Clear();
        var groups = new Dictionary<string, NavigationViewItem>();
        SidebarItem? calendar = null;
        // Oben steht nur „Start“, „Alle Eingänge“ und was man sich als Favorit geholt hat (Kai, 7.12.2026).
        // Alles andere Allgemeine liegt zugeklappt unter „Mehr“, nach den Konten.
        var general = sections.FirstOrDefault(x => x.accountId == 0 && string.IsNullOrEmpty(x.title));
        var later = MoreItems(general).ToList();
        foreach (var section in sections)
        {
            // Für mehr Ruhe: Von jedem Konto steht nur der Posteingang offen da, die übrigen Ordner liegen
            // aufklappbar unter „Weitere Ordner“. Auch die Kategorien sind ein aufklappbarer Eintrag.
            NavigationViewItem? group = null;
            if (section.accountId != 0)
            {
                group = MakeGroup("more:" + section.accountId, "Weitere Ordner", "\uE8B7");
                Nav.MenuItems.Add(MakeAccountHeader(section, group));
            }
            else if (!string.IsNullOrEmpty(section.title))
            {
                group = MakeGroup("more:" + section.title.ToLowerInvariant(), section.title, "\uE8EC");
                group.Margin = new Thickness(0, 10, 0, 0);
            }
            foreach (var item in section.items)
            {
                if (item.key == "calendar")
                {
                    // Der Kalender steht unter den Postfächern, mit den anstehenden Terminen darunter.
                    calendar = item;
                    continue;
                }
                if (ReferenceEquals(section, general) && later.Contains(item)) continue;
                if (ReferenceEquals(section, general) && _favorites.Any(f => f.key == item.key)) continue;
                var nav = MakeItem(item, section.color);
                _navItems[item.key] = nav;
                // Unterordner hängen aufklappbar unter ihrem Elterneintrag (der Kern liefert Eltern zuerst).
                if (!string.IsNullOrEmpty(item.parentKey) && _navItems.TryGetValue(item.parentKey, out var parent))
                {
                    parent.MenuItems.Add(nav);
                }
                else if (group != null && !(section.accountId != 0 && item.icon == SidebarIcon.Inbox))
                {
                    group.MenuItems.Add(nav);
                }
                else
                {
                    Nav.MenuItems.Add(nav);
                }
            }
            if (group is { Tag: string groupKey } && group.MenuItems.Count > 0)
            {
                Nav.MenuItems.Add(group);
                groups[groupKey] = group;
            }
            if (ReferenceEquals(section, general))
            {
                foreach (var favorite in _favorites)
                {
                    var star = MakeItem(favorite, string.Empty);
                    // Ein Ordner als Favorit steht noch einmal bei seinem Konto: Dort behält er die übliche Kennung.
                    if (favorite.key.StartsWith("folder:", StringComparison.Ordinal))
                    {
                        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(star, "Fav_" + favorite.key);
                    }
                    else
                    {
                        _navItems[favorite.key] = star;
                    }
                    Nav.MenuItems.Add(star);
                }
            }
        }
        if (later.Count > 0)
        {
            var more = MakeGroup("more:mehr", "Mehr", "\uE712");
            more.Margin = new Thickness(0, 10, 0, 0);
            foreach (var item in later)
            {
                var nav = MakeItem(item, string.Empty);
                _navItems[item.key] = nav;
                more.MenuItems.Add(nav);
            }
            Nav.MenuItems.Add(more);
            groups["more:mehr"] = more;
        }
        if (calendar != null)
        {
            var nav = MakeItem(calendar, string.Empty);
            nav.Margin = new Thickness(0, 10, 0, 0);
            _navItems[calendar.key] = nav;
            Nav.MenuItems.Add(nav);
        }
        foreach (var (key, nav) in _navItems.Concat(groups))
        {
            // Eingeklappt bleibt alles zu: Eingerückte Unterordner wären in der schmalen Leiste nur halb zu sehen.
            if (nav.MenuItems.Count > 0) nav.IsExpanded = !_sidebarCollapsed && _expanded.Contains(key);
        }
        _expanded.IntersectWith(_navItems.Keys.Concat(groups.Keys));
        _buildingSidebar = false;
        SelectKey(_currentKey);
        _suppressSelection = false;
        UpdateAccountSwitch();
        await RefreshAgendaAsync();
    }

    // ---------- Kalender-Knopf und Orte-Menü im Kopf ----------

    private int _agendaVersion;

    /// <summary>
    /// Der Kalender-Knopf neben dem Haus leuchtet orange, wenn heute noch ein Termin ansteht; der Tooltip nennt ihn.
    /// Wird nach jedem Abgleich und nach Änderungen neu geholt.
    /// </summary>
    public async Task RefreshAgendaAsync()
    {
        var version = ++_agendaVersion;
        try
        {
            var days = await AppCore.Run(x => x.CalendarAgenda(3));
            if (version != _agendaVersion) return;
            var first = days.FirstOrDefault(d => d.events.Count > 0);
            var next = first?.events.FirstOrDefault();
            var today = first?.title == "Heute";
            CalendarButtonIcon.Foreground = today ? Ui.Brush("#FF9A3C") : (Brush)Application.Current.Resources["M42TextSecondary"];
            var tip = next == null ? "Kalender" : $"Kalender · {first!.title} {(next.allDay ? "ganztägig" : next.timeLabel.Split('–')[0].Trim())} {next.title}";
            ToolTipService.SetToolTip(CalendarButton, tip);
        }
        catch (Exception e)
        {
            Log.Write("Kalender-Knopf: " + e.Message);
        }
    }

    private void CalendarButton_Click(object sender, RoutedEventArgs e) => Navigate("calendar");

    /// <summary>Wie der Ort heißt, der gerade offen ist (für den Knopf im Kopf).</summary>
    private string PlaceTitle()
    {
        foreach (var section in _sections)
        {
            var item = section.items.FirstOrDefault(i => i.key == _currentKey);
            if (item == null) continue;
            if (item.key == "all-inboxes") return "Alle Eingänge";
            return section.accountId != 0 && item.icon == SidebarIcon.Inbox ? section.title : item.title;
        }
        if (_favorites.FirstOrDefault(f => f.key == _currentKey) is { } favorite) return favorite.title;
        return _currentKey switch
        {
            "settings" => "Einstellungen",
            "calendar" => "Kalender",
            "search" => "Suche",
            _ => "Mails",
        };
    }

    private void UpdatePlaceButton()
    {
        var mails = _currentKey is not ("home" or "welcome");
        PlaceButton.Visibility = Ui.Visible(_sidebarCollapsed && mails);
        NewMailTop.Visibility = Ui.Visible(_sidebarCollapsed && mails);
        PlaceLabel.Text = PlaceTitle().ToUpperInvariant();
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(PlaceButton, "Ort: " + PlaceTitle());
        TitleBarChangedSoon();
    }

    private void Place_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            BuildPlaceMenu().ShowAt(PlaceButton);
        }
        catch (Exception x)
        {
            Log.Write("Orte-Menü: " + x);
        }
    }

    /// <summary>
    /// Das Orte-Menü der Ansicht ohne Ordnerleiste: „Alle Eingänge“, die Favoriten, je Konto ein Untermenü mit
    /// seinen Ordnern, „Mehr“, Kalender und Einstellungen. Unterordner stehen nie offen da (Kai, 6.12.2026).
    /// </summary>
    private MenuFlyout BuildPlaceMenu()
    {
        var menu = new MenuFlyout { Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedLeft };
        MenuFlyoutItem Entry(string key, string title, string glyph, uint unread = 0, int depth = 0)
        {
            var text = new string('\u2003', depth) + title + (unread > 0 ? $"   {unread}" : string.Empty);
            var item = new MenuFlyoutItem { Text = text };
            if (glyph.Length > 0) item.Icon = new FontIcon { Glyph = glyph };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(item, "Place_" + key);
            item.Click += (_, _) => Navigate(key);
            return item;
        }
        var general = _sections.FirstOrDefault(s => s.accountId == 0 && string.IsNullOrEmpty(s.title));
        var inbox = general?.items.FirstOrDefault(i => i.key == "all-inboxes");
        menu.Items.Add(Entry("all-inboxes", "Alle Eingänge", "\uE715", inbox?.unread ?? 0));
        foreach (var favorite in _favorites)
        {
            menu.Items.Add(Entry(favorite.key, favorite.title, "\uE734", favorite.unread));
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        foreach (var section in _sections.Where(s => s.accountId != 0))
        {
            var account = new MenuFlyoutSubItem { Text = section.title, Icon = new FontIcon { Glyph = "\uE77B" } };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(account, "PlaceAccount_" + section.accountId);
            foreach (var item in section.items)
            {
                account.Items.Add(Entry(item.key, item.title, item.depth == 0 ? Ui.Glyph(item.icon) : string.Empty, item.unread, (int)item.depth));
            }
            account.Items.Add(new MenuFlyoutSeparator());
            var edit = new MenuFlyoutItem { Text = "Konto bearbeiten …", Icon = new FontIcon { Glyph = "\uE70F" } };
            var accountId = section.accountId;
            edit.Click += async (_, _) => await EditAccountAsync(accountId);
            account.Items.Add(edit);
            menu.Items.Add(account);
        }
        var more = new MenuFlyoutSubItem { Text = "Mehr", Icon = new FontIcon { Glyph = "\uE712" } };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(more, "PlaceMore");
        foreach (var item in MoreItems(general))
        {
            more.Items.Add(Entry(item.key, item.title, Ui.Glyph(item.icon), item.unread));
        }
        foreach (var section in _sections.Where(s => s.accountId == 0 && !string.IsNullOrEmpty(s.title)))
        {
            var sub = new MenuFlyoutSubItem { Text = section.title, Icon = new FontIcon { Glyph = "\uE8EC" } };
            foreach (var item in section.items) sub.Items.Add(Entry(item.key, item.title, string.Empty, item.unread));
            if (sub.Items.Count > 0) more.Items.Add(sub);
        }
        var stars = new MenuFlyoutSubItem { Text = "Favoriten oben zeigen", Icon = new FontIcon { Glyph = "\uE734" } };
        foreach (var place in _places)
        {
            var toggle = new ToggleMenuFlyoutItem { Text = place.title, IsChecked = _favorites.Any(f => f.key == place.key) };
            var key = place.key;
            toggle.Click += (_, _) => _ = SetFavoriteAsync(key, toggle.IsChecked);
            stars.Items.Add(toggle);
        }
        if (stars.Items.Count > 0) more.Items.Add(stars);
        if (more.Items.Count > 0) menu.Items.Add(more);
        menu.Items.Add(new MenuFlyoutSeparator());
        menu.Items.Add(Entry("calendar", "Kalender", "\uE787"));
        menu.Items.Add(Entry("home", "Start", "\uE80F"));
        var settings = new MenuFlyoutItem { Text = "Einstellungen", Icon = new FontIcon { Glyph = "\uE713" } };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(settings, "Place_settings");
        settings.Click += (_, _) => OpenSettings();
        menu.Items.Add(settings);
        menu.Items.Add(new MenuFlyoutSeparator());
        var add = new MenuFlyoutItem { Text = "Konto hinzufügen", Icon = new FontIcon { Glyph = "\uE710" } };
        add.Click += AddAccount_Click;
        menu.Items.Add(add);
        var bar = new MenuFlyoutItem { Text = "Ordnerleiste zeigen", Icon = new FontIcon { Glyph = "\uE838" } };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(bar, "PlaceShowBar");
        bar.Click += (_, _) => SetSidebarCollapsed(false);
        menu.Items.Add(bar);
        return menu;
    }

    private List<SidebarItem> _favorites = new();
    private List<SidebarItem> _places = new();

    /// <summary>Was unter „Mehr“ liegt: alles Allgemeine außer Start, „Alle Eingänge“, Kalender und den Favoriten.</summary>
    private IEnumerable<SidebarItem> MoreItems(SidebarSection? general) =>
        (general?.items ?? new List<SidebarItem>()).Where(i => i.key is not ("home" or "all-inboxes" or "calendar") && !_favorites.Any(f => f.key == i.key));

    private static bool CanBeFavorite(string key) =>
        key.StartsWith("folder:", StringComparison.Ordinal) || key is "all-sent" or "all-drafts" or "flagged" or "smart:waiting";

    private async Task SetFavoriteAsync(string key, bool favorite)
    {
        try
        {
            await AppCore.Run(e => e.SetSidebarFavorite(key, favorite));
            await RefreshSidebarAsync();
        }
        catch (Exception e)
        {
            ShowMessage(e.Message);
        }
    }

    private void SetExpanded(NavigationViewItemBase? container, bool expanded)
    {
        if (_buildingSidebar || container is not NavigationViewItem { Tag: string key }) return;
        var changed = expanded ? _expanded.Add(key) : _expanded.Remove(key);
        if (!changed) return;
        var value = string.Join('|', _expanded);
        _ = AppCore.Run(e => e.SetUiState("expanded_folders", value));
    }

    /// <summary>Kopf eines Kontos in der Seitenleiste: Logo (oder Farbpunkt) und Name, z. B. „Google“ oder „Klug“.</summary>
    /// <summary>Aufklappbarer Eintrag, der selbst nichts öffnet, z. B. „Weitere Ordner“ oder „Kategorien“.</summary>
    private static NavigationViewItem MakeGroup(string key, string title, string glyph)
    {
        var group = new NavigationViewItem
        {
            Content = new TextBlock { Text = title, FontSize = 13, Opacity = 0.72, TextTrimming = TextTrimming.CharacterEllipsis },
            Icon = new FontIcon { Glyph = glyph, FontSize = 15, Opacity = 0.72 },
            Tag = key,
            SelectsOnInvoked = false,
        };
        ApplyBlackLook(group);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(group, title);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(group, "Group_" + key);
        ToolTipService.SetToolTip(group, title);
        return group;
    }

    private NavigationViewItem MakeAccountHeader(SidebarSection section, NavigationViewItem folders)
    {
        // Das Zeichen des Kontos (eigenes Logo, Anbieter oder Anfangsbuchstabe, nie mit Kreis), daneben der Name.
        var mark = BrandMark.Make(BrandOf(section.accountId), section.logo, section.title, section.color, 16);
        mark.VerticalAlignment = VerticalAlignment.Center;
        var name = new TextBlock
        {
            Text = section.title.ToUpperInvariant(),
            FontSize = 11.5,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            CharacterSpacing = 140,
            VerticalAlignment = VerticalAlignment.Center,
            TextTrimming = TextTrimming.CharacterEllipsis,
            Visibility = Ui.Visible(!_sidebarCollapsed),
        };
        var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12, Margin = new Thickness(_sidebarCollapsed ? 0 : 2, 0, 0, 0) };
        line.Children.Add(mark);
        line.Children.Add(name);
        // In der schmalen Leiste steht das Zeichen an der Stelle der Symbole, sonst würde es abgeschnitten.
        IconElement? icon = null;
        if (_sidebarCollapsed)
        {
            var brand = BrandOf(section.accountId);
            if (!string.IsNullOrEmpty(section.logo) && File.Exists(section.logo))
            {
                icon = new ImageIcon { Source = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(section.logo)) };
            }
            else
            {
                var letter = brand switch { "google" => "G", "microsoft" => "M", "strato" => "S", "klug" => "K", _ => section.title.Trim().Length > 0 ? section.title.Trim()[..1].ToUpperInvariant() : "?" };
                icon = new FontIcon { FontFamily = new FontFamily("Segoe UI"), Glyph = letter, FontSize = 16, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = Ui.Brush(BrandMark.Color(brand, section.color)) };
            }
            line.Visibility = Visibility.Collapsed;
        }
        var header = new NavigationViewItem
        {
            Content = line,
            Icon = icon,
            SelectsOnInvoked = false,
            IsTabStop = false,
            Margin = new Thickness(0, 10, 0, 0),
        };
        ApplyBlackLook(header);
        // Klick oder Rechtsklick auf das Konto: „Konto bearbeiten“ (Name in Mail42, Icon, Server).
        var look = new MenuFlyoutItem { Text = "Konto bearbeiten …", Icon = new FontIcon { Glyph = "\uE70F" } };
        look.Click += async (_, _) => await EditAccountAsync(section.accountId);
        var all = new MenuFlyoutItem { Icon = new FontIcon { Glyph = "\uE8B7" } };
        all.Click += (_, _) => folders.IsExpanded = !folders.IsExpanded;
        var menu = new MenuFlyout();
        menu.Opening += (_, _) => all.Text = folders.IsExpanded ? "Nur den Posteingang zeigen" : "Alle Ordner zeigen";
        menu.Items.Add(all);
        menu.Items.Add(look);
        header.ContextFlyout = menu;
        header.Tapped += (_, _) => menu.ShowAt(header);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(header, "Account_" + section.accountId);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(header, section.title);
        return header;
    }

    /// <summary>
    /// In der eingeklappten Leiste stehen die Symbole für sich. Dort sind sie etwas größer und tragen
    /// eine ruhige Farbe, an der man sie ohne Beschriftung wiedererkennt.
    /// </summary>
    private string? CollapsedIconColor(SidebarIcon icon)
    {
        var c = ThemeService.For(ElementTheme.Dark).colors;
        return icon switch
        {
            SidebarIcon.Home => c.textPrimary,
            SidebarIcon.Inbox or SidebarIcon.Unread => "#3B82F6",
            SidebarIcon.Flagged => c.flag,
            SidebarIcon.Waiting => "#9B7FE6",
            SidebarIcon.Attachment => "#2FA9A0",
            SidebarIcon.Scheduled => "#E0719A",
            SidebarIcon.Calendar => "#E8833A",
            SidebarIcon.Contacts => "#22A06B",
            SidebarIcon.Sent => "#4C9BE8",
            SidebarIcon.Drafts => "#D49A3A",
            SidebarIcon.Trash => c.danger,
            _ => null,
        };
    }

    /// <summary>
    /// Ein zarter Schein in der Farbe des Symbols, für die Posteingänge in der eingeklappten Leiste.
    /// Der Schein folgt der Form des Symbols. Klappt das einmal nicht, bleibt das Symbol einfach ohne.
    /// </summary>
    /// <summary>
    /// Weicher Lichtfleck in der Farbe des Symbols. Er hängt an der ganzen Zeile, nicht am Symbol,
    /// sonst schneidet der enge Rahmen des Symbols ihn ab.
    /// </summary>
    private static void AddGlow(FontIcon icon, FrameworkElement host, Windows.UI.Color color)
    {
        void Place()
        {
            try
            {
                if (icon.ActualWidth <= 0 || host.ActualWidth <= 0 || host.ActualHeight <= 0) return;
                var center = icon.TransformToVisual(host).TransformPoint(new Windows.Foundation.Point(icon.ActualWidth / 2, icon.ActualHeight / 2));
                var size = (float)Math.Min(38, host.ActualHeight);
                var compositor = ElementCompositionPreview.GetElementVisual(host).Compositor;
                var brush = compositor.CreateRadialGradientBrush();
                brush.ColorStops.Add(compositor.CreateColorGradientStop(0f, Windows.UI.Color.FromArgb(95, color.R, color.G, color.B)));
                brush.ColorStops.Add(compositor.CreateColorGradientStop(0.55f, Windows.UI.Color.FromArgb(38, color.R, color.G, color.B)));
                brush.ColorStops.Add(compositor.CreateColorGradientStop(1f, Windows.UI.Color.FromArgb(0, color.R, color.G, color.B)));
                var sprite = compositor.CreateSpriteVisual();
                sprite.Size = new System.Numerics.Vector2(size, size);
                sprite.Offset = new System.Numerics.Vector3((float)center.X - size / 2, (float)center.Y - size / 2, 0);
                sprite.Brush = brush;
                ElementCompositionPreview.SetElementChildVisual(host, sprite);
            }
            catch (Exception e)
            {
                Log.Write("Schein am Symbol: " + e.Message);
            }
        }
        icon.Loaded += (_, _) => Place();
        icon.SizeChanged += (_, _) => Place();
        host.SizeChanged += (_, _) => Place();
    }

    private NavigationViewItem MakeItem(SidebarItem item, string accountColor)
    {
        var grid = new Grid { ColumnSpacing = 8 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(new TextBlock { Text = item.title, FontSize = 13, TextTrimming = TextTrimming.CharacterEllipsis });
        if (item.unread > 0)
        {
            var count = new TextBlock { Text = item.unread.ToString(), Opacity = 0.62, FontSize = 12, VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(count, 1);
            grid.Children.Add(count);
        }
        var icon = new FontIcon { Glyph = Ui.Glyph(item.icon), FontSize = 15 };
        Windows.UI.Color? glow = null;
        if (item.icon == SidebarIcon.Category)
        {
            // Kategorien zeigen einen kleinen farbigen Punkt statt eines Symbols.
            icon.Glyph = "\uECCC";
            if (!string.IsNullOrEmpty(item.color)) icon.Foreground = Ui.Brush(item.color);
        }
        else if (_sidebarCollapsed)
        {
            icon.FontSize = 18;
            var color = CollapsedIconColor(item.icon);
            // Der Posteingang eines Kontos trägt die Farbe seines Kontos.
            if (item.icon == SidebarIcon.Inbox && !string.IsNullOrEmpty(accountColor)) color = accountColor;
            if (color != null) icon.Foreground = Ui.Brush(color);
            if (color != null && item.icon == SidebarIcon.Inbox) glow = Ui.ParseColor(color);
        }
        var nav = new NavigationViewItem
        {
            Content = grid,
            Tag = item.key,
            Icon = icon,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        ApplyBlackLook(nav);
        if (glow is { } glowColor) AddGlow(icon, nav, glowColor);
        // Name und Kennung für Bildschirmleser und die automatischen Klicktests.
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(nav, item.unread > 0 ? $"{item.title}, {item.unread} ungelesen" : item.title);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(nav, "Nav_" + item.key);
        ToolTipService.SetToolTip(nav, item.title);
        if (CanBeFavorite(item.key))
        {
            // Rechtsklick: als Favorit nach oben holen oder wieder lösen.
            var isFavorite = _favorites.Any(f => f.key == item.key);
            var star = new MenuFlyoutItem { Text = isFavorite ? "Favorit lösen" : "Als Favorit nach oben", Icon = new FontIcon { Glyph = isFavorite ? "\uE8D9" : "\uE734" } };
            var favoriteKey = item.key;
            star.Click += (_, _) => _ = SetFavoriteAsync(favoriteKey, !isFavorite);
            var menu = new MenuFlyout();
            menu.Items.Add(star);
            nav.ContextFlyout = menu;
        }
        if (item.key.StartsWith("folder:", StringComparison.Ordinal))
        {
            // Mails aus der Liste lassen sich auf einen Ordner ziehen.
            nav.AllowDrop = true;
            nav.DragOver += Folder_DragOver;
            nav.Drop += Folder_Drop;
        }
        return nav;
    }

    private static void Folder_DragOver(object sender, DragEventArgs e)
    {
        if (MailView.DraggedIds is not { Count: > 0 } ids) return;
        e.AcceptedOperation = Windows.ApplicationModel.DataTransfer.DataPackageOperation.Move;
        e.DragUIOverride.Caption = ids.Count == 1 ? "Hierhin verschieben" : $"{ids.Count} Mails hierhin verschieben";
        e.Handled = true;
    }

    private static async void Folder_Drop(object sender, DragEventArgs e)
    {
        if (sender is not NavigationViewItem { Tag: string key } || MailView.DraggedIds is not { Count: > 0 } ids) return;
        e.Handled = true;
        var view = App.Window?._mailView;
        if (view != null) await view.MoveToFolderAsync(ids.ToList(), key);
    }

    private void SelectKey(string key)
    {
        if (_navItems.TryGetValue(key, out var match))
        {
            Nav.SelectedItem = match;
        }
    }

    private void Nav_SelectionChanged(NavigationView sender, NavigationViewSelectionChangedEventArgs args)
    {
        if (_suppressSelection) return;
        if (args.IsSettingsSelected)
        {
            ClearSearchBox();
            _currentKey = "settings";
            HideHome();
            Nav.Content = new SettingsView();
            Ui.FadeIn(Nav.Content as UIElement);
            UpdateAccountSwitch();
            return;
        }
        if (args.SelectedItem is NavigationViewItem { Tag: string key })
        {
            ClearSearchBox();
            Show(key, 0);
        }
    }

    // ---------- Aussehen ----------

    /// <summary>Die Startseite ist wie im Leitstand dunkel, wenn das so eingestellt ist. Alles andere folgt dem gewählten Modus.</summary>
    private void ApplyRootTheme()
    {
        var home = Home != null && ThemeService.Settings.homeDark;
        Root.RequestedTheme = home ? ElementTheme.Dark : ThemeService.RequestedTheme;
    }

    /// <summary>Firmenname in der Titelleiste (aus den Einstellungen) und das rote Glühen der Wortmarke.</summary>
    private void UpdateBranding()
    {
        var company = ThemeService.Settings.companyName.Trim();
        CompanyLabel.Text = company.ToUpperInvariant();
        ShowCompany();
        try
        {
            var colors = ThemeService.For(Root.ActualTheme).colors;
            var compositor = ElementCompositionPreview.GetElementVisual(Wordmark).Compositor;
            var shadow = compositor.CreateDropShadow();
            shadow.BlurRadius = 18;
            shadow.Offset = System.Numerics.Vector3.Zero;
            var glow = Ui.ParseColor(colors.brand);
            shadow.Color = Windows.UI.Color.FromArgb((byte)(Root.ActualTheme == ElementTheme.Dark ? 150 : 90), glow.R, glow.G, glow.B);
            shadow.Mask = Wordmark.GetAlphaMask();
            var visual = compositor.CreateSpriteVisual();
            visual.Size = new System.Numerics.Vector2((float)Math.Max(Wordmark.ActualWidth, 70), (float)Math.Max(Wordmark.ActualHeight, 18));
            visual.Shadow = shadow;
            ElementCompositionPreview.SetElementChildVisual(WordmarkGlow, visual);
        }
        catch (Exception ex)
        {
            Log.Write("Wortmarke: " + ex.Message);
        }
    }

    // ---------- Navigation ----------

    /// <summary>Zeigt ein Postfach (oder die Startseite) und wählt es in der Seitenleiste aus.</summary>
    public void Navigate(string key, long selectMessage = 0)
    {
        _suppressSelection = true;
        SelectKey(key);
        if (!_navItems.ContainsKey(key))
        {
            Nav.SelectedItem = null; // z. B. Kachel-Ansichten ohne eigenen Eintrag
        }
        _suppressSelection = false;
        if (key != "everything") ClearSearchBox();
        Show(key, selectMessage);
    }

    private void Show(string key, long selectMessage)
    {
        _currentKey = key;
        UpdateAccountSwitch();
        if (key == "home")
        {
            // Die Startseite steht für sich und deckt die Mailansicht ab. Kacheln und der Knopf
            // „Zu den Mails“ führen hinein, „Start“ in der Seitenleiste führt zurück.
            HomeHost.Visibility = Visibility.Visible;
            ShowSidebarButton(false); // die Startseite hat keine Seitenleiste
            ApplyRootTheme();
            Microsoft.UI.Xaml.Automation.Peers.FrameworkElementAutomationPeer.FromElement(HomeHost)?.InvalidatePeer();
            _ = HomeHost.OpenAsync();
            Ui.FadeIn(HomeHost);
            UpdateRemindersVisible();
            return;
        }
        HideHome();
        UpdateRemindersVisible();
        if (key is "outbox" or "planned")
        {
            // Geplante und wartende Mails: eine eigene Seite, keine Mailliste.
            Nav.Content = new OutboxView(planned: key == "planned");
            ApplyRootTheme();
            Ui.FadeIn(Nav.Content as UIElement);
            return;
        }
        if (key is "calendar" or "contacts")
        {
            // Kalender und Adressbuch sind eigene Seiten, keine Maillisten.
            Nav.Content = key == "calendar" ? new CalendarPage() : new ContactsPage();
            ApplyRootTheme();
            Ui.FadeIn(Nav.Content as UIElement);
            return;
        }
        if (key == "attachments")
        {
            // Die Übersicht aller Anhänge ist eine eigene Seite, keine Mailliste.
            Nav.Content = new AttachmentsView();
            ApplyRootTheme();
            Ui.FadeIn(Nav.Content as UIElement);
            return;
        }
        if (_mailView == null)
        {
            _mailView = new MailView();
            _mailView.ScopeChanged += RescopeSearch;
            _mailView.SetOfflineLine(_offlineLine);
        }
        if (Nav.Content != _mailView)
        {
            Nav.Content = _mailView;
            ApplyRootTheme();
            Ui.FadeIn(Nav.Content as UIElement);
        }
        var search = key == "everything" ? SearchBox.Text.Trim() : null;
        _ = _mailView.LoadAsync(key, selectMessage, search);
        UpdateSearchPlaceholder();
    }

    /// <summary>Lesebereich rechts oder unten (Schalter in den Einstellungen).</summary>
    public void ApplyReadingPane(bool bottom) => _mailView?.ApplyReadingPane(bottom);

    /// <summary>Die Startseite, solange sie gezeigt wird.</summary>
    private HomeView? Home => HomeHost.Visibility == Visibility.Visible ? HomeHost : null;

    private void HideHome()
    {
        if (HomeHost.Visibility == Visibility.Collapsed) return;
        HomeHost.Visibility = Visibility.Collapsed;
        ShowSidebarButton(true);
        ApplyRootTheme();
        UpdateRemindersVisible();
    }

    /// <summary>
    /// Der Knopf zum Einklappen der Seitenleiste erscheint nur dort, wo es eine Seitenleiste gibt.
    /// Er bleibt im Baum (Breite 0, gesperrt), damit Bildschirmleser und Klicktests ihn sicher wiederfinden.
    /// </summary>
    private void ShowSidebarButton(bool on)
    {
        SidebarButton.Width = on ? 32 : 0;
        SidebarButton.Opacity = on ? 1 : 0;
        SidebarButton.IsEnabled = on;
        // Die 42 rückt dadurch: Windows muss neu erfahren, wo die bedienbaren Stellen der Titelleiste liegen.
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, UpdateTitleBarLayout);
        SidebarButton.Margin = new Thickness(0, 0, on ? 0 : -12, 0); // ohne Lücke vor dem Logo
    }

    public void ShowWelcome()
    {
        _currentKey = "welcome";
        HideHome();
        _suppressSelection = true;
        Nav.SelectedItem = null;
        _suppressSelection = false;
        Nav.Content = new WelcomeView();
        UpdateRemindersVisible();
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
        Navigate(key ?? (_currentKey is "welcome" or "settings" or "everything" or "attachments" or "outbox" or "planned" or "calendar" or "contacts" ? "home" : _currentKey));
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

    // ---------- Suche (Titelleiste) ----------

    private void SearchBox_TextChanged(object sender, TextChangedEventArgs e)
    {
        if (_suppressSearch) return;
        _searchDelay.Stop();
        _searchDelay.Start();
    }

    private void SearchBox_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == Windows.System.VirtualKey.Escape && SearchBox.Text.Length > 0)
        {
            SearchBox.Text = string.Empty;
            e.Handled = true;
        }
    }

    private void FocusSearch_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        SearchBox.Focus(FocusState.Keyboard);
        SearchBox.SelectAll();
        args.Handled = true;
    }

    private void ClearSearchBox()
    {
        if (SearchBox.Text.Length == 0) return;
        _suppressSearch = true;
        SearchBox.Text = string.Empty;
        _suppressSearch = false;
    }

    /// <summary>Ein Ordner mit Mailliste (nicht Startseite, Einstellungen, Kalender …, nicht die Suchtreffer).</summary>
    private static bool IsMailPlace(string key) =>
        key is not ("welcome" or "home" or "settings" or "attachments" or "outbox" or "planned" or "calendar" or "contacts" or "everything");

    /// <summary>Was das Suchfeld oben durchsucht: mit „Hier“ nur den offenen Ordner, sonst alle Konten.</summary>
    public void UpdateSearchPlaceholder()
    {
        var here = _mailView != null && !_mailView.SearchEverywhere && IsMailPlace(_currentKey);
        SearchBox.PlaceholderText = here ? "In diesem Ordner suchen   (Strg+K)" : "Suchen in allen Konten   (Strg+K)";
    }

    private void SearchBox_GotFocus(object sender, RoutedEventArgs e)
    {
        if (_mailView != null && Nav.Content == _mailView && (IsMailPlace(_currentKey) || _currentKey == "everything")) _mailView.ShowSearchScope(true);
    }

    private async void SearchBox_LostFocus(object sender, RoutedEventArgs e)
    {
        // Kurz warten: ein Klick auf „Hier“ oder „Überall“ nimmt dem Feld den Fokus, die Wahl soll dabei stehen bleiben.
        await Task.Delay(250);
        if (SearchBox.FocusState != FocusState.Unfocused || SearchBox.Text.Trim().Length > 0) return;
        _mailView?.ShowSearchScope(false);
    }

    /// <summary>„Hier“ oder „Überall“ gewechselt: steht oben schon etwas, im neuen Bereich weitersuchen.</summary>
    private async void RescopeSearch()
    {
        if (_mailView == null) return;
        UpdateSearchPlaceholder();
        var query = SearchBox.Text.Trim();
        if (query.Length == 0)
        {
            SearchBox.Focus(FocusState.Programmatic);
            return;
        }
        if (_mailView.SearchEverywhere)
        {
            if (_currentKey != "everything")
            {
                await _mailView.SearchHereAsync(null);
                ApplySearch();
            }
            else
            {
                await _mailView.LoadAsync("everything", 0, query);
            }
            return;
        }
        if (_currentKey == "everything")
        {
            // Zurück in den Ordner von vorher, dort mit demselben Text weitersuchen.
            var key = _keyBeforeSearch;
            _suppressSelection = true;
            SelectKey(key);
            _suppressSelection = false;
            _currentKey = key;
            await _mailView.LoadAsync(key);
        }
        await _mailView.SearchHereAsync(query);
    }

    /// <summary>Sucht in allen Konten. Leeres Feld führt dorthin zurück, wo man vorher war.</summary>
    private void ApplySearch()
    {
        if (_currentKey == "welcome") return;
        var query = SearchBox.Text.Trim();
        // „Hier“: nur im offenen Ordner suchen, die Liste bleibt, wo sie ist.
        if (_mailView != null && !_mailView.SearchEverywhere && IsMailPlace(_currentKey) && Nav.Content == _mailView)
        {
            _ = _mailView.SearchHereAsync(query);
            return;
        }
        if (query.Length == 0)
        {
            if (_currentKey == "everything") Navigate(_keyBeforeSearch);
            return;
        }
        if (_currentKey != "everything")
        {
            _keyBeforeSearch = _currentKey is "settings" or "attachments" or "outbox" or "planned" or "calendar" or "contacts" ? "all-inboxes" : _currentKey;
        }
        _suppressSelection = true;
        Nav.SelectedItem = null;
        _suppressSelection = false;
        Show("everything", 0);
    }

    // ---------- KI und Hell/Dunkel (Titelleiste) ----------

    private async void Ai_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var settings = AppCore.Engine.Settings();
            AppCore.Engine.SaveSettings(settings with { aiEnabled = !settings.aiEnabled });
            ThemeService.ReloadSettings();
            UpdateAiButton();
            if (Home is { } home) await home.LoadAsync();
            else if (Nav.Content is SettingsView) Nav.Content = new SettingsView();
            else if (Nav.Content == _mailView && _mailView != null) await _mailView.RefreshAsync();
            _mailView?.RefreshSmart();
        }
        catch (Exception ex)
        {
            Log.Write("KI-Schalter: " + ex);
        }
    }

    /// <summary>
    /// „Mails in Ordner sortieren“: Der Kern schlägt für Mails im Posteingang einen Ordner vor.
    /// Verschoben wird erst nach der Bestätigung, und auch dann lässt es sich zurücknehmen.
    /// </summary>
    private async void AiSummary_Click(object sender, RoutedEventArgs e) => await AskAiAsync(false);

    private async void AiReply_Click(object sender, RoutedEventArgs e) => await AskAiAsync(true);

    /// <summary>Zusammenfassung oder Antwortvorschlag zur offenen Mail.</summary>
    public async Task AskAiAsync(bool reply)
    {
        try
        {
            var id = Nav.Content == _mailView && _mailView != null ? _mailView.OpenMailId : 0;
            if (id == 0)
            {
                ShowMessage("Öffne zuerst eine Mail, dann kann die KI sie lesen.");
                return;
            }
            var text = await AiDialog.ShowAsync(Root.XamlRoot, Root.ActualTheme, id, reply);
            if (text.Length == 0) return;
            var accounts = await AppCore.Run(e => e.Accounts());
            var draft = await AppCore.Run(e => e.ReplyDraft(id, false));
            var own = draft.body.TrimStart('\r', '\n');
            OpenCompose(draft with { body = own.Length > 0 ? text.TrimEnd() + "\n\n" + own : text.TrimEnd() }, accounts);
        }
        catch (Exception ex)
        {
            Log.Write("KI-Menü: " + ex);
            ShowMessage(ex.Message);
        }
    }

    private async void AiSort_Click(object sender, RoutedEventArgs e) => await ShowFolderSortAsync();

    private async void AiCleanup_Click(object sender, RoutedEventArgs e) => await ShowCleanupAsync();

    /// <summary>„Mails mit KI aufräumen“: Vorschläge je Gruppe, ausgeführt wird erst nach Bestätigung.</summary>
    public async Task ShowCleanupAsync(long from = 0, long to = 0)
    {
        try
        {
            var outcome = await CleanupDialog.ShowAsync(Root.XamlRoot, Root.ActualTheme, from, to);
            if (outcome == null) return;
            if (outcome.ids.Count > 0) ShowMoved(outcome);
            else SetUnreadCountsChanged();
            if (Home is { } home) await home.LoadAsync();
            else if (Nav.Content == _mailView && _mailView != null) await _mailView.RefreshAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Aufräumen: " + ex);
            ShowMessage(ex.Message);
        }
    }

    public async Task ShowFolderSortAsync()
    {
        try
        {
            var suggestions = await AppCore.Run(en => en.SuggestFolders());
            var boxes = new List<CheckBox>();
            var list = new StackPanel { Spacing = 2 };
            foreach (var s in suggestions)
            {
                var text = new StackPanel { Spacing = 1 };
                text.Children.Add(new TextBlock { Text = $"{s.sender}: {s.subject}", FontSize = 13.5, TextTrimming = TextTrimming.CharacterEllipsis });
                text.Children.Add(new TextBlock { Text = $"nach „{s.folderName}“ · {s.reason}", FontSize = 12, Opacity = 0.65, TextTrimming = TextTrimming.CharacterEllipsis });
                var box = new CheckBox { Content = text, IsChecked = true, Tag = s, HorizontalAlignment = HorizontalAlignment.Stretch };
                boxes.Add(box);
                list.Children.Add(box);
            }

            var content = new StackPanel { Spacing = 12, Width = 520 };
            content.Children.Add(new TextBlock
            {
                TextWrapping = TextWrapping.Wrap,
                Opacity = 0.8,
                Text = suggestions.Count == 0
                    ? "Im Posteingang liegt gerade nichts, das zu einem deiner Ordner passt. Mail42 lernt aus dem, was du selbst schon abgelegt hast."
                    : "Mail42 schlägt diese Ordner vor. Nimm den Haken weg, wo es nicht passt. Verschoben wird erst, wenn du bestätigst.",
            });
            if (suggestions.Count > 0) content.Children.Add(new ScrollViewer { Content = list, MaxHeight = 380 });

            var dialog = new ContentDialog
            {
                XamlRoot = Root.XamlRoot,
                RequestedTheme = Root.ActualTheme,
                Title = "Mails in Ordner sortieren",
                Content = content,
                CloseButtonText = suggestions.Count == 0 ? "Schließen" : "Abbrechen",
                DefaultButton = suggestions.Count == 0 ? ContentDialogButton.Close : ContentDialogButton.Primary,
            };
            if (suggestions.Count > 0) dialog.PrimaryButtonText = "Verschieben";
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

            var moves = boxes.Where(b => b.IsChecked == true && b.Tag is FolderSuggestion)
                .Select(b => (FolderSuggestion)b.Tag)
                .Select(s => new FolderMove(s.messageId, s.folderKey))
                .ToList();
            if (moves.Count == 0) return;
            var outcome = await AppCore.Run(en => en.ApplyMoves(moves));
            ShowMoved(outcome);
            if (Home is { } home) await home.LoadAsync();
            else if (Nav.Content == _mailView && _mailView != null) await _mailView.RefreshAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Ordner sortieren: " + ex);
            ShowMessage(ex.Message);
        }
    }

    private void Theme_Click(object sender, RoutedEventArgs e)
    {
        var settings = AppCore.Engine.Settings();
        AppCore.Engine.SaveSettings(settings with { themeMode = IsDark ? ThemeMode.Light : ThemeMode.Dark });
        ThemeService.ReloadSettings();
        ApplyRootTheme();
        if (Nav.Content is SettingsView) Nav.Content = new SettingsView();
    }

    private void UpdateAiButton()
    {
        var on = ThemeService.Settings.aiEnabled;
        // Der Knopf sitzt im schwarzen Kopf, also gelten die Farben der dunklen Ansicht.
        var colors = ThemeService.For(ElementTheme.Dark).colors;
        AiLabel.Text = on ? "KI" : "KI aus";
        AiButton.Background = on ? Ui.Brush(colors.aiBackground) : new SolidColorBrush(Colors.Transparent);
        var foreground = Ui.Brush(on ? colors.accent : colors.textSecondary);
        AiLabel.Foreground = foreground;
        AiIcon.Foreground = foreground;
        AiChevron.Foreground = foreground;
        AiToggleItem.IsChecked = on;
        ThemeIcon.Glyph = IsDark ? "" : "";
    }

    // ---------- Abgleich und „Deep Thought“ ----------

    public async Task SyncAsync()
    {
        if (_syncing) return;
        _syncing = true;
        _retryTimer.Stop();
        SetStatus(OrbitState.Busy, Ui.Playful ? "Deep Thought holt Mails ab …" : "Mails werden abgeholt …");
        _mailView?.SetBusy(true);
        try
        {
            var report = await AppCore.Run(e => e.SyncAll());
            NoteOffline(report.offline);
            _syncFailed = report.errors.Count > 0;
            if (_syncFailed)
            {
                SetStatus(OrbitState.Error, SyncFailedText, string.Join("\n", report.errors));
                _retryTimer.Start();
            }
            else
            {
                _lastSync = DateTime.Now;
            }
            if (report.newMessages > 0 || !_syncFailed)
            {
                await RefreshSidebarAsync();
                if (Home is { } home) await home.LoadAsync();
                else if (Nav.Content == _mailView && _mailView != null) await _mailView.RefreshAsync();
            }
            if (!_syncFailed) _ = NotifySuggestionAsync();
            _ = PrefetchThenIndexAsync();
            _ = FilingService.RunAsync();
            if (!_syncFailed && report.newMessages == 0) _ = NotifyNewMailsAsync(0);
            if (!_syncFailed)
            {
                if (report.newMessages > 0) await AnnounceNewMailsAsync(report.newMessages);
                else ShowIdleStatus(force: true);
            }
        }
        catch (Exception ex)
        {
            Log.Write("Abgleich: " + ex);
            _syncFailed = true;
            SetStatus(OrbitState.Error, SyncFailedText, ex.Message);
            _retryTimer.Start();
        }
        finally
        {
            _syncing = false;
            _mailView?.SetBusy(false);
        }
    }

    private bool _prefetching;

    /// <summary>
    /// Tempo (Kai 14.12.2026): nach dem Abgleich die Inhalte der letzten zwölf Monate in Hunderterschritten
    /// nachladen, bis der Kern 0 meldet; danach den Suchindex weiterbauen.
    /// </summary>
    private async Task PrefetchThenIndexAsync()
    {
        if (_prefetching) return;
        _prefetching = true;
        try
        {
            for (var round = 0; round < 500; round++)
            {
                var loaded = await AppCore.Run(e => e.PrefetchBodies(100));
                if (loaded == 0) break;
                await Task.Delay(100);
            }
        }
        catch (Exception ex)
        {
            Log.Write("Inhalte nachladen: " + ex.Message);
        }
        finally
        {
            _prefetching = false;
        }
        await BuildSearchIndexAsync();
    }

    private bool _indexing;

    /// <summary>
    /// Baut den Volltext-Index in kleinen Schritten im Hintergrund auf (neueste Mails zuerst), damit die Suche auch
    /// im Text älterer Mails findet. Nach jedem Abgleich reicht danach ein Schritt.
    /// </summary>
    public async Task BuildSearchIndexAsync()
    {
        if (_indexing) return;
        _indexing = true;
        try
        {
            while (true)
            {
                var state = await AppCore.Run(e => e.SearchIndexStep(150));
                Home?.ShowIndex(state);
                if (state.done) break;
                await Task.Delay(200);
            }
        }
        catch (Exception ex)
        {
            Log.Write("Suchindex: " + ex.Message);
        }
        finally
        {
            _indexing = false;
        }
    }

    /// <summary>
    /// Seit wann welches Konto nicht erreichbar ist (Kai 15.12.2026: keine aufpoppende Meldung). Jedes Konto zählt
    /// einzeln und nur, solange Windows Internet hat. Erst nach 15 Minuten am Stück steht eine leise graue Zeile über
    /// der Liste; sie verschwindet, sobald das Konto wieder antwortet oder das Netz zurückkommt.
    /// </summary>
    private readonly Dictionary<string, DateTime> _offlineSince = new();
    private string _offlineLine = "";

    /// <summary>Zum Testen: tut so, als wären die Konten seit 20 Minuten nicht erreichbar.</summary>
    internal void NoteOffline(IEnumerable<string> offline, bool longAgo = false)
    {
        var now = DateTime.Now;
        var down = offline.Select(o => { var i = o.IndexOf(": ", StringComparison.Ordinal); return (i > 0 ? o[..i] : o).Trim(); })
            .Where(n => n.Length > 0).ToHashSet();
        foreach (var gone in _offlineSince.Keys.Where(k => !down.Contains(k)).ToList()) _offlineSince.Remove(gone);
        if (NetworkUp() || longAgo)
            foreach (var name in down) _offlineSince.TryAdd(name, longAgo ? now.AddMinutes(-20) : now);
        _offlineLine = string.Join(" · ", _offlineSince.Where(p => now - p.Value > TimeSpan.FromMinutes(15)).OrderBy(p => p.Value)
            .Select(p => $"{p.Key}: Server nicht erreichbar seit {p.Value:HH:mm}"));
        _mailView?.SetOfflineLine(_offlineLine);
    }

    private static bool NetworkUp()
    {
        try
        {
            return Windows.Networking.Connectivity.NetworkInformation.GetInternetConnectionProfile()?.GetNetworkConnectivityLevel()
                == Windows.Networking.Connectivity.NetworkConnectivityLevel.InternetAccess;
        }
        catch
        {
            return false;
        }
    }

    private static string SyncFailedText =>
        Ui.Playful ? "Deep Thought kommt nicht durch. Neuer Versuch in 30 s." : "Keine Verbindung. Neuer Versuch in 30 s.";

    private void SetStatus(OrbitState state, string text, string? detail = null)
    {
        Orbit.State = state;
        StatusText.Text = text;
        ToolTipService.SetToolTip(StatusText, string.IsNullOrEmpty(detail) ? null : detail);
    }

    /// <summary>Ruhezustand: „Alles aktuell · vor 3 Min.“</summary>
    private void ShowIdleStatus(bool force = false)
    {
        if (_syncing || _syncFailed) return;
        if (!force && DateTime.Now < _statusHoldUntil) return;
        if (_lastSync is not { } last)
        {
            SetStatus(OrbitState.Idle, "Mail42");
            return;
        }
        var minutes = (int)(DateTime.Now - last).TotalMinutes;
        SetStatus(OrbitState.Idle, minutes < 1 ? "Alles aktuell · gerade eben" : $"Alles aktuell · vor {minutes} Min.");
    }

    /// <summary>Die Zahl neuer Mails „rechnet“ kurz, dann steht sie fest. Dazu eine kleine Meldung unten rechts.</summary>
    /// <summary>
    /// Windows-Benachrichtigung für neue Mails, nur wenn Mail42 gerade nicht im Vordergrund ist.
    /// Bei einer neuen Mail stehen Absender und Betreff drin, bei mehreren die Absender.
    /// </summary>
    private async Task NotifyNewMailsAsync(uint count)
    {
        try
        {
            // Der Kern merkt sich, bis wohin gemeldet wurde, und lässt Newsletter und „noreply“ weg (nur Wichtiges).
            // Er wird immer gefragt, damit der Merker auch dann weiterläuft, wenn Mail42 gerade vorn ist.
            var fresh = await AppCore.Run(e => e.MailsToNotify());
            if (_active || !ThemeService.Settings.notifications) return;
            if (fresh.Count == 0 || fresh.Count > 25) return;
            if (fresh.Count == 1) Notifier.Show(fresh[0].sender, fresh[0].subject);
            else Notifier.Show($"{fresh.Count} neue Mails", string.Join(", ", fresh.Select(r => r.sender).Distinct().Take(4)));
        }
        catch (Exception ex)
        {
            Log.Write("Neue Mails melden: " + ex.Message);
        }
    }

    // ---------- Push, Netzwechsel, Briefing ----------

    private bool _pushRunning;
    private bool _wasOnline = true;

    /// <summary>
    /// Push statt Abholen: Der Kern wartet per IMAP IDLE auf neue Mails und meldet sich sofort. Der Abgleich alle drei
    /// Minuten bleibt als Netz darunter. Dazu: Kommt das Netz zurück, geht der Postausgang sofort raus.
    /// </summary>
    private void StartPush()
    {
        if (_pushRunning || LaunchOptions.Current.Demo) return;
        _pushRunning = true;
        Task.Run(async () =>
        {
            while (_pushRunning)
            {
                var hit = false;
                try
                {
                    hit = AppCore.Engine.WaitForMail(240);
                }
                catch (Exception ex)
                {
                    Log.Write("Push: " + ex.Message);
                }
                if (!_pushRunning) break;
                if (hit) DispatcherQueue.TryEnqueue(() => _ = SyncAsync());
                // Ohne Konto oder nach einem Treffer kurz Luft holen, damit nichts im Kreis läuft.
                await Task.Delay(hit ? 3000 : 20000);
            }
        });
        try
        {
            Windows.Networking.Connectivity.NetworkInformation.NetworkStatusChanged += OnNetworkChanged;
        }
        catch (Exception ex)
        {
            Log.Write("Netzwechsel: " + ex.Message);
        }
        var briefing = DispatcherQueue.CreateTimer();
        briefing.Interval = TimeSpan.FromMinutes(1);
        briefing.Tick += (_, _) => _ = BriefingAsync();
        briefing.Start();
        _ = BriefingAsync();
    }

    private void StopPush()
    {
        _pushRunning = false;
        try
        {
            Windows.Networking.Connectivity.NetworkInformation.NetworkStatusChanged -= OnNetworkChanged;
            AppCore.Engine.StopWaiting();
        }
        catch
        {
            // beim Beenden egal
        }
    }

    private void OnNetworkChanged(object? sender)
    {
        var online = false;
        try
        {
            online = Windows.Networking.Connectivity.NetworkInformation.GetInternetConnectionProfile()?.GetNetworkConnectivityLevel()
                == Windows.Networking.Connectivity.NetworkConnectivityLevel.InternetAccess;
        }
        catch
        {
            return;
        }
        var back = online && !_wasOnline;
        _wasOnline = online;
        if (!back) return;
        DispatcherQueue.TryEnqueue(async () =>
        {
            _offlineSince.Clear();
            _mailView?.SetOfflineLine(_offlineLine = "");
            try
            {
                await AppCore.Run(e => e.NetworkBack());
                _outboxTimer.Start();
                await SendDueAsync();
                await SyncAsync();
            }
            catch (Exception ex)
            {
                Log.Write("Netz zurück: " + ex.Message);
            }
        });
    }

    /// <summary>
    /// Morgenbriefing von Deep Thought: ab 7:30 Uhr einmal am Tag eine ruhige Windows-Meldung, was heute ansteht
    /// (nach festen Regeln, ohne KI). Abschaltbar in den Einstellungen (UiState „briefing“).
    /// </summary>
    private async Task BriefingAsync()
    {
        try
        {
            var now = DateTime.Now;
            if (now.TimeOfDay < new TimeSpan(7, 30, 0) || now.Hour >= 12) return;
            var today = now.ToString("yyyy-MM-dd");
            if (AppCore.Engine.UiState("briefing") == "0" || AppCore.Engine.UiState("briefing_day") == today) return;
            AppCore.Engine.SetUiState("briefing_day", today);
            var text = await AppCore.Run(e => e.MorningBriefing());
            if (text.Length == 0 || !ThemeService.Settings.notifications) return;
            Notifier.Show("Deep Thought", text);
        }
        catch (Exception ex)
        {
            Log.Write("Briefing: " + ex.Message);
        }
    }

    /// <summary>
    /// Hat Deep Thought einen neuen Vorschlag (Termin eintragen, Antwort schreiben), meldet Windows ihn einmal,
    /// wenn Mail42 gerade nicht im Vordergrund ist. Was schon gemeldet wurde, steht in „bt_notified“.
    /// </summary>
    private async Task NotifySuggestionAsync()
    {
        try
        {
            if (_active || !ThemeService.Settings.notifications) return;
            var fresh = await AppCore.Run(e =>
            {
                var told = e.UiState("bt_notified").Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).ToList();
                var next = e.BigThoughtSuggestions(3).FirstOrDefault(s => !told.Contains(s.key));
                if (next == null) return null;
                told.Add(next.key);
                e.SetUiState("bt_notified", string.Join("\n", told.TakeLast(200)));
                return next;
            });
            if (fresh != null) Notifier.Show("Deep Thought: " + fresh.title, fresh.detail);
        }
        catch (Exception ex)
        {
            Log.Write("Vorschlag melden: " + ex.Message);
        }
    }

    private async Task AnnounceNewMailsAsync(uint count)
    {
        _ = NotifyNewMailsAsync(count);
        Orbit.State = OrbitState.Idle;
        ToolTipService.SetToolTip(StatusText, null);
        if (Ui.AnimationsEnabled && Ui.Playful)
        {
            var random = new Random();
            for (var i = 0; i < 11; i++)
            {
                StatusText.Text = $"{random.Next(10, 100)} neue Mails";
                await Task.Delay(55);
            }
        }
        StatusText.Text = count switch
        {
            42 when Ui.Playful => "42 neue Mails. Die Antwort. Natürlich.",
            1 => "1 neue Mail",
            _ => $"{count} neue Mails",
        };
        _statusHoldUntil = DateTime.Now.AddSeconds(8);
        var calm = Ui.Playful ? "Keine Panik. " : string.Empty;
        ShowToast(count == 1 ? calm + "1 neue Mail." : $"{calm}{count} neue Mails.");
    }

    private Storyboard? _toastStoryboard;

    /// <summary>
    /// „Rückgängig“ in der Meldung ein- oder ausblenden. Der Knopf bleibt dabei im Baum und wird nur
    /// gesperrt und auf Breite 0 gebracht: Ein- und Ausblenden über die Sichtbarkeit kam bei
    /// Bildschirmlesern und den Klicktests nicht zuverlässig an.
    /// </summary>
    private bool _toastUndoShown;

    private void SetToastUndo(bool on)
    {
        _toastUndoShown = on;
        ToastUndo.IsEnabled = on;
        ToastUndo.Opacity = on ? 1 : 0;
        ToastUndo.MaxWidth = on ? double.PositiveInfinity : 0;
        if (!LaunchOptions.Current.TestHooks) return;
        // Der Knopf hat seine Breite erst nach dem nächsten Layout: dann noch einmal aufschreiben.
        if (!_toastStateHooked)
        {
            _toastStateHooked = true;
            ToastUndo.SizeChanged += (_, _) => WriteToastState();
        }
        DispatcherQueue.TryEnqueue(DispatcherQueuePriority.Low, WriteToastState);
    }

    private bool _toastStateHooked;

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool ClientToScreen(IntPtr window, ref Windows.Graphics.PointInt32 point);

    /// <summary>
    /// Nur mit --test-hooks: schreibt auf, wo der Knopf „Rückgängig“ auf dem Bildschirm liegt, damit die
    /// Klicktests ihn mit der echten Maus treffen. Ohne Knopf steht „none“ in der Datei.
    /// </summary>
    private void WriteToastState()
    {
        try
        {
            var text = "none";
            if (_toastUndoShown && ToastUndo.ActualWidth > 0 && Content?.XamlRoot is { } root)
            {
                var scale = root.RasterizationScale;
                var box = ToastUndo.TransformToVisual(null).TransformBounds(new Windows.Foundation.Rect(0, 0, ToastUndo.ActualWidth, ToastUndo.ActualHeight));
                var a = new Windows.Graphics.PointInt32((int)Math.Round(box.Left * scale), (int)Math.Round(box.Top * scale));
                var b = new Windows.Graphics.PointInt32((int)Math.Round(box.Right * scale), (int)Math.Round(box.Bottom * scale));
                var window = WinRT.Interop.WindowNative.GetWindowHandle(this);
                ClientToScreen(window, ref a);
                ClientToScreen(window, ref b);
                text = $"undo;{a.X};{a.Y};{b.X};{b.Y};{ToastText.Text}";
            }
            System.IO.File.WriteAllText(System.IO.Path.Combine(AppCore.DataDir, "toast-state.txt"), text);
        }
        catch (Exception e)
        {
            Log.Write("Teststand der Meldung: " + e.Message);
        }
    }

    private void ShowToast(string text, int milliseconds = 3000, bool undo = false)
    {
        _toastStoryboard?.Stop();
        ToastText.Text = text;
        SetToastUndo(undo);
        Toast.IsHitTestVisible = undo;
        var animation = new DoubleAnimationUsingKeyFrames();
        animation.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = TimeSpan.Zero, Value = 0 });
        animation.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = TimeSpan.FromMilliseconds(180), Value = 1 });
        animation.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = TimeSpan.FromMilliseconds(milliseconds - 200), Value = 1 });
        animation.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = TimeSpan.FromMilliseconds(milliseconds), Value = 0 });
        Storyboard.SetTarget(animation, Toast);
        Storyboard.SetTargetProperty(animation, "Opacity");
        var storyboard = new Storyboard();
        storyboard.Children.Add(animation);
        storyboard.Completed += (_, _) =>
        {
            if (!ReferenceEquals(_toastStoryboard, storyboard)) return;
            Toast.IsHitTestVisible = false;
            SetToastUndo(false);
        };
        _toastStoryboard = storyboard;
        storyboard.Begin();
    }

    /// <summary>Kurze Meldung unten rechts, z. B. wenn etwas nicht geklappt hat.</summary>
    public void ShowMessage(string text) => ShowToast(text, 4500);

    // ---------- Schreiben ----------

    private async void NewMail_Click(object sender, RoutedEventArgs e) => await ComposeAsync("new");

    /// <summary>Für die Startseite, die keine Seitenleiste hat.</summary>
    public void NewMail() => _ = ComposeAsync("new");

    /// <summary>Einstellungen mit einem bestimmten Bereich offen, z. B. aus der Ablage-Zeile über der Liste.</summary>
    public void OpenSettings(string section)
    {
        SettingsView.OpenSection(section);
        OpenSettings();
    }

    public void OpenSettings()
    {
        _currentKey = "settings";
        _suppressSelection = true;
        Nav.SelectedItem = Nav.SettingsItem;
        _suppressSelection = false;
        HideHome();
        Nav.Content = new SettingsView();
        Ui.FadeIn(Nav.Content as UIElement);
        UpdateAccountSwitch();
    }

    /// <summary>Fenster zum Schreiben öffnen: new, reply, reply-all oder forward (die letzten drei zu einer Mail).</summary>
    public async Task ComposeAsync(string kind, long messageId = 0, List<long>? many = null)
    {
        try
        {
            var accounts = await AppCore.Run(e => e.Accounts());
            if (accounts.Count == 0)
            {
                ShowMessage("Richte zuerst ein Konto ein.");
                return;
            }
            var draft = await AppCore.Run(e => kind switch
            {
                "reply" => e.ReplyDraft(messageId, false),
                "reply-all" => e.ReplyDraft(messageId, true),
                "forward" when many is { Count: > 1 } => e.ForwardMany(many),
                "forward" => e.ForwardDraft(messageId),
                "draft" => e.EditDraft(messageId),
                _ => e.NewDraft(0),
            });
            OpenCompose(draft, accounts);
            // Gemeinsames Postfach: vor einer doppelten Antwort warnen.
            if (kind is "reply" or "reply-all")
            {
                var warning = await AppCore.Run(e => e.ReplyWarning(messageId));
                if (warning.Length > 0) ShowMessage(warning + " Sprecht euch ab, bevor zwei Antworten rausgehen.");
            }
        }
        catch (Exception ex)
        {
            Log.Write("Schreiben: " + ex);
            ShowMessage(ex.Message);
        }
    }

    /// <summary>Antworten mit einem Baustein der KI: Der Text steht schon über der Signatur.</summary>
    public async Task ReplyWithAsync(long messageId, string text)
    {
        try
        {
            var accounts = await AppCore.Run(e => e.Accounts());
            if (accounts.Count == 0) return;
            var draft = await AppCore.Run(e => e.ReplyDraftWith(messageId, text));
            OpenCompose(draft, accounts);
            var warning = await AppCore.Run(e => e.ReplyWarning(messageId));
            if (warning.Length > 0) ShowMessage(warning + " Sprecht euch ab, bevor zwei Antworten rausgehen.");
        }
        catch (Exception ex)
        {
            Log.Write("Antwort-Baustein: " + ex);
            ShowMessage(ex.Message);
        }
    }

    /// <summary>Neue Mail an diese Adresse, z. B. aus dem Adressbuch.</summary>
    public async void WriteTo(string recipient)
    {
        try
        {
            var accounts = await AppCore.Run(e => e.Accounts());
            if (accounts.Count == 0)
            {
                ShowMessage("Richte zuerst ein Konto ein.");
                return;
            }
            var draft = await AppCore.Run(e => e.NewDraft(0));
            OpenCompose(draft with { to = recipient }, accounts);
        }
        catch (Exception ex)
        {
            Log.Write("Schreiben an Kontakt: " + ex);
            ShowMessage(ex.Message);
        }
    }

    /// <summary>
    /// „Fehler melden“ (Kai 13.12.2026): nur ein Feld für die Beschreibung, die Mail geht direkt raus. Die Adresse
    /// ist beim Bauen aus einem Repo-Geheimnis eingesetzt (nicht im öffentlichen Code); nur ohne sie (eigener Bau)
    /// fragt Mail42 zusätzlich nach einer Adresse und merkt sie sich auf diesem Gerät (UiState bug_address).
    /// </summary>
    public async Task ReportBugAsync()
    {
        try
        {
            var accounts = await AppCore.Run(e => e.Accounts());
            if (accounts.Count == 0)
            {
                ShowMessage("Richte zuerst ein Konto ein.");
                return;
            }
            var builtIn = Mail42CoreMethods.BugReportAddress().Trim();
            var saved = builtIn.Length > 0 ? builtIn : (await AppCore.Run(e => e.UiState("bug_address"))).Trim();
            var text = new TextBox
            {
                PlaceholderText = "Fehler beschreiben …",
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                MinHeight = 120,
                MaxHeight = 260,
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(text, "BugText");
            var box = new TextBox { Header = "Senden an", PlaceholderText = "name@firma.de", Text = saved };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(box, "BugAddress");
            var panel = new StackPanel { Spacing = 12, Width = 420 };
            panel.Children.Add(new TextBlock { Text = "Was ist passiert? Version und Windows schickt Mail42 automatisch mit.", TextWrapping = TextWrapping.Wrap, Opacity = 0.75 });
            panel.Children.Add(text);
            if (builtIn.Length == 0) panel.Children.Add(box);
            var dialog = new ContentDialog
            {
                Title = "Fehler melden",
                Content = panel,
                PrimaryButtonText = "Senden",
                CloseButtonText = "Abbrechen",
                DefaultButton = ContentDialogButton.Primary,
                IsPrimaryButtonEnabled = false,
                XamlRoot = Content.XamlRoot,
                RequestedTheme = ((FrameworkElement)Content).ActualTheme,
            };
            text.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = text.Text.Trim().Length > 0;
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            var address = builtIn.Length > 0 ? builtIn : box.Text.Trim();
            if (!address.Contains('@'))
            {
                ShowMessage("Bitte eine Adresse eintragen.");
                return;
            }
            if (builtIn.Length == 0) await AppCore.Run(e => e.SetUiState("bug_address", address));
            var description = text.Text.Replace("\r\n", "\n").Replace("\r", "\n").Trim();
            var first = description.Split('\n')[0];
            if (first.Length > 60) first = first[..60];
            var info = $"Mail42 {UpdateService.CurrentVersion} · Windows {Environment.OSVersion.Version}";
            await AppCore.Run(e =>
            {
                var draft = e.NewDraft(0);
                return e.Send(draft with { to = address, subject = "Mail42 Fehler: " + first, body = description + "\n\n---\n" + info + "\n" });
            });
            ShowMessage("Danke, der Fehlerbericht ist raus");
        }
        catch (Exception ex)
        {
            Log.Write("Fehler melden: " + ex);
            ShowMessage(ex.Message);
        }
    }

    private void OpenCompose(Draft draft, List<Account> accounts)
    {
        var window = new ComposeWindow(draft, accounts);
        window.Sent += OnSent;
        window.Queued += OnQueued;
        window.DraftSaved += OnDraftSaved;
        window.Activate();
    }

    // ---------- Postausgang: Senden rückgängig, später senden ----------

    private long _undoSendId;
    private bool _sendingDue;

    /// <summary>Die Mail liegt im Postausgang: kurz zum Zurückholen oder bis zum gewählten Zeitpunkt.</summary>
    private async void OnQueued(OutboxEntry entry)
    {
        try
        {
            if (entry.undo)
            {
                _undoSendId = entry.id;
                _undoIds = null;
                var seconds = Math.Max(2, (int)(entry.due - DateTimeOffset.Now.ToUnixTimeSeconds()));
                ShowToast("Wird gesendet …", seconds * 1000, undo: true);
            }
            else
            {
                ShowToast($"Geplant: {entry.dueLabel}. Zu finden links unter „Geplant“.", 5000);
                await RefreshSidebarAsync();
                // Der Kern nimmt den gespeicherten Entwurf aus „Entwürfe“ (Kai 30.12.2026): Liste neu laden.
                if (Nav.Content == _mailView && _mailView != null) await _mailView.RefreshAsync();
            }
            _outboxTimer.Start();
        }
        catch (Exception ex)
        {
            Log.Write("Postausgang: " + ex);
        }
    }

    /// <summary>„Rückgängig“ nach dem Senden: Die Mail kommt zurück ins Schreibfenster.</summary>
    private async Task UndoSendAsync()
    {
        var id = _undoSendId;
        _undoSendId = 0;
        if (id == 0) return;
        await ReopenFromOutboxAsync(id);
    }

    /// <summary>Eine wartende Mail zurückholen und zum Weiterschreiben öffnen.</summary>
    public async Task ReopenFromOutboxAsync(long id)
    {
        try
        {
            var draft = await AppCore.Run(e => e.CancelOutbox(id));
            var accounts = await AppCore.Run(e => e.Accounts());
            ShowToast("Senden abgebrochen", 2500);
            OpenCompose(draft, accounts);
            await RefreshSidebarAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Senden rückgängig: " + ex);
            ShowMessage(ex.Message);
        }
    }

    /// <summary>Fälliges aus dem Postausgang verschicken. Der Zeitgeber stoppt, wenn nichts mehr wartet.</summary>
    public async Task SendDueAsync()
    {
        if (_sendingDue) return;
        _sendingDue = true;
        try
        {
            var report = await AppCore.Run(e => e.SendDue());
            if (report.waiting == 0) _outboxTimer.Stop();
            if (report.sent.Count == 0 && report.failed.Count == 0) return;
            var moveUndo = _toastUndoShown && _undoSendId == 0;
            _undoSendId = 0;
            if (report.failed.Count > 0) ShowToast(report.failed[0], 9000);
            // Eine Meldung mit „Rückgängig“ (gerade gelöscht oder verschoben) bleibt stehen: Die Erfolgsmeldung ist weniger wichtig.
            else if (!moveUndo) ShowToast(report.sent.Count == 1 ? report.sent[0] : $"{report.sent.Count} Mails gesendet");
            if (Nav.Content == _mailView && _mailView != null) await _mailView.RefreshAsync();
            else if (Nav.Content is OutboxView outbox) outbox.Reload();
            else if (Home is { } home) await home.LoadAsync();
            await RefreshSidebarAsync();
            if (_currentKey is "outbox" or "planned" && !_navItems.ContainsKey(_currentKey)) Navigate("all-inboxes");
        }
        catch (Exception ex)
        {
            Log.Write("Postausgang: " + ex);
        }
        finally
        {
            _sendingDue = false;
        }
    }

    private async void OnDraftSaved()
    {
        try
        {
            ShowToast("Entwurf gespeichert", 2500);
            await RefreshSidebarAsync();
            if (Nav.Content == _mailView && _mailView != null) await _mailView.RefreshAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Nach dem Speichern des Entwurfs: " + ex.Message);
        }
    }

    private async void OnSent(SendOutcome outcome)
    {
        try
        {
            ShowToast(string.IsNullOrEmpty(outcome.warning) ? outcome.message : $"{outcome.message}. {outcome.warning}",
                string.IsNullOrEmpty(outcome.warning) ? 3000 : 7000);
            if (Nav.Content == _mailView && _mailView != null) await _mailView.RefreshAsync();
            else if (Home is { } home) await home.LoadAsync();
            await RefreshSidebarAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Nach dem Senden: " + ex);
        }
    }

    // ---------- Löschen, Verschieben, Rückgängig ----------

    private List<long>? _undoIds;
    private DateTime _undoUntil = DateTime.MinValue;

    /// <summary>
    /// Nach dem Löschen oder Verschieben: Meldung mit „Rückgängig“. Lokal ist alles sofort erledigt,
    /// der Server folgt erst nach der Bedenkzeit.
    /// </summary>
    public void ShowMoved(MoveOutcome outcome)
    {
        var seconds = Math.Max(3, (int)outcome.undoSeconds - 2); // etwas Abstand zum Server-Schritt
        _undoIds = outcome.ids;
        _undoSendId = 0; // die Meldung gehört jetzt dem Verschieben; die Mail geht wie geplant raus
        _undoUntil = DateTime.Now.AddSeconds(seconds);
        ShowToast(outcome.message, seconds * 1000, undo: true);
        _moveTimer.Stop();
        _moveTimer.Interval = TimeSpan.FromSeconds(outcome.undoSeconds + 1);
        _moveTimer.Start();
        SetUnreadCountsChanged();
    }

    private async void ToastUndo_Click(object sender, RoutedEventArgs e)
    {
        if (_undoSendId != 0)
        {
            _toastStoryboard?.Stop();
            Toast.Opacity = 0;
            Toast.IsHitTestVisible = false;
            await UndoSendAsync();
        }
        else await UndoLastMoveAsync();
    }

    /// <summary>Das letzte Löschen oder Verschieben zurücknehmen (Knopf in der Meldung oder Strg+Z).</summary>
    public async Task UndoLastMoveAsync()
    {
        var ids = _undoIds;
        if (ids == null || ids.Count == 0 || DateTime.Now > _undoUntil) return;
        _undoIds = null;
        try
        {
            var back = await AppCore.Run(e => e.UndoMove(ids));
            ShowToast(back switch
            {
                0 => "Dafür war es schon zu spät.",
                1 => "1 Mail ist wieder da.",
                _ => $"{back} Mails sind wieder da.",
            });
            if (Nav.Content == _mailView && _mailView != null) await _mailView.RefreshAsync(back > 0 ? ids[0] : 0);
            await RefreshSidebarAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Rückgängig: " + ex);
            ShowMessage(ex.Message);
        }
    }

    /// <summary>Verschobenes nach der Bedenkzeit zum Server bringen.</summary>
    private async Task PushMovesAsync()
    {
        try
        {
            var report = await AppCore.Run(e => e.PushChanges());
            foreach (var error in report.errors) Log.Write("Verschieben: " + error);
            // Lehnt der Server ab, liegen die Mails wieder am alten Platz. Das soll man erfahren.
            if (report.errors.Any(x => x.Contains("abgelehnt"))) ShowMessage("Der Server hat das Verschieben abgelehnt. Die Mails liegen wieder am alten Platz.");
            if (Nav.Content == _mailView && _mailView != null) await _mailView.RefreshAsync();
            await RefreshSidebarAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Verschieben: " + ex);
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
        UpdateBranding();
        UpdateCaptionButtons();
        UpdateAiButton();
        if (Home is { } home) _ = home.LoadAsync();
        _mailView?.OnThemeChanged();
    }

    public void ApplySettings()
    {
        ThemeService.Apply();
        _mailView = null; // mit neuen Schriften und Abständen neu aufbauen
        ApplyRootTheme();
        UpdateBranding();
        UpdateCaptionButtons();
        UpdateAiButton();
    }

    private void UpdateCaptionButtons()
    {
        // Der Kopf ist immer schwarz, darum bleiben die Fensterknöpfe in jeder Ansicht hell.
        var bar = AppWindow.TitleBar;
        bar.ButtonBackgroundColor = Colors.Transparent;
        bar.ButtonInactiveBackgroundColor = Colors.Transparent;
        bar.ButtonForegroundColor = Colors.White;
        bar.ButtonInactiveForegroundColor = Colors.Gray;
        bar.ButtonHoverBackgroundColor = Windows.UI.Color.FromArgb(40, 255, 255, 255);
        bar.ButtonHoverForegroundColor = Colors.White;
        bar.ButtonPressedBackgroundColor = Windows.UI.Color.FromArgb(70, 255, 255, 255);
    }

    /// <summary>
    /// Platz für die Fensterknöpfe freihalten und Windows sagen, welche Stellen der
    /// Titelleiste bedienbar sind (Suche, KI, Hell/Dunkel). Der Rest verschiebt das Fenster.
    /// </summary>
    private void UpdateTitleBarLayout()
    {
        try
        {
            var scale = AppTitleBar.XamlRoot?.RasterizationScale ?? 1.0;
            var inset = AppWindow.TitleBar.RightInset / scale;
            if (inset > 0) CaptionColumn.Width = new GridLength(inset);

            var rects = new List<RectInt32>();
            foreach (var element in new FrameworkElement[] { SidebarButton, OrbitButton, WordmarkHost, AccountLogoButton, SearchBox, PlaceButton, NewMailTop, CalendarButton, AiButton, OverviewButton, ThemeButton })
            {
                if (element.ActualWidth <= 0) continue;
                var bounds = element.TransformToVisual(null)
                    .TransformBounds(new Windows.Foundation.Rect(0, 0, element.ActualWidth, element.ActualHeight));
                rects.Add(new RectInt32(
                    (int)Math.Round(bounds.X * scale),
                    (int)Math.Round(bounds.Y * scale),
                    (int)Math.Round(bounds.Width * scale),
                    (int)Math.Round(bounds.Height * scale)));
            }
            InputNonClientPointerSource.GetForWindowId(AppWindow.Id)
                .SetRegionRects(NonClientRegionKind.Passthrough, rects.ToArray());
        }
        catch (Exception e)
        {
            Log.Write("Titelleiste: " + e.Message);
        }
    }
}
