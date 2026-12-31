using System;
using System.Linq;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading.Tasks;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Media.SpeechSynthesis;
using Windows.Storage.Streams;

namespace Mail42.Services;

/// <summary>
/// Spricht für Deep Thought: MP3 der natürlichen Stimme (OpenAI/ElevenLabs, kommt vom Kern) oder, ohne Schlüssel,
/// die eingebaute deutsche Stimme von Windows. Immer nur eine Sache auf einmal.
/// </summary>
public static class Voice
{
    private static MediaPlayer? _player;
    private static int _turn;

    /// <summary>Deep Thought liest Antworten vor (UiState <c>bt_voice</c>, "1" = an).</summary>
    public static bool On
    {
        get => AppCore.Engine.UiState("bt_voice") == "1";
        set
        {
            AppCore.Engine.SetUiState("bt_voice", value ? "1" : "0");
            if (!value) Stop();
        }
    }

    public static bool Speaking { get; private set; }

    /// <summary>Meldet, wenn das Sprechen anfängt oder aufhört (für das Lautsprecher-Zeichen).</summary>
    public static event Action? Changed;

    public static void Stop()
    {
        _turn++;
        try
        {
            _player?.Pause();
            _player?.Dispose();
        }
        catch
        {
            // ein Abspieler, der schon weg ist, braucht kein Aufräumen
        }
        _player = null;
        SetSpeaking(false);
    }

    /// <summary>Vorlesen: natürliche Stimme, wenn eingerichtet, sonst die von Windows. Fehler landen als Text beim Aufrufer.</summary>
    public static async Task<string> SpeakAsync(string text)
    {
        if (string.IsNullOrWhiteSpace(text)) return string.Empty;
        Stop();
        var turn = _turn;
        SetSpeaking(true);
        var problem = string.Empty;
        try
        {
            byte[] mp3 = Array.Empty<byte>();
            try
            {
                mp3 = await AppCore.Run(e => e.Speak(text));
            }
            catch (Exception ex)
            {
                problem = ex.Message;
            }
            if (turn != _turn) return string.Empty;
            IRandomAccessStream stream;
            string type;
            if (mp3.Length > 0)
            {
                var memory = new InMemoryRandomAccessStream();
                await memory.WriteAsync(mp3.AsBuffer());
                memory.Seek(0);
                stream = memory;
                type = "audio/mpeg";
            }
            else
            {
                var plain = await AppCore.Run(e => e.SpeakableText(text));
                using var synth = new SpeechSynthesizer();
                var german = SpeechSynthesizer.AllVoices.FirstOrDefault(v => v.Language.StartsWith("de", StringComparison.OrdinalIgnoreCase));
                if (german != null) synth.Voice = german;
                var spoken = await synth.SynthesizeTextToStreamAsync(plain);
                stream = spoken;
                type = spoken.ContentType;
            }
            if (turn != _turn) return string.Empty;
            var player = new MediaPlayer { AudioCategory = MediaPlayerAudioCategory.Speech };
            var queue = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
            void Done()
            {
                void Finish()
                {
                    if (turn == _turn) Stop();
                }
                if (queue == null || !queue.TryEnqueue(Finish)) Finish();
            }
            player.MediaEnded += (_, _) => Done();
            player.MediaFailed += (_, _) => Done();
            player.Source = MediaSource.CreateFromStream(stream, type);
            _player = player;
            player.Play();
        }
        catch (Exception ex)
        {
            Log.Write("Stimme: " + ex.Message);
            if (turn == _turn) Stop();
            return problem.Length > 0 ? problem : "Vorlesen ging nicht: " + ex.Message;
        }
        return problem;
    }

    private static void SetSpeaking(bool on)
    {
        if (Speaking == on) return;
        Speaking = on;
        Changed?.Invoke();
    }
}
