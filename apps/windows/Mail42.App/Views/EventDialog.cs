using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// Ein Termin zum Anlegen oder Bearbeiten: Titel, Zeit, Ort, Wiederholung, Kalender, Notizen.
/// Gibt true zurück, wenn gespeichert oder gelöscht wurde.
/// </summary>
public static class EventDialog
{
    private static readonly (RepeatRule Rule, string Title)[] Repeats =
    {
        (RepeatRule.None, "Einmalig"),
        (RepeatRule.Daily, "Jeden Tag"),
        (RepeatRule.Weekly, "Jede Woche"),
        (RepeatRule.EveryTwoWeeks, "Alle zwei Wochen"),
        (RepeatRule.Monthly, "Jeden Monat"),
        (RepeatRule.Yearly, "Jedes Jahr"),
    };

    private static DateTime Local(long unix) => DateTimeOffset.FromUnixTimeSeconds(unix).LocalDateTime;

    private static long Unix(DateTimeOffset? date, TimeSpan time)
    {
        var d = (date ?? DateTimeOffset.Now).LocalDateTime.Date;
        return new DateTimeOffset(DateTime.SpecifyKind(d + time, DateTimeKind.Local)).ToUnixTimeSeconds();
    }

    public static async Task<bool> ShowAsync(XamlRoot root, ElementTheme theme, EventDraft draft)
    {
        var c = ThemeService.For(theme).colors;
        var (calendars, reminders) = await AppCore.Run(en => (en.Calendars(), en.ReminderChoices(draft.reminderMinutes)));
        var existing = draft.id != 0;
        var changed = false;

        var title = new TextBox { PlaceholderText = "Titel", FontSize = 18, Text = draft.title };
        var allDay = new ToggleSwitch { Header = "Ganztägig", OnContent = "Ja", OffContent = "Nein", IsOn = draft.allDay, MinWidth = 0 };
        CalendarDatePicker Date(long unix) => new()
        {
            Date = new DateTimeOffset(Local(unix).Date),
            FirstDayOfWeek = Windows.Globalization.DayOfWeek.Monday,
            DateFormat = "{dayofweek.abbreviated}, {day.integer}. {month.full} {year.full}",
            MinWidth = 230,
        };
        TimePicker Time(long unix) => new()
        {
            Time = Local(unix).TimeOfDay,
            ClockIdentifier = "24HourClock",
            MinuteIncrement = 5,
            MinWidth = 150,
        };
        var startDate = Date(draft.start);
        var startTime = Time(draft.start);
        var endDate = Date(draft.end);
        var endTime = Time(draft.end);
        var location = new TextBox { Header = "Ort", Text = draft.location, PlaceholderText = "Wo findet es statt?" };
        var repeat = new ComboBox { Header = "Wiederholung", MinWidth = 230 };
        foreach (var (_, name) in Repeats) repeat.Items.Add(name);
        if (draft.repeat == RepeatRule.Custom) repeat.Items.Add("Eigene Regel (bleibt erhalten)");
        repeat.SelectedIndex = draft.repeat == RepeatRule.Custom ? Repeats.Length : Math.Max(0, Array.FindIndex(Repeats, r => r.Rule == draft.repeat));
        var calendar = new ComboBox { Header = "Kalender", MinWidth = 230 };
        foreach (var info in calendars) calendar.Items.Add(info.remote ? $"{info.name} ({info.source})" : info.name);
        calendar.SelectedIndex = Math.Max(0, calendars.FindIndex(k => k.id == draft.calendarId));
        var reminder = new ComboBox { Header = "Erinnerung", MinWidth = 230 };
        foreach (var choice in reminders) reminder.Items.Add(choice.label);
        reminder.SelectedIndex = Math.Max(0, reminders.FindIndex(r => r.minutes == draft.reminderMinutes));
        var notes = new TextBox { Header = "Notizen", Text = draft.notes.Replace("\n", "\r"), AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 96 };
        ScrollViewer.SetVerticalScrollBarVisibility(notes, ScrollBarVisibility.Auto);
        var status = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.danger), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };

        AutomationProperties.SetAutomationId(title, "EventTitle");
        AutomationProperties.SetName(title, "Titel");
        AutomationProperties.SetAutomationId(allDay, "EventAllDay");
        AutomationProperties.SetAutomationId(startDate, "EventStartDate");
        AutomationProperties.SetAutomationId(startTime, "EventStartTime");
        AutomationProperties.SetAutomationId(endDate, "EventEndDate");
        AutomationProperties.SetAutomationId(endTime, "EventEndTime");
        AutomationProperties.SetAutomationId(location, "EventLocation");
        AutomationProperties.SetAutomationId(repeat, "EventRepeat");
        AutomationProperties.SetAutomationId(calendar, "EventCalendar");
        AutomationProperties.SetAutomationId(reminder, "EventReminder");
        AutomationProperties.SetAutomationId(notes, "EventNotes");
        AutomationProperties.SetAutomationId(status, "EventStatus");

        StackPanel Row(string label, FrameworkElement date, FrameworkElement time)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
            row.Children.Add(new TextBlock { Text = label, Width = 56, VerticalAlignment = VerticalAlignment.Center, Foreground = Ui.Brush(c.textSecondary) });
            row.Children.Add(date);
            row.Children.Add(time);
            return row;
        }

        // Wer den Beginn verschiebt, verschiebt das Ende mit: Die Dauer bleibt.
        var length = Math.Max(0, draft.end - draft.start);
        var moving = false;
        void StartMoved()
        {
            if (moving) return;
            moving = true;
            var end = Local(Unix(startDate.Date, allDay.IsOn ? TimeSpan.Zero : startTime.Time) + length);
            endDate.Date = new DateTimeOffset(end.Date);
            if (!allDay.IsOn) endTime.Time = end.TimeOfDay;
            moving = false;
        }
        void EndMoved()
        {
            if (moving) return;
            length = Math.Max(0, Unix(endDate.Date, allDay.IsOn ? TimeSpan.Zero : endTime.Time) - Unix(startDate.Date, allDay.IsOn ? TimeSpan.Zero : startTime.Time));
        }
        startDate.DateChanged += (_, _) => StartMoved();
        startTime.TimeChanged += (_, _) => StartMoved();
        endDate.DateChanged += (_, _) => EndMoved();
        endTime.TimeChanged += (_, _) => EndMoved();
        void ShowTimes()
        {
            startTime.Visibility = Ui.Visible(!allDay.IsOn);
            endTime.Visibility = Ui.Visible(!allDay.IsOn);
        }
        allDay.Toggled += (_, _) =>
        {
            ShowTimes();
            EndMoved();
        };
        ShowTimes();

        // Ein Hinweis wie „braucht einen Titel“ verschwindet, sobald man weiterschreibt.
        title.TextChanged += (_, _) => status.Visibility = Visibility.Collapsed;

        var options = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 16 };
        options.Children.Add(repeat);
        options.Children.Add(calendar);

        var panel = new StackPanel { Spacing = 14, Width = 520 };
        panel.Children.Add(title);
        panel.Children.Add(Row("Beginn", startDate, startTime));
        panel.Children.Add(Row("Ende", endDate, endTime));
        panel.Children.Add(allDay);
        panel.Children.Add(location);
        panel.Children.Add(options);
        panel.Children.Add(reminder);
        panel.Children.Add(notes);
        panel.Children.Add(status);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = existing ? "Termin" : "Neuer Termin",
            Content = panel,
            PrimaryButtonText = "Speichern",
            SecondaryButtonText = existing ? (draft.repeat == RepeatRule.None ? "Löschen" : "Serie löschen") : "",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 640.0;
        dialog.Opened += (_, _) =>
        {
            if (!existing) title.Focus(FocusState.Programmatic);
        };

        void Fail(ContentDialogButtonClickEventArgs args, Exception e)
        {
            args.Cancel = true;
            status.Text = e.Message;
            status.Visibility = Visibility.Visible;
        }

        dialog.PrimaryButtonClick += async (_, args) =>
        {
            var wait = args.GetDeferral();
            try
            {
                var day = allDay.IsOn;
                var rule = repeat.SelectedIndex >= 0 && repeat.SelectedIndex < Repeats.Length ? Repeats[repeat.SelectedIndex].Rule : draft.repeat;
                var filled = draft with
                {
                    title = title.Text,
                    allDay = day,
                    start = Unix(startDate.Date, day ? TimeSpan.Zero : startTime.Time),
                    end = Unix(endDate.Date, day ? TimeSpan.Zero : endTime.Time),
                    location = location.Text,
                    notes = notes.Text.Replace("\r\n", "\n").Replace("\r", "\n"),
                    repeat = rule,
                    reminderMinutes = reminder.SelectedIndex >= 0 && reminder.SelectedIndex < reminders.Count ? reminders[reminder.SelectedIndex].minutes : draft.reminderMinutes,
                    calendarId = calendar.SelectedIndex >= 0 && calendar.SelectedIndex < calendars.Count ? calendars[calendar.SelectedIndex].id : draft.calendarId,
                };
                await AppCore.Run(en => en.SaveEvent(filled));
                changed = true;
            }
            catch (Exception e)
            {
                Fail(args, e);
            }
            finally
            {
                wait.Complete();
            }
        };
        dialog.SecondaryButtonClick += async (_, args) =>
        {
            var wait = args.GetDeferral();
            try
            {
                await AppCore.Run(en => en.DeleteEvent(draft.id));
                changed = true;
            }
            catch (Exception e)
            {
                Fail(args, e);
            }
            finally
            {
                wait.Complete();
            }
        };
        await dialog.ShowAsync();
        return changed;
    }
}
