using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// „Filter oben“: welche Filter über der Mailliste stehen (Ungelesen, Wichtig, Werbung, Rechnungen, Bestellungen),
/// dazu eigene Filter mit Absendern oder Domains und Stichwörtern im Betreff. „Alle“ steht immer vorn.
/// </summary>
public static class ChipEditor
{
    /// <summary>Zeigt den Dialog. <c>true</c>, wenn sich etwas geändert hat.</summary>
    public static async Task<bool> ShowAsync(XamlRoot root, ElementTheme theme)
    {
        var colors = ThemeService.For(theme).colors;
        var chips = AppCore.Engine.ListChips();
        var changed = false;
        var rows = new StackPanel { Spacing = 2 };
        var status = new TextBlock { FontSize = 12, Foreground = Ui.Brush(colors.textSecondary), TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(status, "ChipEditorStatus");

        void Save()
        {
            try
            {
                AppCore.Engine.SaveChips(chips);
                changed = true;
            }
            catch (Exception ex)
            {
                status.Text = ex.Message;
            }
        }

        // Fokus und Sonstige: nur zeigen oder ausblenden, sie stehen immer direkt nach „Alle“ (Kai 13.12.2026).
        UIElement TabRow(string title, string hint, string id, bool on, Action<bool> set)
        {
            var line = new Grid { ColumnSpacing = 8, MinHeight = 44 };
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            text.Children.Add(new TextBlock { Text = title, FontSize = 14, Foreground = Ui.Brush(colors.textPrimary) });
            text.Children.Add(new TextBlock { Text = hint, FontSize = 12, Foreground = Ui.Brush(colors.textSecondary) });
            line.Children.Add(text);
            var toggle = new ToggleSwitch { IsOn = on, OnContent = string.Empty, OffContent = string.Empty, MinWidth = 0, VerticalAlignment = VerticalAlignment.Center };
            AutomationProperties.SetAutomationId(toggle, id);
            AutomationProperties.SetName(toggle, "Reiter „" + title + "“ zeigen");
            toggle.Toggled += (_, _) =>
            {
                set(toggle.IsOn);
                changed = true;
            };
            Grid.SetColumn(toggle, 1);
            line.Children.Add(toggle);
            return line;
        }

        void Fill()
        {
            rows.Children.Clear();
            rows.Children.Add(TabRow("Fokus", "Wichtiges ohne Werbung", "ChipFocusTab", MailView.FocusTabOn, on =>
            {
                MailView.FocusTabOn = on;
                AppCore.Engine.SetUiState("tab_focus", on ? "1" : "0");
            }));
            rows.Children.Add(TabRow("Sonstige", "Newsletter und Werbung", "ChipOtherTab", MailView.OtherTabOn, on =>
            {
                MailView.OtherTabOn = on;
                AppCore.Engine.SetUiState("tab_other", on ? "1" : "0");
            }));
            // Kai 14.12.2026: angeheftete Mails als eigener Reiter. Ist er an, stehen sie nicht mehr unter „Alle“ und „Fokus“.
            rows.Children.Add(TabRow("📌 Angeheftet", "Angeheftete Mails nur hier, nicht mehr unter „Alle“", "ChipPinnedTab", MailView.PinnedTabOn, on =>
            {
                MailView.SetPinnedTab(on);
            }));
            for (var i = 0; i < chips.Count; i++)
            {
                var index = i;
                var chip = chips[i];
                var line = new Grid { ColumnSpacing = 8, MinHeight = 40 };
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                text.Children.Add(new TextBlock { Text = chip.name, FontSize = 14, Foreground = Ui.Brush(colors.textPrimary) });
                var rule = string.Join(", ", chip.senders.Concat(chip.keywords.Select(k => "„" + k + "“")));
                if (rule.Length > 0) text.Children.Add(new TextBlock { Text = rule, FontSize = 12, Foreground = Ui.Brush(colors.textSecondary), TextTrimming = TextTrimming.CharacterEllipsis });
                line.Children.Add(text);
                if (!chip.builtin)
                {
                    var delete = new Button
                    {
                        Content = new FontIcon { Glyph = "", FontSize = 13, Foreground = Ui.Brush(colors.danger) },
                        Padding = new Thickness(8, 6, 8, 6),
                        BorderThickness = new Thickness(0),
                        Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent),
                    };
                    AutomationProperties.SetAutomationId(delete, "ChipDelete_" + chip.id);
                    AutomationProperties.SetName(delete, "Filter „" + chip.name + "“ löschen");
                    ToolTipService.SetToolTip(delete, "Filter löschen");
                    delete.Click += (_, _) =>
                    {
                        chips.RemoveAt(index);
                        Save();
                        Fill();
                    };
                    Grid.SetColumn(delete, 1);
                    line.Children.Add(delete);
                }
                var toggle = new ToggleSwitch { IsOn = chip.visible, OnContent = string.Empty, OffContent = string.Empty, MinWidth = 0, VerticalAlignment = VerticalAlignment.Center };
                AutomationProperties.SetAutomationId(toggle, "ChipVisible_" + chip.id);
                AutomationProperties.SetName(toggle, "Filter „" + chip.name + "“ zeigen");
                toggle.Toggled += (_, _) =>
                {
                    chips[index] = chips[index] with { visible = toggle.IsOn };
                    Save();
                };
                Grid.SetColumn(toggle, 2);
                line.Children.Add(toggle);
                rows.Children.Add(line);
            }
        }

        Fill();
        var name = new TextBox { Header = "Eigener Filter", PlaceholderText = "Name, z. B. Amazon" };
        AutomationProperties.SetAutomationId(name, "ChipNewName");
        var senders = new TextBox { PlaceholderText = "Absender oder Domain, z. B. amazon.de (mehrere mit Komma)" };
        AutomationProperties.SetAutomationId(senders, "ChipNewSenders");
        var keywords = new TextBox { PlaceholderText = "Stichwörter im Betreff (mehrere mit Komma), kann leer bleiben" };
        AutomationProperties.SetAutomationId(keywords, "ChipNewKeywords");
        var add = new Button { Content = "Filter anlegen" };
        AutomationProperties.SetAutomationId(add, "ChipNewAdd");
        static List<string> Parts(string text) => text.Split(new[] { ',', ';' }, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).ToList();
        add.Click += (_, _) =>
        {
            try
            {
                var made = AppCore.Engine.AddChip(name.Text.Trim(), Parts(senders.Text), Parts(keywords.Text));
                changed = true;
                chips = AppCore.Engine.ListChips();
                name.Text = senders.Text = keywords.Text = string.Empty;
                status.Text = "„" + made.name + "“ steht jetzt über der Liste.";
                Fill();
            }
            catch (Exception ex)
            {
                status.Text = ex.Message;
            }
        };
        var body = new StackPanel { Spacing = 10, Width = 420 };
        body.Children.Add(new TextBlock { Text = "„Alle“ steht immer vorn. Schalte ein, was du daneben sehen willst.", FontSize = 12.5, Foreground = Ui.Brush(colors.textSecondary), TextWrapping = TextWrapping.Wrap });
        body.Children.Add(rows);
        body.Children.Add(name);
        body.Children.Add(senders);
        body.Children.Add(keywords);
        body.Children.Add(add);
        body.Children.Add(status);
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "Filter oben",
            Content = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxHeight = 520 },
            CloseButtonText = "Fertig",
            DefaultButton = ContentDialogButton.Close,
        };
        await dialog.ShowAsync();
        return changed;
    }
}
