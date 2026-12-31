using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Shapes;

namespace Mail42.Views;

/// <summary>
/// Startbildschirm: Sterne, ein Ring, ein Punkt mit Kometenschweif jagt herum, läuft aus und verschwindet, die Ziffern rollen wie ein
/// Zählwerk und rasten auf 42 ein (dieselben Zeiten und Kurven wie auf Android). Danach erscheint der
/// Start-Knopf; das Intro bleibt stehen, bis jemand ihn drückt. Enter, Leertaste oder Esc starten jederzeit.
/// Liegt über dem Fenster, während die App darunter schon lädt, und kostet deshalb keine Startzeit.
/// </summary>
public sealed partial class IntroView : UserControl
{
    private readonly IntroSpec _spec;
    private readonly DispatcherQueueTimer _endTimer;
    private readonly DispatcherQueueTimer _rescueTimer;
    private readonly Random _random = new();
    private DispatcherQueueTimer? _cometTimer;
    private readonly System.Diagnostics.Stopwatch _clock = new();
    private bool _frames;
    private bool _closing;

    /// <summary>Das Intro ist vorbei: Der Start-Knopf wurde gedrückt.</summary>
    public event Action? Finished;

    /// <summary>Über den Start-Knopf geht es direkt zu den Mails; Enter, Leertaste und Esc schließen nur das Intro.</summary>
    public bool ToMail { get; private set; }

    private bool _starting;

    public IntroView(IntroSpec spec)
    {
        _spec = spec;
        InitializeComponent();

        Root.Background = Ui.Brush(spec.background);
        var text = Ui.Brush(spec.text);
        var accent = Ui.Brush(spec.accent);
        Wordmark.Foreground = text;
        Wordmark.Text = spec.wordmark;
        Ring.Stroke = accent;
        Bar.Fill = accent;
        Tagline.Text = spec.tagline;
        Footer.Text = spec.footer;
        StartHint.Text = spec.startHint;
        // Der Knopf: dunkle Kapsel mit feinem blauem Rand, dahinter ein weiches blaues Leuchten.
        var halo = new RadialGradientBrush();
        halo.GradientStops.Add(new GradientStop { Offset = 0, Color = Windows.UI.Color.FromArgb(41, 0x5B, 0x8C, 0xFF) });
        halo.GradientStops.Add(new GradientStop { Offset = 0.5, Color = Windows.UI.Color.FromArgb(10, 0x5B, 0x8C, 0xFF) });
        halo.GradientStops.Add(new GradientStop { Offset = 1, Color = Windows.UI.Color.FromArgb(0, 0x5B, 0x8C, 0xFF) });
        StartHalo.Fill = halo;
        var none = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        foreach (var key in new[] { "ButtonBackground", "ButtonBackgroundPointerOver", "ButtonBackgroundPressed", "ButtonBorderBrush", "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed" })
        {
            StartButton.Resources[key] = none;
        }

        BuildMotion(text);
        PaintModes();

        _endTimer = DispatcherQueue.CreateTimer();
        _endTimer.Interval = TimeSpan.FromMilliseconds(spec.durationMs);
        _endTimer.IsRepeating = false;
        _endTimer.Tick += (_, _) => StartPanel.IsHitTestVisible = true;

        // Zwei Sekunden nach dem geplanten Ende muss der Knopf da sein. Ist er es nicht, zeigen wir das fertige Bild.
        _rescueTimer = DispatcherQueue.CreateTimer();
        _rescueTimer.Interval = TimeSpan.FromMilliseconds(spec.durationMs + 2500);
        _rescueTimer.IsRepeating = false;
        _rescueTimer.Tick += (_, _) =>
        {
            if (_closing) return;
            StartPanel.IsHitTestVisible = true;
            if (StartPanel.Opacity < 0.9)
            {
                Log.Write("Intro: Der Start-Knopf ist nicht erschienen, zeige das fertige Bild.");
                ShowFinished();
            }
        };

        Loaded += OnLoaded;
        // Ein Klick daneben startet nichts, holt aber die Tastatur zurück.
        PointerPressed += (_, _) => Focus(FocusState.Programmatic);
        KeyDown += (_, e) =>
        {
            e.Handled = true;
            if (e.Key is Windows.System.VirtualKey.Enter or Windows.System.VirtualKey.Space or Windows.System.VirtualKey.Escape
                or Windows.System.VirtualKey.GamepadA)
            {
                Close();
            }
        };
    }

