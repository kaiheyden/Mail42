using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Das Adressbuch: links alle Kontakte mit Suche, rechts der gewählte Kontakt mit „Mail schreiben“,
/// Bearbeiten und Löschen.
/// </summary>
public sealed class ContactsPage : UserControl
{
    private readonly Grid _root = new();
    private readonly TextBlock _title = new() { Text = "Kontakte", FontSize = 22, FontWeight = FontWeights.SemiBold };
    private readonly TextBlock _count = new() { FontSize = 13, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(12, 0, 0, 4) };
    private readonly TextBox _search = new()
    {
        PlaceholderText = "Suchen: Name, Firma, Adresse, Telefon",
        Height = 30,
        MinHeight = 30,
        FontSize = 13,
        Padding = new Thickness(12, 5, 8, 5),
        CornerRadius = new CornerRadius(15),
        BorderThickness = new Thickness(0),
    };
    private readonly ListView _list = new() { SelectionMode = ListViewSelectionMode.Single };
    private readonly TextBlock _empty = new() { FontSize = 13, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(4, 24, 4, 0), Visibility = Visibility.Collapsed };
    private readonly Border _card = new() { CornerRadius = new CornerRadius(12), Padding = new Thickness(32, 28, 32, 28) };
    private readonly Button _add;
    private readonly Button _servers = new() { Content = "Server …", Height = 32, MinHeight = 32, Padding = new Thickness(14, 0, 14, 0), CornerRadius = new CornerRadius(16), FontSize = 13, BorderThickness = new Thickness(1) };
    private readonly DispatcherQueueTimer _delay;

    private List<Contact> _all = new();
    private long _selected;
    private int _version;

