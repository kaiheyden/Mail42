using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// Regeln für neue Mails (Kai, 13.12.2026, wie bei Outlook): Wenn der Absender, die Empfänger oder der Betreff
/// passen, verschiebt, archiviert, löscht, markiert oder kategorisiert Mail42 die Mail beim Abholen von selbst.
/// Eine Liste mit Schalter je Regel; Bearbeiten öffnet die Regel, „Jetzt anwenden“ räumt auch den Eingang auf.
/// </summary>
public static class RulesDialog
{
    private static readonly (RuleAction Action, string Label)[] Actions =
    {
        (RuleAction.Move, "In Ordner verschieben"),
        (RuleAction.Archive, "Archivieren"),
        (RuleAction.Delete, "In den Papierkorb"),
        (RuleAction.MarkRead, "Als gelesen markieren"),
        (RuleAction.Flag, "Markieren (Fahne)"),
        (RuleAction.Category, "Kategorie setzen"),
    };

    /// <summary>Die Liste der Regeln. Mit <paramref name="fromMessage"/> öffnet gleich eine neue Regel aus dieser Mail.</summary>
    public static async Task ShowAsync(XamlRoot root, ElementTheme theme, long fromMessage = 0)
    {
        if (fromMessage != 0)
        {
            var proposal = await AppCore.Run(en => en.MailRuleFromMessage(fromMessage));
            await EditAsync(root, theme, proposal);
        }
        while (true)
        {
            var next = await ShowListAsync(root, theme);
            if (next == null) return;
            await EditAsync(root, theme, next);
        }
    }

    private static MailRule Empty() =>
        new(0, string.Empty, true, 0, string.Empty, string.Empty, string.Empty, RuleAction.Move, string.Empty, string.Empty, false, 0);

    /// <summary>Zeigt die Liste. Gibt die Regel zurück, die bearbeitet werden soll, oder null zum Schließen.</summary>
    private static async Task<MailRule?> ShowListAsync(XamlRoot root, ElementTheme theme)
    {
        var c = ThemeService.For(theme).colors;
        MailRule? edit = null;
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "Regeln",
            PrimaryButtonText = "Neue Regel",
            CloseButtonText = "Fertig",
            DefaultButton = ContentDialogButton.Close,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 680.0;
        var list = new StackPanel { Spacing = 8 };
        AutomationProperties.SetAutomationId(list, "RulesList");
        var status = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(status, "RulesStatus");

        void Fill()
        {
            list.Children.Clear();
            var rules = AppCore.Engine.MailRules();
            if (rules.Count == 0)
            {
                list.Children.Add(new TextBlock
                {
                    Text = "Noch keine Regel. Mit „Neue Regel“ legst du eine an, oder in einer Mail über „Regel“.",
                    FontSize = 13,
                    Foreground = Ui.Brush(c.textSecondary),
                    TextWrapping = TextWrapping.Wrap,
                });
            }
            var n = 0;
            foreach (var rule in rules)
            {
                var card = new Border { Background = Ui.Brush(c.surface), CornerRadius = new CornerRadius(10), Padding = new Thickness(14, 8, 8, 8) };
                var grid = new Grid { ColumnSpacing = 8 };
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var text = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
                var title = new TextBlock { Text = rule.name.Length > 0 ? rule.name : Summary(rule), FontSize = 13.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), TextTrimming = TextTrimming.CharacterEllipsis };
                AutomationProperties.SetAutomationId(title, "Rule" + n);
                text.Children.Add(title);
                text.Children.Add(new TextBlock { Text = Summary(rule), FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextTrimming = TextTrimming.CharacterEllipsis });
                grid.Children.Add(text);
                var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
                var on = new ToggleSwitch { IsOn = rule.enabled, OnContent = string.Empty, OffContent = string.Empty, MinWidth = 0, Width = 52 };
                AutomationProperties.SetName(on, "Regel ein");
                AutomationProperties.SetAutomationId(on, "RuleOn" + n);
                var current = rule;
                on.Toggled += async (_, _) =>
                {
                    try
                    {
                        current = await AppCore.Run(en => en.SaveMailRule(current with { enabled = on.IsOn }));
                    }
                    catch (Exception e)
                    {
                        status.Text = e.Message;
                    }
                };
                var apply = new Button { Content = "Jetzt anwenden", Padding = new Thickness(10, 3, 10, 4) };
                AutomationProperties.SetAutomationId(apply, "RuleApply" + n);
                ToolTipService.SetToolTip(apply, "Auch auf die Mails anwenden, die schon im Eingang liegen");
                apply.Click += async (_, _) =>
                {
                    apply.IsEnabled = false;
                    try
                    {
                        var count = await AppCore.Run(en => en.ApplyMailRuleNow(current.id));
                        status.Text = count == 0 ? "Im Eingang passt gerade keine Mail." : count == 1 ? "1 Mail einsortiert." : $"{count} Mails einsortiert.";
                        App.Window?.PushChangesSoon();
                        App.Window?.SetUnreadCountsChanged();
                    }
                    catch (Exception e)
                    {
                        status.Text = e.Message;
                    }
                    apply.IsEnabled = true;
                };
                var change = new Button { Content = new FontIcon { Glyph = "", FontSize = 13 }, Padding = new Thickness(8, 5, 8, 5) };
                AutomationProperties.SetName(change, "Regel bearbeiten");
                AutomationProperties.SetAutomationId(change, "RuleEdit" + n);
                change.Click += (_, _) =>
                {
                    edit = current;
                    dialog.Hide();
                };
                var delete = new Button { Content = new FontIcon { Glyph = "", FontSize = 13 }, Padding = new Thickness(8, 5, 8, 5) };
                AutomationProperties.SetName(delete, "Regel löschen");
                AutomationProperties.SetAutomationId(delete, "RuleDelete" + n);
                delete.Click += async (_, _) =>
                {
                    try
                    {
                        await AppCore.Run(en => en.DeleteMailRule(current.id));
                        status.Text = "Regel gelöscht.";
                        Fill();
                    }
                    catch (Exception e)
                    {
                        status.Text = e.Message;
                    }
                };
                buttons.Children.Add(on);
                buttons.Children.Add(apply);
                buttons.Children.Add(change);
                buttons.Children.Add(delete);
                Grid.SetColumn(buttons, 1);
                grid.Children.Add(buttons);
                card.Child = grid;
                list.Children.Add(card);
                n++;
            }
        }
        Fill();

