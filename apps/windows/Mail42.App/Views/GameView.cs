using System.Diagnostics;
using System.Runtime.InteropServices;
using Mail42.Core;
using Mail42.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using VirtualKey = Windows.System.VirtualKey;

namespace Mail42.Views;

/// <summary>
/// „Keine Panik“: das versteckte Mini-Spiel hinter der 42 in der Titelleiste.
/// Ein Postschiff verteidigt den Posteingang gegen galaktische Bürokraten. Texte, Figuren, Punkte
/// und Töne kommen aus dem Kern (core/src/game.rs), damit der Mac dasselbe Spiel zeigt.
/// Liegt wie das Intro über dem Fenster; die App darunter läuft unberührt weiter.
/// </summary>
public sealed class GameView : UserControl
{
    private enum Mode
    {
        Ready,
        Playing,
        Over,
    }

    private class Sprite
    {
        public FrameworkElement El = null!;
        public double X, Y, W, H;
    }

    private sealed class Foe : Sprite
    {
        public GameEnemy Kind = null!;
        public int Col, Row;
        public bool Alive = true;
        /// <summary>0 = in der Formation, 1 = Sturzflug, 2 = fliegt zurück an seinen Platz.</summary>
        public int State;
        public double T;
        /// <summary>Der Endgegner: groß, zäh und mit Lebensbalken.</summary>
        public bool Boss;
        public int Hp = 1, MaxHp = 1;
    }

    private sealed class Shot : Sprite
    {
        public double Vx;
    }

    private sealed class Drop : Sprite
    {
        public double Vy, Vx, Wiggle, BaseX, T;
        /// <summary>Gesetzt, wenn es ein Extra zum Einsammeln ist.</summary>
        public GamePowerUp? Power;
    }

    /// <summary>Der Bonus-Gast: hüpft in Bögen von einer Seite zur anderen und braucht drei Treffer.</summary>
    private sealed class Hopper : Sprite
    {
        public double Vx, Vy;
        public int Hp = 3;
    }

    private sealed class Floater : Sprite
    {
        public double Life;
    }

    private sealed class Star
    {
        public Ellipse El = null!;
        public double Y, Speed;
    }

    private const double PlayerY = 548;
    private const string Grotesk = "ms-appx:///Assets/Fonts/SpaceGrotesk.ttf#Space Grotesk";

    private readonly GameSpec _spec;
    private readonly bool _demo;
    private readonly double _width, _height;
    private readonly Random _random = new();
    private readonly Stopwatch _clock = new();
    private readonly HashSet<VirtualKey> _keys = new();

    private readonly Brush _text = Ui.Brush("#F2F5FF");
    private readonly Brush _dim = Ui.Brush("#8E9BC4");
    private readonly Brush _accent = Ui.Brush("#8FB4FF");
    private readonly Brush _dark = Ui.Brush("#141A2C");
    private readonly Brush _towel = Ui.Brush("#5FA8E8");

    private readonly Canvas _field = new();
    private readonly TextBlock _scoreText, _bestText, _message, _heading, _body, _prompt;
    private readonly StackPanel _livesPanel = new() { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
    private readonly StackPanel _panel = new() { Spacing = 14 };
    private readonly StackPanel _legend = new() { Orientation = Orientation.Horizontal, Spacing = 28, HorizontalAlignment = HorizontalAlignment.Center };
    private readonly StackPanel _overButtons = new() { Orientation = Orientation.Horizontal, Spacing = 12, HorizontalAlignment = HorizontalAlignment.Center };
    private readonly Button _soundButton;

    private readonly List<Star> _stars = new();
    private readonly List<Foe> _foes = new();
    private readonly List<Shot> _shots = new();
    private readonly List<Drop> _drops = new();
    private readonly List<Drop> _towels = new();
    private readonly List<Drop> _powers = new();
    /// <summary>Eingesammelte Extras und wie lange sie noch halten (Sekunden).</summary>
    private readonly Dictionary<string, double> _active = new();
    /// <summary>Bestenliste auf diesem Gerät: Punkte und erreichtes Level, höchstens acht Plätze.</summary>
    private List<(int Points, int Level)> _scores = new();
    private readonly Grid _scoreList = new() { HorizontalAlignment = HorizontalAlignment.Center, ColumnSpacing = 36 };
    private readonly TextBlock _comboText, _activeText;
    private readonly Border _bossBar;
    private readonly Rectangle _bossFill;
    private readonly Ellipse _shield;
    private Hopper? _hopper;
    private int _combo, _lastRank = -1;
    private double _lastKill = -9, _hopperTimer, _cannonTimer, _bossTimer, _bossSpawn, _bossMove;
    private string _activeShown = "";
    private readonly List<Floater> _floaters = new();
    private readonly Sprite _ship = new();

    private Mode _mode = Mode.Ready;
    private bool _closing, _answered, _fireQueued, _subscribed;
    private int _score, _best, _lives, _wave, _shotsFired;
    private double _hookAt;
    private double _time, _last, _px, _cooldown, _invulnerable, _messageLeft, _overSince;
    private double _fx, _fy, _fdir = 1, _diveTimer, _fireTimer, _towelTimer, _waveDelay;

    /// <summary>Das Spiel wurde beendet.</summary>
    public event Action? Closed;

    /// <param name="demo">Spielt von selbst (nur für Bildschirmfotos).</param>
    public GameView(GameSpec spec, bool demo = false)
    {
        _spec = spec;
        _demo = demo;
        _width = spec.fieldWidth;
        _height = spec.fieldHeight;
        _px = _width / 2;
        IsTabStop = true;
        UseSystemFocusVisuals = false;

        int.TryParse(AppCore.Engine.UiState("game_highscore"), out _best);
        _scores = ParseScores(AppCore.Engine.UiState("game_scores"));
        if (_scores.Count > 0) _best = Math.Max(_best, _scores[0].Points);
        GameAudio.Enabled = AppCore.Engine.UiState("game_sound") != "0";
        GameAudio.Prepare(spec.sounds);

        // ---- Spielfeld ----
        _field.Width = _width;
        _field.Height = _height;
        _field.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent); // fängt Mausklicks
        _field.Clip = new RectangleGeometry { Rect = new Rect(0, 0, _width, _height) };
        AddStars();

        _scoreText = Label("", 13, _text, bold: true);
        _bestText = Label("", 13, _dim, bold: true);
        var livesLabel = Label(spec.livesLabel, 13, _dim, bold: true);
        livesLabel.Margin = new Thickness(0, 0, 8, 0);
        var lives = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        lives.Children.Add(livesLabel);
        lives.Children.Add(_livesPanel);
        _bestText.HorizontalAlignment = HorizontalAlignment.Center;
        var hud = new Grid { Width = _width - 40, Height = 24 };
        hud.Children.Add(_scoreText);
        hud.Children.Add(_bestText);
        hud.Children.Add(lives);
        Canvas.SetLeft(hud, 20);
        Canvas.SetTop(hud, 12);
        Canvas.SetZIndex(hud, 40);
        _field.Children.Add(hud);

        _message = Label("", 15, _text);
        _message.Width = _width;
        _message.TextAlignment = TextAlignment.Center;
        _message.Opacity = 0;
        _message.IsHitTestVisible = false;
        Canvas.SetTop(_message, 46);
        Canvas.SetZIndex(_message, 40);
        _field.Children.Add(_message);

        _comboText = Label("", 18, Ui.Brush("#FFE066"), bold: true);
        _comboText.IsHitTestVisible = false;
        Canvas.SetLeft(_comboText, _width - 62);
        Canvas.SetTop(_comboText, 40);
        Canvas.SetZIndex(_comboText, 40);
        _field.Children.Add(_comboText);

        _activeText = Label("", 12, _dim, bold: true);
        _activeText.IsHitTestVisible = false;
        Canvas.SetLeft(_activeText, 20);
        Canvas.SetTop(_activeText, _height - 22);
        Canvas.SetZIndex(_activeText, 40);
        _field.Children.Add(_activeText);

        _bossFill = new Rectangle { Width = 300, Height = 5, RadiusX = 2.5, RadiusY = 2.5, Fill = Ui.Brush("#FF6B6B"), HorizontalAlignment = HorizontalAlignment.Left };
        _bossBar = new Border
        {
            Width = 300,
            Height = 5,
            CornerRadius = new CornerRadius(2.5),
            Background = Ui.Brush("#FFFFFF", 40),
            Child = _bossFill,
            Visibility = Visibility.Collapsed,
            IsHitTestVisible = false,
        };
        Canvas.SetLeft(_bossBar, (_width - 300) / 2);
        Canvas.SetTop(_bossBar, 74);
        Canvas.SetZIndex(_bossBar, 40);
        _field.Children.Add(_bossBar);

        _shield = new Ellipse
        {
            Width = 76,
            Height = 60,
            Stroke = Ui.Brush("#4DE0C3"),
            StrokeThickness = 2,
            Fill = Ui.Brush("#4DE0C3", 26),
            Visibility = Visibility.Collapsed,
            IsHitTestVisible = false,
        };
        Canvas.SetZIndex(_shield, 19);
        _field.Children.Add(_shield);

        // ---- Tafel für Anfang und Ende ----
        _heading = Label("", 44, _text, bold: true);
        _heading.CharacterSpacing = 80;
        _heading.HorizontalAlignment = HorizontalAlignment.Center;
        _body = Label("", 16, Ui.Brush("#C9D3F2"));
        _body.TextWrapping = TextWrapping.Wrap;
        _body.TextAlignment = TextAlignment.Center;
        _body.HorizontalAlignment = HorizontalAlignment.Center;
        _body.MaxWidth = 520;
        _prompt = Label("", 16, _accent, bold: true);
        _prompt.HorizontalAlignment = HorizontalAlignment.Center;
        _prompt.Margin = new Thickness(0, 10, 0, 0);
        foreach (var enemy in spec.enemies)
        {
            var one = new StackPanel { Spacing = 6 };
            var figure = EnemyFigure(enemy);
            figure.HorizontalAlignment = HorizontalAlignment.Center;
            one.Children.Add(figure);
            var name = Label($"{enemy.name}  ·  {enemy.points}", 12, _dim);
            name.HorizontalAlignment = HorizontalAlignment.Center;
            one.Children.Add(name);
            _legend.Children.Add(one);
        }
        _legend.Margin = new Thickness(0, 14, 0, 0);
        _overButtons.Children.Add(Pill(spec.againLabel, "GameAgain", (_, _) => StartGame(), filled: true));
        _overButtons.Children.Add(Pill(spec.closeLabel, "GameBack", (_, _) => Close(), filled: false));
        _overButtons.Margin = new Thickness(0, 10, 0, 0);
        _panel.Width = 640;
        _panel.Padding = new Thickness(24, 22, 24, 24);
        _panel.CornerRadius = new CornerRadius(14);
        _panel.Background = Ui.Brush("#070A14", 225);
        _panel.PointerPressed += (_, _) => FieldPressed();
        _panel.Children.Add(_heading);
        _panel.Children.Add(_body);
        _scoreList.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _scoreList.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _scoreList.Visibility = Visibility.Collapsed;
        _panel.Children.Add(_scoreList);
        _panel.Children.Add(_legend);
        _panel.Children.Add(_prompt);
        _panel.Children.Add(_overButtons);
        Canvas.SetLeft(_panel, (_width - 640) / 2);
        Canvas.SetTop(_panel, 130);
        Canvas.SetZIndex(_panel, 50);
        _field.Children.Add(_panel);

        // ---- Postschiff ----
        _ship.El = ShipFigure();
        _ship.W = 48;
        _ship.H = 34;
        _ship.X = _px;
        _ship.Y = PlayerY;
        Canvas.SetZIndex(_ship.El, 20);
        _field.Children.Add(_ship.El);
        Place(_ship);

        // ---- Rahmen, Hinweis und Knöpfe ----
        var frame = new Border
        {
            BorderBrush = Ui.Brush("#8FB4FF", 60),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(12),
            Background = Ui.Brush("#070A14"),
            Child = _field,
        };
        var box = new Viewbox { Stretch = Stretch.Uniform, Margin = new Thickness(20, 16, 20, 10), Child = frame };

        var hint = Label(spec.hint, 12, _dim);
        hint.HorizontalAlignment = HorizontalAlignment.Center;
        hint.VerticalAlignment = VerticalAlignment.Center;
        _soundButton = Pill("", "GameSound", (_, _) => ToggleSound(), filled: false);
        var close = Pill(spec.closeLabel, "GameClose", (_, _) => Close(), filled: false);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right };
        buttons.Children.Add(_soundButton);
        buttons.Children.Add(close);
        var footer = new Grid { Margin = new Thickness(24, 0, 24, 16) };
        footer.Children.Add(hint);
        footer.Children.Add(buttons);
        Grid.SetRow(footer, 1);

