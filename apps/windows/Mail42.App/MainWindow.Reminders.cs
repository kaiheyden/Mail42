using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42;

/// <summary>
/// Erinnerungen an Termine: kleine Karten unten rechts, bis man sie wegklickt („OK“) oder auf später schiebt.
/// Welche fällig sind, weiß der Kern; hier wird etwa jede halbe Minute gefragt und gezeichnet.
/// Ist Mail42 nicht im Vordergrund, kommt zusätzlich eine Windows-Benachrichtigung.
/// </summary>
public sealed partial class MainWindow
{
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _reminderTimer;
    private readonly HashSet<string> _remindersAnnounced = new();
    private bool _remindersBusy;

    private void StartReminders()
    {
        _reminderTimer = DispatcherQueue.CreateTimer();
        _reminderTimer.Interval = TimeSpan.FromSeconds(30);
        _reminderTimer.IsRepeating = true;
        _reminderTimer.Tick += (_, _) => CheckReminders();
        _reminderTimer.Start();
        CheckReminders();
    }

    /// <summary>Sofort nachsehen, ob eine Erinnerung fällig ist (auch nach dem Speichern eines Termins).</summary>
    public async void CheckReminders()
    {
        if (_remindersBusy) return;
        _remindersBusy = true;
        try
        {
            var due = await AppCore.Run(en => en.DueReminders());
            DrawReminders(due);
        }
        catch (Exception ex)
        {
            Log.Write("Erinnerungen: " + ex.Message);
        }
        finally
        {
            _remindersBusy = false;
        }
    }

    /// <summary>
    /// Kai 14.12.2026: Keine Erinnerungskarte über dem Startbild, der Startseite oder der Begrüßung,
    /// dort reichen die Kacheln. Sonst wie bisher unten rechts.
    /// </summary>
    private void UpdateRemindersVisible()
    {
        var quiet = _intro != null || HomeHost.Visibility == Visibility.Visible || _currentKey == "welcome";
        Reminders.Visibility = quiet ? Visibility.Collapsed : Visibility.Visible;
    }

    private void DrawReminders(List<Reminder> due)
    {
        UpdateRemindersVisible();
        var c = ThemeService.For(Root.ActualTheme).colors;
        Reminders.Children.Clear();
        // Mehr als vier Karten übereinander wären keine Hilfe mehr; die übrigen rücken nach.
        var index = 0;
        foreach (var reminder in due.Take(4))
        {
            Reminders.Children.Add(ReminderCard(reminder, index++, c));
            var key = $"{reminder.eventId}:{reminder.start}";
            if (_remindersAnnounced.Add(key) && !_active && ThemeService.Settings.notifications)
            {
                Notifier.Show($"{reminder.title} · {reminder.distance}", reminder.location.Length > 0 ? $"{reminder.whenLabel} · {reminder.location}" : reminder.whenLabel);
            }
        }
    }

    private FrameworkElement ReminderCard(Reminder reminder, int index, ThemeColors c)
    {
        var text = new StackPanel { Spacing = 2 };
        text.Children.Add(new TextBlock
        {
            Text = reminder.distance.ToUpperInvariant(),
            FontSize = 10.5,
            FontWeight = FontWeights.Medium,
            CharacterSpacing = 80,
            Foreground = Ui.Brush(c.textSecondary),
        });
        text.Children.Add(new TextBlock
        {
            Text = reminder.title,
            FontSize = 14,
            FontWeight = FontWeights.SemiBold,
            Foreground = Ui.Brush(c.textPrimary),
            TextTrimming = TextTrimming.CharacterEllipsis,
        });
        text.Children.Add(new TextBlock
        {
            Text = reminder.location.Length > 0 ? $"{reminder.whenLabel} · {reminder.location}" : reminder.whenLabel,
            FontSize = 12,
            Foreground = Ui.Brush(c.textSecondary),
            TextWrapping = TextWrapping.Wrap,
            MaxLines = 2,
            TextTrimming = TextTrimming.CharacterEllipsis,
        });

        Button Action(string label, string id, bool strong, uint again)
        {
            var button = new Button
            {
                Content = label,
                Height = 28,
                MinHeight = 28,
                MinWidth = 0,
                Padding = new Thickness(12, 0, 12, 0),
                CornerRadius = new CornerRadius(8),
                FontSize = 12.5,
                FontWeight = strong ? FontWeights.SemiBold : FontWeights.Normal,
                BorderThickness = new Thickness(0),
                Background = Ui.Brush(strong ? c.textPrimary : c.surface),
                Foreground = Ui.Brush(strong ? c.list : c.textPrimary),
            };
            button.Resources["ButtonBackgroundPointerOver"] = button.Background;
            button.Resources["ButtonBackgroundPressed"] = button.Background;
            button.Resources["ButtonForegroundPointerOver"] = button.Foreground;
            button.Resources["ButtonForegroundPressed"] = button.Foreground;
            AutomationProperties.SetAutomationId(button, id + index);
            AutomationProperties.SetName(button, $"{label}: {reminder.title}");
            button.Click += async (_, _) =>
            {
                try
                {
                    await AppCore.Run(en => en.ReminderDone(reminder.eventId, reminder.start, again));
                }
                catch (Exception ex)
                {
                    Log.Write("Erinnerung: " + ex.Message);
                }
                CheckReminders();
            };
            return button;
        }

        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 8, 0, 0) };
        actions.Children.Add(Action("In 5 Minuten", "ReminderLater", false, 5));
        actions.Children.Add(Action("OK", "ReminderOk", true, 0));
        text.Children.Add(actions);

        var row = new Grid { ColumnSpacing = 12 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(new Border { Width = 3, CornerRadius = new CornerRadius(1.5), Background = Ui.Brush(reminder.color) });
        Grid.SetColumn(text, 1);
        row.Children.Add(text);

        var card = new Border
        {
            Child = row,
            Padding = new Thickness(14, 12, 12, 12),
            CornerRadius = new CornerRadius(14),
            Background = Ui.Brush(c.list),
            BorderBrush = Ui.Brush(c.separator),
            BorderThickness = new Thickness(1),
            Shadow = new ThemeShadow(),
            Translation = new System.Numerics.Vector3(0, 0, 24),
        };
        AutomationProperties.SetAutomationId(card, "Reminder" + index);
        AutomationProperties.SetName(card, $"Erinnerung: {reminder.title}, {reminder.distance}");
        return card;
    }
}
