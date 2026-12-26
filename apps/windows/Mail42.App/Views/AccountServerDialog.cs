using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// Server-Einstellungen eines bestehenden Kontos ändern: Posteingang, Postausgang, Benutzer, Passwort.
/// Mit neuem Passwort prüft der Kern die Anmeldung, bevor gespeichert wird; ein leeres Passwort bleibt, wie es ist.
/// </summary>
public static class AccountServerDialog
{
    private static Security ToSecurity(int index) => index switch
    {
        1 => Security.StartTls,
        2 => Security.None,
        _ => Security.Tls,
    };

    private static int FromSecurity(Security s) => s switch
    {
        Security.StartTls => 1,
        Security.None => 2,
        _ => 0,
    };

    /// <summary>true, wenn gespeichert wurde.</summary>
    public static async Task<bool> ShowAsync(XamlRoot root, ElementTheme theme, Account account)
    {
        var c = ThemeService.For(theme).colors;
        var s = await AppCore.Run(en => en.AccountSettings(account.id));

        TextBox Field(string header, string value, string id)
        {
            var box = new TextBox { Header = header, Text = value, IsSpellCheckEnabled = false };
            AutomationProperties.SetAutomationId(box, id);
            return box;
        }
        NumberBox Port(ushort value, string id)
        {
            var box = new NumberBox { Header = "Port", Minimum = 1, Maximum = 65535, Value = value };
            AutomationProperties.SetAutomationId(box, id);
            return box;
        }
        ComboBox Encryption(Security value, string id)
        {
            var box = new ComboBox { Header = "Verschlüsselung", HorizontalAlignment = HorizontalAlignment.Stretch };
            box.Items.Add("SSL/TLS");
            box.Items.Add("STARTTLS");
            box.Items.Add("Keine (nicht empfohlen)");
            box.SelectedIndex = FromSecurity(value);
            AutomationProperties.SetAutomationId(box, id);
            return box;
        }
        Grid HostAndPort(TextBox host, NumberBox port)
        {
            var grid = new Grid { ColumnSpacing = 8 };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(110) });
            grid.Children.Add(host);
            Grid.SetColumn(port, 1);
            grid.Children.Add(port);
            return grid;
        }

        var name = Field("Name", s.name, "ServerName");
        var email = Field("E-Mail-Adresse", s.email, "ServerEmail");
        var imapHost = Field("Server", s.imapHost, "ServerImapHost");
        var imapPort = Port(s.imapPort, "ServerImapPort");
        var imapSecurity = Encryption(s.imapSecurity, "ServerImapSecurity");
        var user = Field("Benutzername", s.username, "ServerUser");
        var password = new PasswordBox { Header = "Neues Passwort (leer lassen = unverändert)" };
        AutomationProperties.SetAutomationId(password, "ServerPassword");
        var smtpHost = Field("Server", s.smtpHost, "ServerSmtpHost");
        var smtpPort = Port(s.smtpPort, "ServerSmtpPort");
        var smtpSecurity = Encryption(s.smtpSecurity, "ServerSmtpSecurity");
        var busyText = new TextBlock { TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
        var busy = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Visibility = Visibility.Collapsed };
        busy.Children.Add(new ProgressRing { Width = 16, Height = 16, IsActive = true });
        busy.Children.Add(busyText);
        var error = new TextBlock { Foreground = Ui.Brush(c.danger), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        AutomationProperties.SetAutomationId(error, "ServerError");

        var form = new StackPanel { Spacing = 12, Width = 440, Margin = new Thickness(0, 0, 14, 0) };
        form.Children.Add(name);
        form.Children.Add(email);
        form.Children.Add(new TextBlock { Text = "Posteingang (IMAP)", FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Margin = new Thickness(0, 4, 0, 0) });
        form.Children.Add(HostAndPort(imapHost, imapPort));
        form.Children.Add(imapSecurity);
        form.Children.Add(user);
        form.Children.Add(password);
        form.Children.Add(new TextBlock { Text = "Postausgang (SMTP)", FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Margin = new Thickness(0, 4, 0, 0) });
        form.Children.Add(HostAndPort(smtpHost, smtpPort));
        form.Children.Add(smtpSecurity);
        form.Children.Add(new TextBlock
        {
            Text = "Üblich für den Postausgang: Port 465 mit SSL/TLS oder Port 587 mit STARTTLS. Antwortet der Server mit der eingetragenen Kombination nicht, probiert Mail42 beim Senden die andere und merkt sie sich.",
            FontSize = 12,
            Foreground = Ui.Brush(c.textSecondary),
            TextWrapping = TextWrapping.Wrap,
        });
        form.Children.Add(busy);
        form.Children.Add(error);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "Server-Einstellungen · " + account.label,
            Content = new ScrollViewer { Content = form, VerticalScrollBarVisibility = ScrollBarVisibility.Auto },
            PrimaryButtonText = "Speichern",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 560.0;

        var saved = false;
        dialog.PrimaryButtonClick += async (sender, args) =>
        {
            // Der Dialog bleibt offen, bis der Kern gespeichert hat; bei einem Fehler steht er unten.
            var deferral = args.GetDeferral();
            args.Cancel = true;
            error.Visibility = Visibility.Collapsed;
            ushort Number(NumberBox box) => double.IsNaN(box.Value) ? (ushort)0 : (ushort)Math.Clamp(box.Value, 0, 65535);
            var settings = new ImapAccountSettings(
                name.Text.Trim(), email.Text.Trim(), imapHost.Text.Trim(), Number(imapPort), ToSecurity(imapSecurity.SelectedIndex),
                user.Text.Trim(), password.Password, smtpHost.Text.Trim(), Number(smtpPort), ToSecurity(smtpSecurity.SelectedIndex));
            busyText.Text = password.Password.Length == 0 ? "Wird gespeichert …" : "Anmeldung wird geprüft …";
            busy.Visibility = Visibility.Visible;
            sender.IsPrimaryButtonEnabled = false;
            try
            {
                await AppCore.Run(en => en.UpdateImapAccount(account.id, settings));
                saved = true;
                args.Cancel = false;
            }
            catch (Exception ex)
            {
                Log.Write("Server-Einstellungen: " + ex.Message);
                error.Text = ex.Message;
                error.Visibility = Visibility.Visible;
            }
            finally
            {
                busy.Visibility = Visibility.Collapsed;
                sender.IsPrimaryButtonEnabled = true;
                deferral.Complete();
            }
        };
        await dialog.ShowAsync();
        return saved;
    }
}
