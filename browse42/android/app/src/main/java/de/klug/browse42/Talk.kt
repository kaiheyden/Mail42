package de.klug.browse42

import android.media.MediaDataSource
import android.media.MediaPlayer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import org.json.JSONTokener

class Turn(val me: Boolean, text: String) { var text by mutableStateOf(text); var note by mutableStateOf(""); var content: String? = null; var mark: String? = null }

/** Das Gespräch mit Deep Thought. Liegt nur im Speicher und endet mit der App. Alles läuft im Hauptthread, das Netz daneben. */
class Talk(private val b: Browser, val ai: Thought) {
    val turns = mutableStateListOf<Turn>()
    var busy by mutableStateOf(false); private set
    var error by mutableStateOf<ThoughtError?>(null)
    var withPage by mutableStateOf(true)
    var selection by mutableStateOf<String?>(null)
    var draft by mutableStateOf("")
    var setup by mutableStateOf(false)
    /** Zählt hoch, wenn sich Anbieter, Modell oder Stimme ändern. */
    var version by mutableStateOf(0)
    var speaking by mutableStateOf(false); private set
    /** Gespräch mit der Stimme: nach jeder Antwort hört Deep Thought wieder zu. */
    var talking by mutableStateOf(false)
    var listenAgain by mutableStateOf(0); private set
    private var job: Job? = null

    val page get() = b.active?.takeIf { Urls.isWeb(it.url) && it.error == null && !it.crashed }
    fun open(selected: String? = null) { if (selected != null) selection = selected.trim().take(Thought.MAX).ifEmpty { null }; setup = !ai.ready; b.screen = Screen.THOUGHT }

    private suspend fun readPage(t: Tab): PageText? {
        val w = t.web ?: return null
        val raw = withTimeoutOrNull(5000) { suspendCancellableCoroutine<String?> { c -> w.evaluateJavascript(Thought.READ_PAGE) { if (c.isActive) c.resumeWith(Result.success(it)) } } } ?: return null
        return runCatching { (JSONTokener(raw).nextValue() as JSONObject).let { PageText(it.optString("title"), it.optString("url"), it.optString("text"), it.optBoolean("pdf")) } }.getOrNull()
    }
    fun ask(text: String, needPage: Boolean = false) {
        val question = text.trim().take(20000); if (question.isEmpty() || busy) return
        quiet(); busy = true; error = null; val before = turns.size; val selected = selection; val mine = Turn(true, question); turns += mine; var reply: Turn? = null
        job = b.scope.launch {
            val me = coroutineContext[Job]
            try {
                var p: PageText? = null; val tab = page
                if ((withPage || needPage) && tab != null && selected == null) {
                    p = readPage(tab)
                    if (p?.pdf == true) throw ThoughtError("PDF-Dateien kann ich noch nicht lesen. Markiere den Text und frag mich dazu.")
                    if (needPage && p?.text.isNullOrEmpty()) throw ThoughtError("Auf dieser Seite finde ich keinen Text.")
                }
                if (p?.text?.isEmpty() == true) p = null
                mine.note = if (selected != null) "Zur markierten Stelle" else p?.let { it.title.ifBlank { Urls.pretty(it.url) } } ?: ""
                // Dieselbe Seite nicht bei jeder Frage noch einmal schicken.
                mine.mark = p?.let { "${it.url}\n${it.text.length} ${it.text.hashCode()}" }
                mine.content = Thought.compose(question, if (turns.take(before).any { it.mark != null && it.mark == mine.mark }) null else p, selected)
                selection = null
                val send = turns.map { Msg(if (it.me) "user" else "assistant", it.content ?: it.text) }
                val r = Turn(false, "").also { reply = it }; turns += r
                var last = 0L
                val done = withContext(Dispatchers.IO) { ai.ask(send) { t -> val now = System.nanoTime(); if (now - last > 50_000_000) { last = now; b.scope.launch { if (busy && job === me) r.text = t } } } }
                busy = false; r.text = done
                if (ai.readAloud || talking) speak(done)
            } catch (e: Exception) {
                if (job !== me) return@launch // Inzwischen läuft ein neues Gespräch
                val x = e as? ThoughtError ?: ThoughtError("Das hat nicht geklappt. Bitte noch einmal versuchen.")
                val r = reply
                if (x.aborted && r != null && r.text.isNotEmpty()) r.text += " …" // Angefangene Antwort stehen lassen
                else { while (turns.size > before) turns.removeAt(turns.lastIndex); if (draft.isEmpty()) draft = question; if (selected != null) selection = selected }
                if (!x.aborted) error = x; talking = false
            }
            if (job === me) busy = false
        }
    }
    fun stop() { talking = false; ai.stop() }
    fun clear() { quiet(); val j = job; job = null; ai.stop(); j?.cancel(); busy = false; talking = false; turns.clear(); error = null; selection = null }

