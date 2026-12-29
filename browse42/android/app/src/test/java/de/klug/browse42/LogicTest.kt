package de.klug.browse42

import org.junit.Assert.*
import org.junit.Test

class LogicTest {
    @Test fun adressenWerdenGeoeffnetAllesAndereGesucht() {
        val open = mapOf("heise.de" to "https://heise.de/", "www.bbc.co.uk/news" to "https://www.bbc.co.uk/news", "192.168.178.1" to "http://192.168.178.1/", "192.168.1.5:8080/x" to "http://192.168.1.5:8080/x",
            "fritz.box" to "http://fritz.box/", "localhost:3000" to "http://localhost:3000/", "http://a.de/x" to "http://a.de/x", "müller.de" to "https://xn--mller-kva.de/", " heise.de " to "https://heise.de/")
        for ((i, u) in open) assertEquals(i, u, Urls.resolve(i, Engine.GOOGLE)!!.url)
        for (i in listOf("wetter", "wie spät ist es", "node.js", "kai@example.de", "1.5", "javascript:alert(1)", "data:text/html,x", "site:heise.de ssd", "C++")) assertTrue(i, Urls.resolve(i, Engine.GOOGLE)!!.search)
        assertNull(Urls.resolve("  ", Engine.GOOGLE))
        assertTrue(Urls.resolve("heise.de", Engine.GOOGLE)!!.guessed); assertFalse(Urls.resolve("https://heise.de", Engine.GOOGLE)!!.guessed)
    }
    @Test fun lesbareAdressen() {
        assertEquals("heise.de", Urls.pretty("https://www.heise.de/")); assertEquals("http://heise.de/a", Urls.pretty("http://heise.de/a"))
        assertEquals("de.wikipedia.org/wiki/München", Urls.pretty("https://de.wikipedia.org/wiki/M%C3%BCnchen"))
        assertFalse(Urls.pretty("https://a.de/%E2%80%AEgpj").contains('\u202e'))
        assertEquals("müller.de", Urls.pretty("https://xn--mller-kva.de/")); assertTrue(Urls.pretty("https://xn--80ak6aa92e.com/").startsWith("xn--"))
        assertNotEquals(Urls.site("https://eins.github.io"), Urls.site("https://zwei.github.io")); assertEquals("example.co.uk", Urls.site("https://a.b.example.co.uk/"))
    }
    @Test fun googlePasswortdatei() {
        val r = Csv.passwords("\uFEFFname,url,username,password,note\r\nheise,https://www.heise.de/sso/login,kai,\"a,b\"\"c\",\r\nApp,android://abc@com.x/,kai,x,\r\nzwei,https://b.de/,,ä ö,\"eins\nzwei\"\r\n")
        assertEquals(1, r.skipped)
        assertEquals(listOf(Login("https://www.heise.de", "kai", "a,b\"c"), Login("https://b.de", "", "ä ö", "eins\nzwei")), r.logins)
        assertFalse(Csv.passwords("a,b\n1,2").valid)
    }
    @Test fun passwoerterNurFuerDieRichtigeSeite() {
        val all = listOf(Entry(1, "https://www.bank.de", "kai", 1), Entry(2, "https://eins.github.io", "kai", 1), Entry(3, "http://192.168.1.1", "admin", 1))
        fun n(u: String) = Passwords.matching(all, u)
        assertEquals(1, n("https://bank.de/login").size); assertTrue(n("https://login.bank.de/")[0].other)
        for (u in listOf("http://bank.de/", "https://bank.de.evil.com/", "https://zwei.github.io/", "http://192.168.1.2/")) assertTrue(u, n(u).isEmpty())
        assertEquals(1, n("http://192.168.1.1/x").size)
    }
    @Test fun filterregeln() {
        val f = AdFilter.load("""
            ||ads.example.com^
            ||cdn.net/banner/*/img^${'$'}image,third-party
            /adframe.${'$'}subdocument
            -werbung-300x
            |https://exakt.de/a.js|
            ||nur.de^${'$'}domain=seite.de|~sub.seite.de
            @@||ads.example.com/erlaubt.js
            seite.de##.werbung
            seite.de,andere.de###kasten
            sub.seite.de#@#.werbung
            ##.egal
            ||weg.de^${'$'}popup
        """.trimIndent().reader().buffered())
        val p = "https://www.seite.de/x"; fun b(u: String, page: String = p, t: Int = AdFilter.SCRIPT) = f.blocks(u, page, t)
        assertTrue(b("https://ads.example.com/x.js")); assertTrue(b("https://a.ads.example.com/x")); assertFalse(b("https://badads.example.com/")); assertFalse(b("https://ads.example.com/erlaubt.js"))
        assertTrue(b("https://cdn.net/banner/5/img?x", t = AdFilter.IMAGE)); assertFalse(b("https://cdn.net/banner/5/img?x")); assertFalse(b("https://cdn.net/banner/5/img", "https://cdn.net/", AdFilter.IMAGE))
        assertTrue(b("https://x.de/adframe.html", t = AdFilter.FRAME)); assertTrue(b("https://x.de/a-werbung-300x250.gif")); assertTrue(b("https://exakt.de/a.js")); assertFalse(b("https://exakt.de/a.js?1"))
        assertTrue(b("https://nur.de/")); assertFalse(b("https://nur.de/", "https://sub.seite.de/")); assertFalse(b("https://nur.de/", "https://fremd.de/")); assertFalse(b("https://weg.de/"))
        assertTrue(f.css(p).contains(".werbung{")); assertTrue(f.css("https://andere.de").contains("#kasten{")); assertFalse(f.css("https://sub.seite.de").contains(".werbung{")); assertFalse(f.css(p).contains("egal"))
    }
    @Test fun echteListeSchnellUndOhneFehlgriffe() {
        val gz = java.io.File("src/main/assets/filter.bin"); val t0 = System.nanoTime()
        val f = AdFilter.load(java.util.zip.GZIPInputStream(gz.inputStream()).bufferedReader()); val load = (System.nanoTime() - t0) / 1_000_000
        val page = "https://www.heise.de/"
        for (u in listOf("https://securepubads.g.doubleclick.net/tag/js/gpt.js", "https://www.google-analytics.com/analytics.js", "https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js")) assertTrue(u, f.blocks(u, page, AdFilter.typeOf(u, "*/*")))
        for (u in listOf("https://www.heise.de/assets/main.js", "https://fonts.gstatic.com/s/inter.woff2", "https://de.wikipedia.org/w/load.php?x=1", "https://accounts.google.com/gsi/client", "https://i.ytimg.com/vi/a/hq.jpg")) assertFalse(u, f.blocks(u, page, AdFilter.typeOf(u, "*/*")))
        assertTrue(f.blocks("http://localhost:5000/ads/cbr.js", "http://localhost:5000/werbung", AdFilter.SCRIPT))
        val t1 = System.nanoTime(); repeat(2000) { f.blocks("https://www.heise.de/assets/akwa/v$it/js/main.min.js?id=abc$it", page, AdFilter.SCRIPT) }
        println("Regeln ${f.size}, laden $load ms, je Anfrage ${(System.nanoTime() - t1) / 2_000_000} µs, ohne Schlüsselwort ${f.javaClass}")
    }

