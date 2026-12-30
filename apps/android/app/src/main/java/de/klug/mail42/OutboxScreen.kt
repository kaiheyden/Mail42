package de.klug.mail42

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.klug.mail42.core.OutboxEntry

/** Geplant = „Später senden“, ohne Fehler. Alles andere (Bedenkzeit, gescheitert) ist Postausgang. */
fun isPlanned(e: OutboxEntry): Boolean = !e.undo && e.error.isEmpty()

/**
 * Postausgang: alles, was noch NICHT verschickt ist. Geplante Mails und solche, bei denen das Senden
 * gescheitert ist (mit dem Grund). Jede lässt sich sofort noch einmal senden, bearbeiten oder löschen.
 */
@Composable
fun OutboxScreen(model: AppModel, planned: Boolean = false) {
    val p = P
    var entries by remember { mutableStateOf<List<OutboxEntry>?>(null) }
    LaunchedEffect(model.outboxVersion) {
        entries = Core.call { it.outbox() }.getOrDefault(emptyList()).filter { isPlanned(it) == planned }
    }
    Column(Modifier.fillMaxSize().background(p.background)) {
        Row(Modifier.fillMaxWidth().statusBarsPadding().height(56.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { model.back() }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = p.text) }
            T(if (planned) "Geplant" else "Postausgang", size = 18f, weight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.padding(start = 4.dp))
        }
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            val list = entries
            when {
                list == null -> {}
                list.isEmpty() && planned -> T("Keine geplanten Mails. Mit „···“ › „Später senden“ beim Schreiben landet eine Mail hier.", size = 14f, color = p.text2, modifier = Modifier.padding(top = 8.dp))
                list.isEmpty() -> T("Der Postausgang ist leer. Alles, was du gesendet hast, ist verschickt und liegt in „Gesendet“.", size = 14f, color = p.text2, modifier = Modifier.padding(top = 8.dp))
                else -> {
                    T(if (planned) "Diese Mails gehen zur geplanten Zeit raus." else "Diese Mails sind noch nicht verschickt.", size = 14f, color = p.text2)
                    for (e in list) {
                        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(p.surface).padding(14.dp)) {
                            T("An " + e.to.ifEmpty { "(kein Empfänger)" }, size = 15.5f, weight = FontWeight.SemiBold, maxLines = 2)
                            T(e.subject.ifEmpty { "(Ohne Betreff)" }, size = 14f, maxLines = 2, modifier = Modifier.padding(top = 2.dp))
                            if (e.error.isNotEmpty()) {
                                T("Ging nicht raus: " + e.error, size = 14f, color = p.danger, modifier = Modifier.padding(top = 8.dp))
                                T("Nächster Versuch " + e.dueLabel.replaceFirstChar { it.lowercase() } + ".", size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 2.dp))
                            } else {
                                T("Wird gesendet: " + e.dueLabel, size = 14f, color = p.text2, modifier = Modifier.padding(top = 8.dp))
                            }
                            Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                Action("Jetzt senden", p.brand) { model.outboxSendNow(e.id) }
                                Action("Bearbeiten", p.link) { model.outboxEdit(e.id) }
                                Action("Löschen", p.danger) { model.outboxDelete(e.id) }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Action(text: String, color: androidx.compose.ui.graphics.Color, onClick: () -> Unit) {
    T(
        text, size = 14f, color = color, weight = FontWeight.SemiBold,
        modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable(onClick = onClick).padding(horizontal = 8.dp, vertical = 10.dp),
    )
}
