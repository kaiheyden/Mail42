using Mail42.Core;
using Mail42.Services;
using Mail42.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace Mail42.Views;

/// <summary>Lesebereich. Die Mail selbst zeigt ein eingebetteter Browser ohne Skripte und ohne Internetbilder.</summary>
public sealed partial class ReaderView : UserControl
{
    private MessageItem? _item;
    private MessageDetail? _detail;
    private bool _webReady;
    private int _version;

    public event Action<MessageItem>? FlagChanged;
    public event Action<MessageItem>? UnreadChanged;

    public ReaderView()
    {
        InitializeComponent();
    }

    private async Task EnsureWebAsync()
    {
        if (_webReady) return;
        await Web.EnsureCoreWebView2Async();
        var s = Web.CoreWebView2.Settings;
        s.IsScriptEnabled = false;
        s.AreDefaultScriptDialogsEnabled = false;
        s.IsWebMessageEnabled = false;
        s.AreDevToolsEnabled = false;
        s.IsStatusBarEnabled = false;
        s.AreBrowserAcceleratorKeysEnabled = false;
        s.IsZoomControlEnabled = true;
        Web.CoreWebView2.NavigationStarting += OnNavigationStarting;
        Web.CoreWebView2.NewWindowRequested += OnNewWindowRequested;
        _webReady = true;
    }

    /// <summary>Links öffnen im Standardbrowser, nie im Lesebereich.</summary>
    private void OnNavigationStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs args)
    {
        var uri = args.Uri ?? string.Empty;
        if (uri.StartsWith("data:", StringComparison.OrdinalIgnoreCase) || uri == "about:blank") return;
        args.Cancel = true;
        OpenExternal(uri);
    }

    private void OnNewWindowRequested(CoreWebView2 sender, CoreWebView2NewWindowRequestedEventArgs args)
    {
        args.Handled = true;
        OpenExternal(args.Uri);
    }

    private static void OpenExternal(string uri)
    {
        if (Uri.TryCreate(uri, UriKind.Absolute, out var u) && (u.Scheme is "http" or "https" or "mailto"))
        {
            _ = Windows.System.Launcher.LaunchUriAsync(u);
        }
    }

    public void Clear()
    {
        _item = null;
        _detail = null;
        Content.Visibility = Visibility.Collapsed;
        EmptyState.Visibility = Visibility.Visible;
    }

    public async Task ShowAsync(MessageItem item)
    {
        _item = item;
        await LoadAsync();
    }

    public Task ReloadAsync() => _item == null ? Task.CompletedTask : LoadAsync();

    private async Task LoadAsync()
    {
        if (_item == null) return;
        var version = ++_version;
        var id = _item.Id;
        var dark = App.Window?.IsDark ?? false;
        EmptyState.Visibility = Visibility.Collapsed;
        Content.Visibility = Visibility.Visible;
        ErrorText.Visibility = Visibility.Collapsed;
        try
        {
            var detail = await Core.Run(e => e.Message(id, dark));
            if (version != _version) return;
            _detail = detail;
            Subject.Text = detail.subject;
            Sender.Text = detail.sender;
            SenderEmail.Text = detail.sender == detail.senderEmail ? string.Empty : detail.senderEmail;
            Avatar.Fill = Ui.Brush(detail.avatarColor);
            AvatarText.Text = detail.initials;
            DateText.Text = detail.dateLong;
            var to = detail.to.Count > 0 ? "An: " + string.Join(", ", detail.to) : string.Empty;
            var cc = detail.cc.Count > 0 ? "   Kopie: " + string.Join(", ", detail.cc) : string.Empty;
            Recipients.Text = to + cc;
            Attachments.ItemsSource = detail.attachments;
            Attachments.Visibility = Ui.Visible(detail.attachments.Count > 0);
            RemoteNote.Visibility = Ui.Visible(detail.remoteContentBlocked);
            UpdateState(_item);

            await EnsureWebAsync();
            if (version != _version) return;
            var theme = ThemeService.For(dark ? ElementTheme.Dark : ElementTheme.Light);
            Web.DefaultBackgroundColor = Ui.ParseColor(theme.colors.background);
            Web.Visibility = Visibility.Visible;
            Web.NavigateToString(detail.htmlDocument);
        }
        catch (Exception ex)
        {
            if (version != _version) return;
            Log.Write("Nachricht: " + ex);
            Web.Visibility = Visibility.Collapsed;
            ErrorText.Text = "Diese Nachricht konnte nicht geladen werden: " + ex.Message;
            ErrorText.Visibility = Visibility.Visible;
        }
    }

    public void UpdateState(MessageItem item)
    {
        if (_item?.Id != item.Id) return;
        UnreadIcon.Glyph = item.Unread ? "\uE8C3" : "\uE91F";
        ToolTipService.SetToolTip(UnreadButton, item.Unread ? "Als gelesen markieren (Strg+U)" : "Als ungelesen markieren (Strg+U)");
        if (item.Flagged)
        {
            var dark = App.Window?.IsDark == true;
            FlagIcon.Foreground = Ui.Brush(ThemeService.For(dark ? ElementTheme.Dark : ElementTheme.Light).colors.flag);
        }
        else
        {
            FlagIcon.ClearValue(IconElement.ForegroundProperty);
        }
        ToolTipService.SetToolTip(FlagButton, item.Flagged ? "Markierung entfernen (Strg+Umschalt+G)" : "Markieren (Strg+Umschalt+G)");
    }

    private void Unread_Click(object sender, RoutedEventArgs e)
    {
        if (_item != null) UnreadChanged?.Invoke(_item);
    }

    private void Flag_Click(object sender, RoutedEventArgs e)
    {
        if (_item != null) FlagChanged?.Invoke(_item);
    }

    /// <summary>Anhang in einen eigenen Ordner speichern und mit der passenden App öffnen.</summary>
    private async void Attachment_Click(object sender, RoutedEventArgs e)
    {
        if (_detail == null || sender is not Button { DataContext: Attachment attachment }) return;
        var index = _detail.attachments.IndexOf(attachment);
        if (index < 0) return;
        var id = _detail.id;
        try
        {
            var data = await Core.Run(en => en.Attachment(id, (uint)index));
            var dir = Path.Combine(Core.DataDir, "Anhaenge", id.ToString());
            Directory.CreateDirectory(dir);
            var safeName = string.Concat(data.name.Split(Path.GetInvalidFileNameChars()));
            if (string.IsNullOrWhiteSpace(safeName)) safeName = "Anhang";
            var path = Path.Combine(dir, safeName);
            await File.WriteAllBytesAsync(path, data.data);
            var file = await Windows.Storage.StorageFile.GetFileFromPathAsync(path);
            await Windows.System.Launcher.LaunchFileAsync(file);
        }
        catch (Exception ex)
        {
            Log.Write("Anhang: " + ex);
            ErrorText.Text = "Anhang konnte nicht geöffnet werden: " + ex.Message;
            ErrorText.Visibility = Visibility.Visible;
        }
    }
}
