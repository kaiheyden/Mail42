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

    /// <summary>
    /// Panik-Modus (verspielt: bewegtes Intro, Pixelstaub, Spiel hinter der 42, kleine Anspielungen) oder seriöser Modus
    /// (alles davon aus). Gemeinsamer Wert im Kern unter „fun_mode“: „1“ oder „0“, Standard „1“.
    /// </summary>
    public static bool Playful { get; set; } = true;

    public static Visibility AvatarVisibility => ShowAvatars ? Visibility.Visible : Visibility.Collapsed;

    public static Color ParseColor(string hex)
    {
        if (string.IsNullOrEmpty(hex) || hex[0] != '#') return Colors.Transparent;
        var h = hex.Substring(1);
        byte P(int i) => Convert.ToByte(h.Substring(i, 2), 16);
        return h.Length switch
        {
            6 => Color.FromArgb(255, P(0), P(2), P(4)),
            8 => Color.FromArgb(P(0), P(2), P(4), P(6)),
            _ => Colors.Transparent,
        };
    }

    public static SolidColorBrush Brush(string hex) => new(ParseColor(hex));

    /// <summary>Dieselbe Farbe, aber durchscheinend (0 = unsichtbar, 255 = deckend).</summary>
    public static SolidColorBrush Brush(string hex, byte alpha)
    {
        var c = ParseColor(hex);
        return new SolidColorBrush(Color.FromArgb(alpha, c.R, c.G, c.B));
    }

    /// <summary>Kai 13.12.2026: Pro-Einstellung „Animationen aus (für ältere Geräte)“, UiState `animations_off`.</summary>
    public static bool AnimationsOff { get; set; }

    /// <summary>Zeigt Windows selbst Animationen („Animationen anzeigen“ in den Windows-Einstellungen)?</summary>
    public static bool SystemAnimations
    {
        get
        {
            if (LaunchOptions.Current.ForceAnimations) return true;
            try
            {
                return new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;
            }
            catch
            {
                return true;
            }
        }
    }

    /// <summary>Darf Mail42 animieren? Nein, wenn „Animationen aus“ gewählt ist oder Windows keine zeigt.</summary>
    public static bool AnimationsEnabled => !AnimationsOff && SystemAnimations;

    /// <summary>
    /// Weicher Übergang: das Element blendet kurz ein. Ohne Animationen in Windows erscheint es sofort.
    /// </summary>
    public static void FadeIn(UIElement? element, int milliseconds = 170)
    {
        if (element == null) return;
        try
        {
            if (!AnimationsEnabled)
            {
                element.Opacity = 1;
                return;
            }
            var fade = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
            {
                From = 0,
                To = 1,
                Duration = new Duration(TimeSpan.FromMilliseconds(milliseconds)),
                EasingFunction = new Microsoft.UI.Xaml.Media.Animation.CubicEase { EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut },
            };
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(fade, element);
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(fade, "Opacity");
            var board = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
            board.Children.Add(fade);
            board.Begin();
        }
        catch
        {
            element.Opacity = 1;
        }
    }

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
        Mail42.Core.SidebarIcon.Waiting => "\uE823",
        Mail42.Core.SidebarIcon.Category => "\uECCC",
        Mail42.Core.SidebarIcon.Attachment => "\uE723",
        Mail42.Core.SidebarIcon.Scheduled => "\uE916",
        Mail42.Core.SidebarIcon.Calendar => "\uE787",
        Mail42.Core.SidebarIcon.Contacts => "\uE716",
        _ => "\uE8B7",
    };
}
