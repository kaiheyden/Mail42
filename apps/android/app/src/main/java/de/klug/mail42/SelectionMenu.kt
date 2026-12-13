package de.klug.mail42

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Rect
import android.view.ActionMode
import android.view.Menu
import android.view.MenuItem
import android.view.View
import android.webkit.WebView

/**
 * Eigenes, schlichtes Menü beim Markieren von Text (Kai 13.12.2026): nur Ausschneiden, Kopieren, Einfügen und
 * Alles markieren, beim Schreiben dazu Fett, Kursiv, Unterstrichen und Link. Was Android und Google sonst
 * anhängen (Übersetzen, Gemini, Teilen, Websuche, Smart-Vorschläge), kommt in Mail42 nicht.
 */
@SuppressLint("ViewConstructor")
class SlimWebView(context: Context, private val extras: List<Pair<String, () -> Unit>> = emptyList()) : WebView(context) {

    override fun startActionMode(callback: ActionMode.Callback?, type: Int): ActionMode? =
        super.startActionMode(callback?.let { Slim(it) }, type)

    override fun startActionMode(callback: ActionMode.Callback?): ActionMode? =
        super.startActionMode(callback?.let { Slim(it) })

    private inner class Slim(private val inner: ActionMode.Callback) : ActionMode.Callback2() {
        private fun trim(menu: Menu) {
            var i = 0
            while (i < menu.size()) {
                val id = menu.getItem(i).itemId
                if (id in KEEP || id in EXTRA_IDS.take(extras.size)) i++ else menu.removeItem(id)
            }
            extras.forEachIndexed { n, (title, _) ->
                if (menu.findItem(EXTRA_IDS[n]) == null) menu.add(Menu.NONE, EXTRA_IDS[n], 100 + n, title)
            }
        }

        override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
            val ok = inner.onCreateActionMode(mode, menu)
            trim(menu)
            return ok
        }

        override fun onPrepareActionMode(mode: ActionMode, menu: Menu): Boolean {
            inner.onPrepareActionMode(mode, menu)
            trim(menu)
            return true
        }

        override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
            val n = EXTRA_IDS.indexOf(item.itemId)
            if (n >= 0 && n < extras.size) {
                extras[n].second()
                return true
            }
            return inner.onActionItemClicked(mode, item)
        }

        override fun onDestroyActionMode(mode: ActionMode) = inner.onDestroyActionMode(mode)

        override fun onGetContentRect(mode: ActionMode, view: View, outRect: Rect) {
            if (inner is ActionMode.Callback2) inner.onGetContentRect(mode, view, outRect)
            else super.onGetContentRect(mode, view, outRect)
        }
    }

    private companion object {
        val KEEP = setOf(android.R.id.cut, android.R.id.copy, android.R.id.paste, android.R.id.selectAll)
        val EXTRA_IDS = listOf(0x4D3401, 0x4D3402, 0x4D3403, 0x4D3404, 0x4D3405)
    }
}
