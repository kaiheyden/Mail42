package de.klug.mail42

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.io.File
import java.util.Locale

/**
 * Spricht für Deep Thought: MP3 der natürlichen Stimme (OpenAI/ElevenLabs, kommt vom Kern) oder,
 * ohne Schlüssel, die eingebaute deutsche Stimme des Geräts. Immer nur eine Sache auf einmal.
 */
object Voice {
    private var player: MediaPlayer? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var pending: Pair<String, () -> Unit>? = null

    fun stop() {
        runCatching { player?.stop() }
        runCatching { player?.release() }
        player = null
        runCatching { tts?.stop() }
    }

    /** MP3 abspielen. `onDone` läuft, wenn fertig gesprochen ist (auch bei Fehlern). */
    fun play(context: Context, mp3: ByteArray, onDone: () -> Unit) {
        stop()
        runCatching {
            val file = File(context.cacheDir, "stimme.mp3").apply { writeBytes(mp3) }
            player = MediaPlayer().apply {
                setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANT).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                setDataSource(file.absolutePath)
                setOnCompletionListener { onDone() }
                setOnErrorListener { _, _, _ -> onDone(); true }
                prepare()
                start()
            }
        }.onFailure { onDone() }
    }

    /** Mit der eingebauten Stimme des Geräts sprechen (Deutsch). */
    fun system(context: Context, text: String, onDone: () -> Unit) {
        stop()
        val engine = tts
        if (engine != null && ttsReady) {
            say(engine, text, onDone)
            return
        }
        pending = text to onDone
        if (engine == null) {
            tts = TextToSpeech(context.applicationContext) { status ->
                ttsReady = status == TextToSpeech.SUCCESS
                val t = tts
                if (ttsReady && t != null) {
                    t.language = Locale.GERMANY
                    pending?.let { (txt, done) -> say(t, txt, done) }
                } else {
                    pending?.second?.invoke()
                }
                pending = null
            }
        }
    }

    private fun say(engine: TextToSpeech, text: String, onDone: () -> Unit) {
        engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {}
            override fun onDone(utteranceId: String?) { onDone() }
            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) { onDone() }
        })
        engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "bt")
    }
}
