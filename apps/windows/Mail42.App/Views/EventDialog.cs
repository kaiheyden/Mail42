using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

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
        // Ein einzelner Termin einer Serie: Wiederholung und Kalender gehören zur Serie.
        var single = draft.seriesId != 0;
        var existing = draft.id != 0 || single;
        var occurrenceStart = draft.start;
        var changed = false;
        List<CalendarEvent>? pickDays = null;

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
        // Teilnehmer: eine ruhige Liste mit dem Stand der Antwort, darunter das Feld zum Hinzufügen.
        var attendees = draft.attendees.ToList();
        var people = new StackPanel { Spacing = 2 };
        var addBox = new AutoSuggestBox { PlaceholderText = "Name oder Mailadresse, Eingabe fügt hinzu", Visibility = Ui.Visible(draft.canInvite) };
        // Bei einem einzelnen Termin der eigenen Serie steht die Liste fest, Post geht trotzdem raus.
        var ownSingle = !draft.canInvite && draft.organizer == "" && draft.attendees.Count > 0;
        var peopleHead = new TextBlock { Text = draft.canInvite ? "Teilnehmer" : draft.organizer == "" ? "Teilnehmer der Serie" : $"Teilnehmer · eingeladen von {draft.organizer}", Foreground = Ui.Brush(c.textPrimary) };
        var peoplePanel = new StackPanel { Spacing = 6, Visibility = Ui.Visible(draft.canInvite || attendees.Count > 0) };
        peoplePanel.Children.Add(peopleHead);
        peoplePanel.Children.Add(people);
        peoplePanel.Children.Add(addBox);
        ContentDialog? dialogRef = null;
        void DrawPeople()
        {
            people.Children.Clear();
            for (var i = 0; i < attendees.Count; i++)
            {
                var person = attendees[i];
                var row = new Grid { ColumnSpacing = 10, MinHeight = 30 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var who = new TextBlock { FontSize = 13, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
                if (person.name.Length > 0)
                {
                    who.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = person.name, Foreground = Ui.Brush(c.textPrimary) });
                    who.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = "  " + person.email, Foreground = Ui.Brush(c.textSecondary) });
                }
                else
                {
                    who.Inlines.Add(new Microsoft.UI.Xaml.Documents.Run { Text = person.email, Foreground = Ui.Brush(c.textPrimary) });
                }
                row.Children.Add(who);
                var state = new TextBlock
                {
                    Text = person.statusLabel.Length > 0 ? person.statusLabel : "Wird eingeladen",
                    FontSize = 12,
                    VerticalAlignment = VerticalAlignment.Center,
                    Foreground = person.status switch
                    {
                        "accepted" => Ui.Brush("#22A06B"),
                        "declined" => Ui.Brush(c.danger),
                        _ => Ui.Brush(c.textSecondary),
                    },
                };
                AutomationProperties.SetAutomationId(state, "EventAttendeeState" + i);
                Grid.SetColumn(state, 1);
                row.Children.Add(state);
                if (draft.canInvite)
                {
                    var remove = new Button
                    {
                        Content = new FontIcon { Glyph = "\uE711", FontSize = 9, Foreground = Ui.Brush(c.textSecondary) },
                        Width = 26,
                        Height = 26,
                        MinHeight = 26,
                        MinWidth = 26,
                        Padding = new Thickness(0),
                        CornerRadius = new CornerRadius(13),
                        BorderThickness = new Thickness(0),
                        Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                    };
                    AutomationProperties.SetAutomationId(remove, "EventAttendeeRemove" + i);
                    AutomationProperties.SetName(remove, person.email + " entfernen");
                    ToolTipService.SetToolTip(remove, "Entfernen");
                    remove.Click += (_, _) =>
                    {
                        attendees.Remove(person);
                        DrawPeople();
                    };
                    Grid.SetColumn(remove, 2);
                    row.Children.Add(remove);
                }
                people.Children.Add(row);
            }
            // Mit Teilnehmern geht beim Speichern Post raus: Das soll der Knopf sagen.
            if (dialogRef != null && draft.canInvite) dialogRef.PrimaryButtonText = attendees.Count > 0 ? "Speichern und senden" : "Speichern";
        }
        // Nimmt, was im Feld steht, in die Liste auf: mehrere Adressen mit Komma oder Semikolon getrennt.
        void AddTyped(string text)
        {
            foreach (var part in text.Split(new[] { ',', ';' }, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            {
                if (attendees.Any(a => part.Contains(a.email, StringComparison.OrdinalIgnoreCase))) continue;
                attendees.Add(new Attendee(name: "", email: part, status: "", statusLabel: ""));
            }
            addBox.Text = "";
            DrawPeople();
        }
        addBox.TextChanged += async (sender, args) =>
        {
            if (args.Reason != AutoSuggestionBoxTextChangeReason.UserInput) return;
            var token = sender.Text.Trim();
            if (token.Length < 2)
            {
                sender.ItemsSource = null;
                return;
            }
            try
            {
                var found = await AppCore.Run(en => en.SuggestContacts(token));
                if (sender.Text.Trim() == token) sender.ItemsSource = found;
            }
            catch (Exception e)
            {
                Log.Write("Teilnehmer vorschlagen: " + e.Message);
            }
        };
        addBox.QuerySubmitted += (_, args) => AddTyped(args.ChosenSuggestion as string ?? args.QueryText);
        AutomationProperties.SetAutomationId(addBox, "EventAttendeeAdd");
        AutomationProperties.SetName(addBox, "Teilnehmer hinzufügen");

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

        var options = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 16, Visibility = Ui.Visible(!single) };
        options.Children.Add(repeat);
        options.Children.Add(calendar);

        var panel = new StackPanel { Spacing = 14, Width = 520 };
        panel.Children.Add(title);
        panel.Children.Add(Row("Beginn", startDate, startTime));
        panel.Children.Add(Row("Ende", endDate, endTime));
        var dayRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 16 };
        allDay.MinWidth = 230;
        dayRow.Children.Add(allDay);
        dayRow.Children.Add(reminder);
        panel.Children.Add(dayRow);
        panel.Children.Add(location);
        panel.Children.Add(peoplePanel);
        panel.Children.Add(options);
        panel.Children.Add(notes);
        panel.Children.Add(status);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = single ? "Einzelner Termin einer Serie" : existing ? "Termin" : "Neuer Termin",
            Content = panel,
            PrimaryButtonText = ownSingle ? "Speichern und senden" : "Speichern",
            SecondaryButtonText = existing ? (draft.repeat == RepeatRule.None ? "Löschen" : "Serie löschen") : "",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 640.0;
        dialogRef = dialog;
        DrawPeople();
        dialog.Opened += (_, _) =>
        {
            if (!existing) title.Focus(FocusState.Programmatic);
        };

        // Nur wenn Post rausging oder etwas nicht geklappt hat, kommt eine kurze Meldung.
        void Tell(SendOutcome outcome)
        {
            if (outcome.warning.Length > 0) App.Window?.ShowMessage($"{outcome.message}. {outcome.warning}");
            else if (outcome.message.Contains(',')) App.Window?.ShowMessage(outcome.message);
        }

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
                // Was noch im Feld steht, zählt mit.
                if (draft.canInvite && addBox.Text.Trim().Length > 0) AddTyped(addBox.Text);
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
                    attendees = attendees,
                };
                var outcome = await AppCore.Run(en => en.SaveEventAndInvite(filled));
                changed = true;
                Tell(outcome);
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
                if (single && draft.id == 0)
                {
                    // Noch die Serie selbst: Sie lässt nur diesen einen Termin aus.
                    Tell(await AppCore.Run(en => en.DeleteOccurrenceAndCancel(draft.seriesId, occurrenceStart)));
                }
                else
                {
                    // Kai 11.12.2026: Bei Serien und mehrtägigen Terminen nicht einfach alles löschen, sondern fragen,
                    // welche Tage. Die Auswahl kommt erst, wenn dieser Dialog zu ist (WinUI zeigt nur einen zugleich).
                    // Ein einzeln geänderter Termin einer Serie wird einfach gelöscht, nur die ganze Serie fragt.
                    var days = single ? new List<CalendarEvent>() : await AppCore.Run(en => en.SeriesDays(draft.id));
                    if (days.Count > 1)
                    {
                        pickDays = days;
                        return;
                    }
                    Tell(await AppCore.Run(en => en.DeleteEventAndCancel(draft.id)));
                }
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
        if (pickDays is { } offered)
        {
            var picked = await PickDaysAsync(root, theme, offered);
            if (picked.Count > 0)
            {
                try
                {
                    Tell(await AppCore.Run(en => en.DeleteSeriesDays(draft.id, picked)));
                    changed = true;
                }
                catch (Exception e)
                {
                    App.Window?.ShowMessage(e.Message);
                }
            }
        }
        return changed;
    }

    /// <summary>„Welche Tage löschen?“ mit einem Haken je Tag; nichts ist vorab angehakt.</summary>
    private static async Task<List<CalendarEvent>> PickDaysAsync(XamlRoot root, ElementTheme theme, List<CalendarEvent> days)
    {
        var boxes = new List<(CheckBox Box, CalendarEvent Day)>();
        var list = new StackPanel { Spacing = 2 };
        AutomationProperties.SetAutomationId(list, "SeriesDays");
        var all = new CheckBox { Content = "Alle Tage", FontWeight = Microsoft.UI.Text.FontWeights.SemiBold };
        AutomationProperties.SetAutomationId(all, "SeriesDayAll");
        list.Children.Add(all);
        for (var i = 0; i < days.Count; i++)
        {
            var day = days[i];
            var box = new CheckBox { Content = string.IsNullOrEmpty(day.whenLabel) ? day.startLabel : day.whenLabel };
            AutomationProperties.SetAutomationId(box, $"SeriesDay{i}");
            boxes.Add((box, day));
            list.Children.Add(box);
        }
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "Welche Tage löschen?",
            Content = new ScrollViewer { Content = list, MaxHeight = 420 },
            PrimaryButtonText = "Löschen",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Close,
            IsPrimaryButtonEnabled = false,
        };
        void Refresh() => dialog.IsPrimaryButtonEnabled = boxes.Any(b => b.Box.IsChecked == true);
        all.Click += (_, _) =>
        {
            foreach (var (box, _) in boxes) box.IsChecked = all.IsChecked == true;
            Refresh();
        };
        foreach (var (box, _) in boxes) box.Click += (_, _) => Refresh();
        var result = await dialog.ShowAsync();
        if (result != ContentDialogResult.Primary) return new();
        return boxes.Where(b => b.Box.IsChecked == true).Select(b => b.Day).ToList();
    }
}
