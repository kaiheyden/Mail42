using System.Numerics;
using System.Runtime.InteropServices.WindowsRuntime;
using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Composition;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace Mail42.Views;

/// <summary>Farben von Deep Thought, auf allen Plattformen gleich.</summary>
internal static class Ember
{
    public static readonly Color Orange = Color.FromArgb(255, 0xFF, 0x7A, 0x1A);
    public static readonly Color Amber = Color.FromArgb(255, 0xFF, 0xB3, 0x47);
    public static readonly Color DeepRed = Color.FromArgb(255, 0xB8, 0x32, 0x1A);

    public static Color With(Color color, double alpha) => Color.FromArgb((byte)Math.Round(Math.Clamp(alpha, 0, 1) * 255), color.R, color.G, color.B);

    public static RadialGradientBrush Radial(params (double Offset, Color Color)[] stops)
    {
        var brush = new RadialGradientBrush
        {
            Center = new Windows.Foundation.Point(0.5, 0.5),
            GradientOrigin = new Windows.Foundation.Point(0.5, 0.5),
            RadiusX = 0.5,
            RadiusY = 0.5,
        };
        foreach (var (offset, color) in stops) brush.GradientStops.Add(new GradientStop { Offset = offset, Color = color });
        return brush;
    }
}

/// <summary>
/// Das Zeichen von Deep Thought: glühender Kern, eine schräge Umlaufbahn mit einem kleinen Gedankenfunken und ein
/// dezenter Halo (feiner Ring, wenig Nebel). Gezeichnet in einem 100er-Raster wie unter Android und auf dem Mac.
/// </summary>
public static class BigThoughtMark
{
    public static FrameworkElement Make(double size)
    {
        // 130er-Fläche, damit der Halo (30 % größer als das Zeichen) nirgends abgeschnitten wird.
        var canvas = new Canvas { Width = 130, Height = 130 };
        Ellipse Circle(double diameter, Brush? fill, Brush? stroke = null, double thickness = 0)
        {
            var e = new Ellipse { Width = diameter, Height = diameter, Fill = fill, Stroke = stroke, StrokeThickness = thickness };
            Canvas.SetLeft(e, 65 - diameter / 2);
            Canvas.SetTop(e, 65 - diameter / 2);
            canvas.Children.Add(e);
            return e;
        }

        var clear = Ember.With(Ember.Orange, 0);
        var halo = Circle(130, Ember.Radial((0, clear), (0.5, Ember.With(Ember.Orange, 0.04)), (0.66, Ember.With(Ember.Amber, 0.13)),
            (0.76, Ember.With(Ember.Orange, 0.05)), (1, clear)));
        var ring = Circle(105, null, new SolidColorBrush(Ember.With(Ember.Amber, 0.18)), 2);
        var glow = Circle(80, Ember.Radial((0, Ember.With(Ember.Orange, 0.35)), (1, clear)));
        var coreScale = new ScaleTransform { CenterX = 21, CenterY = 21 };
        var core = Circle(42, Ember.Radial((0, Color.FromArgb(255, 0xFF, 0xE0, 0xB0)), (0.55, Ember.Orange), (1, Ember.DeepRed)));
        core.RenderTransform = coreScale;

        // Umlaufbahn: eine um 28 Grad gekippte Ellipse.
        const double a = 46, b = 18, tilt = -28 * Math.PI / 180;
        var orbit = new Ellipse
        {
            Width = 2 * a,
            Height = 2 * b,
            Stroke = new SolidColorBrush(Ember.With(Ember.Amber, 0.7)),
            StrokeThickness = 3.2,
            RenderTransform = new RotateTransform { Angle = -28, CenterX = a, CenterY = b },
        };
        Canvas.SetLeft(orbit, 65 - a);
        Canvas.SetTop(orbit, 65 - b);
        canvas.Children.Add(orbit);

        static (double X, double Y) On(double th) =>
            (a * Math.Cos(th) * Math.Cos(tilt) - b * Math.Sin(th) * Math.Sin(tilt), a * Math.Cos(th) * Math.Sin(tilt) + b * Math.Sin(th) * Math.Cos(tilt));

        var sparkMove = new TranslateTransform { X = On(0.6).X, Y = On(0.6).Y };
        var spark = new Ellipse { Width = 10, Height = 10, Fill = new SolidColorBrush(Microsoft.UI.Colors.White), RenderTransform = sparkMove };
        Canvas.SetLeft(spark, 60);
        Canvas.SetTop(spark, 60);
        canvas.Children.Add(spark);

        var view = new Viewbox { Width = size * 1.3, Height = size * 1.3, Margin = new Thickness(-size * 0.15), Child = canvas, IsHitTestVisible = false };

        // Der Funke läuft in 5,2 Sekunden um, Halo und Kern atmen ruhig. Im seriösen Modus steht das Zeichen still.
        Storyboard? board = null;
        view.Loaded += (_, _) =>
        {
            if (board != null || !Ui.AnimationsEnabled || !Ui.Playful) return;
            try
            {
                board = new Storyboard();
                var xs = new DoubleAnimationUsingKeyFrames { Duration = TimeSpan.FromSeconds(5.2), RepeatBehavior = RepeatBehavior.Forever };
                var ys = new DoubleAnimationUsingKeyFrames { Duration = TimeSpan.FromSeconds(5.2), RepeatBehavior = RepeatBehavior.Forever };
                const int steps = 36;
                for (var i = 0; i <= steps; i++)
                {
                    var (x, y) = On(i * 2 * Math.PI / steps);
                    var at = KeyTime.FromTimeSpan(TimeSpan.FromSeconds(5.2 * i / steps));
                    xs.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = at, Value = x });
                    ys.KeyFrames.Add(new LinearDoubleKeyFrame { KeyTime = at, Value = y });
                }
                Storyboard.SetTarget(xs, sparkMove);
                Storyboard.SetTargetProperty(xs, "X");
                Storyboard.SetTarget(ys, sparkMove);
                Storyboard.SetTargetProperty(ys, "Y");
                board.Children.Add(xs);
                board.Children.Add(ys);
                void Breathe(DependencyObject target, string property, double from, double to)
                {
                    var animation = new DoubleAnimation
                    {
                        From = from,
                        To = to,
                        Duration = TimeSpan.FromSeconds(1.6),
                        AutoReverse = true,
                        RepeatBehavior = RepeatBehavior.Forever,
                        EasingFunction = new SineEase { EasingMode = EasingMode.EaseInOut },
                    };
                    Storyboard.SetTarget(animation, target);
                    Storyboard.SetTargetProperty(animation, property);
                    board.Children.Add(animation);
                }
                Breathe(halo, "Opacity", 0.7, 1);
                Breathe(ring, "Opacity", 0.7, 1);
                Breathe(glow, "Opacity", 0.7, 1);
                Breathe(coreScale, "ScaleX", 0.82, 1);
                Breathe(coreScale, "ScaleY", 0.82, 1);
                board.Begin();
            }
            catch (Exception e)
            {
                Log.Write("Deep-Thought-Zeichen: " + e.Message);
            }
        };
        view.Unloaded += (_, _) =>
        {
            board?.Stop();
            board = null;
        };
        return view;
    }
}

