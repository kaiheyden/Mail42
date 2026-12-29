package de.klug.browse42

import android.content.res.Configuration
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

/** Lesemodus: Artikel ohne Drumherum, mit Vorlesen. Die Ansicht ist dieselbe wie am Computer (desktop/build/lesen), nur die Stimme kommt von Android. */
class Lesen(private val b: Browser) {
    private val view by lazy { text("lesen.js") }
    private val can by lazy { text("kann.js") }
    private fun text(name: String) = b.app.assets.open(name).bufferedReader().use { it.readText() }
    private var job: Job? = null

    private fun dark() = when (b.settings.theme.value) { 1 -> false; 2 -> true; else -> b.app.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES }

    /** Hat die Seite einen Artikel? Dann erscheint das Buch in der Leiste. */
    fun check(tab: Tab, wait: Long = 0) {
        if (tab === b.active) job?.cancel()
        val j = b.scope.launch {
            delay(wait); val w = tab.web ?: return@launch; val url = tab.url
            if (!Urls.isWeb(url) || tab.reading) return@launch
            w.evaluateJavascript(can) { if (tab.web === w && tab.url == url && !tab.reading) tab.readable = it == "true" }
        }
        if (tab === b.active) job = j
    }
    fun toggle(tab: Tab) {
        val w = tab.web ?: return; if (!Urls.isWeb(tab.url) || tab.error != null) return
        val s = b.settings; val set = JSONObject().put("size", s.readSize.value).put("serif", s.readSerif.value).put("theme", s.readTheme.value.ifEmpty { if (dark()) "dunkel" else "hell" }).put("rate", s.readRate.value.toDouble())
        val host = "((p)=>({save:v=>p({save:v}),closed:()=>p({closed:1}),speak:(say,lang,rate,id)=>p({say,lang,rate,id}),quiet:()=>p({quiet:1})}))(m=>b42bruecke.postMessage(JSON.stringify({t:'lesen',...m})))"
        w.evaluateJavascript("($view)($set,$host)") { r ->
            if (tab.web !== w) return@evaluateJavascript
            tab.reading = r == "true"; if (r == "null") b.say("Auf dieser Seite finde ich keinen Artikel.")
        }
    }
    /** Nachricht der Ansicht. Die Seite könnte sie fälschen, darum gilt sie nur bei offenem Lesemodus und mit engen Grenzen. */
    fun message(tab: Tab, m: JSONObject) {
        if (!tab.reading) return
        when {
            m.has("closed") -> { tab.reading = false; hush(tab); check(tab) }
            m.has("quiet") -> hush(tab)
            m.has("say") -> if (tab === b.active) speak(tab, m.optString("say").take(1000), m.optString("lang"), m.optDouble("rate", 1.0).coerceIn(.5, 3.0).toFloat(), m.optInt("id"))
            m.has("save") -> m.optJSONObject("save")?.let { v ->
                val s = b.settings
                if (v.has("size")) s.readSize.value = v.optInt("size", 19).coerceIn(14, 32)
                if (v.has("serif")) s.readSerif.value = v.optBoolean("serif")
                if (v.optString("theme") in listOf("hell", "sepia", "dunkel")) s.readTheme.value = v.optString("theme")
                if (v.has("rate")) s.readRate.value = v.optDouble("rate", 1.0).coerceIn(.5, 3.0).toFloat()
            }
        }
    }
    /** Die Seite wechselt oder verschwindet. */
    fun gone(tab: Tab) { tab.reading = false; tab.readable = false; hush(tab) }
    /** Ein anderer Tab kommt nach vorn: anhalten, Stelle merken. */
    fun pause(tab: Tab) { if (tab.reading) { hush(tab); tab.web?.evaluateJavascript("window.__b42lesen&&__b42lesen.pause()", null) } }

    // ---------- Stimme ----------
    private var tts: TextToSpeech? = null; private var ready: Boolean? = null; private var waiting: (() -> Unit)? = null; private var speaker: Tab? = null
    private fun hush(tab: Tab) { if (speaker === tab) { speaker = null; waiting = null; runCatching { tts?.stop() } } }
    private fun answer(tab: Tab, what: String, id: Int) = b.scope.launch { if (speaker === tab) tab.web?.evaluateJavascript("window.__b42lesen&&__b42lesen.$what($id)", null) }
    private fun speak(tab: Tab, say: String, lang: String, rate: Float, id: Int) {
        speaker = tab
        val go = go@{
            val t = tts; val locale = Locale.forLanguageTag(lang.replace('_', '-'))
            if (ready != true || t == null || t.setLanguage(locale) < 0 && t.setLanguage(Locale(locale.language)) < 0) { answer(tab, "fail", id); return@go }
            t.setSpeechRate(rate)
            t.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(u: String?) = Unit
                override fun onDone(u: String?) { u?.toIntOrNull()?.let { answer(tab, "next", it) } }
                @Deprecated("Deprecated in Java") override fun onError(u: String?) { u?.toIntOrNull()?.let { answer(tab, "fail", it) } }
            })
            if (t.speak(say, TextToSpeech.QUEUE_FLUSH, null, "$id") != TextToSpeech.SUCCESS) { ready = null; tts = null; answer(tab, "fail", id) }
        }
        if (tts != null && ready != null) return go()
        waiting = go
        if (tts == null) tts = TextToSpeech(b.app) { s -> b.scope.launch { ready = s == TextToSpeech.SUCCESS; waiting?.also { waiting = null }?.invoke() } }
    }
}
