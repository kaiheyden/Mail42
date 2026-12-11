using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Shapes;

namespace Mail42.Views;

/// <summary>Einstellungen. Gespeichert wird im Kern, damit Windows und Mac dieselben Werte kennen.</summary>
public sealed partial class SettingsView : UserControl
{
    private static readonly string[] Fonts =
    {
        "Inter (Standard)", "Segoe UI", "Aptos", "Calibri", "Arial", "Verdana", "Tahoma", "Georgia", "Cambria",
    };

    private bool _loading = true;

    public SettingsView()
    {
        InitializeComponent();
        BuildSections();
        foreach (var f in Fonts) FontChoice.Items.Add(f);
        Load();
        Loaded += async (_, _) => await LoadAccountsAsync();
        Loaded += (_, _) => BuildOAuthSetup();
    }

    private void Load()
    {
        _loading = true;
        var s = AppCore.Engine.Settings();
        ThemeChoice.SelectedIndex = s.themeMode switch { ThemeMode.Light => 1, ThemeMode.Dark => 2, _ => 0 };
        var fontIndex = Array.IndexOf(Fonts, s.fontFamily);
        FontChoice.SelectedIndex = string.IsNullOrEmpty(s.fontFamily) || fontIndex < 0 ? 0 : fontIndex;
        SizeChoice.SelectedIndex = s.fontScale switch { FontScale.Small => 0, FontScale.Large => 2, _ => 1 };
        DensityChoice.SelectedIndex = s.density switch { Density.Compact => 2, Density.Medium => 1, _ => 0 };
        HomeToggle.IsOn = s.startOnHome;
        IntroToggle.IsOn = s.showIntro;
        UndoSendChoice.SelectedIndex = AppCore.Engine.UndoSendSeconds() switch { 0 => 0, <= 5 => 1, <= 10 => 2, <= 20 => 3, _ => 4 };
        NotifyToggle.IsOn = s.notifications;
        HomeDarkToggle.IsOn = s.homeDark;
        EventHintToggle.IsOn = AppCore.Engine.UiState("event_hints") != "0";
        FunModeToggle.IsOn = Ui.Playful;
        SuggestionsToggle.IsOn = AppCore.Engine.UiState("bt_suggestions") != "0";
        AiAutoToggle.IsOn = AppCore.Engine.AiAuto();
        BriefingToggle.IsOn = AppCore.Engine.UiState("briefing") != "0";
        WeekGroupsToggle.IsOn = AppCore.Engine.UiState("week_groups") != "0";
        AiListToggle.IsOn = AppCore.Engine.UiState("ai_list") != "0";
        AiTidyToggle.IsOn = AppCore.Engine.UiState("ai_tidy") != "0";
        HeaderAddressesToggle.IsOn = AppCore.Engine.UiState("header_addresses") == "1";
        ShowMcpSetup(AppCore.Engine.McpSetup(), string.Empty);
        VoiceToggle.IsOn = Voice.On;
        ShowVoiceSetup(AppCore.Engine.VoiceSetup(), string.Empty);
        ProToggle.IsOn = AppCore.Engine.UiState("settings_pro") == "1";
        ShowPro(ProToggle.IsOn);
        CompanyBox.Text = s.companyName;
        _companyLogo = s.companyLogo;
        ShowCompanyLogo();
        AiToggle.IsOn = s.aiEnabled;
        SignatureBox.Text = s.signature;
        AiProviderChoice.SelectedIndex = s.aiProvider switch { AiProvider.Local => 1, AiProvider.OpenAi => 2, AiProvider.Gemini => 3, _ => 0 };
        AiProviderChoice.IsEnabled = s.aiEnabled;
        ShowAiSetup(AppCore.Engine.AiSetup());
        TeamNameBox.Text = AppCore.Engine.TeamName();
        VersionText.Text = $"Mail42 {typeof(App).Assembly.GetName().Version?.ToString(3)} · Kern {Mail42CoreMethods.CoreVersion()}";
        DataDirText.Text = "Daten liegen lokal in " + AppCore.Engine.DataDir();
        ShowUpdateSetup(AppCore.Engine.UpdateSetup());
        _loading = false;
    }

