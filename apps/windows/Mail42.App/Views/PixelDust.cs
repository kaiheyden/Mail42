using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Shapes;

namespace Mail42.Views;

/// <summary>
/// Pixelstaub: kleine Körnchen, die über einer Fläche entstehen, nach rechts oben treiben und verblassen.
/// Für gelöschte Mails und überall, wo etwas „zerfällt“. Die Körnchen räumen sich selbst wieder weg.
/// </summary>
public static class PixelDust
{
    private static readonly Random Random = new();

    public static void Burst(Canvas canvas, Windows.Foundation.Rect box, Brush color, int grains, double milliseconds)
    {
        if (box.Width <= 0 || box.Height <= 0) return;
        var board = new Storyboard();
        var added = new List<UIElement>();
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

        for (var i = 0; i < grains; i++)
        {
            var along = Random.NextDouble();
            var size = 1.6 + Random.NextDouble() * 1.8;
            var move = new TranslateTransform();
            var grain = new Rectangle { Width = size, Height = size, Fill = color, Opacity = 0, RenderTransform = move };
            Canvas.SetLeft(grain, box.Left + along * box.Width);
            Canvas.SetTop(grain, box.Top + 2 + Random.NextDouble() * Math.Max(1, box.Height - 4));
            canvas.Children.Add(grain);
            added.Add(grain);
            // Links fängt es an, rechts hört es auf: So sieht es aus, als wehe der Staub durch die Zeile.
            var start = along * milliseconds * 0.3;
            var length = milliseconds - start;
            Animate(move, "X", 0, 18 + Random.NextDouble() * 44, start, length, true);
            Animate(move, "Y", 0, -(8 + Random.NextDouble() * 26), start, length, true);
            Animate(grain, "Opacity", 0.85, 0, start, length, false);
        }
        board.Completed += (_, _) =>
        {
            foreach (var grain in added) canvas.Children.Remove(grain);
        };
        board.Begin();
    }
}
