using Mail42.Core;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace Mail42.Services;

/// <summary>
/// Übersetzt die Design-Werte des Kerns (core/src/theme.rs) in WinUI-Ressourcen.
/// Die Mac-App macht dasselbe in SwiftUI, damit beide gleich aussehen.
/// </summary>
public static class ThemeService
{
    public static Theme Light { get; private set; } = null!;
    public static Theme Dark { get; private set; } = null!;
    public static AppSettings Settings { get; private set; } = null!;

    public static void Apply()
    {
        Settings = AppCore.Engine.Settings();
        Light = AppCore.Engine.Theme(false);
        Dark = AppCore.Engine.Theme(true);
        var res = Application.Current.Resources;
        // Unsere Farben hängen als eigenes Wörterbuch hinter den Systemfarben. Nur so gewinnen sie auch dort,
        // wo die Steuerelemente von Windows eigene Einträge mitbringen (gefüllte Knöpfe, Schalter, Auswahl).
        // Jedes Wörterbuch darf nur einmal eingehängt werden, daher zwei getrennte für hell.
        var own = new ResourceDictionary();
        own.ThemeDictionaries["Light"] = Build(Light);
        own.ThemeDictionaries["Default"] = Build(Light);
        own.ThemeDictionaries["Dark"] = Build(Dark);
        // Die Akzentfarbe von Windows (blau) durch die Textfarbe ersetzen, wie im Leitstand:
        // helle Ansicht nutzt die „Dark“-Stufen, dunkle Ansicht die „Light“-Stufen.
        var onLight = Ui.ParseColor(Light.colors.accent);
        var onDark = Ui.ParseColor(Dark.colors.accent);
        own["SystemAccentColor"] = onLight;
        foreach (var step in new[] { "1", "2", "3" })
        {
            own["SystemAccentColorDark" + step] = onLight;
            own["SystemAccentColorLight" + step] = onDark;
        }
        if (_own != null) res.MergedDictionaries.Remove(_own);
        res.MergedDictionaries.Add(own);
        _own = own;

        var t = Light.typography;
        // Ohne eigene Wahl: Inter, wie im Leitstand. Die Schrift liegt der App bei.
        var font = new FontFamily(string.IsNullOrWhiteSpace(t.fontFamily) ? InterFont : t.fontFamily);
        res["M42Wordmark"] = new FontFamily(JostFont);
        res["M42Font"] = font;
        res["ContentControlThemeFontFamily"] = font;
        res["M42Display"] = t.display;
        res["M42Title"] = t.title;
        res["M42Headline"] = t.headline;
        res["M42Body"] = t.body;
        res["M42Caption"] = t.caption;
        res["ControlContentThemeFontSize"] = t.body;

        // Ausgewählte Zeile nur farbig hinterlegen, ohne den blauen Strich am Rand (Entwurf „Klar“).
        res["ListViewItemSelectionIndicatorVisualEnabled"] = false;

        var m = Light.metrics;
        res["M42RowPadding"] = new Thickness(m.gutter, m.rowPadding, m.gutter, m.rowPadding);
        res["M42Gutter"] = m.gutter;
        res["M42SidebarWidth"] = m.sidebarWidth;
        res["M42ListWidth"] = new GridLength(m.listWidth);
        res["M42AvatarSize"] = m.avatarSize;
        res["M42Radius"] = new CornerRadius(m.cornerRadius);
        res["M42TileRadius"] = new CornerRadius(m.tileRadius);
        res["M42TileMinWidth"] = m.tileMinWidth;
        res["M42TileSpacing"] = m.tileSpacing;
        Ui.ShowAvatars = m.avatarSize > 0;
    }

    private static ResourceDictionary? _own;

    /// <summary>Nur die Einstellungen neu lesen (z. B. nach KI an/aus), ohne Farben neu aufzubauen.</summary>
    public static void ReloadSettings() => Settings = AppCore.Engine.Settings();

    public const string InterFont = "ms-appx:///Assets/Fonts/Inter.ttf#Inter, Segoe UI Variable Text, Segoe UI";

    /// <summary>Nur für die Wortmarke MAIL42 und den Firmennamen.</summary>
    public const string JostFont = "ms-appx:///Assets/Fonts/Jost.ttf#Jost, Century Gothic, Segoe UI";

    public static ElementTheme RequestedTheme => Settings.themeMode switch
    {
        ThemeMode.Light => ElementTheme.Light,
        ThemeMode.Dark => ElementTheme.Dark,
        _ => ElementTheme.Default,
    };

    public static Theme For(ElementTheme actual) => actual == ElementTheme.Dark ? Dark : Light;