    private async Task LoadAccountsAsync()
    {
        var accounts = await AppCore.Run(e => e.Accounts());
        AccountList.Children.Clear();
        foreach (var a in accounts)
        {
            var row = new Grid { ColumnSpacing = 12 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            FrameworkElement mark = new Ellipse { Width = 10, Height = 10, Margin = new Thickness(9, 0, 9, 0), Fill = Ui.Brush(a.color), VerticalAlignment = VerticalAlignment.Center };
            try
            {
                if (!string.IsNullOrEmpty(a.logo) && File.Exists(a.logo))
                {
                    mark = new Image { Width = 28, Height = 28, VerticalAlignment = VerticalAlignment.Center, Source = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(a.logo)) };
                }
            }
            catch (Exception ex)
            {
                Log.Write("Logo: " + ex.Message);
            }
            row.Children.Add(mark);
            var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            text.Children.Add(new TextBlock { Text = a.label, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
            var detail = a.kind == AccountKind.Demo ? "Beispielmails zum Ausprobieren" : $"{a.name} · {a.email}";
            if (!string.IsNullOrEmpty(a.lastSyncLabel)) detail += " · aktualisiert " + a.lastSyncLabel;
            text.Children.Add(new TextBlock { Text = detail, FontSize = 12, Opacity = 0.65, TextTrimming = TextTrimming.CharacterEllipsis });
            Grid.SetColumn(text, 1);
            row.Children.Add(text);
            var edit = new Button { Content = "Name und Logo", Tag = a };
            edit.Click += EditLook_Click;
            Grid.SetColumn(edit, 2);
            row.Children.Add(edit);
            var sign = new Button { Content = "Signatur", Tag = a };
            sign.Click += EditSignature_Click;
            Grid.SetColumn(sign, 3);
            row.Children.Add(sign);
            var away = new Button { Content = "Abwesenheit", Tag = a };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(away, "AccountAway");
            ToolTipService.SetToolTip(away, "Abwesenheitsnotiz: automatisch antworten, solange du nicht da bist");
            away.Click += async (_, _) =>
            {
                try
                {
                    await OutOfOfficeDialog.ShowAsync(XamlRoot, ActualTheme, a);
                }
                catch (Exception ex)
                {
                    Log.Write("Abwesenheitsnotiz: " + ex);
                }
            };
            Grid.SetColumn(away, 4);
            row.Children.Add(away);
            // Das Beispielkonto hat keinen Server; nur die Klicktests öffnen den Dialog auch dort.
            if (a.kind == AccountKind.Imap || LaunchOptions.Current.TestHooks)
            {
                var server = new Button { Content = "Server", Tag = a };
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(server, "AccountServer");
                ToolTipService.SetToolTip(server, "Posteingang, Postausgang, Benutzer und Passwort ändern");
                server.Click += async (_, _) =>
                {
                    try
                    {
                        if (!await AccountServerDialog.ShowAsync(XamlRoot, ActualTheme, a)) return;
                        await LoadAccountsAsync();
                        if (App.Window != null)
                        {
                            await App.Window.RefreshSidebarAsync();
                            App.Window.ShowMessage("Server-Einstellungen gespeichert");
                        }
                    }
                    catch (Exception ex)
                    {
                        Log.Write("Server-Einstellungen: " + ex);
                        App.Window?.ShowMessage(ex.Message);
                    }
                };
                Grid.SetColumn(server, 5);
                row.Children.Add(server);
            }
            var remove = new Button { Content = "Entfernen", Tag = a };
            remove.Click += Remove_Click;
            Grid.SetColumn(remove, 6);
            row.Children.Add(remove);
            AccountList.Children.Add(row);
        }
        DemoButton.Visibility = Ui.Visible(!accounts.Any(a => a.kind == AccountKind.Demo));
        await LoadPgpAsync(accounts);
        if (accounts.Count == 0)
        {
            AccountList.Children.Add(new TextBlock { Text = "Noch kein Konto eingerichtet.", Opacity = 0.65 });
        }
    }

    // ---------- Verschlüsselung ----------

    private async Task LoadPgpAsync(IReadOnlyList<Account>? accounts = null)
    {
        try
        {
            accounts ??= await AppCore.Run(en => en.Accounts());
            var keys = await AppCore.Run(en => en.PgpKeys());
            PgpList.Children.Clear();
            var index = 0;
            foreach (var a in accounts)
            {
                var own = keys.FirstOrDefault(k => k.own && k.accountId == a.id);
                var row = new Grid { ColumnSpacing = 12 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                text.Children.Add(new TextBlock { Text = a.label, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
                var state = new TextBlock
                {
                    Text = own == null ? "Noch kein Schlüssel" : "Schlüssel " + own.fingerprintPretty,
                    FontSize = 12,
                    Opacity = 0.65,
                    TextWrapping = TextWrapping.Wrap,
                    IsTextSelectionEnabled = own != null,
                };
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(state, "PgpState" + index);
                text.Children.Add(state);
                row.Children.Add(text);
                if (a.kind == AccountKind.Demo)
                {
                    var example = new Button { Content = "Beispiel-Mail schicken", Tag = a, VerticalAlignment = VerticalAlignment.Center };
                    Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(example, "PgpExample");
                    ToolTipService.SetToolTip(example, "Legt eine verschlüsselte Mail ins Demo-Postfach, damit du das Schloss einmal siehst");
                    example.Click += PgpExample_Click;
                    Grid.SetColumn(example, 1);
                    row.Children.Add(example);
                }
                var main = new Button { Tag = a, VerticalAlignment = VerticalAlignment.Center };
                if (own == null)
                {
                    main.Content = "Schlüssel anlegen";
                    Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(main, "PgpCreate" + index);
                    main.Click += PgpCreate_Click;
                }
                else
                {
                    main.Content = "Öffentlichen Schlüssel kopieren";
                    main.Tag = own;
                    Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(main, "PgpCopy" + index);
                    main.Click += PgpCopy_Click;
                }
                Grid.SetColumn(main, 2);
                row.Children.Add(main);
                PgpList.Children.Add(row);
                index++;
            }
            if (accounts.Count == 0)
            {
                PgpList.Children.Add(new TextBlock { Text = "Richte zuerst ein Konto ein.", Opacity = 0.65 });
            }
            var others = keys.Where(k => !k.own).ToList();
            if (others.Count > 0)
            {
                PgpList.Children.Add(new TextBlock { Text = "Schlüssel von Kontakten", FontSize = 12, Opacity = 0.65, Margin = new Thickness(0, 6, 0, 0) });
            }
            foreach (var key in others)
            {
                var row = new Grid { ColumnSpacing = 12 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                text.Children.Add(new TextBlock { Text = key.userId, TextTrimming = TextTrimming.CharacterEllipsis });
                text.Children.Add(new TextBlock { Text = key.fingerprintPretty, FontSize = 12, Opacity = 0.65, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true });
                row.Children.Add(text);
                var remove = new Button { Content = "Entfernen", Tag = key, VerticalAlignment = VerticalAlignment.Center };
                remove.Click += PgpRemove_Click;
                Grid.SetColumn(remove, 1);
                row.Children.Add(remove);
                PgpList.Children.Add(row);
            }
        }
        catch (Exception ex)
        {
            Log.Write("Schlüssel anzeigen: " + ex);
        }
    }

    /// <summary>Etwas mit Schlüsseln tun, die Liste neu zeigen und kurz sagen, was passiert ist.</summary>
    private async Task PgpAsync(Func<MailEngine, string> action)
    {
        try
        {
            var said = await AppCore.Run(action);
            await LoadPgpAsync();
            if (said.Length > 0) App.Window?.ShowMessage(said);
        }
        catch (Exception ex)
        {
            Log.Write("Schlüssel: " + ex);
            App.Window?.ShowMessage(ex.Message);
        }
    }

    private async void PgpCreate_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: Account account }) return;
        await PgpAsync(en => { en.PgpCreateKey(account.id); return "Schlüssel angelegt"; });
    }

    private async void PgpCopy_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: PgpKey key }) return;
        try
        {
            var text = await AppCore.Run(en => en.PgpPublicText(key.fingerprint));
            var package = new Windows.ApplicationModel.DataTransfer.DataPackage();
            package.SetText(text);
            Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(package);
            Windows.ApplicationModel.DataTransfer.Clipboard.Flush();
            App.Window?.ShowMessage("Öffentlicher Schlüssel kopiert. Du kannst ihn in eine Mail einfügen.");
        }
        catch (Exception ex)
        {
            Log.Write("Schlüssel kopieren: " + ex);
            App.Window?.ShowMessage("Der Schlüssel ließ sich nicht kopieren.");
        }
    }

