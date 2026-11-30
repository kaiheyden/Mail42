using Mail42.Services;
using Microsoft.UI.Xaml;

namespace Mail42;

public partial class App : Application
{
    public static MainWindow? Window { get; private set; }

    public App()
    {
        InitializeComponent();
        UnhandledException += (_, e) =>
        {
            Log.Write("Unbehandelter Fehler: " + e.Exception);
            e.Handled = true;
        };
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        AppCore.Initialize();
        ThemeService.Apply();
        Window = new MainWindow();
        Window.Activate();
    }
}
