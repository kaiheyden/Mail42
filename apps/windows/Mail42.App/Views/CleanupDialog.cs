using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// „Mails mit KI aufräumen“ (Kai, 6.12.2026): Zeitraum wählen, die KI schlägt je Gruppe vor, was mit den Mails
/// geschehen soll (löschen, in einen Ordner, ins Archiv, liegen lassen). Verändert wird erst nach „Aufräumen“,
/// und das letzte Aufräumen lässt sich im selben Fenster zurücknehmen. Markierte und angeheftete Mails
/// fasst der Kern nie an.
/// </summary>
public static class CleanupDialog
{
    private static readonly (string Label, int Days)[] Spans =
    {
        ("Letzte 7 Tage", 7),
        ("Letzte 30 Tage", 30),
        ("Letzte 3 Monate", 92),
        ("Letztes Jahr", 365),
    };

    /// <summary>Zeigt das Fenster. Gibt zurück, was aufgeräumt wurde (für die Meldung mit „Rückgängig“), sonst null.</summary>
    public static async Task<MoveOutcome?> ShowAsync(XamlRoot root, ElementTheme theme, long from = 0, long to = 0)
    {
        var c = ThemeService.For(theme).colors;
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "Mails mit KI aufräumen",
            CloseButtonText = "Schließen",
            PrimaryButtonText = "Aufräumen",
            IsPrimaryButtonEnabled = false,
            DefaultButton = ContentDialogButton.Close,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 720.0;

        var content = new StackPanel { Spacing = 12, Width = 600 };
        content.Children.Add(new TextBlock
        {
            Text = "Die KI sieht sich den Eingang im gewählten Zeitraum an und schlägt vor, was weg kann und was in welchen Ordner gehört. Markierte Mails stehen mit „⚑ Achtung“ dabei. Verändert wird erst, wenn du auf „Aufräumen“ klickst.",
            TextWrapping = TextWrapping.Wrap,
            FontSize = 13,
            Foreground = Ui.Brush(c.textSecondary),
        });

        var span = new ComboBox { MinWidth = 200 };
        AutomationProperties.SetAutomationId(span, "CleanupSpan");
        foreach (var (label, _) in Spans) span.Items.Add(label);
        span.SelectedIndex = 1;
        if (from > 0 && to > from) span.Items.Add("Vorgeschlagener Zeitraum");
        if (span.Items.Count > Spans.Length) span.SelectedIndex = Spans.Length;
        // Kai 12.12.2026: ein eigener Wunsch in eigenen Worten, die KI sucht dann im ganzen Zeitraum per Volltext.
        var wish = new TextBox
        {
            Header = "Eigener Wunsch (freiwillig)",
            PlaceholderText = "z. B. alle Rechnungen von Amazon in den Ordner Belege",
            TextWrapping = TextWrapping.Wrap,
            AcceptsReturn = false,
        };
        AutomationProperties.SetAutomationId(wish, "CleanupWish");
        content.Children.Add(wish);
        var ask = new Button { Content = "Vorschläge holen", Style = (Style)Application.Current.Resources["AccentButtonStyle"] };
        AutomationProperties.SetAutomationId(ask, "CleanupAsk");
        var busy = new ProgressRing { Width = 18, Height = 18, IsActive = false, Visibility = Visibility.Collapsed, VerticalAlignment = VerticalAlignment.Center };
        var top = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
        top.Children.Add(span);
        top.Children.Add(ask);
        top.Children.Add(busy);
        content.Children.Add(top);

        var status = new TextBlock { TextWrapping = TextWrapping.Wrap, FontSize = 13, Foreground = Ui.Brush(c.textPrimary), Visibility = Visibility.Collapsed };
        AutomationProperties.SetAutomationId(status, "CleanupStatus");
        content.Children.Add(status);

        var groups = new StackPanel { Spacing = 8 };
        var scroll = new ScrollViewer { Content = groups, MaxHeight = 360, Visibility = Visibility.Collapsed };
        content.Children.Add(scroll);

        // Das letzte Aufräumen zurücknehmen.
        var lastText = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap };
        var undo = new HyperlinkButton { Content = "Rückgängig", Padding = new Thickness(6, 2, 6, 3) };
        AutomationProperties.SetAutomationId(undo, "CleanupUndo");
        var lastRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Visibility = Visibility.Collapsed };
        lastRow.Children.Add(lastText);
        lastRow.Children.Add(undo);
        content.Children.Add(lastRow);
        dialog.Content = content;

        void ShowLast()
        {
            try
            {
                var last = AppCore.Engine.CleanupLast();
                lastRow.Visibility = Ui.Visible(last.count > 0);
                lastText.Text = last.label;
            }
            catch (Exception e)
            {
                Log.Write("Letztes Aufräumen: " + e.Message);
            }
        }
        ShowLast();

        var choices = new List<(CleanupGroup Group, ComboBox Action)>();
        var restored = false;

        void Say(string text)
        {
            status.Text = text;
            status.Visibility = Ui.Visible(text.Length > 0);
        }

        void ShowPlan(CleanupPlan plan)
        {
            groups.Children.Clear();
            choices.Clear();
            var n = 0;
            foreach (var group in plan.groups)
            {
                var card = new Border { Background = Ui.Brush(c.surface), CornerRadius = new CornerRadius(10), Padding = new Thickness(14, 10, 10, 10) };
                var grid = new Grid { ColumnSpacing = 12 };
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var text = new StackPanel { Spacing = 2 };
                var count = group.messageIds.Count;
                var title = new TextBlock { Text = $"{group.title} · {count} {(count == 1 ? "Mail" : "Mails")}", FontSize = 13.5, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), TextTrimming = TextTrimming.CharacterEllipsis };
                AutomationProperties.SetAutomationId(title, "CleanupGroup" + n);
                text.Children.Add(title);
                var why = string.IsNullOrEmpty(group.accountName) ? group.reason : $"{group.accountName} · {group.reason}";
                text.Children.Add(new TextBlock { Text = why, FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap });
                // Welche Mails das sind: aufklappbar, damit die Liste ruhig bleibt.
                var lines = new StackPanel { Spacing = 1, Margin = new Thickness(0, 4, 0, 0), Visibility = Visibility.Collapsed };
                foreach (var line in group.lines.Take(40))
                {
                    lines.Children.Add(new TextBlock { Text = line, FontSize = 12, Foreground = Ui.Brush(c.textSecondary), TextTrimming = TextTrimming.CharacterEllipsis });
                }
                if (group.lines.Count > 40) lines.Children.Add(new TextBlock { Text = $"und {group.lines.Count - 40} weitere", FontSize = 12, Foreground = Ui.Brush(c.textSecondary) });
                var show = new HyperlinkButton { Content = "Mails zeigen", Padding = new Thickness(0, 2, 6, 3), FontSize = 12 };
                show.Click += (_, _) =>
                {
                    var open = lines.Visibility != Visibility.Visible;
                    lines.Visibility = Ui.Visible(open);
                    show.Content = open ? "Mails ausblenden" : "Mails zeigen";
                };
                text.Children.Add(show);
                text.Children.Add(lines);
                grid.Children.Add(text);

                var action = new ComboBox { MinWidth = 190, VerticalAlignment = VerticalAlignment.Top };
                AutomationProperties.SetAutomationId(action, "CleanupAction" + n);
                action.Items.Add(new ComboBoxItem { Content = "Liegen lassen", Tag = CleanupAction.Keep });
                action.Items.Add(new ComboBoxItem { Content = "Löschen", Tag = CleanupAction.Delete });
                action.Items.Add(new ComboBoxItem { Content = "Archivieren", Tag = CleanupAction.Archive });
                if (group.folderKey.Length > 0) action.Items.Add(new ComboBoxItem { Content = "Nach „" + group.folderName + "“", Tag = CleanupAction.Move });
                action.SelectedIndex = group.action switch
                {
                    CleanupAction.Delete => 1,
                    CleanupAction.Archive => 2,
                    CleanupAction.Move when group.folderKey.Length > 0 => 3,
                    _ => 0,
                };
                Grid.SetColumn(action, 1);
                grid.Children.Add(action);
                card.Child = grid;
                groups.Children.Add(card);
                choices.Add((group, action));
                n++;
            }
            scroll.Visibility = Ui.Visible(plan.groups.Count > 0);
            dialog.IsPrimaryButtonEnabled = plan.groups.Count > 0;
            if (plan.groups.Count > 0) dialog.DefaultButton = ContentDialogButton.Primary;
            var summary = plan.groups.Count == 0
                ? $"{plan.@checked} Mails angesehen: Hier gibt es nichts aufzuräumen."
                : $"{plan.@checked} Mails angesehen, {plan.kept} bleiben liegen. Vorschläge von: {plan.source}.";
            Say(plan.note.Length > 0 ? summary + " " + plan.note : summary);
        }

        ask.Click += async (_, _) =>
        {
            ask.IsEnabled = false;
            busy.IsActive = true;
            busy.Visibility = Visibility.Visible;
            Say("Die KI sieht sich die Mails an. Das kann einen Moment dauern.");
            try
            {
                var now = DateTimeOffset.Now.ToUnixTimeSeconds();
                var (lo, hi) = span.SelectedIndex >= Spans.Length ? (from, to) : (now - Spans[Math.Max(0, span.SelectedIndex)].Days * 86400L, now);
                var wished = wish.Text.Trim();
                ShowPlan(await AppCore.Run(en => wished.Length > 0 ? en.CleanupPlanWith(lo, hi, wished) : en.CleanupPlan(lo, hi)));
            }
            catch (Exception e)
            {
                Log.Write("Aufräumen, Vorschläge: " + e);
                Say(e.Message);
            }
            busy.IsActive = false;
            busy.Visibility = Visibility.Collapsed;
            ask.IsEnabled = true;
        };

        undo.Click += async (_, _) =>
        {
            undo.IsEnabled = false;
            try
            {
                var done = await AppCore.Run(en => en.CleanupUndo());
                if (done.missing > 0)
                {
                    // Was der Server schon bewegt hat, findet der Kern erst nach einem Abgleich wieder.
                    await AppCore.Run(en => en.SyncAll());
                    done = await AppCore.Run(en => en.CleanupUndo());
                }
                restored = restored || done.restored > 0;
                Say(done.message);
            }
            catch (Exception e)
            {
                Log.Write("Aufräumen zurücknehmen: " + e);
                Say(e.Message);
            }
            undo.IsEnabled = true;
            ShowLast();
        };

        MoveOutcome? outcome = null;
        if (await dialog.ShowAsync() == ContentDialogResult.Primary)
        {
            var picked = choices
                .Select(x => (x.Group, Action: (x.Action.SelectedItem as ComboBoxItem)?.Tag is CleanupAction a ? a : CleanupAction.Keep))
                .Where(x => x.Action != CleanupAction.Keep)
                .Select(x => new CleanupChoice(x.Group.messageIds, x.Action, x.Action == CleanupAction.Move ? x.Group.folderKey : string.Empty))
                .ToList();
            if (picked.Count > 0) outcome = await AppCore.Run(en => en.CleanupApply(picked));
        }
        if (outcome == null && restored) outcome = new MoveOutcome(new List<long>(), string.Empty, 0);
        return outcome;
    }
}
