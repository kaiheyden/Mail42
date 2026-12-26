using Microsoft.UI.Input;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>Schmaler Griff zwischen zwei Bereichen; zeigt den Pfeil zum Ziehen (links/rechts).</summary>
public sealed class SplitterBar : Grid
{
    public SplitterBar()
    {
        ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.SizeWestEast);
    }

    /// <summary>Waagerechter Griff (Lesebereich unten): Pfeil hoch/runter.</summary>
    public void SetUpDown(bool upDown) =>
        ProtectedCursor = InputSystemCursor.Create(upDown ? InputSystemCursorShape.SizeNorthSouth : InputSystemCursorShape.SizeWestEast);
}