    public ContactsPage()
    {
        _root.Padding = new Thickness(28, 22, 28, 24);
        _root.RowSpacing = 14;
        _root.ColumnSpacing = 20;
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(340) });
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        _add = new Button { Height = 32, MinHeight = 32, Padding = new Thickness(14, 0, 16, 0), CornerRadius = new CornerRadius(16), BorderThickness = new Thickness(0), HorizontalAlignment = HorizontalAlignment.Right };
        AutomationProperties.SetAutomationId(_add, "ContactAdd");
        AutomationProperties.SetName(_add, "Neuer Kontakt");
        AutomationProperties.SetAutomationId(_list, "ContactList");
        AutomationProperties.SetAutomationId(_search, "ContactSearch");
        AutomationProperties.SetAutomationId(_card, "ContactCard");

        var head = new Grid();
        var left = new StackPanel { Orientation = Orientation.Horizontal };
        left.Children.Add(_title);
        left.Children.Add(_count);
        head.Children.Add(left);
        var right = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, HorizontalAlignment = HorizontalAlignment.Right };
        right.Children.Add(_servers);
        right.Children.Add(_add);
        head.Children.Add(right);
        AutomationProperties.SetAutomationId(_servers, "ContactServers");
        ToolTipService.SetToolTip(_servers, "Adressbücher von einem Server einbinden und abgleichen");
        _servers.Click += async (_, _) =>
        {
            try
            {
                if (await ServerDialog.ShowAsync(XamlRoot, ActualTheme)) await LoadAsync();
            }
            catch (Exception e)
            {
                Log.Write("Server-Dialog: " + e);
            }
        };
        Grid.SetColumnSpan(head, 2);
        _root.Children.Add(head);

        Grid.SetRow(_search, 1);
        _root.Children.Add(_search);
        var body = new Grid();
        body.Children.Add(_list);
        body.Children.Add(_empty);
        Grid.SetRow(body, 2);
        _root.Children.Add(body);
        Grid.SetRow(_card, 1);
        Grid.SetRowSpan(_card, 2);
        Grid.SetColumn(_card, 1);
        _root.Children.Add(_card);
        Content = _root;

        _list.SelectionChanged += (_, _) =>
        {
            if ((_list.SelectedItem as FrameworkElement)?.Tag is Contact contact)
            {
                _selected = contact.id;
                ShowCard(contact);
            }
        };
        _add.Click += async (_, _) => await EditAsync(null);

        _delay = DispatcherQueue.CreateTimer();
        _delay.Interval = TimeSpan.FromMilliseconds(200);
        _delay.IsRepeating = false;
        _delay.Tick += (_, _) => _ = LoadAsync();
        _search.TextChanged += (_, _) =>
        {
            _delay.Stop();
            _delay.Start();
        };
        Loaded += (_, _) =>
        {
            ApplyColors();
            _ = LoadAsync();
        };
        ActualThemeChanged += (_, _) =>
        {
            ApplyColors();
            Fill();
        };
    }

    private ThemeColors Colors => ThemeService.For(ActualTheme).colors;

    private void ApplyColors()
    {
        var c = Colors;
        _root.Background = Ui.Brush(c.list);
        _title.Foreground = Ui.Brush(c.textPrimary);
        _count.Foreground = Ui.Brush(c.textSecondary);
        _empty.Foreground = Ui.Brush(c.textSecondary);
        _search.Background = Ui.Brush(c.surface);
        _card.Background = Ui.Brush(c.surface);
        _add.Background = Ui.Brush(c.textPrimary);
        _servers.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        _servers.BorderBrush = Ui.Brush(c.separator);
        _servers.Foreground = Ui.Brush(c.textPrimary);
        var plus = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        plus.Children.Add(new FontIcon { Glyph = "", FontSize = 11, Foreground = Ui.Brush(c.list) });
        plus.Children.Add(new TextBlock { Text = "Neuer Kontakt", FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.list) });
        _add.Content = plus;
    }

    private async Task LoadAsync()
    {
        var version = ++_version;
        var search = _search.Text.Trim();
        try
        {
            var contacts = await AppCore.Run(en => en.Contacts(search.Length > 0 ? search : null));
            if (version != _version) return;
            _all = contacts;
            Fill();
        }
        catch (Exception e)
        {
            Log.Write("Kontakte: " + e);
            _empty.Text = "Die Kontakte ließen sich nicht laden: " + e.Message;
            _empty.Visibility = Visibility.Visible;
        }
    }

    private void Fill()
    {
        var c = Colors;
        _list.Items.Clear();
        var section = "";
        FrameworkElement? select = null;
        foreach (var contact in _all)
        {
            if (contact.section != section)
            {
                section = contact.section;
                _list.Items.Add(new ListViewItem
                {
                    Content = new TextBlock { Text = section, FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.textTertiary) },
                    IsHitTestVisible = false,
                    IsTabStop = false,
                    MinHeight = 26,
                    Height = 26,
                    Padding = new Thickness(12, 6, 0, 0),
                });
            }
            var row = Row(contact, c);
            _list.Items.Add(row);
            if (contact.id == _selected) select = row;
        }
        _count.Text = _all.Count == 1 ? "1 Kontakt" : $"{_all.Count} Kontakte";
        _empty.Text = _search.Text.Trim().Length > 0 ? "Keine Treffer" : "Noch keine Kontakte. Mit „Neuer Kontakt“ legst du den ersten an.";
        _empty.Visibility = Ui.Visible(_all.Count == 0);
        // Der zuletzt gewählte Kontakt bleibt gewählt, sonst der erste.
        select ??= _list.Items.OfType<FrameworkElement>().FirstOrDefault(i => i.Tag is Contact);
        _list.SelectedItem = select;
        if (select == null) ShowCard(null);
    }

    private static Border Avatar(Contact contact, double size, double font)
    {
        return new Border
        {
            Width = size,
            Height = size,
            CornerRadius = new CornerRadius(size / 2),
            Background = Ui.Brush(contact.avatarColor),
            Child = new TextBlock
            {
                Text = contact.initials,
                FontSize = font,
                FontWeight = FontWeights.SemiBold,
                Foreground = new SolidColorBrush(Microsoft.UI.Colors.White),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            },
        };
    }

    private static FrameworkElement Row(Contact contact, ThemeColors c)
    {
        var grid = new Grid { Tag = contact, ColumnSpacing = 12, Padding = new Thickness(0, 7, 0, 7) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.Children.Add(Avatar(contact, 34, 12.5));
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 1 };
        text.Children.Add(new TextBlock { Text = contact.name, FontSize = 14, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), TextTrimming = TextTrimming.CharacterEllipsis });
        if (contact.subtitle.Length > 0)
        {
            text.Children.Add(new TextBlock { Text = contact.subtitle, FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextTrimming = TextTrimming.CharacterEllipsis });
        }
        Grid.SetColumn(text, 1);
        grid.Children.Add(text);
        AutomationProperties.SetName(grid, contact.subtitle.Length > 0 ? $"{contact.name}, {contact.subtitle}" : contact.name);
        return grid;
    }

    private void ShowCard(Contact? contact)
    {
        var c = Colors;
        if (contact == null)
        {
            _card.Child = new TextBlock { Text = "Kein Kontakt ausgewählt", Foreground = Ui.Brush(c.textTertiary), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            return;
        }
        var panel = new StackPanel { Spacing = 22, MaxWidth = 620, HorizontalAlignment = HorizontalAlignment.Left };

        var head = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 18 };
        head.Children.Add(Avatar(contact, 64, 22));
        var names = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = 2 };
        var name = new TextBlock { Text = contact.name, FontSize = 22, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush(c.textPrimary), TextWrapping = TextWrapping.Wrap };
        AutomationProperties.SetAutomationId(name, "ContactName");
        names.Children.Add(name);
        if (contact.company.Length > 0 && contact.company != contact.name)
        {
            names.Children.Add(new TextBlock { Text = contact.company, FontSize = 14, Foreground = Ui.Brush(c.textSecondary) });
        }
        head.Children.Add(names);
        panel.Children.Add(head);

        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var write = Pill("", "Mail schreiben", "ContactWrite", c, strong: true);
        write.IsEnabled = contact.emails.Count > 0;
        write.Click += (_, _) => App.Window?.WriteTo(contact.emails.Count > 0 ? $"{contact.name} <{contact.emails[0]}>" : "");
        var edit = Pill("", "Bearbeiten", "ContactEdit", c, strong: false);
        edit.Click += async (_, _) => await EditAsync(contact);
        var delete = Pill("", "Löschen", "ContactDelete", c, strong: false);
        delete.Click += async (_, _) => await DeleteAsync(contact);
        actions.Children.Add(write);
        actions.Children.Add(edit);
        actions.Children.Add(delete);
        panel.Children.Add(actions);

        void Field(string label, string value, bool link = false)
        {
            if (value.Length == 0) return;
            var row = new Grid { ColumnSpacing = 16 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(96) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.Children.Add(new TextBlock { Text = label, FontSize = 13, Foreground = Ui.Brush(c.textSecondary) });
            var text = new TextBlock { Text = value, FontSize = 14, Foreground = Ui.Brush(link ? c.accent : c.textPrimary), TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
            Grid.SetColumn(text, 1);
            row.Children.Add(text);
            panel.Children.Add(row);
        }
        Field(contact.emails.Count > 1 ? "E-Mails" : "E-Mail", string.Join("\n", contact.emails), link: true);
        Field("Telefon", string.Join("\n", contact.phones));
        Field("Anschrift", contact.address);
        Field("Notizen", contact.notes);
        Field("Adressbuch", contact.bookName);
        _card.Child = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    }

    private static Button Pill(string glyph, string label, string id, ThemeColors c, bool strong)
    {
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var front = strong ? c.list : c.textPrimary;
        content.Children.Add(new FontIcon { Glyph = glyph, FontSize = 12, Foreground = Ui.Brush(front) });
        content.Children.Add(new TextBlock { Text = label, FontSize = 13, FontWeight = strong ? FontWeights.SemiBold : FontWeights.Normal, Foreground = Ui.Brush(front) });
        var button = new Button
        {
            Content = content,
            Height = 32,
            MinHeight = 32,
            Padding = new Thickness(14, 0, 16, 0),
            CornerRadius = new CornerRadius(16),
            BorderThickness = new Thickness(strong ? 0 : 1),
            BorderBrush = Ui.Brush(c.separator),
            Background = Ui.Brush(strong ? c.textPrimary : c.list),
        };
        AutomationProperties.SetAutomationId(button, id);
        AutomationProperties.SetName(button, label);
        return button;
    }

    private async Task EditAsync(Contact? contact)
    {
        try
        {
            var saved = await ContactDialog.ShowAsync(XamlRoot, ActualTheme, contact);
            if (saved == null) return;
            _selected = saved.id;
            // Der neue Kontakt soll zu sehen sein, auch wenn gerade nach etwas anderem gesucht wurde.
            if (_search.Text.Length > 0) _search.Text = "";
            await LoadAsync();
        }
        catch (Exception e)
        {
            Log.Write("Kontakt bearbeiten: " + e);
            App.Window?.ShowMessage(e.Message);
        }
    }

    private async Task DeleteAsync(Contact contact)
    {
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = "Kontakt löschen?",
            Content = $"{contact.name} wird aus dem Adressbuch entfernt.",
            PrimaryButtonText = "Löschen",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Close,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        try
        {
            await AppCore.Run(en => en.DeleteContact(contact.id));
            _selected = 0;
            await LoadAsync();
        }
        catch (Exception e)
        {
            Log.Write("Kontakt löschen: " + e);
            App.Window?.ShowMessage(e.Message);
        }
    }
}

