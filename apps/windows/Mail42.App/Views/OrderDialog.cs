using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;

namespace Mail42.Views;

/// <summary>
/// „Auftrag aus Mail“: zeigt, was Mail42 aus der Kundenmail gelesen hat, und übergibt den Auftrag
/// an den Leitstand oder kopiert ihn für ES Office. Gibt den Satz für die Meldung zurück (leer = abgebrochen).
/// </summary>
public static class OrderDialog
{
    public static async Task<string> ShowAsync(XamlRoot root, ElementTheme theme, OrderDraft draft)
    {
        var c = ThemeService.For(theme).colors;
        var setup = await AppCore.Run(en => en.OrderSetup());
        var said = string.Empty;

        TextBox Field(string header, string value, string id)
        {
            var box = new TextBox { Header = header, Text = value };
            AutomationProperties.SetAutomationId(box, id);
            return box;
        }
        var customer = Field("Kunde", draft.customer, "OrderCustomer");
        var company = Field("Firma", draft.company, "OrderCompany");
        var email = Field("E-Mail", draft.email, "OrderEmail");
        var phone = Field("Telefon", draft.phone, "OrderPhone");
        var address = Field("Anschrift", draft.address, "OrderAddress");
        var subject = Field("Betreff", draft.subject, "OrderSubject");
        // Erst mehrzeilig schalten, dann den Text setzen: Sonst behält das Feld nur die erste Zeile.
        var text = Field("Anliegen", string.Empty, "OrderText");
        text.AcceptsReturn = true;
        text.TextWrapping = TextWrapping.Wrap;
        text.Text = draft.text.Replace("\r\n", "\n").Replace("\n", "\r");
        text.Height = 150;
        ScrollViewer.SetVerticalScrollBarVisibility(text, ScrollBarVisibility.Auto);

        Grid Pair(FrameworkElement left, FrameworkElement right)
        {
            var grid = new Grid { ColumnSpacing = 14 };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.Children.Add(left);
            Grid.SetColumn(right, 1);
            grid.Children.Add(right);
            return grid;
        }

        var facts = draft.received;
        if (draft.attachments.Count > 0) facts += " · Anhänge: " + string.Join(", ", draft.attachments);
        var received = new TextBlock { Text = "Eingang: " + facts, FontSize = 12.5, Foreground = Ui.Brush(c.textSecondary), TextWrapping = TextWrapping.Wrap };

        // Übergabe an den Leitstand: Adresse und Zugangsschlüssel, einmal einrichten.
        var url = new TextBox { Header = "Adresse im Leitstand", Text = setup.url, PlaceholderText = "https://…/api/auftraege" };
        var token = new PasswordBox { Header = "Zugangsschlüssel", PlaceholderText = setup.hasToken ? "Hinterlegt (leer lassen = unverändert)" : "Vom Leitstand" };
        AutomationProperties.SetAutomationId(url, "OrderUrl");
        AutomationProperties.SetAutomationId(token, "OrderToken");
        var connection = new StackPanel { Spacing = 10 };
        connection.Children.Add(new TextBlock
        {
            Text = "Der Leitstand nimmt Aufträge über eine Adresse auf deinem Server an. Adresse und Zugangsschlüssel stehen dort, sobald die Annahme eingerichtet ist. Bis dahin geht der Auftrag über „Für ES Office kopieren“ in die Zwischenablage.",
            FontSize = 12.5,
            Foreground = Ui.Brush(c.textSecondary),
            TextWrapping = TextWrapping.Wrap,
        });
        connection.Children.Add(Pair(url, token));
        var expander = new Expander
        {
            Header = setup.url.Length > 0 ? "Übergabe an den Leitstand: eingerichtet" : "Übergabe an den Leitstand einrichten",
            Content = connection,
            IsExpanded = false,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(expander, "OrderConnection");
        var status = new TextBlock { FontSize = 12.5, Foreground = Ui.Brush(c.danger), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        AutomationProperties.SetAutomationId(status, "OrderStatus");

        var panel = new StackPanel { Spacing = 12, Width = 560 };
        panel.Children.Add(Pair(customer, company));
        panel.Children.Add(Pair(email, phone));
        panel.Children.Add(address);
        panel.Children.Add(subject);
        panel.Children.Add(text);
        panel.Children.Add(received);
        panel.Children.Add(expander);
        panel.Children.Add(status);

        OrderDraft Filled() => draft with
        {
            customer = customer.Text.Trim(),
            company = company.Text.Trim(),
            email = email.Text.Trim(),
            phone = phone.Text.Trim(),
            address = address.Text.Trim(),
            subject = subject.Text.Trim(),
            text = text.Text.Replace("\r\n", "\n").Replace("\r", "\n").Trim(),
        };

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "Auftrag aus Mail",
            Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(0, 0, 14, 0) },
            PrimaryButtonText = "An Leitstand senden",
            SecondaryButtonText = "Für ES Office kopieren",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 700.0;

        void Fail(ContentDialogButtonClickEventArgs args, string message)
        {
            args.Cancel = true;
            status.Text = message;
            status.Visibility = Visibility.Visible;
        }

        dialog.PrimaryButtonClick += async (_, args) =>
        {
            var wait = args.GetDeferral();
            try
            {
                var (address_, key) = (url.Text.Trim(), token.Password);
                if (address_.Length == 0)
                {
                    expander.IsExpanded = true;
                    Fail(args, "Die Übergabe an den Leitstand ist noch nicht eingerichtet. Trag unten die Adresse ein oder nimm „Für ES Office kopieren“.");
                    return;
                }
                if (address_ != setup.url || key.Length > 0) setup = await AppCore.Run(en => en.SetOrderSetup(address_, key));
                var order = Filled();
                said = await AppCore.Run(en => en.SendOrder(order));
            }
            catch (Exception e)
            {
                Fail(args, e.Message);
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
                var order = Filled();
                var plain = await AppCore.Run(en => en.OrderText(order));
                var package = new DataPackage();
                package.SetText(plain.Replace("\n", "\r\n"));
                Clipboard.SetContent(package);
                Clipboard.Flush();
                said = "Auftrag kopiert. In ES Office mit Strg+V einfügen.";
            }
            catch (Exception e)
            {
                Fail(args, e.Message);
            }
            finally
            {
                wait.Complete();
            }
        };
        await dialog.ShowAsync();
        return said;
    }
}
