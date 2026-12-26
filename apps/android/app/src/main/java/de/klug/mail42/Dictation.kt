package de.klug.mail42

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * Diktieren ohne das große Google-Fenster (Kai 13.12.2026): Mail42 hört selbst zu und zeigt nur eine kleine
 * orange Leiste „Deep Thought hört zu …“ mit den erkannten Worten. Wenn möglich erkennt das Telefon die Sprache
 * selbst (ohne Internet); sonst übernimmt der Erkennungsdienst des Systems im Hintergrund. Das Zuhören läuft
 * weiter, bis „Fertig“ getippt wird, auch über Sprechpausen hinweg.
 */
class Dictation(
    private val context: Context,
    private val onDone: (String) -> Unit,
    private val onFail: (String) -> Unit,
) {
    var listening by mutableStateOf(false)
        private set
    /** Alles, was bisher erkannt wurde, mit dem gerade gesprochenen Stück am Ende. */
    var live by mutableStateOf("")
        private set

    private val done = StringBuilder()
    private var rec: SpeechRecognizer? = null
    private var onDevice = false
    private var finishing = false
    private var quiet = 0

    /** Gibt false zurück, wenn das Telefon keine Spracherkennung ohne Fenster kann. */
    fun start(): Boolean {
        val local = Build.VERSION.SDK_INT >= 31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
        if (!local && !SpeechRecognizer.isRecognitionAvailable(context)) return false
        done.clear(); live = ""; finishing = false; quiet = 0
        listening = true
        return open(local)
    }

    private fun open(local: Boolean): Boolean {
        rec?.destroy()
        onDevice = local
        rec = try {
            if (local && Build.VERSION.SDK_INT >= 31) SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
            else SpeechRecognizer.createSpeechRecognizer(context)
        } catch (_: Exception) { null }
        val r = rec ?: run { listening = false; return false }
        r.setRecognitionListener(listener)
        listen()
        return true
    }

    private fun listen() {
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, "de-DE")
            .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            .putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, context.packageName)
        try { rec?.startListening(intent) } catch (_: Exception) { end() }
    }

    /** „Fertig“: das letzte Stück noch auswerten, dann den ganzen Text abgeben. */
    fun finish() {
        if (!listening) return
        finishing = true
        rec?.stopListening()
    }

    fun cancel() {
        finishing = false
        listening = false
        rec?.destroy(); rec = null
    }

    private fun end() {
        val text = done.toString().trim()
        cancel()
        if (text.isEmpty()) onFail("Nichts verstanden") else onDone(text)
    }

    private val listener = object : RecognitionListener {
        override fun onReadyForSpeech(params: Bundle?) {}
        override fun onBeginningOfSpeech() { quiet = 0 }
        override fun onRmsChanged(rmsdB: Float) {}
        override fun onBufferReceived(buffer: ByteArray?) {}
        override fun onEndOfSpeech() {}
        override fun onEvent(eventType: Int, params: Bundle?) {}

        override fun onPartialResults(partial: Bundle?) {
            val bit = partial?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
            live = (done.toString() + " " + bit).trim()
        }

        override fun onResults(results: Bundle?) {
            val bit = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty().trim()
            if (bit.isNotEmpty()) { if (done.isNotEmpty()) done.append(' '); done.append(bit) }
            live = done.toString()
            if (finishing || !listening) end() else listen()
        }

        override fun onError(error: Int) {
            if (!listening) return
            // Deutsch fehlt auf dem Telefon: dann über den Erkennungsdienst des Systems.
            if (onDevice && (error == 12 || error == 13) && SpeechRecognizer.isRecognitionAvailable(context)) { open(false); return }
            val silence = error == SpeechRecognizer.ERROR_NO_MATCH || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT
            if (silence && !finishing && ++quiet < 4) { listen(); return }
            if (done.isEmpty() && !silence) { cancel(); onFail("Spracheingabe ging nicht (Fehler $error)"); return }
            end()
        }
    }
}