/// <summary>Ein Kontakt zum Anlegen oder Bearbeiten. Gibt den gespeicherten Kontakt zurück, sonst null.</summary>
public static class ContactDialog
{
    public static async Task<Contact?> ShowAsync(XamlRoot root, ElementTheme theme, Contact? contact)
    {
        var c = ThemeService.For(theme).colors;
        var first = new TextBox { Header = "Vorname", Text = contact?.firstName ?? "" };
        var last = new TextBox { Header = "Nachname", Text = contact?.lastName ?? "" };
        var company = new TextBox { Header = "Firma", Text = contact?.company ?? "" };
        var emails = new TextBox { Header = "E-Mail (mehrere: eine je Zeile)", Text = string.Join("\r", contact?.emails ?? new List<string>()), AcceptsReturn = true, MinHeight = 34 };
        var phones = new TextBox { Header = "Telefon (mehrere: eine je Zeile)", Text = string.Join("\r", contact?.phones ?? new List<string>()), AcceptsReturn = true, MinHeight = 34 };
        var address = new TextBox { Header = "Anschrift", Text = (contact?.address ?? "").Replace("\n", "\r"), AcceptsReturn = true, Height = 76, PlaceholderText = "Straße\rPLZ Ort" };
        var notes = new TextBox { Header = "Notizen", Text = (contact?.notes ?? "").Replace("\n", "\r"), AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 76 };
        var status = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.danger), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        AutomationProperties.SetAutomationId(first, "ContactFirst");
        AutomationProperties.SetAutomationId(last, "ContactLast");
        AutomationProperties.SetAutomationId(company, "ContactCompany");
        AutomationProperties.SetAutomationId(emails, "ContactEmails");
        AutomationProperties.SetAutomationId(phones, "ContactPhones");
        AutomationProperties.SetAutomationId(address, "ContactAddress");
        AutomationProperties.SetAutomationId(notes, "ContactNotes");
        AutomationProperties.SetAutomationId(status, "ContactStatus");

