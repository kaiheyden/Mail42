package de.klug.mail42

import android.content.Context
import android.content.MutableContextWrapper
import android.os.Looper
import android.view.ViewGroup

/**
 * Tempo (Kai 17.12.2026): Eine Mail öffnet sofort, weil schon ein fertiges Anzeigefenster bereitliegt. Ein
 * WebView neu zu bauen kostet spürbar Zeit (beim ersten Mal am meisten). Darum hält Mail42 immer eines in
 * Reserve, nimmt es beim Öffnen und legt beim Schließen das benutzte wieder hin. Nur auf dem Haupt-Thread.
 */
object MailWebPool {
    private var spare: SlimWebView? = null

    /** Ein Fenster vorbereiten, wenn die App gerade nichts zu tun hat. */
    fun warmLater(context: Context) {
        val app = context.applicationContext
        Looper.myQueue().addIdleHandler { warm(app); false }
    }

    private fun warm(app: Context) {
        if (spare != null) return
        spare = runCatching { SlimWebView(MutableContextWrapper(app)) }.getOrNull()
    }

    /** Fenster für eine Mail holen (aus der Reserve, sonst neu) und gleich das nächste vorbereiten. */
    fun take(context: Context): SlimWebView {
        val w = spare?.also { spare = null } ?: SlimWebView(MutableContextWrapper(context))
        (w.context as? MutableContextWrapper)?.baseContext = context
        warmLater(context)
        return w
    }

    /** Fenster nach dem Schließen zurücklegen (leer), oder wegwerfen, wenn schon eines bereitliegt. */
    fun give(w: SlimWebView) {
        (w.parent as? ViewGroup)?.removeView(w)
        w.stopLoading()
        w.tag = null
        if (spare == null) {
            w.webViewClient = android.webkit.WebViewClient()
            w.loadUrl("about:blank")
            w.scrollTo(0, 0)
            (w.context as? MutableContextWrapper)?.baseContext = w.context.applicationContext
            spare = w
        } else w.destroy()
    }
}
