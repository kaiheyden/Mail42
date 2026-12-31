using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Foundation;

namespace Mail42.Views;

/// <summary>Reiht Elemente nebeneinander auf und bricht am Rand in die nächste Zeile um.</summary>
public sealed class WrapPanel : Panel
{
    public double Spacing { get; set; } = 8;

    /// <summary>Das letzte Element füllt den Rest seiner Zeile (z. B. das Eingabefeld hinter den Empfänger-Chips).</summary>
    public bool StretchLast { get; set; }

    protected override Size MeasureOverride(Size availableSize) => Layout(availableSize.Width, arrange: false);

    protected override Size ArrangeOverride(Size finalSize)
    {
        Layout(finalSize.Width, arrange: true);
        return finalSize;
    }

    private Size Layout(double width, bool arrange)
    {
        double x = 0, y = 0, rowHeight = 0, widest = 0;
        for (var i = 0; i < Children.Count; i++)
        {
            var child = Children[i];
            if (!arrange) child.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            var size = child.DesiredSize;
            if (x > 0 && x + size.Width > width)
            {
                x = 0;
                y += rowHeight + Spacing;
                rowHeight = 0;
            }
            var w = StretchLast && i == Children.Count - 1 && !double.IsInfinity(width) ? Math.Max(size.Width, width - x) : size.Width;
            if (arrange) child.Arrange(new Rect(x, y, w, size.Height));
            x += size.Width;
            widest = Math.Max(widest, x);
            x += Spacing;
            rowHeight = Math.Max(rowHeight, size.Height);
        }
        return new Size(double.IsInfinity(width) ? widest : Math.Min(widest, width), y + rowHeight);
    }
}
