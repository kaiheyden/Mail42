using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;

namespace Mail42.Views;

/// <summary>
/// Zusammenfassung oder Antwortvorschlag der KI zu einer Mail. Das Fenster geht sofort auf und zeigt,
/// dass gerechnet wird. Bei einem Antwortvorschlag gibt es den Text zurück, wenn er übernommen werden soll.
/// </summary>
public static class AiDialog
{
    public static async Task<string> ShowAsync(XamlRoot root, ElementTheme theme, long messageId, bool reply)
    {
        var c = ThemeService.For(theme).colors;
        var taken = string.Empty;
        var answer = string.Empty;

        var busy = new ProgressRing { Width = 18, Height = 18, IsActive = true, VerticalAlignment = VerticalAlignment.Center };
        var busyText = new TextBlock { Text = Ui.Playful ? "Deep Thought denkt nach …" : "Die KI denkt nach …", FontSize = 13.5, Foreground = Ui.Brush(c.textSecondary), VerticalAlignment = VerticalAlignment.Center };
        var waiting = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Margin = new Thickness(0, 6, 0, 6) };
        waiting.Children.Add(busy);
        waiting.Children.Add(busyText);
        AutomationProperties.SetAutomationId(waiting, "AiBusy");

        var text = new TextBlock { FontSize = 14, LineHeight = 21, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, Visibility = Visibility.Collapsed };
        AutomationProperties.SetAutomationId(text, "AiText");
        var source = new TextBlock { FontSize = 12, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        AutomationProperties.SetAutomationId(source, "AiSource");
        var status = new TextBlock { FontSize = 13.5, Foreground = Ui.Brush(c.danger), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        AutomationProperties.SetAutomationId(status, "AiStatus");

        var panel = new StackPanel { Spacing = 12, Width = 520 };
        panel.Children.Add(waiting);
        panel.Children.Add(text);
        panel.Children.Add(source);
        panel.Children.Add(status);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = reply ? "Antwortvorschlag" : "Zusammenfassung",
            Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxHeight = 460, Padding = new Thickness(0, 0, 14, 0) },
            PrimaryButtonText = reply ? "In Antwort übernehmen" : "Kopieren",
            CloseButtonText = "Schließen",
            DefaultButton = ContentDialogButton.Primary,
            IsPrimaryButtonEnabled = false,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 640.0;

        dialog.PrimaryButtonClick += (_, args) =>
        {
            if (reply)
            {
                taken = answer;
                return;
            }
            try
            {
                var package = new DataPackage();
                package.SetText(answer.Replace("\n", "\r\n"));
                Clipboard.SetContent(package);
                Clipboard.Flush();
            }
            catch (Exception e)
            {
                args.Cancel = true;
                status.Text = e.Message;
                status.Visibility = Visibility.Visible;
            }
        };

        async void Ask()
        {
            try
            {
                var result = await AppCore.Run(en => reply ? en.AiReply(messageId) : en.AiSummary(messageId));
                answer = result.text;
                text.Text = result.text.Replace("\r\n", "\n");
                text.Visibility = Visibility.Visible;
                source.Text = result.note.Length > 0 ? result.note : "Von: " + result.source + ". Bitte vor dem Verwenden prüfen.";
                source.Visibility = Visibility.Visible;
                dialog.IsPrimaryButtonEnabled = true;
            }
            catch (Exception e)
            {
                Log.Write("KI: " + e.Message);
                status.Text = e.Message;
                status.Visibility = Visibility.Visible;
            }
            finally
            {
                busy.IsActive = false;
                waiting.Visibility = Visibility.Collapsed;
            }
        }

        dialog.Opened += (_, _) => Ask();
        await dialog.ShowAsync();
        return taken;
    }
}
