using System.Numerics;
using Mail42.Core;
using Mail42.Services;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;

namespace Mail42.Views;

/// <summary>
/// Startseite im Stil des Leitstands: Begrüßung, Kacheln in einem Raster mit vier Spalten und darunter „Alles andere“.
/// Über „Anpassen“ lassen sich Kacheln hinzufügen, entfernen, verschieben und in der Größe ändern.
/// Inhalt und Regeln kommen komplett aus dem Kern.
/// </summary>
public sealed partial class HomeView : UserControl
{
    private const int Columns = 4;
    private const double RowHeight = 164;

    private List<HomeWidget> _widgets = new();
    private List<HomeChoice> _available = new();
    private List<HomeChip> _chips = new();
    private bool _editing;
    private bool _shown;

    public HomeView()
    {
        InitializeComponent();
        // Schon vor dem ersten Anzeigen, damit die Knöpfe nie mit Rahmen oder Fläche aufblitzen.
        var first = ThemeService.For(ActualTheme).colors;
        Quiet(MailsButton, first, strong: true);
        foreach (var quiet in new[] { NewMailButton, SettingsButton, EditButton, ResetButton }) Quiet(quiet, first, strong: false);
        BuildMist();
        BuildHalo();
        ActualThemeChanged += (_, _) => { BuildMist(); BuildHalo(); };
        if (LaunchOptions.Current.TestHooks)
        {
            var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
            timer.Tick += (_, _) =>
            {
                timer.Stop();
                WriteTestPositions();
            };
            LayoutUpdated += (_, _) =>
            {
                timer.Stop();
                timer.Start();
            };
        }
    }

    // ---------- Einpassen ins Fenster ----------

    /// <summary>Volle Breite der Seite samt Rand. Breiter wird sie auch auf großen Bildschirmen nicht.</summary>
    private const double FullWidth = 1184;
    /// <summary>Schmaler werden die Kacheln nicht angeordnet; darunter wird die Seite verkleinert.</summary>
    private const double NarrowWidth = 924;
    /// <summary>Kleiner als so wird nicht verkleinert, sonst wäre die Schrift nicht mehr lesbar. Dann rollt die Seite.</summary>
    private const double SmallestScale = 0.6;
    private bool _fitting;

    private void Fit_SizeChanged(object sender, SizeChangedEventArgs e) => UpdateFit();

    /// <summary>
    /// Sorgt dafür, dass die ganze Startseite ins Fenster passt: Ist das Fenster zu niedrig oder zu schmal,
    /// wird die Seite im Ganzen verkleinert, statt unten abgeschnitten zu werden.
    /// </summary>
    private void UpdateFit()
    {
        if (_fitting) return;
        var viewWidth = Scroller.ActualWidth;
        var viewHeight = Scroller.ActualHeight;
        if (viewWidth < 50 || viewHeight < 50) return;
        _fitting = true;
        try
        {
            double HeightAt(double total)
            {
                Sheet.Width = total - 64;
                Sheet.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
                return Math.Max(1, Sheet.DesiredSize.Height);
            }

            var total = Math.Clamp(viewWidth, NarrowWidth, FullWidth);
            // Im niedrigen Fenster zeigt Deep Thought weniger Vorschläge (mindestens einen), damit die Kacheln im Bild bleiben.
            for (var i = 1; i < SuggestionList.Children.Count; i++) SuggestionList.Children[i].Visibility = Visibility.Visible;
            var height = HeightAt(total);
            for (var i = SuggestionList.Children.Count - 1; i >= 2 && viewHeight / height < SmallestScale; i--)
            {
                SuggestionList.Children[i].Visibility = Visibility.Collapsed;
                height = HeightAt(total);
            }
            var scale = Math.Clamp(Math.Min(viewWidth / total, viewHeight / height), SmallestScale, 1);
            if (scale < 1)
            {
                // Verkleinert ist in der Breite wieder Platz: den nutzen, dann brechen Texte seltener um.
                total = Math.Clamp(viewWidth / scale, NarrowWidth, FullWidth);
                height = HeightAt(total);
                scale = Math.Clamp(Math.Min(viewWidth / total, viewHeight / height), SmallestScale, 1);
            }
            Fit.Width = Math.Floor(total * scale);
            Fit.Height = Math.Floor(height * scale);
        }
        catch (Exception ex)
        {
            Log.Write("Startseite einpassen: " + ex.Message);
        }
        finally
        {
            _fitting = false;
        }
    }

    // ---------- Für die automatischen Klicktests ----------

    private string _lastPositions = string.Empty;

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool ClientToScreen(IntPtr window, ref Windows.Graphics.PointInt32 point);

    /// <summary>
    /// Schreibt auf, wo Knöpfe und Kacheln der Startseite auf dem Bildschirm liegen (nur mit --test-hooks).
    /// Die Klicktests klicken dann mit der echten Maus genau dorthin und prüfen, ob alles ins Fenster passt.
    /// </summary>
    private void WriteTestPositions()
    {
        try
        {
            if (App.Window == null || XamlRoot == null) return;
            var file = System.IO.Path.Combine(AppCore.DataDir, "home-positions.txt");
            var lines = new List<string>();
            if (Visibility == Visibility.Visible && ActualWidth > 0)
            {
                var window = WinRT.Interop.WindowNative.GetWindowHandle(App.Window);
                var scale = XamlRoot.RasterizationScale;
                void Add(string name, FrameworkElement element)
                {
                    if (element.Visibility != Visibility.Visible || element.ActualWidth <= 0) return;
                    var box = element.TransformToVisual(null).TransformBounds(new Windows.Foundation.Rect(0, 0, element.ActualWidth, element.ActualHeight));
                    var a = new Windows.Graphics.PointInt32((int)Math.Round(box.Left * scale), (int)Math.Round(box.Top * scale));
                    var b = new Windows.Graphics.PointInt32((int)Math.Round(box.Right * scale), (int)Math.Round(box.Bottom * scale));
                    ClientToScreen(window, ref a);
                    ClientToScreen(window, ref b);
                    lines.Add($"{name};{a.X};{a.Y};{b.X};{b.Y}");
                }
                Add("page", Scroller);
                Add("mails", MailsButton);
                for (var i = 0; i < _tiles.Count && i < _widgets.Count; i++)
                {
                    if (_tiles[i] is Border edit) Add("edit:" + _widgets[i].kind, edit);
                }
                Add("bigthought", BigThoughtButton);
                Add("settings", SettingsButton);
                foreach (var (name, element) in _suggestionSpots) Add(name, element);
                Add("edit", EditButton);
                Add("reset", ResetButton);
                foreach (var child in Tiles.Children)
                {
                    if (child is Button { Tag: string key } tile) Add("tile:" + key, tile);
                }
            }
            var text = string.Join("\n", lines);
            if (text == _lastPositions) return;
            _lastPositions = text;
            File.WriteAllText(file, text);
        }
        catch (Exception ex)
        {
            Log.Write("Testpositionen: " + ex.Message);
        }
    }

