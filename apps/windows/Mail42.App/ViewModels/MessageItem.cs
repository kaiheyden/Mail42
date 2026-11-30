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

    public MessageItem(MessageRow row)
    {
        Row = row;
        _unread = row.unread;
        _flagged = row.flagged;
        AvatarBrush = Ui.Brush(row.avatarColor);
        Categories = row.categories.Select(c => new CategoryChip(c.name, Ui.Brush(c.color))).ToList();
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

    public bool Unread
    {
        get => _unread;
        set
        {
            if (_unread == value) return;
            _unread = value;
            OnChanged();
            OnChanged(nameof(UnreadDotOpacity));
            OnChanged(nameof(SenderWeight));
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
    public FontWeight SenderWeight => _unread ? FontWeights.SemiBold : FontWeights.Normal;
    public Visibility FlagVisibility => Ui.Visible(_flagged);

    public event PropertyChangedEventHandler? PropertyChanged;

    private void OnChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}

public sealed record CategoryChip(string Name, SolidColorBrush Brush);
