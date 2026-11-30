using System.ComponentModel;
using System.Runtime.CompilerServices;
using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.UI.Text;

namespace Mail42.ViewModels;

/// <summary>Eine Zeile der Nachrichtenliste. Die Daten kommen fertig aus dem Kern.</summary>
public sealed class MessageItem : INotifyPropertyChanged
{
    private bool _unread;
    private bool _flagged;

    /// <summary>So nennt die Liste die Zeile für Vorlesehilfen und Klicktests.</summary>
    public override string ToString() => $"{Sender}: {Subject}";

    public MessageItem(MessageRow row, bool dark = false)
    {
        Row = row;
        _unread = row.unread;
        _flagged = row.flagged;
        AvatarBrush = Ui.Brush(row.avatarColor);
        // Kategorie als ruhige Pille: Farbe zart als Fläche, Schrift gut lesbar.
        Categories = row.categories
            .Select(c => new CategoryChip(c.name, Ui.Brush(c.color, (byte)(dark ? 60 : 34)), CategoryText(c.color, dark)))
            .ToList();
    }

    public MessageRow Row { get; }
    public long Id => Row.id;
    public string Sender => Row.sender;
    public string Initials => Row.initials;
    public string Subject => Row.subject;
    public string Preview => Row.preview;
    public string Date => Row.dateLabel;
    public SolidColorBrush AvatarBrush { get; }
    public List<CategoryChip> Categories { get; }
    public Visibility AttachmentVisibility => Ui.Visible(Row.hasAttachments);
    public Visibility AnsweredVisibility => Ui.Visible(Row.answered);
    public Visibility AvatarVisibility => Ui.AvatarVisibility;
    public Visibility CategoriesVisibility => Ui.Visible(Categories.Count > 0);

    /// <summary>Schriftfarbe der Kategorie: im Hellen abgedunkelt, im Dunklen aufgehellt, damit sie lesbar bleibt.</summary>
    private static SolidColorBrush CategoryText(string hex, bool dark)
    {
        var c = Ui.ParseColor(hex);
        byte Mix(byte v) => dark ? (byte)(v + (255 - v) * 0.55) : (byte)(v * 0.62);
        return new SolidColorBrush(Windows.UI.Color.FromArgb(255, Mix(c.R), Mix(c.G), Mix(c.B)));
    }

    public bool Unread
    {
        get => _unread;
        set
        {
            if (_unread == value) return;
            _unread = value;
            OnChanged();
            OnChanged(nameof(UnreadDotOpacity));
            OnChanged(nameof(StrongWeight));
        }
    }

    public bool Flagged
    {
        get => _flagged;
        set
        {
            if (_flagged == value) return;
            _flagged = value;
            OnChanged();
            OnChanged(nameof(FlagVisibility));
        }
    }

    public double UnreadDotOpacity => _unread ? 1 : 0;
    public FontWeight StrongWeight => _unread ? FontWeights.SemiBold : FontWeights.Normal;
    public Visibility FlagVisibility => Ui.Visible(_flagged);

    public event PropertyChangedEventHandler? PropertyChanged;

    private void OnChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}

public sealed record CategoryChip(string Name, SolidColorBrush Background, SolidColorBrush Foreground);

/// <summary>Gruppe in der Nachrichtenliste mit Zwischenüberschrift („Heute“, „Braucht dich“ …).</summary>
public sealed class MessageGroup : List<MessageItem>
{
    public MessageGroup(string key)
    {
        Key = key;
        Title = key.ToUpperInvariant();
    }

    public string Key { get; }
    public string Title { get; }
}
