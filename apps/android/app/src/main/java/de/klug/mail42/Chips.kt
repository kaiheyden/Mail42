package de.klug.mail42

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.ListChip

/** Was ein Chip enthält, in einem kurzen grauen Satz. */
private fun chipHint(c: ListChip): String {
    val base = when (c.id) {
        "unread" -> "Ungelesene Mails"
        "important" -> "Markiert oder wartet auf dich"
        "werbung" -> "Newsletter und Werbung"
        else -> ""
    }
    val parts = listOfNotNull(
        base.ifEmpty { null },
        c.senders.takeIf { it.isNotEmpty() }?.joinToString(),
        c.keywords.takeIf { it.isNotEmpty() && !c.builtin }?.let { "Betreff: " + it.joinToString() },
        c.excluded.takeIf { it.isNotEmpty() }?.let { "ohne " + it.joinToString() },
    )
    return parts.joinToString(" · ")
}

@Composable
private fun SmallField(label: String, value: String, onChange: (String) -> Unit) {
    val p = P
    Column(Modifier.padding(top = 10.dp)) {
        T(label, size = 12.5f, color = p.text3)
        BasicTextField(
            value = value,
            onValueChange = onChange,
            singleLine = true,
            textStyle = TextStyle(color = p.text, fontSize = 15.sp, fontFamily = Fonts.ui),
            cursorBrush = SolidColor(p.brand),
            modifier = Modifier.fillMaxWidth().padding(top = 4.dp).clip(RoundedCornerShape(9.dp))
                .border(1.dp, p.separator, RoundedCornerShape(9.dp)).padding(horizontal = 12.dp, vertical = 10.dp),
        )
    }
}

private fun split(text: String) = text.split(',', ';', ' ').map { it.trim() }.filter { it.isNotEmpty() }

/**
 * Filter oben bestimmen: vordefinierte und eigene Chips ein- und ausblenden, umsortieren,
 * eigene löschen und neue anlegen (Absender/Domain und Stichwörter im Betreff).
 * „Alle“ steht immer zuerst und ist hier nicht aufgeführt.
 */