/// <summary>
/// Der Nebel um den Schriftzug „Deep Thought“ auf der Startseite: wie um ein schwarzes Loch ein flaches, gekipptes
/// Ringfeld aus weichen Schwaden in Orange und Bernstein, das sich langsam dreht (eine Runde in 26 Sekunden) und
/// leise atmet; innen ein dunkler Kern. Gleiche Formeln wie unter Android. Im seriösen Modus steht der Nebel still.
/// </summary>
public static class BigThoughtMist
{
    public static FrameworkElement Make(double width, double height, bool dark)
    {
        if (!dark) return MakeRing(width, height);
        var canvas = new Canvas { Width = width, Height = height, IsHitTestVisible = false };
        double cx = width / 2, cy = height / 2, rx = width * 0.62, ry = height * 0.95;
        // Im Hellen kräftiger orange und ohne dunklen Kern (Kai, 11.12.2026: wirkte schwärzlich).
        var k = dark ? 1.0 : 1.5;
        Ellipse Oval(double w, double h, Brush fill)
        {
            var e = new Ellipse { Width = w, Height = h, Fill = fill };
            Canvas.SetLeft(e, cx - w / 2);
            Canvas.SetTop(e, cy - h / 2);
            canvas.Children.Add(e);
            return e;
        }
        var black = Microsoft.UI.Colors.Black;
        if (dark) Oval(rx * 1.8, ry * 1.5, Ember.Radial((0, Ember.With(black, 0.65)), (0.55, Ember.With(black, 0.32)), (1, Ember.With(black, 0))));
        var haze = Oval(rx * 2.2, ry * 1.8, Ember.Radial((0, Ember.With(Ember.Orange, 0.06 * k)), (0.5, Ember.With(Ember.Amber, 0.03 * k)), (1, Ember.With(Ember.Orange, 0))));

        const int count = 14;
        var tilt = -8 * Math.PI / 180;
        var puffs = new (Ellipse Shape, TranslateTransform Move, double Size)[count];
        for (var i = 0; i < count; i++)
        {
            var radius = height * (0.55 + 0.25 * ((i * 37) % 5) / 5.0);
            var color = (i % 3) switch { 0 => Ember.Orange, 1 => Ember.Amber, _ => dark ? Ember.DeepRed : Ember.Orange };
            var move = new TranslateTransform();
            var puff = new Ellipse
            {
                Width = radius * 2,
                Height = radius * 2,
                Fill = Ember.Radial((0, Ember.With(color, 0.12 * k)), (1, Ember.With(color, 0))),
                RenderTransform = move,
            };
            Canvas.SetLeft(puff, cx - radius);
            Canvas.SetTop(puff, cy - radius);
            canvas.Children.Add(puff);
            puffs[i] = (puff, move, radius);
        }

        void Place(double spin, double breathe)
        {
            haze.Opacity = breathe;
            for (var i = 0; i < count; i++)
            {
                var angle = (spin + i * (360.0 / count)) * Math.PI / 180;
                var wobble = 1 + 0.12 * Math.Sin((spin * 3 + i * 77) * Math.PI / 180);
                var x = rx * wobble * Math.Cos(angle);
                var y = ry * 0.55 * wobble * Math.Sin(angle);
                puffs[i].Move.X = x * Math.Cos(tilt) - y * Math.Sin(tilt);
                puffs[i].Move.Y = x * Math.Sin(tilt) + y * Math.Cos(tilt);
                // Vorne (unten) heller, hinten (oben) schwächer: wirkt wie eine Scheibe im Raum.
                puffs[i].Shape.Opacity = Math.Clamp(0.55 + 0.45 * Math.Sin(angle), 0.15, 1) * breathe;
            }
        }

        Place(40, 0.9);
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var running = false;
        void Frame(object? sender, object e)
        {
            var t = clock.Elapsed.TotalSeconds;
            Place(40 + t * 360 / 26, 0.875 + 0.125 * Math.Sin(t * 2 * Math.PI / 7.6));
        }
        canvas.Loaded += (_, _) =>
        {
            if (running || !Ui.AnimationsEnabled || !Ui.Playful) return;
            running = true;
            CompositionTarget.Rendering += Frame;
        };
        canvas.Unloaded += (_, _) =>
        {
            if (!running) return;
            running = false;
            CompositionTarget.Rendering -= Frame;
        };
        return canvas;
    }
    /// <summary>
    /// Heller Modus (Kai, 11.12.2026): kein Nebel, sondern ein oranger Kreis um den Schriftzug, der sich wie der Nebel
    /// bewegt: Er atmet leicht, und ein heller Punkt läuft auf ihm um.
    /// </summary>
    private static FrameworkElement MakeRing(double width, double height)
    {
        var canvas = new Canvas { Width = width, Height = height, IsHitTestVisible = false };
        double cx = width / 2, cy = height / 2, rx = width * 0.58, ry = height * 0.72;
        var tilt = -8 * Math.PI / 180;
        var ring = new Ellipse
        {
            Width = rx * 2,
            Height = ry * 2,
            Stroke = new SolidColorBrush(Ember.Orange),
            StrokeThickness = 1.6,
            RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5),
            RenderTransform = new RotateTransform { Angle = -8 },
        };
        Canvas.SetLeft(ring, cx - rx);
        Canvas.SetTop(ring, cy - ry);
        canvas.Children.Add(ring);
        var move = new TranslateTransform();
        var dot = new Ellipse { Width = 6, Height = 6, Fill = new SolidColorBrush(Ember.Orange), RenderTransform = move };
        Canvas.SetLeft(dot, cx - 3);
        Canvas.SetTop(dot, cy - 3);
        canvas.Children.Add(dot);

