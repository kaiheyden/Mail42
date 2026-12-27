using System.Globalization;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Formatierung beim Schreiben (Kai 13.12.2026: „was man bei einer normalen Textverarbeitung hat“): Schrift, Größe,
/// fett, kursiv, unterstrichen, Farbe, Aufzählung und Links. Das Textfeld ist ein RichEditBox; beim Senden wird
/// daraus schlichtes HTML (Draft.body_html), der reine Text bleibt in Draft.body.
/// </summary>
public sealed partial class ComposeWindow
{
    private static readonly string[] Fonts = { "Segoe UI", "Calibri", "Arial", "Verdana", "Georgia", "Times New Roman", "Courier New" };

    /// <summary>Größen relativ zur normalen Schrift (Faktor), in der Mail als pt bezogen auf 11 pt.</summary>
    /// <summary>Kai 27.12.2026: Schriftgrößen in Punkt wie in Word. Die Mail schreibt in 11 pt.</summary>
    private static readonly int[] Sizes = { 8, 9, 10, 11, 12, 14, 16, 18, 20, 22, 24, 28, 36 };

    private static readonly (string Name, string Hex)[] Palette =
    {
        ("Rot", "#C62828"), ("Orange", "#E8590C"), ("Grün", "#2E7D32"), ("Blau", "#1565C0"), ("Grau", "#6B7280"),
    };

    private string _lastColor = "#C62828";
    private bool _formatSetup;
    private float _baseSize = 11;

    private RichEditTextDocument Doc => Body.Document;

    private void SetupFormatBar()
    {
        if (_formatSetup) return;
        _formatSetup = true;
        foreach (var f in Fonts) FormatFont.Items.Add(new ComboBoxItem { Content = f, FontFamily = new FontFamily(f) });
        foreach (var pt in Sizes) FormatSize.Items.Add(pt.ToString(CultureInfo.InvariantCulture));
        _settingFormat = true;
        FormatFont.SelectedIndex = 0;
        FormatSize.SelectedIndex = Array.IndexOf(Sizes, 11);
        _settingFormat = false;
        try
        {
            _baseSize = Doc.GetDefaultCharacterFormat().Size;
            if (_baseSize <= 0) _baseSize = 11;
        }
        catch
        {
            _baseSize = 11;
        }
        Body.SelectionChanged += (_, _) => ShowSelectionFormat();
        Body.Paste += Body_Paste;
        Body.KeyboardAccelerators.Add(MakeAccelerator(Windows.System.VirtualKey.K, async () => await InsertLinkAsync()));
        // Kai 13.12.2026: kein Feld mit Extras beim Markieren, rechts nur das Nötige.
        Body.SelectionFlyout = null;
        Body.ContextFlyout = SlimEditMenu();
    }

    /// <summary>Schlankes Menü für den Editor: Ausschneiden, Kopieren, Einfügen, Alles markieren, dann Fett, Kursiv, Unterstrichen, Link.</summary>
    private MenuFlyout SlimEditMenu()
    {
        var menu = new MenuFlyout();
        void Add(string text, string id, Action act)
        {
            var item = new MenuFlyoutItem { Text = text };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(item, id);
            item.Click += (_, _) => act();
            menu.Items.Add(item);
        }
        Add("Ausschneiden", "EditCut", () => Doc.Selection.Cut());
        Add("Kopieren", "EditCopy", () => Doc.Selection.Copy());
        Add("Einfügen", "EditPaste", () => Doc.Selection.Paste(0));
        Add("Alles markieren", "EditSelectAll", () => Doc.Selection.SetRange(0, int.MaxValue));
        menu.Items.Add(new MenuFlyoutSeparator());
        Add("Fett", "EditBold", () => Format(cf => cf.Bold = FormatEffect.Toggle));
        Add("Kursiv", "EditItalic", () => Format(cf => cf.Italic = FormatEffect.Toggle));
        Add("Unterstrichen", "EditUnderline", () => Format(cf => cf.Underline = cf.Underline == UnderlineType.None ? UnderlineType.Single : UnderlineType.None));
        Add("Link …", "EditLink", async () => await InsertLinkAsync());
        menu.Opening += (_, _) =>
        {
            var has = Doc.Selection.Length != 0;
            ((MenuFlyoutItem)menu.Items[0]).IsEnabled = has;
            ((MenuFlyoutItem)menu.Items[1]).IsEnabled = has;
        };
        return menu;
    }