    @Test fun entwurfOrdner() {
        fun f(vararg l: String) = Mail.draftsFolder(l.map { it to null })
        assertEquals("INBOX.Drafts", f("* LIST () \".\" INBOX", "* LIST () \".\" INBOX.Drafts")); assertEquals("[Gmail]/Entw&APw-rfe", f("* LIST () \"/\" Drafts", "* LIST (\\Drafts) \"/\" \"[Gmail]/Entw&APw-rfe\"")); assertEquals(null, f("* LIST () \"/\" Archiv"))
        assertEquals("a Bcc: x@y.z", Mail.word("a\r\nBcc: x@y.z"))
    }
    @Test fun keksRegeln() {
        val f = java.io.File("src/main/assets"); val k = Kekse(java.io.File(f, "kekse.js").readText(), java.io.File(f, "regeln.txt").readText()); assertTrue("Regeln ${k.count}", k.count > 1000)
        val a = k.page("https://example.org/"); assertTrue(a.endsWith("hidden:r.hidden}))})")); assertTrue("rules:[]" in a)
        assertTrue("deezer" in k.page("https://www.deezer.com/de/")); assertTrue(a.length < 700_000)
    }
    @Test fun nachrichtVomRechnerIstLesbar() {
        val raw = javaClass.getResource("/vom-rechner.txt")!!.readBytes(); val key = Sealed.key("abcd efgh jklm npqr stuv wxyz")
        val m = Sealed.unseal(key, raw)!!; assertEquals("geraet-1234", m.dev); assertEquals("https://ü.example/", m.data!!.getJSONArray("events").getJSONObject(0).getString("u"))
        assertEquals(null, Sealed.unseal(Sealed.key(Sealed.newCode()), raw)!!.data)
        val own = Sealed.unseal(key, Sealed.seal(key, "handy-5678", "state", org.json.JSONObject().put("name", "Händy")))!!; assertEquals("Händy", own.data!!.getString("name")); assertEquals(29, Sealed.newCode().length)
    }
    /** Nur wenn ein Postfach zum Prüfen bereitsteht (IMAP_TEST=Port). */
    @Test fun postfach() {
        val port = System.getenv("IMAP_TEST")?.toInt() ?: return
        val trust = javax.net.ssl.SSLContext.getInstance("TLS").apply { init(null, arrayOf(object : javax.net.ssl.X509TrustManager { override fun checkClientTrusted(c: Array<java.security.cert.X509Certificate>, a: String) = Unit; override fun checkServerTrusted(c: Array<java.security.cert.X509Certificate>, a: String) = Unit; override fun getAcceptedIssuers() = emptyArray<java.security.cert.X509Certificate>() }), null) }.socketFactory
        fun client() = Imap("127.0.0.1", port, "kai@example.com", "geheim", trust).apply { connect(); login(); open("Browse42") }
        val a = client(); val b = client(); a.remove(a.fetch("1:*").map { it.uid }); val key = Sealed.key("A".repeat(24))
        val t0 = System.nanoTime(); val waiter = Thread { b.idle(20000) }.apply { start() }; Thread.sleep(400)
        a.append(Sealed.seal(key, "handy-5678", "state", org.json.JSONObject().put("name", "x".repeat(200000)))); waiter.join(8000); assertTrue("Warten endet, sobald etwas ankommt", !waiter.isAlive && System.nanoTime() - t0 < 6e9)
        val got = b.fetch("1:*"); assertEquals(1, got.size); assertEquals(200000, Sealed.unseal(key, got[0].raw)!!.data!!.getString("name").length); assertEquals("handy-5678", b.heads().single().second)
        val w2 = Thread { b.idle(20000) }.apply { start() }; Thread.sleep(300); b.poke(); w2.join(4000); assertTrue("Anstoßen beendet das Warten", !w2.isAlive); b.idle(700); b.remove(got.map { it.uid }); assertEquals(0, b.fetch("1:*").size); a.close(); b.close()
    }
    @Test fun passwortCheck() {
        for (p in listOf("kurz1", "12345678901", "aaaaaaaaaaaa", "Passwort2024", "hundkatze")) assertTrue(p, Check.weak(p))
        val good = "x7Kp2m-Qw9rTz-Lh4vBn"; val bad = "Zx9-lange-geleakte-Zeile"; assertTrue(!Check.weak(good))
        val h = java.security.MessageDigest.getInstance("SHA-1").digest(bad.toByteArray()).joinToString("") { "%02X".format(it) }; val asked = mutableListOf<String>()
        val all = listOf("https://a.example" to good, "https://www.b.example" to bad, "https://c.example" to bad, "https://x.a.example" to good).mapIndexed { i, (o, p) -> Entry(i.toLong(), o, "", 0) to p }
        val r = Check.run(all) { asked += it; if (it == h.take(5)) "0000:1\r\n${h.drop(5)}:42" else "FFFF:0" }
        assertEquals(listOf(1L, 2L), r.found.map { it.first.id }); assertEquals(listOf(Check.Why.LEAK, Check.Why.TWICE), r.found[0].second); assertTrue(asked.size == 2 && asked.all { it.length == 5 })
        assertTrue(Check.run(all) { error("kein Netz") }.offline)
    }
    @Test fun codesAusMails() {
        for ((t, c) in listOf("Dein Code lautet 482913. Er gilt bis 2026." to "482913", "Ihr Bestätigungscode: 123 456" to "123456", "G-771204 is your Google verification code" to "771204", "Use code AB3K9Z to sign in" to "AB3K9Z", "Rechnung 4711889 über 1234,50 € vom 12.03.2026" to "", "PIN 4821" to "4821", "https://x.example/code/123456" to "")) assertEquals(t, c, MailCode.codeIn(t))
        val now = System.currentTimeMillis(); fun mail(head: String, body: String, age: Long = 1) = listOf(MailCode.Letter(now - age * 60_000, String("From: Dienst <x@mail.bank.example>\r\n$head\r\n\r\n$body".toByteArray(), Charsets.ISO_8859_1)))
        val m = mail("Subject: Hallo", "Ihr Code: 482913"); assertEquals("482913", MailCode.pick(m, "https://www.bank.example/login")!!.code)
        MailCode.pick(m, "https://bank-example.test/")!!.let { assertEquals(null, it.code); assertEquals("mail.bank.example", it.from) }; assertEquals(null, MailCode.pick(mail("Subject: x", "Code 482913", 16), "https://bank.example/"))
        assertTrue(MailCode.belongs("accountprotection.microsoft.com", "https://login.live.com/")); assertTrue(!MailCode.belongs("a.github.io", "https://b.github.io/")); assertTrue(!MailCode.belongs("com", "https://x.com/"))
        val html = java.util.Base64.getMimeEncoder().encodeToString("<style>.a{width:600000px}</style><p>Code</p><b>551290</b>".toByteArray())
        assertEquals("778899", MailCode.pick(mail("Subject: =?utf-8?B?R3LDvMOfZQ==?=\r\nContent-Type: multipart/alternative; boundary=\"g\"", "--g\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\nBest=C3=A4tigungscode: 77=\r\n8899\r\n--g\r\nContent-Type: text/html\r\nContent-Transfer-Encoding: base64\r\n\r\n$html\r\n--g--"), "https://bank.example/")!!.code)
        assertEquals("551290", MailCode.pick(mail("Subject: x\r\nContent-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: base64", html), "https://bank.example/")!!.code)
    }
}
