using System;
using System.Threading.Tasks;
using Windows.Media.SpeechRecognition;

namespace Mail42.Services;

/// <summary>
/// Hört einmal zu und gibt den gesprochenen Satz als Text zurück (Spracherkennung von Windows, Deutsch).
/// Braucht ein Mikrofon und in Windows die eingeschaltete „Online-Spracherkennung“.
/// </summary>
public static class Listen
{
    private static SpeechRecognizer? _current;

    public static bool Busy => _current != null;

    /// <summary>Text und Hinweis: Bei einem Problem ist der Text leer und der Hinweis sagt, was fehlt.</summary>
    public static async Task<(string Text, string Problem)> OnceAsync()
    {
        if (_current != null) return (string.Empty, string.Empty);
        SpeechRecognizer? recognizer = null;
        try
        {
            try
            {
                recognizer = new SpeechRecognizer(new Windows.Globalization.Language("de-DE"));
            }
            catch
            {
                recognizer = new SpeechRecognizer();
            }
            _current = recognizer;
            recognizer.Timeouts.InitialSilenceTimeout = TimeSpan.FromSeconds(7);
            recognizer.Timeouts.EndSilenceTimeout = TimeSpan.FromSeconds(1.6);
            recognizer.Constraints.Add(new SpeechRecognitionTopicConstraint(SpeechRecognitionScenario.Dictation, "dictation"));
            var compiled = await recognizer.CompileConstraintsAsync();
            if (compiled.Status != SpeechRecognitionResultStatus.Success)
            {
                return (string.Empty, "Die Spracherkennung von Windows ist nicht bereit. Schalte sie in Windows unter Datenschutz, Spracherkennung ein.");
            }
            var result = await recognizer.RecognizeAsync();
            if (result.Status != SpeechRecognitionResultStatus.Success) return (string.Empty, "Ich habe nichts verstanden.");
            return (result.Text.Trim(), string.Empty);
        }
        catch (UnauthorizedAccessException)
        {
            return (string.Empty, "Mail42 darf das Mikrofon nicht benutzen. Erlaube es in Windows unter Datenschutz, Mikrofon.");
        }
        catch (Exception ex)
        {
            Log.Write("Zuhören: " + ex.Message);
            var privacy = unchecked((uint)ex.HResult) == 0x80045509;
            return (string.Empty, privacy
                ? "Schalte in Windows unter Datenschutz, Spracherkennung die Online-Spracherkennung ein, dann geht das Mikrofon."
                : "Das Mikrofon ging nicht: " + ex.Message);
        }
        finally
        {
            _current = null;
            try
            {
                recognizer?.Dispose();
            }
            catch
            {
                // schon weg
            }
        }
    }

    /// <summary>Bricht das Zuhören ab (etwa wenn das Fenster zugeht).</summary>
    public static void Stop()
    {
        try
        {
            _ = _current?.StopRecognitionAsync();
        }
        catch
        {
            // nichts zu stoppen
        }
    }
}