    /// <summary>
    /// Die Startseite meldet sich bei den Bedienhilfen von Windows als eigener Bereich an. Ohne das
    /// bemerken Bildschirmleser nicht, dass sie ein- oder ausgeblendet wurde.
    /// </summary>
    protected override Microsoft.UI.Xaml.Automation.Peers.AutomationPeer OnCreateAutomationPeer() => new HomePeer(this);

    private sealed class HomePeer : Microsoft.UI.Xaml.Automation.Peers.FrameworkElementAutomationPeer
    {
        public HomePeer(HomeView owner) : base(owner) { }

        protected override Microsoft.UI.Xaml.Automation.Peers.AutomationControlType GetAutomationControlTypeCore() =>
            Microsoft.UI.Xaml.Automation.Peers.AutomationControlType.Pane;

        protected override string GetNameCore() => "Startseite";

        protected override bool IsControlElementCore() => true;

        protected override bool IsContentElementCore() => true;
    }

    /// <summary>Die Startseite frisch zeigen: Anpassen-Modus aus, Kacheln blenden nacheinander ein.</summary>
    public Task OpenAsync()
    {
        _editing = false;
        _shown = false;
        return LoadAsync();
    }

    /// <summary>„Mail-Index wird erstellt … N %“, solange viele Mails noch nicht im Volltext-Index sind (wie Android).</summary>
    public void ShowIndex(SearchIndexState? state)
    {
        var missing = state is null || state.done ? 0UL : state.total - Math.Min(state.total, state.indexed);
        IndexHint.Visibility = Ui.Visible(missing > 300);
        if (missing > 300 && state is { total: > 0 })
            IndexHint.Text = $"Mail-Index wird erstellt … {state.indexed * 100 / state.total} %";
    }

    public async Task LoadAsync()
    {
        try
        {
            var home = await AppCore.Run(e => e.Home(false));
            DateLabel.Text = home.dateLabel;
            Brief.Text = home.brief;
            Note.Text = home.note;
            Note.Visibility = Ui.Visible(home.note.Length > 0);
            _widgets = home.widgets;
            _available = home.available;
            _chips = home.chips;
            ShowLogo();
            await LoadSuggestionsAsync();
            Build(rise: !_shown);
            _shown = true;
        }
        catch (Exception ex)
        {
            Log.Write("Startseite: " + ex);
            Note.Text = ex.Message;
        }
    }

    // ---------- Deep Thought schlägt vor ----------

    private List<BtSuggestion> _suggestions = new();
    private readonly List<(string name, FrameworkElement element)> _suggestionSpots = new();

    private async Task LoadSuggestionsAsync()
    {
        try
        {
            _suggestions = await AppCore.Run(e => e.BigThoughtSuggestions(3));
        }
        catch (Exception ex)
        {
            Log.Write("Vorschläge: " + ex.Message);
            _suggestions = new();
        }
        ShowSuggestions();
    }

