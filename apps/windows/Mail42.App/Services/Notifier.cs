using Microsoft.Windows.AppNotifications;
using Microsoft.Windows.AppNotifications.Builder;

namespace Mail42.Services;

/// <summary>
/// Windows-Benachrichtigungen bei neuer Mail. Geht beim Einrichten etwas schief, bleibt Mail42 einfach still:
/// Benachrichtigungen dürfen die App nie am Starten hindern.
/// </summary>
public static class Notifier
{
    private static bool _ready;

    /// <summary>Wird gemeldet, wenn jemand auf eine Benachrichtigung klickt (nicht im Oberflächen-Thread).</summary>
    public static event Action? Clicked;

    public static void Start()
    {
        try
        {
            if (!AppNotificationManager.IsSupported()) return;
            AppNotificationManager.Default.NotificationInvoked += (_, _) => Clicked?.Invoke();
            AppNotificationManager.Default.Register();
            _ready = true;
        }
        catch (Exception ex)
        {
            Log.Write("Benachrichtigungen einrichten: " + ex.Message);
        }
    }

    public static void Stop()
    {
        if (!_ready) return;
        try
        {
            AppNotificationManager.Default.Unregister();
        }
        catch (Exception ex)
        {
            Log.Write("Benachrichtigungen beenden: " + ex.Message);
        }
        _ready = false;
    }

    public static void Show(string title, string text)
    {
        if (!_ready) return;
        try
        {
            var builder = new AppNotificationBuilder().AddText(title);
            if (!string.IsNullOrWhiteSpace(text)) builder.AddText(text);
            AppNotificationManager.Default.Show(builder.BuildNotification());
        }
        catch (Exception ex)
        {
            Log.Write("Benachrichtigung: " + ex.Message);
        }
    }
}
