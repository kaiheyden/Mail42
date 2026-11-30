using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.UI;
using Windows.UI.Text;

namespace Mail42.Services;

/// <summary>Kleine Helfer für die Oberfläche (auch aus x:Bind aufrufbar).</summary>
public static class Ui
{
    public static bool ShowAvatars { get; set; } = true;

    public static Visibility AvatarVisibility => ShowAvatars ? Visibility.Visible : Visibility.Collapsed;

    public static Color ParseColor(string hex)
    {
        if (string.IsNullOrEmpty(hex) || hex[0] != '#') return Colors.Transparent;
        var h = hex.AsSpan(1);
        byte P(int i) => Convert.ToByte(h.Slice(i, 2).ToString(), 16);
        return h.Length switch
        {
            6 => Color.FromArgb(255, P(0), P(2), P(4)),
            8 => Color.FromArgb(P(0), P(2), P(4), P(6)),
            _ => Colors.Transparent,
        };
    }

    public static SolidColorBrush Brush(string hex) => new(ParseColor(hex));

    public static Visibility Visible(bool value) => value ? Visibility.Visible : Visibility.Collapsed;

    public static Visibility VisibleIfText(string? value) => string.IsNullOrWhiteSpace(value) ? Visibility.Collapsed : Visibility.Visible;

    public static FontWeight Weight(bool strong) => strong ? FontWeights.SemiBold : FontWeights.Normal;

    public static double Opacity(bool visible) => visible ? 1.0 : 0.0;

    /// <summary>Symbol (Segoe Fluent Icons) für die Seitenleisten-Symbole des Kerns.</summary>
    public static string Glyph(Mail42.Core.SidebarIcon icon) => icon switch
    {
        Mail42.Core.SidebarIcon.Home => "\uE80F",
        Mail42.Core.SidebarIcon.Inbox => "\uE715",
        Mail42.Core.SidebarIcon.Flagged => "\uE7C1",
        Mail42.Core.SidebarIcon.Unread => "\uE91F",
        Mail42.Core.SidebarIcon.Sent => "\uE724",
        Mail42.Core.SidebarIcon.Drafts => "\uE70B",
        Mail42.Core.SidebarIcon.Archive => "\uE7B8",
        Mail42.Core.SidebarIcon.Trash => "\uE74D",
        Mail42.Core.SidebarIcon.Junk => "\uE730",
        Mail42.Core.SidebarIcon.Account => "\uE77B",
        _ => "\uE8B7",
    };
}
