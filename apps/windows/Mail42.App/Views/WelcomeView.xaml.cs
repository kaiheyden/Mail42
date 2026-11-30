using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

public sealed partial class WelcomeView : UserControl
{
    public WelcomeView()
    {
        InitializeComponent();
    }

    private async void AddAccount_Click(object sender, RoutedEventArgs e)
    {
        if (App.Window != null) await App.Window.AddAccountAsync();
    }

    private async void Demo_Click(object sender, RoutedEventArgs e)
    {
        await AppCore.Run(en => en.AddDemoAccount());
        if (App.Window != null) await App.Window.ReloadAllAsync("home");
    }
}