    private static Microsoft.UI.Xaml.Input.KeyboardAccelerator MakeAccelerator(Windows.System.VirtualKey key, Action act)
    {
        var a = new Microsoft.UI.Xaml.Input.KeyboardAccelerator { Key = key, Modifiers = Windows.System.VirtualKeyModifiers.Control };
        a.Invoked += (_, e) =>
        {
            e.Handled = true;
            act();
        };
        return a;
    }

    private bool _settingFormat;

    /// <summary>Schrift und Größe der Auswahl oben anzeigen.</summary>
    private void ShowSelectionFormat()
    {
        try
        {
            var cf = Doc.Selection.CharacterFormat;
            _settingFormat = true;
            var font = Array.IndexOf(Fonts, cf.Name);
            FormatFont.SelectedIndex = font >= 0 ? font : 0;
            var points = cf.Size > 0 ? 11 * cf.Size / _baseSize : 11;
            var best = 0;
            for (var i = 1; i < Sizes.Length; i++)
                if (Math.Abs(Sizes[i] - points) < Math.Abs(Sizes[best] - points)) best = i;
            FormatSize.SelectedIndex = best;
        }
        catch
        {
            // Gemischte Auswahl: Anzeige bleibt, wie sie ist.
        }
        finally
        {
            _settingFormat = false;
        }
    }

    // ---------- Text lesen und schreiben ----------

    /// <summary>Der reine Text (Zeilen mit \n getrennt), ohne den Absatz am Ende, den das Feld immer hat.</summary>
    private string BodyText
    {
        get
        {
            Doc.GetText(TextGetOptions.None, out var text);
            text = text.Replace("\r\n", "\n").Replace('\r', '\n').Replace('\v', '\n').Replace("\ufffc", string.Empty);
            return text.EndsWith('\n') ? text[..^1] : text;
        }
    }

    private void SetBodyText(string text) => Doc.SetText(TextSetOptions.None, text.Replace("\r\n", "\n").Replace('\n', '\r'));

    /// <summary>Text an der Schreibmarke einfügen, wie getippt (Strg+Z nimmt ihn wieder heraus).</summary>
    private void InsertAtCursor(string text)
    {
        Body.Focus(FocusState.Programmatic);
        Doc.Selection.TypeText(text.Replace("\r\n", "\n").Replace('\n', '\r'));
    }

    // ---------- Knöpfe ----------

    private void FormatBold_Click(object sender, RoutedEventArgs e) => Format(cf => cf.Bold = FormatEffect.Toggle);

    private void FormatItalic_Click(object sender, RoutedEventArgs e) => Format(cf => cf.Italic = FormatEffect.Toggle);

    private void FormatUnderline_Click(object sender, RoutedEventArgs e) =>
        Format(cf => cf.Underline = cf.Underline == UnderlineType.None ? UnderlineType.Single : UnderlineType.None);

    private void Format(Action<ITextCharacterFormat> change)
    {
        try
        {
            var cf = Doc.Selection.CharacterFormat;
            change(cf);
            Doc.Selection.CharacterFormat = cf;
        }
        catch (Exception ex)
        {
            Log.Write("Formatieren: " + ex.Message);
        }
        Body.Focus(FocusState.Programmatic);
    }

