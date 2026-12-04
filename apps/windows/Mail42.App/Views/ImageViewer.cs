using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Bilder aus Anhängen im Vollbild: schwarzer Grund, vergrößern mit den Knöpfen, mit Strg+Mausrad oder per
/// Doppelklick, bei mehreren Bildern vor und zurück. Esc schließt. Wie unter Android und auf dem Mac.
/// </summary>
public sealed class ImageViewer : UserControl
{
    public sealed record Picture(string Name, ImageSource Source, Func<Task>? Save);

    private readonly IReadOnlyList<Picture> _pictures;
    private readonly ScrollViewer _scroll;
    private readonly Image _image;
    private readonly Grid _stage;
    private readonly TextBlock _title;
    private readonly TextBlock _zoom;
    private readonly Button _previous;
    private readonly Button _next;
    private readonly Button _save;
    private int _index;

    /// <summary>Zeigt den Betrachter über dem Fenster, zu dem <paramref name="root"/> gehört.</summary>
    public static void Show(XamlRoot? root, IReadOnlyList<Picture> pictures, int start)
    {
        try
        {
            if (pictures.Count == 0) return;
            // Im eigenen Fenster einer Mail gibt es keine Fläche zum Darüberlegen: Dann zeigt das Hauptfenster das Bild.
            if (root?.Content is not Grid host)
            {
                if (App.Window?.Content is not Grid main) return;
                host = main;
                App.Window?.Activate();
            }
            var viewer = new ImageViewer(pictures, start);
            Grid.SetRowSpan(viewer, 10);
            Grid.SetColumnSpan(viewer, 10);
            Canvas.SetZIndex(viewer, 80);
            viewer.Closed += () => host.Children.Remove(viewer);
            host.Children.Add(viewer);
            Ui.FadeIn(viewer, 160);
        }
        catch (Exception e)
        {
            Log.Write("Bildbetrachter: " + e);
        }
    }

    /// <summary>Zwei gezeichnete Beispielbilder, für Bildschirmfotos und die automatischen Klicktests.</summary>
    public static void ShowExamples(XamlRoot? root)
    {
        try
        {
            var pictures = new List<Picture>();
            foreach (var (name, hue) in new[] { ("Baustelle-Eingang.jpg", 0), ("Schaltschrank.jpg", 1) })
            {
                const int width = 960, height = 600;
                var bitmap = new Microsoft.UI.Xaml.Media.Imaging.WriteableBitmap(width, height);
                var pixels = new byte[width * height * 4];
                for (var y = 0; y < height; y++)
                {
                    for (var x = 0; x < width; x++)
                    {
                        var i = (y * width + x) * 4;
                        var stripe = (x / 60 + y / 60) % 2 == 0 ? 22 : 0;
                        var r = (byte)Math.Min(255, 40 + x * 190 / width + stripe);
                        var g = (byte)Math.Min(255, 60 + y * 150 / height + stripe);
                        var b = (byte)Math.Min(255, 120 + (width - x) * 110 / width);
                        pixels[i] = hue == 0 ? b : r;      // Blau
                        pixels[i + 1] = g;                 // Grün
                        pixels[i + 2] = hue == 0 ? r : b;  // Rot
                        pixels[i + 3] = 255;
                    }
                }
                using (var stream = System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions.AsStream(bitmap.PixelBuffer))
                {
                    stream.Write(pixels, 0, pixels.Length);
                }
                bitmap.Invalidate();
                pictures.Add(new Picture(name, bitmap, null));
            }
            Show(root, pictures, 0);
        }
        catch (Exception e)
        {
            Log.Write("Bildbetrachter, Beispiel: " + e);
        }
    }

    public event Action? Closed;