        void Place(double spin, double breathe)
        {
            ring.Opacity = breathe;
            var angle = spin * Math.PI / 180;
            double x = rx * Math.Cos(angle), y = ry * Math.Sin(angle);
            move.X = x * Math.Cos(tilt) - y * Math.Sin(tilt);
            move.Y = x * Math.Sin(tilt) + y * Math.Cos(tilt);
        }

        Place(40, 0.85);
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var running = false;
        void Frame(object? sender, object e)
        {
            var t = clock.Elapsed.TotalSeconds;
            Place(40 + t * 360 / 9, 0.7 + 0.3 * (0.5 + 0.5 * Math.Sin(t * 2 * Math.PI / 3.8)));
        }
        canvas.Loaded += (_, _) =>
        {
            if (running || !Ui.AnimationsEnabled || !Ui.Playful) return;
            running = true;
            CompositionTarget.Rendering += Frame;
        };
        canvas.Unloaded += (_, _) =>
        {
            if (!running) return;
            running = false;
            CompositionTarget.Rendering -= Frame;
        };
        return canvas;
    }
}

/// <summary>
/// Der ganze Bildschirm zerfällt in Pixelblöcke, die von unten nach oben wegwehen und verglühen (1,25 Sekunden).
/// Dafür wird das Fenster einmal grob gerastert aufgenommen; jeder Block bekommt die Farbe seiner Stelle.
/// </summary>
public static class PixelDissolve
{
    public sealed record Shot(byte[] Pixels, int Columns, int Rows, double Width, double Height);

    public static async Task<Shot?> CaptureAsync(FrameworkElement root)
    {
        try
        {
            if (root.ActualWidth < 50 || root.ActualHeight < 50) return null;
            const int columns = 64;
            var rows = Math.Max(1, (int)Math.Round(root.ActualHeight / (root.ActualWidth / columns)));
            var bitmap = new RenderTargetBitmap();
            await bitmap.RenderAsync(root, columns, rows);
            var pixels = (await bitmap.GetPixelsAsync()).ToArray();
            if (bitmap.PixelWidth <= 0 || bitmap.PixelHeight <= 0 || pixels.Length < bitmap.PixelWidth * bitmap.PixelHeight * 4) return null;
            return new Shot(pixels, bitmap.PixelWidth, bitmap.PixelHeight, root.ActualWidth, root.ActualHeight);
        }
        catch (Exception e)
        {
            Log.Write("Pixelzerfall, Aufnahme: " + e.Message);
            return null;
        }
    }

    /// <summary>Legt die Blöcke über <paramref name="parent"/> und räumt sie nach dem Zerfall wieder weg.</summary>
    public static void Play(Grid parent, Shot shot)
    {
        try
        {
            var host = new Canvas { IsHitTestVisible = false };
            Grid.SetRowSpan(host, 4);
            Grid.SetColumnSpan(host, 4);
            Canvas.SetZIndex(host, 95);
            parent.Children.Add(host);
            var compositor = ElementCompositionPreview.GetElementVisual(host).Compositor;
            var container = compositor.CreateContainerVisual();
            var random = new Random();
            var cellW = (float)(shot.Width / shot.Columns);
            var cellH = (float)(shot.Height / shot.Rows);
            const float total = 1250f;
            var linear = compositor.CreateLinearEasingFunction();
            var brushes = new Dictionary<uint, CompositionColorBrush>();
            for (var row = 0; row < shot.Rows; row++)
            {
                for (var col = 0; col < shot.Columns; col++)
                {
                    var i = (row * shot.Columns + col) * 4;
                    var alpha = shot.Pixels[i + 3];
                    if (alpha < 8) continue;
                    // Die Aufnahme ist BGRA mit vormultipliziertem Alpha.
                    byte Plain(byte v) => (byte)Math.Min(255, v * 255 / alpha);
                    var color = Color.FromArgb(alpha, Plain(shot.Pixels[i + 2]), Plain(shot.Pixels[i + 1]), Plain(shot.Pixels[i]));
                    var key = ((uint)color.A << 24) | ((uint)color.R << 16) | ((uint)color.G << 8) | color.B;
                    if (!brushes.TryGetValue(key, out var brush)) brushes[key] = brush = compositor.CreateColorBrush(color);
                    var sprite = compositor.CreateSpriteVisual();
                    sprite.Brush = brush;
                    sprite.Size = new Vector2(cellW + 0.6f, cellH + 0.6f);
                    sprite.CenterPoint = new Vector3(cellW / 2, cellH / 2, 0);
                    var from = new Vector3(col * cellW, row * cellH, 0);
                    sprite.Offset = from;
                    // Von unten nach oben, mit Zufall, damit es nicht wie ein Vorhang aussieht.
                    var start = (1f - row / (float)shot.Rows) * 0.45f + (float)random.NextDouble() * 0.25f;
                    var delay = TimeSpan.FromMilliseconds(start * total);
                    var length = TimeSpan.FromMilliseconds(0.3f * total);
                    var to = from + new Vector3(((float)random.NextDouble() - 0.5f) * 140f, -(40f + (float)random.NextDouble() * 220f), 0);
                    var move = compositor.CreateVector3KeyFrameAnimation();
                    move.InsertKeyFrame(0, from);
                    move.InsertKeyFrame(1, to, linear);
                    move.Duration = length;
                    move.DelayTime = delay;
                    var fade = compositor.CreateScalarKeyFrameAnimation();
                    fade.InsertKeyFrame(0, 1);
                    fade.InsertKeyFrame(1, 0, linear);
                    fade.Duration = length;
                    fade.DelayTime = delay;
                    var shrink = compositor.CreateVector3KeyFrameAnimation();
                    shrink.InsertKeyFrame(0, Vector3.One);
                    shrink.InsertKeyFrame(1, new Vector3(0.4f, 0.4f, 1), linear);
                    shrink.Duration = length;
                    shrink.DelayTime = delay;
                    sprite.StartAnimation("Offset", move);
                    sprite.StartAnimation("Opacity", fade);
                    sprite.StartAnimation("Scale", shrink);
                    container.Children.InsertAtTop(sprite);
                }
            }
            ElementCompositionPreview.SetElementChildVisual(host, container);
            var timer = parent.DispatcherQueue.CreateTimer();
            timer.Interval = TimeSpan.FromMilliseconds(total + 150);
            timer.IsRepeating = false;
            timer.Tick += (_, _) =>
            {
                ElementCompositionPreview.SetElementChildVisual(host, null);
                parent.Children.Remove(host);
            };
            timer.Start();
        }
        catch (Exception e)
        {
            Log.Write("Pixelzerfall: " + e.Message);
        }
    }
}

