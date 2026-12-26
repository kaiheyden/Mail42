using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// „Mit KI suchen“ (Kai 13.12.2026): die Frage aus dem Suchfeld in normaler Sprache, die KI sucht in allen Ordnern
/// aller Konten (Papierkorb und Spam nur auf Wunsch) und sagt bei jedem Treffer, warum er passt.
/// Gibt die angeklickte Mail zurück, sonst null.
/// </summary>
public static class AiSearchDialog
{
    public static async Task<MessageRow?> ShowAsync(XamlRoot root, ElementTheme theme, string question, bool withTrash)
    {
        var c = ThemeService.For(theme).colors;
        MessageRow? chosen = null;
        var content = new StackPanel { Spacing = 10, Width = 560 };
        var status = new TextBlock
        {
            Text = "Deep Thought sucht in allen Postfächern …",
            TextWrapping = TextWrapping.Wrap,
            FontSize = 13,
            Foreground = Ui.Brush(c.textSecondary),
        };
        AutomationProperties.SetAutomationId(status, "AiSearchStatus");
        var busy = new ProgressBar { IsIndeterminate = true };
        var hits = new StackPanel { Spacing = 4 };
        content.Children.Add(status);
        content.Children.Add(busy);
        content.Children.Add(new ScrollViewer { Content = hits, MaxHeight = 440 });
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = $"Mit KI suchen: „{question}“",
            Content = content,
            CloseButtonText = "Schließen",
        };
        dialog.Resources["ContentDialogMaxWidth"] = 640.0;
        dialog.Opened += async (_, _) =>
        {
            try
            {
                var result = await AppCore.Run(e => e.AiSearch(question, withTrash));
                busy.Visibility = Visibility.Collapsed;
                status.Text = result.hits.Count == 0
                    ? "Die KI hat nichts Passendes gefunden." + (result.note.Length > 0 ? " " + result.note : string.Empty)
                    : result.note;
                status.Visibility = Ui.Visible(status.Text.Length > 0);
                var n = 0;
                foreach (var hit in result.hits)
                {
                    var row = hit.row;
                    var lines = new StackPanel { Spacing = 1 };
                    var top = new Grid { ColumnSpacing = 10 };
                    top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                    top.Children.Add(new TextBlock { Text = row.sender, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis });
                    var date = new TextBlock { Text = row.dateLabel, FontSize = 12, Foreground = Ui.Brush(c.textSecondary) };
                    Grid.SetColumn(date, 1);
                    top.Children.Add(date);
                    lines.Children.Add(top);
                    lines.Children.Add(new TextBlock { Text = row.subject, TextTrimming = TextTrimming.CharacterEllipsis });
                    var why = row.place.Length > 0 ? row.place + "  ·  " + hit.reason : hit.reason;
                    if (why.Length > 0)
                        lines.Children.Add(new TextBlock { Text = why, FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap, MaxLines = 2 });
                    var button = new Button
                    {
                        Content = lines,
                        HorizontalAlignment = HorizontalAlignment.Stretch,
                        HorizontalContentAlignment = HorizontalAlignment.Stretch,
                        Background = Ui.Brush(c.list),
                        BorderThickness = new Thickness(0),
                        Padding = new Thickness(12, 8, 12, 8),
                        CornerRadius = new CornerRadius(8),
                    };
                    AutomationProperties.SetAutomationId(button, "AiSearchHit" + n++);
                    AutomationProperties.SetName(button, row.sender + ": " + row.subject);
                    button.Click += (_, _) =>
                    {
                        chosen = row;
                        dialog.Hide();
                    };
                    hits.Children.Add(button);
                }
            }
            catch (Exception ex)
            {
                Log.Write("Mit KI suchen: " + ex);
                busy.Visibility = Visibility.Collapsed;
                status.Text = ex.Message;
            }
        };
        await dialog.ShowAsync();
        return chosen;
    }
}
