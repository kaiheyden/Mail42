using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// „Konto bearbeiten“: Name in Mail42 und Icon, dazu bei echten Konten Absender, Adresse,
/// Posteingang, Postausgang, Benutzer und Passwort.
/// Mit neuem Passwort prüft der Kern die Anmeldung, bevor gespeichert wird; ein leeres Passwort bleibt, wie es ist.
/// </summary>
public static class AccountEditDialog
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
        // Das Beispielkonto hat keinen Server; nur die Klicktests zeigen die Server-Felder auch dort.
        var withServer = account.kind == AccountKind.Imap || LaunchOptions.Current.TestHooks;
        var s = withServer ? await AppCore.Run(en => en.AccountSettings(account.id)) : null;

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

        // Kai 14.12.2026: zwei Konten „Sicherheitstechnik Klug“ müssen sich auseinanderhalten lassen.
        var label = Field("Name in Mail42 (z. B. „Klug Kai“)", account.label, "AccountLabel");
        label.PlaceholderText = "Leer lassen für den Namen des Anbieters";
        var logo = account.logo ?? string.Empty;
        var logoText = new TextBlock { VerticalAlignment = VerticalAlignment.Center, Opacity = 0.7, FontSize = 12, TextTrimming = TextTrimming.CharacterEllipsis };
        void ShowLogo() => logoText.Text = string.IsNullOrEmpty(logo) ? "Kein Icon, es wird das Zeichen des Anbieters gezeigt." : System.IO.Path.GetFileName(logo);
        ShowLogo();
        var chooseLogo = new Button { Content = "Icon wählen …" };
        AutomationProperties.SetAutomationId(chooseLogo, "AccountLogoChoose");
        chooseLogo.Click += async (_, _) =>
        {
            try
            {
                var picked = await AccountLook.PickLogoAsync();
                if (picked == null) return;
                logo = picked;
                ShowLogo();
            }
            catch (Exception ex)
            {
                Log.Write("Icon wählen: " + ex);
            }
        };
        var clearLogo = new Button { Content = "Icon entfernen" };
        clearLogo.Click += (_, _) =>
        {
            logo = string.Empty;
            ShowLogo();
        };

        var name = Field("Absendername", s?.name ?? account.name, "ServerName");
        var email = Field("E-Mail-Adresse", s?.email ?? account.email, "ServerEmail");
        var imapHost = Field("Server", s?.imapHost ?? "", "ServerImapHost");
        var imapPort = Port(s?.imapPort ?? 993, "ServerImapPort");
        var imapSecurity = Encryption(s?.imapSecurity ?? Security.Tls, "ServerImapSecurity");
        var user = Field("Benutzername", s?.username ?? "", "ServerUser");
        var password = new PasswordBox { Header = "Neues Passwort (leer lassen = bleibt)" };
        AutomationProperties.SetAutomationId(password, "ServerPassword");
        var smtpHost = Field("Server", s?.smtpHost ?? "", "ServerSmtpHost");
        var smtpPort = Port(s?.smtpPort ?? 465, "ServerSmtpPort");
        var smtpSecurity = Encryption(s?.smtpSecurity ?? Security.Tls, "ServerSmtpSecurity");
        // Wie auf Android: der Port legt die Verschlüsselung fest (993/465 TLS, 143/587 STARTTLS), sonst bleibt sie.
        void FollowPort(NumberBox port, ComboBox security)
        {
            port.ValueChanged += (_, _) =>
            {
                if (double.IsNaN(port.Value)) return;
                var p = (int)port.Value;
                if (p is 993 or 465) security.SelectedIndex = 0;
                else if (p is 143 or 587) security.SelectedIndex = 1;
            };
        }
        FollowPort(imapPort, imapSecurity);
        FollowPort(smtpPort, smtpSecurity);
        var busyText = new TextBlock { TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
        var busy = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Visibility = Visibility.Collapsed };
        busy.Children.Add(new ProgressRing { Width = 16, Height = 16, IsActive = true });
        busy.Children.Add(busyText);
        var error = new TextBlock { Foreground = Ui.Brush(c.danger), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        AutomationProperties.SetAutomationId(error, "ServerError");

        TextBlock Hint(string text) => new()
        {
            Text = text,
            FontSize = 12,
            Foreground = Ui.Brush(c.textSecondary),
            TextWrapping = TextWrapping.Wrap,
        };
        TextBlock Heading(string text) => new() { Text = text, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Margin = new Thickness(0, 6, 0, 0) };

        var form = new StackPanel { Spacing = 12, Width = 440, Margin = new Thickness(0, 0, 14, 0) };
        form.Children.Add(label);
        form.Children.Add(Hint("So heißt das Konto in der Seitenleiste und oben im Kopf. Leer = Name des Anbieters."));
        var logoRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        logoRow.Children.Add(chooseLogo);
        logoRow.Children.Add(clearLogo);
        form.Children.Add(logoRow);
        form.Children.Add(logoText);
        if (withServer)
        {
            form.Children.Add(name);
            form.Children.Add(email);
            form.Children.Add(Heading("Posteingang (IMAP)"));
            form.Children.Add(HostAndPort(imapHost, imapPort));
            form.Children.Add(imapSecurity);
            form.Children.Add(user);
            form.Children.Add(password);
            form.Children.Add(Heading("Postausgang (SMTP)"));
            form.Children.Add(HostAndPort(smtpHost, smtpPort));
            form.Children.Add(smtpSecurity);
            form.Children.Add(Hint("Port 993/465: TLS. Port 143/587: STARTTLS. Antwortet der Postausgang mit der eingetragenen Kombination nicht, probiert Mail42 beim Senden die andere und merkt sie sich."));
        }
        form.Children.Add(busy);
        form.Children.Add(error);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = theme,
            Title = "Konto bearbeiten",
            Content = new ScrollViewer { Content = form, VerticalScrollBarVisibility = ScrollBarVisibility.Auto },
            PrimaryButtonText = "Speichern",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 560.0;

        ushort Number(NumberBox box) => double.IsNaN(box.Value) ? (ushort)0 : (ushort)Math.Clamp(box.Value, 0, 65535);
        ImapAccountSettings Current() => new(
            name.Text.Trim(), email.Text.Trim(), imapHost.Text.Trim(), Number(imapPort), ToSecurity(imapSecurity.SelectedIndex),
            user.Text.Trim(), password.Password, smtpHost.Text.Trim(), Number(smtpPort), ToSecurity(smtpSecurity.SelectedIndex));
        // So wie die Felder beim Öffnen dastehen (NumberBox und Auswahl können Werte des Kerns schon angepasst haben).
        var before = Current();
        var saved = false;
        dialog.PrimaryButtonClick += async (sender, args) =>
        {
            // Der Dialog bleibt offen, bis der Kern gespeichert hat; bei einem Fehler steht er unten.
            var deferral = args.GetDeferral();
            args.Cancel = true;
            error.Visibility = Visibility.Collapsed;
            busyText.Text = password.Password.Length == 0 ? "Wird gespeichert …" : "Anmeldung wird geprüft …";
            busy.Visibility = Visibility.Visible;
            sender.IsPrimaryButtonEnabled = false;
            try
            {
                // Erst der Server: scheitert er, bleibt alles, wie es war.
                if (withServer)
                {
                    var settings = Current();
                    // Beim Beispielkonto (nur in den Klicktests sichtbar) nur, wenn sich an den Server-Feldern etwas geändert hat.
                    // Verglichen werden nur die Textfelder: NumberBox und Auswahl passen Werte beim Anzeigen manchmal selbst an.
                    var changed = settings with { imapPort = 0, smtpPort = 0, imapSecurity = Security.Tls, smtpSecurity = Security.Tls }
                        != before with { imapPort = 0, smtpPort = 0, imapSecurity = Security.Tls, smtpSecurity = Security.Tls };
                    if (account.kind == AccountKind.Imap || changed)
                    {
                        await AppCore.Run(en => en.UpdateImapAccount(account.id, settings));
                    }
                }
                var newLabel = label.Text.Trim();
                if (newLabel != account.label || logo != (account.logo ?? string.Empty))
                {
                    var kept = AccountLook.KeepLogo(account.id, logo, account.logo ?? string.Empty);
                    await AppCore.Run(en => en.SetAccountLook(account.id, newLabel, kept));
                }
                saved = true;
                args.Cancel = false;
            }
            catch (Exception ex)
            {
                Log.Write("Konto bearbeiten: " + ex.Message);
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
