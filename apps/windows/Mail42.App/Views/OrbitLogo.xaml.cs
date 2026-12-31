using System.Numerics;
using Mail42.Services;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

public enum OrbitState
{
    /// <summary>Punkt steht oben und ist grau.</summary>
    Idle,
    /// <summary>Punkt kreist in der Akzentfarbe.</summary>
    Busy,
    /// <summary>Ring orange, keine Drehung.</summary>
    Error,
}

/// <summary>
/// Kleines Logo in der Titelleiste, das zeigt, ob Mail42 gerade arbeitet.
/// Die Drehung läuft im Compositor, das Fenster bleibt dabei frei.
/// </summary>
public sealed partial class OrbitLogo : UserControl
{
    private OrbitState _state = OrbitState.Idle;

    public OrbitLogo()
    {
        InitializeComponent();
        ActualThemeChanged += (_, _) => Apply();
    }

    public OrbitState State
    {
        get => _state;
        set
        {
            if (_state == value) return;
            _state = value;
            Apply();
        }
    }

    /// <summary>Das leichte rote Glühen beim Abruf (auf allen Plattformen dieselbe Farbe).</summary>
    private const string Glow = "#FF453A";

    private void Apply()
    {
        var colors = ThemeService.For(ActualTheme).colors;
        var busy = _state == OrbitState.Busy;
        Ring.Stroke = Ui.Brush(busy ? Glow : _state == OrbitState.Error ? colors.flag : colors.surfaceStrong);
        // Beim Abruf hat der Ring eine kleine Lücke, damit man die Drehung sieht (Längen in Vielfachen der Strichstärke).
        Ring.StrokeDashArray = busy ? new DoubleCollection { 35.5, 3.2 } : null;
        Dot.Fill = Ui.Brush(_state switch
        {
            OrbitState.Busy => Glow,
            OrbitState.Error => colors.flag,
            _ => colors.textTertiary,
        });

        var visual = ElementCompositionPreview.GetElementVisual(Orbit);
        visual.StopAnimation("RotationAngleInDegrees");
        visual.RotationAngleInDegrees = 0;
        ShowGlow(busy);
        if (!busy || !Ui.AnimationsEnabled) return;

        visual.CenterPoint = new Vector3(10, 10, 0);
        var compositor = visual.Compositor;
        var turn = compositor.CreateScalarKeyFrameAnimation();
        turn.InsertKeyFrame(0f, 0f);
        turn.InsertKeyFrame(1f, 360f, compositor.CreateLinearEasingFunction());
        turn.Duration = TimeSpan.FromSeconds(1.6);
        turn.IterationBehavior = AnimationIterationBehavior.Forever;
        visual.StartAnimation("RotationAngleInDegrees", turn);
    }

    /// <summary>Weiches rotes Leuchten um den Ring, das im Takt der Drehung leicht pulsiert.</summary>
    private void ShowGlow(bool on)
    {
        try
        {
            if (!on)
            {
                ElementCompositionPreview.SetElementChildVisual(GlowHost, null);
                return;
            }
            var compositor = ElementCompositionPreview.GetElementVisual(GlowHost).Compositor;
            var color = Ui.ParseColor(Glow);
            // Ein roter Ring, weichgezeichnet: Er liegt unter dem eigentlichen Ring und wirkt wie dessen Schein.
            var ring = compositor.CreateEllipseGeometry();
            ring.Center = new Vector2(10, 10);
            ring.Radius = new Vector2(9.25f, 9.25f);
            var shape = compositor.CreateSpriteShape(ring);
            shape.StrokeBrush = compositor.CreateColorBrush(color);
            shape.StrokeThickness = 2.5f;
            var drawn = compositor.CreateShapeVisual();
            drawn.Size = new Vector2(20, 20);
            drawn.Shapes.Add(shape);
            var surface = compositor.CreateVisualSurface();
            surface.SourceVisual = drawn;
            surface.SourceSize = new Vector2(20, 20);
            var shadow = compositor.CreateDropShadow();
            shadow.BlurRadius = 5;
            shadow.Offset = Vector3.Zero;
            shadow.Color = color;
            shadow.Opacity = 0.6f;
            shadow.Mask = compositor.CreateSurfaceBrush(surface);
            var glow = compositor.CreateSpriteVisual();
            glow.Size = new Vector2(20, 20);
            glow.Shadow = shadow;
            ElementCompositionPreview.SetElementChildVisual(GlowHost, glow);
            if (!Ui.AnimationsEnabled) return;
            var pulse = compositor.CreateScalarKeyFrameAnimation();
            pulse.InsertKeyFrame(0f, 0.3f);
            pulse.InsertKeyFrame(0.5f, 0.8f);
            pulse.InsertKeyFrame(1f, 0.3f);
            pulse.Duration = TimeSpan.FromSeconds(1.6);
            pulse.IterationBehavior = AnimationIterationBehavior.Forever;
            shadow.StartAnimation("Opacity", pulse);
        }
        catch (Exception e)
        {
            // Reine Zierde: Ohne Schein dreht sich der Ring trotzdem.
            Log.Write("42-Ring, Leuchten: " + e.Message);
        }
    }
}
