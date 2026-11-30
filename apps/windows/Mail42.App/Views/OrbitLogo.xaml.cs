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

    private void Apply()
    {
        var colors = ThemeService.For(ActualTheme).colors;
        Ring.Stroke = Ui.Brush(_state == OrbitState.Error ? colors.flag : colors.surfaceStrong);
        Dot.Fill = Ui.Brush(_state switch
        {
            OrbitState.Busy => colors.accent,
            OrbitState.Error => colors.flag,
            _ => colors.textTertiary,
        });

        var visual = ElementCompositionPreview.GetElementVisual(Orbit);
        visual.StopAnimation("RotationAngleInDegrees");
        visual.RotationAngleInDegrees = 0;
        if (_state != OrbitState.Busy || !Ui.AnimationsEnabled) return;

        visual.CenterPoint = new Vector3(10, 10, 0);
        var compositor = visual.Compositor;
        var turn = compositor.CreateScalarKeyFrameAnimation();
        turn.InsertKeyFrame(0f, 0f);
        turn.InsertKeyFrame(1f, 360f, compositor.CreateLinearEasingFunction());
        turn.Duration = TimeSpan.FromSeconds(1.6);
        turn.IterationBehavior = AnimationIterationBehavior.Forever;
        visual.StartAnimation("RotationAngleInDegrees", turn);
    }
}