    private async void PgpExample_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: Account account }) return;
        await PgpAsync(en => { en.PgpExampleMail(account.id); return "Die Beispiel-Mail liegt im Eingang des Demo-Postfachs"; });
        if (App.Window != null) await App.Window.RefreshSidebarAsync();
    }

    private async void PgpRemove_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: PgpKey key }) return;
        await PgpAsync(en => { en.PgpRemoveKey(key.fingerprint); return "Schlüssel entfernt"; });
    }

    private async void PgpImport_Click(object sender, RoutedEventArgs e)
    {
        var box = new TextBox
        {
            AcceptsReturn = true,
            TextWrapping = TextWrapping.NoWrap,
            Width = 440,
            Height = 180,
            FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Consolas"),
            FontSize = 12,
            PlaceholderText = "-----BEGIN PGP PUBLIC KEY BLOCK-----",
        };
        ScrollViewer.SetVerticalScrollBarVisibility(box, ScrollBarVisibility.Auto);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(box, "PgpImportText");
        var panel = new StackPanel { Spacing = 10 };
        panel.Children.Add(new TextBlock
        {
            Text = "Füge hier den öffentlichen Schlüssel ein, den dir dein Kontakt geschickt hat. Vergleiche danach am besten kurz am Telefon den Fingerabdruck.",
            TextWrapping = TextWrapping.Wrap,
            Width = 440,
            Opacity = 0.7,
        });
        panel.Children.Add(box);
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = "Schlüssel aufnehmen",
            Content = panel,
            PrimaryButtonText = "Aufnehmen",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Primary,
            IsPrimaryButtonEnabled = false,
        };
        box.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = box.Text.Trim().Length > 0;
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        var text = box.Text.Replace("\r", "\n");
        await PgpAsync(en => "Schlüssel von " + en.PgpImportPublic(text).userId + " aufgenommen");
    }

    private async void Remove_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: Account account }) return;
        var confirm = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = $"„{account.label}“ entfernen?",
            Content = "Die Mails werden nur auf diesem Computer gelöscht. Auf dem Server bleibt alles erhalten.",
            PrimaryButtonText = "Entfernen",
            CloseButtonText = "Abbrechen",
            DefaultButton = ContentDialogButton.Close,
        };
        if (await confirm.ShowAsync() != ContentDialogResult.Primary) return;
        await AppCore.Run(en => en.RemoveAccount(account.id));
        await LoadAccountsAsync();
        if (App.Window != null) await App.Window.RefreshSidebarAsync();
    }

    /// <summary>Felder für die Kennungen, unter denen Mail42 bei Microsoft und Google eingetragen ist.</summary>
    private void BuildOAuthSetup()
    {
        try
        {
            OAuthSetupList.Children.Clear();
            foreach (var setup in AppCore.Engine.OauthSetups())
            {
                var provider = setup.provider;
                // Die eingebaute Kennung wird nicht gezeigt: Die Felder sind nur für eine eigene Kennung der Firma da.
                // Ob hier schon eine eigene eingetragen wurde, merkt sich die App (der Kern nennt immer die wirksame).
                var ownKey = "oauth_own_" + (provider == OAuthProvider.Microsoft ? "microsoft" : "google");
                var own = AppCore.Engine.UiState(ownKey) == "1";
                var builtIn = !own && setup.clientId.Length > 0;
                var id = new TextBox
                {
                    Header = setup.provider == OAuthProvider.Microsoft ? "Microsoft: Anwendungs-ID (Client-ID)" : "Google: Client-ID",
                    Text = own ? setup.clientId : string.Empty,
                    PlaceholderText = builtIn ? "leer = die eingebaute Kennung von Mail42" : "noch nicht eingerichtet",
                    IsSpellCheckEnabled = false,
                };
                var secret = new TextBox
                {
                    Header = "Google: Clientschlüssel",
                    Text = own ? setup.clientSecret : string.Empty,
                    IsSpellCheckEnabled = false,
                    Visibility = Ui.Visible(setup.needsSecret),
                };
                async void Save(object sender, RoutedEventArgs e)
                {
                    try
                    {
                        var (newId, newSecret) = (id.Text.Trim(), secret.Text.Trim());
                        // Leer und nie etwas Eigenes eingetragen: nichts zu speichern, die eingebaute Kennung gilt weiter.
                        if (newId.Length == 0 && AppCore.Engine.UiState(ownKey) != "1") return;
                        await AppCore.Run(en =>
                        {
                            en.SetOauthSetup(provider, newId, newId.Length == 0 ? string.Empty : newSecret);
                            en.SetUiState(ownKey, newId.Length > 0 ? "1" : "0");
                        });
                    }
                    catch (Exception ex)
                    {
                        Log.Write("Anmeldung einrichten: " + ex.Message);
                        App.Window?.ShowMessage(ex.Message);
                    }
                }
                id.LostFocus += Save;
                secret.LostFocus += Save;
                OAuthSetupList.Children.Add(id);
                OAuthSetupList.Children.Add(secret);
            }
        }
        catch (Exception ex)
        {
            Log.Write("Anmeldung einrichten: " + ex.Message);
        }
    }

    private async void EditSignature_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: Account account }) await ShowSignatureDialogAsync(account);
    }

    /// <summary>
    /// Signatur-Assistent: ein paar Fragen („Wer bist du, was machst du?“), daraus baut Mail42 die Signatur.
    /// Das Ergebnis steht unten und lässt sich frei nachbearbeiten.
    /// </summary>
    public async Task ShowSignatureDialogAsync(Account account)
    {
        try
        {
            var current = await AppCore.Run(en => en.AccountSignature(account.id));
            var a = current.answers;

            TextBox Field(string header, string value, string hint = "") => new() { Header = header, Text = value, PlaceholderText = hint };
            var greeting = new ComboBox { Header = "Grußformel", IsEditable = true, HorizontalAlignment = HorizontalAlignment.Stretch };
            foreach (var g in new[] { "Mit freundlichen Grüßen", "Viele Grüße", "Freundliche Grüße", "Beste Grüße" }) greeting.Items.Add(g);
            if (!string.IsNullOrWhiteSpace(a.greeting) && !greeting.Items.Contains(a.greeting)) greeting.Items.Add(a.greeting);
            greeting.SelectedItem = string.IsNullOrWhiteSpace(a.greeting) ? null : a.greeting;
            var name = Field("Wer bist du?", a.name, "Vorname Nachname");
            var role = Field("Was machst du?", a.role, "z. B. Projektleitung, Technik, Büro");
            var company = Field("Firma", a.company);
            var address = Field("Adresse", a.address, "Straße Nr., PLZ Ort");
            var phone = Field("Telefon", a.phone);
            var mobile = Field("Mobil", a.mobile);
            var email = Field("E-Mail", a.email);
            var website = Field("Webseite", a.website);
            var legal = new TextBox
            {
                Header = "Pflichtangaben für Geschäftsmails (freiwillig auszufüllen)",
                Text = a.legal,
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                MinHeight = 64,
                PlaceholderText = "Geschäftsführung: …\rAmtsgericht …, HRB …\rUSt-IdNr. …",
            };
            var result = new TextBox { Header = "Deine Signatur (frei bearbeitbar)", AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 150, Text = current.own ? current.text : string.Empty };

            SignatureAnswers Answers() => new(
                (string.IsNullOrEmpty(greeting.Text) ? greeting.SelectedItem as string ?? string.Empty : greeting.Text).Trim(), name.Text, role.Text, company.Text, address.Text, phone.Text, mobile.Text, email.Text, website.Text,
                legal.Text.Replace("\r\n", "\n").Replace('\r', '\n'));

            // Solange niemand unten von Hand geändert hat, folgt die Signatur den Antworten.
            var generated = result.Text;
            void Regenerate(bool force)
            {
                try
                {
                    if (!force && result.Text.Replace("\r\n", "\n").Replace('\r', '\n') != generated) return;
                    generated = AppCore.Engine.BuildSignature(Answers());
                    result.Text = generated;
                    generated = result.Text.Replace("\r\n", "\n").Replace('\r', '\n');
                }
                catch (Exception ex)
                {
                    Log.Write("Signatur erzeugen: " + ex);
                }
            }
            if (!current.own) Regenerate(true);
            foreach (var box in new[] { name, role, company, address, phone, mobile, email, website, legal }) box.TextChanged += (_, _) => Regenerate(false);
            greeting.SelectionChanged += (_, _) => DispatcherQueue.TryEnqueue(() => Regenerate(false));
            greeting.TextSubmitted += (_, _) => DispatcherQueue.TryEnqueue(() => Regenerate(false));
            greeting.LostFocus += (_, _) => Regenerate(false);

            Grid Pair(FrameworkElement left, FrameworkElement right)
            {
                var grid = new Grid { ColumnSpacing = 12 };
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                Grid.SetColumn(right, 1);
                grid.Children.Add(left);
                grid.Children.Add(right);
                return grid;
            }

            var again = new HyperlinkButton { Content = "Aus den Antworten neu erzeugen", Padding = new Thickness(0) };
            again.Click += (_, _) => Regenerate(true);

            var form = new StackPanel { Spacing = 10, Width = 452 };
            form.Children.Add(new TextBlock { Text = "Beantworte kurz, wer du bist. Mail42 baut daraus die Signatur für dieses Konto. Was du leer lässt, fällt weg.", TextWrapping = TextWrapping.Wrap, Opacity = 0.75 });
            form.Children.Add(Pair(name, role));
            form.Children.Add(Pair(company, greeting));
            form.Children.Add(address);
            form.Children.Add(Pair(phone, mobile));
            form.Children.Add(Pair(email, website));
            form.Children.Add(legal);
            form.Children.Add(result);
            form.Children.Add(again);

            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot,
                RequestedTheme = ActualTheme,
                Title = $"Signatur für „{account.label}“",
                Content = new ScrollViewer { Content = form, MaxHeight = 560, Padding = new Thickness(0, 0, 16, 0), HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled },
                PrimaryButtonText = "Speichern",
                CloseButtonText = "Abbrechen",
                DefaultButton = ContentDialogButton.Primary,
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;

            var answers = Answers();
            var text = result.Text.Replace("\r\n", "\n").Replace('\r', '\n').TrimEnd();
            await AppCore.Run(en => en.SaveAccountSignature(account.id, answers, text));
            App.Window?.ShowMessage($"Signatur für „{account.label}“ gespeichert.");
        }
        catch (Exception ex)
        {
            Log.Write("Signatur: " + ex);
            App.Window?.ShowMessage("Die Signatur ließ sich nicht speichern: " + ex.Message);
        }
    }

    /// <summary>Anzeigename („Klug“, „Google“) und Logo eines Kontos ändern.</summary>
    private async void EditLook_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: Account account }) return;
        if (!await AccountLook.EditAsync(XamlRoot, ActualTheme, account.id, account.label, account.logo)) return;
        await LoadAccountsAsync();
        if (App.Window != null) await App.Window.RefreshSidebarAsync();
    }

    private async void AddAccount_Click(object sender, RoutedEventArgs e)
    {
        if (App.Window == null) return;
        await App.Window.AddAccountAsync();
    }

    private async void AddDemo_Click(object sender, RoutedEventArgs e)
    {
        await AppCore.Run(en => en.AddDemoAccount());
        await LoadAccountsAsync();
        if (App.Window != null) await App.Window.RefreshSidebarAsync();
    }

    private string _companyLogo = string.Empty;

    private void ShowCompanyLogo()
    {
        CompanyLogoText.Text = string.IsNullOrEmpty(_companyLogo) ? "Kein Logo gewählt." : System.IO.Path.GetFileName(_companyLogo);
        CompanyLogoClear.IsEnabled = !string.IsNullOrEmpty(_companyLogo);
    }

    private async void CompanyLogoChoose_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var picker = new Windows.Storage.Pickers.FileOpenPicker();
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(App.Window));
            foreach (var type in new[] { ".png", ".jpg", ".jpeg", ".ico", ".bmp", ".gif" }) picker.FileTypeFilter.Add(type);
            var file = await picker.PickSingleFileAsync();
            if (file == null) return;
            _companyLogo = file.Path;
            ShowCompanyLogo();
            Save();
        }
        catch (Exception ex)
        {
            Log.Write("Firmenlogo wählen: " + ex);
        }
    }

    private void CompanyLogoClear_Click(object sender, RoutedEventArgs e)
    {
        _companyLogo = string.Empty;
        ShowCompanyLogo();
        Save();
    }

    // ---------- Updates ----------

    private void ShowUpdateSetup(UpdateSetup setup)
    {
        var loading = _loading;
        _loading = true;
        UpdateUrlBox.Text = setup.url;
        UpdateChannelChoice.SelectedIndex = setup.channel == "test" ? 1 : 0;
        _loading = loading;
        UpdateCheckButton.IsEnabled = UpdateService.Ready(setup);
        if (!setup.available)
            UpdateStatus.Text = "Diese Ausgabe von Mail42 enthält noch nicht den Schlüssel der Firma. Updates sind deshalb abgeschaltet.";
        else if (setup.url.Length == 0)
            UpdateStatus.Text = "Es ist noch keine Adresse eingetragen.";
        else if (UpdateStatus.Text.StartsWith("Diese Ausgabe") || UpdateStatus.Text.StartsWith("Es ist noch"))
            UpdateStatus.Text = string.Empty;
    }

    private void SaveUpdateSetup()
    {
        if (_loading) return;
        try
        {
            var before = AppCore.Engine.UpdateSetup();
            var channel = UpdateChannelChoice.SelectedIndex == 1 ? "test" : "stabil";
            if (before.url == UpdateUrlBox.Text.Trim().TrimEnd('/') && before.channel == channel) return;
            AppCore.Engine.SetUpdateSetup(UpdateUrlBox.Text, UpdateChannelChoice.SelectedIndex == 1 ? "test" : "stabil");
            UpdateInstallButton.Visibility = Visibility.Collapsed;
            UpdateStatus.Text = string.Empty;
            ShowUpdateSetup(AppCore.Engine.UpdateSetup());
        }
        catch (Exception ex)
        {
            UpdateStatus.Text = ex.Message;
        }
    }

    private void UpdateSetup_Changed(object sender, RoutedEventArgs e) => SaveUpdateSetup();

    private void UpdateChannel_Changed(object sender, SelectionChangedEventArgs e) => SaveUpdateSetup();

    private async void UpdateCheck_Click(object sender, RoutedEventArgs e)
    {
        UpdateCheckButton.IsEnabled = false;
        UpdateInstallButton.Visibility = Visibility.Collapsed;
        UpdateStatus.Text = "Suche nach Updates …";
        try
        {
            var info = await UpdateService.CheckAsync();
            UpdateStatus.Text = info.notes.Length > 0 && info.install ? info.message + " " + info.notes : info.message;
            UpdateInstallButton.Visibility = Ui.Visible(info.install);
        }
        catch (Exception ex)
        {
            UpdateStatus.Text = ex.Message;
        }
        UpdateCheckButton.IsEnabled = true;
    }

    private async void UpdateInstall_Click(object sender, RoutedEventArgs e)
    {
        UpdateInstallButton.IsEnabled = UpdateCheckButton.IsEnabled = false;
        UpdateStatus.Text = "Die neue Version wird geladen und geprüft …";
        try
        {
            await UpdateService.InstallAsync();
        }
        catch (Exception ex)
        {
            Log.Write("Update: " + ex);
            UpdateStatus.Text = ex.Message;
            UpdateInstallButton.IsEnabled = UpdateCheckButton.IsEnabled = true;
        }
    }

    private void Selection_Changed(object sender, SelectionChangedEventArgs e) => Save();

    private void Signature_LostFocus(object sender, RoutedEventArgs e) => Save();

    private void Toggle_Changed(object sender, RoutedEventArgs e) => Save();

    // ---------- Aufklappbare Bereiche ----------

    /// <summary>Welcher Bereich offen ist; bleibt über das Neuaufbauen der Seite hinweg erhalten.</summary>
    private static string _openSection = "Darstellung";
    private readonly List<(string Title, Button Header, FontIcon Arrow, StackPanel Body)> _sectionParts = new();

    private static bool AllSectionsOpen => AppCore.Engine.UiState("settings_all_open") == "1";

    /// <summary>
    /// Die Einstellungen als aufklappbare Bereiche wie unter Android: Jede Überschrift wird zur Zeile mit Pfeil, es ist
    /// immer nur ein Bereich offen. „Alle aufklappen“ oben zeigt wieder alles auf einmal.
    /// </summary>
    private void BuildSections()
    {
        var titleStyle = (Style)Resources["SectionTitle"];
        var children = SettingsPanel.Children.ToList();
        StackPanel? body = null;
        foreach (var child in children)
        {
            if (child is TextBlock { } title && ReferenceEquals(title.Style, titleStyle))
            {
                var at = SettingsPanel.Children.IndexOf(title);
                SettingsPanel.Children.RemoveAt(at);
                var name = title.Text;
                var proOnly = title.Tag as string == "pro";
                var arrow = new FontIcon { Glyph = "\uE70D", FontSize = 11, Foreground = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["M42TextSecondary"], VerticalAlignment = VerticalAlignment.Center };
                var row = new Grid { ColumnSpacing = 10 };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                title.Style = null;
                title.FontSize = 15;
                title.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
                title.Margin = new Thickness(0);
                title.Tag = null;
                row.Children.Add(title);
                Grid.SetColumn(arrow, 1);
                row.Children.Add(arrow);
                var header = new Button
                {
                    Content = row,
                    Tag = proOnly ? "pro" : null,
                    HorizontalAlignment = HorizontalAlignment.Stretch,
                    HorizontalContentAlignment = HorizontalAlignment.Stretch,
                    Padding = new Thickness(4, 12, 6, 12),
                    Margin = new Thickness(0, 8, 0, 0),
                    BorderThickness = new Thickness(0),
                    Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent),
                };
                AutomationProperties.SetAutomationId(header, "Section_" + name);
                AutomationProperties.SetName(header, name);
                header.Click += (_, _) =>
                {
                    if (AllSectionsOpen) return;
                    _openSection = _openSection == name ? string.Empty : name;
                    ShowSections();
                };
                body = new StackPanel { Margin = new Thickness(0, 2, 0, 6) };
                SettingsPanel.Children.Insert(at, header);
                SettingsPanel.Children.Insert(at + 1, body);
                _sectionParts.Add((name, header, arrow, body));
            }
            else if (body != null && child is FrameworkElement element)
            {
                SettingsPanel.Children.Remove(element);
                body.Children.Add(element);
            }
        }
        var all = new HyperlinkButton { Padding = new Thickness(6, 2, 6, 3), Margin = new Thickness(-6, 12, 0, 0), FontSize = 12.5 };
        AutomationProperties.SetAutomationId(all, "SettingsExpandAll");
        all.Click += (_, _) =>
        {
            AppCore.Engine.SetUiState("settings_all_open", AllSectionsOpen ? "0" : "1");
            ShowSections();
        };
        _expandAll = all;
        foreach (var part in _sectionParts) CompactRows(part.Body);
        SettingsPanel.Children.Insert(_sectionParts.Count > 0 ? SettingsPanel.Children.IndexOf(_sectionParts[0].Header) : SettingsPanel.Children.Count, all);
        ShowSections();
    }

    private async void CalendarSources_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            if (await ServerDialog.ShowAsync(XamlRoot, ActualTheme)) App.Window?.SetUnreadCountsChanged();
        }
        catch (Exception ex)
        {
            Log.Write("Kalender einbinden: " + ex);
        }
    }

    private void Bug_Click(object sender, RoutedEventArgs e) => _ = App.Window?.ReportBugAsync();

    private HyperlinkButton? _expandAll;

    /// <summary>
    /// Kompakte Zeilen wie in der Übersicht (Kai, 5.12.2026): Titel links, Schalter oder Auswahl rechts, feine Linie
    /// dazwischen, keine Erklärtexte. Der Hinweis aus der Klammer wandert in den Tooltip. Die Felder selbst bleiben
    /// dieselben, sie werden nur in eine Zeile gesetzt; wird ein Feld ausgeblendet, verschwindet seine Zeile mit.
    /// </summary>
    private void CompactRows(DependencyObject parent)
    {
        if (parent is Border { Child: { } only })
        {
            CompactRows(only);
            return;
        }
        if (parent is not Panel panel) return;
        var line = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["M42Separator"];
        var made = false;
        foreach (var child in panel.Children.ToList())
        {
            string? header = child switch
            {
                ToggleSwitch { Header: string t } => t,
                ComboBox { Header: string c } => c,
                _ => null,
            };
            if (header == null || child is not Control control)
            {
                CompactRows(child);
                continue;
            }
            var at = panel.Children.IndexOf(control);
            panel.Children.RemoveAt(at);
            var cut = header.IndexOf(" (", StringComparison.Ordinal);
            var title = cut > 0 && header.EndsWith(')') ? header[..cut] : header;
            var label = new TextBlock { Text = title, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center, FontSize = 14 };
            var row = new Grid { ColumnSpacing = 16, MinHeight = 44, Padding = new Thickness(0, 4, 0, 4), BorderBrush = line, BorderThickness = new Thickness(0, 0, 0, 1), Tag = control.Tag };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.Children.Add(label);
            if (title != header) ToolTipService.SetToolTip(row, header[(cut + 2)..^1]);
            if (string.IsNullOrEmpty(AutomationProperties.GetName(control))) AutomationProperties.SetName(control, header);
            switch (control)
            {
                case ToggleSwitch toggle:
                    toggle.Header = null;
                    toggle.OnContent = string.Empty;
                    toggle.OffContent = string.Empty;
                    toggle.MinWidth = 0;
                    toggle.Margin = new Thickness(0, 0, -8, 0);
                    break;
                case ComboBox box:
                    box.Header = null;
                    box.MinWidth = 190;
                    break;
            }
            control.Tag = null;
            control.HorizontalAlignment = HorizontalAlignment.Right;
            control.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(control, 1);
            row.Children.Add(control);
            row.Visibility = control.Visibility;
            control.RegisterPropertyChangedCallback(UIElement.VisibilityProperty, (_, _) => row.Visibility = control.Visibility);
            panel.Children.Insert(at, row);
            made = true;
        }
        if (made && panel is StackPanel stack) stack.Spacing = Math.Min(stack.Spacing, 6);
    }

    private void ShowSections()
    {
        var all = AllSectionsOpen;
        if (_expandAll != null)
        {
            _expandAll.Content = all ? "Bereiche einzeln aufklappen" : "Alle Bereiche aufklappen";
            AutomationProperties.SetName(_expandAll, (string)_expandAll.Content);
        }
        foreach (var (title, _, arrow, body) in _sectionParts)
        {
            var open = all || title == _openSection;
            body.Visibility = Ui.Visible(open);
            arrow.Glyph = open ? "\uE70E" : "\uE70D";
            arrow.Visibility = Ui.Visible(!all);
        }
    }

    /// <summary>Seitenleiste in Schwarz: wirkt sofort, die übrige Darstellung bleibt, wie sie ist.</summary>
    /// <summary>Normal zeigt nur das, was jeder braucht. Pro blendet alles ein (alles mit Tag „pro“).</summary>
    private void ShowPro(bool pro)
    {
        ProHint.Text = pro
            ? "Du siehst alle Einstellungen, auch die für Technik und Feinheiten."
            : "Du siehst nur das Wichtigste. Einschalten zeigt alles: Schrift, Startseite, KI, Anmeldung und Update-Server.";
        Apply(SettingsPanel);

        void Apply(DependencyObject parent)
        {
            var children = parent switch
            {
                Panel p => p.Children.Cast<DependencyObject>().ToList(),
                Border b when b.Child != null => new List<DependencyObject> { b.Child },
                _ => new List<DependencyObject>(),
            };
            foreach (var child in children)
            {
                if (child is FrameworkElement { Tag: "pro" } element) element.Visibility = Ui.Visible(pro);
                else Apply(child);
            }
        }
    }

    private async void Pro_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        var pro = ProToggle.IsOn;
        ShowPro(pro);
        await AppCore.Run(en => en.SetUiState("settings_pro", pro ? "1" : "0"));
    }

    /// <summary>Panik-Modus (verspielt) oder seriöser Modus (ohne Effekte), auf allen Plattformen derselbe Wert.</summary>
    private void FunMode_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        App.Window?.SetPlayful(FunModeToggle.IsOn);
    }

    /// <summary>Ob der Kopf einer Mail neben den Namen auch die Mailadressen zeigt. Gilt ab der nächsten geöffneten Mail.</summary>
    private void HeaderAddresses_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        AppCore.Engine.SetUiState("header_addresses", HeaderAddressesToggle.IsOn ? "1" : "0");
    }

    /// <summary>Ob Big Thought auf der Startseite von sich aus Vorschläge macht.</summary>
    private void Suggestions_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        AppCore.Engine.SetUiState("bt_suggestions", SuggestionsToggle.IsOn ? "1" : "0");
    }

    /// <summary>Ob die KI von sich aus mitliest („Worum geht's“, Antwort-Bausteine). Geht nur mit eingerichteter KI.</summary>
    private void AiAuto_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        var want = AiAutoToggle.IsOn;
        AppCore.Engine.SetUiState("ai_auto", want ? "1" : "0");
        if (want && !AppCore.Engine.AiAuto())
        {
            App.Window?.ShowMessage("Erst die KI einrichten, dann geht das automatisch.");
            _loading = true;
            AiAutoToggle.IsOn = false;
            _loading = false;
        }
    }

    /// <summary>Wochen in der Liste, KI-Zeile statt Vorschau, aufbereitete Mailansicht: auf allen Plattformen dieselben Merker.</summary>
    private void ListSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        AppCore.Engine.SetUiState("week_groups", WeekGroupsToggle.IsOn ? "1" : "0");
        AppCore.Engine.SetUiState("ai_list", AiListToggle.IsOn ? "1" : "0");
        AppCore.Engine.SetUiState("ai_tidy", AiTidyToggle.IsOn ? "1" : "0");
        MailView.WeekGroups = WeekGroupsToggle.IsOn;
        MailView.AiList = AiListToggle.IsOn;
    }

    private void Briefing_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        AppCore.Engine.SetUiState("briefing", BriefingToggle.IsOn ? "1" : "0");
    }

    // ---------- Stimme von Big Thought ----------

    private VoiceSetup? _voiceSetup;

    private static string VoiceProviderKey(int index) => index switch { 1 => "openai", 2 => "elevenlabs", _ => string.Empty };

    private void ShowVoiceSetup(VoiceSetup setup, string status)
    {
        _voiceSetup = setup;
        var before = _loading;
        _loading = true;
        VoiceProviderChoice.SelectedIndex = setup.provider switch { "openai" => 1, "elevenlabs" => 2, _ => 0 };
        VoiceNameBox.Text = setup.voice;
        _loading = before;
        VoiceKeyBox.Password = string.Empty;
        ShowVoiceFields();
        VoiceStatus.Text = status.Length > 0 ? status : setup.hint;
    }

    private void ShowVoiceFields()
    {
        var provider = VoiceProviderKey(VoiceProviderChoice.SelectedIndex);
        var net = provider.Length > 0;
        VoiceKeyBox.Visibility = Ui.Visible(net);
        VoiceNameBox.Visibility = Ui.Visible(net);
        VoiceListRow.Visibility = Ui.Visible(provider == "elevenlabs");
        if (!net) return;
        var openai = provider == "openai";
        var has = openai ? _voiceSetup?.hasOpenaiKey == true : _voiceSetup?.hasElevenKey == true;
        VoiceKeyBox.Header = (openai ? "OpenAI" : "ElevenLabs") + "-Schlüssel" + (openai ? " (platform.openai.com, „API keys“)" : " (elevenlabs.io, „API Keys“)");
        VoiceKeyBox.PlaceholderText = has ? "Hinterlegt (leer lassen = unverändert)" : string.Empty;
        VoiceNameBox.Header = openai ? "Stimme (leer = onyx; z. B. alloy, nova, shimmer)" : "Stimmen-Kennung (leer = George)";
    }

    private void Voice_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        Voice.On = VoiceToggle.IsOn;
    }

    private void VoiceProvider_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        VoiceKeyBox.Password = string.Empty;
        VoiceNameBox.Text = string.Empty;
        ShowVoiceFields();
    }

    private async void VoiceSave_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var provider = VoiceProviderKey(VoiceProviderChoice.SelectedIndex);
            var voice = VoiceNameBox.Text.Trim();
            var key = VoiceKeyBox.Password.Trim();
            var setup = await AppCore.Run(en => en.SetVoiceSetup(provider, voice, provider == "openai" ? key : string.Empty, provider == "elevenlabs" ? key : string.Empty));
            ShowVoiceSetup(setup, "Stimme gespeichert. " + setup.hint);
        }
        catch (Exception ex)
        {
            VoiceStatus.Text = "Ließ sich nicht speichern: " + ex.Message;
        }
    }

    private List<VoiceChoice> _voices = new();

    /// <summary>ElevenLabs: die Stimmen des eigenen Kontos holen. Der Schlüssel aus dem Feld gilt, sonst der hinterlegte.</summary>
    private async void VoiceLoad_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            VoiceLoadButton.IsEnabled = false;
            VoiceStatus.Text = "Stimmen werden geladen …";
            var key = VoiceKeyBox.Password.Trim();
            _voices = await AppCore.Run(en => en.ElevenVoices(key));
            VoiceList.Items.Clear();
            foreach (var voice in _voices)
            {
                VoiceList.Items.Add(voice.description.Length > 0 ? $"{voice.name} ({voice.description})" : voice.name);
            }
            VoiceList.Visibility = Ui.Visible(_voices.Count > 0);
            var current = VoiceNameBox.Text.Trim();
            var at = _voices.FindIndex(v => v.id == current);
            if (at >= 0) VoiceList.SelectedIndex = at;
            VoiceStatus.Text = _voices.Count == 0 ? "Im Konto sind noch keine Stimmen." : "Wähle eine Stimme aus der Liste, dann „Speichern“ und „Probehören“.";
        }
        catch (Exception ex)
        {
            VoiceStatus.Text = ex.Message;
        }
        finally
        {
            VoiceLoadButton.IsEnabled = true;
        }
    }

    private void VoiceList_Changed(object sender, SelectionChangedEventArgs e)
    {
        var at = VoiceList.SelectedIndex;
        if (at >= 0 && at < _voices.Count) VoiceNameBox.Text = _voices[at].id;
    }

    private async void VoiceTry_Click(object sender, RoutedEventArgs e)
    {
        var problem = await Voice.SpeakAsync("Hallo, ich bin Big Thought. Was kann ich für dich tun?");
        if (problem.Length > 0) VoiceStatus.Text = problem;
    }

    // ---------- Postfach für Big Thought ----------

    private void ShowMcpSetup(McpSetup setup, string status)
    {
        McpUrlBox.Text = setup.url;
        McpTokenBox.Password = string.Empty;
        McpTokenBox.PlaceholderText = setup.hasToken ? "Hinterlegt (leer lassen = unverändert)" : string.Empty;
        McpCheckButton.IsEnabled = setup.url.Length > 0;
        McpStatus.Text = status;
    }

    private async void McpSave_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var url = McpUrlBox.Text.Trim();
            var token = McpTokenBox.Password.Trim();
            var setup = await AppCore.Run(en => en.SetMcpSetup(url, token));
            ShowMcpSetup(setup, setup.url.Length == 0 ? "Postfach-Zugriff ist aus." : "Gespeichert.");
        }
        catch (Exception ex)
        {
            Log.Write("Postfach-Server speichern: " + ex.Message);
            McpStatus.Text = ex.Message;
        }
    }

    private async void McpCheck_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            McpStatus.Text = "Prüfe …";
            McpStatus.Text = await AppCore.Run(en => en.McpCheck());
        }
        catch (Exception ex)
        {
            McpStatus.Text = ex.Message;
        }
    }

    private async void EventHint_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        var value = EventHintToggle.IsOn ? "1" : "0";
        await AppCore.Run(en => en.SetUiState("event_hints", value));
    }

    private void Save()
    {
        if (_loading) return;
        var s = AppCore.Engine.Settings() with
        {
            themeMode = ThemeChoice.SelectedIndex switch { 1 => ThemeMode.Light, 2 => ThemeMode.Dark, _ => ThemeMode.System },
            fontFamily = FontChoice.SelectedIndex <= 0 ? string.Empty : Fonts[FontChoice.SelectedIndex],
            fontScale = SizeChoice.SelectedIndex switch { 0 => FontScale.Small, 2 => FontScale.Large, _ => FontScale.Medium },
            density = DensityChoice.SelectedIndex switch { 2 => Density.Compact, 1 => Density.Medium, _ => Density.Comfortable },
            startOnHome = HomeToggle.IsOn,
            showIntro = IntroToggle.IsOn,
            notifications = NotifyToggle.IsOn,
            homeDark = HomeDarkToggle.IsOn,
            companyName = CompanyBox.Text.Trim(),
            companyLogo = _companyLogo,
            aiEnabled = AiToggle.IsOn,
            aiProvider = AiProviderChoice.SelectedIndex switch { 1 => AiProvider.Local, 2 => AiProvider.OpenAi, 3 => AiProvider.Gemini, _ => AiProvider.Claude },
            signature = SignatureBox.Text.Replace("\r\n", "\n").Replace('\r', '\n').TrimEnd(),
        };
        AiProviderChoice.IsEnabled = s.aiEnabled;
        ShowAiProvider();
        AiSetupHint.Text = AppCore.Engine.AiSetup().hint;
        AppCore.Engine.SaveSettings(s);
        // Neue Farben und Schriften sofort anwenden; die Ansichten werden beim nächsten Öffnen neu aufgebaut.
        App.Window?.ApplySettings();
    }

    private void TeamName_LostFocus(object sender, RoutedEventArgs e)
    {
        try
        {
            AppCore.Engine.SetTeamName(TeamNameBox.Text);
        }
        catch (Exception ex)
        {
            App.Window?.ShowMessage(ex.Message);
        }
    }

    private void ShowAiSetup(AiSetup setup)
    {
        _aiSetup = setup;
        ShowAiProvider();
        AiLocalUrl.Text = setup.localUrl;
        AiLocalModel.Text = setup.localModel;
        AiLocalKey.Password = string.Empty;
        AiClaudeKey.Password = string.Empty;
        AiLocalKey.PlaceholderText = setup.hasLocalKey ? "Hinterlegt (leer lassen = unverändert)" : string.Empty;
        AiClaudeKey.PlaceholderText = setup.hasClaudeKey ? "Hinterlegt (leer lassen = unverändert)" : "sk-ant-…";
        AiSetupHint.Text = setup.hint;
    }

    /// <summary>Nur die Felder des gewählten Anbieters zeigen.</summary>
    private void ShowAiProvider()
    {
        var index = AiProviderChoice.SelectedIndex;
        AiLocalPanel.Visibility = Ui.Visible(index == 1);
        AiClaudeKey.Visibility = Ui.Visible(index <= 0);
        AiCloudPanel.Visibility = Ui.Visible(index >= 2);
        if (index < 2) return;
        var openAi = index == 2;
        var has = openAi ? _aiSetup?.hasOpenaiKey == true : _aiSetup?.hasGeminiKey == true;
        AiCloudKey.Header = openAi ? "Schlüssel für OpenAI (von platform.openai.com)" : "Schlüssel für Gemini (von aistudio.google.com)";
        AiCloudKey.Password = string.Empty;
        AiCloudKey.PlaceholderText = has ? "Hinterlegt (leer lassen = unverändert)" : string.Empty;
        var model = (openAi ? _aiSetup?.openaiModel : _aiSetup?.geminiModel) ?? string.Empty;
        AiCloudModel.Items.Clear();
        if (model.Length > 0) AiCloudModel.Items.Add(model);
        AiCloudModel.SelectedItem = model.Length > 0 ? model : null;
        AiCloudModel.Text = model;
    }

    private AiSetup? _aiSetup;

    private AiProvider CloudProvider => AiProviderChoice.SelectedIndex == 3 ? AiProvider.Gemini : AiProvider.OpenAi;

    /// <summary>Holt mit dem hinterlegten (oder gerade eingetippten) Schlüssel die Modelle des Anbieters zur Auswahl.</summary>
    private async void AiCloudLoad_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var provider = CloudProvider;
            var (model, key) = (AiCloudModel.Text ?? string.Empty, AiCloudKey.Password);
            AiSetupHint.Text = "Modelle werden geladen …";
            if (key.Length > 0) _aiSetup = await AppCore.Run(en => en.SetAiCloud(provider, model, key));
            var models = await AppCore.Run(en => en.AiModels(provider));
            AiCloudModel.Items.Clear();
            foreach (var one in models) AiCloudModel.Items.Add(one);
            if (models.Contains(model)) AiCloudModel.SelectedItem = model;
            AiCloudKey.Password = string.Empty;
            if (key.Length > 0) AiCloudKey.PlaceholderText = "Hinterlegt (leer lassen = unverändert)";
            AiSetupHint.Text = models.Count > 0 ? $"{models.Count} Modelle gefunden. Bitte eins wählen und speichern." : "Der Anbieter nennt keine Modelle.";
        }
        catch (Exception ex)
        {
            AiSetupHint.Text = ex.Message;
        }
    }

    private async void AiSave_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            if (AiProviderChoice.SelectedIndex >= 2)
            {
                var provider = CloudProvider;
                var (cloudModel, cloudKey) = ((AiCloudModel.SelectedItem as string) ?? AiCloudModel.Text ?? string.Empty, AiCloudKey.Password);
                ShowAiSetup(await AppCore.Run(en => en.SetAiCloud(provider, cloudModel, cloudKey)));
                return;
            }
            var (url, model, localKey, claudeKey) = (AiLocalUrl.Text, AiLocalModel.Text, AiLocalKey.Password, AiClaudeKey.Password);
            ShowAiSetup(await AppCore.Run(en => en.SetAiSetup(url, model, localKey, claudeKey)));
        }
        catch (Exception ex)
        {
            AiSetupHint.Text = ex.Message;
        }
    }

    private async void Snippets_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            await SnippetsDialog.ShowAsync(XamlRoot, ActualTheme);
        }
        catch (Exception ex)
        {
            Log.Write("Textbausteine: " + ex);
        }
    }

    private async void UndoSend_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        try
        {
            if ((UndoSendChoice.SelectedItem as ComboBoxItem)?.Tag is string tag && uint.TryParse(tag, out var seconds))
            {
                await AppCore.Run(en => en.SetUndoSendSeconds(seconds));
            }
        }
        catch (Exception ex)
        {
            Log.Write("Bedenkzeit: " + ex);
        }
    }
}
