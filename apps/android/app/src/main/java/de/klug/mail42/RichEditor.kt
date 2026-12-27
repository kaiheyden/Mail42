package de.klug.mail42

import androidx.compose.material.icons.outlined.Spellcheck
import android.annotation.SuppressLint
import android.webkit.JavascriptInterface
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.material.icons.outlined.Link
import org.json.JSONObject

/**
 * Schreiben mit Formatierung wie in einer Textverarbeitung (Kai 13.12.2026): Schriftart, Größe, fett, kursiv,
 * unterstrichen, Farbe, Listen, Links. Der Text liegt in einem kleinen Editor (WebView mit contenteditable);
 * jede Änderung liefert HTML und den reinen Text zurück. Ohne Formatierung bleibt die Mail wie bisher.
 */
class RichEditorState {
    internal var web: WebView? = null
    var bold by mutableStateOf(false)
    var italic by mutableStateOf(false)
    var underline by mutableStateOf(false)
    /** Aktuelle Schriftfarbe an der Schreibmarke (für das Farbfeld in der Leiste). */
    var color by mutableStateOf<Color?>(null)
    /** Kai 27.12.2026: Schrift und Größe an der Schreibmarke, sichtbar in der Leiste. */
    var fontName by mutableStateOf("")
    var fontSize by mutableStateOf("")
    /** Fragt nach der Link-Adresse (aus der Leiste oder aus dem Markier-Menü). */
    var askLink by mutableStateOf(false)

    private fun js(code: String) { web?.post { web?.evaluateJavascript(code, null) } }

    fun exec(command: String, arg: String? = null) =
        js("m42cmd(${JSONObject.quote(command)}, ${if (arg == null) "null" else JSONObject.quote(arg)})")

    fun saveSelection() = js("m42save()")
    /** Kai 27.12.2026: Schriftgröße in Punkt wie in Word. */
    fun pointSize(pt: Int) = js("m42pt($pt)")
    fun link(url: String) = js("m42link(${JSONObject.quote(url)})")
    fun prepend(html: String) = js("m42prepend(${JSONObject.quote(html)})")
    /** Kai 14.12.2026: eine Korrektur aus der Rechtschreibprüfung in den Text übernehmen. */
    fun replace(from: String, to: String) = js("m42replace(${JSONObject.quote(from)}, ${JSONObject.quote(to)})")
}

/** Reiner Text als HTML für den Editor (Zeilenumbrüche bleiben). */
fun textToEditorHtml(text: String): String =
    text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\n", "<br>")

private fun cssColor(c: Color): String = String.format("#%06X", 0xFFFFFF and c.toArgb())