        var root = new Grid { Background = Ui.Brush("#04060D"), RequestedTheme = ElementTheme.Dark };
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.Children.Add(box);
        root.Children.Add(footer);
        Content = root;

        _lives = (int)spec.lives;
        UpdateHud();
        UpdateSoundButton();
        ShowReady();

        Loaded += (_, _) =>
        {
            Focus(FocusState.Programmatic);
            _clock.Start();
            if (!_subscribed)
            {
                CompositionTarget.Rendering += OnFrame;
                _subscribed = true;
            }
            if (_demo) StartGame();
        };
        Unloaded += (_, _) => StopLoop();
        LostFocus += (_, _) =>
        {
            _keys.Clear();
            if (!_closing) DispatcherQueue.TryEnqueue(() => { if (!_closing) Focus(FocusState.Programmatic); });
        };
        KeyDown += OnKeyDown;
        KeyUp += (_, e) =>
        {
            _keys.Remove(e.Key);
            e.Handled = true;
        };
        PointerPressed += (_, _) => Focus(FocusState.Programmatic);
        _field.PointerMoved += (_, e) =>
        {
            if (_mode == Mode.Playing && !_demo) _px = Math.Clamp(e.GetCurrentPoint(_field).Position.X, 30, _width - 30);
        };
        _field.PointerPressed += (_, _) => FieldPressed();
    }

    private void FieldPressed()
    {
        if (_mode == Mode.Playing) _fireQueued = true;
        else if (_mode == Mode.Ready) StartGame();
    }

    // ---------------------------------------------------------------- Bedienung

    private void OnKeyDown(object sender, KeyRoutedEventArgs e)
    {
        e.Handled = true;
        var first = _keys.Add(e.Key);
        switch (e.Key)
        {
            case VirtualKey.Escape:
                Close();
                break;
            case VirtualKey.M:
                if (first) ToggleSound();
                break;
            case VirtualKey.Enter:
            case VirtualKey.Space:
                if (_mode == Mode.Ready) StartGame();
                else if (_mode == Mode.Playing && first && e.Key == VirtualKey.Space) _fireQueued = true; // auch ein kurzes Antippen feuert
                else if (_mode == Mode.Over && first && (e.Key == VirtualKey.Enter || _time - _overSince > 1.2)) StartGame();
                break;
        }
    }

    private void ToggleSound()
    {
        GameAudio.Enabled = !GameAudio.Enabled;
        if (!GameAudio.Enabled) GameAudio.Stop();
        else GameAudio.Play("towel");
        UpdateSoundButton();
        var value = GameAudio.Enabled ? "1" : "0";
        _ = AppCore.Run(en => en.SetUiState("game_sound", value));
    }

    private void UpdateSoundButton()
    {
        ((TextBlock)_soundButton.Content).Text = GameAudio.Enabled ? "Ton an (M)" : "Ton aus (M)";
    }

    private void Close()
    {
        if (_closing) return;
        _closing = true;
        StopLoop();
        GameAudio.Stop();
        SaveBest();
        WriteTestState();
        Closed?.Invoke();
    }

    /// <summary>Für die Klicktests: Stand des Spiels in eine Datei schreiben (nur mit --test-hooks).</summary>
    private void WriteTestState()
    {
        if (!LaunchOptions.Current.TestHooks) return;
        try
        {
            var alive = _foes.Count(f => f.Alive);
            File.WriteAllText(System.IO.Path.Combine(AppCore.DataDir, "game-state.txt"), $"{(_closing ? "Closed" : _mode.ToString())};{_score};{_lives};{alive};{_shotsFired};{_wave}");
        }
        catch
        {
            // nur eine Testhilfe
        }
    }

    private void StopLoop()
    {
        if (!_subscribed) return;
        CompositionTarget.Rendering -= OnFrame;
        _subscribed = false;
    }

    private void SaveBest()
    {
        var value = _best.ToString();
        var list = string.Join(",", _scores.Select(s => $"{s.Points}:{s.Level}"));
        _ = AppCore.Run(en =>
        {
            en.SetUiState("game_highscore", value);
            en.SetUiState("game_scores", list);
        });
    }

    /// <summary>Gleiches Format wie am Handy: „Punkte:Level“, durch Kommas getrennt.</summary>
    private static List<(int Points, int Level)> ParseScores(string stored)
    {
        var list = new List<(int Points, int Level)>();
        foreach (var entry in (stored ?? "").Split(',', StringSplitOptions.RemoveEmptyEntries))
        {
            var parts = entry.Split(':');
            if (!int.TryParse(parts[0], out var points)) continue;
            var level = 1;
            if (parts.Length > 1) int.TryParse(parts[1], out level);
            list.Add((points, Math.Max(1, level)));
        }
        return list.OrderByDescending(s => s.Points).Take(8).ToList();
    }

    private bool Has(string kind) => _active.ContainsKey(kind);

    private string LevelName => _spec.levelNames.Count > 0 ? _spec.levelNames[(_wave - 1) % _spec.levelNames.Count] : "";

    private bool BossLevel => _spec.bossEvery > 0 && _wave % (int)_spec.bossEvery == 0;

    // ---------------------------------------------------------------- Ablauf

    private void ShowReady()
    {
        _mode = Mode.Ready;
        _heading.Text = _spec.title;
        _body.Text = _spec.subtitle;
        _prompt.Text = _spec.startMessage;
        _legend.Visibility = Visibility.Visible;
        _prompt.Visibility = Visibility.Visible;
        _scoreList.Visibility = Visibility.Collapsed;
        _overButtons.Visibility = Visibility.Collapsed;
        _panel.Visibility = Visibility.Visible;
    }

    private void StartGame()
    {
        ClearAll();
        _mode = Mode.Playing;
        _score = 0;
        _lives = (int)_spec.lives;
        _wave = 1;
        _answered = false;
        _fireQueued = false;
        _cooldown = 0.3;
        _invulnerable = 1.2;
        _messageLeft = 0;
        _message.Opacity = 0;
        _towelTimer = _spec.towelSeconds;
        _waveDelay = 0;
        _combo = 0;
        _lastKill = -9;
        _lastRank = -1;
        _hopperTimer = _spec.bonusSeconds * 0.6;
        _cannonTimer = _spec.cannonsSeconds * 0.5;
        if (_demo)
        {
            // Für das Bildschirmfoto: gleich mit Kanonen, Schutz und dem Bonus-Gast.
            _active["cannons"] = 30;
            _active["shield"] = 30;
            _hopperTimer = 1.5;
        }
        _px = _width / 2;
        _panel.Visibility = Visibility.Collapsed;
        _ship.El.Visibility = Visibility.Visible;
        BuildFormation();
        UpdateHud();
        if (LevelName.Length > 0) ShowMessage($"LEVEL 1  ·  {LevelName}", 2.6);
    }

    private void GameOver()
    {
        _mode = Mode.Over;
        _overSince = _time;
        ClearAll(); // die Tafel steht dann frei vor den Sternen
        _keys.Clear();
        _ship.El.Visibility = Visibility.Collapsed;
        var entry = (Points: _score, Level: _wave);
        if (_score > 0)
        {
            _scores.Add(entry);
            _scores = _scores.OrderByDescending(s => s.Points).Take(8).ToList();
            _lastRank = _scores.LastIndexOf(entry);
        }
        SaveBest();
        GameAudio.Play("over");
        _heading.Text = _spec.overTitle;
        var line = _spec.overLines.Count > 0 ? _spec.overLines[_random.Next(_spec.overLines.Count)] : "";
        var record = _lastRank == 0 ? _spec.newRecordMessage + "\n" : "";
        _body.Text = $"{record}{line}\n\n{_spec.scoreLabel}  {_score}   ·   LEVEL  {_wave}";
        ShowScores();
        _legend.Visibility = Visibility.Collapsed;
        _prompt.Visibility = Visibility.Collapsed;
        _overButtons.Visibility = Visibility.Visible;
        _panel.Visibility = Visibility.Visible;
        _message.Opacity = 0;
        _messageLeft = 0;
    }

    private void ClearAll()
    {
        foreach (var foe in _foes)
        {
            if (foe.Alive) _field.Children.Remove(foe.El);
        }
        _foes.Clear();
        foreach (var list in new IEnumerable<Sprite>[] { _shots, _drops, _towels, _powers, _floaters })
        {
            foreach (var sprite in list) _field.Children.Remove(sprite.El);
        }
        _shots.Clear();
        _drops.Clear();
        _towels.Clear();
        _powers.Clear();
        _floaters.Clear();
        if (_hopper != null) _field.Children.Remove(_hopper.El);
        _hopper = null;
        _active.Clear();
        _bossBar.Visibility = Visibility.Collapsed;
        _shield.Visibility = Visibility.Collapsed;
        _comboText.Text = "";
        _activeText.Text = "";
        _activeShown = "";
    }

    /// <summary>Die Bestenliste auf der Tafel: acht Plätze in zwei Spalten, der eigene Platz hervorgehoben.</summary>
    private void ShowScores()
    {
        _scoreList.Children.Clear();
        _scoreList.RowDefinitions.Clear();
        if (_scores.Count == 0)
        {
            _scoreList.Visibility = Visibility.Collapsed;
            return;
        }
        for (var r = 0; r < 5; r++) _scoreList.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var title = Label(_spec.highscoreTitle, 12, _accent, bold: true);
        title.CharacterSpacing = 160;
        title.HorizontalAlignment = HorizontalAlignment.Center;
        title.Margin = new Thickness(0, 0, 0, 4);
        Grid.SetColumnSpan(title, 2);
        _scoreList.Children.Add(title);
        for (var i = 0; i < _scores.Count; i++)
        {
            var mine = i == _lastRank;
            var row = Label($"{i + 1}.   {_scores[i].Points}   ·   LEVEL {_scores[i].Level}", 13, mine ? Ui.Brush("#FFE066") : _dim, bold: mine);
            Grid.SetRow(row, 1 + i % 4);
            Grid.SetColumn(row, i / 4);
            _scoreList.Children.Add(row);
        }
        _scoreList.Visibility = Visibility.Visible;
    }

    private void BuildFormation()
    {
        foreach (var foe in _foes)
        {
            if (foe.Alive) _field.Children.Remove(foe.El);
        }
        _foes.Clear();
        _fx = 0;
        _fy = 0;
        _fdir = 1;
        _diveTimer = 4;
        _fireTimer = 2;
        var row = 0;
        foreach (var kind in _spec.enemies)
        {
            var rows = (int)kind.rows + (kind.kind == "clerk" ? Math.Min(2, (_wave - 1) / 3) : 0);
            for (var r = 0; r < rows; r++, row++)
            {
                for (var col = 0; col < _spec.columns; col++)
                {
                    var foe = new Foe { Kind = kind, Col = col, Row = row, W = 36, H = 30, El = EnemyFigure(kind) };
                    foe.X = SlotX(foe);
                    foe.Y = SlotY(foe);
                    Canvas.SetZIndex(foe.El, 10);
                    _field.Children.Add(foe.El);
                    Place(foe);
                    _foes.Add(foe);
                }
            }
        }
    }

    /// <summary>Der Endgegner kommt allein: ein riesiger Abteilungsleiter mit Lebensbalken.</summary>
    private void BuildBoss()
    {
        foreach (var foe in _foes)
        {
            if (foe.Alive) _field.Children.Remove(foe.El);
        }
        _foes.Clear();
        _fx = 0;
        _fy = 0;
        var chief = _spec.enemies.FirstOrDefault(e => e.kind == "chief") ?? _spec.enemies[0];
        var figure = new Viewbox { Width = 132, Height = 92, Stretch = Stretch.Uniform, Child = EnemyFigure(chief), IsHitTestVisible = false };
        var boss = new Foe { Kind = chief, Boss = true, W = 132, H = 92, El = figure, X = _width / 2, Y = -120 };
        boss.MaxHp = 36 + _wave * 5;
        boss.Hp = boss.MaxHp;
        Canvas.SetZIndex(figure, 10);
        _field.Children.Add(figure);
        Place(boss);
        _foes.Add(boss);
        _bossTimer = 2.4;
        _bossSpawn = 5;
        _bossMove = 0;
        _bossFill.Width = 300;
        _bossBar.Visibility = Visibility.Visible;
    }

    private void UpdateBoss(Foe boss, double dt)
    {
        const double targetY = 166;
        boss.T += dt;
        if (boss.Y < targetY - 1 && boss.T < 3)
        {
            boss.Y += (targetY - boss.Y) * Math.Min(1, dt * 2.2);
        }
        else
        {
            _bossMove += dt;
            boss.X = _width / 2 + Math.Sin(_bossMove * (0.7 + _wave * 0.02)) * (_width / 2 - 100);
            boss.Y = targetY + Math.Sin(_bossMove * 1.9) * 24;
        }
        Place(boss);

        _bossTimer -= dt;
        if (_bossTimer <= 0)
        {
            // Ein Fächer aus Formularen; mit wenig Leben dichter und schneller.
            var angry = boss.Hp < boss.MaxHp / 2;
            _bossTimer = angry ? 1.0 : 1.5;
            var count = angry ? 7 : 5;
            for (var k = 0; k < count; k++)
            {
                var label = _spec.formLabels.Count > 0 ? _spec.formLabels[_random.Next(_spec.formLabels.Count)] : "";
                var drop = new Drop { El = FormFigure(label), W = 30, H = 18, Vy = 170 + _wave * 8, Vx = (k - (count - 1) / 2.0) * 70, BaseX = boss.X, X = boss.X, Y = boss.Y + 40 };
                Canvas.SetZIndex(drop.El, 12);
                _field.Children.Add(drop.El);
                Place(drop);
                _drops.Add(drop);
            }
        }

        _bossSpawn -= dt;
        if (_bossSpawn <= 0)
        {
            // Zwei Sachbearbeiter als Begleitung stürzen sich herab.
            _bossSpawn = 5.5;
            var clerk = _spec.enemies.FirstOrDefault(e => e.kind == "clerk") ?? _spec.enemies[^1];
            foreach (var side in new[] { -1, 1 })
            {
                var foe = new Foe { Kind = clerk, Col = (int)_spec.columns / 2 + side * 2, Row = 5, W = 36, H = 30, El = EnemyFigure(clerk), State = 1, X = boss.X + side * 50, Y = boss.Y + 30 };
                Canvas.SetZIndex(foe.El, 10);
                _field.Children.Add(foe.El);
                Place(foe);
                _foes.Add(foe);
            }
        }
    }

    private double SlotX(Foe foe) => _width / 2 - (_spec.columns - 1) * 31.0 + foe.Col * 62 + _fx;

    private double SlotY(Foe foe) => 96 + foe.Row * 44 + _fy + Math.Sin(_time * 2 + foe.Col * 0.7) * 4;

    private void OnFrame(object? sender, object e)
    {
        try
        {
            var now = _clock.Elapsed.TotalSeconds;
            var dt = Math.Min(0.05, now - _last);
            _last = now;
            if (dt <= 0) return;
            _time += dt;
            MoveStars(dt);
            if (_mode == Mode.Playing) Update(dt);
            else if (_mode == Mode.Ready) _prompt.Opacity = 0.55 + 0.45 * Math.Sin(_time * 4);
            UpdateFloaters(dt);
            if (_messageLeft > 0)
            {
                _messageLeft -= dt;
                _message.Opacity = Math.Clamp(_messageLeft / 0.4, 0, 1);
            }
            if (_time - _hookAt > 0.3)
            {
                _hookAt = _time;
                WriteTestState();
            }
        }
        catch (Exception ex)
        {
            // Ein Spiel darf die Mail-App nie mitreißen.
            Log.Write("Spiel: " + ex);
            Close();
        }
    }

    private void Update(double dt)
    {
        // Postschiff
        var left = _keys.Contains(VirtualKey.Left) || _keys.Contains(VirtualKey.A);
        var right = _keys.Contains(VirtualKey.Right) || _keys.Contains(VirtualKey.D);
        var fire = _keys.Contains(VirtualKey.Space) || _fireQueued;
        if (_demo)
        {
            var target = _width / 2 + Math.Sin(_time * 0.9) * 260;
            left = target < _px - 6;
            right = target > _px + 6;
            fire = true;
        }
        if (left) _px -= 380 * dt;
        if (right) _px += 380 * dt;
        _px = Math.Clamp(_px, 30, _width - 30);
        _ship.X = _px;
        Place(_ship);
        _invulnerable -= dt;
        _ship.El.Opacity = _invulnerable > 0 && (int)(_time * 10) % 2 == 0 ? 0.35 : 1;

        // Extras laufen ab.
        if (_active.Count > 0)
        {
            foreach (var kind in _active.Keys.ToList())
            {
                _active[kind] -= dt;
                if (_active[kind] <= 0) _active.Remove(kind);
            }
        }
        if (_combo > 0 && _time - _lastKill > 1.1) _combo = 0;
        var comboShown = _combo >= 3 ? "x" + Math.Min(5, _combo - 1) : "";
        if (_comboText.Text != comboShown) _comboText.Text = comboShown;
        var shielded = Has("shield");
        _shield.Visibility = shielded ? Visibility.Visible : Visibility.Collapsed;
        if (shielded)
        {
            Canvas.SetLeft(_shield, _px - 38);
            Canvas.SetTop(_shield, PlayerY - 30);
            _shield.Opacity = 0.7 + 0.3 * Math.Sin(_time * 6);
        }
        var shown = string.Join("   ", _spec.powerUps.Where(p => Has(p.kind)).Select(p => $"{p.name} {Math.Ceiling(_active[p.kind])}"));
        if (shown != _activeShown)
        {
            _activeShown = shown;
            _activeText.Text = shown;
        }

        _cooldown -= dt;
        var rapid = Has("rapid");
        if (fire && _cooldown <= 0 && _shots.Count < (rapid ? 18 : 9))
        {
            _fireQueued = false;
            _cooldown = rapid ? 0.08 : 0.17;
            var spread = Has("spread");
            var color = rapid ? Ui.Brush("#FFC34D") : spread ? Ui.Brush("#FF5FA2") : Ui.Brush("#8FB4FF");
            var barrels = Has("cannons") ? new[] { _px - 24, _px, _px + 24 } : new[] { _px };
            foreach (var x in barrels)
            {
                if (spread && x == _px)
                {
                    AddShot(x, -120, color);
                    AddShot(x, 120, color);
                }
                AddShot(x, 0, color);
            }
            _shotsFired++;
            GameAudio.Play("shoot");
        }

        // Schüsse
        for (var i = _shots.Count - 1; i >= 0; i--)
        {
            var shot = _shots[i];
            shot.Y -= 540 * dt;
            shot.X += shot.Vx * dt;
            Place(shot);
            Foe? hit = null;
            foreach (var foe in _foes)
            {
                if (foe.Alive && Overlap(shot, foe))
                {
                    hit = foe;
                    break;
                }
            }
            if (hit != null) Damage(hit);
            var guest = hit == null && _hopper != null && Overlap(shot, _hopper);
            if (guest) HitHopper();
            if (hit != null || guest || shot.Y < -12 || shot.X < -12 || shot.X > _width + 12)
            {
                _field.Children.Remove(shot.El);
                _shots.RemoveAt(i);
            }
        }

        // Formation
        var alive = 0;
        var minCol = int.MaxValue;
        var maxCol = int.MinValue;
        Foe? boss = null;
        foreach (var foe in _foes)
        {
            if (!foe.Alive) continue;
            alive++;
            if (foe.Boss) boss = foe;
            minCol = Math.Min(minCol, foe.Col);
            maxCol = Math.Max(maxCol, foe.Col);
        }
        if (alive == 0)
        {
            if (_waveDelay <= 0)
            {
                _wave++;
                _waveDelay = 1.6;
                if (BossLevel)
                {
                    var index = _wave / (int)_spec.bossEvery - 1;
                    var name = _spec.bossNames.Count > 0 ? _spec.bossNames[index % _spec.bossNames.Count] : "";
                    ShowMessage($"LEVEL {_wave}  ·  {_spec.bossMessage.Replace("{name}", name)}", 3.2);
                }
                else
                {
                    ShowMessage($"LEVEL {_wave}  ·  {LevelName}", 2.6);
                }
                GameAudio.Play("wave");
                UpdateHud();
            }
            else
            {
                _waveDelay -= dt;
                if (_waveDelay <= 0)
                {
                    if (BossLevel) BuildBoss();
                    else BuildFormation();
                }
            }
        }
        else if (boss != null)
        {
            UpdateBoss(boss, dt);
        }
        else
        {
            var speed = (26 + _wave * 7) * (1 + 1.6 * (1 - alive / (double)Math.Max(1, _foes.Count)));
            _fx += _fdir * speed * dt;
            var origin = _width / 2 - (_spec.columns - 1) * 31.0 + _fx;
            if (_fdir > 0 && origin + maxCol * 62 + 22 > _width - 14)
            {
                _fdir = -1;
                _fy += 12;
            }
            else if (_fdir < 0 && origin + minCol * 62 - 22 < 14)
            {
                _fdir = 1;
                _fy += 12;
            }

            _diveTimer -= dt;
            if (_diveTimer <= 0)
            {
                _diveTimer = Math.Max(1.1, 3.4 - _wave * 0.3) * (0.7 + _random.NextDouble() * 0.6);
                var waiting = _foes.Where(f => f.Alive && f.State == 0).ToList();
                if (waiting.Count > 0)
                {
                    var diver = waiting[_random.Next(waiting.Count)];
                    diver.State = 1;
                    diver.T = 0;
                }
            }

            _fireTimer -= dt;
            if (_fireTimer <= 0)
            {
                _fireTimer = Math.Max(0.5, 2.0 - _wave * 0.16) * (0.6 + _random.NextDouble() * 0.8);
                var shooters = _foes.Where(f => f.Alive && f.Y > 0 && f.Y < 440).ToList();
                if (shooters.Count > 0) DropFrom(shooters[_random.Next(shooters.Count)]);
            }
        }

        var tooLow = false;
        var crazy = Has("improbable");
        for (var f = 0; f < _foes.Count; f++)
        {
            var foe = _foes[f];
            if (!foe.Alive || foe.Boss) continue;
            // Unwahrscheinlichkeitsdrive: Die Bürokraten trudeln.
            if (crazy)
            {
                if (foe.El.RenderTransform is not RotateTransform turn)
                {
                    turn = new RotateTransform { CenterX = 18, CenterY = 15 };
                    foe.El.RenderTransform = turn;
                }
                turn.Angle = Math.Sin(_time * 5 + foe.Col + foe.Row * 0.7) * 38;
            }
            else if (foe.El.RenderTransform is RotateTransform)
            {
                foe.El.RenderTransform = null;
            }
            switch (foe.State)
            {
                case 0:
                    foe.X = SlotX(foe);
                    foe.Y = SlotY(foe);
                    if (foe.Y > 478) tooLow = true;
                    break;
                case 1:
                    foe.T += dt;
                    foe.Y += (150 + _wave * 12) * dt;
                    foe.X += Math.Cos(foe.T * 3.2) * 150 * dt + Math.Sign(_px - foe.X) * 30 * dt;
                    foe.X = Math.Clamp(foe.X, 20, _width - 20);
                    if (foe.Y > _height + 30)
                    {
                        foe.Y = -30;
                        foe.State = 2;
                    }
                    break;
                default:
                    var dx = SlotX(foe) - foe.X;
                    var dy = SlotY(foe) - foe.Y;
                    var distance = Math.Sqrt(dx * dx + dy * dy);
                    var step = 240 * dt;
                    if (distance <= step)
                    {
                        foe.State = 0;
                    }
                    else
                    {
                        foe.X += dx / distance * step;
                        foe.Y += dy / distance * step;
                    }
                    break;
            }
            Place(foe);
            if (foe.State == 1 && Overlap(foe, _ship))
            {
                if (shielded)
                {
                    Kill(foe); // prallt am Schutz ab
                }
                else if (_invulnerable <= 0)
                {
                    foe.Y = -30;
                    foe.State = 2;
                    Hit();
                    if (_mode != Mode.Playing) return;
                }
            }
        }
        if (tooLow)
        {
            _fy = 0;
            Hit(force: true);
            if (_mode != Mode.Playing) return;
        }

        // Formulare und Gedichte
        for (var i = _drops.Count - 1; i >= 0; i--)
        {
            var drop = _drops[i];
            drop.T += dt;
            drop.Y += drop.Vy * dt;
            drop.BaseX += drop.Vx * dt;
            drop.X = drop.BaseX + Math.Sin(drop.T * 5) * drop.Wiggle;
            Place(drop);
            var near = Overlap(drop, _ship);
            if (near && shielded)
            {
                // Formulare prallen am Schutz ab.
                _field.Children.Remove(drop.El);
                _drops.RemoveAt(i);
                continue;
            }
            var caught = _invulnerable <= 0 && near;
            if (caught || drop.Y > _height + 20 || drop.X < -40 || drop.X > _width + 40)
            {
                _field.Children.Remove(drop.El);
                _drops.RemoveAt(i);
            }
            if (caught)
            {
                Hit();
                if (_mode != Mode.Playing) return;
                break; // Hit() hat die Liste geleert
            }
        }

        // Extras: Das Kanonen-Extra fällt ab und zu von selbst, die anderen lassen getroffene Gegner fallen.
        _cannonTimer -= dt;
        if (_cannonTimer <= 0)
        {
            _cannonTimer = _spec.cannonsSeconds * (0.8 + _random.NextDouble() * 0.4);
            var cannons = _spec.powerUps.FirstOrDefault(p => p.kind == "cannons");
            if (cannons != null) DropPower(cannons, 60 + _random.NextDouble() * (_width - 120), -20, 110);
        }
        for (var i = _powers.Count - 1; i >= 0; i--)
        {
            var power = _powers[i];
            power.T += dt;
            power.Y += power.Vy * dt;
            power.X = power.BaseX + Math.Sin(power.T * 2.8) * power.Wiggle;
            Place(power);
            var caught = Overlap(power, _ship);
            if (caught && power.Power != null)
            {
                _active[power.Power.kind] = power.Power.seconds;
                ShowMessage(power.Power.message, 2.4);
                GameAudio.Play("towel");
            }
            if (caught || power.Y > _height + 20)
            {
                _field.Children.Remove(power.El);
                _powers.RemoveAt(i);
            }
        }

        UpdateHopper(dt);

        // Handtuch
        _towelTimer -= dt;
        if (_towelTimer <= 0)
        {
            _towelTimer = _spec.towelSeconds;
            var towel = new Drop { El = TowelFigure(30, 20), W = 30, H = 20, Vy = 105, Wiggle = 40, Y = -20 };
            towel.BaseX = 80 + _random.NextDouble() * (_width - 160);
            towel.X = towel.BaseX;
            Canvas.SetZIndex(towel.El, 15);
            _field.Children.Add(towel.El);
            _towels.Add(towel);
        }
        for (var i = _towels.Count - 1; i >= 0; i--)
        {
            var towel = _towels[i];
            towel.T += dt;
            towel.Y += towel.Vy * dt;
            towel.X = towel.BaseX + Math.Sin(towel.T * 2.4) * towel.Wiggle;
            Place(towel);
            var caught = Overlap(towel, _ship);
            if (caught)
            {
                if (_lives < _spec.maxLives) _lives++;
                else AddScore(4, towel.X, towel.Y);
                ShowMessage(_spec.towelMessage, 2.2);
                GameAudio.Play("towel");
                UpdateHud();
            }
            if (caught || towel.Y > _height + 20)
            {
                _field.Children.Remove(towel.El);
                _towels.RemoveAt(i);
            }
        }
    }

    private void DropFrom(Foe foe)
    {
        Drop drop;
        if (foe.Kind.kind == "poet" && _spec.poemWords.Count > 0)
        {
            var word = _spec.poemWords[_random.Next(_spec.poemWords.Count)];
            var text = Label(word, 13, Ui.Brush("#D9B8F5"));
            text.FontStyle = Windows.UI.Text.FontStyle.Italic;
            drop = new Drop { El = text, W = Math.Max(20, word.Length * 7.2), H = 16, Vy = 120 + _wave * 10, Wiggle = 26 };
        }
        else
        {
            var label = _spec.formLabels.Count > 0 ? _spec.formLabels[_random.Next(_spec.formLabels.Count)] : "";
            drop = new Drop { El = FormFigure(label), W = 30, H = 18, Vy = 150 + _wave * 14 };
        }
        drop.BaseX = foe.X;
        drop.X = foe.X;
        drop.Y = foe.Y + 20;
        Canvas.SetZIndex(drop.El, 12);
        _field.Children.Add(drop.El);
        Place(drop);
        _drops.Add(drop);
    }

    private void AddShot(double x, double vx, SolidColorBrush color)
    {
        var at = LaserFigure(vx, color);
        var shot = new Shot { El = at, W = 12, H = 26, X = x, Y = PlayerY - 30, Vx = vx };
        _field.Children.Add(at);
        Place(shot);
        _shots.Add(shot);
    }

    private void DropPower(GamePowerUp power, double x, double y, double speed = 95)
    {
        var drop = new Drop { El = PowerFigure(power), W = 30, H = 30, Vy = speed, Wiggle = 24, BaseX = x, X = x, Y = y, Power = power };
        Canvas.SetZIndex(drop.El, 15);
        _field.Children.Add(drop.El);
        Place(drop);
        _powers.Add(drop);
    }

    /// <summary>Der Bonus-Gast hüpft ab und zu durchs Bild. Er tut nichts, bringt aber viele Punkte.</summary>
    private void UpdateHopper(double dt)
    {
        var guest = _hopper;
        if (guest == null)
        {
            _hopperTimer -= dt;
            if (_hopperTimer <= 0 && _waveDelay <= 0)
            {
                _hopperTimer = _spec.bonusSeconds * (0.8 + _random.NextDouble() * 0.5);
                var fromLeft = _random.Next(2) == 0;
                guest = new Hopper { El = HopperFigure(), W = 40, H = 34, X = fromLeft ? -40 : _width + 40, Y = _height * 0.55, Vx = fromLeft ? 120 : -120, Vy = -260 };
                Canvas.SetZIndex(guest.El, 14);
                _field.Children.Add(guest.El);
                Place(guest);
                _hopper = guest;
                ShowMessage(_spec.bonusHello, 2.0);
                GameAudio.Play("towel");
            }
            return;
        }
        guest.X += guest.Vx * dt;
        guest.Vy += 520 * dt;
        guest.Y += guest.Vy * dt;
        var floor = _height * 0.62;
        if (guest.Y > floor)
        {
            guest.Y = floor;
            guest.Vy = -(300 + _random.NextDouble() * 120);
        }
        guest.El.Opacity = 1;
        Place(guest);
        if (guest.X < -80 || guest.X > _width + 80)
        {
            _field.Children.Remove(guest.El);
            _hopper = null;
        }
    }

    private void HitHopper()
    {
        var guest = _hopper;
        if (guest == null) return;
        guest.Hp--;
        guest.El.Opacity = 0.5;
        if (guest.Hp > 0) return;
        var points = (int)_spec.bonusPoints + _wave * 6;
        _field.Children.Remove(guest.El);
        _hopper = null;
        AddScore(points, guest.X, guest.Y);
        ShowMessage(_spec.bonusMessage.Replace("{n}", points.ToString()), 2.6);
        GameAudio.Play("wave");
    }

    /// <summary>Ein Treffer. Der Endgegner hält viele aus, alle anderen einen.</summary>
    private void Damage(Foe foe)
    {
        foe.Hp--;
        if (foe.Hp > 0)
        {
            if (foe.Boss) _bossFill.Width = 300.0 * foe.Hp / Math.Max(1, foe.MaxHp);
            return;
        }
        Kill(foe);
    }

    private void Kill(Foe foe)
    {
        foe.Alive = false;
        _field.Children.Remove(foe.El);
        _combo = _time - _lastKill < 1.1 ? _combo + 1 : 1;
        _lastKill = _time;
        var factor = Math.Min(5, Math.Max(1, _combo - 1));
        var points = foe.Boss ? 50 + _wave * 5 : (int)foe.Kind.points * (foe.State == 1 ? 2 : 1);
        AddScore(points * factor * (Has("improbable") ? 2 : 1), foe.X, foe.Y);
        if (_combo >= 3 && _combo % 2 == 1) ShowMessage(_spec.comboMessage.Replace("{n}", factor.ToString()), 1.2);
        GameAudio.Play("hit");
        if (foe.Boss)
        {
            _bossBar.Visibility = Visibility.Collapsed;
            ShowMessage(_spec.bossDownMessage, 2.6);
            // Die Begleitung gibt auf, und es regnet zwei Extras.
            foreach (var other in _foes)
            {
                if (!other.Alive) continue;
                other.Alive = false;
                _field.Children.Remove(other.El);
            }
            if (_spec.powerUps.Count > 0)
            {
                foreach (var side in new[] { -40, 40 })
                {
                    DropPower(_spec.powerUps[_random.Next(_spec.powerUps.Count)], foe.X + side, foe.Y);
                }
            }
        }
        else if (_spec.powerUps.Count > 0 && _random.NextDouble() < 0.07 + Math.Min(0.05, _wave * 0.005))
        {
            DropPower(_spec.powerUps[_random.Next(_spec.powerUps.Count)], foe.X, foe.Y);
        }
    }

    private void AddScore(int points, double x, double y)
    {
        if (!_answered && _score < 42 && _score + points >= 42)
        {
            // Das Universum rundet auf die Antwort.
            _score = 42;
            _answered = true;
            ShowMessage(_spec.answerMessage, 4);
        }
        else
        {
            _score += points;
        }
        if (_score > _best) _best = _score;
        var text = Label("+" + points, 13, _text, bold: true);
        var floater = new Floater { El = text, W = 20, H = 16, X = x, Y = y, Life = 0.7 };
        Canvas.SetZIndex(text, 30);
        _field.Children.Add(text);
        Place(floater);
        _floaters.Add(floater);
        UpdateHud();
    }

    private void Hit(bool force = false)
    {
        if (_invulnerable > 0 && !force) return;
        if (Has("shield") && !force) return;
        _lives--;
        _combo = 0;
        _active.Clear();
        UpdateHud();
        foreach (var drop in _drops) _field.Children.Remove(drop.El);
        _drops.Clear();
        if (_lives <= 0)
        {
            GameOver();
            return;
        }
        _invulnerable = 1.8;
        ShowMessage(_spec.hitMessage, 2.2);
        GameAudio.Play("lost");
    }

    private void UpdateFloaters(double dt)
    {
        for (var i = _floaters.Count - 1; i >= 0; i--)
        {
            var floater = _floaters[i];
            floater.Life -= dt;
            floater.Y -= 30 * dt;
            floater.El.Opacity = Math.Clamp(floater.Life / 0.7, 0, 1);
            Place(floater);
            if (floater.Life <= 0)
            {
                _field.Children.Remove(floater.El);
                _floaters.RemoveAt(i);
            }
        }
    }

    private void ShowMessage(string text, double seconds)
    {
        _message.Text = text;
        _message.Opacity = 1;
        _messageLeft = seconds;
    }

    private void UpdateHud()
    {
        _scoreText.Text = $"{_spec.scoreLabel}  {_score}   ·   LEVEL  {Math.Max(1, _wave)}";
        _bestText.Text = $"{_spec.bestLabel}  {_best}";
        var wanted = Math.Max(0, _lives);
        while (_livesPanel.Children.Count > wanted) _livesPanel.Children.RemoveAt(_livesPanel.Children.Count - 1);
        while (_livesPanel.Children.Count < wanted) _livesPanel.Children.Add(TowelFigure(18, 12));
    }

    private static bool Overlap(Sprite a, Sprite b) =>
        Math.Abs(a.X - b.X) < (a.W + b.W) / 2 - 3 && Math.Abs(a.Y - b.Y) < (a.H + b.H) / 2 - 3;

    private static void Place(Sprite sprite)
    {
        Canvas.SetLeft(sprite.El, sprite.X - sprite.W / 2);
        Canvas.SetTop(sprite.El, sprite.Y - sprite.H / 2);
    }

    // ---------------------------------------------------------------- Zeichnungen

    private void AddStars()
    {
        var fill = Ui.Brush("#DDE6FF");
        for (var i = 0; i < 70; i++)
        {
            var near = i % 4 == 0;
            var size = near ? 2.4 : 1.4;
            var star = new Star
            {
                El = new Ellipse { Width = size, Height = size, Fill = fill, Opacity = near ? 0.8 : 0.4, IsHitTestVisible = false },
                Y = _random.NextDouble() * _height,
                Speed = near ? 26 : 11,
            };
            Canvas.SetLeft(star.El, _random.NextDouble() * _width);
            Canvas.SetTop(star.El, star.Y);
            _field.Children.Add(star.El);
            _stars.Add(star);
        }
    }

    private void MoveStars(double dt)
    {
        if (!Ui.AnimationsEnabled) return;
        foreach (var star in _stars)
        {
            star.Y += star.Speed * dt;
            if (star.Y > _height) star.Y -= _height;
            Canvas.SetTop(star.El, star.Y);
        }
    }

    private static TextBlock Label(string text, double size, Brush brush, bool bold = false) => new()
    {
        Text = text,
        FontSize = size,
        Foreground = brush,
        FontFamily = new FontFamily(Grotesk),
        FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        IsHitTestVisible = false,
    };

    /// <summary>Runder Knopf. Er nimmt der Spielfläche nie die Tastatur weg.</summary>
    private Button Pill(string text, string id, RoutedEventHandler click, bool filled)
    {
        var label = new TextBlock { Text = text, FontSize = 12, FontWeight = FontWeights.SemiBold };
        var button = new Button
        {
            Content = label,
            Height = 32,
            MinHeight = 32,
            Padding = new Thickness(16, 0, 16, 0),
            CornerRadius = new CornerRadius(16),
            BorderThickness = new Thickness(1),
            IsTabStop = false,
            AllowFocusOnInteraction = false,
        };
        button.Resources["ButtonBackground"] = Ui.Brush("#8FB4FF", (byte)(filled ? 70 : 0));
        button.Resources["ButtonBackgroundPointerOver"] = Ui.Brush("#8FB4FF", 110);
        button.Resources["ButtonBackgroundPressed"] = Ui.Brush("#8FB4FF", 150);
        button.Resources["ButtonBorderBrush"] = Ui.Brush("#8FB4FF", 120);
        button.Resources["ButtonBorderBrushPointerOver"] = _accent;
        button.Resources["ButtonBorderBrushPressed"] = _accent;
        button.Resources["ButtonForeground"] = _text;
        button.Resources["ButtonForegroundPointerOver"] = _text;
        button.Resources["ButtonForegroundPressed"] = _text;
        AutomationProperties.SetAutomationId(button, id);
        AutomationProperties.SetName(button, text);
        button.Click += click;
        return button;
    }

    private static void Put(Canvas canvas, FrameworkElement element, double x, double y)
    {
        Canvas.SetLeft(element, x);
        Canvas.SetTop(element, y);
        canvas.Children.Add(element);
    }

    /// <summary>Das eigene Schiff: schlanker Pfeil mit gepfeilten Flügeln, leuchtender Kanzel und zwei Plasmadüsen.</summary>
    private Canvas ShipFigure()
    {
        static LinearGradientBrush Fade(bool vertical, params (double At, string Hex)[] stops)
        {
            var brush = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = vertical ? new Point(0, 1) : new Point(1, 0) };
            foreach (var (at, hex) in stops) brush.GradientStops.Add(new GradientStop { Offset = at, Color = Ui.ParseColor(hex) });
            return brush;
        }
        var orange = Ui.Brush("#FF9A3C");
        var canvas = new Canvas { Width = 48, Height = 34, IsHitTestVisible = false };
        // Plasmaflammen der zwei Düsen mit weichem Schein
        foreach (var x in new[] { 17.0, 31.0 })
        {
            Put(canvas, new Ellipse { Width = 11, Height = 20, Fill = Ui.Brush("#4FA8FF", 70) }, x - 5.5, 27);
            Put(canvas, new Polygon
            {
                Fill = Fade(true, (0, "#FFFFFF"), (0.45, "#7CC8FF"), (1, "#104FA8FF")),
                Points = new PointCollection { new Point(x - 3.2, 28), new Point(x, 41), new Point(x + 3.2, 28) },
            }, 0, 0);
        }
        // Flügel: weit nach hinten gepfeilt, dunkler als der Rumpf
        Put(canvas, new Polygon
        {
            Fill = Fade(true, (0, "#8E9BB8"), (1, "#3B4560")),
            Points = new PointCollection { new Point(24, 6), new Point(47, 27), new Point(44, 30), new Point(30, 25), new Point(18, 25), new Point(4, 30), new Point(1, 27) },
        }, 0, 0);
        // Orange Streifen an den Flügelkanten
        Put(canvas, new Line { X1 = 8, Y1 = 25.5, X2 = 18, Y2 = 20, Stroke = orange, StrokeThickness = 1.8, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round }, 0, 0);
        Put(canvas, new Line { X1 = 40, Y1 = 25.5, X2 = 30, Y2 = 20, Stroke = orange, StrokeThickness = 1.8, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round }, 0, 0);
        // Rumpf: spitze Nase, hell metallisch
        var hull = new PathFigure { StartPoint = new Point(24, -6), IsClosed = true };
        hull.Segments.Add(new BezierSegment { Point1 = new Point(28.5, 4), Point2 = new Point(31, 16), Point3 = new Point(31, 28) });
        hull.Segments.Add(new LineSegment { Point = new Point(17, 28) });
        hull.Segments.Add(new BezierSegment { Point1 = new Point(17, 16), Point2 = new Point(19.5, 4), Point3 = new Point(24, -6) });
        var shape = new PathGeometry();
        shape.Figures.Add(hull);
        Put(canvas, new Microsoft.UI.Xaml.Shapes.Path { Data = shape, Fill = Fade(false, (0, "#9FAAC4"), (0.5, "#F2F5FF"), (1, "#7D88A6")) }, 0, 0);
        // Düsenringe
        foreach (var x in new[] { 17.0, 31.0 })
        {
            Put(canvas, new Rectangle { Width = 7, Height = 5, RadiusX = 1.5, RadiusY = 1.5, Fill = Ui.Brush("#2A3146") }, x - 3.5, 24);
        }
        // Kanzel: dunkles Glas mit türkisem Leuchten
        Put(canvas, new Ellipse { Width = 9, Height = 14, Fill = Ui.Brush("#5BE3FF", 90) }, 19.5, 3);
        Put(canvas, new Ellipse { Width = 6, Height = 10, Fill = Fade(true, (0, "#9BF0FF"), (1, "#16324F")) }, 21, 5);
        Put(canvas, new Ellipse { Width = 1.8, Height = 3.5, Fill = Ui.Brush("#FFFFFF", 204) }, 22.2, 6.5);
        // Positionslichter an den Flügelspitzen
        Put(canvas, new Ellipse { Width = 3.4, Height = 3.4, Fill = Ui.Brush("#FF4D4D") }, 0.8, 25.8);
        Put(canvas, new Ellipse { Width = 3.4, Height = 3.4, Fill = Ui.Brush("#4DFF9A") }, 43.8, 25.8);
        return canvas;
    }

    /// <summary>Ein Laserstrahl: heller weißer Kern, farbiger Schein, in Flugrichtung geneigt.</summary>
    private static Canvas LaserFigure(double vx, SolidColorBrush color)
    {
        var canvas = new Canvas { Width = 12, Height = 26, IsHitTestVisible = false };
        var c = color.Color;
        Line Beam(double width, byte alpha, double from, double to) => new()
        {
            X1 = 6, Y1 = from, X2 = 6, Y2 = to,
            Stroke = new SolidColorBrush(Windows.UI.Color.FromArgb(alpha, c.R, c.G, c.B)),
            StrokeThickness = width,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
        };
        canvas.Children.Add(Beam(11, 46, 0, 26));
        canvas.Children.Add(Beam(6, 115, 0, 26));
        canvas.Children.Add(Beam(3.5, 255, 0, 26));
        canvas.Children.Add(new Line { X1 = 6, Y1 = 1.5, X2 = 6, Y2 = 23.5, Stroke = new SolidColorBrush(Microsoft.UI.Colors.White), StrokeThickness = 1.6, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round });
        if (vx != 0) canvas.RenderTransform = new RotateTransform { CenterX = 6, CenterY = 13, Angle = Math.Atan2(vx, 540) * 180 / Math.PI };
        return canvas;
    }

    /// <summary>Ein Bürokrat: runder Körper mit Augen, je nach Sorte mit Krawatte, Hut oder Dichtermütze.</summary>
    private Canvas EnemyFigure(GameEnemy enemy)
    {
        var body = Ui.Brush(enemy.color);
        var canvas = new Canvas { Width = 36, Height = 30, IsHitTestVisible = false };
        foreach (var x in new[] { 9.0, 16.5, 24.0 })
        {
            Put(canvas, new Rectangle { Width = 3, Height = 5, RadiusX = 1, RadiusY = 1, Fill = body }, x, 25);
        }
        Put(canvas, new Ellipse { Width = 30, Height = 23, Fill = body }, 3, 5);
        var glasses = enemy.kind == "clerk";
        foreach (var x in new[] { 9.0, 19.0 })
        {
            var eye = new Ellipse { Width = 8, Height = 8, Fill = Ui.Brush("#FFFFFF") };
            if (glasses)
            {
                eye.Stroke = _dark;
                eye.StrokeThickness = 1.5;
            }
            Put(canvas, eye, x, 10);
            Put(canvas, new Ellipse { Width = 3, Height = 3, Fill = _dark }, x + 3, 13.5);
        }
        switch (enemy.kind)
        {
            case "clerk":
                // Brille mit Steg und eine rote Krawatte
                Put(canvas, new Rectangle { Width = 2, Height = 1.5, Fill = _dark }, 17, 13);
                Put(canvas, new Polygon
                {
                    Fill = Ui.Brush("#D9534F"),
                    Points = new PointCollection { new Point(18, 20), new Point(15.5, 26), new Point(18, 29), new Point(20.5, 26) },
                }, 0, 0);
                break;
            case "chief":
                // Zylinder und eine strenge Augenbraue
                Put(canvas, new Rectangle { Width = 14, Height = 8, RadiusX = 1, RadiusY = 1, Fill = _dark }, 11, -3);
                Put(canvas, new Rectangle { Width = 22, Height = 3, RadiusX = 1, RadiusY = 1, Fill = _dark }, 7, 4);
                Put(canvas, new Rectangle { Width = 20, Height = 2, Fill = _dark }, 8, 8.5);
                Put(canvas, new Rectangle { Width = 8, Height = 1.5, Fill = _dark }, 14, 22);
                break;
            default:
                // Dichtermütze und ein Mund, der gerade ein Gedicht vorträgt
                Put(canvas, new Ellipse { Width = 22, Height = 8, Fill = Ui.Brush("#3A2A55") }, 5, 1);
                Put(canvas, new Rectangle { Width = 2, Height = 4, Fill = Ui.Brush("#3A2A55") }, 17, -2);
                Put(canvas, new Ellipse { Width = 7, Height = 6, Fill = _dark }, 14.5, 20);
                break;
        }
        return canvas;
    }

    /// <summary>Ein Formular mit Aufschrift und Stempel.</summary>
    private FrameworkElement FormFigure(string label)
    {
        var canvas = new Canvas { Width = 30, Height = 18, IsHitTestVisible = false };
        Put(canvas, new Rectangle { Width = 30, Height = 18, RadiusX = 2, RadiusY = 2, Fill = Ui.Brush("#F4F1E6") }, 0, 0);
        var text = new TextBlock
        {
            Text = label,
            FontSize = 8,
            FontWeight = FontWeights.SemiBold,
            Foreground = _dark,
            Width = 30,
            TextAlignment = TextAlignment.Center,
        };
        Put(canvas, text, 0, 1);
        Put(canvas, new Rectangle { Width = 18, Height = 1, Fill = Ui.Brush("#9AA0B0") }, 3, 13);
        Put(canvas, new Ellipse { Width = 5, Height = 5, Fill = Ui.Brush("#D9534F") }, 23, 11);
        return canvas;
    }

    /// <summary>Ein Extra zum Einsammeln: leuchtender Ring in seiner Farbe mit dem Anfangsbuchstaben.</summary>
    private FrameworkElement PowerFigure(GamePowerUp power)
    {
        var color = Ui.Brush(power.color);
        var canvas = new Canvas { Width = 30, Height = 30, IsHitTestVisible = false };
        Put(canvas, new Ellipse { Width = 30, Height = 30, Fill = Ui.Brush(power.color, 60) }, 0, 0);
        Put(canvas, new Ellipse { Width = 24, Height = 24, Fill = _dark, Stroke = color, StrokeThickness = 2 }, 3, 3);
        var letter = new TextBlock
        {
            Text = power.name.Length > 0 ? power.name.Substring(0, 1) : "?",
            FontSize = 13,
            FontWeight = FontWeights.Bold,
            Foreground = color,
            Width = 30,
            TextAlignment = TextAlignment.Center,
        };
        Put(canvas, letter, 0, 6);
        return canvas;
    }

    /// <summary>Der Bonus-Gast: ein rosa Knubbel mit Rüssel, großen Augen und zwei Sprungfüßen.</summary>
    private Canvas HopperFigure()
    {
        var pink = Ui.Brush("#FF9EC7");
        var canvas = new Canvas { Width = 40, Height = 34, IsHitTestVisible = false };
        Put(canvas, new Ellipse { Width = 12, Height = 6, Fill = Ui.Brush("#E0679B") }, 5, 28);
        Put(canvas, new Ellipse { Width = 12, Height = 6, Fill = Ui.Brush("#E0679B") }, 23, 28);
        Put(canvas, new Ellipse { Width = 34, Height = 26, Fill = pink }, 3, 4);
        var trunk = new Polyline
        {
            Stroke = pink,
            StrokeThickness = 5,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
            StrokeLineJoin = PenLineJoin.Round,
            Points = new PointCollection { new Point(20, 18), new Point(20, 27), new Point(27, 30), new Point(31, 25) },
        };
        Put(canvas, trunk, 0, 0);
        foreach (var x in new[] { 9.0, 22.0 })
        {
            Put(canvas, new Ellipse { Width = 9, Height = 9, Fill = Ui.Brush("#FFFFFF") }, x, 8);
            Put(canvas, new Ellipse { Width = 4, Height = 4, Fill = _dark }, x + 3, 11);
        }
        return canvas;
    }

    /// <summary>Das Handtuch: blau mit zwei hellen Streifen.</summary>
    private Canvas TowelFigure(double width, double height)
    {
        var canvas = new Canvas { Width = width, Height = height, IsHitTestVisible = false };
        Put(canvas, new Rectangle { Width = width, Height = height, RadiusX = 2, RadiusY = 2, Fill = _towel }, 0, 0);
        Put(canvas, new Rectangle { Width = width, Height = height * 0.12, Fill = _text, Opacity = 0.85 }, 0, height * 0.22);
        Put(canvas, new Rectangle { Width = width, Height = height * 0.12, Fill = _text, Opacity = 0.85 }, 0, height * 0.66);
        return canvas;
    }
}