@Composable
fun ChipEditor(model: AppModel, ids: List<Long> = emptyList(), onDismiss: () -> Unit) {
    val p = P
    var list by remember { mutableStateOf(model.chips) }
    var focusTab by remember { mutableStateOf(model.showFocusTab) }
    var otherTab by remember { mutableStateOf(model.showOtherTab) }
    var name by remember { mutableStateOf("") }
    val fromMails = model.rows.filter { it.id in ids }.map { it.senderEmail }.distinct()
    var senders by remember { mutableStateOf("") }
    var keywords by remember { mutableStateOf("") }
    var adding by remember { mutableStateOf(ids.isNotEmpty()) }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = p.card,
        shape = RoundedCornerShape(18.dp),
        title = { T(if (ids.isEmpty()) "Filter oben" else "Neuer Filter", size = 18f, weight = FontWeight.SemiBold) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                if (ids.isEmpty()) {
                    T("„Alle“ steht immer vorn. Die anderen kannst du zeigen, ausblenden und verschieben.", size = 13f, color = p.text2)
                    Column(Modifier.padding(top = 10.dp)) {
                        // Fokus und Sonstige: nur zeigen oder ausblenden, sie stehen immer direkt nach „Alle“.
                        for ((title, hint, on, set) in listOf(
                            Quad("Fokus", "Wichtiges ohne Werbung", focusTab) { v: Boolean -> focusTab = v },
                            Quad("Sonstige", "Newsletter und Werbung", otherTab) { v: Boolean -> otherTab = v },
                        )) {
                            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    T(title, size = 15f, maxLines = 1)
                                    T(hint, size = 12f, color = p.text3, maxLines = 1)
                                }
                                SlimSwitch(on, set, Modifier.padding(start = 6.dp))
                            }
                            Box(Modifier.fillMaxWidth().height(0.7.dp).background(p.separator))
                        }
                        list.forEachIndexed { i, c ->
                            if (i > 0) Box(Modifier.fillMaxWidth().height(0.7.dp).background(p.separator))
                            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    T(c.name, size = 15f, maxLines = 1)
                                    val hint = chipHint(c)
                                    if (hint.isNotEmpty()) T(hint, size = 12f, color = p.text3, maxLines = 1)
                                }
                                IconButton(onClick = {
                                    if (i > 0) list = list.toMutableList().also { it.add(i - 1, it.removeAt(i)) }
                                }, modifier = Modifier.size(34.dp)) { Icon(Icons.Outlined.KeyboardArrowUp, "Nach vorn", tint = if (i > 0) p.text2 else p.text3.copy(alpha = 0.3f)) }
                                IconButton(onClick = {
                                    if (i < list.size - 1) list = list.toMutableList().also { it.add(i + 1, it.removeAt(i)) }
                                }, modifier = Modifier.size(34.dp)) { Icon(Icons.Outlined.KeyboardArrowDown, "Nach hinten", tint = if (i < list.size - 1) p.text2 else p.text3.copy(alpha = 0.3f)) }
                                if (!c.builtin) {
                                    IconButton(onClick = { list = list.filter { it.id != c.id } }, modifier = Modifier.size(34.dp)) {
                                        Icon(Icons.Outlined.Delete, "Löschen", tint = p.text3, modifier = Modifier.size(19.dp))
                                    }
                                }
                                SlimSwitch(c.visible, { on -> list = list.map { if (it.id == c.id) it.copy(visible = on) else it } }, Modifier.padding(start = 6.dp))
                            }
                        }
                    }
                }
                if (!adding) {
                    Row(
                        Modifier.padding(top = 12.dp).clip(RoundedCornerShape(9.dp)).clickable { adding = true }.padding(vertical = 8.dp, horizontal = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Outlined.Add, null, tint = p.link, modifier = Modifier.size(18.dp))
                        T("Eigenen Filter anlegen", size = 14.5f, color = p.link, modifier = Modifier.padding(start = 6.dp))
                    }
                } else {
                    if (ids.isEmpty()) Box(Modifier.padding(top = 14.dp).fillMaxWidth().height(0.7.dp).background(p.separator))
                    SmallField("Name, z. B. Amazon", name) { name = it }
                    if (fromMails.isNotEmpty()) {
                        T("Absender der markierten Mails kommen hinein: " + fromMails.joinToString(), size = 12.5f, color = p.text2, modifier = Modifier.padding(top = 10.dp))
                    }
                    SmallField("Absender oder Domain, z. B. amazon.de", senders) { senders = it }
                    SmallField("Stichwörter im Betreff (mit Komma)", keywords) { keywords = it }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = {
                if (adding && name.isNotBlank()) model.addChip(name.trim(), split(senders), split(keywords).map { it.lowercase() }, ids)
                if (ids.isEmpty() && list != model.chips) model.saveChips(list)
                if (ids.isEmpty() && (focusTab != model.showFocusTab || otherTab != model.showOtherTab)) model.setFocusTabs(focusTab, otherTab)
                onDismiss()
            }) { T("Fertig", size = 14.5f, weight = FontWeight.SemiBold, color = p.link) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { T("Abbrechen", size = 14.5f, color = p.text2) } },
    )
}

/** Markierte Mails: Absender in einen Filter aufnehmen (oder einen neuen Filter damit anlegen). */
@Composable
fun ChipPicker(model: AppModel, ids: List<Long>, onDismiss: () -> Unit) {
    val p = P
    var newOne by remember { mutableStateOf(false) }
    if (newOne) {
        ChipEditor(model, ids) { onDismiss() }
        return
    }
    val senders = model.rows.filter { it.id in ids }.map { it.sender }.distinct()
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = p.card,
        shape = RoundedCornerShape(18.dp),
        title = { T("In Filter aufnehmen", size = 18f, weight = FontWeight.SemiBold) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                T(senders.joinToString().ifEmpty { "Absender" } + " soll künftig hier erscheinen:", size = 13f, color = p.text2, maxLines = 2)
                Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(0.dp)) {
                    for (c in model.chips.filter { it.id !in setOf("unread", "important") }) {
                        Row(
                            Modifier.fillMaxWidth().heightIn(min = 46.dp).clip(RoundedCornerShape(9.dp))
                                .clickable { model.chipSenders(c.id, ids, true); onDismiss() }.padding(horizontal = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            T(c.name, size = 15f, modifier = Modifier.weight(1f))
                            if (!c.visible) T("ausgeblendet", size = 12f, color = p.text3)
                        }
                    }
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 46.dp).clip(RoundedCornerShape(9.dp)).clickable { newOne = true }.padding(horizontal = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Outlined.Add, null, tint = p.link, modifier = Modifier.size(18.dp))
                        T("Neuer Filter …", size = 15f, color = p.link, modifier = Modifier.padding(start = 6.dp))
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = onDismiss) { T("Abbrechen", size = 14.5f, color = p.text2) } },
    )
}

/** Eine Zeile im Filter-Editor: Titel, Hinweis, an/aus und was beim Umschalten passiert. */
private data class Quad(val title: String, val hint: String, val on: Boolean, val set: (Boolean) -> Unit)