    // ---------- Vorlesen ----------
    private var run = 0; private var player: MediaPlayer? = null; private var tts: TextToSpeech? = null; private var ttsReady: Boolean? = null
    fun quiet() { run++; speaking = false; runCatching { player?.release() }; player = null; runCatching { tts?.stop() } }
    private fun finished(mine: Int) { if (mine != run) return; quiet(); if (talking) listenAgain++ }
    fun speak(text: String) {
        quiet(); val say = Thought.speakable(text); if (say.isEmpty()) return; val mine = run; speaking = true
        b.scope.launch {
            val mp3 = try { withContext(Dispatchers.IO) { ai.speech(say) } } catch (e: Exception) { if (mine == run) { quiet(); talking = false; error = e as? ThoughtError ?: ThoughtError("Das Vorlesen hat nicht geklappt.") }; return@launch }
            if (mine != run) return@launch
            if (mp3 != null) runCatching {
                player = MediaPlayer().apply {
                    setDataSource(object : MediaDataSource() { override fun getSize() = mp3.size.toLong(); override fun close() = Unit
                        override fun readAt(at: Long, into: ByteArray, offset: Int, size: Int): Int { if (at >= mp3.size) return -1; val n = minOf(size, mp3.size - at.toInt()); mp3.copyInto(into, offset, at.toInt(), at.toInt() + n); return n } })
                    setOnPreparedListener { it.start() }; setOnCompletionListener { finished(mine) }; setOnErrorListener { _, _, _ -> finished(mine); true }; prepareAsync()
                }
            }.onFailure { finished(mine) } else device(say, mine)
        }
    }
    private suspend fun device(say: String, mine: Int) {
        if (ttsReady != true) ttsReady = withTimeoutOrNull(8000) { suspendCancellableCoroutine { c -> tts = TextToSpeech(b.app) { s -> if (c.isActive) c.resumeWith(Result.success(s == TextToSpeech.SUCCESS)) } } } ?: false
        if (mine != run) return
        val t = tts
        if (ttsReady != true || t == null || t.setLanguage(Locale.GERMANY) < 0) { quiet(); talking = false; error = ThoughtError("Dein Handy hat keine deutsche Stimme. Du kannst sie in den Android-Einstellungen unter „Text-in-Sprache“ laden."); return }
        // Satzweise, weil Android zu lange Texte ablehnt.
        val parts = Regex("[^.!?…]+[.!?…]*\\s*").findAll(say).map { it.value }.toList().ifEmpty { listOf(say) }
        t.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            private fun end(id: String?) { if (id == "$mine-${parts.lastIndex}") b.scope.launch { finished(mine) } }
            override fun onStart(id: String?) = Unit; override fun onDone(id: String?) = end(id)
            @Deprecated("Deprecated in Java") override fun onError(id: String?) { b.scope.launch { finished(mine) } }
        })
        parts.forEachIndexed { i, s -> t.speak(s, if (i == 0) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD, null, "$mine-$i") }
    }
}
