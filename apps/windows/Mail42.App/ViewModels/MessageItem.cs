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
        // Bearbeitungsstand aus gemeinsamen Postfächern: wer dran ist oder wer es erledigt hat.
        if (row.workState != WorkState.Open)
        {
            var done = row.workState == WorkState.Done;
            var color = done ? "#3C9A5F" : "#C98A00";
            var who = row.handler.Length == 0 ? string.Empty : row.handledByMe ? " · ich" : " · " + row.handler;
            Categories.Insert(0, new CategoryChip((done ? "Erledigt" : "In Arbeit") + who, Ui.Brush(color, (byte)(dark ? 60 : 34)), CategoryText(color, dark)));
        }
    }

    public MessageRow Row { get; }
    public long Id => Row.id;
    public string Sender => Row.sender;
    public string Initials => Row.initials;
    public string Subject => Row.subject;
    /// <summary>Die Vorschau; hat die KI die Mail eingeordnet (Liste mit KI vereinfachen), steht stattdessen ihre kurze Zeile da.</summary>
    // Bei der Suche „Überall“ steht vorn, wo die Mail liegt (z. B. „Gesendet · Klug“).
    public string Preview => (Row.place.Length > 0 ? Row.place + "  ·  " : string.Empty) + (_aiLine.Length > 0 ? _aiLine : Row.preview);

    private string _aiLine = string.Empty;

    public void SetAiLine(string text)
    {
        if (_aiLine == text) return;
        _aiLine = text;
        OnChanged(nameof(Preview));
        OnChanged(nameof(InlinePreview));
        OnChanged(nameof(ColumnPreview));
    }
    public string Date => Row.dateLabel;
    public SolidColorBrush AvatarBrush { get; }
    public List<CategoryChip> Categories { get; }
    public Visibility AttachmentVisibility => Ui.Visible(Row.hasAttachments);
    public Visibility AnsweredVisibility => Ui.Visible(Row.answered);
    public Visibility AvatarVisibility => Ui.AvatarVisibility;
    public Visibility CategoriesVisibility => Ui.Visible(Categories.Count > 0 && (!Compact || _expanded));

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
            OnChanged(nameof(CheckOpacity));
            OnChanged(nameof(StrongWeight));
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

    public double UnreadDotOpacity => _unread && !_checked && !_hover && !_marking ? 1 : 0;

    private bool _marking;

    /// <summary>Wahr, solange in der Liste markiert wird: Dann zeigen alle Zeilen vorn ihr Handtuch.</summary>
    public bool Marking
    {
        get => _marking;
        set
        {
            if (_marking == value) return;
            _marking = value;
            CheckChanged();
        }
    }

    /// <summary>Angeheftet: steht oben in der Liste, leicht grau hinterlegt, mit einer kleinen Nadel.</summary>
    public bool Pinned => Row.pinned;
    public Visibility PinVisibility => Ui.Visible(Row.pinned);
    public double PinnedTint => Row.pinned ? 0.045 : 0;

    private bool _checked;
    private bool _hover;

    /// <summary>Wahr, wenn die Mail zu einer Auswahl aus mehreren gehört: Der Kreis vorn ist dann gefüllt.</summary>
    public bool Checked
    {
        get => _checked;
        set
        {
            if (_checked == value) return;
            _checked = value;
            OnChanged();
            CheckChanged();
        }
    }

    /// <summary>Wahr, solange der Mauszeiger über der Zeile steht: Der Kreis zum Markieren wird sichtbar.</summary>
    public bool Hover
    {
        get => _hover;
        set
        {
            if (_hover == value) return;
            _hover = value;
            CheckChanged();
        }
    }

    /// <summary>
    /// Das kleine Handtuch zum Markieren: Es erscheint erst unter dem Mauszeiger oder wenn in der Liste markiert wird,
    /// sonst gehört die Zeile ganz der Mail (wie unter Android). Bei ungelesenen Mails steht dort der blaue Punkt.
    /// </summary>
    public double CheckOpacity => _checked || _hover || _marking ? 1 : 0;
    public double CheckMarkOpacity => _checked ? 1 : 0;
    public double TowelEmptyOpacity => _checked ? 0 : 1;
    /// <summary>Zartes Blau hinter der Zeile, solange der Mauszeiger darüber steht.</summary>
    public double HoverOpacity => _hover ? 1 : 0;
    /// <summary>Archivieren, Zurückstellen, Löschen direkt an der Zeile: nur unter dem Mauszeiger.</summary>
    public Visibility QuickVisibility => _hover ? Visibility.Visible : Visibility.Collapsed;

    private void CheckChanged()
    {
        OnChanged(nameof(CheckOpacity));
        OnChanged(nameof(CheckMarkOpacity));
        OnChanged(nameof(TowelEmptyOpacity));
        OnChanged(nameof(HoverOpacity));
        OnChanged(nameof(QuickVisibility));
        OnChanged(nameof(ExpandOpacity));
        OnChanged(nameof(UnreadDotOpacity));
    }
    public FontWeight StrongWeight => FontWeights.Normal;
    /// <summary>Die erste Zeile (Absender) ungelesener Mails ist fett, auf allen Plattformen gleich.</summary>
    public FontWeight SenderWeight => _unread ? FontWeights.SemiBold : FontWeights.Medium;
    public Visibility FlagVisibility => Ui.Visible(_flagged);

    /// <summary>
    /// Spaltenansicht wie in Outlook (Kai 14.12.2026): mit dem Lesebereich unten steht jede Mail in einer Zeile,
    /// Absender, Betreff und Datum nebeneinander.
    /// </summary>
    public static bool Columns { get; set; }

    /// <summary>Kai 16.12.2026: Trennstriche zwischen den Mails fein (0), mittel (1) oder kräftig (2), UiState „row_lines“.</summary>
    public static int RowLines { get; set; }
    public double LineHeight => RowLines == 2 ? 1.5 : 1;
    public double LineOpacity => RowLines switch { 2 => 0.38, 1 => 0.22, _ => 0.12 };
    public Visibility StackVisibility => Ui.Visible(!Columns);
    public Visibility ColumnsVisibility => Ui.Visible(Columns);

    public event PropertyChangedEventHandler? PropertyChanged;

    // ---------- Ansicht der Liste: Vorschau und Unterhaltungen ----------

    /// <summary>So viele Zeilen Vorschau zeigt die Liste unter dem Betreff (0 = nur der Betreff). Gilt für alle Zeilen.</summary>
    public static int PreviewLineCount { get; set; } = 1;

    /// <summary>
    /// Kompakte Liste (Einstellungen): zwei Zeilen je Mail. Oben Absender und Uhrzeit, darunter
    /// „Betreff · Vorschau“ in einer gekürzten Zeile. Der kleine Pfeil klappt eine Mail auf.
    /// </summary>
    public static bool Compact { get; set; }

    /// <summary>Abstand „Mittel“: wie luftig, aber enger und mit höchstens einer Zeile Vorschau.</summary>
    public static bool Medium { get; set; }

    private bool _expanded;

    /// <summary>In der kompakten Liste aufgeklappt: mehrzeilige Vorschau und Kategorien wie in der normalen Liste.</summary>
    public bool Expanded
    {
        get => _expanded;
        set
        {
            if (_expanded == value) return;
            _expanded = value;
            OnChanged();
            OnChanged(nameof(InlinePreview));
            OnChanged(nameof(ColumnPreview));
            OnChanged(nameof(ExpandGlyph));
            OnChanged(nameof(ExpandTip));
            OnChanged(nameof(ExpandOpacity));
            OnChanged(nameof(CategoriesVisibility));
            RefreshPreview();
        }
    }

    /// <summary>Kompakt und zugeklappt: Die Vorschau steht gleich hinter dem Betreff.</summary>
    /// <summary>In der Spaltenansicht leise hinter dem Betreff.</summary>
    public string ColumnPreview => Preview.Length > 0 ? "  ·  " + Preview : string.Empty;
    public string InlinePreview => Compact && !_expanded && Preview.Length > 0 ? "  ·  " + Preview : string.Empty;
    public Visibility ExpandVisibility => Ui.Visible(Compact);
    public string ExpandGlyph => _expanded ? "\uE70E" : "\uE70D";
    public string ExpandTip => _expanded ? "Zuklappen" : "Aufklappen: mehr Vorschau zeigen";
    public double ExpandOpacity => _hover || _expanded ? 1 : 0;

    public int PreviewLines => Compact ? 4 : Medium ? 1 : Math.Max(1, PreviewLineCount);
    public Visibility PreviewVisibility => Ui.Visible(Compact ? _expanded : PreviewLineCount > 0);

    /// <summary>Nach einer Änderung der Vorschau-Einstellung die Zeile neu zeichnen.</summary>
    public void RefreshPreview()
    {
        OnChanged(nameof(PreviewLines));
        OnChanged(nameof(PreviewVisibility));
    }

    private int _threadCount;
    private bool _threadChild;

    /// <summary>
    /// Platz in einer Unterhaltung: Die neueste Mail zeigt, wie viele dazugehören; die älteren stehen
    /// eingerückt direkt darunter.
    /// </summary>
    public void SetThread(int count, bool child)
    {
        if (_threadCount == count && _threadChild == child) return;
        _threadCount = count;
        _threadChild = child;
        OnChanged(nameof(ThreadCountText));
        OnChanged(nameof(ThreadCountVisibility));
        OnChanged(nameof(ThreadMargin));
        OnChanged(nameof(ThreadLineVisibility));
    }

    public string ThreadCountText => _threadCount.ToString();
    public Visibility ThreadCountVisibility => Ui.Visible(_threadCount > 1 && !_threadChild);
    public Thickness ThreadMargin => new(_threadChild ? 16 : 0, 0, 0, 0);
    public Visibility ThreadLineVisibility => Ui.Visible(_threadChild);

    private void OnChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}

