package de.klug.browse42

import java.util.concurrent.TimeUnit
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = android.app.Application::class)
class ThoughtTest {
    private val vault = object : Vault { override fun encrypt(text: String) = text.reversed().toByteArray(); override fun decrypt(data: ByteArray) = String(data).reversed() }
    private fun sse(vararg data: String) = MockResponse().setHeader("content-type", "text/event-stream").setBody(data.joinToString("") { "data: $it\n\n" })
    private fun fails(part: String, setup: Boolean = false, f: () -> Unit) { val e = runCatching(f).exceptionOrNull() as? ThoughtError ?: throw AssertionError("Kein Fehler: $part"); assertTrue(e.message, part in e.message!!); assertEquals(setup, e.setup) }

    @Test fun anbieter() {
        val s = MockWebServer().apply { start() }; val url = s.url("/").toString().trimEnd('/'); val store = Store(RuntimeEnvironment.getApplication())
        val t = Thought(store, vault, OkHttpClient(), mapOf("claude" to url, "openai" to "$url/v1", "eleven" to url))
        fails("noch nicht eingerichtet", true) { t.ask(listOf(Msg("user", "Hallo"))) }; fails("Schlüssel eintragen") { t.connect(Thought.Provider.CLAUDE) }
        s.enqueue(MockResponse().setResponseCode(401).setBody("""{"type":"error","error":{"type":"authentication_error","message":"invalid key"}}""")); fails("abgelehnt. invalid key", true) { t.connect(Thought.Provider.CLAUDE, "falsch") }; assertFalse(t.ready); s.takeRequest()
        s.enqueue(MockResponse().setBody("""{"data":[{"id":"claude-haiku-5-5"},{"id":"claude-opus-5-6"}]}""")); t.connect(Thought.Provider.CLAUDE, " richtig "); assertTrue(t.ready); assertEquals("Claude · claude-opus-5-6", t.source)
        assertFalse("Der Schlüssel darf nicht lesbar gespeichert sein", "richtig" in store.kv("ai.key.claude")!!)
        s.takeRequest().let { assertEquals("/v1/models?limit=100", it.path); assertEquals("Bearer richtig", it.getHeader("authorization")) }
        val seen = mutableListOf<String>()
        s.enqueue(sse("""{"type":"message_start","message":{}}""", """{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hm"}}""", """{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Zwei"}}""", """{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"undvierzig"}}""", """{"type":"message_delta","delta":{"stop_reason":"end_turn"}}""", """{"type":"message_stop"}"""))
        assertEquals("Zweiundvierzig", t.ask(listOf(Msg("user", "Sinn?"))) { seen += it }); assertEquals(listOf("Zwei", "Zweiundvierzig"), seen)
        s.takeRequest().let { val b = JSONObject(it.body.readUtf8()); assertEquals("low", b.getJSONObject("output_config").getString("effort")); assertEquals("default", b.getString("fallbacks")); assertEquals("server-side-fallback-2026-07-01", it.getHeader("anthropic-beta")); assertEquals("2026-10-21", it.getHeader("anthropic-version")); assertEquals("Sinn?", b.getJSONArray("messages").getJSONObject(0).getString("content")) }
        s.enqueue(sse("""{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Zwei"}}""")); fails("nicht erreichbar") { t.ask(listOf(Msg("user", "x"))) }; s.takeRequest()
        s.enqueue(sse("""{"type":"message_delta","delta":{"stop_reason":"refusal"}}""", """{"type":"message_stop"}""")); fails("nicht antworten") { t.ask(listOf(Msg("user", "x"))) }; s.takeRequest()
        s.enqueue(sse("""{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}""")); fails("Fehler 500). Overloaded") { t.ask(listOf(Msg("user", "x"))) }; s.takeRequest()

        s.enqueue(MockResponse().setBody("""{"data":[{"id":"gpt-9"},{"id":"gpt-10.1"},{"id":"gpt-10.1-mini"},{"id":"gpt-4o-mini-tts"}]}""")); assertEquals(listOf("gpt-10.1", "gpt-10.1-mini", "gpt-9"), t.connect(Thought.Provider.OPENAI, "o")); assertEquals("gpt-10.1", t.model(Thought.Provider.OPENAI)); s.takeRequest()
        s.enqueue(sse("""{"choices":[{"delta":{"content":"<think>hm"}}]}""", """{"choices":[{"delta":{"content":"</think>Ja"}}]}""", """{"choices":[{"delta":{},"finish_reason":"length"}]}""", "[DONE]")); assertTrue(t.ask(listOf(Msg("user", "x"))).startsWith("Ja\n\n(Die Antwort ist hier zu Ende"))
        s.takeRequest().let { assertEquals("/v1/chat/completions", it.path); assertEquals("system", JSONObject(it.body.readUtf8()).getJSONArray("messages").getJSONObject(0).getString("role")) }

        // Anhalten mitten in der Antwort
        s.enqueue(sse("""{"choices":[{"delta":{"content":"Anfang"}}]}""", "x".repeat(4000), "[DONE]").throttleBody(80, 500, TimeUnit.MILLISECONDS)); val e = runCatching { t.ask(listOf(Msg("user", "x"))) { t.stop() } }.exceptionOrNull() as ThoughtError; assertTrue(e.aborted); s.takeRequest()
        assertEquals(null, t.speech("Hallo")); t.setKey("eleven", "e"); t.voice = Thought.Voice.ELEVEN; s.enqueue(MockResponse().setBody("mp3")); assertEquals("mp3", String(t.speech("Hallo")!!)); assertEquals("e", s.takeRequest().getHeader("xi-api-key"))
        fails("http://") { t.connect(Thought.Provider.OWN, "", "192.168.1.20") }; s.enqueue(MockResponse().setBody("<html>")); fails("keine KI") { t.connect(Thought.Provider.OWN, "", "$url/x") }; assertEquals("", t.ownUrl); assertEquals(Thought.Provider.OPENAI, t.provider)
        t.forget(Thought.Provider.OPENAI); assertFalse(t.ready); s.shutdown()
    }
    @Test fun texte() {
        val p = PageText("Titel \"x\" <b>", "https://a.example/", "Inhalt")
        assertEquals("<seite titel=\"Titel  x   b \" adresse=\"https://a.example/\">\nInhalt\n</seite>\n\nFrage", Thought.compose("Frage", p, null)); assertEquals("Frage", Thought.compose("Frage", null, null)); assertTrue("nur der Anfang" in Thought.compose("F", PageText("", "", "x".repeat(Thought.MAX + 1)), null))
        assertEquals("Punkt eins. Fett und link.", Thought.speakable("- Punkt eins\n\n**Fett** und link https://x.example/y")); assertTrue(Thought.speakable("Satz eins. ".repeat(400)).length <= 1800)
        val b = blocks("Hallo **du**\nzweite\n\n- eins\n2. zwei\n## Kopf\n```js\na\n  b\n```\nEnde"); assertEquals("TEXT ITEM ITEM TITLE CODE TEXT", b.joinToString(" ") { it.kind.name }); assertEquals("Hallo **du**\nzweite", b[0].text); assertEquals("•2.", b[1].mark + b[2].mark); assertEquals("a\n  b", b[4].text)
    }
}
