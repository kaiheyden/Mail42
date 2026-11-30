using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// Startseite: Begrüßung, ein Satz, eine Liste „Das braucht dich“ und drei kleine Zähler.
/// Inhalt und Regeln kommen komplett aus dem Kern.
/// </summary>
public sealed partial class HomeView : UserControl
{
    private string _focusKey = "smart:reply";

    public HomeView()
    {
        InitializeComponent();
        Loaded += async (_, _) => await LoadAsync();
    }

    public async Task LoadAsync()
    {
        var dark = App.Window?.IsDark ?? false;
        try
        {
            var home = await AppCore.Run(e => e.Home(dark));
            Greeting.Text = home.greeting;
            DateLabel.Text = home.dateLabel;
            Brief.Text = home.brief;
            Note.Text = home.note;

            var focus = home.focus;
            _focusKey = focus.mailboxKey;
            FocusTitle.Text = focus.title;
            FocusList.ItemsSource = focus.cards;
            FocusEmpty.Text = focus.emptyText;
            FocusEmpty.Visibility = Ui.Visible(focus.cards.Count == 0);
            FocusMore.Content = $"Alle {focus.count} anzeigen";
            FocusMore.Visibility = Ui.Visible(focus.count > focus.cards.Count);
            Counters.ItemsSource = home.counters.Select(c => new CounterItem(c.value.ToString(), c.title, c.mailboxKey)).ToList();
        }
        catch (Exception ex)
        {
            Log.Write("Startseite: " + ex);
            Note.Text = ex.Message;
        }
    }

    private void Card_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: long id }) App.Window?.Navigate(_focusKey, id);
    }

    private void FocusMore_Click(object sender, RoutedEventArgs e) => App.Window?.Navigate(_focusKey);

    private void Counter_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string key }) App.Window?.Navigate(key);
    }
}

/// <summary>Kleiner Zähler der Startseite, fertig zum Anzeigen.</summary>
public sealed record CounterItem(string Value, string Title, string Key);