    /// <summary>
    /// Start-Knopf: kurz „Keine Panik“ lesen lassen, dann zerfällt der Knopf in blauen Pixelstaub, dann geht es
    /// zu den Mails. Im seriösen Modus und ohne Animationen geht es ohne Umweg weiter.
    /// </summary>
    private async void Start_Click(object sender, RoutedEventArgs e)
    {
        if (_starting || _closing) return;
        _starting = true;
        ToMail = true;
        if (!Ui.Playful || !Ui.AnimationsEnabled)
        {
            Close();
            return;
        }
        try
        {
            StartLabel.Text = "KEINE PANIK";
            StartArrow.Visibility = Visibility.Collapsed;
            await Task.Delay(750);
            if (_closing) return;
            DustStart();
            await Task.Delay(550);
        }
        catch (Exception ex)
        {
            // Reine Zierde: Klappt sie nicht, geht es trotzdem weiter.
            Log.Write("Intro, Pixelstaub: " + ex.Message);
        }
        Close();
    }

    /// <summary>Der Knopf zerfällt von links nach rechts in kleine blaue und weiße Körner, die nach oben rechts wehen.</summary>
    private void DustStart()
    {
        var box = StartBody.TransformToVisual(StartDust)
            .TransformBounds(new Windows.Foundation.Rect(0, 0, StartBody.ActualWidth, StartBody.ActualHeight));
        var blue = Ui.Brush("#5B8CFF");
        var white = new SolidColorBrush(Microsoft.UI.Colors.White);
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

        StartComet.Visibility = Visibility.Collapsed;
        Animate(StartButton, "Opacity", 1, 0, 0, 180, false);
        for (var i = 0; i < 160; i++)
        {
            var along = _random.NextDouble();
            var size = 1.5 + _random.NextDouble() * 1.6;
            var move = new TranslateTransform();
            var grain = new Rectangle { Width = size, Height = size, Fill = i % 4 == 0 ? white : blue, Opacity = 0, RenderTransform = move };
            Canvas.SetLeft(grain, box.Left + along * box.Width);
            Canvas.SetTop(grain, box.Top + _random.NextDouble() * box.Height);
            StartDust.Children.Add(grain);
            var start = along * 220;
            var length = 550 - start;
            Animate(move, "X", 0, 20 + _random.NextDouble() * 60, start, length, true);
            Animate(move, "Y", 0, -(6 + _random.NextDouble() * 40), start, length, true);
            Animate(grain, "Opacity", 0.95, 0, start, length, false);
        }
        // Das Leuchten atmet in einer eigenen Animation; es verschwindet darum auf einen Schlag.
        StartHalo.Visibility = Visibility.Collapsed;
        board.Begin();
    }

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        Focus(FocusState.Programmatic);
        // Im seriösen Modus steht das Bild still: kein Zahlenrattern, kein Funkeln, der Knopf ist sofort da.
        var animate = Ui.AnimationsEnabled && Ui.Playful;
        try
        {
            AddStars(animate);
        }
        catch (Exception ex)
        {
            Log.Write("Intro, Sterne: " + ex.Message);
        }
        if (animate)
        {
            try
            {
                Show.Begin();
                StartFrames();
                // Der Knopf lässt sich drücken, sobald er zu sehen ist.
                _endTimer.Start();
                // Sicherheitsnetz: Bleibt die Animation aus irgendeinem Grund stehen, erscheint der Knopf trotzdem.
                _rescueTimer.Start();
                StartComets();
                WriteTestState("animated");
                return;
            }
            catch (Exception ex)
            {
                // Das Intro darf nie hängen: Ohne Animation steht sofort das fertige Bild mit dem Start-Knopf.
                Log.Write("Intro, Animation: " + ex);
                WriteTestState("failed");
            }
        }
        else
        {
            WriteTestState("static");
        }
        ShowFinished();
    }

    /// <summary>Das fertige Bild ohne Animation: die 42, der Schriftzug und der Start-Knopf.</summary>
    private void ShowFinished()
    {
        try
        {
            Show.Stop();
        }
        catch
        {
            // lief gar nicht
        }
        StopFrames();
        try
        {
            Frame(9, still: true);
        }
        catch (Exception ex)
        {
            Log.Write("Intro, Standbild: " + ex.Message);
        }
        foreach (var element in new UIElement[] { Ring, Digits, Wordmark, Tagline, StartPanel, StartHint, ModeChoice })
        {
            element.Opacity = 1;
        }
        // Die Moduswahl steht dort, wo sonst die Fußzeile wäre.
        Footer.Opacity = 0;
        StartHalo.Opacity = 0.8;
        BarTrack.Opacity = 0;
        Ring.StrokeDashOffset = 0;
        StartPanel.IsHitTestVisible = true;
    }

    // ---------- Moduswahl (Kai 14.12.2026) ----------

    /// <summary>Wird gerufen, wenn „Performance“ gewählt ist: Die Startseite soll schon darunter stehen.</summary>
    public event Action? Reveal;

    private Storyboard? _modeBreath;

    /// <summary>
    /// Kai 21.12.2026 (wie Android): nur die Worte, der gewählte Modus heller (62 % statt 38 %). Beide atmen sanft
    /// 30 % heller und zurück, 2,6 s je Richtung, endlos. Ohne Animationen stehen sie auf halber Stärke.
    /// </summary>
    private void PaintModes()
    {
        _modeBreath?.Stop();
        var story = new Storyboard();
        void Paint(TextBlock text, bool on)
        {
            var low = on ? 0.62 : 0.38;
            if (!Ui.AnimationsEnabled)
            {
                text.Opacity = low + 0.15;
                return;
            }
            text.Opacity = low;
            var breath = new DoubleAnimation
            {
                From = low,
                To = low + 0.3,
                Duration = TimeSpan.FromMilliseconds(2600),
                AutoReverse = true,
                RepeatBehavior = RepeatBehavior.Forever,
                EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut },
            };
            Storyboard.SetTarget(breath, text);
            Storyboard.SetTargetProperty(breath, "Opacity");
            story.Children.Add(breath);
        }
        Paint(ModePanicText, Ui.Playful);
        Paint(ModePerformanceText, !Ui.Playful);
        if (story.Children.Count > 0)
        {
            _modeBreath = story;
            story.Begin();
        }
    }

    /// <summary>Panik: still einschalten, nur die Wahl blendet aus. Der Start-Knopf bleibt.</summary>
    private void ModePanic_Click(object sender, RoutedEventArgs e)
    {
        if (_closing) return;
        App.Window?.SetPlayful(true, quiet: true);
        PaintModes();
        ModeChoice.IsHitTestVisible = false;
        FadeOut(ModeChoice, 450);
    }

    /// <summary>Performance: still ausschalten, dann zerfällt das Startbild in feinen Pixelstaub über der Startseite.</summary>
    private async void ModePerformance_Click(object sender, RoutedEventArgs e)
    {
        if (_closing || _starting) return;
        _starting = true;
        ToMail = true;
        App.Window?.SetPlayful(false, quiet: true);
        PaintModes();
        if (!Ui.AnimationsEnabled)
        {
            Close();
            return;
        }
        try
        {
            var shot = new Microsoft.UI.Xaml.Media.Imaging.RenderTargetBitmap();
            await shot.RenderAsync(Root);
            _closing = true;
            _endTimer.Stop();
            _rescueTimer.Stop();
            IsHitTestVisible = false;
            DissolveSnapshot(shot);
            Root.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
            Scene.Visibility = Visibility.Collapsed;
            StartHint.Visibility = Visibility.Collapsed;
            _cometTimer?.Stop();
            StopFrames();
            Reveal?.Invoke();
            await Task.Delay(1150);
        }
        catch (Exception ex)
        {
            Log.Write("Intro, Performance-Staub: " + ex.Message);
        }
        _cometTimer?.Stop();
        StopFrames();
        Finished?.Invoke();
    }

    /// <summary>Feiner Pixelstaub: 90 Spalten aus kleinen Stücken des Standbilds, die von links nach rechts wegwehen.</summary>
    private void DissolveSnapshot(Microsoft.UI.Xaml.Media.Imaging.RenderTargetBitmap shot)
    {
        var width = Root.ActualWidth;
        var height = Root.ActualHeight;
        const int columns = 90;
        var cell = width / columns;
        var rows = Math.Max(1, (int)Math.Ceiling(height / cell / 2.5));
        var rowHeight = height / rows;
        var board = new Storyboard();
        void Animate(DependencyObject target, string property, double to, double beginMs, double lengthMs)
        {
            var animation = new DoubleAnimation
            {
                To = to,
                BeginTime = TimeSpan.FromMilliseconds(beginMs),
                Duration = TimeSpan.FromMilliseconds(lengthMs),
                EasingFunction = new CubicEase { EasingMode = EasingMode.EaseIn },
            };
            Storyboard.SetTarget(animation, target);
            Storyboard.SetTargetProperty(animation, property);
            board.Children.Add(animation);
        }
        for (var c = 0; c < columns; c++)
        {
            for (var r = 0; r < rows; r++)
            {
                var move = new TranslateTransform();
                var piece = new Image
                {
                    Source = shot,
                    Width = width,
                    Height = height,
                    Stretch = Stretch.Fill,
                    Clip = new RectangleGeometry { Rect = new Windows.Foundation.Rect(c * cell, r * rowHeight, cell + 0.5, rowHeight + 0.5) },
                    RenderTransform = move,
                };
                SnapshotDust.Children.Add(piece);
                var begin = c * 7.0 + _random.NextDouble() * 220;
                var length = Math.Max(200, 1100 - begin - _random.NextDouble() * 120);
                Animate(move, "X", 10 + _random.NextDouble() * 50, begin, length);
                Animate(move, "Y", -(8 + _random.NextDouble() * 60), begin, length);
                Animate(piece, "Opacity", 0, begin, length);
            }
        }
        board.Begin();
    }

    private static void FadeOut(UIElement element, int ms)
    {
        var fade = new DoubleAnimation { To = 0, Duration = TimeSpan.FromMilliseconds(ms) };
        Storyboard.SetTarget(fade, element);
        Storyboard.SetTargetProperty(fade, "Opacity");
        var board = new Storyboard();
        board.Children.Add(fade);
        board.Begin();
    }

    /// <summary>Für die Klicktests: ob das Intro animiert läuft (nur mit --test-hooks).</summary>
    private static void WriteTestState(string state)
    {
        if (!LaunchOptions.Current.TestHooks) return;
        try
        {
            File.WriteAllText(System.IO.Path.Combine(AppCore.DataDir, "intro-state.txt"), state);
        }
        catch
        {
            // nur eine Testhilfe
        }
    }

    // ---------- Zählwerk, Punkt mit Schweif, zweite Bahn: Bild für Bild, mit denselben Formeln wie auf Android ----------

    private const double CenterX = 720, CenterY = 400, Radius = 175, CellHeight = 168;
    private const int TrailCount = 56, MoonCount = 14, SparkCount = 19;

    /// <summary>Eine Spalte des Zählwerks: drei Ziffern übereinander, je ein Nachzieher und das Aufleuchten beim Einrasten.</summary>
    private sealed class Column
    {
        public int Target;
        public readonly TextBlock[] Main = new TextBlock[3];
        public readonly TextBlock[] Ghost = new TextBlock[3];
        public readonly TranslateTransform[] MainMove = new TranslateTransform[3];
        public readonly TranslateTransform[] GhostMove = new TranslateTransform[3];
        public readonly int[] Shown = { -1, -1, -1 };
        public TextBlock Glow = null!;
    }

    private readonly List<Column> _columns = new();
    private readonly TranslateTransform[] _trail = new TranslateTransform[TrailCount];
    private readonly Ellipse[] _sparks = new Ellipse[SparkCount];
    private readonly CompositeTransform[] _sparkMove = new CompositeTransform[SparkCount];
    private readonly TranslateTransform[] _moon = new TranslateTransform[MoonCount];
    private const int CometCount = 34;
    private readonly TranslateTransform[] _comet = new TranslateTransform[CometCount];
    private readonly TranslateTransform _cometHead = new();
    private readonly TranslateTransform _cometGlow = new();
    private readonly CompositeTransform _dotMove = new();
    private readonly CompositeTransform _dotGlowMove = new();

    /// <summary>Zwischenwert: 0 vor dem Beginn, 1 nach Beginn plus Dauer, dazwischen weich oder gleichmäßig.</summary>
    private static double Phase(double t, double begin, double duration, bool ease = true)
    {
        var x = Math.Clamp((t - begin) / duration, 0, 1);
        return ease ? 1 - Math.Pow(1 - x, 3) : x;
    }

    private static double RollStart(int column) => 0.3 + 0.12 * column;

    private static double RollEnd(int column) => 1.75 + 0.55 * column;

    /// <summary>Weiches Abbremsen mit kleinem Überschwingen, wie ein Zählwerk, das einrastet.</summary>
    private static double EaseOutBack(double x)
    {
        const double c1 = 1.1, c3 = c1 + 1;
        var y = x - 1;
        return 1 + c3 * y * y * y + c1 * y * y;
    }

    /// <summary>Alles, was kreist, startet schnell, wird immer langsamer und steht nach fünf Sekunden; dann verschwindet es.</summary>
    private const double SpinEnd = 5.0;

    /// <summary>0 = Anfang, 1 = steht.</summary>
    private static double Spin(double t, double begin) => Phase(t, begin, SpinEnd - begin);

    /// <summary>Wo der Punkt zur Zeit t auf dem Ring steht: dreieinhalb Runden, erst schnell, dann auslaufend.</summary>
    private static double OrbitAngle(double t) => 3.5 * 2 * Math.PI * Spin(t, 0.5) - Math.PI / 2;

    private static double MoonAngle(double t) => -1.6 * 2 * Math.PI * Spin(t, 1.2);

    private static Ellipse Disc(double diameter, Brush fill, Transform move) => new()
    {
        Width = diameter,
        Height = diameter,
        Margin = new Thickness(-diameter / 2, -diameter / 2, 0, 0),
        Fill = fill,
        RenderTransform = move,
    };

    /// <summary>Legt alle bewegten Teile einmal an; Frame() verschiebt sie danach nur noch.</summary>
    private void BuildMotion(Brush text)
    {
        var font = new FontFamily("ms-appx:///Assets/Fonts/SpaceGrotesk.ttf#Space Grotesk");
        var blue = Ui.ParseColor("#8FB4FF");
        TextBlock Digit(Brush brush, Transform? move) => new()
        {
            FontFamily = font,
            FontSize = 168,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            LineHeight = CellHeight,
            LineStackingStrategy = LineStackingStrategy.BlockLineHeight,
            TextAlignment = TextAlignment.Center,
            Foreground = brush,
            Opacity = 0,
            RenderTransform = move,
        };

        // Breite einer Spalte: die breiteste Ziffer, etwas enger gesetzt.
        var probe = Digit(text, null);
        double widest = 0;
        for (var d = 0; d < 10; d++)
        {
            probe.Text = d.ToString();
            probe.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
            widest = Math.Max(widest, probe.DesiredSize.Width);
        }
        // Ist die Schrift beim Messen noch nicht geladen, hält die Grenze die Spalten trotzdem passend.
        var cell = Math.Clamp(widest * 0.92, 88, 108);
        var answer = _spec.answer;
        var left = (Digits.Width - cell * answer.Length) / 2;
        var glow = new SolidColorBrush(blue);
        for (var c = 0; c < answer.Length; c++)
        {
            var column = new Column { Target = char.IsDigit(answer[c]) ? answer[c] - '0' : 0 };
            void Place(TextBlock block)
            {
                block.Width = cell;
                Canvas.SetLeft(block, left + c * cell);
                Digits.Children.Add(block);
            }
            for (var j = 0; j < 3; j++)
            {
                column.GhostMove[j] = new TranslateTransform();
                column.Ghost[j] = Digit(text, column.GhostMove[j]);
                Place(column.Ghost[j]);
                column.MainMove[j] = new TranslateTransform();
                column.Main[j] = Digit(text, column.MainMove[j]);
                Place(column.Main[j]);
            }
            column.Glow = Digit(glow, null);
            column.Glow.Text = column.Target.ToString();
            Place(column.Glow);
            _columns.Add(column);
        }

        // Kometenschweif: hinten klein und blass, vorn groß und hell.
        for (var i = TrailCount; i >= 1; i--)
        {
            var k = 1 - i / (double)TrailCount;
            _trail[i - 1] = new TranslateTransform();
            Orbit.Children.Add(Disc(2 * (1 + 4.5 * k), new SolidColorBrush(Windows.UI.Color.FromArgb((byte)(255 * 0.6 * k * k), blue.R, blue.G, blue.B)), _trail[i - 1]));
        }
        var white = new SolidColorBrush(Microsoft.UI.Colors.White);
        for (var i = 0; i < SparkCount; i++)
        {
            _sparkMove[i] = new CompositeTransform();
            _sparks[i] = Disc(3.6, white, _sparkMove[i]);
            _sparks[i].RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
            _sparks[i].Opacity = 0;
            Orbit.Children.Add(_sparks[i]);
        }
        var shine = new RadialGradientBrush();
        shine.GradientStops.Add(new GradientStop { Offset = 0, Color = Windows.UI.Color.FromArgb(217, blue.R, blue.G, blue.B) });
        shine.GradientStops.Add(new GradientStop { Offset = 0.5, Color = Windows.UI.Color.FromArgb(64, blue.R, blue.G, blue.B) });
        shine.GradientStops.Add(new GradientStop { Offset = 1, Color = Windows.UI.Color.FromArgb(0, blue.R, blue.G, blue.B) });
        var dotGlow = Disc(60, shine, _dotGlowMove);
        dotGlow.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        Orbit.Children.Add(dotGlow);
        var dot = Disc(11, white, _dotMove);
        dot.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        Orbit.Children.Add(dot);

        // Der Komet am Rand des Start-Knopfs
        var button = Ui.ParseColor("#5B8CFF");
        for (var i = CometCount; i >= 1; i--)
        {
            var k = 1 - i / (double)CometCount;
            _comet[i - 1] = new TranslateTransform();
            StartComet.Children.Add(Disc(2 * (0.6 + 1.6 * k), new SolidColorBrush(Windows.UI.Color.FromArgb((byte)(255 * 0.75 * k * k), button.R, button.G, button.B)), _comet[i - 1]));
        }
        var cometShine = new RadialGradientBrush();
        cometShine.GradientStops.Add(new GradientStop { Offset = 0, Color = Windows.UI.Color.FromArgb(178, button.R, button.G, button.B) });
        cometShine.GradientStops.Add(new GradientStop { Offset = 1, Color = Windows.UI.Color.FromArgb(0, button.R, button.G, button.B) });
        StartComet.Children.Add(Disc(28, cometShine, _cometGlow));
        StartComet.Children.Add(Disc(4.4, white, _cometHead));

        var accent = Ui.ParseColor(_spec.accent);
        for (var i = MoonCount - 1; i >= 0; i--)
        {
            var k = 1 - i / (double)MoonCount;
            _moon[i] = new TranslateTransform();
            Moon.Children.Add(Disc(2 * (1.2 + 1.6 * k), new SolidColorBrush(Windows.UI.Color.FromArgb((byte)(255 * 0.55 * k * k), accent.R, accent.G, accent.B)), _moon[i]));
        }

        var burst = new RadialGradientBrush();
        burst.GradientStops.Add(new GradientStop { Offset = 0, Color = Windows.UI.Color.FromArgb(56, blue.R, blue.G, blue.B) });
        burst.GradientStops.Add(new GradientStop { Offset = 1, Color = Windows.UI.Color.FromArgb(0, blue.R, blue.G, blue.B) });
        ShockGlow.Fill = burst;
    }

    private void StartFrames()
    {
        if (_frames) return;
        _frames = true;
        StartComet.Visibility = Visibility.Visible;
        _clock.Restart();
        CompositionTarget.Rendering += OnFrame;
    }

    private void StopFrames()
    {
        if (!_frames) return;
        _frames = false;
        StartComet.Visibility = Visibility.Collapsed;
        CompositionTarget.Rendering -= OnFrame;
    }

    private void OnFrame(object? sender, object e)
    {
        try
        {
            Frame(_clock.Elapsed.TotalSeconds);
        }
        catch (Exception ex)
        {
            // Reine Zierde: Klappt sie nicht, steht das fertige Bild da.
            Log.Write("Intro, Bewegung: " + ex.Message);
            StopFrames();
            if (!_closing) ShowFinished();
        }
    }

    /// <summary>Stellt alle bewegten Teile auf den Stand zur Zeit t (Sekunden seit Beginn).</summary>
    private void Frame(double t, bool still = false)
    {
        // Im Standbild (seriöser Modus) bleibt der Punkt ruhig stehen, sonst verschwindet er nach dem Auslaufen.
        var fade = still ? 0 : Phase(t, SpinEnd + 0.4, 0.8, false);
        var gone = 1 - fade;
        // Das Zählwerk
        var land = RollEnd(_columns.Count - 1);
        var bump = t < land ? 0 : 1 - Phase(t, land, 0.45, false);
        Digits.Opacity = Phase(t, 0.3, 0.5, false);
        DigitsScale.ScaleX = DigitsScale.ScaleY = (0.86 + 0.14 * Phase(t, 0.3, 0.7)) * (1 + 0.07 * bump * bump);
        for (var c = 0; c < _columns.Count; c++)
        {
            var column = _columns[c];
            double total = (3 + 2 * c) * 10 + column.Target;
            double x0 = RollStart(c), x1 = RollEnd(c);
            var x = Math.Clamp((t - x0) / (x1 - x0), 0, 1);
            var pos = total * EaseOutBack(x);
            // Tempo in Ziffern pro Sekunde, für den Nachzieher
            const double step = 0.016;
            var speed = Math.Abs(total * (EaseOutBack(Math.Clamp((t + step - x0) / (x1 - x0), 0, 1)) - EaseOutBack(x))) / step;
            var blur = Math.Clamp(speed / 30, 0, 1);
            var whole = (int)Math.Floor(pos);
            var part = pos - whole;
            for (var j = -1; j <= 1; j++)
            {
                var slot = j + 1;
                var digit = ((whole + j) % 10 + 10) % 10;
                if (column.Shown[slot] != digit)
                {
                    column.Shown[slot] = digit;
                    column.Main[slot].Text = column.Ghost[slot].Text = digit.ToString();
                }
                var y = (j - part) * CellHeight;
                // Je weiter eine Ziffer von der Mitte weg ist, desto blasser: Sie kommt aus dem Nichts.
                var near = Math.Clamp(1 - Math.Abs(y) / (CellHeight * 0.85), 0, 1);
                column.MainMove[slot].Y = y;
                column.Main[slot].Opacity = (1 - 0.6 * blur) * near;
                column.GhostMove[slot].Y = y + CellHeight * 0.12 * blur;
                column.Ghost[slot].Opacity = blur > 0.05 ? 0.25 * blur * near : 0;
            }
            // Kurzes Aufleuchten beim Einrasten
            column.Glow.Opacity = t > x1 && t < x1 + 0.6 ? 0.55 * (1 - (t - x1) / 0.6) : 0;
        }

        // Schockwelle, wenn die letzte Ziffer einrastet
        if (t > land && t < land + 1.1)
        {
            var q = (t - land) / 1.1;
            Shock.Opacity = 0.5 * (1 - q);
            ShockScale.ScaleX = ShockScale.ScaleY = 1 + 0.9 * q;
            Shock.StrokeThickness = (2.5 - 1.5 * q) / (1 + 0.9 * q);
            ShockGlow.Opacity = 1 - q;
        }
        else
        {
            Shock.Opacity = 0;
            ShockGlow.Opacity = 0;
        }

        // Der Begleiter auf der geneigten Bahn, gegenläufig, eine Runde alle 3,4 Sekunden
        Moon.Opacity = Phase(t, 1.2, 1.2, false) * gone;
        for (var i = 0; i < MoonCount; i++)
        {
            var a = MoonAngle(t - i * 0.02);
            _moon[i].X = CenterX + Math.Cos(a) * Radius * 1.32;
            _moon[i].Y = CenterY + Math.Sin(a) * Radius * 0.42;
        }

        // Der Punkt mit Kometenschweif
        Orbit.Opacity = Phase(t, 0.5, 0.5, false) * gone;
        var angle = OrbitAngle(t);
        for (var i = 1; i <= TrailCount; i++)
        {
            // Der Schweif folgt der echten Bahn: schnell lang, langsam kurz, im Stand weg.
            var a = OrbitAngle(t - i * 0.006);
            _trail[i - 1].X = CenterX + Math.Cos(a) * Radius;
            _trail[i - 1].Y = CenterY + Math.Sin(a) * Radius;
        }
        _dotMove.TranslateX = _dotGlowMove.TranslateX = CenterX + Math.Cos(angle) * Radius;
        _dotMove.TranslateY = _dotGlowMove.TranslateY = CenterY + Math.Sin(angle) * Radius;
        // Beim Verschwinden glimmt der Punkt kurz auf und wird dabei kleiner.
        _dotGlowMove.ScaleX = _dotGlowMove.ScaleY = (30 + 26 * fade * (1 - fade) * 4) / 30;
        _dotMove.ScaleX = _dotMove.ScaleY = 1 - 0.6 * fade;

        // Der Komet am Rand des Start-Knopfs: eine Runde in 2,6 Sekunden
        double width = StartBody.ActualWidth, height = StartBody.ActualHeight;
        if (width > height && height > 0)
        {
            var round = height / 2;
            var straight = width - 2 * round;
            var around = 2 * straight + 2 * Math.PI * round;
            void Put(TranslateTransform move, double distance)
            {
                var d = (distance % around + around) % around;
                double px, py;
                if (d < straight)
                {
                    px = round + d;
                    py = 0;
                }
                else if ((d -= straight) < Math.PI * round)
                {
                    var a = -Math.PI / 2 + d / round;
                    px = width - round + Math.Cos(a) * round;
                    py = round + Math.Sin(a) * round;
                }
                else if ((d -= Math.PI * round) < straight)
                {
                    px = width - round - d;
                    py = height;
                }
                else
                {
                    var a = Math.PI / 2 + (d - straight) / round;
                    px = round + Math.Cos(a) * round;
                    py = round + Math.Sin(a) * round;
                }
                move.X = px;
                move.Y = py;
            }
            var head = t % 2.6 / 2.6 * around;
            for (var i = 1; i <= CometCount; i++) Put(_comet[i - 1], head - i * 2.4);
            Put(_cometHead, head);
            Put(_cometGlow, head);
        }

        // Funken lösen sich alle 0,05 Sekunden, leben 0,9 Sekunden und treiben nach außen
        const double every = 0.05;
        var last = (int)(t / every);
        for (var i = 0; i < SparkCount; i++)
        {
            var n = last - i;
            var born = n * every;
            var life = (t - born) / 0.9;
            var bornSpeed = 1 - Math.Clamp((born - 0.5) / (SpinEnd - 0.5), 0, 1);
            if (n < 0 || born < 0.6 || life < 0 || life > 1 || bornSpeed <= 0.05)
            {
                _sparks[i].Opacity = 0;
                continue;
            }
            var jitter = n * 7919 % 100 / 100.0;
            var a = OrbitAngle(born) + (jitter - 0.5) * 0.12;
            var reach = Radius + (6 + 26 * jitter) * life;
            _sparkMove[i].TranslateX = CenterX + Math.Cos(a) * reach;
            _sparkMove[i].TranslateY = CenterY + Math.Sin(a) * reach;
            _sparkMove[i].ScaleX = _sparkMove[i].ScaleY = (0.6 + 1.2 * (1 - life)) / 1.8;
            _sparks[i].Opacity = 0.7 * (1 - life) * bornSpeed;
        }
    }

    /// <summary>Sterne, immer an denselben Stellen; sie funkeln leise.</summary>
    private void AddStars(bool animate)
    {
        long seed = 42;
        double Next()
        {
            seed = seed * 16807 % 2147483647;
            return seed / 2147483647.0;
        }
        var fill = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 0xDD, 0xE6, 0xFF));
        var twinkle = new Storyboard();
        for (var i = 0; i < 420; i++)
        {
            var x = Next() * 4320;
            var y = Next() * 2700;
            var size = Next() < 0.85 ? 1.5 : 2.5;
            var seconds = 2 + Next() * 3;
            var delay = Next() * 3;
            var star = new Ellipse { Width = size, Height = size, Fill = fill, Opacity = animate ? 0.25 : 0.6 };
            Canvas.SetLeft(star, x);
            Canvas.SetTop(star, y);
            Stars.Children.Add(star);
            if (!animate) continue;
            var blink = new DoubleAnimation
            {
                From = 0.25,
                To = 1,
                Duration = TimeSpan.FromSeconds(seconds / 2),
                BeginTime = TimeSpan.FromSeconds(delay / 3),
                AutoReverse = true,
                RepeatBehavior = RepeatBehavior.Forever,
            };
            Storyboard.SetTarget(blink, star);
            Storyboard.SetTargetProperty(blink, "Opacity");
            twinkle.Children.Add(blink);
        }
        if (animate) twinkle.Begin();
    }

    private void Close()
    {
        if (_closing) return;
        _closing = true;
        _endTimer.Stop();
        _rescueTimer.Stop();
        IsHitTestVisible = false;
        if (Ui.AnimationsEnabled)
        {
            Hide.Begin();
        }
        else
        {
            StopFrames();
            Finished?.Invoke();
        }
    }

    private void Hide_Completed(object? sender, object e)
    {
        _cometTimer?.Stop();
        StopFrames();
        Finished?.Invoke();
    }

    /// <summary>Ab und zu zieht eine Sternschnuppe durch den Hintergrund: selten, kurz und zart.</summary>
    private void StartComets()
    {
        _cometTimer = DispatcherQueue.CreateTimer();
        _cometTimer.IsRepeating = false;
        _cometTimer.Interval = TimeSpan.FromMilliseconds(2600);
        _cometTimer.Tick += (_, _) =>
        {
            if (_closing) return;
            try
            {
                FlyComet();
            }
            catch (Exception ex)
            {
                // Reine Zierde: Klappt sie nicht, bleibt der Himmel eben ruhig.
                Log.Write("Intro, Sternschnuppe: " + ex.Message);
                return;
            }
            _cometTimer!.Interval = TimeSpan.FromMilliseconds(_random.Next(4500, 11000));
            _cometTimer.Start();
        };
        _cometTimer.Start();
    }

    private void FlyComet()
    {
        var left = _random.Next(2) == 0; // fliegt nach links unten statt nach rechts unten
        var length = _random.Next(140, 240);
        var dx = _random.Next(380, 620) * (left ? -1 : 1);
        var dy = _random.Next(120, 240);
        var x = left ? _random.Next(700, 1380) : _random.Next(60, 740);
        var y = _random.Next(30, 330);

        // Ein feiner Strich: vorn hell, nach hinten verblassend.
        var tail = new LinearGradientBrush { StartPoint = new Windows.Foundation.Point(0, 0.5), EndPoint = new Windows.Foundation.Point(1, 0.5) };
        tail.GradientStops.Add(new GradientStop { Offset = 0, Color = Windows.UI.Color.FromArgb(0, 190, 215, 255) });
        tail.GradientStops.Add(new GradientStop { Offset = 0.75, Color = Windows.UI.Color.FromArgb(110, 200, 222, 255) });
        tail.GradientStops.Add(new GradientStop { Offset = 1, Color = Windows.UI.Color.FromArgb(255, 255, 255, 255) });
        var move = new TranslateTransform();
        var turn = new RotateTransform { Angle = Math.Atan2(dy, dx) * 180 / Math.PI, CenterX = length, CenterY = 1 };
        var transforms = new TransformGroup();
        transforms.Children.Add(turn);
        transforms.Children.Add(move);
        var comet = new Rectangle
        {
            Width = length,
            Height = 2,
            RadiusX = 1,
            RadiusY = 1,
            Fill = tail,
            Opacity = 0,
            IsHitTestVisible = false,
            RenderTransform = transforms,
        };
        Canvas.SetLeft(comet, x - length);
        Canvas.SetTop(comet, y);
        Stage.Children.Insert(1, comet); // gleich über den Sternen, hinter allem anderen

        var time = TimeSpan.FromMilliseconds(_random.Next(900, 1500));
        var flyX = new DoubleAnimation { From = 0, To = dx, Duration = time };
        Storyboard.SetTarget(flyX, move);
        Storyboard.SetTargetProperty(flyX, "X");
        var flyY = new DoubleAnimation { From = 0, To = dy, Duration = time };
        Storyboard.SetTarget(flyY, move);
        Storyboard.SetTargetProperty(flyY, "Y");
        var glow = new DoubleAnimationUsingKeyFrames();
        glow.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = TimeSpan.Zero, Value = 0 });
        glow.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = time * 0.2, Value = 0.85 });
        glow.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = time * 0.65, Value = 0.7 });
        glow.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = time, Value = 0 });
        Storyboard.SetTarget(glow, comet);
        Storyboard.SetTargetProperty(glow, "Opacity");
        var flight = new Storyboard();
        flight.Children.Add(flyX);
        flight.Children.Add(flyY);
        flight.Children.Add(glow);
        flight.Completed += (_, _) => Stage.Children.Remove(comet);
        flight.Begin();
    }

    /// <summary>Der Rand des Start-Knopfs leuchtet etwas kräftiger, wenn die Maus darüber steht.</summary>
    private void Start_PointerEntered(object sender, PointerRoutedEventArgs e) => StartEdge.Opacity = 1;

    private void Start_PointerExited(object sender, PointerRoutedEventArgs e) => StartEdge.Opacity = 0.75;
}
