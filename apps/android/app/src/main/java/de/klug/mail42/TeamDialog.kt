package de.klug.mail42

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.PanTool
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.MessageRow
import de.klug.mail42.core.WorkState

/** Kurzer Text zum Bearbeitungsstand einer Zeile, z. B. „In Arbeit · Simone“. Leer, wenn offen. */
fun workLabel(row: MessageRow): String {
    val state = when (row.workState) {
        WorkState.OPEN -> return ""
        WorkState.IN_PROGRESS -> "In Arbeit"
        WorkState.DONE -> "Erledigt"
    }
    val who = when {
        row.handler.isEmpty() -> ""
        row.handledByMe -> " · ich"
        else -> " · " + row.handler
    }
    return state + who
}

/** Kleines Schild in der Liste: „In Arbeit · Simone“ (Markenfarbe) oder „Erledigt · ich“ (grün). */
@Composable
fun WorkBadge(row: MessageRow) {
    val label = workLabel(row)
    if (label.isEmpty()) return
    val p = P
    val done = row.workState == WorkState.DONE
    val color = if (done) p.success else p.brand
    Box(
        Modifier.clip(RoundedCornerShape(6.dp)).background(if (done) p.successBackground else color.copy(alpha = 0.14f))
            .padding(horizontal = 7.dp, vertical = 2.dp),
    ) { T(label, size = 11.5f, color = color, weight = FontWeight.Medium, maxLines = 1) }
}

/**
 * Bearbeitung und Kategorien für eine oder mehrere Mails. Beides liegt am Server als
 * Schlüsselwort (gleich wie unter Windows und auf dem Mac), alle im Team sehen dasselbe.
 */
@Composable
fun TeamDialog(model: AppModel, ids: List<Long>, onDismiss: () -> Unit) {
    val p = P
    val rows = model.rows.filter { it.id in ids }
    var names by remember { mutableStateOf<List<String>>(emptyList()) }
    var fresh by remember { mutableStateOf("") }
    LaunchedEffect(Unit) { names = Core.call { it.categoryNames() }.getOrDefault(emptyList()) }
    val current = rows.map { it.workState }.distinct().singleOrNull()

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = p.card,
        title = { T("Bearbeitung und Kategorie", size = 19f, weight = FontWeight.SemiBold) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Caps("Bearbeitung", modifier = Modifier.padding(start = 8.dp, bottom = 4.dp))
                fun pick(state: WorkState) {
                    onDismiss()
                    model.setWorkState(ids, state)
                }
                WorkChoice("Ich übernehme", "In Arbeit, mit deinem Namen", Icons.Outlined.PanTool, current == WorkState.IN_PROGRESS) { pick(WorkState.IN_PROGRESS) }
                WorkChoice("Erledigt", "Für alle als fertig markiert", Icons.Outlined.TaskAlt, current == WorkState.DONE) { pick(WorkState.DONE) }
                WorkChoice("Wieder offen", "Stand und Namen entfernen", Icons.Outlined.RadioButtonUnchecked, current == WorkState.OPEN) { pick(WorkState.OPEN) }

                Caps("Kategorie", modifier = Modifier.padding(start = 8.dp, top = 16.dp, bottom = 4.dp))
                for (name in names) {
                    val has = rows.isNotEmpty() && rows.all { r -> r.categories.any { it.name == name } }
                    val color = rows.flatMap { it.categories }.firstOrNull { it.name == name }?.color
                    Row(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp))
                            .clickable { model.setCategory(ids, name, !has); onDismiss() }
                            .padding(horizontal = 8.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(
                            Modifier.size(22.dp).clip(CircleShape)
                                .background(if (has) p.accent else Color.Transparent)
                                .border(1.5.dp, if (has) p.accent else p.text3, CircleShape),
                            contentAlignment = Alignment.Center,
                        ) { if (has) Icon(Icons.Outlined.Check, null, tint = p.onAccent, modifier = Modifier.size(15.dp)) }
                        if (color != null) Box(Modifier.padding(start = 12.dp).size(10.dp).clip(CircleShape).background(hex(color)))
                        T(name, size = 15f, modifier = Modifier.padding(start = 12.dp))
                    }
                }
                Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = fresh,
                        onValueChange = { fresh = it.take(40) },
                        placeholder = { T("Neue Kategorie, z. B. Angebot", size = 14f, color = p.text3) },
                        singleLine = true,
                        modifier = Modifier.weight(1f),
                        textStyle = androidx.compose.ui.text.TextStyle(fontFamily = Fonts.ui, fontSize = 15.sp, color = p.text),
                        colors = fieldColors(),
                        shape = RoundedCornerShape(12.dp),
                    )
                    val name = fresh.trim()
                    Box(
                        Modifier.size(44.dp).clip(CircleShape).background(if (name.isEmpty()) p.surface else p.accent)
                            .clickable(enabled = name.isNotEmpty()) { model.setCategory(ids, name, true); onDismiss() },
                        contentAlignment = Alignment.Center,
                    ) { Icon(Icons.Outlined.Add, "Anlegen", tint = if (name.isEmpty()) p.text3 else p.onAccent) }
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = onDismiss) { T("Schließen", size = 14f, color = p.text) } },
    )
}

@Composable
private fun WorkChoice(title: String, hint: String, icon: ImageVector, on: Boolean, onClick: () -> Unit) {
    val p = P
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp))
            .background(if (on) p.selection else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = if (on) p.brand else p.text2, modifier = Modifier.size(22.dp))
        Column(Modifier.padding(start = 14.dp)) {
            T(title, size = 15f, weight = if (on) FontWeight.SemiBold else FontWeight.Normal)
            T(hint, size = 12.5f, color = p.text3)
        }
    }
}