@SuppressLint("SetJavaScriptEnabled")
@Composable
fun RichEditor(
    state: RichEditorState,
    initialHtml: String,
    textColor: Color,
    linkColor: Color,
    fontScale: Float,
    onChange: (html: String, text: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val page = remember(textColor, linkColor) {
        """<!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<style>
html,body{margin:0;padding:0;background:transparent}
#e{outline:none;min-height:170px;padding:14px 18px 18px 18px;color:${cssColor(textColor)};
font-family:sans-serif;font-size:${16 * fontScale}px;line-height:1.45;word-wrap:break-word;-webkit-user-select:text}
#e a{color:${cssColor(linkColor)}}
#e ul,#e ol{padding-left:22px;margin:4px 0}
</style></head><body><div id="e" contenteditable="true"></div>
<script>
var e=document.getElementById('e'),saved=null;
function send(){M42.changed(e.innerHTML,e.innerText);}
function states(){try{M42.state(document.queryCommandState('bold'),document.queryCommandState('italic'),document.queryCommandState('underline'),String(document.queryCommandValue('foreColor')||''),String(document.queryCommandValue('fontName')||''),String(curPt()));}catch(x){}}
function curPt(){var s=window.getSelection();if(!s.rangeCount)return '';var n=s.anchorNode;if(n&&n.nodeType===3)n=n.parentNode;
 while(n&&n!==e){var f=n.style&&n.style.fontSize;if(f){var m=/([\d.]+)pt/.exec(f);if(m)return String(Math.round(parseFloat(m[1])));m=/([\d.]+)px/.exec(f);if(m)return String(Math.round(parseFloat(m[1])*0.75));}n=n.parentNode;}return '';}
function m42pt(v){restore();e.focus();document.execCommand('styleWithCSS',false,false);document.execCommand('fontSize',false,'7');
 var fs=e.querySelectorAll('font[size="7"]');for(var i=0;i<fs.length;i++){var sp=document.createElement('span');sp.style.fontSize=v+'pt';
  while(fs[i].firstChild)sp.appendChild(fs[i].firstChild);fs[i].parentNode.replaceChild(sp,fs[i]);}
 send();states();}
var KEEP={B:1,STRONG:1,I:1,EM:1,U:1,A:1,BR:1,P:1,DIV:1,UL:1,OL:1,LI:1,S:1,STRIKE:1};
function clean(n,out){for(var c=n.firstChild;c;c=c.nextSibling){
 if(c.nodeType===3){out.appendChild(document.createTextNode(c.data));continue;}
 if(c.nodeType!==1)continue;var t=c.tagName;
 if(t==='SCRIPT'||t==='STYLE'||t==='META'||t==='TITLE'||t==='HEAD')continue;
 if(KEEP[t]){var k=document.createElement(t==='DIV'?'div':t.toLowerCase());
  if(t==='A'){var h=c.getAttribute('href')||'';if(/^(https?:|mailto:)/i.test(h))k.setAttribute('href',h);}
  clean(c,k);out.appendChild(k);}
 else if(/^H[1-6]$|^TR$|^LI$/.test(t)){var d=document.createElement('div');clean(c,d);out.appendChild(d);}
 else{var w=c.style||{};var f=document.createDocumentFragment();clean(c,f);
  if(t==='SPAN'&&(w.fontWeight==='bold'||parseInt(w.fontWeight)>=600)){var b=document.createElement('b');b.appendChild(f);out.appendChild(b);}
  else if(t==='SPAN'&&w.fontStyle==='italic'){var i=document.createElement('i');i.appendChild(f);out.appendChild(i);}
  else out.appendChild(f);}}}
e.addEventListener('paste',function(ev){var d=ev.clipboardData;if(!d)return;var h=d.getData('text/html');ev.preventDefault();
 if(h){var tmp=document.createElement('div');tmp.innerHTML=h;var box=document.createElement('div');clean(tmp,box);document.execCommand('insertHTML',false,box.innerHTML);}
 else document.execCommand('insertText',false,d.getData('text/plain')||'');send();});
function keep(){var s=window.getSelection();if(s.rangeCount>0&&e.contains(s.anchorNode))saved=s.getRangeAt(0).cloneRange();}
e.addEventListener('input',function(){send();states();});
document.addEventListener('selectionchange',function(){keep();states();});
function m42set(h){e.innerHTML=h;}
function m42cmd(c,a){restore();e.focus();document.execCommand('styleWithCSS',false,c==='foreColor');document.execCommand(c,false,a);send();states();}
function m42save(){var s=window.getSelection();if(s.rangeCount>0&&e.contains(s.anchorNode))saved=s.getRangeAt(0).cloneRange();}
function restore(){if(saved){var s=window.getSelection();s.removeAllRanges();s.addRange(saved);}}
function m42link(u){restore();e.focus();var s=window.getSelection();
 if(!s.rangeCount||s.isCollapsed){var a=document.createElement('a');a.href=u;a.textContent=u;
  if(s.rangeCount){var r=s.getRangeAt(0);r.insertNode(a);r.setStartAfter(a);s.removeAllRanges();s.addRange(r);}else e.appendChild(a);}
 else document.execCommand('createLink',false,u);send();}
function m42prepend(h){e.insertAdjacentHTML('afterbegin',h);send();}
function m42replace(f,t){var w=document.createTreeWalker(e,NodeFilter.SHOW_TEXT,null),n;
 while((n=w.nextNode())){var d=n.data.replace(/\u00a0/g,' '),i=d.indexOf(f);if(i>=0){n.data=n.data.substring(0,i)+t+n.data.substring(i+f.length);send();return true;}}
 return false;}
</script></body></html>"""
    }
    AndroidView(
        factory = { ctx ->
            SlimWebView(ctx, listOf(
                "Fett" to { state.exec("bold") },
                "Kursiv" to { state.exec("italic") },
                "Unterstrichen" to { state.exec("underline") },
                "Link" to { state.saveSelection(); state.askLink = true },
            )).apply {
                setBackgroundColor(android.graphics.Color.TRANSPARENT)
                settings.javaScriptEnabled = true
                settings.allowFileAccess = false
                settings.allowContentAccess = false
                isVerticalScrollBarEnabled = false
                addJavascriptInterface(object {
                    @JavascriptInterface
                    fun changed(html: String, text: String) { post { onChange(html, text) } }

                    @JavascriptInterface
                    fun state(b: Boolean, i: Boolean, u: Boolean, c: String, font: String, size: String) {
                        val rgb = Regex("""rgba?\((\d+),\s*(\d+),\s*(\d+)""").find(c)?.groupValues
                        post {
                            state.bold = b; state.italic = i; state.underline = u
                            state.fontName = font; state.fontSize = size
                            state.color = rgb?.let { Color(it[1].toInt(), it[2].toInt(), it[3].toInt()) }
                        }
                    }
                }, "M42")
                webViewClient = object : WebViewClient() {
                    override fun onPageFinished(view: WebView, url: String?) {
                        view.evaluateJavascript("m42set(${JSONObject.quote(initialHtml)})", null)
                    }

                    // Links im Editor öffnen nichts, sie werden nur bearbeitet.
                    override fun shouldOverrideUrlLoading(view: WebView, request: android.webkit.WebResourceRequest) = true
                }
                loadDataWithBaseURL("about:blank", page, "text/html", "utf-8", null)
                state.web = this
            }
        },
        modifier = modifier,
    )
}

private val FONTS = listOf(
    "Standard" to "Inter, sans-serif",
    "Arial" to "Arial, Helvetica, sans-serif",
    "Calibri" to "Calibri, Carlito, sans-serif",
    "Georgia" to "Georgia, serif",
    "Times New Roman" to "'Times New Roman', Times, serif",
    "Verdana" to "Verdana, sans-serif",
    "Courier" to "'Courier New', Courier, monospace",
)

/** Kai 27.12.2026: Größen in Punkt wie in einer Textverarbeitung; ohne eigene Größe gilt 11 (wie die gesendete Mail). */
private val SIZES = listOf(8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36)

private val COLORS = listOf(
    "Schwarz" to "#1A1A1A", "Grau" to "#6B6B70", "Rot" to "#D93025", "Orange" to "#E8710A",
    "Grün" to "#188038", "Blau" to "#1A73E8", "Lila" to "#8430CE",
)

/** Die Leiste über dem Text: Schrift, Größe, B/I/U, Farbe, Listen, Link, Formatierung weg. */
@Composable
fun FormatBar(state: RichEditorState, modifier: Modifier = Modifier, onSpark: (() -> Unit)? = null, sparkWorking: Boolean = false,
              onCheck: (() -> Unit)? = null, checking: Boolean = false) {
    val p = P
    var fontMenu by remember { mutableStateOf(false) }
    var sizeMenu by remember { mutableStateOf(false) }
    var colorMenu by remember { mutableStateOf(false) }

    @Composable
    fun Key(label: String, on: Boolean = false, weight: FontWeight = FontWeight.Medium, style: FontStyle = FontStyle.Normal,
            deco: TextDecoration? = null, description: String = label, click: () -> Unit) {
        Box(
            Modifier.padding(horizontal = 2.dp).height(34.dp).clip(RoundedCornerShape(8.dp))
                .background(if (on) p.text.copy(alpha = 0.10f) else Color.Transparent)
                .clickable(onClickLabel = description) { click() }.padding(horizontal = 10.dp),
            contentAlignment = Alignment.Center,
        ) {
            androidx.compose.material3.Text(label, color = p.text, fontSize = 15.sp, fontWeight = weight, fontStyle = style,
                textDecoration = deco, fontFamily = Fonts.ui)
        }
    }

    // Kai 13.12.2026: schmal, nur B, I, U, Farbfeld und Link; der Rest klappt hinter „Aa“ auf. Die Leiste sitzt
    // unten über der Tastatur, so verdeckt das Auswahlmenü des Systems sie nicht.
    var more by remember { mutableStateOf(false) }
    // Kai 27.12.2026: Schrift und Größe fest in der Leiste mit aktuellem Wert; der Rest ohne Animation (sprang).
    val fontLabel = FONTS.firstOrNull { (_, css) ->
        val f = state.fontName.trim('"', '\'', ' ').substringBefore(',').trim('"', '\'', ' ')
        f.isNotEmpty() && css.substringBefore(',').trim('\'').equals(f, ignoreCase = true)
    }?.first ?: "Standard"
    val sizeLabel = state.fontSize.ifEmpty { "11" }
    Column(modifier.fillMaxWidth()) {
        if (more) {
            Row(
                Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 10.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Key("S", deco = TextDecoration.LineThrough, description = "Durchgestrichen") { state.exec("strikeThrough") }
                Key("•  Liste", description = "Aufzählung") { state.exec("insertUnorderedList") }
                Key("1.  Liste", description = "Nummerierte Liste") { state.exec("insertOrderedList") }
                Key("Formatierung weg") { state.exec("removeFormat") }
            }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
          Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()), verticalAlignment = Alignment.CenterVertically) {
            Key("B", state.bold, FontWeight.Bold, description = "Fett") { state.exec("bold") }
            Key("I", state.italic, FontWeight.Normal, FontStyle.Italic, description = "Kursiv") { state.exec("italic") }
            Key("U", state.underline, deco = TextDecoration.Underline, description = "Unterstrichen") { state.exec("underline") }
            Box {
                Box(
                    Modifier.padding(horizontal = 6.dp).size(34.dp).clip(RoundedCornerShape(8.dp))
                        .clickable(onClickLabel = "Schriftfarbe") { colorMenu = true },
                    contentAlignment = Alignment.Center,
                ) {
                    Box(Modifier.size(18.dp).clip(RoundedCornerShape(5.dp)).background(state.color ?: p.text).border(1.dp, p.separator, RoundedCornerShape(5.dp)))
                }
                Menu42(colorMenu, onDismissRequest = { colorMenu = false }) {
                    for ((name, hexColor) in COLORS) {
                        DropdownMenuItem(
                            text = { androidx.compose.material3.Text(name) },
                            leadingIcon = { Box(Modifier.size(16.dp).clip(CircleShape).background(hex(hexColor))) },
                            onClick = { colorMenu = false; state.exec("foreColor", hexColor) },
                        )
                    }
                }
            }
            Box(
                Modifier.padding(horizontal = 2.dp).size(34.dp).clip(RoundedCornerShape(8.dp)).clickable(onClickLabel = "Link einfügen") { state.askLink = true },
                contentAlignment = Alignment.Center,
            ) { androidx.compose.material3.Icon(androidx.compose.material.icons.Icons.Outlined.Link, "Link einfügen", tint = p.text, modifier = Modifier.size(21.dp)) }
            Box {
                Key("$fontLabel ▾", description = "Schrift") { state.saveSelection(); fontMenu = true }
                Menu42(fontMenu, onDismissRequest = { fontMenu = false }) {
                    for ((name, css) in FONTS) {
                        DropdownMenuItem(text = { androidx.compose.material3.Text(name, fontFamily = if (name == "Standard") Fonts.ui else FontFamily.Default) },
                            onClick = { fontMenu = false; state.exec("fontName", css) })
                    }
                }
            }
            Box {
                Key("$sizeLabel ▾", description = "Schriftgröße") { state.saveSelection(); sizeMenu = true }
                Menu42(sizeMenu, onDismissRequest = { sizeMenu = false }) {
                    for (pt in SIZES) DropdownMenuItem(
                        text = { androidx.compose.material3.Text("$pt", fontWeight = if ("$pt" == sizeLabel) FontWeight.SemiBold else FontWeight.Normal) },
                        onClick = { sizeMenu = false; state.pointSize(pt) })
                }
            }
          }
            // Kai 14.12.2026: Rechtschreibung und Zeichensetzung prüfen, direkt neben dem Funken.
            if (onCheck != null) {
                Box(
                    Modifier.padding(horizontal = 2.dp).size(36.dp).clip(RoundedCornerShape(8.dp)).clickable(enabled = !checking, onClickLabel = "Rechtschreibung prüfen") { onCheck() },
                    contentAlignment = Alignment.Center,
                ) {
                    if (checking) androidx.compose.material3.CircularProgressIndicator(Modifier.size(18.dp), color = p.brand, strokeWidth = 2.dp)
                    else androidx.compose.material3.Icon(androidx.compose.material.icons.Icons.Outlined.Spellcheck, "Rechtschreibung prüfen", tint = p.text, modifier = Modifier.size(22.dp))
                }
            }
            // Kai 13.12.2026: Diktieren über den Funken von Deep Thought, nicht mehr über das Mikro oben.
            if (onSpark != null) {
                Box(
                    Modifier.padding(horizontal = 2.dp).size(36.dp).clip(RoundedCornerShape(8.dp)).clickable(onClickLabel = "Diktieren") { onSpark() },
                    contentAlignment = Alignment.Center,
                ) { BigThoughtMark(Modifier.size(22.dp), 0f, 1f, working = sparkWorking) }
            }
            Key(if (more) "Aa ▴" else "Aa ▾", more, description = "Mehr Formatierung") { more = !more }
        }
    }

    if (state.askLink) {
        var url by remember { mutableStateOf("https://") }
        AlertDialog(
            onDismissRequest = { state.askLink = false },
            containerColor = p.card,
            title = { T("Link einfügen", size = 18f, weight = FontWeight.SemiBold) },
            text = {
                Column {
                    T("Markierter Text wird zum Link. Ohne Markierung steht die Adresse selbst im Text.", size = 13f, color = p.text2)
                    BasicTextField(
                        value = url, onValueChange = { url = it.trim() }, singleLine = true,
                        textStyle = TextStyle(color = p.text, fontSize = 15.sp, fontFamily = Fonts.ui),
                        cursorBrush = SolidColor(p.brand),
                        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Uri),
                        modifier = Modifier.padding(top = 12.dp).fillMaxWidth().clip(RoundedCornerShape(9.dp))
                            .border(1.dp, p.separator, RoundedCornerShape(9.dp)).padding(horizontal = 12.dp, vertical = 10.dp),
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    val u = url.trim()
                    if (u.length > 8 || (u.isNotEmpty() && !u.startsWith("https://"))) {
                        state.link(if (u.contains("://") || u.startsWith("mailto:")) u else if (u.contains('@')) "mailto:$u" else "https://$u")
                    }
                    state.askLink = false
                }) { T("Einfügen", size = 14.5f, weight = FontWeight.SemiBold, color = p.link) }
            },
            dismissButton = { TextButton(onClick = { state.askLink = false }) { T("Abbrechen", size = 14.5f, color = p.text2) } },
        )
    }
}

