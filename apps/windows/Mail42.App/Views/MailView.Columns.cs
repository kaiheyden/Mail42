using System.Globalization;
using System.Runtime.CompilerServices;
using Mail42.Core;
using Mail42.Services;
using Mail42.ViewModels;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;

namespace Mail42.Views;

/// <summary>
/// Spaltenliste wie Outlook (Kai 15.12.2026) bei Lesebereich unten: Spaltenköpfe sortieren per Klick,
/// verschieben per Ziehen, ändern die Breite am Rand; Rechtsklick wählt die Spalten. Die Zeilen bauen sich hier
/// aus der gewählten Reihenfolge, damit Kopf und Zeilen immer gleich stehen.
/// </summary>
public sealed partial class MailView
{
    private const string DragPrefix = "mail42-column:";
    private static readonly CultureInfo German = new("de-DE");
    private readonly List<WeakReference<Grid>> _columnRows = new();
    private readonly ConditionalWeakTable<Grid, RowHook> _rowHooks = new();

    private sealed class RowHook
    {
        public MessageItem? Item;
        public System.ComponentModel.PropertyChangedEventHandler? Handler;
    }

    private double BodySize => Application.Current.Resources.TryGetValue("M42Body", out var v) && v is double d ? d : 14;

    // ---------- Zeilen ----------

    private void ColumnRow_DataContextChanged(FrameworkElement sender, DataContextChangedEventArgs args)
    {
        if (sender is not Grid grid) return;
        if (!_columnRows.Any(w => w.TryGetTarget(out var g) && g == grid))
        {
            _columnRows.RemoveAll(w => !w.TryGetTarget(out _));
            _columnRows.Add(new WeakReference<Grid>(grid));
            grid.SizeChanged += (_, _) => AlignColumnHeader(grid);
        }
        // Ohne Spaltenansicht keine Zellen bauen: das kostet beim Blättern sonst bei jeder Zeile Zeit.
        if (!MessageItem.Columns && grid.Children.Count == 0) return;
        BuildColumnRow(grid, args.NewValue as MessageItem);
    }

    private void BuildColumnRow(Grid grid, MessageItem? item)
    {
        var hook = _rowHooks.GetOrCreateValue(grid);
        if (hook.Item != item)
        {
            if (hook.Item != null && hook.Handler != null) hook.Item.PropertyChanged -= hook.Handler;
            hook.Item = item;
            hook.Handler = null;
            if (item != null)
            {
                // Gelesen, Markierung, KI-Zeile: die Zeile neu zeichnen, wenn sich etwas ändert.
                hook.Handler = (_, e) =>
                {
                    if (e.PropertyName is nameof(MessageItem.SenderWeight) or nameof(MessageItem.FlagVisibility) or nameof(MessageItem.ColumnPreview) or "Unread")
                    {
                        DispatcherQueue.TryEnqueue(() => { if (hook.Item == item) FillColumnRow(grid, item); });
                    }
                };
                item.PropertyChanged += hook.Handler;
            }
        }
        if (item != null) FillColumnRow(grid, item);
    }

