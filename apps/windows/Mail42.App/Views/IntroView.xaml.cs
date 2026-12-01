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
/// Startbildschirm: Sterne, ein Ring, Zahlen rattern und bleiben bei 42 stehen. Danach erscheint der
/// Start-Knopf; das Intro bleibt stehen, bis jemand ihn drückt. Enter, Leertaste oder Esc starten jederzeit.
/// Liegt über dem Fenster, während die App darunter schon lädt, und kostet deshalb keine Startzeit.
/// </summary>
public sealed partial class IntroView : UserControl
{
    private readonly IntroSpec _spec;
    private readonly DispatcherQueueTimer _digitTimer;
    private readonly DispatcherQueueTimer _endTimer;
    private readonly DispatcherQueueTimer _rescueTimer;
    private readonly Random _random = new();
    private int _digitSteps;
    private bool _closing;

    /// <summary>Das Intro ist vorbei: Der Start-Knopf wurde gedrückt.</summary>
    public event Action? Finished;

    public IntroView(IntroSpec spec)
    {
        _spec = spec;
        InitializeComponent();

        Root.Background = Ui.Brush(spec.background);
        var text = Ui.Brush(spec.text);
        var accent = Ui.Brush(spec.accent);
        Digits.Foreground = text;
        Wordmark.Foreground = text;
        Wordmark.Text = spec.wordmark;
        Ring.Stroke = accent;
        Bar.Fill = accent;
        Tagline.Text = spec.tagline;
        Footer.Text = spec.footer;
        StartLabel.Text = spec.startLabel;
        StartHint.Text = spec.startHint;
        // Der Knopf: kräftiger Verlauf in der Akzentfarbe, dahinter ein weiches Leuchten.
        var color = Ui.ParseColor(spec.accent);
        var warm = Windows.UI.Color.FromArgb(255, (byte)Math.Min(255, color.R + 25), (byte)Math.Min(255, color.G + 105), (byte)Math.Min(255, color.B + 50));
        var fill = new LinearGradientBrush { StartPoint = new Windows.Foundation.Point(0, 0), EndPoint = new Windows.Foundation.Point(1, 1) };
        fill.GradientStops.Add(new GradientStop { Offset = 0, Color = color });
        fill.GradientStops.Add(new GradientStop { Offset = 1, Color = warm });
        StartFill.Background = fill;
        StartArrow.Foreground = accent;
        var halo = new RadialGradientBrush();
        halo.GradientStops.Add(new GradientStop { Offset = 0, Color = Windows.UI.Color.FromArgb(150, color.R, color.G, color.B) });
        halo.GradientStops.Add(new GradientStop { Offset = 0.5, Color = Windows.UI.Color.FromArgb(50, color.R, color.G, color.B) });
        halo.GradientStops.Add(new GradientStop { Offset = 1, Color = Windows.UI.Color.FromArgb(0, color.R, color.G, color.B) });
        StartHalo.Fill = halo;
        var none = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        foreach (var key in new[] { "ButtonBackground", "ButtonBackgroundPointerOver", "ButtonBackgroundPressed", "ButtonBorderBrush", "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed" })
        {
            StartButton.Resources[key] = none;
        }

        _digitTimer = DispatcherQueue.CreateTimer();
        _digitTimer.Interval = TimeSpan.FromMilliseconds(50);
        _digitTimer.Tick += (_, _) => NextDigits();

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

    private void Start_Click(object sender, RoutedEventArgs e) => Close();

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        Focus(FocusState.Programmatic);
        var animate = Ui.AnimationsEnabled;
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
                _digitTimer.Start();
                // Der Knopf lässt sich drücken, sobald er zu sehen ist.
                _endTimer.Start();
                // Sicherheitsnetz: Bleibt die Animation aus irgendeinem Grund stehen, erscheint der Knopf trotzdem.
                _rescueTimer.Start();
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
        _digitTimer.Stop();
        Digits.Text = _spec.answer;
        foreach (var element in new UIElement[] { Ring, OrbitDot, Digits, Wordmark, Tagline, Footer, StartPanel, StartHint })
        {
            element.Opacity = 1;
        }
        StartHalo.Opacity = 0.8;
        BarTrack.Opacity = 0;
        Ring.StrokeDashOffset = 0;
        StartPanel.IsHitTestVisible = true;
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

    /// <summary>Gut anderthalb Sekunden rattern zufällige Zahlen, dann steht die Antwort.</summary>
    private void NextDigits()
    {
        if (++_digitSteps > 34)
        {
            Digits.Text = _spec.answer;
            _digitTimer.Stop();
            return;
        }
        Digits.Text = _random.Next(10, 100).ToString();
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
        _digitTimer.Stop();
        IsHitTestVisible = false;
        if (Ui.AnimationsEnabled)
        {
            Hide.Begin();
        }
        else
        {
            Finished?.Invoke();
        }
    }

    private void Hide_Completed(object? sender, object e) => Finished?.Invoke();

    /// <summary>Der Start-Knopf wächst ein wenig, wenn die Maus darüber steht.</summary>
    private void Start_PointerEntered(object sender, PointerRoutedEventArgs e) => StartScale.ScaleX = StartScale.ScaleY = 1.05;

    private void Start_PointerExited(object sender, PointerRoutedEventArgs e) => StartScale.ScaleX = StartScale.ScaleY = 1;
}
