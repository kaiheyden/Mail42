using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// Textbausteine verwalten: links die Liste, rechts Name und Text. Speichern und Löschen wirken sofort.
/// </summary>
public static class SnippetsDialog
{
    public static async Task ShowAsync(XamlRoot root, ElementTheme theme)
    {
        var c = ThemeService.For(theme).colors;
        var snippets = await AppCore.Run(en => en.Snippets());
        TextSnippet? current = null;

        var list = new ListView { SelectionMode = ListViewSelectionMode.Single, Height = 250 };
        var add = new Button { Content = "Neuer Baustein", HorizontalAlignment = HorizontalAlignment.Stretch };
        var title = new TextBox { Header = "Name", PlaceholderText = "Zum Beispiel: Termin bestätigen" };
        var text = new TextBox
        {
            Header = "Text",
            AcceptsReturn = true,
            TextWrapping = TextWrapping.Wrap,
            Height = 190,
            PlaceholderText = "Hallo {vorname},\n\n…",
        };
        ScrollViewer.SetVerticalScrollBarVisibility(text, ScrollBarVisibility.Auto);
        var hint = new TextBlock
        {
            Text = "{vorname} und {name} füllt Mail42 mit dem ersten Empfänger, {datum} mit dem heutigen Tag.",
            FontSize = 12,
            Foreground = Ui.Brush(c.textSecondary),
            TextWrapping = TextWrapping.Wrap,
        };
        var save = new Button { Content = "Speichern", FontWeight = FontWeights.SemiBold };
        var delete = new Button { Content = "Löschen" };
        var status = new TextBlock { FontSize = 12, Foreground = Ui.Brush(c.textSecondary), VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(list, "SnippetList");
        AutomationProperties.SetAutomationId(add, "SnippetNew");
        AutomationProperties.SetAutomationId(title, "SnippetTitle");
        AutomationProperties.SetAutomationId(text, "SnippetText");
        AutomationProperties.SetAutomationId(save, "SnippetSave");
        AutomationProperties.SetAutomationId(delete, "SnippetDelete");

        void Show(TextSnippet? snippet)
        {
            current = snippet;
            title.Text = snippet?.title ?? "";
            text.Text = (snippet?.text ?? "").Replace("\n", "\r");
            delete.IsEnabled = snippet != null;
            status.Text = "";
        }

        void Fill(string? selectId)
        {
            list.Items.Clear();
            foreach (var s in snippets)
            {
                list.Items.Add(new ListViewItem { Content = s.title, Tag = s });
            }
            var index = selectId == null ? -1 : snippets.FindIndex(s => s.id == selectId);
            list.SelectedIndex = index;
            if (index < 0) Show(null);
        }

        list.SelectionChanged += (_, _) =>
        {
            if ((list.SelectedItem as ListViewItem)?.Tag is TextSnippet s) Show(s);
        };
        add.Click += (_, _) =>
        {
            list.SelectedIndex = -1;
            Show(null);
            title.Focus(FocusState.Programmatic);
        };
        save.Click += async (_, _) =>
        {
            try
            {
                var draft = new TextSnippet(current?.id ?? "", title.Text, text.Text.Replace("\r\n", "\n").Replace('\r', '\n'));
                var saved = await AppCore.Run(en => en.SaveSnippet(draft));
                snippets = await AppCore.Run(en => en.Snippets());
                Fill(saved.id);
                status.Text = "Gespeichert";
            }
            catch (Exception e)
            {
                status.Text = e.Message;
            }
        };
        delete.Click += async (_, _) =>
        {
            if (current == null) return;
            try
            {
                var id = current.id;
                await AppCore.Run(en => en.DeleteSnippet(id));
                snippets = await AppCore.Run(en => en.Snippets());
                Fill(null);
                status.Text = "Gelöscht";
            }
            catch (Exception e)
            {
                status.Text = e.Message;
            }
        };

        var left = new StackPanel { Spacing = 8, Width = 210 };
        left.Children.Add(list);
        left.Children.Add(add);

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        buttons.Children.Add(save);
        buttons.Children.Add(delete);
        buttons.Children.Add(status);
        var right = new StackPanel { Spacing = 10 };
        right.Children.Add(title);
        right.Children.Add(text);
        right.Children.Add(hint);
        right.Children.Add(buttons);

        var grid = new Grid { ColumnSpacing = 18, Width = 640 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.Children.Add(left);
        Grid.SetColumn(right, 1);
        grid.Children.Add(right);

        Fill(snippets.Count > 0 ? snippets[0].id : null);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "Textbausteine",
            Content = grid,
            CloseButtonText = "Fertig",
            DefaultButton = ContentDialogButton.None,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 760.0;
        await dialog.ShowAsync();
    }
}