    /// <summary>Je Vorschlag eine Zeile: Klick auf den Text öffnet die Mail, der Knopf führt aus, das × blendet aus.</summary>
    private void ShowSuggestions()
    {
        while (SuggestionList.Children.Count > 1) SuggestionList.Children.RemoveAt(1);
        _suggestionSpots.Clear();
        Suggestions.Visibility = Ui.Visible(_suggestions.Count > 0);
        var palette = ThemeService.For(ActualTheme).colors;
        var index = 0;
        foreach (var suggestion in _suggestions)
        {
            var row = new Grid { ColumnSpacing = 8 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var texts = new StackPanel { Spacing = 1 };
            texts.Children.Add(new TextBlock { Text = suggestion.title, FontSize = 14, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush(palette.textPrimary), TextTrimming = TextTrimming.CharacterEllipsis });
            texts.Children.Add(new TextBlock { Text = suggestion.detail, FontSize = 12, Foreground = Ui.Brush(palette.textSecondary), TextTrimming = TextTrimming.CharacterEllipsis });
            var open = new Button
            {
                Content = texts,
                Padding = new Thickness(6, 4, 6, 4),
                Margin = new Thickness(-6, 0, 0, 0),
                HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left,
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                BorderThickness = new Thickness(0),
                CornerRadius = new CornerRadius(8),
                IsEnabled = suggestion.messageId != 0,
            };
            AutomationProperties.SetAutomationId(open, "BtSuggestionOpen" + index);
            AutomationProperties.SetName(open, suggestion.title + ". " + suggestion.detail);
            ToolTipService.SetToolTip(open, "Mail öffnen");
            open.Click += (_, _) => App.Window?.Navigate("all-inboxes", suggestion.messageId);
            row.Children.Add(open);

            var act = new Button
            {
                Content = suggestion.actionLabel,
                FontSize = 12.5,
                Padding = new Thickness(13, 5, 13, 6),
                VerticalAlignment = VerticalAlignment.Center,
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                BorderBrush = Ui.Brush("#FF8A3D", 128),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(15),
            };
            AutomationProperties.SetAutomationId(act, "BtSuggestionAct" + index);
            act.Click += async (_, _) => await ActOnSuggestionAsync(suggestion, act);
            Grid.SetColumn(act, 1);
            row.Children.Add(act);

            var dismiss = new Button
            {
                Content = new FontIcon { Glyph = "\uE711", FontSize = 11 },
                Width = 30,
                Height = 30,
                Padding = new Thickness(0),
                VerticalAlignment = VerticalAlignment.Center,
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                BorderThickness = new Thickness(0),
                CornerRadius = new CornerRadius(15),
                Foreground = Ui.Brush(palette.textSecondary),
            };
            AutomationProperties.SetAutomationId(dismiss, "BtSuggestionDismiss" + index);
            AutomationProperties.SetName(dismiss, "Vorschlag ausblenden");
            ToolTipService.SetToolTip(dismiss, "Ausblenden");
            dismiss.Click += async (_, _) =>
            {
                _suggestions = _suggestions.Where(s => s.key != suggestion.key).ToList();
                ShowSuggestions();
                try
                {
                    await AppCore.Run(e => e.DismissSuggestion(suggestion.key));
                }
                catch (Exception ex)
                {
                    Log.Write("Vorschlag ausblenden: " + ex.Message);
                }
                await LoadSuggestionsAsync();
            };
            Grid.SetColumn(dismiss, 2);
            row.Children.Add(dismiss);

            SuggestionList.Children.Add(row);
            _suggestionSpots.Add(("suggest:act:" + suggestion.key, act));
            _suggestionSpots.Add(("suggest:dismiss:" + suggestion.key, dismiss));
            index++;
        }
        UpdateFit();
    }

    private async Task ActOnSuggestionAsync(BtSuggestion suggestion, Button button)
    {
        switch (suggestion.kind)
        {
            case "termin":
                button.IsEnabled = false;
                try
                {
                    if (await CalendarChoice.EnterAsync(XamlRoot, ActualTheme, suggestion.messageId) is null)
                    {
                        button.IsEnabled = true;
                        return;
                    }
                    App.Window?.ShowMessage("Im Kalender eingetragen");
                }
                catch (Exception ex)
                {
                    App.Window?.ShowMessage(ex.Message);
                }
                await LoadAsync();
                break;
            case "antwort":
                if (App.Window is { } window) await window.ComposeAsync("reply", suggestion.messageId);
                break;
            default:
                if (suggestion.messageId != 0) App.Window?.Navigate("all-inboxes", suggestion.messageId);
                break;
        }
    }

    /// <summary>Das Firmenlogo aus den Einstellungen, oben rechts.</summary>
    private void ShowLogo()
    {
        var path = ThemeService.Settings.companyLogo;
        try
        {
            if (!string.IsNullOrWhiteSpace(path) && File.Exists(path))
            {
                Logo.Background = new ImageBrush { ImageSource = new BitmapImage(new Uri(path)), Stretch = Stretch.UniformToFill };
                Logo.Visibility = Visibility.Visible;
                return;
            }
        }
        catch (Exception ex)
        {
            Log.Write("Firmenlogo: " + ex.Message);
        }
        Logo.Visibility = Visibility.Collapsed;
    }

    /// <summary>Den Anpassen-Modus ein- oder ausschalten (auch für die Bildschirmfotos).</summary>
    public void SetEditing(bool on)
    {
        _editing = on;
        Build(rise: false);
    }

    private void Edit_Click(object sender, RoutedEventArgs e) => SetEditing(!_editing);

    /// <summary>Nebel hinter dem Schriftzug; im dunklen Bild kräftiger als im hellen.</summary>
    private void BuildMist()
    {
        BigThoughtMarkHost.Child = BigThoughtMist.Make(132, 30, ActualTheme == ElementTheme.Dark);
    }

    private void BigThought_Click(object sender, RoutedEventArgs e) => App.Window?.OpenBigThought();

    private void Mails_Click(object sender, RoutedEventArgs e) => _ = DustAsync(MailsButton, () => App.Window?.Navigate("all-inboxes"));

    private void NewMail_Click(object sender, RoutedEventArgs e) => _ = DustAsync(NewMailButton, () => App.Window?.NewMail());


    private void Settings_Click(object sender, RoutedEventArgs e) => _ = DustAsync(SettingsButton, () => App.Window?.OpenSettings());

    // ---------- Pixelstaub ----------

    private bool _dusting;
    private static readonly Random DustRandom = new();

    /// <summary>
    /// Der angeklickte Schnellzugriff löst sich in Pixelstaub auf, erst danach geht es weiter: Die Beschriftung
    /// blendet aus, kleine Körnchen in Textfarbe treiben von links nach rechts versetzt nach rechts oben und
    /// verblassen. Dauert 0,42 Sekunden, auf allen Plattformen gleich. Sind Animationen in Windows abgeschaltet,
    /// geht es sofort weiter.
    /// </summary>
    private async Task DustAsync(Button button, Action then)
    {
        if (_dusting) return;
        if (!Ui.AnimationsEnabled || !Ui.Playful || button.ActualWidth <= 0 || button.Content is not UIElement label)
        {
            then();
            return;
        }
        _dusting = true;
        try
        {
            var colors = ThemeService.For(ActualTheme).colors;
            var color = Ui.Brush(ReferenceEquals(button, MailsButton) ? colors.textPrimary : colors.textSecondary);
            var box = label.TransformToVisual(Dust).TransformBounds(new Windows.Foundation.Rect(0, 0, label.ActualSize.X, label.ActualSize.Y));
            var board = new Storyboard();
            void Animate(DependencyObject target, string property, double from, double to, double startMs, double lengthMs, bool ease)
            {
                var animation = new DoubleAnimation
                {
                    From = from,
                    To = to,
                    BeginTime = TimeSpan.FromMilliseconds(startMs),
                    Duration = TimeSpan.FromMilliseconds(lengthMs),
                    EasingFunction = ease ? new CubicEase { EasingMode = EasingMode.EaseOut } : null,
                };
                Storyboard.SetTarget(animation, target);
                Storyboard.SetTargetProperty(animation, property);
                board.Children.Add(animation);
            }

            Animate(label, "Opacity", 1, 0, 0, 160, false);
            for (var i = 0; i < 70; i++)
            {
                var along = DustRandom.NextDouble();
                var size = 1.4 + DustRandom.NextDouble() * 1.4;
                var move = new TranslateTransform();
                var grain = new Rectangle { Width = size, Height = size, Fill = color, Opacity = 0, RenderTransform = move };
                Canvas.SetLeft(grain, box.Left + along * box.Width);
                Canvas.SetTop(grain, box.Top + 2 + DustRandom.NextDouble() * Math.Max(1, box.Height - 4));
                Dust.Children.Add(grain);
                // Links fängt es an, rechts hört es auf: So sieht es aus, als wehe der Staub durch das Wort.
                var start = along * 140;
                var length = 420 - start;
                Animate(move, "X", 0, 16 + DustRandom.NextDouble() * 30, start, length, true);
                Animate(move, "Y", 0, -(8 + DustRandom.NextDouble() * 22), start, length, true);
                Animate(grain, "Opacity", 0.9, 0, start, length, false);
            }
            board.Begin();
            await Task.Delay(420);
            then();
            board.Stop();
            Dust.Children.Clear();
            label.Opacity = 1;
        }
        catch (Exception ex)
        {
            Log.Write("Pixelstaub: " + ex.Message);
            Dust.Children.Clear();
            label.Opacity = 1;
            then();
        }
        finally
        {
            _dusting = false;
        }
    }

    /// <summary>Ein Schnellzugriff ohne Rahmen und Fläche: Beim Überfahren wird nur die Schrift kräftiger.</summary>
    private static void Quiet(Button button, ThemeColors colors, bool strong)
    {
        var none = new SolidColorBrush(Colors.Transparent);
        var rest = Ui.Brush(strong ? colors.textPrimary : colors.textSecondary);
        var over = Ui.Brush(colors.textPrimary);
        button.Foreground = rest;
        foreach (var key in new[] { "ButtonBackground", "ButtonBackgroundPointerOver", "ButtonBorderBrush", "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed" })
        {
            button.Resources[key] = none;
        }
        button.Resources["ButtonBackgroundPressed"] = Ui.Brush(colors.surface);
        button.Resources["ButtonForeground"] = rest;
        button.Resources["ButtonForegroundPointerOver"] = over;
        button.Resources["ButtonForegroundPressed"] = over;
    }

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

    private static (int Width, int Height) Span(HomeSize size) => size switch
    {
        HomeSize.Small => (1, 1),
        HomeSize.Medium => (2, 1),
        _ => (2, 2),
    };

    /// <summary>
    /// Legt die Kacheln der Reihe nach ins Raster: jede auf den ersten freien Platz, an den sie passt.
    /// So bleiben keine Löcher, und die gewählte Reihenfolge bleibt erkennbar.
    /// </summary>
    private void Build(bool rise)
    {
        var colors = ThemeService.For(ActualTheme).colors;
        EditLabel.Text = _editing ? "Fertig" : "Anpassen";
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(EditButton, EditLabel.Text);
        Quiet(MailsButton, colors, strong: true);
        foreach (var quiet in new[] { NewMailButton, SettingsButton, EditButton, ResetButton }) Quiet(quiet, colors, strong: false);
        ResetButton.Visibility = Ui.Visible(_editing);
        AddButton.Visibility = Ui.Visible(_editing && _available.Count > 0);
        MailsButton.Visibility = NewMailButton.Visibility = SettingsButton.Visibility = Ui.Visible(!_editing);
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
        _tiles.Clear();
        for (var i = 0; i < _widgets.Count; i++)
        {
            var tile = MakeTile(_widgets[i], i, colors);
            _tiles.Add(tile);
            Tiles.Children.Add(tile);
            if (rise) RiseIn(tile, i * 70);
        }
        Arrange();

        BuildChips(colors);
        UpdateFit();
    }

    /// <summary>Die Kacheln in der Reihenfolge von <see cref="_widgets"/>, eine je Eintrag.</summary>
    private readonly List<FrameworkElement> _tiles = new();

    /// <summary>
    /// Verteilt die Kacheln auf die vier Spalten: jede an den ersten freien Platz, der zu ihrer Größe passt.
    /// Beim Ziehen im Anpassen-Modus wird nur neu verteilt (nichts neu gebaut), und die Kacheln gleiten an ihre Plätze.
    /// </summary>
    private void Arrange()
    {
        Tiles.RowDefinitions.Clear();
        var taken = new List<bool[]>();
        bool Free(int row, int column, int width, int height)
        {
            for (var r = row; r < row + height; r++)
            {
                while (taken.Count <= r) taken.Add(new bool[Columns]);
                for (var c = column; c < column + width; c++)
                {
                    if (taken[r][c]) return false;
                }
            }
            return true;
        }

        for (var i = 0; i < _widgets.Count && i < _tiles.Count; i++)
        {
            var (width, height) = Span(_widgets[i].size);
            var placed = false;
            for (var row = 0; !placed; row++)
            {
                for (var column = 0; column + width <= Columns && !placed; column++)
                {
                    if (!Free(row, column, width, height)) continue;
                    for (var r = row; r < row + height; r++)
                    {
                        for (var c = column; c < column + width; c++) taken[r][c] = true;
                    }
                    var tile = _tiles[i];
                    Grid.SetRow(tile, row);
                    Grid.SetColumn(tile, column);
                    Grid.SetRowSpan(tile, height);
                    Grid.SetColumnSpan(tile, width);
                    placed = true;
                }
            }
        }
        // Nur so viele Zeilen, wie wirklich belegt sind.
        var rows = taken.FindLastIndex(r => r.Any(x => x)) + 1;
        for (var r = 0; r < rows; r++) Tiles.RowDefinitions.Add(new RowDefinition { Height = new GridLength(RowHeight) });
    }

    /// <summary>Die Kachel gleitet an ihren neuen Platz, statt zu springen (nur im Anpassen-Modus).</summary>
    private static void Glide(UIElement tile)
    {
        try
        {
            if (!Ui.AnimationsEnabled) return;
            var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(tile);
            var compositor = visual.Compositor;
            var slide = compositor.CreateVector3KeyFrameAnimation();
            slide.Target = "Offset";
            slide.InsertExpressionKeyFrame(1f, "this.FinalValue");
            slide.Duration = TimeSpan.FromMilliseconds(240);
            var implicitAnimations = compositor.CreateImplicitAnimationCollection();
            implicitAnimations["Offset"] = slide;
            visual.ImplicitAnimations = implicitAnimations;
        }
        catch (Exception ex)
        {
            Log.Write("Kachel gleiten: " + ex.Message);
        }
    }

    private FrameworkElement? _dragTile;
    private bool _dragMoved;

    /// <summary>
    /// Beim Ziehen über eine andere Kachel rückt die gezogene sofort an deren Stelle, die anderen weichen aus
    /// (wie Symbole auf dem Startbildschirm eines Telefons). Gespeichert wird beim Loslassen.
    /// </summary>
    private void DragOnto(FrameworkElement target)
    {
        if (_dragTile == null || ReferenceEquals(target, _dragTile)) return;
        var from = _tiles.IndexOf(_dragTile);
        var to = _tiles.IndexOf(target);
        if (from < 0 || to < 0 || from == to || from >= _widgets.Count || to >= _widgets.Count) return;
        var widget = _widgets[from];
        _widgets.RemoveAt(from);
        _widgets.Insert(to, widget);
        _tiles.RemoveAt(from);
        _tiles.Insert(to, _dragTile);
        _dragMoved = true;
        Arrange();
    }

    private void BuildChips(ThemeColors colors)
    {
        var chips = new List<UIElement>();
        foreach (var chip in _chips)
        {
            var text = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            text.Children.Add(new TextBlock { Text = chip.title, FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(colors.textPrimary) });
            text.Children.Add(new TextBlock { Text = chip.count.ToString(), FontSize = 13, Foreground = Ui.Brush(colors.textSecondary) });
            var button = new Button
            {
                Content = text,
                Tag = chip.mailboxKey,
                Height = 34,
                MinHeight = 34,
                Padding = new Thickness(14, 0, 14, 0),
                CornerRadius = new CornerRadius(17),
                Background = Ui.Brush(colors.card),
                BorderBrush = Ui.Brush(colors.separator),
                BorderThickness = new Thickness(1),
            };
            Calm(button, colors);
            button.Click += Open_Click;
            chips.Add(button);
        }
        Chips.Children.Clear();
        foreach (var chip in chips) Chips.Children.Add(chip);
        // Kai, 6.12.2026: keine „Alles andere“-Pillen mehr unter den Kacheln, die Startseite bleibt ruhig.
        ChipRow.Visibility = Visibility.Collapsed;
    }

    /// <summary>Knöpfe auf der Startseite ändern beim Überfahren nur leicht die Fläche, nicht die Schriftfarbe.</summary>
    private static void Calm(Button button, ThemeColors colors)
    {
        var card = Ui.Brush(colors.card);
        var hover = Ui.Brush(colors.surface);
        var line = Ui.Brush(colors.separator);
        var strong = Ui.Brush(colors.surfaceStrong);
        var text = Ui.Brush(colors.textPrimary);
        button.Resources["ButtonBackground"] = card;
        button.Resources["ButtonBackgroundPointerOver"] = hover;
        button.Resources["ButtonBackgroundPressed"] = hover;
        button.Resources["ButtonBorderBrush"] = line;
        button.Resources["ButtonBorderBrushPointerOver"] = strong;
        button.Resources["ButtonBorderBrushPressed"] = strong;
        button.Resources["ButtonForeground"] = text;
        button.Resources["ButtonForegroundPointerOver"] = text;
        button.Resources["ButtonForegroundPressed"] = text;
    }

    private static TextBlock Label(string text, ThemeColors colors) => new()
    {
        Text = text.ToUpperInvariant(),
        FontSize = 11,
        FontWeight = FontWeights.Medium,
        CharacterSpacing = 80,
        Foreground = Ui.Brush(colors.textSecondary),
        TextTrimming = TextTrimming.CharacterEllipsis,
    };

    private FrameworkElement MakeTile(HomeWidget widget, int index, ThemeColors colors)
    {
        var primary = Ui.Brush(colors.textPrimary);
        var soft = Ui.Brush(colors.textSecondary);
        var empty = widget.count == 0;

        // Oben die Beschriftung, unten Zahl und Hinweis.
        var content = new Grid { Padding = widget.size == HomeSize.Large ? new Thickness(24, 22, 24, 22) : new Thickness(20, 18, 20, 18) };
        var label = Label(widget.title, colors);
        // Beim Anpassen liegt oben die Leiste mit den Knöpfen; auf schmalen Kacheln rückt die Beschriftung darunter.
        if (_editing && widget.size == HomeSize.Small) label.Margin = new Thickness(0, 30, 0, 0);
        content.Children.Add(label);

        var bottom = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom };
        var number = new TextBlock
        {
            Text = widget.count.ToString(),
            Foreground = primary,
            FontSize = widget.size switch { HomeSize.Large => 112, HomeSize.Medium => 54, _ => 46 },
            FontWeight = widget.size == HomeSize.Large ? FontWeights.ExtraLight : FontWeights.Light,
            CharacterSpacing = widget.size == HomeSize.Large ? -60 : -45,
            LineStackingStrategy = LineStackingStrategy.BlockLineHeight,
            LineHeight = widget.size switch { HomeSize.Large => 112, HomeSize.Medium => 56, _ => 48 },
        };
        var hint = empty ? widget.emptyText : widget.hint;

        // „Neu und wichtig“ wie im Leitstand: keine große Zahl, sondern die Mails selbst, so viele wie hineinpassen.
        if (widget.kind == "news" && !empty && !_editing && widget.size != HomeSize.Small && widget.cards.Count > 0)
        {
            var total = new TextBlock { Text = widget.count.ToString(), FontSize = 12, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(colors.brand), HorizontalAlignment = HorizontalAlignment.Right };
            content.Children.Add(total);
            var room = (widget.size == HomeSize.Large ? RowHeight * 2 + 12 - 44 : RowHeight - 36) - 30;
            var fit = Math.Max(1, (int)(room / 29));
            var list = new StackPanel { Margin = new Thickness(0, 28, 0, 0), Spacing = 7 };
            foreach (var mail in widget.cards.Take(fit))
            {
                var row = new Grid { ColumnSpacing = 10, Height = 22 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(150) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.Children.Add(new Ellipse { Width = 6, Height = 6, Fill = Ui.Brush(colors.brand), VerticalAlignment = VerticalAlignment.Center });
                var who = new TextBlock { Text = mail.sender, FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = primary, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
                Grid.SetColumn(who, 1);
                row.Children.Add(who);
                var what = new TextBlock { Text = mail.title, FontSize = 13, Foreground = soft, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
                Grid.SetColumn(what, 2);
                row.Children.Add(what);
                var when = new TextBlock { Text = mail.time, FontSize = 12, Foreground = soft, VerticalAlignment = VerticalAlignment.Center };
                Grid.SetColumn(when, 3);
                row.Children.Add(when);
                list.Children.Add(row);
            }
            content.Children.Add(list);
            number.Visibility = Visibility.Collapsed;
        }
        else
        switch (widget.size)
        {
            case HomeSize.Large:
                bottom.Children.Add(number);
                bottom.Children.Add(new TextBlock { Text = empty ? widget.emptyText : widget.caption, FontSize = 14, Foreground = primary, Margin = new Thickness(0, 6, 0, 0), TextWrapping = TextWrapping.Wrap });
                if (!empty && widget.faces.Count > 0)
                {
                    var people = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 14, 0, 0) };
                    for (var f = 0; f < widget.faces.Count; f++)
                    {
                        people.Children.Add(new Border
                        {
                            Width = 26,
                            Height = 26,
                            CornerRadius = new CornerRadius(13),
                            Margin = new Thickness(f == 0 ? 0 : -7, 0, 0, 0),
                            Background = Ui.Brush(colors.surface),
                            BorderBrush = Ui.Brush(colors.card),
                            BorderThickness = new Thickness(2),
                            Child = new TextBlock { Text = widget.faces[f], FontSize = 9.5, FontWeight = FontWeights.Medium, Foreground = primary, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
                        });
                    }
                    people.Children.Add(new TextBlock { Text = widget.people, FontSize = 12.5, Foreground = soft, Margin = new Thickness(9, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis });
                    bottom.Children.Add(people);
                }
                else if (!empty && widget.hint.Length > 0)
                {
                    bottom.Children.Add(new TextBlock { Text = widget.hint, FontSize = 12.5, Foreground = soft, Margin = new Thickness(0, 8, 0, 0), TextTrimming = TextTrimming.CharacterEllipsis });
                }
                break;
            case HomeSize.Medium:
                var line = new Grid { ColumnSpacing = 16 };
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                line.Children.Add(number);
                var side = new TextBlock { Text = hint, FontSize = 12.5, Foreground = soft, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, 0, 7), TextWrapping = TextWrapping.Wrap, MaxLines = 2, TextTrimming = TextTrimming.CharacterEllipsis };
                Grid.SetColumn(side, 1);
                line.Children.Add(side);
                bottom.Children.Add(line);
                break;
            default:
                bottom.Children.Add(number);
                if (!_editing) bottom.Children.Add(new TextBlock { Text = hint, FontSize = 12.5, Foreground = soft, Margin = new Thickness(0, 7, 0, 0), TextTrimming = TextTrimming.CharacterEllipsis });
                break;
        }
        content.Children.Add(bottom);

        // Kartenfläche mit Haarlinie. Die Wichtig-Kachel glüht oben rechts in Klug-Rot.
        var card = new Grid { CornerRadius = new CornerRadius(20) };
        if (widget.kind == "reply" && widget.size == HomeSize.Large && !empty) card.Children.Add(Glow(colors));
        card.Children.Add(content);

        // Eigenes Bild oder Logo der Kachel, oben rechts.
        if (TileImage(widget.image) is { } picture)
        {
            card.Children.Add(new Border
            {
                Width = 34,
                Height = 34,
                CornerRadius = new CornerRadius(9),
                Background = picture,
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Top,
                Margin = _editing ? new Thickness(0, 46, 14, 0) : new Thickness(0, 16, 16, 0),
                IsHitTestVisible = false,
            });
        }

        if (_editing)
        {
            var bar = MakeEditBar(widget, index);
            bar.HorizontalAlignment = HorizontalAlignment.Right;
            bar.VerticalAlignment = VerticalAlignment.Top;
            bar.Margin = new Thickness(0, 10, 10, 0);
            card.Children.Add(bar);
            var frame = new Border
            {
                Child = card,
                Background = Ui.Brush(colors.card),
                BorderBrush = Ui.Brush(colors.surfaceStrong),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(20),
                // Im Anpassen-Modus lässt sich die Kachel auch mit der Maus an einen anderen Platz ziehen.
                CanDrag = true,
                AllowDrop = true,
            };
            // Erst nach dem ersten Anordnen, sonst flöge jede neue Kachel von oben links herein.
            frame.Loaded += (_, _) => DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => Glide(frame));
            frame.DragStarting += (_, args) =>
            {
                _dragTile = frame;
                _dragMoved = false;
                frame.Opacity = 0.45;
                args.Data.SetText(widget.title);
                args.Data.RequestedOperation = Windows.ApplicationModel.DataTransfer.DataPackageOperation.Move;
            };
            frame.DropCompleted += async (_, _) =>
            {
                frame.Opacity = 1;
                var moved = _dragMoved;
                _dragTile = null;
                _dragMoved = false;
                if (moved) await SaveAsync(CurrentLayout());
            };
            frame.DragEnter += (_, args) =>
            {
                if (_dragTile == null) return;
                args.AcceptedOperation = Windows.ApplicationModel.DataTransfer.DataPackageOperation.Move;
                DragOnto(frame);
            };
            frame.DragOver += (_, args) =>
            {
                if (_dragTile == null) return;
                args.AcceptedOperation = Windows.ApplicationModel.DataTransfer.DataPackageOperation.Move;
                args.DragUIOverride.IsCaptionVisible = false;
                args.DragUIOverride.IsGlyphVisible = false;
            };
            return frame;
        }

        var button = new Button
        {
            Content = card,
            Tag = widget.mailboxKey,
            Padding = new Thickness(0),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Stretch,
            Background = Ui.Brush(colors.card),
            BorderBrush = Ui.Brush(colors.separator),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(20),
            IsEnabled = widget.mailboxKey.Length > 0,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, $"{widget.title}: {widget.count}");
        Calm(button, colors);
        button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush(colors.card);
        button.Resources["ButtonBackgroundPressed"] = Ui.Brush(colors.surface);
        button.Resources["ButtonBackgroundDisabled"] = Ui.Brush(colors.card);
        button.Resources["ButtonBorderBrushDisabled"] = Ui.Brush(colors.separator);
        button.Click += Open_Click;
        if (Ui.AnimationsEnabled)
        {
            // Beim Überfahren hebt sich die Kachel ein wenig.
            button.TranslationTransition = new Vector3Transition { Duration = TimeSpan.FromMilliseconds(300) };
            button.PointerEntered += (_, _) => button.Translation = new Vector3(0, -3, 0);
            button.PointerExited += (_, _) => button.Translation = Vector3.Zero;
            button.PointerCanceled += (_, _) => button.Translation = Vector3.Zero;
        }
        return button;
    }

    /// <summary>Das selbst gewählte Bild einer Kachel als Füllung; nichts, wenn keins gewählt ist oder die Datei fehlt.</summary>
    private static ImageBrush? TileImage(string path)
    {
        try
        {
            if (string.IsNullOrWhiteSpace(path) || !File.Exists(path)) return null;
            return new ImageBrush { ImageSource = new BitmapImage(new Uri(path)) { DecodePixelWidth = 96 }, Stretch = Stretch.UniformToFill };
        }
        catch (Exception ex)
        {
            Log.Write("Kachelbild: " + ex.Message);
            return null;
        }
    }

    /// <summary>
    /// Kai 19.12.2026 (wie Mac 0.9.194, alle Plattformen): vier weiche runde Verläufe in Blau und Orange, die langsam
    /// über die Startseite treiben, auch im Seriös-Modus. Die Bewegung läuft im Compositor (Translation), kostet also
    /// keine Layout-Arbeit; ohne Animationen stehen die Flecken still.
    /// </summary>
    private void BuildHalo()
    {
        Halo.Children.Clear();
        var dark = ActualTheme == ElementTheme.Dark;
        (string color, HorizontalAlignment h, VerticalAlignment v, double size, Thickness margin, float dx, float dy, double seconds)[] spots =
        {
            ("#58B4FF", HorizontalAlignment.Left, VerticalAlignment.Top, 760, new Thickness(-220, -200, 0, 0), 140, 90, 19),
            ("#FF8A1F", HorizontalAlignment.Right, VerticalAlignment.Top, 680, new Thickness(0, -160, -180, 0), -120, 110, 23),
            ("#3B7BFF", HorizontalAlignment.Right, VerticalAlignment.Bottom, 820, new Thickness(0, 0, -240, -260), -150, -80, 27),
            ("#FFB25C", HorizontalAlignment.Left, VerticalAlignment.Bottom, 640, new Thickness(-160, 0, 0, -200), 130, -100, 21),
        };
        foreach (var spot in spots)
        {
            var c = Ui.ParseColor(spot.color);
            var brush = new RadialGradientBrush();
            brush.GradientStops.Add(new GradientStop { Color = Windows.UI.Color.FromArgb((byte)(dark ? 70 : 46), c.R, c.G, c.B), Offset = 0 });
            brush.GradientStops.Add(new GradientStop { Color = Windows.UI.Color.FromArgb((byte)(dark ? 26 : 16), c.R, c.G, c.B), Offset = 0.45 });
            brush.GradientStops.Add(new GradientStop { Color = Windows.UI.Color.FromArgb(0, c.R, c.G, c.B), Offset = 1 });
            var blob = new Ellipse
            {
                Width = spot.size,
                Height = spot.size,
                Fill = brush,
                HorizontalAlignment = spot.h,
                VerticalAlignment = spot.v,
                Margin = spot.margin,
            };
            Halo.Children.Add(blob);
            if (!Ui.AnimationsEnabled) continue;
            try
            {
                Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.SetIsTranslationEnabled(blob, true);
                var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(blob);
                var drift = visual.Compositor.CreateVector3KeyFrameAnimation();
                var ease = visual.Compositor.CreateCubicBezierEasingFunction(new Vector2(0.45f, 0f), new Vector2(0.55f, 1f));
                drift.InsertKeyFrame(0f, Vector3.Zero);
                drift.InsertKeyFrame(0.33f, new Vector3(spot.dx, spot.dy * 0.4f, 0), ease);
                drift.InsertKeyFrame(0.66f, new Vector3(spot.dx * 0.3f, spot.dy, 0), ease);
                drift.InsertKeyFrame(1f, Vector3.Zero, ease);
                drift.Duration = TimeSpan.FromSeconds(spot.seconds);
                drift.IterationBehavior = Microsoft.UI.Composition.AnimationIterationBehavior.Forever;
                visual.StartAnimation("Translation", drift);
            }
            catch (Exception ex)
            {
                Log.Write("Halo: " + ex.Message);
            }
        }
    }

    /// <summary>Das rote Glühen der Wichtig-Kachel: ein weicher Kreis oben rechts, der langsam atmet.</summary>
    private static FrameworkElement Glow(ThemeColors colors)
    {
        var glow = Ui.ParseColor(colors.brandGlow);
        var brush = new RadialGradientBrush { Center = new Windows.Foundation.Point(0.5, 0.5), RadiusX = 0.5, RadiusY = 0.5, GradientOrigin = new Windows.Foundation.Point(0.5, 0.5) };
        brush.GradientStops.Add(new GradientStop { Color = glow, Offset = 0 });
        brush.GradientStops.Add(new GradientStop { Color = Windows.UI.Color.FromArgb(0, glow.R, glow.G, glow.B), Offset = 0.66 });
        var scale = new ScaleTransform { CenterX = 150, CenterY = 150 };
        var circle = new Ellipse
        {
            Width = 300,
            Height = 300,
            Fill = brush,
            HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Top,
            Margin = new Thickness(0, -90, -90, 0),
            IsHitTestVisible = false,
            RenderTransform = scale,
        };
        if (Ui.AnimationsEnabled)
        {
            circle.Loaded += (_, _) =>
            {
                try
                {
                    var board = new Storyboard { RepeatBehavior = RepeatBehavior.Forever, AutoReverse = true };
                    void Add(DependencyObject target, string property, double from, double to)
                    {
                        var animation = new DoubleAnimation
                        {
                            From = from,
                            To = to,
                            Duration = new Duration(TimeSpan.FromSeconds(3.5)),
                            EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut },
                            EnableDependentAnimation = true,
                        };
                        Storyboard.SetTarget(animation, target);
                        Storyboard.SetTargetProperty(animation, property);
                        board.Children.Add(animation);
                    }
                    Add(circle, "Opacity", 1, 0.72);
                    Add(scale, "ScaleX", 1, 1.18);
                    Add(scale, "ScaleY", 1, 1.18);
                    board.Begin();
                }
                catch (Exception ex)
                {
                    Log.Write("Glühen: " + ex.Message);
                }
            };
        }
        return circle;
    }

