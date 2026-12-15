using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// Empfänger als Namens-Chips (Kai 13.12.2026: „die komplette E-Mail-Adresse ausblenden, es reicht der Name“).
/// Jede fertige Adresse wird ein Chip mit dem Namen; die Adresse steht im Tooltip. Ein Klick auf das × nimmt
/// sie wieder heraus. Was noch im Eingabefeld steht, zählt beim Senden mit.
/// </summary>
public sealed partial class ComposeWindow
{
    private readonly Dictionary<AutoSuggestBox, List<string>> _chips = new();

    /// <summary>Feld, dessen letzter Empfänger nach der ersten Rücktaste markiert ist.</summary>
    private AutoSuggestBox? _marked;

    private List<string> ChipsOf(AutoSuggestBox field)
    {
        if (!_chips.TryGetValue(field, out var list))
        {
            list = new List<string>();
            _chips[field] = list;
            field.LostFocus += (_, _) => CommitTyped(field, all: true);
            field.KeyDown += (_, e) =>
            {
                // Kai 14.12.2026 (wie am Mac): Rücktaste im leeren Feld markiert erst den letzten Empfänger,
                // ein zweites Mal nimmt ihn heraus. Jede andere Taste hebt die Markierung auf.
                if (e.Key == Windows.System.VirtualKey.Back && field.Text.Length == 0 && list.Count > 0)
                {
                    if (_marked == field)
                    {
                        _marked = null;
                        list.RemoveAt(list.Count - 1);
                    }
                    else
                    {
                        _marked = field;
                    }
                    DrawChips(field);
                    e.Handled = true;
                }
                else if (_marked == field)
                {
                    _marked = null;
                    DrawChips(field);
                }
            };
            field.LostFocus += (_, _) =>
            {
                if (_marked != field) return;
                _marked = null;
                DrawChips(field);
            };
        }
        return list;
    }

    private WrapPanel PanelOf(AutoSuggestBox field) => field == To ? ToPanel : field == Cc ? CcPanel : BccPanel;

    /// <summary>Alle Empfänger eines Felds, wie sie in die Mail gehen.</summary>
    private string Recipients(AutoSuggestBox field)
    {
        var parts = ChipsOf(field).ToList();
        var typed = field.Text.Trim().Trim(',', ';').Trim();
        if (typed.Length > 0) parts.Add(typed);
        return string.Join(", ", parts);
    }

    private void SetRecipients(AutoSuggestBox field, string text)
    {
        var list = ChipsOf(field);
        list.Clear();
        var rest = new List<string>();
        foreach (var token in SplitAddresses(text))
        {
            if (token.Contains('@')) list.Add(token);
            else rest.Add(token);
        }
        field.Text = string.Join(", ", rest);
        DrawChips(field);
    }

    /// <summary>
    /// Fertige Adressen aus dem Eingabefeld werden Chips. Mit <paramref name="all"/> (Feld verlassen) jede Adresse,
    /// sonst nur die vor dem letzten Komma: Was gerade getippt wird, bleibt stehen.
    /// </summary>
    private void CommitTyped(AutoSuggestBox field, bool all = true)
    {
        var text = field.Text;
        if (!text.Contains('@')) return;
        var tokens = SplitAddresses(text);
        var open = !all && !text.TrimEnd().EndsWith(',') && !text.TrimEnd().EndsWith(';');
        var keep = new List<string>();
        var list = ChipsOf(field);
        for (var i = 0; i < tokens.Count; i++)
        {
            var typing = open && i == tokens.Count - 1;
            if (!typing && tokens[i].Contains('@') && LooksComplete(tokens[i])) list.Add(tokens[i]);
            else keep.Add(tokens[i]);
        }
        var rest = string.Join(", ", keep);
        if (rest != text) field.Text = rest;
        DrawChips(field);
    }

    private static bool LooksComplete(string token)
    {
        var address = AddressOf(token);
        var at = address.IndexOf('@');
        return at > 0 && address.IndexOf('.', at) > at + 1 && !address.EndsWith('.');
    }

    private void DrawChips(AutoSuggestBox field)
    {
        var panel = PanelOf(field);
        // Alles vor dem Eingabefeld sind Chips.
        while (panel.Children.Count > 1) panel.Children.RemoveAt(0);
        var list = ChipsOf(field);
        var colors = ThemeService.For(Root.ActualTheme).colors;
        for (var i = 0; i < list.Count; i++)
        {
            var token = list[i];
            var marked = _marked == field && i == list.Count - 1;
            var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            line.Children.Add(new TextBlock { Text = NameOf(token), FontSize = 13, VerticalAlignment = VerticalAlignment.Center, Foreground = Ui.Brush(marked ? "#FFFFFF" : colors.textPrimary) });
            line.Children.Add(new FontIcon { Glyph = "", FontSize = 9, VerticalAlignment = VerticalAlignment.Center, Foreground = Ui.Brush(marked ? "#FFFFFF" : colors.textSecondary) });
            var chip = new Button
            {
                Content = line,
                Height = 30,
                MinHeight = 30,
                Padding = new Thickness(12, 0, 10, 0),
                CornerRadius = new CornerRadius(15),
                BorderThickness = new Thickness(0),
                Background = Ui.Brush(marked ? colors.link : colors.surfaceStrong),
                VerticalAlignment = VerticalAlignment.Center,
            };
            if (marked) AutomationProperties.SetHelpText(chip, "markiert");
            ToolTipService.SetToolTip(chip, AddressOf(token) + " · Klicken zum Entfernen");
            AutomationProperties.SetAutomationId(chip, field.Name + "Chip" + i);
            AutomationProperties.SetName(chip, token);
            var index = i;
            chip.Click += (_, _) =>
            {
                if (index < list.Count) list.RemoveAt(index);
                DrawChips(field);
                field.Focus(FocusState.Programmatic);
            };
            panel.Children.Insert(panel.Children.Count - 1, chip);
        }
        field.PlaceholderText = list.Count > 0 ? string.Empty : field == To ? "Name oder Adresse" : string.Empty;
    }

    /// <summary>„Anna Schmidt &lt;anna@…&gt;“ → „Anna Schmidt“, sonst die Adresse.</summary>
    private static string NameOf(string token)
    {
        var lt = token.IndexOf('<');
        if (lt > 0)
        {
            var name = token[..lt].Trim().Trim('"', '\'').Trim();
            if (name.Length > 0) return name;
        }
        return AddressOf(token);
    }

    private static string AddressOf(string token)
    {
        var lt = token.IndexOf('<');
        var gt = token.LastIndexOf('>');
        return lt >= 0 && gt > lt ? token[(lt + 1)..gt].Trim() : token.Trim();
    }

    /// <summary>Trennt an Komma und Semikolon, aber nicht innerhalb von Anführungszeichen oder spitzen Klammern.</summary>
    private static List<string> SplitAddresses(string text)
    {
        var parts = new List<string>();
        var current = new System.Text.StringBuilder();
        bool quoted = false, angled = false;
        foreach (var c in text)
        {
            if (c == '"') quoted = !quoted;
            else if (c == '<') angled = true;
            else if (c == '>') angled = false;
            if ((c == ',' || c == ';') && !quoted && !angled)
            {
                if (current.ToString().Trim().Length > 0) parts.Add(current.ToString().Trim());
                current.Clear();
                continue;
            }
            current.Append(c);
        }
        if (current.ToString().Trim().Length > 0) parts.Add(current.ToString().Trim());
        return parts;
    }
}