/// <summary>
/// Deep Thought: der Vollbild-Chat mit der KI (Claude oder die eigene KI). Schwarzer Grund, in der Mitte ein
/// wabernder orangener Nebel, der beim Nachdenken schneller und heller wird. Mit dem Postfach-Server der Firma kann
/// Deep Thought Mails suchen und lesen; bevor etwas gesendet, gelöscht oder verschoben wird, fragt eine Karte nach.
/// Das Gespräch bleibt bestehen, solange Mail42 läuft.
/// </summary>
public sealed class BigThoughtView : UserControl
{
    private sealed record Turn(bool FromMe, string Text, string Source);

    private static readonly List<Turn> Turns = new();
    private static string _note = string.Empty;
    private static string _error = string.Empty;
    private static (string Action, string Text)? _pending;

    private static readonly string[] Waiting =
    {
        "Deep Thought wartet auf deine Frage.",
        "Deep Thought ist bereit. Frag ruhig.",
        "Stell die Frage. Die Antwort kommt hoffentlich schneller als in siebeneinhalb Millionen Jahren.",
    };
    private static readonly string[] ThinkingLines = { "Deep Thought denkt nach …", "Rechnet …", "Wägt ab …", "Fast so weit …" };

    private readonly Canvas _nebula = new() { IsHitTestVisible = false };
    private readonly StackPanel _talk = new() { Spacing = 14, MaxWidth = 720, HorizontalAlignment = HorizontalAlignment.Stretch };
    private readonly ScrollViewer _scroll;
    private readonly TextBox _input;
    private readonly Button _send;
    private readonly Button _clear;
    private readonly Button _voice;
    private readonly Button _mic;
    private bool _talking;
    private readonly TextBlock _status;
    private readonly TextBlock _noteLabel;
    private readonly StackPanel _cards = new() { Spacing = 8, MaxWidth = 720 };
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer _lineTimer;
    private readonly List<(Ellipse Shape, double[] Seed, int Kind)> _blobs = new();
    private readonly System.Diagnostics.Stopwatch _clock = System.Diagnostics.Stopwatch.StartNew();
    private double _phase;
    private double _lastTick;
    private bool _thinking;
    private int _line;
    private bool _rendering;

    public event Action? Closed;

    /// <summary>Beispielgespräch für Bildschirmfotos (--view=bigthought), mit einer Rückfrage.</summary>
    public static void UseExample()
    {
        Turns.Clear();
        Turns.Add(new Turn(true, "Was ist heute wichtig?", string.Empty));
        Turns.Add(new Turn(false, "Drei Dinge: Anna Schmidt wartet seit gestern auf das Angebot für die Alarmanlage. Die Rechnung von Elektro Meier ist am Freitag fällig. Und morgen um 10 Uhr ist der Termin beim Kunden in Bad Vilbel.", "Beispiel"));
        Turns.Add(new Turn(true, "Schreib Anna, dass das Angebot morgen kommt.", string.Empty));
        Turns.Add(new Turn(false, "Ich habe eine kurze Antwort vorbereitet. Soll ich sie so senden?", "Beispiel"));
        _pending = (string.Empty, "Mail jetzt senden an Anna Schmidt, Betreff „AW: Angebot Alarmanlage“.");
        _note = string.Empty;
        _error = string.Empty;
    }

