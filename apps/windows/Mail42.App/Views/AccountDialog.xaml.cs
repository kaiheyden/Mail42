using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>Neues IMAP-Konto. Servervorschläge und Prüfung kommen aus dem Kern.</summary>
public sealed partial class AccountDialog : ContentDialog
{
    private string _suggestedFor = string.Empty;

    public AccountDialog()
    {
        InitializeComponent();
    }

    public long CreatedAccountId { get; private set; }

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

    private void Email_LostFocus(object sender, RoutedEventArgs e)
    {
        var email = EmailBox.Text.Trim();
        if (!email.Contains('@') || email == _suggestedFor) return;
        _suggestedFor = email;
        var s = AppCore.Engine.SuggestSettings(email);
        ImapHostBox.Text = s.imapHost;
        ImapPortBox.Value = s.imapPort;
        ImapSecurityBox.SelectedIndex = FromSecurity(s.imapSecurity);
        UserBox.Text = s.username;
        SmtpHostBox.Text = s.smtpHost;
        SmtpPortBox.Value = s.smtpPort;
        SmtpSecurityBox.SelectedIndex = FromSecurity(s.smtpSecurity);
    }

    private async void Add_Click(ContentDialog sender, ContentDialogButtonClickEventArgs args)
    {
        // Dialog offen lassen, bis die Anmeldung geklappt hat.
        args.Cancel = true;
        Email_LostFocus(this, new RoutedEventArgs());
        ErrorText.Visibility = Visibility.Collapsed;

        if (!EmailBox.Text.Contains('@') || string.IsNullOrEmpty(PasswordBox.Password))
        {
            ShowError("Bitte E-Mail-Adresse und Passwort eingeben.");
            return;
        }

        var settings = new ImapAccountSettings(
            NameBox.Text.Trim(),
            EmailBox.Text.Trim(),
            ImapHostBox.Text.Trim(),
            (ushort)(double.IsNaN(ImapPortBox.Value) ? 993 : ImapPortBox.Value),
            ToSecurity(ImapSecurityBox.SelectedIndex),
            UserBox.Text.Trim(),
            PasswordBox.Password,
            SmtpHostBox.Text.Trim(),
            (ushort)(double.IsNaN(SmtpPortBox.Value) ? 587 : SmtpPortBox.Value),
            ToSecurity(SmtpSecurityBox.SelectedIndex));

        IsPrimaryButtonEnabled = false;
        BusyPanel.Visibility = Visibility.Visible;
        try
        {
            CreatedAccountId = await AppCore.Run(e => e.AddImapAccount(settings));
            Hide();
        }
        catch (Mail42Exception ex)
        {
            ShowError(ex.Message);
            ServerExpander.IsExpanded = true;
        }
        catch (Exception ex)
        {
            Log.Write("Konto: " + ex);
            ShowError(ex.Message);
        }
        finally
        {
            IsPrimaryButtonEnabled = true;
            BusyPanel.Visibility = Visibility.Collapsed;
        }
    }

    private void ShowError(string text)
    {
        ErrorText.Text = text;
        ErrorText.Visibility = Visibility.Visible;
    }
}
