using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Kalender und Adressbücher von einem Server (CalDAV und CardDAV): verbundene Server ansehen,
/// abgleichen, trennen und einen neuen verbinden. Gibt true zurück, wenn sich etwas geändert hat.
/// </summary>
public static class ServerDialog
{
    private static string Plural(uint n, string one, string many) => n == 1 ? $"1 {one}" : $"{n} {many}";

    public static async Task<bool> ShowAsync(XamlRoot root, ElementTheme theme)
    {
        var c = ThemeService.For(theme).colors;
        var changed = false;

        var list = new StackPanel { Spacing = 8 };
        var offers = new StackPanel { Spacing = 8 };
        var offerStatus = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        var sync = new Button { Content = "Jetzt abgleichen", CornerRadius = new CornerRadius(8), Visibility = Visibility.Collapsed };
        var syncStatus = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
        var address = new TextBox { Header = "Adresse des Servers", PlaceholderText = "cloud.beispiel.de/remote.php/dav" };
        var user = new TextBox { Header = "Benutzername" };
        var password = new PasswordBox { Header = "Passwort" };
        var connect = new Button { Content = "Verbinden", CornerRadius = new CornerRadius(8) };
        var busy = new ProgressRing { Width = 18, Height = 18, IsActive = false, VerticalAlignment = VerticalAlignment.Center };
        var status = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.danger), TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };

        AutomationProperties.SetAutomationId(list, "ServerList");
        AutomationProperties.SetAutomationId(offerStatus, "ServerAccountStatus");
        AutomationProperties.SetAutomationId(sync, "ServerSync");
        AutomationProperties.SetAutomationId(syncStatus, "ServerSyncStatus");
        AutomationProperties.SetAutomationId(address, "ServerAddress");
        AutomationProperties.SetAutomationId(user, "ServerUser");
        AutomationProperties.SetAutomationId(password, "ServerPassword");
        AutomationProperties.SetAutomationId(connect, "ServerConnect");
        AutomationProperties.SetAutomationId(status, "ServerStatus");

        // Konten, deren Kalender und Kontakte über dieselbe Anmeldung kommen (Google): ein Klick genügt.
        async Task LoadOffersAsync()
        {
            var accounts = await AppCore.Run(en => en.CalendarAccounts());
            offers.Children.Clear();
            foreach (var account in accounts)
            {
                var text = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
                text.Children.Add(new TextBlock { Text = $"Kalender und Kontakte von {account.name}", FontSize = 14, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), TextTrimming = TextTrimming.CharacterEllipsis });
                text.Children.Add(new TextBlock { Text = $"{account.email} · ohne zweites Passwort, über die Anmeldung des Kontos", FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextTrimming = TextTrimming.CharacterEllipsis });
                var join = new Button { Content = "Verbinden", CornerRadius = new CornerRadius(8), VerticalAlignment = VerticalAlignment.Center };
                AutomationProperties.SetAutomationId(join, "ServerAccount_" + account.email);
                var id = account.id;
                join.Click += async (_, _) =>
                {
                    join.IsEnabled = false;
                    offerStatus.Visibility = Visibility.Visible;
                    offerStatus.Foreground = Ui.Brush(c.textSecondary);
                    offerStatus.Text = "Suche Kalender und Adressbücher …";
                    try
                    {
                        var added = await AppCore.Run(en => en.ConnectAccountCalendar(id));
                        changed = true;
                        offerStatus.Text = $"{added.name} ist verbunden: {Plural(added.calendars, "Kalender", "Kalender")}, {Plural(added.addressBooks, "Adressbuch", "Adressbücher")}.";
                        await LoadAsync();
                    }
                    catch (Exception e)
                    {
                        join.IsEnabled = true;
                        offerStatus.Foreground = Ui.Brush(c.danger);
                        offerStatus.Text = e.Message;
                    }
                };
                var row = new Grid { ColumnSpacing = 12 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.Children.Add(text);
                Grid.SetColumn(join, 1);
                row.Children.Add(join);
                offers.Children.Add(new Border
                {
                    Child = row,
                    Padding = new Thickness(14, 10, 12, 11),
                    CornerRadius = new CornerRadius(10),
                    Background = Ui.Brush(c.surfaceStrong),
                });
            }
        }

        async Task LoadAsync()
        {
            await LoadOffersAsync();
            var connections = await AppCore.Run(en => en.DavConnections());
            list.Children.Clear();
            sync.Visibility = Ui.Visible(connections.Count > 0);
            if (connections.Count == 0)
            {
                list.Children.Add(new TextBlock
                {
                    Text = "Noch kein Server verbunden. Termine und Kontakte liegen im Moment nur auf diesem Gerät.",
                    FontSize = 13,
                    Foreground = Ui.Brush(c.textSecondary),
                    TextWrapping = TextWrapping.Wrap,
                });
                return;
            }
            foreach (var connection in connections)
            {
                var text = new StackPanel { Spacing = 2 };
                text.Children.Add(new TextBlock { Text = connection.name, FontSize = 14, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary) });
                text.Children.Add(new TextBlock
                {
                    Text = $"{connection.username} · {Plural(connection.calendars, "Kalender", "Kalender")}, {Plural(connection.addressBooks, "Adressbuch", "Adressbücher")}",
                    FontSize = 12.5,
                    Foreground = Ui.Brush(c.textSecondary),
                    TextTrimming = TextTrimming.CharacterEllipsis,
                });
                var failed = connection.error != "";
                text.Children.Add(new TextBlock
                {
                    Text = failed ? connection.error : connection.lastSyncLabel,
                    FontSize = 12,
                    Foreground = Ui.Brush(failed ? c.danger : c.textTertiary),
                    TextWrapping = TextWrapping.Wrap,
                });
                var remove = new Button { Content = "Trennen", CornerRadius = new CornerRadius(8), VerticalAlignment = VerticalAlignment.Center };
                AutomationProperties.SetAutomationId(remove, "ServerRemove_" + connection.name);
                ToolTipService.SetToolTip(remove, "Entfernt die Kalender und Adressbücher dieses Servers von diesem Gerät. Auf dem Server bleibt alles erhalten.");
                var id = connection.id;
                remove.Click += async (_, _) =>
                {
                    remove.IsEnabled = false;
                    try
                    {
                        await AppCore.Run(en => en.RemoveDavConnection(id));
                        changed = true;
                        await LoadAsync();
                    }
                    catch (Exception e)
                    {
                        remove.IsEnabled = true;
                        syncStatus.Text = e.Message;
                    }
                };
                var row = new Grid { ColumnSpacing = 12 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.Children.Add(text);
                Grid.SetColumn(remove, 1);
                row.Children.Add(remove);
                list.Children.Add(new Border
                {
                    Child = row,
                    Padding = new Thickness(14, 10, 12, 11),
                    CornerRadius = new CornerRadius(10),
                    BorderThickness = new Thickness(1),
                    BorderBrush = Ui.Brush(c.separator),
                });
            }
        }

        sync.Click += async (_, _) =>
        {
            sync.IsEnabled = false;
            syncStatus.Text = "Gleiche ab …";
            try
            {
                syncStatus.Text = await AppCore.Run(en => en.SyncCalendars());
                changed = true;
            }
            catch (Exception e)
            {
                syncStatus.Text = e.Message;
            }
            sync.IsEnabled = true;
            await LoadAsync();
        };

        async Task ConnectAsync()
        {
            if (!connect.IsEnabled) return;
            var (url, name, secret) = (address.Text.Trim(), user.Text.Trim(), password.Password);
            status.Foreground = Ui.Brush(c.danger);
            if (url == "")
            {
                status.Text = "Bitte die Adresse des Servers eintragen.";
                return;
            }
            connect.IsEnabled = false;
            busy.IsActive = true;
            status.Foreground = Ui.Brush(c.textSecondary);
            status.Text = "Suche Kalender und Adressbücher …";
            try
            {
                var added = await AppCore.Run(en => en.AddDavConnection(url, name, secret));
                changed = true;
                address.Text = "";
                user.Text = "";
                password.Password = "";
                status.Text = $"{added.name} ist verbunden: {Plural(added.calendars, "Kalender", "Kalender")}, {Plural(added.addressBooks, "Adressbuch", "Adressbücher")}.";
                await LoadAsync();
            }
            catch (Exception e)
            {
                status.Foreground = Ui.Brush(c.danger);
                status.Text = e.Message;
            }
            busy.IsActive = false;
            connect.IsEnabled = true;
        }
        connect.Click += async (_, _) => await ConnectAsync();
        password.KeyDown += async (_, e) =>
        {
            if (e.Key != Windows.System.VirtualKey.Enter) return;
            e.Handled = true;
            await ConnectAsync();
        };

        TextBlock Heading(string text) => new() { Text = text, FontSize = 15, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary) };

        var syncRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        syncRow.Children.Add(sync);
        syncRow.Children.Add(syncStatus);
        var connectRow = new Grid { ColumnSpacing = 12 };
        connectRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        connectRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        connectRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        connectRow.Children.Add(connect);
        Grid.SetColumn(busy, 1);
        connectRow.Children.Add(busy);
        Grid.SetColumn(status, 2);
        connectRow.Children.Add(status);
        var login = new Grid { ColumnSpacing = 14 };
        login.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        login.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        login.Children.Add(user);
        Grid.SetColumn(password, 1);
        login.Children.Add(password);

        // Kai 13.12.2026: Google-Kalender auch ohne Google-Mailkonto (nur Kalender und Kontakte, Anmeldung im Browser).
        var googleMail = new TextBox { Header = "Google-Adresse", PlaceholderText = "name@gmail.com" };
        var googleAdd = new Button { Content = "Google-Kalender hinzufügen", CornerRadius = new CornerRadius(8) };
        var googleStatus = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetAutomationId(googleMail, "GoogleCalendarAddress");
        AutomationProperties.SetAutomationId(googleAdd, "GoogleCalendarAdd");
        AutomationProperties.SetAutomationId(googleStatus, "GoogleCalendarStatus");
        googleAdd.Click += async (_, _) =>
        {
            var email = googleMail.Text.Trim();
            googleStatus.Foreground = Ui.Brush(c.danger);
            if (!email.Contains('@'))
            {
                googleStatus.Text = "Bitte die Google-Adresse eintragen.";
                return;
            }
            googleAdd.IsEnabled = false;
            googleStatus.Foreground = Ui.Brush(c.textSecondary);
            googleStatus.Text = "Bitte im Browser bei Google anmelden und den Kalender freigeben …";
            try
            {
                var url = await AppCore.Run(en => en.GoogleCalendarBegin(email));
                if (!Shell.Open(url))
                {
                    AppCore.Engine.OauthCancel();
                    throw new InvalidOperationException("Der Browser ließ sich nicht öffnen.");
                }
                var added = await AppCore.Run(en => en.GoogleCalendarFinish(email));
                changed = true;
                App.Window?.Activate();
                googleMail.Text = "";
                googleStatus.Text = $"{added.name} ist verbunden: {Plural(added.calendars, "Kalender", "Kalender")}, {Plural(added.addressBooks, "Adressbuch", "Adressbücher")}.";
                await LoadAsync();
            }
            catch (Exception e)
            {
                googleStatus.Foreground = Ui.Brush(c.danger);
                googleStatus.Text = e.Message;
            }
            googleAdd.IsEnabled = true;
        };
        var googleRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        googleRow.Children.Add(googleAdd);
        googleRow.Children.Add(googleStatus);

        var panel = new StackPanel { Spacing = 12, Width = 520 };
        panel.Children.Add(offers);
        panel.Children.Add(offerStatus);
        panel.Children.Add(Heading("Google-Kalender"));
        panel.Children.Add(new TextBlock
        {
            Text = "Auch ohne Google-Mailkonto in Mail42: Anmeldung im Browser, Mail42 bekommt nur Kalender und Kontakte.",
            FontSize = 12.5,
            Foreground = Ui.Brush(c.textSecondary),
            TextWrapping = TextWrapping.Wrap,
        });
        panel.Children.Add(googleMail);
        panel.Children.Add(googleRow);
        panel.Children.Add(new Border { Height = 1, Background = Ui.Brush(c.separator), Margin = new Thickness(0, 6, 0, 2) });
        panel.Children.Add(list);
        panel.Children.Add(syncRow);
        panel.Children.Add(new Border { Height = 1, Background = Ui.Brush(c.separator), Margin = new Thickness(0, 6, 0, 2) });
        panel.Children.Add(Heading("Server verbinden"));
        panel.Children.Add(new TextBlock
        {
            Text = "Für Nextcloud, mailbox.org, Posteo, Synology und andere Server mit CalDAV und CardDAV. Mail42 findet die Kalender und Adressbücher selbst und hält sie in beide Richtungen aktuell.",
            FontSize = 12.5,
            Foreground = Ui.Brush(c.textSecondary),
            TextWrapping = TextWrapping.Wrap,
        });
        panel.Children.Add(address);
        panel.Children.Add(login);
        panel.Children.Add(connectRow);

        // Kalender-Abo per Link (ICS/webcal), z. B. Feiertage, Müllabfuhr oder ein freigegebener Kalender. Nur lesend.
        var feed = new TextBox { Header = "Link zum Kalender", PlaceholderText = "https://… oder webcal://… (.ics)" };
        var feedName = new TextBox { Header = "Name (wenn leer, nimmt Mail42 den aus dem Kalender)" };
        var subscribe = new Button { Content = "Abonnieren", CornerRadius = new CornerRadius(8) };
        var feedStatus = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetAutomationId(feed, "FeedAddress");
        AutomationProperties.SetAutomationId(feedName, "FeedName");
        AutomationProperties.SetAutomationId(subscribe, "FeedSubscribe");
        AutomationProperties.SetAutomationId(feedStatus, "FeedStatus");
        subscribe.Click += async (_, _) =>
        {
            var (link, title) = (feed.Text.Trim(), feedName.Text.Trim());
            feedStatus.Foreground = Ui.Brush(c.danger);
            if (link == "")
            {
                feedStatus.Text = "Bitte den Link zum Kalender eintragen.";
                return;
            }
            subscribe.IsEnabled = false;
            feedStatus.Foreground = Ui.Brush(c.textSecondary);
            feedStatus.Text = "Kalender wird geholt …";
            try
            {
                var added = await AppCore.Run(en => en.AddCalendarSubscription(link, title));
                changed = true;
                feed.Text = "";
                feedName.Text = "";
                feedStatus.Text = $"{added.name} ist abonniert und wird bei jedem Abgleich aufgefrischt.";
                await LoadAsync();
            }
            catch (Exception e)
            {
                feedStatus.Foreground = Ui.Brush(c.danger);
                feedStatus.Text = e.Message;
            }
            subscribe.IsEnabled = true;
        };
        var feedRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        feedRow.Children.Add(subscribe);
        feedRow.Children.Add(feedStatus);
        panel.Children.Add(new Border { Height = 1, Background = Ui.Brush(c.separator), Margin = new Thickness(0, 6, 0, 2) });
        panel.Children.Add(Heading("Kalender per Link abonnieren"));
        panel.Children.Add(new TextBlock
        {
            Text = "Für Kalender, die es als Link gibt (ICS oder webcal): Feiertage, Müllabfuhr, Vereinstermine oder ein freigegebener Kalender. Solche Kalender lassen sich nur lesen.",
            FontSize = 12.5,
            Foreground = Ui.Brush(c.textSecondary),
            TextWrapping = TextWrapping.Wrap,
        });
        panel.Children.Add(feed);
        panel.Children.Add(feedName);
        panel.Children.Add(feedRow);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "Kalender und Kontakte vom Server",
            Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(0, 0, 12, 0) },
            CloseButtonText = "Fertig",
            DefaultButton = ContentDialogButton.None,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 640.0;
        try
        {
            await LoadAsync();
        }
        catch (Exception e)
        {
            syncStatus.Text = e.Message;
        }
        await dialog.ShowAsync();
        return changed;
    }
}
