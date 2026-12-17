using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>Neues IMAP-Konto. Servervorschläge und Prüfung kommen aus dem Kern.</summary>
public sealed partial class AccountDialog : ContentDialog
{
    private string _suggestedFor = string.Empty;

    private bool _waitingForBrowser;

    public AccountDialog()
    {
        InitializeComponent();
        try
        {
            foreach (var setup in AppCore.Engine.OauthSetups())
            {
                // Kai 13.12.2026: nur mit der eingebauten Kennung, keine Kennung von Hand.
                if (!setup.builtIn) continue;
                (setup.provider == OAuthProvider.Google ? OAuthGoogle : OAuthMicrosoft).Visibility = Visibility.Visible;
                OAuthPanel.Visibility = Visibility.Visible;
            }
        }
        catch (Exception ex)
        {
            Log.Write("Anmeldewege: " + ex.Message);
        }
        // Wer den Dialog schließt, während der Browser offen ist, bricht die Anmeldung ab.
        Closing += (_, _) =>
        {
            if (_waitingForBrowser) AppCore.Engine.OauthCancel();
        };
    }

    /// <summary>Anmeldung im Browser (Microsoft 365, Google): Mail42 wartet, bis sie dort abgeschlossen ist.</summary>
    private async void OAuth_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: string which } || _waitingForBrowser) return;
        var provider = which == "google" ? OAuthProvider.Google : OAuthProvider.Microsoft;
        var email = EmailBox.Text.Trim();
        var name = NameBox.Text.Trim();
        ErrorText.Visibility = Visibility.Collapsed;
        if (!email.Contains('@'))
        {
            ShowError("Bitte zuerst die E-Mail-Adresse eingeben.");
            return;
        }

        _waitingForBrowser = true;
        IsPrimaryButtonEnabled = false;
        OAuthMicrosoft.IsEnabled = OAuthGoogle.IsEnabled = false;
        BusyText.Text = "Warte auf die Anmeldung im Browser …";
        BusyPanel.Visibility = Visibility.Visible;
        try
        {
            var url = await AppCore.Run(en => en.OauthBegin(provider, email));
            if (!Shell.Open(url))
            {
                AppCore.Engine.OauthCancel();
                ShowError("Der Browser ließ sich nicht öffnen.");
                return;
            }
            CreatedAccountId = await AppCore.Run(en => en.OauthFinish(name, email));
            _waitingForBrowser = false;
            App.Window?.Activate();
            Hide();
        }
        catch (Mail42Exception ex)
        {
            ShowError(ex.Message);
        }
        catch (Exception ex)
        {
            Log.Write("Anmeldung im Browser: " + ex);
            ShowError(ex.Message);
        }
        finally
        {
            _waitingForBrowser = false;
            IsPrimaryButtonEnabled = true;
            OAuthMicrosoft.IsEnabled = OAuthGoogle.IsEnabled = true;
            BusyText.Text = "Verbindung wird geprüft …";
            BusyPanel.Visibility = Visibility.Collapsed;
        }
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
