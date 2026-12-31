using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// Hilfen für das eigene Icon eines Kontos (Auswahl und Ablage im Datenordner).
/// Der Dialog dazu ist „Konto bearbeiten“ (<see cref="AccountEditDialog"/>).
/// </summary>
public static class AccountLook
{
    /// <summary>Das Bild wird in den Datenordner kopiert, damit es bleibt, auch wenn das Original verschwindet.</summary>
    public static string KeepLogo(long accountId, string logo, string currentLogo)
    {
        if (string.IsNullOrEmpty(logo) || logo == currentLogo) return logo;
        var dir = System.IO.Path.Combine(AppCore.DataDir, "Logos");
        Directory.CreateDirectory(dir);
        var copy = System.IO.Path.Combine(dir, $"{accountId}-{DateTime.Now:yyyyMMddHHmmss}{System.IO.Path.GetExtension(logo)}");
        File.Copy(logo, copy, true);
        return copy;
    }

    /// <summary>Ein Bild für das Konto auswählen; null, wenn abgebrochen.</summary>
    public static async Task<string?> PickLogoAsync()
    {
        var picker = new Windows.Storage.Pickers.FileOpenPicker();
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(App.Window));
        foreach (var type in new[] { ".png", ".jpg", ".jpeg", ".ico", ".bmp", ".gif" }) picker.FileTypeFilter.Add(type);
        var file = await picker.PickSingleFileAsync();
        return file?.Path;
    }
}