public sealed record CategoryChip(string Name, SolidColorBrush Background, SolidColorBrush Foreground);

/// <summary>Gruppe in der Nachrichtenliste mit Zwischenüberschrift („Heute“, „Braucht dich“ …).</summary>
public sealed class MessageGroup : List<MessageItem>
{
    /// <param name="key">Abschnitt; Wochen kommen als „W:2026-48|Diese Woche“.</param>
    /// <param name="count">So viele Mails gehören zur Woche (auch wenn sie eingeklappt ist).</param>
    public MessageGroup(string key, int count = 0, bool closed = false)
    {
        Key = key;
        if (key.StartsWith("W:") && key.Contains('|'))
        {
            WeekKey = key[2..key.IndexOf('|')];
            Title = key[(key.IndexOf('|') + 1)..];
            Foldable = Title != "Diese Woche";
            Closed = closed && Foldable;
            CountText = Closed ? count.ToString() : string.Empty;
        }
        else
        {
            Title = key.ToUpperInvariant();
        }
    }

    public string Key { get; }
    public string Title { get; }
    /// <summary>Leer, wenn die Gruppe keine Woche ist.</summary>
    public string WeekKey { get; } = string.Empty;
    public bool Foldable { get; }
    public bool Closed { get; }
    public string CountText { get; } = string.Empty;
    public string Chevron => Closed ? "\uE76C" : "\uE70D";
    public Microsoft.UI.Xaml.Visibility ChevronVisibility => Foldable ? Microsoft.UI.Xaml.Visibility.Visible : Microsoft.UI.Xaml.Visibility.Collapsed;
    public string HeaderName => WeekKey.Length > 0 ? "Woche: " + Title : Title;
    public Microsoft.UI.Xaml.Visibility TitleVisibility => Title.Length > 0 ? Microsoft.UI.Xaml.Visibility.Visible : Microsoft.UI.Xaml.Visibility.Collapsed;
}