    private ImageViewer(IReadOnlyList<Picture> pictures, int start)
    {
        _pictures = pictures;
        _index = Math.Clamp(start, 0, pictures.Count - 1);
        RequestedTheme = ElementTheme.Dark;
        IsTabStop = true;
        AutomationProperties.SetAutomationId(this, "ImageViewer");
        AutomationProperties.SetName(this, "Bild");

        var white = new SolidColorBrush(Microsoft.UI.Colors.White);
        var root = new Grid { Background = new SolidColorBrush(Windows.UI.Color.FromArgb(246, 0, 0, 0)) };
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(42) }); // unter den Fensterknöpfen frei lassen
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        _title = new TextBlock { FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = white, HorizontalAlignment = HorizontalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(60, 0, 60, 6) };
        AutomationProperties.SetAutomationId(_title, "ImageTitle");
        Grid.SetRow(_title, 1);
        root.Children.Add(_title);

        _image = new Image { Stretch = Stretch.Uniform, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        // Die Fläche ist so groß wie der sichtbare Bereich; das Bild sitzt mittig darin.
        _stage = new Grid { Children = { _image } };
        _scroll = new ScrollViewer
        {
            Content = _stage,
            ZoomMode = ZoomMode.Enabled,
            MinZoomFactor = 1,
            MaxZoomFactor = 8,
            HorizontalScrollMode = ScrollMode.Auto,
            VerticalScrollMode = ScrollMode.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        };
        // Das Bild füllt zuerst den Platz aus; vergrößert wird im Rollbereich.
        _scroll.SizeChanged += (_, _) => Fit();
        _scroll.ViewChanged += (_, _) => ShowZoom();
        _scroll.DoubleTapped += (_, e) =>
        {
            e.Handled = true;
            Zoom(_scroll.ZoomFactor > 1.05f ? 1f : 2.5f);
        };
        Grid.SetRow(_scroll, 2);
        root.Children.Add(_scroll);

        _previous = Round("", "Voriges Bild", "ImagePrev");
        _previous.Click += (_, _) => Go(-1);
        _next = Round("", "Nächstes Bild", "ImageNext");
        _next.Click += (_, _) => Go(1);
        var smaller = Round("", "Verkleinern", "ImageZoomOut");
        smaller.Click += (_, _) => Zoom(_scroll.ZoomFactor / 1.5f);
        var larger = Round("", "Vergrößern", "ImageZoomIn");
        larger.Click += (_, _) => Zoom(_scroll.ZoomFactor * 1.5f);
        _zoom = new TextBlock { Text = "100 %", FontSize = 12.5, Foreground = white, VerticalAlignment = VerticalAlignment.Center, MinWidth = 48, TextAlignment = TextAlignment.Center };
        AutomationProperties.SetAutomationId(_zoom, "ImageZoomLabel");
        _save = Round("", "Speichern unter …", "ImageSave");
        _save.Click += async (_, _) =>
        {
            if (_pictures[_index].Save is { } save) await save();
        };
        var close = Round("", "Schließen (Esc)", "ImageClose");
        close.Click += (_, _) => Close();

        var bar = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, HorizontalAlignment = HorizontalAlignment.Center };
        foreach (var element in new FrameworkElement[] { _previous, _next, smaller, _zoom, larger, _save, close }) bar.Children.Add(element);
        var pill = new Border
        {
            Child = bar,
            HorizontalAlignment = HorizontalAlignment.Center,
            Margin = new Thickness(0, 10, 0, 18),
            Padding = new Thickness(10, 6, 10, 6),
            CornerRadius = new CornerRadius(24),
            Background = new SolidColorBrush(Windows.UI.Color.FromArgb(28, 255, 255, 255)),
        };
        Grid.SetRow(pill, 3);
        root.Children.Add(pill);
        Content = root;

        KeyDown += (_, e) =>
        {
            switch (e.Key)
            {
                case Windows.System.VirtualKey.Escape:
                    e.Handled = true;
                    Close();
                    break;
                case Windows.System.VirtualKey.Left:
                    e.Handled = true;
                    Go(-1);
                    break;
                case Windows.System.VirtualKey.Right:
                    e.Handled = true;
                    Go(1);
                    break;
            }
        };
        Loaded += (_, _) =>
        {
            ShowPicture();
            Focus(FocusState.Programmatic);
        };
    }

    private static Button Round(string glyph, string name, string id)
    {
        var button = new Button
        {
            Width = 36,
            Height = 36,
            Padding = new Thickness(0),
            CornerRadius = new CornerRadius(18),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            Content = new FontIcon { Glyph = glyph, FontSize = 14 },
        };
        AutomationProperties.SetAutomationId(button, id);
        AutomationProperties.SetName(button, name);
        ToolTipService.SetToolTip(button, name);
        return button;
    }

    private void Fit()
    {
        if (_scroll.ActualWidth <= 0 || _scroll.ActualHeight <= 0) return;
        _stage.Width = _scroll.ActualWidth;
        _stage.Height = _scroll.ActualHeight;
    }

    private void ShowPicture()
    {
        var picture = _pictures[_index];
        _image.Source = picture.Source;
        _title.Text = _pictures.Count > 1 ? $"{picture.Name} · {_index + 1} von {_pictures.Count}" : picture.Name;
        _previous.Visibility = _next.Visibility = Ui.Visible(_pictures.Count > 1);
        _previous.IsEnabled = _index > 0;
        _next.IsEnabled = _index < _pictures.Count - 1;
        _save.Visibility = Ui.Visible(picture.Save != null);
        Fit();
        _scroll.ChangeView(0, 0, 1f, true);
        ShowZoom();
    }

    private void Go(int step)
    {
        var to = _index + step;
        if (to < 0 || to >= _pictures.Count) return;
        _index = to;
        ShowPicture();
    }

    private void Zoom(float factor)
    {
        factor = Math.Clamp(factor, 1f, 8f);
        // Um die Mitte des sichtbaren Ausschnitts vergrößern.
        var ratio = factor / _scroll.ZoomFactor;
        var x = (_scroll.HorizontalOffset + _scroll.ViewportWidth / 2) * ratio - _scroll.ViewportWidth / 2;
        var y = (_scroll.VerticalOffset + _scroll.ViewportHeight / 2) * ratio - _scroll.ViewportHeight / 2;
        _scroll.ChangeView(Math.Max(0, x), Math.Max(0, y), factor, !Ui.AnimationsEnabled);
        _zoom.Text = $"{Math.Round(factor * 100)} %";
    }

    private void ShowZoom() => _zoom.Text = $"{Math.Round(_scroll.ZoomFactor * 100)} %";

    public void Close() => Closed?.Invoke();
}