    private void FillColumnRow(Grid grid, MessageItem item)
    {
        grid.Children.Clear();
        grid.ColumnDefinitions.Clear();
        if (!MessageItem.Columns) return;
        var colors = ThemeService.For(ActualTheme).colors;
        var size = BodySize;
        var column = 0;
        var hasSubject = false;
        foreach (var id in ListColumns.Visible)
        {
            var flex = id == "betreff";
            hasSubject |= flex;
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = flex ? new GridLength(1, GridUnitType.Star) : new GridLength(ListColumns.Width(id)) });
            FrameworkElement cell = id switch
            {
                "wichtig" => new TextBlock { Text = item.Row.important ? "!" : string.Empty, FontWeight = FontWeights.Bold, FontSize = 12.5, Foreground = Ui.Brush("#D93025"), HorizontalAlignment = HorizontalAlignment.Center },
                "anhang" => new FontIcon { Glyph = "", FontSize = 11, Foreground = Ui.Brush(colors.textSecondary), Opacity = item.Row.hasAttachments ? 1 : 0 },
                "von" => new TextBlock { Text = item.Sender, FontSize = size, FontWeight = item.SenderWeight, Foreground = Ui.Brush(colors.textPrimary), TextTrimming = TextTrimming.CharacterEllipsis },
                "betreff" => SubjectCell(item, colors, size),
                "datum" => new TextBlock
                {
                    Text = DateTimeOffset.FromUnixTimeSeconds(item.Row.timestamp).ToLocalTime().ToString("ddd, dd.MM.yy, HH:mm", German),
                    FontSize = 12.5,
                    FontWeight = item.Unread ? FontWeights.SemiBold : FontWeights.Normal,
                    Foreground = Ui.Brush(item.Unread ? colors.textPrimary : colors.textSecondary),
                    TextTrimming = TextTrimming.CharacterEllipsis,
                },
                "kategorien" => CategoriesCell(item),
                "zeichen" => SignsCell(item, colors),
                _ => new Border(),
            };
            cell.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(cell, column++);
            grid.Children.Add(cell);
        }
        if (!hasSubject) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
    }

    private static TextBlock SubjectCell(MessageItem item, ThemeColors colors, double size)
    {
        var text = new TextBlock { FontSize = size, Foreground = Ui.Brush(colors.textPrimary), TextTrimming = TextTrimming.CharacterEllipsis };
        text.Inlines.Add(new Run { Text = item.Subject, FontWeight = item.SenderWeight });
        if (ListColumns.Shows("vorschau") && item.ColumnPreview.Length > 0)
        {
            text.Inlines.Add(new Run { Text = item.ColumnPreview, FontSize = 12.5, Foreground = Ui.Brush(colors.textTertiary) });
        }
        return text;
    }

    private static StackPanel CategoriesCell(MessageItem item)
    {
        var panel = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        foreach (var chip in item.Categories)
        {
            panel.Children.Add(new Border
            {
                Padding = new Thickness(6, 1, 6, 2),
                CornerRadius = new CornerRadius(8),
                Background = chip.Background,
                Child = new TextBlock { Text = chip.Name, FontSize = 10.5, Foreground = chip.Foreground },
            });
        }
        return panel;
    }

    private static StackPanel SignsCell(MessageItem item, ThemeColors colors)
    {
        var panel = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5, HorizontalAlignment = HorizontalAlignment.Right };
        if (item.Row.answered) panel.Children.Add(new FontIcon { Glyph = "", FontSize = 11, Foreground = Ui.Brush(colors.textSecondary) });
        if (item.Pinned) panel.Children.Add(new FontIcon { Glyph = "", FontSize = 11, Foreground = Ui.Brush("#58B4FF") });
        if (item.FlagVisibility == Visibility.Visible) panel.Children.Add(new FontIcon { Glyph = "", FontSize = 11, Foreground = Ui.Brush(colors.flag) });
        return panel;
    }

    /// <summary>Spalten haben sich geändert: Kopf und alle sichtbaren Zeilen neu bauen.</summary>
    private void RebuildColumns()
    {
        BuildColumnHeader();
        foreach (var weak in _columnRows.ToList())
        {
            if (!weak.TryGetTarget(out var grid)) continue;
            if (_rowHooks.TryGetValue(grid, out var hook) && hook.Item != null) FillColumnRow(grid, hook.Item);
            else if (MessageItem.Columns && grid.DataContext is MessageItem item) BuildColumnRow(grid, item);
        }
    }

    /// <summary>Nur die Breiten (beim Ziehen am Rand): ohne alles neu zu bauen.</summary>
    private void ApplyColumnWidths()
    {
        // Im Kopf liegt zwischen den Spalten je eine eigene 12er-Spalte für den Teiler (in den Zeilen ColumnSpacing 12).
        void Apply(Grid grid, int step)
        {
            var i = 0;
            foreach (var id in ListColumns.Visible)
            {
                if (i >= grid.ColumnDefinitions.Count) break;
                if (id != "betreff") grid.ColumnDefinitions[i].Width = new GridLength(ListColumns.Width(id));
                i += step;
            }
        }
        Apply(ColumnHeaderGrid, 2);
        foreach (var weak in _columnRows) if (weak.TryGetTarget(out var grid) && grid.ColumnDefinitions.Count > 0) Apply(grid, 1);
    }

    /// <summary>Kopf genau über die Spalten der Zeilen legen (Ränder der Liste und der Zeile).</summary>
    private void AlignColumnHeader(Grid row)
    {
        if (!MessageItem.Columns || row.ActualWidth <= 0 || ColumnHeader.ActualWidth <= 0) return;
        try
        {
            var at = row.TransformToVisual(ColumnHeader).TransformPoint(new Windows.Foundation.Point(0, 0));
            var left = Math.Max(0, at.X);
            var right = Math.Max(0, ColumnHeader.ActualWidth - (at.X + row.ActualWidth));
            var margin = ColumnHeaderGrid.Margin;
            if (Math.Abs(margin.Left - left) > 0.5 || Math.Abs(margin.Right - right) > 0.5) ColumnHeaderGrid.Margin = new Thickness(left, 0, right, 0);
        }
        catch
        {
            // Zeile gerade nicht im Baum: beim nächsten Mal.
        }
    }

    // ---------- Kopf ----------

    private string? _resizing;
    private double _resizeStartX;
    private double _resizeStartWidth;

    private string? SortKeyOf(string id) => id switch
    {
        "von" => "sender",
        "betreff" => "subject",
        "datum" => "newest",
        _ => null,
    };

    private void BuildColumnHeader()
    {
        var grid = ColumnHeaderGrid;
        grid.Children.Clear();
        grid.ColumnDefinitions.Clear();
        if (!MessageItem.Columns) return;
        var colors = ThemeService.For(ActualTheme).colors;
        var column = 0;
        var hasSubject = false;
        var visible = ListColumns.Visible.ToList();
        foreach (var id in visible)
        {
            var flex = id == "betreff";
            hasSubject |= flex;
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = flex ? new GridLength(1, GridUnitType.Star) : new GridLength(ListColumns.Width(id)) });
            var sortKey = SortKeyOf(id);
            var active = sortKey != null && (sortKey == _sort || (sortKey == "newest" && _sort == "oldest"));
            var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
            UIElement title = id switch
            {
                "wichtig" => new TextBlock { Text = "!", FontWeight = FontWeights.Bold, FontSize = 11.5, Foreground = Ui.Brush("#D93025") },
                "anhang" => new FontIcon { Glyph = "", FontSize = 10, Foreground = Ui.Brush(colors.textTertiary) },
                "zeichen" => new FontIcon { Glyph = "", FontSize = 10, Foreground = Ui.Brush(colors.textTertiary) },
                _ => new TextBlock
                {
                    Text = ListColumns.Title(id),
                    FontSize = 11.5,
                    FontWeight = active ? FontWeights.SemiBold : FontWeights.Normal,
                    Foreground = Ui.Brush(active ? colors.textPrimary : colors.textTertiary),
                    TextTrimming = TextTrimming.CharacterEllipsis,
                },
            };
            AutomationProperties.SetAutomationId(title, "ColumnHead_" + id);
            AutomationProperties.SetName(title, ListColumns.Title(id));
            line.Children.Add(title);
            if (active)
            {
                line.Children.Add(new FontIcon { Glyph = _sort == "oldest" ? "" : "", FontSize = 8, Foreground = Ui.Brush(colors.textTertiary), VerticalAlignment = VerticalAlignment.Center });
            }
            var cell = new Border
            {
                Child = line,
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                CornerRadius = new CornerRadius(4),
                Padding = new Thickness(2, 0, 2, 0),
                CanDrag = true,
                AllowDrop = true,
                HorizontalAlignment = id == "zeichen" ? HorizontalAlignment.Right : HorizontalAlignment.Stretch,
            };
            ToolTipService.SetToolTip(cell, sortKey == null ? "Ziehen verschiebt die Spalte" : "Klick sortiert, Ziehen verschiebt, Rand ändert die Breite");
            var key = id;
            cell.Tapped += (_, _) => SortByColumn(key);
            cell.DragStarting += (_, e) =>
            {
                e.Data.SetText(DragPrefix + key);
                e.Data.RequestedOperation = Windows.ApplicationModel.DataTransfer.DataPackageOperation.Move;
            };
            cell.DragOver += (_, e) =>
            {
                e.AcceptedOperation = Windows.ApplicationModel.DataTransfer.DataPackageOperation.Move;
                cell.Background = Ui.Brush("#58B4FF", 46);
            };
            cell.DragLeave += (_, _) => cell.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
            cell.Drop += async (_, e) =>
            {
                cell.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
                if (!e.DataView.Contains(Windows.ApplicationModel.DataTransfer.StandardDataFormats.Text)) return;
                var text = await e.DataView.GetTextAsync();
                if (!text.StartsWith(DragPrefix)) return;
                ListColumns.Move(text[DragPrefix.Length..], key);
                RebuildColumns();
            };
            Grid.SetColumn(cell, column);
            grid.Children.Add(cell);
            // Kai 15.12.2026: zwischen ALLEN Spalten ein Teilerstrich zum Ziehen (eigene 12er-Spalte). Neben „Betreff“
            // (nimmt den Rest) ändert er die Breite der rechten Spalte.
            var index = column / 2;
            if (index < visible.Count - 1)
            {
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(12) });
                grid.Children.Add(ResizeGrip(id == "betreff" ? visible[index + 1] : id, id == "betreff" ? -1 : 1, column + 1, colors));
            }
            column += 2;
        }
        if (!hasSubject) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
    }

    /// <summary>Teiler am rechten Rand einer Spalte: blau beim Darüberfahren, ziehen ändert die Breite wie bei Outlook.</summary>
    private SplitterBar ResizeGrip(string id, int sign, int column, ThemeColors colors)
    {
        var grip = new SplitterBar
        {
            Width = 12,
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
        };
        var calm = Ui.Brush(colors.textTertiary, 115);
        var line = new Border { Width = 1, Height = 14, Background = calm, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        grip.Children.Add(line);
        void Light(bool on)
        {
            line.Width = on ? 2 : 1;
            line.Background = on ? Ui.Brush("#58B4FF") : calm;
        }
        Canvas.SetZIndex(grip, 1);
        AutomationProperties.SetAutomationId(grip, "ColumnGrip_" + id);
        ToolTipService.SetToolTip(grip, "Ziehen ändert die Breite");
        grip.PointerEntered += (_, _) => Light(true);
        grip.PointerExited += (_, _) => { if (_resizing != id) Light(false); };
        grip.PointerPressed += (_, e) =>
        {
            _resizing = id;
            _resizeStartX = e.GetCurrentPoint(ColumnHeader).Position.X;
            _resizeStartWidth = ListColumns.Width(id);
            grip.CapturePointer(e.Pointer);
            Light(true);
            e.Handled = true;
        };
        grip.PointerMoved += (_, e) =>
        {
            if (_resizing != id) return;
            ListColumns.SetWidth(id, _resizeStartWidth + sign * (e.GetCurrentPoint(ColumnHeader).Position.X - _resizeStartX), save: false);
            ApplyColumnWidths();
            e.Handled = true;
        };
        void End(PointerRoutedEventArgs e)
        {
            if (_resizing != id) return;
            _resizing = null;
            ListColumns.SetWidth(id, ListColumns.Width(id), save: true);
            grip.ReleasePointerCaptures();
            Light(false);
            e.Handled = true;
        }
        grip.PointerReleased += (_, e) => End(e);
        grip.PointerCaptureLost += (_, _) => { _resizing = null; Light(false); };
        Grid.SetColumn(grip, column);
        return grip;
    }

    /// <summary>Klick auf einen Spaltenkopf: Von und Betreff sortieren alphabetisch, Datum wechselt neu/alt.</summary>
    private void SortByColumn(string id)
    {
        var key = SortKeyOf(id);
        if (key == null) return;
        var sort = key == "newest" ? (_sort == "newest" ? "oldest" : "newest") : (_sort == key ? "newest" : key);
        SetSort(sort);
    }

    private void SetSort(string sort)
    {
        if (sort == _sort) return;
        _sort = sort;
        (_sort switch { "oldest" => SortOldest, "sender" => SortSender, "subject" => SortSubject, _ => SortNewest }).IsChecked = true;
        _ = AppCore.Run(en => en.SetUiState("sort", sort));
        ShowItems(Selected.Select(i => i.Id).ToHashSet());
        BuildColumnHeader();
    }

    /// <summary>Rechtsklick auf die Spaltenköpfe: Spalten wählen oder zurücksetzen.</summary>
    private MenuFlyout ColumnMenu()
    {
        var menu = new MenuFlyout();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            foreach (var (id, title) in ListColumns.Choices)
            {
                var item = new ToggleMenuFlyoutItem { Text = title, IsChecked = ListColumns.Shows(id) };
                AutomationProperties.SetAutomationId(item, "ColumnChoice_" + id);
                var key = id;
                item.Click += (_, _) =>
                {
                    ListColumns.Toggle(key);
                    RebuildColumns();
                };
                menu.Items.Add(item);
            }
            menu.Items.Add(new MenuFlyoutSeparator());
            var reset = new MenuFlyoutItem { Text = "Spalten zurücksetzen" };
            AutomationProperties.SetAutomationId(reset, "ColumnsReset");
            reset.Click += (_, _) =>
            {
                ListColumns.Reset();
                RebuildColumns();
            };
            menu.Items.Add(reset);
        };
        return menu;
    }

    private void ColumnsButton_Click(object sender, RoutedEventArgs e)
    {
        ColumnHeader.ContextFlyout ??= ColumnMenu();
        ColumnHeader.ContextFlyout.ShowAt(ColumnsButton, new Microsoft.UI.Xaml.Controls.Primitives.FlyoutShowOptions { Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedLeft });
    }

    /// <summary>Spaltenansicht an oder aus (mit dem Lesebereich unten).</summary>
    private void ShowColumnHeader(bool on)
    {
        ColumnHeader.Visibility = Ui.Visible(on);
        List.Margin = new Thickness(0, on ? 26 : 0, 0, 0);
        ColumnHeader.ContextFlyout ??= ColumnMenu();
        if (on) RebuildColumns();
        else BuildColumnHeader();
    }
}
