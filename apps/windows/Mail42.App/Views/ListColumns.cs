using Mail42.Services;

namespace Mail42.Views;

/// <summary>
/// Spalten der Mailliste bei Lesebereich unten (Kai 15.12.2026: „die selben Möglichkeiten wie bei Outlook“):
/// welche Spalten, in welcher Reihenfolge, wie breit. Gemerkt in UiState list_columns und list_column_widths (wie am Mac).
/// </summary>
public static class ListColumns
{
    public static readonly (string Id, string Title)[] Choices =
    {
        ("wichtig", "Wichtigkeit (!)"), ("anhang", "Anhang"), ("von", "Von"), ("betreff", "Betreff"),
        ("vorschau", "Vorschau hinter dem Betreff"), ("datum", "Empfangsdatum"), ("kategorien", "Kategorien"),
        ("zeichen", "Markiert, angeheftet, beantwortet"),
    };

    private static readonly string[] Default = { "wichtig", "anhang", "von", "betreff", "datum", "kategorien", "zeichen" };

    private static readonly Dictionary<string, double> DefaultWidths = new()
    {
        ["wichtig"] = 10, ["anhang"] = 14, ["von"] = 210, ["datum"] = 132, ["kategorien"] = 130, ["zeichen"] = 52,
    };

    /// <summary>Spalten, deren Breite sich am Rand ziehen lässt (Betreff nimmt immer den Rest).</summary>
    public static readonly HashSet<string> Resizable = new() { "von", "datum", "kategorien" };

    /// <summary>Sichtbare Spalten in ihrer Reihenfolge („vorschau“ ist nur ein Schalter für den Betreff).</summary>
    public static List<string> Order { get; private set; } = Load();

    private static readonly Dictionary<string, double> Widths = LoadWidths();

    public static IEnumerable<string> Visible => Order.Where(id => id != "vorschau");

    public static bool Shows(string id) => Order.Contains(id);

    public static string Title(string id) => id == "datum" ? "Empfangsdatum" : Choices.FirstOrDefault(c => c.Id == id).Title ?? id;

    public static double Width(string id) => Widths.TryGetValue(id, out var w) ? w : DefaultWidths.TryGetValue(id, out var d) ? d : 100;

    private static List<string> Load()
    {
        try
        {
            var saved = AppCore.Engine.UiState("list_columns");
            if (saved.Length == 0) return Default.ToList();
            var known = Choices.Select(c => c.Id).ToHashSet();
            return saved.Split(',', StringSplitOptions.RemoveEmptyEntries).Where(known.Contains).Distinct().ToList();
        }
        catch
        {
            return Default.ToList();
        }
    }

    private static Dictionary<string, double> LoadWidths()
    {
        var result = new Dictionary<string, double>();
        try
        {
            foreach (var pair in AppCore.Engine.UiState("list_column_widths").Split(',', StringSplitOptions.RemoveEmptyEntries))
            {
                var kv = pair.Split(':');
                if (kv.Length == 2 && double.TryParse(kv[1], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var w))
                {
                    result[kv[0]] = w;
                }
            }
        }
        catch
        {
            // Ohne gemerkte Breiten gelten die üblichen.
        }
        return result;
    }

    /// <summary>Spalte ein- oder ausblenden; eine neue kommt an ihren gewohnten Platz.</summary>
    public static void Toggle(string id)
    {
        if (!Order.Remove(id))
        {
            var order = Choices.Select(c => c.Id).ToList();
            var pos = order.IndexOf(id);
            var at = Order.FindIndex(o => order.IndexOf(o) > pos);
            Order.Insert(at < 0 ? Order.Count : at, id);
        }
        Save();
    }

    /// <summary>Spalte per Ziehen verschieben: <paramref name="id"/> vor <paramref name="target"/> setzen.</summary>
    public static void Move(string id, string target)
    {
        if (id == target || !Order.Remove(id)) return;
        var to = Order.IndexOf(target);
        Order.Insert(to < 0 ? Order.Count : to, id);
        Save();
    }

    public static void SetWidth(string id, double width, bool save)
    {
        Widths[id] = Math.Clamp(width, 60, 600);
        if (!save) return;
        var value = string.Join(",", Widths.OrderBy(w => w.Key).Select(w => $"{w.Key}:{(int)w.Value}"));
        Quiet("list_column_widths", value);
    }

    public static void Reset()
    {
        Order = Default.ToList();
        Widths.Clear();
        Save();
        Quiet("list_column_widths", string.Empty);
    }

    private static void Save()
    {
        var value = string.Join(",", Order);
        Quiet("list_columns", value.Length == 0 ? "-" : value);
    }

    private static void Quiet(string key, string value)
    {
        try
        {
            AppCore.Engine.SetUiState(key, value);
        }
        catch (Exception ex)
        {
            Log.Write("Spalten: " + ex.Message);
        }
    }
}