    private static ResourceDictionary Build(Theme theme)
    {
        var c = theme.colors;
        var d = new ResourceDictionary();
        void Brush(string key, string hex) => d[key] = new SolidColorBrush(Ui.ParseColor(hex));
        Brush("M42Page", c.page);
        Brush("M42Card", c.card);
        Brush("M42Brand", c.brand);
        Brush("M42OnBrand", c.onBrand);
        Brush("M42Link", c.link);
        Brush("M42Background", c.background);
        Brush("M42Sidebar", c.sidebar);
        Brush("M42List", c.list);
        Brush("M42Surface", c.surface);
        Brush("M42SurfaceHover", c.surfaceHover);
        Brush("M42SurfaceStrong", c.surfaceStrong);
        Brush("M42AiBackground", c.aiBackground);
        Brush("M42Success", c.success);
        Brush("M42SuccessBackground", c.successBackground);
        Brush("M42TextPrimary", c.textPrimary);
        Brush("M42TextSecondary", c.textSecondary);
        Brush("M42TextTertiary", c.textTertiary);
        Brush("M42Separator", c.separator);
        Brush("M42Accent", c.accent);
        Brush("M42OnAccent", c.onAccent);
        Brush("M42Selection", c.selection);
        Brush("M42Hover", c.hover);
        Brush("M42UnreadDot", c.unreadDot);
        Brush("M42Flag", c.flag);
        Brush("M42Danger", c.danger);

        // Systemsteuerelemente an unsere Farben anpassen.
        Brush("NavigationViewExpandedPaneBackground", c.sidebar);
        Brush("NavigationViewDefaultPaneBackground", c.sidebar);
        Brush("NavigationViewTopPaneBackground", c.sidebar);
        Brush("NavigationViewContentBackground", c.background);
        d["NavigationViewContentGridBorderBrush"] = new SolidColorBrush(Colors.Transparent);
        d["NavigationViewContentGridBorderThickness"] = new Thickness(0);
        d["NavigationViewContentGridCornerRadius"] = new CornerRadius(0);
        Brush("ListViewItemBackgroundSelected", c.selection);
        Brush("ListViewItemBackgroundSelectedPointerOver", c.selection);
        Brush("ListViewItemBackgroundSelectedPressed", c.selection);
        Brush("ListViewItemBackgroundPointerOver", c.hover);
        Brush("NavigationViewItemBackgroundSelected", c.selection);
        Brush("NavigationViewItemBackgroundSelectedPointerOver", c.selection);
        Brush("NavigationViewItemBackgroundPointerOver", c.hover);
        Brush("AccentFillColorDefaultBrush", c.accent);
        Brush("AccentFillColorSecondaryBrush", c.textSecondary);
        Brush("AccentFillColorTertiaryBrush", c.textSecondary);
        Brush("NavigationViewSelectionIndicatorForeground", c.textPrimary);
        Brush("TextControlBorderBrushFocused", c.textPrimary);
        // Eingabefelder: ruhige Fläche ohne Rahmen, wie das Suchfeld im Entwurf.
        Brush("TextControlBackground", c.surface);
        Brush("TextControlBackgroundPointerOver", c.surfaceHover);
        Brush("TextControlBackgroundFocused", c.background);
        Brush("TextControlBorderBrush", c.separator);
        Brush("TextControlBorderBrushPointerOver", c.separator);
        Brush("TextControlPlaceholderForeground", c.textSecondary);
        Brush("TextControlPlaceholderForegroundPointerOver", c.textSecondary);
        // Gefüllte Knöpfe in Textfarbe, wie im Leitstand. Rot bleibt dem Wenigen vorbehalten, das zählt.
        Brush("AccentButtonBackground", c.accent);
        Brush("AccentButtonBackgroundPointerOver", c.textSecondary);
        Brush("AccentButtonBackgroundPressed", c.textSecondary);
        Brush("AccentButtonForeground", c.onAccent);
        Brush("AccentButtonForegroundPointerOver", c.onAccent);
        Brush("AccentButtonForegroundPressed", c.onAccent);
        Brush("AccentButtonBorderBrush", c.accent);
        Brush("AccentButtonBorderBrushPointerOver", c.textSecondary);
        Brush("AccentButtonBorderBrushPressed", c.textSecondary);
        Brush("HyperlinkButtonForeground", c.link);
        Brush("HyperlinkButtonForegroundPointerOver", c.textPrimary);
        Brush("HyperlinkButtonForegroundPressed", c.textSecondary);
        Brush("TextOnAccentFillColorPrimaryBrush", c.onAccent);
        Brush("TextOnAccentFillColorSelectedTextBrush", c.onAccent);
        return d;
    }
}
