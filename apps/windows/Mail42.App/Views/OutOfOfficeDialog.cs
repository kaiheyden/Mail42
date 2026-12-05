using System.Globalization;
using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// Abwesenheitsnotiz eines Kontos: ein- und ausschalten, Betreff, Text und auf Wunsch ein Zeitraum.
/// Die Notiz liegt auf dem Mailserver und antwortet auch, wenn Mail42 aus ist.
/// </summary>
public static class OutOfOfficeDialog
{
    private static DateTimeOffset? Day(string day) =>
        DateTime.TryParseExact(day, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d)
            ? new DateTimeOffset(DateTime.SpecifyKind(d, DateTimeKind.Local))
            : null;

    private static string Day(DateTimeOffset? date) =>
        date is { } d ? d.LocalDateTime.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) : string.Empty;

    public static async Task ShowAsync(XamlRoot root, ElementTheme theme, Account account)
    {
        var c = ThemeService.For(theme).colors;
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "Abwesenheitsnotiz · " + account.label,
            CloseButtonText = "Schließen",
        };
        dialog.Resources["ContentDialogMaxWidth"] = 640.0;

        OutOfOffice state;
        try
        {
            state = await AppCore.Run(en => en.OutOfOffice(account.id));
        }
        catch (Exception e)
        {
            Log.Write("Abwesenheitsnotiz lesen: " + e);
            state = new OutOfOffice(false, e.Message, false, string.Empty, string.Empty, string.Empty, string.Empty);
        }

        var hint = new TextBlock { Text = state.hint, FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(hint, "OooHint");
        if (!state.supported)
        {
            // Dieses Konto kann die Notiz nicht über Mail42 einstellen: ehrlich sagen, warum.
            hint.FontSize = 14;
            hint.Foreground = Ui.Brush(c.textPrimary);
            dialog.Content = new StackPanel { Width = 480, Children = { hint } };
            await dialog.ShowAsync();
            return;
        }

        var active = new ToggleSwitch { Header = "Automatisch antworten", OnContent = "Ein", OffContent = "Aus", IsOn = state.active, MinWidth = 0 };
        var subject = new TextBox { Header = "Betreff", Text = state.subject, PlaceholderText = "Abwesenheitsnotiz" };
        var text = new TextBox
        {
            Header = "Text",
            Text = state.text.Replace("\r\n", "\n").Replace("\n", "\r"),
            AcceptsReturn = true,
            TextWrapping = TextWrapping.Wrap,
            Height = 150,
            PlaceholderText = "Guten Tag,\rich bin bis zum … nicht im Büro. In dringenden Fällen erreichen Sie …",
        };
        ScrollViewer.SetVerticalScrollBarVisibility(text, ScrollBarVisibility.Auto);
        CalendarDatePicker Picker(string header, string day) => new()
        {
            Header = header,
            Date = Day(day),
            PlaceholderText = "Kein Datum",
            FirstDayOfWeek = Windows.Globalization.DayOfWeek.Monday,
            DateFormat = "{day.integer}. {month.full} {year.full}",
            MinWidth = 210,
        };
        var from = Picker("Erster Tag (leer = ab sofort)", state.fromDay);
        var until = Picker("Letzter Tag (leer = bis zum Ausschalten)", state.untilDay);
        var status = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.danger), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };

        AutomationProperties.SetAutomationId(active, "OooActive");
        AutomationProperties.SetAutomationId(subject, "OooSubject");
        AutomationProperties.SetAutomationId(text, "OooText");
        AutomationProperties.SetAutomationId(from, "OooFrom");
        AutomationProperties.SetAutomationId(until, "OooUntil");
        AutomationProperties.SetAutomationId(status, "OooStatus");

        var days = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 16 };
        days.Children.Add(from);
        days.Children.Add(until);
        var panel = new StackPanel { Spacing = 14, Width = 520 };
        panel.Children.Add(active);
        panel.Children.Add(subject);
        panel.Children.Add(text);
        panel.Children.Add(days);
        panel.Children.Add(hint);
        panel.Children.Add(status);
        text.TextChanged += (_, _) => status.Visibility = Visibility.Collapsed;

        dialog.Content = panel;
        dialog.PrimaryButtonText = "Speichern";
        dialog.CloseButtonText = "Abbrechen";
        dialog.DefaultButton = ContentDialogButton.Primary;
        dialog.PrimaryButtonClick += async (_, args) =>
        {
            var wait = args.GetDeferral();
            try
            {
                var wanted = state with
                {
                    active = active.IsOn,
                    subject = subject.Text.Trim(),
                    text = text.Text.Replace("\r\n", "\n").Replace("\r", "\n").Trim(),
                    fromDay = Day(from.Date),
                    untilDay = Day(until.Date),
                };
                var saved = await AppCore.Run(en => en.SetOutOfOffice(account.id, wanted));
                App.Window?.ShowMessage(saved.active ? "Abwesenheitsnotiz ist eingeschaltet" : "Abwesenheitsnotiz ist ausgeschaltet");
            }
            catch (Exception e)
            {
                args.Cancel = true;
                status.Text = e.Message;
                status.Visibility = Visibility.Visible;
            }
            finally
            {
                wait.Complete();
            }
        };
        await dialog.ShowAsync();
    }
}
