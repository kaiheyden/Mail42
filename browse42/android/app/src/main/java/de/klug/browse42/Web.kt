package de.klug.browse42

import android.annotation.SuppressLint
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.net.http.SslError
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.GeolocationPermissions
import android.webkit.HttpAuthHandler
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.ProfileStore
import androidx.webkit.UserAgentMetadata
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import org.json.JSONObject

/** Verbindet Tabs mit dem Chromium des Handys (Android System WebView). */
object Web {
    /** Braucht ein Fenster für Auswahllisten und Dialoge der Seiten; setzt die Activity. */
    var activity: MainActivity? = null
    private var privateProfile: String? = null
    val privateSupported get() = WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)
    private val script by lazy { App.browser.app.assets.open("seite.js").bufferedReader().readText() }
    private val frames by lazy { Kekse.frames(App.browser.app.assets) }

    /** Reste privater Sitzungen vom letzten Mal entfernen (geht erst nach einem Neustart der App ganz). */
    fun cleanProfiles() { if (privateSupported) runCatching { ProfileStore.getInstance().apply { allProfileNames.filter { it.startsWith("privat") }.forEach { runCatching { deleteProfile(it) } } } } }
    fun endPrivate() {
        val name = privateProfile ?: return; privateProfile = null
        runCatching { ProfileStore.getInstance().getProfile(name)?.apply { cookieManager.removeAllCookies(null); webStorage.deleteAllData(); geolocationPermissions.clearAll() } }
    }
    private fun profile(tab: Tab) = if (tab.isPrivate) privateProfile else if (tab.space == Raum.KLUG) KLUG else null
    fun cookies(tab: Tab): CookieManager = profile(tab)?.let { n -> runCatching { ProfileStore.getInstance().getProfile(n)!!.cookieManager }.getOrNull() } ?: CookieManager.getInstance()
    private const val KLUG = "raum-klug"
    /** Für ein Profil, das es noch nicht gibt, liefert Android keine Null, sondern eine leere Hülle, die beim Benutzen abstürzt. */
    private fun klug() = if (privateSupported) runCatching { ProfileStore.getInstance().run { if (KLUG in allProfileNames) getProfile(KLUG) else null } }.getOrNull() else null
    fun clearKlug() { runCatching { klug()?.apply { cookieManager.removeAllCookies(null); cookieManager.flush(); webStorage.deleteAllData() } } }
    fun flush() { CookieManager.getInstance().flush(); runCatching { klug()?.cookieManager?.flush() } }

    fun wake(b: Browser, tab: Tab) {
        val w = create(b, tab) ?: return
        val state = tab.state; tab.state = null
        if (state == null || w.restoreState(state) == null) w.loadUrl(tab.url)
    }

    fun agent(w: WebView, desktop: Boolean): String {
        // Die Zusätze „; wv“ und „Version/4.0“ verraten eine eingebettete Ansicht. Google verweigert damit die Anmeldung.
        val base = WebSettings.getDefaultUserAgent(w.context).replace("; wv)", ")").replace(Regex("Version/\\d+\\.\\d+ "), "")
        return if (desktop) base.replace(Regex("\\(Linux; Android[^)]*\\)"), "(X11; Linux x86_64)").replace(" Mobile ", " ") else base
    }
    fun applyAgent(w: WebView, desktop: Boolean) {
        w.settings.userAgentString = agent(w, desktop)
        if (WebViewFeature.isFeatureSupported(WebViewFeature.USER_AGENT_METADATA)) runCatching {
            val full = Regex("Chrome/([\\d.]+)").find(w.settings.userAgentString)?.groupValues?.get(1) ?: return
            val major = full.substringBefore('.')
            fun brand(n: String, m: String, f: String) = UserAgentMetadata.BrandVersion.Builder().setBrand(n).setMajorVersion(m).setFullVersion(f).build()
            WebSettingsCompat.setUserAgentMetadata(w.settings, UserAgentMetadata.Builder(WebSettingsCompat.getUserAgentMetadata(w.settings))
                .setBrandVersionList(listOf(brand("Chromium", major, full), brand("Not A(Brand", "24", "24.0.0.0"))).setFullVersion(full).setMobile(!desktop).apply { if (desktop) setPlatform("Linux") }.build())
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun create(b: Browser, tab: Tab): WebView? {
        val a = activity ?: return null
        if (tab.group != Raum.PRIVAT && !privateSupported) { b.say("${if (tab.isPrivate) "Inkognito-Tabs brauchen" else "Der Bereich Klug braucht"} eine neuere Android-WebView aus dem Play Store."); return null }
        val far = 90 * a.resources.displayMetrics.density
        val w = PageView(a, { tab.pull = (it / far).coerceAtMost(1.3f) }) { if (it > far) b.reload(tab); tab.pull = 0f }
        if (tab.isPrivate) {
            val name = privateProfile ?: "privat-${System.currentTimeMillis()}".also { privateProfile = it; ProfileStore.getInstance().getOrCreateProfile(it) }
            WebViewCompat.setProfile(w, name)
        }
        if (!tab.isPrivate && tab.space == Raum.KLUG) { ProfileStore.getInstance().getOrCreateProfile(KLUG); WebViewCompat.setProfile(w, KLUG) }
        w.layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        w.isVerticalScrollBarEnabled = true; w.isHorizontalScrollBarEnabled = false
        w.settings.apply {
            javaScriptEnabled = true; domStorageEnabled = true; setSupportMultipleWindows(true); javaScriptCanOpenWindowsAutomatically = false
            useWideViewPort = true; loadWithOverviewMode = true; builtInZoomControls = true; displayZoomControls = false; setSupportZoom(true)
            allowFileAccess = false; allowContentAccess = false; mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            mediaPlaybackRequiresUserGesture = true; textZoom = b.settings.textZoom.value; safeBrowsingEnabled = true
            if (tab.isPrivate) cacheMode = WebSettings.LOAD_DEFAULT
        }
        applyAgent(w, tab.desktop)
        cookies(tab).setAcceptThirdPartyCookies(w, true)
        if (WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) && WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            WebViewCompat.addWebMessageListener(w, "b42bruecke", setOf("*")) { _, message, origin, main, reply ->
                // Die Herkunft nennt Chromium, nicht die Seite.
                if (main && Urls.isWeb(origin.toString())) runCatching { b.message(tab, "$origin/", JSONObject(message.data ?: "{}"), reply) }
            }
            WebViewCompat.addDocumentStartJavaScript(w, script, setOf("*")); if (b.settings.cookieBanner.value) WebViewCompat.addDocumentStartJavaScript(w, frames, setOf("*"))
        }
        w.webViewClient = Client(b, tab); w.webChromeClient = Chrome(b, tab)
        w.setFindListener { n, of, _ -> if (tab === b.active) b.found = (if (of == 0) 0 else n + 1) to of }
        w.setDownloadListener { url, agent, disposition, mime, _ ->
            if (url.startsWith("blob:")) Downloads.askBlob(tab, w, url, android.webkit.URLUtil.guessFileName(url, disposition, mime))
            else Downloads.start(b, tab, url, agent, disposition, mime)
            // Ein Tab, der nur für den Download aufging, schließt sich wieder.
            if (tab.opener != null && !w.canGoBack() && w.url.isNullOrEmpty()) w.post { b.close(tab) }
        }
        w.setOnLongClickListener { longPress(b, w) }
        tab.web = w; tab.pageUrl = tab.url; tab.shield = b.shieldOn(tab.url)
        return w
    }

    private fun longPress(b: Browser, w: WebView): Boolean {
        val hit = w.hitTestResult
        val image = if (hit.type == WebView.HitTestResult.IMAGE_TYPE || hit.type == WebView.HitTestResult.SRC_IMAGE_ANCHOR_TYPE) hit.extra else null
        when (hit.type) {
            WebView.HitTestResult.SRC_ANCHOR_TYPE -> hit.extra?.let { b.ask(Ask.Link(it, null)) }
            WebView.HitTestResult.IMAGE_TYPE -> b.ask(Ask.Link(null, image))
            WebView.HitTestResult.SRC_IMAGE_ANCHOR_TYPE -> w.requestFocusNodeHref(Handler(Looper.getMainLooper()) { m -> b.ask(Ask.Link(m.data.getString("url"), image)); true }.obtainMessage())
            else -> return false
        }
        return true
    }

    private class Client(val b: Browser, val tab: Tab) : WebViewClient() {
        private val main = Handler(Looper.getMainLooper())
        private var failed: String? = null

        override fun shouldInterceptRequest(view: WebView, r: WebResourceRequest): WebResourceResponse? {
            if (r.isForMainFrame) {
                // Die erste Anfrage eines neuen Fensters trägt noch die Kennung einer eingebetteten Ansicht, dann sperrt zum Beispiel
                // Google die Anmeldung. Sie geht gar nicht erst hinaus, sondern gleich noch einmal mit der richtigen Kennung.
                if (tab.opener != null && !tab.renamed && r.method == "GET" && r.requestHeaders.any { it.key.equals("User-Agent", true) && "; wv)" in it.value }) {
                    tab.renamed = true; val from = r.requestHeaders.entries.firstOrNull { it.key.equals("Referer", true) }?.value; val to = r.url.toString()
                    main.post { if (tab.web === view) view.loadUrl(to, if (from != null) mapOf("Referer" to from) else emptyMap()) }
                    return WebResourceResponse("text/plain", "utf-8", 204, "Gleich", emptyMap(), ByteArrayInputStream(ByteArray(0)))
                }
                // Noch vor den Dateien der Seite: ab jetzt zählt und filtert der Werbeschutz für die neue Adresse.
                val url = r.url.toString(); tab.pageUrl = url; tab.shield = b.shieldOn(url); main.post { tab.blocked = 0; tab.counting = true }
                return null
            }
            val f = b.filter ?: return null
            if (!tab.shield) return null
            val url = r.url.toString()
            if (!f.blocks(url, tab.pageUrl, AdFilter.typeOf(url, r.requestHeaders["Accept"]))) return null
            main.post { tab.blocked++ }
            return WebResourceResponse("text/plain", "utf-8", 403, "Blockiert", emptyMap(), ByteArrayInputStream(ByteArray(0)))
        }
        override fun shouldOverrideUrlLoading(view: WebView, r: WebResourceRequest): Boolean {
            val url = r.url.toString()
            if (Urls.isWeb(url)) {
                // Auch bei Weiterleitungen gilt ab hier die neue Seite für den Werbeblocker.
                if (r.isForMainFrame) { tab.pageUrl = url; tab.shield = b.shieldOn(url) }
                return false
            }
            if (url.startsWith("about:") || url.startsWith("data:") || url.startsWith("blob:")) return false
            if (r.isForMainFrame && (r.hasGesture() || r.isRedirect)) external(b, tab, url)
            return true
        }
        override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
            if (Urls.host(url) != Urls.host(tab.url)) tab.icon = null
            b.lesen.gone(tab); tab.url = url; tab.pageUrl = url; tab.shield = b.shieldOn(url); if (!tab.counting) tab.blocked = 0; tab.counting = false; tab.banner = ""; tab.progress = tab.progress.coerceIn(5, 95)
            if (failed != url) { tab.error = null; failed = null }
            if (b.offer?.tab === tab) b.offer = null
            if (tab.icon == null && !tab.isPrivate) b.loadIcon(tab)
        }
        override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) {
            if (tab.reading && url.substringBefore('#') != tab.url.substringBefore('#')) b.lesen.toggle(tab)
            tab.url = url; tab.forward = view.canGoForward(); b.lesen.check(tab, 800)
            if (!isReload && !tab.isPrivate && Urls.isWeb(url) && failed != url) { val typed = tab.typed; tab.typed = false; val title = view.title?.takeIf { it != url && !it.startsWith("http") } ?: ""; b.scope.launch(Dispatchers.IO) { runCatching { b.store.addVisit(url, title, typed) } } }
            b.navigated(tab); b.save()
        }
        override fun onPageCommitVisible(view: WebView, url: String) {
            val css = if (tab.shield) b.filter?.css(url).orEmpty() else ""
            if (css.isNotEmpty()) view.evaluateJavascript("(()=>{const s=document.createElement('style');s.textContent=${JSONObject.quote(css)};(document.head||document.documentElement).append(s)})()", null)
        }
        override fun onPageFinished(view: WebView, url: String) { b.lesen.check(tab); tab.progress = 100; tab.forward = view.canGoForward() }
        override fun onReceivedError(view: WebView, r: WebResourceRequest, e: WebResourceError) {
            if (!r.isForMainFrame) return
            val url = r.url.toString()
            // https war nur angenommen: einmal mit http versuchen, bevor eine Fehlerseite kommt.
            if (tab.guessed == url && e.errorCode in listOf(ERROR_CONNECT, ERROR_TIMEOUT, ERROR_FAILED_SSL_HANDSHAKE, ERROR_IO)) { b.load(url.replaceFirst("https:", "http:"), tab.typed, tab = tab); return }
            failed = url; tab.url = url; tab.error = e.errorCode to e.description.toString(); tab.progress = 100; tab.title = ""
        }
        override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, e: SslError) {
            val key = Urls.host(e.url) + e.certificate.toString()
            if (key in b.certificates) return handler.proceed()
            if (Urls.host(e.url) != Urls.host(tab.pageUrl) || tab !== b.active) return handler.cancel()
            b.ask(Ask.Certificate(Urls.host(e.url), handler, key))
        }
        override fun onReceivedHttpAuthRequest(view: WebView, handler: HttpAuthHandler, host: String, realm: String?) { if (tab === b.active) b.ask(Ask.Login(host, handler)) else handler.cancel() }
        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            b.tabs.filter { it.web === view }.forEach { it.web = null; it.progress = 100; if (it === b.active) it.crashed = true }
            (view.parent as? ViewGroup)?.removeView(view); view.destroy(); return true
        }
    }

    private class Chrome(val b: Browser, val tab: Tab) : WebChromeClient() {
        override fun onProgressChanged(view: WebView, p: Int) { tab.progress = p }
        override fun onReceivedTitle(view: WebView, title: String?) {
            if (tab.error != null) return
            tab.title = title ?: ""; val url = tab.url
            if (!tab.isPrivate && !title.isNullOrBlank()) b.scope.launch(Dispatchers.IO) { runCatching { b.store.setTitle(url, title) } }
            b.save()
        }
        override fun onReceivedIcon(view: WebView, icon: Bitmap?) {
            icon ?: return; tab.icon = icon; if (tab.isPrivate) return
            val host = Urls.host(tab.url)
            b.scope.launch(Dispatchers.IO) { runCatching { b.store.setIcon(host, ByteArrayOutputStream().also { icon.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()) } }
        }
        override fun onCreateWindow(view: WebView, dialog: Boolean, gesture: Boolean, result: Message): Boolean {
            if (!gesture) { b.say("Fenster blockiert"); return false }
            val t = Tab(tab.isPrivate, tab, tab.space); val w = create(b, t) ?: return false
            b.tabs.add(b.tabs.indexOf(tab) + 1, t); t.url = "about:blank"; b.shoot(); b.select(t)
            (result.obj as WebView.WebViewTransport).webView = w; result.sendToTarget()
            return true
        }
        override fun onCloseWindow(window: WebView) { if (tab.opener != null) b.close(tab) }
        override fun onShowCustomView(view: View, callback: CustomViewCallback) { b.fullscreen = view to callback }
        override fun onHideCustomView() { b.fullscreen = null }
        override fun onShowFileChooser(view: WebView, cb: ValueCallback<Array<Uri>>, p: FileChooserParams): Boolean { val a = activity ?: return false; a.chooseFiles(p, cb); return true }
        override fun onPermissionRequest(r: PermissionRequest) {
            val origin = Urls.origin(r.origin.toString()); val kinds = mutableListOf<String>(); val rights = mutableListOf<String>(); val free = mutableListOf<String>()
            for (x in r.resources) when (x) {
                PermissionRequest.RESOURCE_VIDEO_CAPTURE -> { kinds += "kamera"; rights += android.Manifest.permission.CAMERA }
                PermissionRequest.RESOURCE_AUDIO_CAPTURE -> { kinds += "mikrofon"; rights += android.Manifest.permission.RECORD_AUDIO }
                PermissionRequest.RESOURCE_PROTECTED_MEDIA_ID -> free += x // geschützte Videos, wie in Chrome
            }
            if (kinds.isEmpty()) return if (free.isEmpty()) r.deny() else r.grant(free.toTypedArray())
            b.permission(tab, origin, kinds, if (kinds.size == 2) "Kamera und Mikrofon" else if (kinds[0] == "kamera") "die Kamera" else "das Mikrofon") { ok ->
                if (!ok) r.deny() else activity?.rights(rights) { yes -> if (yes) r.grant(r.resources) else r.deny() } ?: r.deny()
            }
        }
        override fun onGeolocationPermissionsShowPrompt(origin: String, cb: GeolocationPermissions.Callback) = b.permission(tab, Urls.origin(origin), listOf("standort"), "deinen Standort") { ok ->
            if (!ok) cb.invoke(origin, false, false) else activity?.rights(listOf(android.Manifest.permission.ACCESS_FINE_LOCATION, android.Manifest.permission.ACCESS_COARSE_LOCATION), any = true) { cb.invoke(origin, it, false) } ?: cb.invoke(origin, false, false)
        }
    }

    /** Andere Apps öffnen, nur nach Rückfrage und nur solche, die sich für Links aus dem Netz anbieten. */
    fun external(b: Browser, tab: Tab, url: String) {
        if (tab !== b.active) return
        val a = activity ?: return
        val intent = runCatching { if (url.startsWith("intent:")) Intent.parseUri(url, Intent.URI_INTENT_SCHEME) else Intent(Intent.ACTION_VIEW, Uri.parse(url)) }.getOrNull() ?: return
        intent.removeExtra(MAIL_ACCOUNT) // Den Bereich wählt nur Mail42, keine Webseite.
        val scheme = intent.data?.scheme?.lowercase()
        if (scheme in setOf("file", "content", "javascript", "data")) return
        intent.addCategory(Intent.CATEGORY_BROWSABLE); intent.component = null; intent.selector = null; intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK
        val fallback = intent.getStringExtra("browser_fallback_url")?.takeIf(Urls::isWeb)
        val name = when (scheme) { "mailto" -> "Mailprogramm"; "tel" -> "Telefon"; "market" -> "Play Store"; else -> intent.`package`?.let { p -> runCatching { a.packageManager.run { getApplicationLabel(getApplicationInfo(p, 0)).toString() } }.getOrNull() } ?: "Andere App" }
        b.ask(Ask.External(Urls.bareHost(tab.url), name) { runCatching { a.startActivity(intent) }.onFailure { if (fallback != null) b.load(fallback, tab = tab) else b.say("Dafür ist keine App da.") } })
    }
}