    /// <summary>Beim Öffnen steigen die Kacheln nacheinander auf.</summary>
    private static void RiseIn(FrameworkElement tile, int delayMilliseconds)
    {
        if (!Ui.AnimationsEnabled) return;
        try
        {
            var move = new TranslateTransform { Y = 10 };
            tile.RenderTransform = move;
            tile.Opacity = 0;
            var begin = TimeSpan.FromMilliseconds(delayMilliseconds);
            var duration = new Duration(TimeSpan.FromMilliseconds(600));
            var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
            var fade = new DoubleAnimation { From = 0, To = 1, BeginTime = begin, Duration = duration, EasingFunction = ease };
            Storyboard.SetTarget(fade, tile);
            Storyboard.SetTargetProperty(fade, "Opacity");
            var rise = new DoubleAnimation { From = 10, To = 0, BeginTime = begin, Duration = duration, EasingFunction = ease };
            Storyboard.SetTarget(rise, move);
            Storyboard.SetTargetProperty(rise, "Y");
            var board = new Storyboard();
            board.Children.Add(fade);
            board.Children.Add(rise);
            board.Begin();
        }
        catch (Exception ex)
        {
            tile.Opacity = 1;
            Log.Write("Aufsteigen: " + ex.Message);
        }
    }

    /// <summary>Leiste in jeder Kachel im Anpassen-Modus: nach vorn, nach hinten, Größe, entfernen.</summary>
    private StackPanel MakeEditBar(HomeWidget widget, int index)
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
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, tip);
            b.Click += click;
            return b;
        }

        bar.Children.Add(Small("", "Nach vorn", MoveBack_Click, index > 0));
        bar.Children.Add(Small("", "Nach hinten", MoveForward_Click, index < _widgets.Count - 1));

        var sizes = new MenuFlyout();
        foreach (var (size, name) in new[] { (HomeSize.Small, "Klein"), (HomeSize.Medium, "Breit"), (HomeSize.Large, "Groß") })
        {
            var item = new RadioMenuFlyoutItem { Text = name, GroupName = "size" + index, IsChecked = widget.size == size, Tag = new SizeTarget(index, size) };
            item.Click += Size_Click;
            sizes.Items.Add(item);
        }
        var current = widget.size switch { HomeSize.Small => "Klein", HomeSize.Medium => "Breit", _ => "Groß" };
        bar.Children.Add(new DropDownButton { Content = current, Flyout = sizes, FontSize = 12, Height = 26, MinHeight = 26, Padding = new Thickness(8, 0, 6, 0) });

        var pictures = new MenuFlyout();
        var choose = new MenuFlyoutItem { Text = "Bild oder Logo wählen …", Tag = widget.kind };
        choose.Click += ChooseImage_Click;
        pictures.Items.Add(choose);
        var clear = new MenuFlyoutItem { Text = "Bild entfernen", Tag = widget.kind, IsEnabled = widget.image.Length > 0 };
        clear.Click += ClearImage_Click;
        pictures.Items.Add(clear);
        var picture = new Button { Content = new FontIcon { Glyph = "\uEB9F", FontSize = 11 }, Width = 28, Height = 26, MinHeight = 26, Padding = new Thickness(0), Flyout = pictures };
        ToolTipService.SetToolTip(picture, "Bild oder Logo");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(picture, "Bild oder Logo");
        bar.Children.Add(picture);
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
        items.Add(new HomeLayoutItem(kind, HomeSize.Small));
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

    private async void ChooseImage_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not MenuFlyoutItem { Tag: string kind }) return;
        try
        {
            var picker = new Windows.Storage.Pickers.FileOpenPicker();
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(App.Window));
            foreach (var type in new[] { ".png", ".jpg", ".jpeg", ".ico", ".bmp", ".gif" }) picker.FileTypeFilter.Add(type);
            var file = await picker.PickSingleFileAsync();
            if (file == null) return;
            await AppCore.Run(en => en.SetHomeTileImage(kind, file.Path));
            await LoadAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Kachelbild wählen: " + ex);
            Note.Text = ex.Message;
        }
    }

    private async void ClearImage_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not MenuFlyoutItem { Tag: string kind }) return;
        try
        {
            await AppCore.Run(en => en.SetHomeTileImage(kind, string.Empty));
            await LoadAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Kachelbild entfernen: " + ex);
            Note.Text = ex.Message;
        }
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

    private void Open_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string key } && key.Length > 0) App.Window?.Navigate(key);
    }

    private sealed record SizeTarget(int Index, HomeSize Size);
}