/// <summary>
/// Die Töne des Spiels: kurze, gleitende Pieptöne wie aus einem alten Spielautomaten.
/// Sie werden einmal berechnet und dann über Windows abgespielt; es klingt immer nur einer.
/// </summary>
internal static class GameAudio
{
    private const uint Async = 0x0001, NoDefault = 0x0002, Memory = 0x0004;

    [DllImport("winmm.dll", EntryPoint = "PlaySoundW")]
    private static extern int PlaySound(IntPtr sound, IntPtr module, uint flags);

    // Die Puffer bleiben für die Laufzeit der App bestehen: Windows spielt direkt aus ihnen.
    private static readonly Dictionary<string, IntPtr> Buffers = new();
    private static readonly Dictionary<string, uint> Lengths = new();
    private static readonly Stopwatch Clock = Stopwatch.StartNew();
    private static double _importantUntil;

    public static bool Enabled { get; set; } = true;

    public static void Prepare(IEnumerable<GameSound> sounds)
    {
        foreach (var sound in sounds)
        {
            if (Buffers.ContainsKey(sound.name)) continue;
            try
            {
                var bytes = Wave(sound);
                var buffer = Marshal.AllocHGlobal(bytes.Length);
                Marshal.Copy(bytes, 0, buffer, bytes.Length);
                Buffers[sound.name] = buffer;
                Lengths[sound.name] = sound.millis;
            }
            catch (Exception e)
            {
                Log.Write("Spielton: " + e.Message);
            }
        }
    }

