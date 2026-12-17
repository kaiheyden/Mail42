using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// Rechtschreib- und Zeichensetzungsprüfung (Kai 14.12.2026), Knopf „ABC ✓“ in der Formatleiste.
/// Der Kern prüft nur den eigenen Text (ohne Zitat): ohne KI mit festen Regeln, mit KI das ganze Lektorat.
/// Jede Korrektur lässt sich einzeln übernehmen oder alle auf einmal.
/// </summary>
public sealed partial class ComposeWindow
{
    private bool _checking;

    private async void Check_Click(object sender, RoutedEventArgs e)
    {
        if (_checking) return;
        _checking = true;
        CheckIcon.Visibility = Visibility.Collapsed;
        CheckRing.IsActive = true;
        CheckRing.Visibility = Visibility.Visible;
        try
        {
            var text = BodyText;
            var result = await AppCore.Run(en => en.CheckText(text));
            // Kreisel weg, sobald das Ergebnis da ist (nicht erst, wenn der Dialog zu ist).
            CheckRing.IsActive = false;
            CheckRing.Visibility = Visibility.Collapsed;
            CheckIcon.Visibility = Visibility.Visible;
            await ShowCheckAsync(result);
        }
        catch (Exception ex)
        {
            Log.Write("Rechtschreibung: " + ex);
            App.Window?.ShowMessage("Prüfen hat nicht geklappt: " + ex.Message);
        }
        finally
        {
            CheckRing.IsActive = false;
            CheckRing.Visibility = Visibility.Collapsed;
            CheckIcon.Visibility = Visibility.Visible;
            _checking = false;
        }
    }

    /// <summary>Ersetzt das erste Vorkommen von <paramref name="from"/> im Text, die Formatierung bleibt.</summary>
    private bool ApplyFix(TextFix fix)
    {
        if (fix.from.Length == 0) return false;
        var range = Doc.GetRange(0, TextConstants.MaxUnitCount);
        var found = range.FindText(fix.from.Replace("\n", "\r"), TextConstants.MaxUnitCount, FindOptions.Case);
        if (found == 0) return false;
        range.Text = fix.to.Replace("\n", "\r");
        return true;
    }

    private async Task ShowCheckAsync(TextCheck check)
    {
        var c = ThemeService.For(Root.ActualTheme).colors;
        var open = check.fixes.ToList();
        var list = new StackPanel { Spacing = 4 };
        var note = new TextBlock { Text = check.note, FontSize = 12, Foreground = Ui.Brush(c.textTertiary), TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 0) };
        AutomationProperties.SetAutomationId(note, "CheckNote");
        var dialog = new ContentDialog
        {
            XamlRoot = Root.XamlRoot,
            RequestedTheme = Root.ActualTheme,
            CloseButtonText = "Fertig",
            DefaultButton = ContentDialogButton.Close,
        };
        void Fill()
        {
            list.Children.Clear();
            dialog.Title = open.Count == 0 ? "Alles in Ordnung" : "Rechtschreibung";
            dialog.PrimaryButtonText = open.Count > 1 ? "Alle übernehmen" : string.Empty;
            if (open.Count == 0)
            {
                list.Children.Add(new TextBlock
                {
                    Text = check.fixes.Count == 0 ? "Keine Fehler gefunden." : "Alle Korrekturen sind übernommen.",
                    Foreground = Ui.Brush(c.textSecondary),
                    TextWrapping = TextWrapping.Wrap,
                });
            }
            var index = 0;
            foreach (var fix in open)
            {
                var row = new Grid { ColumnSpacing = 10, Padding = new Thickness(0, 6, 0, 6) };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var text = new StackPanel();
                text.Children.Add(new TextBlock
                {
                    Text = fix.from,
                    Foreground = Ui.Brush(c.danger),
                    TextDecorations = Windows.UI.Text.TextDecorations.Strikethrough,
                    TextWrapping = TextWrapping.Wrap,
                    MaxLines = 2,
                });
                text.Children.Add(new TextBlock
                {
                    Text = fix.to,
                    Foreground = Ui.Brush("#2E9E5B"),
                    FontWeight = Microsoft.UI.Text.FontWeights.Medium,
                    TextWrapping = TextWrapping.Wrap,
                    MaxLines = 2,
                });
                if (fix.why.Length > 0)
                {
                    text.Children.Add(new TextBlock { Text = fix.why, FontSize = 12, Foreground = Ui.Brush(c.textTertiary), TextTrimming = TextTrimming.CharacterEllipsis });
                }
                row.Children.Add(text);
                var take = new HyperlinkButton { Content = "Übernehmen", VerticalAlignment = VerticalAlignment.Center };
                AutomationProperties.SetAutomationId(take, "CheckTake" + index);
                var current = fix;
                take.Click += (_, _) =>
                {
                    ApplyFix(current);
                    open.Remove(current);
                    Fill();
                };
                Grid.SetColumn(take, 1);
                row.Children.Add(take);
                list.Children.Add(row);
                index++;
            }
        }
        dialog.PrimaryButtonClick += (_, args) =>
        {
            foreach (var fix in open) ApplyFix(fix);
            open.Clear();
        };
        Fill();
        var content = new StackPanel { Width = 420 };
        content.Children.Add(list);
        if (check.note.Length > 0) content.Children.Add(note);
        dialog.Content = new ScrollViewer { Content = content, MaxHeight = 460, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        await dialog.ShowAsync();
    }
}
