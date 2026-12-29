package de.klug.browse42

import android.content.res.AssetManager
import org.json.JSONObject

/** Cookie-Banner: lehnt sie ab oder blendet sie aus, stimmt niemals zu. Dateien aus desktop/build/kekse.mjs, Gegenstück zu desktop/src/main/kekse.js. */
class Kekse(private val code: String, rules: String) {
    private val lines = rules.trimEnd().split('\n')
    private val main = "JSON.parse(${JSONObject.quote(lines[0])})"
    private val site = lines.drop(2).mapNotNull { l -> val i = l.indexOf('\t'); runCatching { Regex(l.take(i)) to l.substring(i + 1) }.getOrNull() }
    val count get() = site.size
    /** Für die Seite selbst, mit den Regeln für ihre Adresse. Meldet sich über die Brücke, wenn etwas weggeräumt wurde. */
    fun page(url: String) = "($code)({compact:$main,rules:[${site.filter { it.first.containsMatchIn(url) }.joinToString(",") { it.second }}]}).then((r)=>{if(r)b42bruecke.postMessage(JSON.stringify({t:'banner',hidden:r.hidden}))})"
    companion object {
        /** Für eingebettete Rahmen: muss schon beim Laden dabei sein, von außen kommt man dort nicht hinein. */
        fun frames(a: AssetManager) = "if(window!==window.top&&/^http/.test(location.protocol))(${text(a, "kekse.js")})({rules:JSON.parse(${JSONObject.quote(a.open("regeln.txt").bufferedReader().use { it.readLine(); it.readLine() })})})"
        fun load(a: AssetManager) = Kekse(text(a, "kekse.js"), text(a, "regeln.txt"))
        private fun text(a: AssetManager, name: String) = a.open(name).bufferedReader().use { it.readText() }
    }
}
