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
    }

    private sealed class Drop : Sprite
    {
        public double Vy, Wiggle, BaseX, T;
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
    private readonly List<Sprite> _shots = new();
    private readonly List<Drop> _drops = new();
    private readonly List<Drop> _towels = new();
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
            File.WriteAllText(System.IO.Path.Combine(AppCore.DataDir, "game-state.txt"), $"{(_closing ? "Closed" : _mode.ToString())};{_score};{_lives};{alive};{_shotsFired}");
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
        _ = AppCore.Run(en => en.SetUiState("game_highscore", value));
    }

    // ---------------------------------------------------------------- Ablauf

    private void ShowReady()
    {
        _mode = Mode.Ready;
        _heading.Text = _spec.title;
        _body.Text = _spec.subtitle;
        _prompt.Text = _spec.startMessage;
        _legend.Visibility = Visibility.Visible;
        _prompt.Visibility = Visibility.Visible;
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
        _px = _width / 2;
        _panel.Visibility = Visibility.Collapsed;
        _ship.El.Visibility = Visibility.Visible;
        BuildFormation();
        UpdateHud();
    }

    private void GameOver()
    {
        _mode = Mode.Over;
        _overSince = _time;
        ClearAll(); // die Tafel steht dann frei vor den Sternen
        _keys.Clear();
        _ship.El.Visibility = Visibility.Collapsed;
        SaveBest();
        GameAudio.Play("over");
        _heading.Text = _spec.overTitle;
        var line = _spec.overLines.Count > 0 ? _spec.overLines[_random.Next(_spec.overLines.Count)] : "";
        _body.Text = $"{line}\n\n{_spec.scoreLabel}  {_score}   ·   {_spec.bestLabel}  {_best}";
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
        foreach (var list in new IEnumerable<Sprite>[] { _shots, _drops, _towels, _floaters })
        {
            foreach (var sprite in list) _field.Children.Remove(sprite.El);
        }
        _shots.Clear();
        _drops.Clear();
        _towels.Clear();
        _floaters.Clear();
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
            for (var r = 0; r < kind.rows; r++, row++)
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

        _cooldown -= dt;
        if (fire && _cooldown <= 0 && _shots.Count < 3)
        {
            _fireQueued = false;
            _cooldown = 0.28;
            var at = Label("@", 16, _accent, bold: true);
            var shot = new Sprite { El = at, W = 12, H = 18, X = _px, Y = PlayerY - 26 };
            _field.Children.Add(at);
            Place(shot);
            _shots.Add(shot);
            _shotsFired++;
            GameAudio.Play("shoot");
        }

        // Schüsse
        for (var i = _shots.Count - 1; i >= 0; i--)
        {
            var shot = _shots[i];
            shot.Y -= 540 * dt;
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
            if (hit != null) Kill(hit);
            if (hit != null || shot.Y < -12)
            {
                _field.Children.Remove(shot.El);
                _shots.RemoveAt(i);
            }
        }

        // Formation
        var alive = 0;
        var minCol = int.MaxValue;
        var maxCol = int.MinValue;
        foreach (var foe in _foes)
        {
            if (!foe.Alive) continue;
            alive++;
            minCol = Math.Min(minCol, foe.Col);
            maxCol = Math.Max(maxCol, foe.Col);
        }
        if (alive == 0)
        {
            if (_waveDelay <= 0)
            {
                _wave++;
                _waveDelay = 1.6;
                ShowMessage(_spec.waveMessage.Replace("{n}", _wave.ToString()), 2.6);
                GameAudio.Play("wave");
            }
            else
            {
                _waveDelay -= dt;
                if (_waveDelay <= 0) BuildFormation();
            }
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
        foreach (var foe in _foes)
        {
            if (!foe.Alive) continue;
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
            if (foe.State == 1 && _invulnerable <= 0 && Overlap(foe, _ship))
            {
                foe.Y = -30;
                foe.State = 2;
                Hit();
                if (_mode != Mode.Playing) return;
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
            drop.X = drop.BaseX + Math.Sin(drop.T * 5) * drop.Wiggle;
            Place(drop);
            var caught = _invulnerable <= 0 && Overlap(drop, _ship);
            if (caught || drop.Y > _height + 20)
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

    private void Kill(Foe foe)
    {
        foe.Alive = false;
        _field.Children.Remove(foe.El);
        AddScore((int)foe.Kind.points * (foe.State == 1 ? 2 : 1), foe.X, foe.Y);
        GameAudio.Play("hit");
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
        _lives--;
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
        _scoreText.Text = $"{_spec.scoreLabel}  {_score}";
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

    /// <summary>Das Postschiff: ein Briefumschlag mit Düsen.</summary>
    private Canvas ShipFigure()
    {
        var canvas = new Canvas { Width = 48, Height = 34, IsHitTestVisible = false };
        Put(canvas, new Rectangle { Width = 6, Height = 7, RadiusX = 2, RadiusY = 2, Fill = Ui.Brush("#FFB347") }, 9, 27);
        Put(canvas, new Rectangle { Width = 6, Height = 7, RadiusX = 2, RadiusY = 2, Fill = Ui.Brush("#FFB347") }, 33, 27);
        Put(canvas, new Rectangle { Width = 4, Height = 8, RadiusX = 1, RadiusY = 1, Fill = _accent }, 22, -3);
        Put(canvas, new Rectangle { Width = 44, Height = 26, RadiusX = 4, RadiusY = 4, Fill = _text }, 2, 4);
        var flap = new Polyline { Stroke = Ui.Brush("#5C7FD6"), StrokeThickness = 2, Points = new PointCollection { new Point(3, 6), new Point(24, 20), new Point(45, 6) } };
        Put(canvas, flap, 0, 0);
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
