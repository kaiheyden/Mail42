using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;

namespace Mail42.Views;

/// <summary>
/// Das Zeichen eines Kontos: eigenes Logo, sonst das farbige Zeichen des Anbieters (Google, Microsoft, Strato, Klug),
/// sonst der Anfangsbuchstabe in der Kontofarbe. Immer nur das Zeichen selbst, ohne Kreis oder Fläche dahinter.
/// Welcher Anbieter es ist, entscheidet der Kern (account_brand), auf allen Plattformen gleich.
/// </summary>
public static class BrandMark
{
    /// <summary>Die Leitfarbe eines Anbieters, für Rand und Leuchten der gewählten Kontokarte.</summary>
    public static string Color(string brand, string accountColor) => brand switch
    {
        "google" => "#4285F4",
        "microsoft" => "#00A4EF",
        "strato" => "#FF8800",
        "klug" => "#E30613",
        _ => string.IsNullOrEmpty(accountColor) ? "#8E8E93" : accountColor,
    };

    public static FrameworkElement Make(string brand, string logo, string title, string accountColor, double size)
    {
        try
        {
            if (!string.IsNullOrEmpty(logo) && File.Exists(logo))
            {
                return new Image { Source = new BitmapImage(new Uri(logo)) { DecodePixelWidth = (int)(size * 3) }, Width = size, Height = size };
            }
        }
        catch (Exception e)
        {
            Log.Write("Logo: " + e.Message);
        }
        switch (brand)
        {
            case "google":
                return Scaled(GoogleG(), size);
            case "microsoft":
                return Scaled(MicrosoftSquares(), size);
            case "strato":
                return Letter("S", "#FF8800", size, FontWeights.Black);
            case "klug":
                return Letter("K", "#E30613", size, FontWeights.Black);
            default:
                var trimmed = title.Trim();
                return Letter(trimmed.Length > 0 ? trimmed[..1].ToUpperInvariant() : "?", Color(string.Empty, accountColor), size, FontWeights.SemiBold);
        }
    }

    private static FrameworkElement Scaled(Canvas canvas, double size) => new Viewbox { Width = size, Height = size, Child = canvas };

    private static FrameworkElement Letter(string letter, string color, double size, Windows.UI.Text.FontWeight weight) => new Grid
    {
        Width = size,
        Height = size,
        Children =
        {
            new TextBlock
            {
                Text = letter,
                FontSize = size * 0.92,
                FontWeight = weight,
                Foreground = Ui.Brush(color),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                TextLineBounds = TextLineBounds.Tight,
            },
        },
    };

    private static Microsoft.UI.Xaml.Shapes.Path Arc(string data, string color) => (Microsoft.UI.Xaml.Shapes.Path)Microsoft.UI.Xaml.Markup.XamlReader.Load(
        $"<Path xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' Data='{data}' Stroke='{color}' StrokeThickness='4' />");

    private static Canvas GoogleG()
    {
        var canvas = new Canvas { Width = 20, Height = 20 };
        canvas.Children.Add(Arc("M18,10 A8,8 0 0 1 15.657,15.657", "#4285F4"));
        canvas.Children.Add(Arc("M15.657,15.657 A8,8 0 0 1 4.343,15.657", "#34A853"));
        canvas.Children.Add(Arc("M4.343,15.657 A8,8 0 0 1 2.750,6.619", "#FBBC05"));
        canvas.Children.Add(Arc("M2.750,6.619 A8,8 0 0 1 16.128,4.858", "#EA4335"));
        var bar = new Rectangle { Width = 10, Height = 4, Fill = Ui.Brush("#4285F4") };
        Canvas.SetLeft(bar, 10);
        Canvas.SetTop(bar, 8);
        canvas.Children.Add(bar);
        return canvas;
    }

    private static Canvas MicrosoftSquares()
    {
        var canvas = new Canvas { Width = 20, Height = 20 };
        void Square(double left, double top, string color)
        {
            var square = new Rectangle { Width = 9.2, Height = 9.2, Fill = Ui.Brush(color) };
            Canvas.SetLeft(square, left);
            Canvas.SetTop(square, top);
            canvas.Children.Add(square);
        }
        Square(0, 0, "#F25022");
        Square(10.8, 0, "#7FBA00");
        Square(0, 10.8, "#00A4EF");
        Square(10.8, 10.8, "#FFB900");
        return canvas;
    }
}
