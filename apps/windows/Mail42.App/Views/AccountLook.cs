using Mail42.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Mail42.Views;

/// <summary>
/// Der Dialog „Name und Icon“ eines Kontos. Er ist aus den Einstellungen und per Klick auf das Konto
/// in der Seitenleiste erreichbar.
/// </summary>
public static class AccountLook
{
    /// <summary>Liefert wahr, wenn etwas gespeichert wurde.</summary>
    public static async Task<bool> EditAsync(XamlRoot root, ElementTheme theme, long accountId, string label, string currentLogo)
    {
        try
        {
            var logo = currentLogo ?? string.Empty;
            var name = new TextBox { Header = "Name des Kontos", Text = label, PlaceholderText = "Leer lassen für den Namen des Anbieters" };
            var logoText = new TextBlock { VerticalAlignment = VerticalAlignment.Center, Opacity = 0.7, FontSize = 12, TextTrimming = TextTrimming.CharacterEllipsis };
            void ShowLogo() => logoText.Text = string.IsNullOrEmpty(logo) ? "Kein Icon gewählt, es wird ein Farbpunkt gezeigt." : System.IO.Path.GetFileName(logo);
            ShowLogo();
            var choose = new Button { Content = "Icon wählen …" };
            choose.Click += async (_, _) =>
            {
                try
                {
                    var picker = new Windows.Storage.Pickers.FileOpenPicker();
                    WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(App.Window));
                    foreach (var type in new[] { ".png", ".jpg", ".jpeg", ".ico", ".bmp", ".gif" }) picker.FileTypeFilter.Add(type);
                    var file = await picker.PickSingleFileAsync();
                    if (file == null) return;
                    logo = file.Path;
                    ShowLogo();
                }
                catch (Exception ex)
                {
                    Log.Write("Icon wählen: " + ex);
                }
            };
            var clear = new Button { Content = "Icon entfernen" };
            clear.Click += (_, _) =>
            {
                logo = string.Empty;
                ShowLogo();
            };
            var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            buttons.Children.Add(choose);
            buttons.Children.Add(clear);
            var content = new StackPanel { Spacing = 12, MinWidth = 380 };
            content.Children.Add(name);
            content.Children.Add(new TextBlock
            {
                Text = "Das Icon steht in der Seitenleiste vor dem Konto. Am besten eignet sich ein kleines quadratisches Bild, zum Beispiel das Firmenlogo.",
                FontSize = 12,
                Opacity = 0.7,
                TextWrapping = TextWrapping.Wrap,
            });
            content.Children.Add(buttons);
            content.Children.Add(logoText);
            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = theme,
                Title = "Name und Icon",
                Content = content,
                PrimaryButtonText = "Speichern",
                CloseButtonText = "Abbrechen",
                DefaultButton = ContentDialogButton.Primary,
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return false;

            // Das Bild wird in den Datenordner kopiert, damit es bleibt, auch wenn das Original verschwindet.
            if (!string.IsNullOrEmpty(logo) && logo != currentLogo)
            {
                var dir = System.IO.Path.Combine(AppCore.DataDir, "Logos");
                Directory.CreateDirectory(dir);
                var copy = System.IO.Path.Combine(dir, $"{accountId}-{DateTime.Now:yyyyMMddHHmmss}{System.IO.Path.GetExtension(logo)}");
                File.Copy(logo, copy, true);
                logo = copy;
            }
            var saved = name.Text.Trim();
            await AppCore.Run(en => en.SetAccountLook(accountId, saved, logo));
            return true;
        }
        catch (Exception ex)
        {
            Log.Write("Konto anpassen: " + ex);
            App.Window?.ShowMessage(ex.Message);
            return false;
        }
    }
}