        var panel = new StackPanel { Spacing = 12, Width = 600 };
        panel.Children.Add(new TextBlock
        {
            Text = "Regeln prüfen jede neue Mail, sobald Mail42 sie abholt. Mehrere Wörter mit Komma trennen: Eins davon muss vorkommen.",
            FontSize = 12.5,
            Foreground = Ui.Brush(c.textSecondary),
            TextWrapping = TextWrapping.Wrap,
        });
        panel.Children.Add(new ScrollViewer { Content = list, MaxHeight = 380 });
        panel.Children.Add(status);
        dialog.Content = panel;
        var result = await dialog.ShowAsync();
        if (edit != null) return edit;
        return result == ContentDialogResult.Primary ? Empty() : null;
    }

    private static string Summary(MailRule rule)
    {
        var when = new List<string>();
        if (rule.fromContains.Trim().Length > 0) when.Add("von " + rule.fromContains.Trim());
        if (rule.toContains.Trim().Length > 0) when.Add("an " + rule.toContains.Trim());
        if (rule.subjectContains.Trim().Length > 0) when.Add("Betreff " + rule.subjectContains.Trim());
        var what = rule.action switch
        {
            RuleAction.Move => "verschieben",
            RuleAction.Archive => "archivieren",
            RuleAction.Delete => "löschen",
            RuleAction.MarkRead => "als gelesen",
            RuleAction.Flag => "markieren",
            _ => "Kategorie " + rule.category,
        };
        return (when.Count > 0 ? string.Join(" · ", when) : "ohne Bedingung") + " → " + what;
    }

    /// <summary>Eine Regel anlegen oder ändern.</summary>
    private static async Task EditAsync(XamlRoot root, ElementTheme theme, MailRule rule)
    {
        var c = ThemeService.For(theme).colors;
        var sections = await AppCore.Run(en => en.Sidebar());
        var accounts = sections.Where(s => s.accountId != 0).ToList();
        List<string> categories;
        try
        {
            categories = await AppCore.Run(en => en.CategoryNames());
        }
        catch
        {
            categories = new List<string>();
        }

        var name = new TextBox { Header = "Name (frei)", Text = rule.name, PlaceholderText = "z. B. Bestellungen von Amazon" };
        AutomationProperties.SetAutomationId(name, "RuleName");
        var account = new ComboBox { Header = "Konto", MinWidth = 260 };
        AutomationProperties.SetAutomationId(account, "RuleAccount");
        account.Items.Add(new ComboBoxItem { Content = "Alle Konten", Tag = 0L });
        foreach (var a in accounts) account.Items.Add(new ComboBoxItem { Content = a.title, Tag = a.accountId });
        account.SelectedIndex = Math.Max(0, account.Items.Cast<ComboBoxItem>().ToList().FindIndex(i => (long)i.Tag == rule.accountId));
        var from = new TextBox { Header = "Absender enthält", Text = rule.fromContains, PlaceholderText = "amazon.de, newsletter@" };
        AutomationProperties.SetAutomationId(from, "RuleFrom");
        var to = new TextBox { Header = "Empfänger enthält", Text = rule.toContains };
        AutomationProperties.SetAutomationId(to, "RuleTo");
        var subject = new TextBox { Header = "Betreff enthält", Text = rule.subjectContains };
        AutomationProperties.SetAutomationId(subject, "RuleSubject");
        var action = new ComboBox { Header = "Dann", MinWidth = 260 };
        AutomationProperties.SetAutomationId(action, "RuleAction");
        foreach (var (_, label) in Actions) action.Items.Add(label);
        action.SelectedIndex = Math.Max(0, Array.FindIndex(Actions, x => x.Action == rule.action));
        var folder = new ComboBox { Header = "Ordner", MinWidth = 260 };
        AutomationProperties.SetAutomationId(folder, "RuleFolder");
        var category = new ComboBox { Header = "Kategorie", MinWidth = 260, IsEditable = true, Text = rule.category };
        AutomationProperties.SetAutomationId(category, "RuleCategory");
        foreach (var name1 in categories) category.Items.Add(name1);
        var read = new CheckBox { Content = "Dazu als gelesen markieren", IsChecked = rule.markRead };
        var hint = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(hint, "RuleHint");

        long AccountId() => (account.SelectedItem as ComboBoxItem)?.Tag is long id ? id : 0;
        RuleAction Action() => Actions[Math.Max(0, action.SelectedIndex)].Action;

        void FillFolders()
        {
            var keep = (folder.SelectedItem as ComboBoxItem)?.Tag as string ?? rule.folderKey;
            folder.Items.Clear();
            var section = accounts.FirstOrDefault(s => s.accountId == AccountId());
            if (section != null)
            {
                foreach (var item in section.items.Where(i => i.key.StartsWith("folder:", StringComparison.Ordinal)))
                {
                    folder.Items.Add(new ComboBoxItem { Content = new string(' ', (int)item.depth) + item.title, Tag = item.key });
                }
            }
            folder.SelectedIndex = folder.Items.Cast<ComboBoxItem>().ToList().FindIndex(i => (string)i.Tag == keep);
        }

        void ShowParts()
        {
            var move = Action() == RuleAction.Move;
            folder.Visibility = Ui.Visible(move);
            category.Visibility = Ui.Visible(Action() == RuleAction.Category);
            read.Visibility = Ui.Visible(Action() is not (RuleAction.MarkRead or RuleAction.Delete));
            if (move && AccountId() == 0) hint.Text = "Zum Verschieben bitte ein Konto wählen: Ordner gehören immer zu einem Konto.";
            else hint.Text = string.Empty;
        }

        MailRule Current() => rule with
        {
            name = name.Text.Trim(),
            accountId = AccountId(),
            fromContains = from.Text.Trim(),
            toContains = to.Text.Trim(),
            subjectContains = subject.Text.Trim(),
            action = Action(),
            folderKey = Action() == RuleAction.Move ? (folder.SelectedItem as ComboBoxItem)?.Tag as string ?? string.Empty : string.Empty,
            category = Action() == RuleAction.Category ? ((category.SelectedItem as string) ?? category.Text ?? string.Empty).Trim() : string.Empty,
            markRead = read.IsChecked == true,
        };

        var check = new HyperlinkButton { Content = "Wie viele Mails im Eingang passen?", Padding = new Thickness(0, 2, 6, 3) };
        AutomationProperties.SetAutomationId(check, "RuleCheck");
        check.Click += async (_, _) =>
        {
            try
            {
                var probe = Current();
                var count = await AppCore.Run(en => en.MailRuleMatches(probe));
                hint.Text = count == 0 ? "Im Eingang passt gerade keine Mail." : count == 1 ? "1 Mail im Eingang passt." : $"{count} Mails im Eingang passen.";
            }
            catch (Exception e)
            {
                hint.Text = e.Message;
            }
        };

        account.SelectionChanged += (_, _) => { FillFolders(); ShowParts(); };
        action.SelectionChanged += (_, _) => ShowParts();
        FillFolders();
        ShowParts();

        var panel = new StackPanel { Spacing = 10, Width = 520 };
        panel.Children.Add(name);
        panel.Children.Add(account);
        panel.Children.Add(new TextBlock { Text = "Wenn", FontSize = 14, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Margin = new Thickness(0, 6, 0, 0) });
        panel.Children.Add(from);
        panel.Children.Add(to);
        panel.Children.Add(subject);
        panel.Children.Add(check);
        panel.Children.Add(action);
        panel.Children.Add(folder);
        panel.Children.Add(category);
        panel.Children.Add(read);
        panel.Children.Add(hint);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = rule.id == 0 ? "Neue Regel" : "Regel bearbeiten",
            Content = new ScrollViewer { Content = panel, MaxHeight = 560, Padding = new Thickness(0, 0, 12, 0) },
            PrimaryButtonText = "Speichern",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 640.0;
        dialog.PrimaryButtonClick += async (sender, args) =>
        {
            var deferral = args.GetDeferral();
            try
            {
                var save = Current();
                await AppCore.Run(en => en.SaveMailRule(save));
            }
            catch (Exception e)
            {
                hint.Text = e.Message;
                args.Cancel = true;
            }
            deferral.Complete();
        };
        await dialog.ShowAsync();
    }
}
