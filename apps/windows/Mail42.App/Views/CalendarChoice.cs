using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// „In welchen Kalender?“ beim Eintragen eines Termins aus einer Mail (Kai, 12.12.2026). Gibt es nur einen
/// passenden Kalender, wird nicht gefragt.
/// </summary>
public static class CalendarChoice
{
    /// <summary>Trägt den Termin aus der Mail ein. Gibt null zurück, wenn abgebrochen wurde.</summary>
    public static async Task<EventHint?> EnterAsync(XamlRoot root, ElementTheme theme, long messageId)
    {
        var calendars = await AppCore.Run(en => en.EventTargetCalendars());
        if (calendars.Count <= 1) return await AppCore.Run(en => en.EnterEventHint(messageId));

        var list = new ListView { SelectionMode = ListViewSelectionMode.Single, MaxHeight = 360 };
        AutomationProperties.SetAutomationId(list, "CalendarChoice");
        foreach (var calendar in calendars)
        {
            var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Padding = new Thickness(0, 6, 0, 6) };
            line.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse
            {
                Width = 10,
                Height = 10,
                Fill = Ui.Brush(calendar.color),
                VerticalAlignment = VerticalAlignment.Center,
            });
            var text = new StackPanel();
            text.Children.Add(new TextBlock { Text = calendar.name });
            if (calendar.source.Length > 0)
                text.Children.Add(new TextBlock { Text = calendar.source, FontSize = 12, Opacity = 0.65 });
            line.Children.Add(text);
            var item = new ListViewItem { Content = line, Tag = calendar.id };
            AutomationProperties.SetName(item, calendar.name);
            list.Items.Add(item);
        }
        list.SelectedIndex = Math.Max(0, calendars.FindIndex(c => c.isDefault));

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "In welchen Kalender?",
            Content = list,
            PrimaryButtonText = "Eintragen",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
        };
        var picked = false;
        list.DoubleTapped += (_, _) =>
        {
            picked = true;
            dialog.Hide();
        };
        var result = await dialog.ShowAsync();
        if (result != ContentDialogResult.Primary && !picked) return null;
        var id = list.SelectedItem is ListViewItem { Tag: long chosen } ? chosen : calendars[0].id;
        return await AppCore.Run(en => en.EnterEventHintIn(messageId, id));
    }
}