        var names = new Grid { ColumnSpacing = 12 };
        names.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        names.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        names.Children.Add(first);
        Grid.SetColumn(last, 1);
        names.Children.Add(last);
        var panel = new StackPanel { Spacing = 12, Width = 480 };
        panel.Children.Add(names);
        panel.Children.Add(company);
        panel.Children.Add(emails);
        panel.Children.Add(phones);
        panel.Children.Add(address);
        panel.Children.Add(notes);
        panel.Children.Add(status);

        static List<string> Lines(string text) =>
            text.Split(new[] { '\r', '\n', ';' }, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).ToList();

        Contact? saved = null;
        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = contact == null || contact.id == 0 ? "Neuer Kontakt" : "Kontakt bearbeiten",
            Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxHeight = 560 },
            PrimaryButtonText = "Speichern",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 600.0;
        dialog.PrimaryButtonClick += async (_, args) =>
        {
            var wait = args.GetDeferral();
            try
            {
                var filled = new Contact(
                    contact?.id ?? 0,
                    contact?.bookId ?? 0,
                    "",
                    first.Text,
                    last.Text,
                    company.Text,
                    Lines(emails.Text),
                    Lines(phones.Text),
                    address.Text.Replace("\r\n", "\n").Replace("\r", "\n"),
                    notes.Text.Replace("\r\n", "\n").Replace("\r", "\n"),
                    "",
                    "",
                    "",
                    "",
                    "");
                saved = await AppCore.Run(en => en.SaveContact(filled));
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
        return saved;
    }
}