    public static void Play(string name)
    {
        if (!Enabled || !Buffers.TryGetValue(name, out var buffer)) return;
        var now = Clock.Elapsed.TotalMilliseconds;
        // Der eigene Schuss fällt keinem wichtigeren Ton ins Wort.
        if (name == "shoot" && now < _importantUntil) return;
        if (name != "shoot") _importantUntil = now + Lengths[name];
        try
        {
            PlaySound(buffer, IntPtr.Zero, Async | NoDefault | Memory);
        }
        catch
        {
            // Ohne Ton spielt es sich genauso.
        }
    }

    public static void Stop()
    {
        try
        {
            PlaySound(IntPtr.Zero, IntPtr.Zero, 0);
        }
        catch
        {
            // siehe oben
        }
    }

    /// <summary>Eine kleine WAV-Datei im Speicher: 16 Bit, mono, 22050 Hz.</summary>
    private static byte[] Wave(GameSound sound)
    {
        const int rate = 22050;
        var count = Math.Max(1, (int)(rate * sound.millis / 1000.0));
        using var stream = new MemoryStream();
        using var writer = new BinaryWriter(stream);
        writer.Write(System.Text.Encoding.ASCII.GetBytes("RIFF"));
        writer.Write(36 + count * 2);
        writer.Write(System.Text.Encoding.ASCII.GetBytes("WAVEfmt "));
        writer.Write(16);
        writer.Write((short)1);
        writer.Write((short)1);
        writer.Write(rate);
        writer.Write(rate * 2);
        writer.Write((short)2);
        writer.Write((short)16);
        writer.Write(System.Text.Encoding.ASCII.GetBytes("data"));
        writer.Write(count * 2);
        var phase = 0.0;
        var steps = sound.square && sound.millis >= 250;
        for (var i = 0; i < count; i++)
        {
            var progress = i / (double)count;
            if (steps) progress = Math.Floor(progress * 8) / 8;
            var hz = sound.fromHz + ((double)sound.toHz - sound.fromHz) * progress;
            phase += 2 * Math.PI * hz / rate;
            var value = sound.square ? (Math.Sin(phase) >= 0 ? 0.14 : -0.14) : Math.Sin(phase) * 0.28;
            var envelope = Math.Min(1, i / (rate * 0.005)) * Math.Min(1, (count - i) / (count * 0.3));
            writer.Write((short)(value * envelope * 32767));
        }
        writer.Flush();
        return stream.ToArray();
    }
}