    public BigThoughtView()
    {
        RequestedTheme = ElementTheme.Dark;
        IsTabStop = true;
        AutomationProperties.SetAutomationId(this, "BigThoughtView");
        AutomationProperties.SetName(this, "Deep Thought");

        var white = Microsoft.UI.Colors.White;
        var root = new Grid { Background = new SolidColorBrush(Color.FromArgb(255, 5, 3, 2)) };
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(42) }); // unter den Fensterknöpfen frei lassen
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        Grid.SetRowSpan(_nebula, 4);
        root.Children.Add(_nebula);

        // Kopf: zurück, Name, wer antwortet, neues Gespräch.
        var back = QuietButton("", "Zurück", "BigThoughtClose");
        back.Click += (_, _) => Close();
        _status = new TextBlock { FontSize = 11, Foreground = new SolidColorBrush(Ember.With(Ember.Amber, 0.75)) };
        AutomationProperties.SetAutomationId(_status, "BigThoughtSource");
        var title = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        title.Children.Add(new TextBlock { Text = "DEEP THOUGHT", FontSize = 13, FontWeight = FontWeights.SemiBold, CharacterSpacing = 220, Foreground = new SolidColorBrush(white) });
        title.Children.Add(_status);
        _clear = QuietButton("", "Neues Gespräch", "BigThoughtClear");
        _clear.Click += (_, _) =>
        {
            Voice.Stop();
            Turns.Clear();
            _pending = null;
            _note = _error = string.Empty;
            Render();
        };
        // Lautsprecher: Deep Thought liest Antworten vor. Spricht er gerade, hält ein Klick ihn an.
        _voice = QuietButton("\uE74F", "Vorlesen an", "BigThoughtVoice");
        _voice.Click += (_, _) =>
        {
            if (Voice.Speaking) Voice.Stop();
            else Voice.On = !Voice.On;
            UpdateVoice();
        };
        Voice.Changed += UpdateVoice;
        Unloaded += (_, _) => Voice.Changed -= UpdateVoice;
        UpdateVoice();
        // Mikrofon: Gespräch. Frage sprechen, Deep Thought antwortet laut und hört danach wieder zu, bis man abbricht.
        _mic = QuietButton("\uE720", "Sprechen", "BigThoughtMic");
        _mic.Click += (_, _) =>
        {
            if (_talking)
            {
                _talking = false;
                Listen.Stop();
                Voice.Stop();
                UpdateMic();
            }
            else
            {
                _ = ListenAsync();
            }
        };
        var head = new Grid { Margin = new Thickness(14, 0, 14, 0), ColumnSpacing = 8 };
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.Children.Add(back);
        Grid.SetColumn(title, 1);
        head.Children.Add(title);
        Grid.SetColumn(_mic, 2);
        head.Children.Add(_mic);
        Grid.SetColumn(_voice, 3);
        head.Children.Add(_voice);
        Grid.SetColumn(_clear, 4);
        head.Children.Add(_clear);
        Grid.SetRow(head, 1);
        root.Children.Add(head);

        _scroll = new ScrollViewer { Content = _talk, Padding = new Thickness(24, 12, 24, 12), VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollMode = ScrollMode.Disabled };
        Grid.SetRow(_scroll, 2);
        root.Children.Add(_scroll);

        // Unten: Hinweis, Rückfrage oder Fehler, darunter das Eingabefeld.
        var bottom = new StackPanel { Margin = new Thickness(24, 4, 24, 22), Spacing = 8 };
        _noteLabel = new TextBlock { FontSize = 12, Foreground = new SolidColorBrush(Ember.With(white, 0.5)), TextWrapping = TextWrapping.Wrap, MaxWidth = 720, HorizontalAlignment = HorizontalAlignment.Center };
        AutomationProperties.SetAutomationId(_noteLabel, "BigThoughtNote");
        bottom.Children.Add(_noteLabel);
        bottom.Children.Add(_cards);

        var clear = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        _input = new TextBox
        {
            PlaceholderText = "Frag Deep Thought …",
            FontSize = 15.5,
            AcceptsReturn = false,
            TextWrapping = TextWrapping.Wrap,
            MaxHeight = 120,
            BorderThickness = new Thickness(0),
            Background = clear,
            Foreground = new SolidColorBrush(white),
            VerticalAlignment = VerticalAlignment.Center,
            Padding = new Thickness(0, 8, 0, 8),
        };
        foreach (var key in new[] { "TextControlBackground", "TextControlBackgroundPointerOver", "TextControlBackgroundFocused", "TextControlBorderBrush", "TextControlBorderBrushPointerOver", "TextControlBorderBrushFocused" })
        {
            _input.Resources[key] = clear;
        }
        AutomationProperties.SetAutomationId(_input, "BigThoughtInput");
        AutomationProperties.SetName(_input, "Frag Deep Thought");
        _input.TextChanged += (_, _) => UpdateSend();
        _input.KeyDown += (_, e) =>
        {
            if (e.Key != Windows.System.VirtualKey.Enter) return;
            e.Handled = true;
            _ = AskAsync();
        };
        _send = new Button
        {
            Width = 42,
            Height = 42,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(21),
            BorderThickness = new Thickness(0),
            Content = new FontIcon { Glyph = "", FontSize = 16 },
        };
        AutomationProperties.SetAutomationId(_send, "BigThoughtSend");
        AutomationProperties.SetName(_send, "Fragen");
        _send.Click += (_, _) => _ = AskAsync();
        var field = new Grid { ColumnSpacing = 8 };
        field.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        field.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        field.Children.Add(_input);
        Grid.SetColumn(_send, 1);
        field.Children.Add(_send);
        bottom.Children.Add(new Border
        {
            MaxWidth = 720,
            CornerRadius = new CornerRadius(26),
            Background = new SolidColorBrush(Ember.With(white, 0.07)),
            BorderBrush = new SolidColorBrush(Ember.With(Ember.Orange, 0.35)),
            BorderThickness = new Thickness(1),
            Padding = new Thickness(18, 5, 6, 5),
            Child = field,
        });
        Grid.SetRow(bottom, 3);
        root.Children.Add(bottom);
        Content = root;

        // Sieben weiche Schwaden und ein heller Kern bilden den Nebel.
        var random = new Random(42);
        var glow = new Ellipse { Fill = Ember.Radial((0, Ember.With(Ember.DeepRed, 0.28)), (1, Ember.With(Ember.DeepRed, 0))) };
        _nebula.Children.Add(glow);
        _blobs.Add((glow, new double[5], -1));
        for (var i = 0; i < 7; i++)
        {
            var color = (i % 3) switch { 0 => Ember.Orange, 1 => Ember.Amber, _ => Ember.DeepRed };
            var seed = Enumerable.Range(0, 5).Select(_ => random.NextDouble()).ToArray();
            var blob = new Ellipse { Fill = Ember.Radial((0, Ember.With(color, 0.30 + seed[4] * 0.25)), (1, Ember.With(color, 0))) };
            _nebula.Children.Add(blob);
            _blobs.Add((blob, seed, i));
        }
        var heart = new Ellipse { Fill = Ember.Radial((0, Ember.With(Color.FromArgb(255, 0xFF, 0xE7, 0xC2), 0.55)), (0.5, Ember.With(Ember.Orange, 0.18)), (1, Ember.With(Ember.Orange, 0))) };
        _nebula.Children.Add(heart);
        _blobs.Add((heart, new double[5], -2));

        _lineTimer = DispatcherQueue.CreateTimer();
        _lineTimer.Interval = TimeSpan.FromMilliseconds(1800);
        _lineTimer.Tick += (_, _) =>
        {
            _line++;
            if (_thinking) Render();
        };

        KeyDown += (_, e) =>
        {
            if (e.Key != Windows.System.VirtualKey.Escape) return;
            e.Handled = true;
            Close();
        };
        Loaded += (_, _) =>
        {
            Render();
            PlaceNebula();
            if (Ui.AnimationsEnabled && !_rendering)
            {
                _rendering = true;
                CompositionTarget.Rendering += OnFrame;
            }
            _input.Focus(FocusState.Programmatic);
        };
        Unloaded += (_, _) => StopFrames();
        SizeChanged += (_, _) => PlaceNebula();
    }

    private static Button QuietButton(string glyph, string name, string id)
    {
        var button = new Button
        {
            Width = 36,
            Height = 36,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(18),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            Content = new FontIcon { Glyph = glyph, FontSize = 14, Foreground = new SolidColorBrush(Ember.With(Microsoft.UI.Colors.White, 0.8)) },
            VerticalAlignment = VerticalAlignment.Center,
        };
        AutomationProperties.SetAutomationId(button, id);
        AutomationProperties.SetName(button, name);
        ToolTipService.SetToolTip(button, name);
        return button;
    }

    /// <summary>Lautsprecher-Zeichen: durchgestrichen = aus, hell = an, orange = spricht gerade.</summary>
    private void UpdateVoice()
    {
        var on = Voice.On;
        var name = Voice.Speaking ? "Vorlesen anhalten" : on ? "Vorlesen aus" : "Vorlesen an";
        _voice.Content = new FontIcon
        {
            Glyph = on ? "\uE767" : "\uE74F",
            FontSize = 15,
            Foreground = new SolidColorBrush(Voice.Speaking ? Ember.Orange : Ember.With(Microsoft.UI.Colors.White, on ? 0.85 : 0.45)),
        };
        AutomationProperties.SetName(_voice, name);
        ToolTipService.SetToolTip(_voice, name);
    }

    private async Task SayAsync(string text)
    {
        var problem = await Voice.SpeakAsync(text);
        if (problem.Length > 0) App.Window?.ShowMessage(problem);
        // Im Gespräch: nach der Antwort wieder zuhören (nicht, solange eine Rückfrage offen ist).
        if (!_talking) return;
        while (Voice.Speaking && _talking) await Task.Delay(200);
        if (_talking && _pending == null)
        {
            await Task.Delay(350);
            if (_talking) await ListenAsync();
        }
    }

    private void UpdateMic()
    {
        var name = _talking ? "Gespräch beenden" : "Sprechen";
        _mic.Content = new FontIcon { Glyph = "\uE720", FontSize = 15, Foreground = new SolidColorBrush(_talking ? Ember.Orange : Ember.With(Microsoft.UI.Colors.White, 0.8)) };
        AutomationProperties.SetName(_mic, name);
        ToolTipService.SetToolTip(_mic, name);
    }

    private async Task ListenAsync()
    {
        if (_thinking || Listen.Busy) return;
        Voice.Stop();
        _talking = true;
        UpdateMic();
        var (text, problem) = await Listen.OnceAsync();
        if (text.Length == 0)
        {
            _talking = false;
            UpdateMic();
            if (problem.Length > 0) App.Window?.ShowMessage(problem);
            return;
        }
        if (!Voice.On)
        {
            Voice.On = true;
            UpdateVoice();
        }
        _input.Text = text;
        await AskAsync();
    }

    private void StopFrames()
    {
        if (!_rendering) return;
        _rendering = false;
        CompositionTarget.Rendering -= OnFrame;
    }

    public void Close()
    {
        _talking = false;
        Listen.Stop();
        Voice.Stop();
        StopFrames();
        _lineTimer.Stop();
        Closed?.Invoke();
    }

    // ---------- Nebel ----------

    private void OnFrame(object? sender, object e)
    {
        var now = _clock.Elapsed.TotalSeconds;
        var step = Math.Min(0.1, now - _lastTick);
        _lastTick = now;
        // Eine Runde dauert 14 Sekunden, beim Nachdenken 5.
        _phase += step * 2 * Math.PI / (_thinking ? 5 : 14);
        PlaceNebula();
    }

    private void PlaceNebula()
    {
        var width = ActualWidth;
        var height = ActualHeight;
        if (width <= 0 || height <= 0) return;
        var empty = Turns.Count == 0;
        // Ohne Gespräch steht der Nebel groß in der Mitte, sonst kleiner oben hinter dem Gespräch.
        var cx = width / 2;
        var cy = empty ? height * 0.44 : 42 + 150;
        var basis = (empty ? Math.Min(Math.Min(width, height), 520) : 300) * 0.34;
        var boost = _thinking ? 1.12 : 1.0;
        var glow = 0.9 + 0.1 * Math.Sin(_clock.Elapsed.TotalSeconds * 2 * Math.PI / (_thinking ? 1.4 : 5.2));
        _nebula.Opacity = glow;
        foreach (var (shape, seed, kind) in _blobs)
        {
            double x = cx, y = cy, r;
            if (kind == -1) r = basis * 2.1;
            else if (kind == -2) r = basis * 0.55 * boost;
            else
            {
                var speed = 1 + (int)(seed[0] * 2);
                var ph = _phase * speed + seed[1] * 6.28;
                var dist = basis * (0.18 + seed[2] * 0.42);
                x = cx + Math.Cos(ph) * dist;
                y = cy + Math.Sin(ph * 0.8 + kind) * dist * 0.75;
                r = basis * (0.55 + seed[3] * 0.55) * boost * (0.92 + 0.08 * Math.Sin(ph * 1.7));
            }
            shape.Width = shape.Height = r * 2;
            Canvas.SetLeft(shape, x - r);
            Canvas.SetTop(shape, y - r);
        }
    }

    // ---------- Gespräch ----------

    private void UpdateSend()
    {
        var can = _input.Text.Trim().Length > 0 && !_thinking;
        _send.IsEnabled = can;
        var fill = new SolidColorBrush(can ? Ember.Orange : Ember.With(Microsoft.UI.Colors.White, 0.08));
        var ink = new SolidColorBrush(can ? Microsoft.UI.Colors.Black : Ember.With(Microsoft.UI.Colors.White, 0.3));
        _send.Background = fill;
        _send.Foreground = ink;
        foreach (var key in new[] { "ButtonBackground", "ButtonBackgroundPointerOver", "ButtonBackgroundPressed", "ButtonBackgroundDisabled" }) _send.Resources[key] = fill;
        foreach (var key in new[] { "ButtonForeground", "ButtonForegroundPointerOver", "ButtonForegroundPressed", "ButtonForegroundDisabled" }) _send.Resources[key] = ink;
    }

    private void Render()
    {
        var white = Microsoft.UI.Colors.White;
        _talk.Children.Clear();
        var index = 0;
        foreach (var turn in Turns)
        {
            if (turn.FromMe)
            {
                var mine = new Border
                {
                    HorizontalAlignment = HorizontalAlignment.Right,
                    MaxWidth = 520,
                    CornerRadius = new CornerRadius(18, 18, 4, 18),
                    Background = new SolidColorBrush(Ember.With(white, 0.10)),
                    Padding = new Thickness(14, 10, 14, 10),
                    Child = new TextBlock { Text = turn.Text, FontSize = 15, Foreground = new SolidColorBrush(white), TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true },
                };
                AutomationProperties.SetAutomationId(mine.Child, "BigThoughtMine" + index);
                _talk.Children.Add(mine);
            }
            else
            {
                var answer = new TextBlock
                {
                    Text = turn.Text,
                    FontSize = 15.5,
                    LineHeight = 23,
                    Foreground = new SolidColorBrush(Color.FromArgb(255, 0xF6, 0xED, 0xE4)),
                    TextWrapping = TextWrapping.Wrap,
                    IsTextSelectionEnabled = true,
                };
                AutomationProperties.SetAutomationId(answer, "BigThoughtAnswer" + index);
                var box = new StackPanel { Spacing = 4 };
                box.Children.Add(answer);
                if (turn.Source.Length > 0)
                {
                    box.Children.Add(new TextBlock { Text = turn.Source, FontSize = 11, Foreground = new SolidColorBrush(Ember.With(Ember.Amber, 0.7)) });
                }
                _talk.Children.Add(new Border
                {
                    CornerRadius = new CornerRadius(14),
                    Background = new SolidColorBrush(Color.FromArgb(90, 0, 0, 0)),
                    Padding = new Thickness(6, 4, 6, 4),
                    Child = box,
                });
            }
            index++;
        }
        if (_thinking)
        {
            var thinking = new TextBlock { Text = ThinkingLines[_line % ThinkingLines.Length], FontSize = 13.5, Foreground = new SolidColorBrush(Ember.Amber) };
            AutomationProperties.SetAutomationId(thinking, "BigThoughtThinking");
            _talk.Children.Add(thinking);
        }

        _clear.Visibility = Ui.Visible(Turns.Count > 0);
        _status.Text = SourceLine();
        _noteLabel.Text = _note;
        _noteLabel.Visibility = Ui.Visible(_note.Length > 0);

        _cards.Children.Clear();
        if (_pending is { } pending) _cards.Children.Add(ConfirmCard(pending.Text));
        if (_error.Length > 0) _cards.Children.Add(ErrorCard(_error));
        if (Turns.Count == 0 && !_thinking && _error.Length == 0)
        {
            var hint = new TextBlock
            {
                Text = Ui.Playful ? Waiting[(int)(DateTimeOffset.Now.ToUnixTimeSeconds() / 60 % Waiting.Length)] : Waiting[0],
                FontSize = 14,
                Foreground = new SolidColorBrush(Ember.With(white, 0.55)),
                HorizontalAlignment = HorizontalAlignment.Center,
                TextWrapping = TextWrapping.Wrap,
                Margin = new Thickness(0, 0, 0, 4),
            };
            AutomationProperties.SetAutomationId(hint, "BigThoughtWaiting");
            _cards.Children.Add(hint);
        }
        UpdateSend();
        PlaceNebula();
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => _scroll.ChangeView(null, _scroll.ScrollableHeight, null));
    }

    private static string SourceLine()
    {
        try
        {
            var settings = AppCore.Engine.Settings();
            if (!settings.aiEnabled) return "KI ist ausgeschaltet";
            var who = settings.aiProvider switch { AiProvider.Local => "Eigene KI", AiProvider.OpenAi => "OpenAI", AiProvider.Gemini => "Gemini", _ => "Claude" };
            return AppCore.Engine.McpSetup().url.Length > 0 && settings.aiProvider == AiProvider.Claude ? who + " · mit Postfach" : who;
        }
        catch
        {
            return string.Empty;
        }
    }

    /// <summary>Rückfrage, bevor Deep Thought etwas sendet, löscht oder verschiebt.</summary>
    private FrameworkElement ConfirmCard(string what)
    {
        var white = Microsoft.UI.Colors.White;
        var yes = Pill("Ja, ausführen", "BigThoughtYes", new SolidColorBrush(Ember.Orange), new SolidColorBrush(Microsoft.UI.Colors.Black), null);
        yes.Click += (_, _) => _ = ConfirmAsync();
        var no = Pill("Nein", "BigThoughtNo", new SolidColorBrush(Microsoft.UI.Colors.Transparent), new SolidColorBrush(white), new SolidColorBrush(Ember.With(white, 0.3)));
        no.Click += (_, _) =>
        {
            _pending = null;
            Turns.Add(new Turn(false, "Gut, ich lasse es. Es wurde nichts gesendet oder geändert.", string.Empty));
            Render();
        };
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Margin = new Thickness(0, 6, 0, 0) };
        buttons.Children.Add(yes);
        buttons.Children.Add(no);
        var panel = new StackPanel { Spacing = 6 };
        panel.Children.Add(new TextBlock { Text = "DEEP THOUGHT FRAGT NACH", FontSize = 11.5, FontWeight = FontWeights.SemiBold, CharacterSpacing = 80, Foreground = new SolidColorBrush(Ember.Amber) });
        var text = new TextBlock { Text = what, FontSize = 15, Foreground = new SolidColorBrush(white), TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(text, "BigThoughtAction");
        panel.Children.Add(text);
        panel.Children.Add(buttons);
        return new Border
        {
            CornerRadius = new CornerRadius(16),
            Background = new SolidColorBrush(Ember.With(white, 0.06)),
            BorderBrush = new SolidColorBrush(Ember.With(Ember.Orange, 0.5)),
            BorderThickness = new Thickness(1),
            Padding = new Thickness(16, 14, 16, 14),
            Child = panel,
        };
    }

    private FrameworkElement ErrorCard(string message)
    {
        var text = new TextBlock { Text = message, FontSize = 13.5, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White), TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(text, "BigThoughtError");
        var setup = new HyperlinkButton { Content = "KI einrichten", Padding = new Thickness(0), Foreground = new SolidColorBrush(Ember.Amber), FontWeight = FontWeights.SemiBold };
        AutomationProperties.SetAutomationId(setup, "BigThoughtSetup");
        setup.Click += (_, _) =>
        {
            Close();
            App.Window?.OpenSettings();
        };
        var panel = new StackPanel { Spacing = 6 };
        panel.Children.Add(text);
        panel.Children.Add(setup);
        return new Border
        {
            CornerRadius = new CornerRadius(12),
            Background = new SolidColorBrush(Ember.With(Ember.DeepRed, 0.22)),
            Padding = new Thickness(14, 12, 14, 12),
            Child = panel,
        };
    }

    private static Button Pill(string label, string id, Brush fill, Brush ink, Brush? edge)
    {
        var button = new Button
        {
            Content = new TextBlock { Text = label, FontSize = 14, FontWeight = FontWeights.SemiBold },
            Padding = new Thickness(18, 8, 18, 9),
            CornerRadius = new CornerRadius(19),
            Background = fill,
            Foreground = ink,
            BorderBrush = edge,
            BorderThickness = new Thickness(edge == null ? 0 : 1),
        };
        foreach (var key in new[] { "ButtonBackground", "ButtonBackgroundPointerOver", "ButtonBackgroundPressed" }) button.Resources[key] = fill;
        foreach (var key in new[] { "ButtonForeground", "ButtonForegroundPointerOver", "ButtonForegroundPressed" }) button.Resources[key] = ink;
        if (edge != null)
        {
            foreach (var key in new[] { "ButtonBorderBrush", "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed" }) button.Resources[key] = edge;
        }
        AutomationProperties.SetAutomationId(button, id);
        AutomationProperties.SetName(button, label);
        return button;
    }

    private void SetThinking(bool on)
    {
        _thinking = on;
        _line = 0;
        if (on) _lineTimer.Start();
        else _lineTimer.Stop();
    }

    private async Task AskAsync()
    {
        var question = _input.Text.Trim();
        if (question.Length == 0 || _thinking) return;
        _input.Text = string.Empty;
        _error = _note = string.Empty;
        _pending = null; // eine neue Frage verwirft eine offene Rückfrage, ausgeführt wird dann nichts
        Turns.Add(new Turn(true, question, string.Empty));
        SetThinking(true);
        Render();
        try
        {
            var turns = Turns.Select(t => new AiChatTurn(t.FromMe, t.Text)).ToList();
            var answer = await AppCore.Run(e => e.AiChat(turns));
            Turns.Add(new Turn(false, answer.text, answer.source));
            _note = answer.note;
            if (answer.action.Length > 0) _pending = (answer.action, answer.actionText);
            if (Voice.On) _ = SayAsync(answer.text);
        }
        catch (Exception ex)
        {
            Log.Write("Deep Thought: " + ex.Message);
            _error = ex.Message;
        }
        SetThinking(false);
        Render();
        _input.Focus(FocusState.Programmatic);
    }

    private async Task ConfirmAsync()
    {
        if (_pending is not { } pending || _thinking) return;
        _pending = null;
        if (pending.Action.Length == 0)
        {
            // Beispielgespräch: Es gibt nichts auszuführen.
            Turns.Add(new Turn(false, "Das ist nur ein Beispiel. Es wurde nichts gesendet.", "Beispiel"));
            Render();
            return;
        }
        SetThinking(true);
        Render();
        try
        {
            var done = await AppCore.Run(e => e.AiConfirm(pending.Action));
            Turns.Add(new Turn(false, done, "Postfach"));
        }
        catch (Exception ex)
        {
            Log.Write("Deep Thought, Ausführen: " + ex.Message);
            _error = ex.Message;
        }
        SetThinking(false);
        Render();
    }
}