    private void FormatFont_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_settingFormat || FormatFont.SelectedIndex < 0) return;
        var name = Fonts[FormatFont.SelectedIndex];
        Format(cf => cf.Name = name);
    }

    private void FormatSize_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_settingFormat || FormatSize.SelectedIndex < 0) return;
        var size = _baseSize * Sizes[FormatSize.SelectedIndex] / 11f;
        Format(cf => cf.Size = size);
    }

    private void FormatColor_Click(object sender, RoutedEventArgs e)
    {
        var flyout = new Flyout();
        var panel = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        foreach (var (name, hex) in Palette)
        {
            var swatch = new Button
            {
                Width = 28,
                Height = 28,
                Padding = new Thickness(0),
                CornerRadius = new CornerRadius(14),
                Background = Ui.Brush(hex),
                BorderThickness = new Thickness(0),
                AllowFocusOnInteraction = false,
            };
            AutomationProperties.SetName(swatch, name);
            AutomationProperties.SetAutomationId(swatch, "FormatColor" + name);
            ToolTipService.SetToolTip(swatch, name);
            swatch.Click += (_, _) =>
            {
                flyout.Hide();
                _lastColor = hex;
                FormatColorSwatch.Background = Ui.Brush(hex);
                var color = Ui.ParseColor(hex);
                Format(cf => cf.ForegroundColor = color);
            };
            panel.Children.Add(swatch);
        }
        var auto = new Button { Content = "Automatisch", Height = 28, Padding = new Thickness(10, 0, 10, 0), AllowFocusOnInteraction = false };
        AutomationProperties.SetAutomationId(auto, "FormatColorAuto");
        auto.Click += (_, _) =>
        {
            flyout.Hide();
            try
            {
                var standard = Doc.GetDefaultCharacterFormat().ForegroundColor;
                Format(cf => cf.ForegroundColor = standard);
                FormatColorSwatch.Background = Ui.Brush(ThemeService.For(Root.ActualTheme).colors.textPrimary);
            }
            catch (Exception ex)
            {
                Log.Write("Farbe zurück: " + ex.Message);
            }
        };
        panel.Children.Add(auto);
        flyout.Content = panel;
        flyout.ShowAt(FormatColor);
    }

    private void FormatList_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var pf = Doc.Selection.ParagraphFormat;
            pf.ListType = pf.ListType == MarkerType.Bullet ? MarkerType.None : MarkerType.Bullet;
            Doc.Selection.ParagraphFormat = pf;
        }
        catch (Exception ex)
        {
            Log.Write("Aufzählung: " + ex.Message);
        }
        Body.Focus(FocusState.Programmatic);
    }

    private void FormatClear_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var standard = Doc.GetDefaultCharacterFormat();
            Doc.Selection.CharacterFormat = standard;
            var pf = Doc.Selection.ParagraphFormat;
            pf.ListType = MarkerType.None;
            Doc.Selection.ParagraphFormat = pf;
            if (Doc.Selection.Link.Length > 0) Doc.Selection.Link = string.Empty;
        }
        catch (Exception ex)
        {
            Log.Write("Formatierung entfernen: " + ex.Message);
        }
        ShowSelectionFormat();
        Body.Focus(FocusState.Programmatic);
    }

    /// <summary>
    /// Kai 27.12.2026: Eingefügter Text aus Word, Webseiten oder anderen Mails bringt eigene Schriften, Größen, Farben und
    /// Absätze mit fester Breite mit. Nach dem Einfügen bleibt nur Fett, Kursiv, Unterstrichen und Links; der Rest wird
    /// zur Schrift der Mail, und Absätze laufen über die volle Breite.
    /// </summary>
    private void Body_Paste(object sender, TextControlPasteEventArgs e)
    {
        var start = Doc.Selection.StartPosition;
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => CleanPasted(start, Doc.Selection.EndPosition));
    }

    private void CleanPasted(int start, int end)
    {
        if (end <= start) return;
        try
        {
            var range = Doc.GetRange(start, end);
            var standard = Doc.GetDefaultCharacterFormat();
            var cf = range.CharacterFormat;
            cf.Name = standard.Name;
            cf.Size = standard.Size;
            cf.ForegroundColor = standard.ForegroundColor;
            cf.BackgroundColor = standard.BackgroundColor;
            range.CharacterFormat = cf;
            var pf = range.ParagraphFormat;
            pf.SetIndents(0, 0, 0);
            pf.Alignment = ParagraphAlignment.Left;
            range.ParagraphFormat = pf;
        }
        catch (Exception ex)
        {
            Log.Write("Eingefügten Text bereinigen: " + ex.Message);
        }
        ShowSelectionFormat();
    }

    private async void FormatLink_Click(object sender, RoutedEventArgs e) => await InsertLinkAsync();

    /// <summary>Link einfügen: Text (vorbelegt mit der Auswahl) und Adresse.</summary>
    private async Task InsertLinkAsync()
    {
        try
        {
            var selection = Doc.Selection;
            int start = selection.StartPosition, end = selection.EndPosition;
            var selected = selection.Text.Replace("\r", " ").Trim();
            var text = new TextBox { Header = "Text", Text = selected, PlaceholderText = "z. B. Unsere Preisliste" };
            AutomationProperties.SetAutomationId(text, "LinkText");
            var url = new TextBox { Header = "Adresse", PlaceholderText = "https://…" };
            AutomationProperties.SetAutomationId(url, "LinkUrl");
            if (LooksLikeUrl(selected)) url.Text = selected;
            var panel = new StackPanel { Spacing = 12, Width = 380 };
            panel.Children.Add(text);
            panel.Children.Add(url);
            var dialog = new ContentDialog
            {
                XamlRoot = Root.XamlRoot,
                RequestedTheme = Root.ActualTheme,
                Title = "Link einfügen",
                Content = panel,
                PrimaryButtonText = "Einfügen",
                CloseButtonText = "Abbrechen",
                DefaultButton = ContentDialogButton.Primary,
            };
            dialog.Opened += (_, _) => (selected.Length > 0 ? url : text).Focus(FocusState.Programmatic);
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            var address = NormalizeUrl(url.Text);
            if (address.Length == 0) return;
            var label = text.Text.Trim().Length > 0 ? text.Text.Trim() : address;
            var range = Doc.GetRange(start, end);
            if (range.Text.Replace("\r", " ").Trim() != label) range.Text = label;
            range.SetRange(start, start + label.Length);
            range.Link = "\"" + address.Replace("\"", "%22") + "\"";
            Doc.Selection.SetRange(start + label.Length, start + label.Length);
            Body.Focus(FocusState.Programmatic);
        }
        catch (Exception ex)
        {
            Log.Write("Link einfügen: " + ex);
            ShowError(ex.Message);
        }
    }

    private static bool LooksLikeUrl(string s) =>
        s.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || s.StartsWith("https://", StringComparison.OrdinalIgnoreCase)
        || s.StartsWith("www.", StringComparison.OrdinalIgnoreCase);

    private static string NormalizeUrl(string raw)
    {
        var s = raw.Trim();
        if (s.Length == 0) return s;
        if (s.Contains("://") || s.StartsWith("mailto:", StringComparison.OrdinalIgnoreCase) || s.StartsWith("tel:", StringComparison.OrdinalIgnoreCase)) return s;
        if (s.Contains('@') && !s.Contains('/')) return "mailto:" + s;
        return "https://" + s;
    }

    // ---------- HTML für die Mail ----------

    /// <summary>
    /// Der Text als schlichtes HTML. Leer, wenn nichts formatiert ist: Dann geht die Mail wie bisher aus dem reinen
    /// Text raus. Farben, Schriften und Größen zählen nur, wenn sie aus der Leiste stammen (nicht die Farbe des
    /// dunklen Modus).
    /// </summary>
    private string BodyHtml()
    {
        try
        {
            return BuildHtml();
        }
        catch (Exception ex)
        {
            Log.Write("Formatierung als HTML: " + ex);
            return string.Empty;
        }
    }

    private string BuildHtml()
    {
        var doc = Doc;
        doc.GetText(TextGetOptions.None, out var all);
        var end = all.Length;
        var standard = doc.GetDefaultCharacterFormat();
        var html = new StringBuilder();
        var formatted = false;
        var inList = false;
        var lineOpen = false;
        var lineItem = false;
        var lineEmpty = true;
        var lineStart = 0;

        void OpenLine(int pos)
        {
            var bullet = false;
            try
            {
                bullet = doc.GetRange(pos, pos).ParagraphFormat.ListType is not (MarkerType.None or MarkerType.Undefined);
            }
            catch
            {
                // ohne Absatzformat: normale Zeile
            }
            lineStart = html.Length;
            if (bullet)
            {
                formatted = true;
                if (!inList) html.Append("<ul>");
                inList = true;
                html.Append("<li>");
            }
            else
            {
                if (inList) html.Append("</ul>");
                inList = false;
                html.Append("<div>");
            }
            lineItem = bullet;
            lineOpen = true;
            lineEmpty = true;
        }

        void CloseLine()
        {
            if (lineEmpty && !lineItem) html.Append("<br>");
            html.Append(lineItem ? "</li>" : "</div>");
            lineOpen = false;
        }

        var pos = 0;
        while (pos < end)
        {
            var range = doc.GetRange(pos, pos);
            range.MoveEnd(TextRangeUnit.CharacterFormat, 1);
            if (range.EndPosition <= pos) range.SetRange(pos, pos + 1);
            var next = Math.Min(range.EndPosition, end);
            var text = all[pos..next];
            var cf = range.CharacterFormat;
            var link = string.Empty;
            try
            {
                link = range.Link.Trim().Trim('"');
            }
            catch
            {
                // kein Link
            }
            var parts = text.Split('\r');
            var at = pos;
            for (var i = 0; i < parts.Length; i++)
            {
                if (!lineOpen) OpenLine(at);
                if (parts[i].Length > 0)
                {
                    var piece = Run(parts[i], cf, standard, link, ref formatted);
                    if (piece.Length > 0) lineEmpty = false;
                    html.Append(piece);
                }
                at += parts[i].Length + 1;
                if (i < parts.Length - 1) CloseLine();
            }
            pos = next;
        }
        // Der Absatz am Ende, den das Feld immer hat, kommt nicht mit.
        if (lineOpen)
        {
            if (lineEmpty) html.Length = lineStart;
            else CloseLine();
        }
        if (inList) html.Append("</ul>");
        return formatted ? html.ToString() : string.Empty;
    }

    private string Run(string text, ITextCharacterFormat cf, ITextCharacterFormat standard, string link, ref bool formatted)
    {
        var body = WebUtility.HtmlEncode(text.Replace("\ufffc", string.Empty)).Replace("\v", "<br>");
        if (body.Length == 0) return string.Empty;
        var style = new List<string>();
        var font = cf.Name;
        if (Array.IndexOf(Fonts, font) > 0 && font != standard.Name) style.Add($"font-family:'{font}'");
        if (cf.Size > 0 && Math.Abs(cf.Size - _baseSize) > 0.4)
            style.Add("font-size:" + Math.Round(11 * cf.Size / _baseSize, 1).ToString(CultureInfo.InvariantCulture) + "pt");
        var hex = $"#{cf.ForegroundColor.R:X2}{cf.ForegroundColor.G:X2}{cf.ForegroundColor.B:X2}";
        var isLink = LooksLikeUrl(link) || link.StartsWith("mailto:", StringComparison.OrdinalIgnoreCase) || link.Contains("://");
        if (!isLink && Palette.Any(c => string.Equals(c.Hex, hex, StringComparison.OrdinalIgnoreCase))) style.Add("color:" + hex.ToLowerInvariant());
        if (style.Count > 0) body = $"<span style=\"{string.Join(";", style)}\">{body}</span>";
        if (cf.Underline != UnderlineType.None && cf.Underline != UnderlineType.Undefined && !isLink) body = $"<u>{body}</u>";
        if (cf.Italic == FormatEffect.On) body = $"<i>{body}</i>";
        if (cf.Bold == FormatEffect.On) body = $"<b>{body}</b>";
        if (isLink) body = $"<a href=\"{WebUtility.HtmlEncode(link)}\">{body}</a>";
        if (style.Count > 0 || isLink || cf.Bold == FormatEffect.On || cf.Italic == FormatEffect.On
            || (cf.Underline != UnderlineType.None && cf.Underline != UnderlineType.Undefined)) formatted = true;
        return body;
    }

    // ---------- HTML eines Entwurfs wieder ins Feld ----------

    private sealed record Span(int Start, int Length, bool Bold, bool Italic, bool Underline, string Font, double Size, string Color, string Link);

    private sealed class State
    {
        public bool Bold, Italic, Underline;
        public string Font = string.Empty, Color = string.Empty, Link = string.Empty;
        public double Size;
        public string Tag = string.Empty;
        public State Copy(string tag) => new()
        {
            Bold = Bold, Italic = Italic, Underline = Underline, Font = Font, Color = Color, Link = Link, Size = Size, Tag = tag,
        };
    }

    /// <summary>Den formatierten Text eines Entwurfs (wie oben erzeugt) wieder ins Feld setzen.</summary>
    private void LoadBodyHtml(string html, string fallback)
    {
        try
        {
            var text = new StringBuilder();
            var spans = new List<Span>();
            var bullets = new List<int>();
            var stack = new Stack<State>();
            stack.Push(new State());
            foreach (Match m in Regex.Matches(html, @"<(/?)([a-zA-Z0-9]+)([^>]*)>|([^<]+)"))
            {
                if (m.Groups[4].Success)
                {
                    var piece = WebUtility.HtmlDecode(m.Groups[4].Value).Replace("\r", string.Empty).Replace("\n", " ");
                    if (piece.Length == 0) continue;
                    var s = stack.Peek();
                    if (s.Bold || s.Italic || s.Underline || s.Font.Length > 0 || s.Size > 0 || s.Color.Length > 0 || s.Link.Length > 0)
                        spans.Add(new Span(text.Length, piece.Length, s.Bold, s.Italic, s.Underline, s.Font, s.Size, s.Color, s.Link));
                    text.Append(piece);
                    continue;
                }
                var closing = m.Groups[1].Value == "/";
                var tag = m.Groups[2].Value.ToLowerInvariant();
                var attrs = m.Groups[3].Value;
                void EndLine()
                {
                    if (text.Length > 0 && text[^1] != '\r') text.Append('\r');
                }
                switch (tag)
                {
                    case "br":
                        text.Append('\r');
                        continue;
                    case "div" or "p":
                        EndLine();
                        if (!closing) stack.Push(stack.Peek().Copy(tag));
                        else Pop(stack, tag);
                        continue;
                    case "li":
                        if (!closing)
                        {
                            EndLine();
                            bullets.Add(text.Length);
                            stack.Push(stack.Peek().Copy(tag));
                        }
                        else
                        {
                            EndLine();
                            Pop(stack, tag);
                        }
                        continue;
                }
                if (closing)
                {
                    Pop(stack, tag);
                    continue;
                }
                var next = stack.Peek().Copy(tag);
                switch (tag)
                {
                    case "b" or "strong": next.Bold = true; break;
                    case "i" or "em": next.Italic = true; break;
                    case "u": next.Underline = true; break;
                    case "a":
                        var href = Regex.Match(attrs, "href\\s*=\\s*\"([^\"]*)\"", RegexOptions.IgnoreCase);
                        if (href.Success) next.Link = WebUtility.HtmlDecode(href.Groups[1].Value);
                        break;
                    case "span" or "font":
                        var style = Regex.Match(attrs, "style\\s*=\\s*\"([^\"]*)\"", RegexOptions.IgnoreCase).Groups[1].Value;
                        var family = Regex.Match(style, "font-family:\\s*'?([^';]+)", RegexOptions.IgnoreCase);
                        if (family.Success) next.Font = family.Groups[1].Value.Trim();
                        var size = Regex.Match(style, "font-size:\\s*([0-9.]+)pt", RegexOptions.IgnoreCase);
                        if (size.Success && double.TryParse(size.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out var pt)) next.Size = pt;
                        var color = Regex.Match(style, "(?:^|;)\\s*color:\\s*(#[0-9a-fA-F]{6})", RegexOptions.IgnoreCase);
                        if (color.Success) next.Color = color.Groups[1].Value;
                        break;
                }
                stack.Push(next);
            }
            var plain = text.ToString().TrimEnd('\r');
            if (plain.Trim().Length == 0)
            {
                SetBodyText(fallback);
                return;
            }
            Doc.SetText(TextSetOptions.None, plain);
            foreach (var span in spans)
            {
                if (span.Start >= plain.Length) continue;
                var range = Doc.GetRange(span.Start, Math.Min(plain.Length, span.Start + span.Length));
                var cf = range.CharacterFormat;
                if (span.Bold) cf.Bold = FormatEffect.On;
                if (span.Italic) cf.Italic = FormatEffect.On;
                if (span.Underline) cf.Underline = UnderlineType.Single;
                if (span.Font.Length > 0) cf.Name = span.Font;
                if (span.Size > 0) cf.Size = (float)(_baseSize * span.Size / 11);
                if (span.Color.Length > 0) cf.ForegroundColor = Ui.ParseColor(span.Color);
                range.CharacterFormat = cf;
                if (span.Link.Length > 0) range.Link = "\"" + span.Link.Replace("\"", "%22") + "\"";
            }
            foreach (var at in bullets)
            {
                if (at >= plain.Length) continue;
                var range = Doc.GetRange(at, at);
                var pf = range.ParagraphFormat;
                pf.ListType = MarkerType.Bullet;
                range.ParagraphFormat = pf;
            }
        }
        catch (Exception ex)
        {
            Log.Write("Entwurf mit Formatierung laden: " + ex);
            SetBodyText(fallback);
        }
    }

    private static void Pop(Stack<State> stack, string tag)
    {
        if (stack.Count <= 1) return;
        if (!stack.Any(s => s.Tag == tag)) return;
        while (stack.Count > 1 && stack.Pop().Tag != tag) { }
    }
}
