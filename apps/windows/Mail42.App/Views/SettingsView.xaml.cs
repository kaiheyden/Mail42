using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Shapes;

namespace Mail42.Views;

/// <summary>Einstellungen. Gespeichert wird im Kern, damit Windows und Mac dieselben Werte kennen.</summary>
public sealed partial class SettingsView : UserControl
{
    private static readonly string[] Fonts =
    {
        "Systemschrift", "Segoe UI", "Aptos", "Calibri", "Arial", "Verdana", "Tahoma", "Georgia", "Cambria",
    };

    private bool _loading = true;

    public SettingsView()
    {
        InitializeComponent();
        foreach (var f in Fonts) FontChoice.Items.Add(f);
        Load();
        Loaded += async (_, _) => await LoadAccountsAsync();
    }

    private void Load()
    {
        _loading = true;
        var s = AppCore.Engine.Settings();
        ThemeChoice.SelectedIndex = s.themeMode switch { ThemeMode.Light => 1, ThemeMode.Dark => 2, _ => 0 };
        var fontIndex = Array.IndexOf(Fonts, s.fontFamily);
        FontChoice.SelectedIndex = string.IsNullOrEmpty(s.fontFamily) || fontIndex < 0 ? 0 : fontIndex;
        SizeChoice.SelectedIndex = s.fontScale switch { FontScale.Small => 0, FontScale.Large => 2, _ => 1 };
        CompactToggle.IsOn = s.density == Density.Compact;
        HomeToggle.IsOn = s.startOnHome;
        IntroToggle.IsOn = s.showIntro;
        AiToggle.IsOn = s.aiEnabled;
        SignatureBox.Text = s.signature;
        AiProviderChoice.SelectedIndex = s.aiProvider == AiProvider.Local ? 1 : 0;
        AiProviderChoice.IsEnabled = s.aiEnabled;
        VersionText.Text = $"Mail42 {typeof(App).Assembly.GetName().Version?.ToString(3)} · Kern {Mail42CoreMethods.CoreVersion()}";
        DataDirText.Text = "Daten liegen lokal in " + AppCore.Engine.DataDir();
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
            row.Children.Add(new Ellipse { Width = 10, Height = 10, Fill = Ui.Brush(a.color), VerticalAlignment = VerticalAlignment.Center });
            var text = new StackPanel();
            text.Children.Add(new TextBlock { Text = a.name, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
            var detail = a.kind == AccountKind.Demo ? "Beispielmails zum Ausprobieren" : a.email;
            if (!string.IsNullOrEmpty(a.lastSyncLabel)) detail += " · aktualisiert " + a.lastSyncLabel;
            text.Children.Add(new TextBlock { Text = detail, FontSize = 12, Opacity = 0.65 });
            Grid.SetColumn(text, 1);
            row.Children.Add(text);
            var remove = new Button { Content = "Entfernen", Tag = a };
            remove.Click += Remove_Click;
            Grid.SetColumn(remove, 2);
            row.Children.Add(remove);
            AccountList.Children.Add(row);
        }
        DemoButton.Visibility = Ui.Visible(!accounts.Any(a => a.kind == AccountKind.Demo));
        if (accounts.Count == 0)
        {
            AccountList.Children.Add(new TextBlock { Text = "Noch kein Konto eingerichtet.", Opacity = 0.65 });
        }
    }

    private async void Remove_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: Account account }) return;
        var confirm = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = $"„{account.name}“ entfernen?",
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

    private void Selection_Changed(object sender, SelectionChangedEventArgs e) => Save();

    private void Signature_LostFocus(object sender, RoutedEventArgs e) => Save();

    private void Toggle_Changed(object sender, RoutedEventArgs e) => Save();

    private void Save()
    {
        if (_loading) return;
        var s = AppCore.Engine.Settings() with
        {
            themeMode = ThemeChoice.SelectedIndex switch { 1 => ThemeMode.Light, 2 => ThemeMode.Dark, _ => ThemeMode.System },
            fontFamily = FontChoice.SelectedIndex <= 0 ? string.Empty : Fonts[FontChoice.SelectedIndex],
            fontScale = SizeChoice.SelectedIndex switch { 0 => FontScale.Small, 2 => FontScale.Large, _ => FontScale.Medium },
            density = CompactToggle.IsOn ? Density.Compact : Density.Comfortable,
            startOnHome = HomeToggle.IsOn,
            showIntro = IntroToggle.IsOn,
            aiEnabled = AiToggle.IsOn,
            aiProvider = AiProviderChoice.SelectedIndex == 1 ? AiProvider.Local : AiProvider.Claude,
            signature = SignatureBox.Text.Replace("\r\n", "\n").Replace('\r', '\n').TrimEnd(),
        };
        AiProviderChoice.IsEnabled = s.aiEnabled;
        AppCore.Engine.SaveSettings(s);
        // Neue Farben und Schriften sofort anwenden; die Ansichten werden beim nächsten Öffnen neu aufgebaut.
        App.Window?.ApplySettings();
    }
}
