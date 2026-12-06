package de.klug.mail42

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.OpenInFull
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.ChatView
import kotlinx.coroutines.launch

/**
 * Mailkette als Chat: eigene Nachrichten rechts in der Akzentfarbe, andere links grau mit Namen
 * darüber, Datumstrenner dazwischen, die neueste unten. Lange Nachrichten zeigen erst den Anfang;
 * „mehr“ klappt alles auf. Nur Anzeige: Die Mails selbst bleiben unverändert.
 */
@Composable
fun ChatBubbles(chat: ChatView, pending: List<String>, onOpenMail: (Long) -> Unit) {
    val p = P
    Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        var lastWho = ""
        for (b in chat.bubbles) {
            if (b.dayLabel.isNotEmpty()) {
                Box(Modifier.fillMaxWidth().padding(top = 10.dp, bottom = 4.dp), contentAlignment = Alignment.Center) {
                    T(b.dayLabel, size = 11.5f, color = p.text3, weight = FontWeight.Medium)
                }
                lastWho = ""
            }
            val showName = !b.mine && b.who != lastWho
            lastWho = b.who
            Bubble(b.text, b.full, b.more, b.mine, if (showName) b.who else null, b.timeLabel, onLong = { if (b.messageId != 0L) onOpenMail(b.messageId) })
        }
        for (t in pending) Bubble(t, t, false, true, null, "wird gesendet …")
    }
}

@Composable
private fun Bubble(text: String, full: String, more: Boolean, mine: Boolean, name: String?, time: String, onLong: () -> Unit = {}) {
    val p = P
    var open by remember(full) { mutableStateOf(false) }
    val shape = if (mine) RoundedCornerShape(18.dp, 18.dp, 5.dp, 18.dp) else RoundedCornerShape(18.dp, 18.dp, 18.dp, 5.dp)
    Column(Modifier.fillMaxWidth().padding(top = if (name != null) 6.dp else 0.dp), horizontalAlignment = if (mine) Alignment.End else Alignment.Start) {
        if (name != null) T(name, size = 12f, color = p.text2, weight = FontWeight.SemiBold, modifier = Modifier.padding(start = 12.dp, bottom = 2.dp))
        Column(
            Modifier.widthIn(max = 300.dp).clip(shape)
                .background(if (mine) p.accent else p.surface)
                .combinedClickableCompat(onClick = { if (more) open = !open }, onLong = onLong)
                .padding(horizontal = 13.dp, vertical = 8.dp)
                .animateContentSize(),
        ) {
            val color = if (mine) p.onAccent else p.text
            T(if (open) full else text, size = 15f, color = color, lineHeight = 20.sp, spacing = (-0.15).sp)
            Row(Modifier.align(Alignment.End).padding(top = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                if (more) T(if (open) "weniger" else "mehr", size = 12f, color = if (mine) p.onAccent else p.accent, weight = FontWeight.SemiBold, modifier = Modifier.padding(end = 8.dp))
                if (time.isNotEmpty()) T(time, size = 10.5f, color = color.copy(alpha = 0.6f))
            }
        }
    }
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
private fun Modifier.combinedClickableCompat(onClick: () -> Unit, onLong: () -> Unit): Modifier =
    this.combinedClickable(onClick = onClick, onLongClick = onLong)

/**
 * Antwortfeld unter dem Chat, mit Mikrofon zum Diktieren. Senden macht daraus eine ganz normale
 * Mail mit Anrede, Signatur und zitiertem Verlauf (über den Kern) und schickt sie mit Bedenkzeit.
 * Der Pfeil oben rechts öffnet sie stattdessen zum Bearbeiten.
 */
@Composable
fun ChatInput(model: AppModel, replyTo: Long, onSent: (String) -> Unit) {
    val p = P
    val scope = rememberCoroutineScope()
    var text by remember(replyTo) { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    val dictate = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { r ->
        val spoken = r.data?.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
        if (!spoken.isNullOrBlank()) text = if (text.isBlank()) spoken.replaceFirstChar { it.uppercase() } else "$text $spoken"
    }
    fun draft(then: (de.klug.mail42.core.Draft) -> Unit) {
        if (busy || text.isBlank()) return
        busy = true
        scope.launch {
            Core.call { it.chatReply(replyTo, text) }.onSuccess(then).onFailure { model.toast(it.message ?: "Antworten ging nicht") }
            busy = false
        }
    }
    Row(
        Modifier.fillMaxWidth().background(p.list).padding(start = 12.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
        verticalAlignment = Alignment.Bottom,
    ) {
        Row(
            Modifier.weight(1f).heightIn(min = 44.dp).clip(RoundedCornerShape(22.dp)).border(1.dp, p.separator, RoundedCornerShape(22.dp))
                .padding(start = 16.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            BasicTextField(
                value = text,
                onValueChange = { text = it },
                textStyle = TextStyle(color = p.text, fontSize = (15f * p.scale).sp, fontFamily = Fonts.ui),
                cursorBrush = SolidColor(p.brand),
                maxLines = 6,
                modifier = Modifier.weight(1f).padding(vertical = 11.dp),
                decorationBox = { inner ->
                    Box(contentAlignment = Alignment.CenterStart) {
                        if (text.isEmpty()) T("Antworten …", size = 15f, color = p.text3, maxLines = 1)
                        inner()
                    }
                },
            )
            if (text.isNotBlank()) {
                Box(Modifier.size(36.dp).clip(CircleShape).clickable { draft { model.go(Screen.Compose(it)) } }, contentAlignment = Alignment.Center) {
                    Icon(Icons.Outlined.OpenInFull, "Als Mail bearbeiten", tint = p.text3, modifier = Modifier.size(17.dp))
                }
            }
            Box(
                Modifier.size(36.dp).clip(CircleShape).clickable {
                    val intent = android.content.Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                        .putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL, android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        .putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE, "de-DE")
                    try { dictate.launch(intent) } catch (_: android.content.ActivityNotFoundException) { model.toast("Keine Spracheingabe auf diesem Gerät") }
                },
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Outlined.Mic, "Diktieren", tint = p.text2, modifier = Modifier.size(20.dp)) }
        }
        Box(
            Modifier.padding(start = 8.dp).size(44.dp).clip(CircleShape)
                .background(if (text.isBlank()) p.surface else p.accent)
                .clickable(remember { MutableInteractionSource() }, indication = null) {
                    val said = text.trim()
                    draft { d -> model.send(d); onSent(said); text = "" }
                },
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.AutoMirrored.Outlined.Send, "Senden", tint = if (text.isBlank()) p.text3 else p.onAccent, modifier = Modifier.size(19.dp)) }
    }
}
