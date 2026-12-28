package de.klug.mail42

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.CloudDone
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import de.klug.mail42.core.FiledItem
import de.klug.mail42.core.FilingLocalJob
import de.klug.mail42.core.FilingOverview
import de.klug.mail42.core.FilingPlan
import de.klug.mail42.core.FilingScan
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Hellblau für Schalter und Links, Orange nur für „Achtung“ (Kais Farbregeln). */
val FiledBlue = Color(0xFF58B4FF)
private val Achtung = Color(0xFFFF7A1A)

/**
 * Anhänge automatisch ablegen (Kai, 13.12.2026): Google Drive und/oder ein Ordner auf dem Telefon.
 * Oben schmal, unter der Haube viel: Ein Schalter, das Ziel, und nur wenn nötig eine Frage.
 */
@Composable
fun FilingScreen(model: AppModel) {
    val p = P
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var over by remember { mutableStateOf<FilingOverview?>(null) }
    var moving by remember { mutableStateOf<FiledItem?>(null) }
    var openItem by remember { mutableStateOf<Long?>(null) }
    // Kai 28.12.2026: beim Einschalten ohne Ziel fragen „Wo sollen Anhänge hin?“
    var askWhere by remember { mutableStateOf(false) }
    var davOpen by remember { mutableStateOf(false) }
    var enableAfterPick by remember { mutableStateOf(false) }
    fun reload() = scope.launch { over = Core.call { it.filingOverview() }.getOrNull() }
    LaunchedEffect(model.filingVersion) { over = Core.call { it.filingOverview() }.getOrNull() }
    val o = over
    val setup = o?.setup

    fun change(enabled: Boolean? = null, drive: Boolean? = null, local: Boolean? = null, path: String? = null) {
        val s = setup ?: return
        scope.launch {
            Core.call { it.setFiling(enabled ?: s.enabled, drive ?: s.driveOn, local ?: s.localOn, path ?: s.localPath) }
            model.filingChanged()
            reload()
        }
    }
    val treePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { tree ->
        if (tree != null) {
            runCatching {
                context.contentResolver.takePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            }
            change(enabled = if (enableAfterPick) true else null, local = true, path = tree.toString())
        }
        enableAfterPick = false
    }
    fun hasTarget() = setup != null && ((setup.driveConnected && setup.driveOn) || (setup.localByApp && setup.localOn) || (setup.davConnected && setup.davOn))

    Column(Modifier.fillMaxSize().background(p.background)) {
        Row(Modifier.fillMaxWidth().statusBarsPadding().height(56.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { model.back() }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = p.text) }
            T("Anhänge ablegen", size = 18f, weight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.padding(start = 4.dp).weight(1f))
        }
        if (o == null || setup == null) return@Column
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            T(
                "Mail42 legt Anhänge von selbst in passende Ordner, zum Beispiel Rechnungen je Projekt. Gefragt wird nur bei einem ganz neuen Ordner. Der Anhang bleibt immer auch in der Mail.",
                size = 14f, color = p.text2,
            )
            Card {
                Line("Automatisch ablegen", if (setup.enabled) (if (setup.aiReady) "Die KI ordnet ein" else "Ordnet nach Stichwörtern ein, mit KI genauer") else "Aus") {
                    SlimSwitch(setup.enabled, { if (it && !hasTarget()) askWhere = true else change(enabled = it) })
                }
            }
            if (o.problem.isNotEmpty() && setup.enabled) {
                // Kai 28.12.2026: Der Hinweis muss sich antippen lassen, wenn er ums neu Verbinden bittet.
                Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    T(o.problem, size = 13.5f, color = Achtung, modifier = Modifier.weight(1f))
                    if (o.problem.contains("verbinden") && !model.driveWaiting) Small("Neu verbinden") { if (o.problem.contains("Cloud")) davOpen = true else model.connectDrive(context) }
                }
            }
            Caps("Wohin", modifier = Modifier.padding(start = 4.dp, top = 4.dp))
            Card {
                Line("Google Drive", when {
                    model.driveWaiting -> "Warte auf die Anmeldung im Browser …"
                    setup.driveConnected -> "Ordner „Mail42“" + if (setup.driveEmail.isNotEmpty()) " · ${setup.driveEmail}" else ""
                    else -> "Noch nicht verbunden"
                }) {
                    if (setup.driveConnected) SlimSwitch(setup.driveOn, { change(drive = it) })
                    else if (model.driveWaiting) Small("Abbrechen") { model.cancelDrive() }
                    else Small("Verbinden") { model.connectDrive(context) }
                }
                if (setup.driveConnected) {
                    Divider()
                    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 2.dp), horizontalArrangement = Arrangement.End) {
                        Small("Trennen", color = p.text3) { scope.launch { Core.call { it.filingDriveDisconnect() }; model.filingChanged(); reload() } }
                    }
                }
                Divider()
                Line("Ordner auf dem Telefon", if (setup.localByApp) folderName(setup.localPath) else "Zum Beispiel Downloads › Mail42") {
                    if (setup.localByApp) SlimSwitch(setup.localOn, { change(local = it) })
                    else Small("Ordner wählen") { runCatching { treePicker.launch(null) } }
                }
                if (setup.localByApp) {
                    Divider()
                    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 2.dp), horizontalArrangement = Arrangement.End) {
                        Small("Anderen Ordner wählen", color = p.text3) { runCatching { treePicker.launch(Uri.parse(setup.localPath)) } }
                    }
                }
                Divider()
                Line("Nextcloud · HiDrive", if (setup.davConnected) "Ordner „Mail42“ · " + davHost(setup.davUrl) else "Eigene Cloud über WebDAV") {
                    if (setup.davConnected) SlimSwitch(setup.davOn, { on -> scope.launch { Core.call { it.setFilingDav(on) }; model.filingChanged(); reload() } })
                    else Small("Verbinden") { davOpen = true }
                }
                if (setup.davConnected) {
                    Divider()
                    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 2.dp), horizontalArrangement = Arrangement.End) {
                        Small("Trennen", color = p.text3) { scope.launch { Core.call { it.filingDavDisconnect() }; model.filingChanged(); reload() } }
                    }
                }
            }
            T("OneDrive, Dropbox und iCloud gehen am PC und Mac über deren Ordner.", size = 12.5f, color = p.text3, modifier = Modifier.padding(horizontal = 4.dp))

            // Die einzige Frage: ein ganz neuer Hauptordner.
            for (w in o.waiting) {
                Card {
                    Column(Modifier.padding(16.dp)) {
                        T("Neuer Ordner „${w.category}“?", size = 15.5f, weight = FontWeight.SemiBold)
                        T(
                            (if (w.count == 1u) "1 Datei wartet" else "${w.count} Dateien warten") + ", z. B. " + w.examples.joinToString(", "),
                            size = 13f, color = p.text2, maxLines = 2, modifier = Modifier.padding(top = 2.dp),
                        )
                        Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Pill("Anlegen", filled = true) { scope.launch { over = Core.call { it.filingAnswer(w.category, true) }.getOrNull(); model.filingChanged() } }
                            Pill("Nein, Sonstiges") { scope.launch { over = Core.call { it.filingAnswer(w.category, false) }.getOrNull(); model.filingChanged() } }
                        }
                    }
                }
            }

            OldAttachments(model, onDone = { reload() })

            if (o.recent.isNotEmpty()) {
                Caps("Zuletzt abgelegt" + if (o.filed > 0u) " · ${o.filed}" else "", modifier = Modifier.padding(start = 4.dp, top = 4.dp))
                Card {
                    o.recent.forEachIndexed { i, it ->
                        if (i > 0) Divider()
                        FiledRow(model, it, open = openItem == it.id, onToggle = { openItem = if (openItem == it.id) null else it.id }, onMove = { moving = it }, onChanged = { reload(); model.filingChanged() })
                    }
                }
            }
            if (o.queued > 0u) T("${o.queued} warten auf das Hochladen, z. B. bis wieder Netz da ist.", size = 12.5f, color = p.text3, modifier = Modifier.padding(horizontal = 4.dp))
            T("Ordner: " + setup.categories.joinToString(" · "), size = 12.5f, color = p.text3, modifier = Modifier.padding(horizontal = 4.dp, vertical = 8.dp))
            Spacer(Modifier.height(24.dp))
        }
    }
    if (askWhere && setup != null) {
        WhereDialog(
            onDismiss = { askWhere = false },
            onDrive = {
                askWhere = false
                scope.launch {
                    Core.call { it.setFiling(true, true, setup.localOn, setup.localPath) }
                    model.filingChanged(); reload()
                    if (!setup.driveConnected) model.connectDrive(context)
                }
            },
            onFolder = { askWhere = false; enableAfterPick = true; runCatching { treePicker.launch(null) } },
            onCloud = { askWhere = false; davOpen = true },
        )
    }
    if (davOpen) {
        DavDialog(onDismiss = { davOpen = false }) { url, user, pass, done ->
            scope.launch {
                Core.call { it.filingDavConnect(url, user, pass) }
                    .onSuccess { s ->
                        if (!s.enabled) Core.call { it.setFiling(true, s.driveOn, s.localOn, s.localPath) }
                        davOpen = false
                        model.toast("Cloud verbunden. Anhänge kommen in den Ordner „Mail42“.")
                        model.filingChanged(); reload()
                        done(null)
                    }
                    .onFailure { done(it.message ?: "Verbinden ging nicht") }
            }
        }
    }
    moving?.let { item ->
        MoveDialog(item, onDismiss = { moving = null }) { folder ->
            moving = null
            scope.launch {
                Core.call { it.filingMove(item.id, folder) }
                    .onSuccess { model.toast("Verschoben nach ${it.folder.replace("/", " › ")}. Mail42 merkt sich das.") }
                    .onFailure { model.toast(it.message ?: "Verschieben ging nicht") }
                reload()
                model.filingChanged()
            }
        }
    }
}

/** „Alte Anhänge ablegen“: Zeitraum wählen, durchsehen lassen, Vorschau, ein OK. */
@Composable
private fun OldAttachments(model: AppModel, onDone: () -> Unit) {
    val p = P
    val scope = rememberCoroutineScope()
    var range by remember { mutableStateOf(365) }
    var scan by remember { mutableStateOf<FilingScan?>(null) }
    var plan by remember { mutableStateOf<FilingPlan?>(null) }
    var running by remember { mutableStateOf(false) }
    fun start() {
        running = true
        plan = null
        scope.launch {
            val now = System.currentTimeMillis() / 1000
            val from = if (range == 0) 0L else now - range * 86_400L
            scan = Core.call { it.filingScanStart(from, now + 60) }.getOrNull()
            while (scan?.finished == false) {
                val r = Core.call { it.filingScanStep(10u) }
                r.onFailure { model.toast(it.message ?: "Durchsehen ging nicht"); running = false }
                scan = r.getOrNull() ?: break
                delay(30)
            }
            plan = Core.call { it.filingScanPlan() }.getOrNull()
            running = false
        }
    }
    Caps("Alte Anhänge ablegen", modifier = Modifier.padding(start = 4.dp, top = 4.dp))
    Card {
        Column(Modifier.padding(16.dp)) {
            val pl = plan
            when {
                running -> {
                    val s = scan
                    T(if (s == null || s.total == 0u) "Sieht nach …" else "Sieht nach … ${s.done} von ${s.total} Mails", size = 14f, color = p.text2)
                }
                pl != null && pl.files == 0u -> {
                    T(if (pl.duplicates > 0u) "Alles schon abgelegt." else "Keine weiteren Anhänge gefunden.", size = 14f, color = p.text2)
                    Row(Modifier.padding(top = 8.dp)) { Pill("OK") { plan = null; scope.launch { Core.call { it.filingScanCancel() } } } }
                }
                pl != null -> {
                    val folders = pl.groups.size
                    T("${pl.files} Dateien in $folders " + "Ordner", size = 15.5f, weight = FontWeight.SemiBold)
                    if (pl.duplicates > 0u) T("${pl.duplicates} doppelte bleiben weg", size = 12.5f, color = p.text3)
                    Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        for (g in pl.groups.take(12)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Outlined.Folder, null, tint = p.text3, modifier = Modifier.size(16.dp))
                                T(g.folder.replace("/", " › "), size = 14f, maxLines = 1, modifier = Modifier.padding(start = 8.dp).weight(1f))
                                if (g.newCategory) T("neu", size = 11.5f, color = FiledBlue, modifier = Modifier.padding(end = 8.dp))
                                T("${g.count}", size = 13.5f, color = p.text2)
                            }
                        }
                        if (pl.groups.size > 12) T("und ${pl.groups.size - 12} weitere", size = 12.5f, color = p.text3)
                    }
                    Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Pill("Ablegen", filled = true) {
                            scope.launch {
                                Core.call { it.filingScanApply() }
                                plan = null
                                model.toast("Wird abgelegt. Das läuft im Hintergrund weiter.")
                                model.filingChanged()
                                onDone()
                            }
                        }
                        Pill("Verwerfen") { plan = null; scope.launch { Core.call { it.filingScanCancel() } } }
                    }
                }
                else -> {
                    T("Mail42 sieht das Postfach durch und zeigt vorher, was wohin kommt.", size = 13.5f, color = p.text2)
                    Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        for ((days, label) in listOf(30 to "1 Monat", 365 to "1 Jahr", 0 to "Alles")) {
                            val on = range == days
                            T(
                                label, size = 13.5f, color = if (on) p.text else p.text2, weight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                                modifier = Modifier.clip(RoundedCornerShape(50)).then(if (on) Modifier.background(p.surface) else Modifier)
                                    .clickable { range = days }.padding(horizontal = 12.dp, vertical = 7.dp),
                            )
                        }
                    }
                    Row(Modifier.padding(top = 10.dp)) { Pill("Durchsehen") { start() } }
                }
            }
        }
    }
}

@Composable
private fun FiledRow(model: AppModel, it: FiledItem, open: Boolean, onToggle: () -> Unit, onMove: () -> Unit, onChanged: () -> Unit) {
    val p = P
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxWidth().clickable(onClick = onToggle).padding(horizontal = 16.dp, vertical = 10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.CloudDone, null, tint = if (it.state == "error") Achtung else FiledBlue, modifier = Modifier.size(16.dp))
            Column(Modifier.padding(start = 10.dp).weight(1f)) {
                T(it.name, size = 14f, maxLines = 1)
                T(if (it.state == "error") "Ging nicht, wird nicht mehr versucht" else it.place, size = 12f, color = p.text3, maxLines = 1)
            }
            T(it.dateLabel, size = 12f, color = p.text3, modifier = Modifier.padding(start = 8.dp))
        }
        if (open) {
            T(it.reason, size = 12f, color = p.text3, modifier = Modifier.padding(start = 26.dp, top = 4.dp))
            Row(Modifier.padding(start = 18.dp, top = 4.dp), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                if (it.driveLink.isNotEmpty()) Small("Öffnen") { runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(it.driveLink))) } }
                Small("Zur Mail") { model.go(Screen.Reader(it.messageId)) }
                Small("Verschieben", onClick = onMove)
                Small("Rückgängig", color = p.text2) {
                    scope.launch {
                        Core.call { c -> c.filingUndo(it.id) }
                            .onSuccess { model.toast("Ablage zurückgenommen. Der Anhang bleibt in der Mail.") }
                            .onFailure { e -> model.toast(e.message ?: "Ging nicht") }
                        onChanged()
                    }
                }
            }
        }
    }
}

/** Ordner wählen: vorhandene oder einen neuen eintippen („Auto/Werkstatt“). */
@Composable
fun MoveDialog(item: FiledItem, onDismiss: () -> Unit, onPick: (String) -> Unit) {
    val p = P
    var folders by remember { mutableStateOf<List<String>>(emptyList()) }
    var typed by remember { mutableStateOf("") }
    LaunchedEffect(item.id) { folders = Core.call { it.filingFolders() }.getOrDefault(emptyList()) }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = p.card,
        title = { T("„${item.name}“ ablegen in", size = 16f, weight = FontWeight.SemiBold, maxLines = 2) },
        text = {
            Column(Modifier.heightIn(max = 420.dp).verticalScroll(rememberScrollState())) {
                for (f in folders) {
                    val here = f == item.folder
                    Row(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp)).clickable(enabled = !here) { onPick(f) }.padding(vertical = 9.dp, horizontal = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Outlined.Folder, null, tint = if (here) FiledBlue else p.text3, modifier = Modifier.size(18.dp))
                        T(f.replace("/", " › "), size = 14.5f, color = if (here) FiledBlue else p.text, modifier = Modifier.padding(start = 10.dp))
                    }
                }
                OutlinedTextField(
                    typed, { typed = it.take(80) }, singleLine = true,
                    placeholder = { T("Neuer Ordner, z. B. Auto/Werkstatt", size = 14f, color = p.text3) },
                    modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
                )
            }
        },
        confirmButton = { if (typed.isNotBlank()) TextButton({ onPick(typed.trim()) }) { T("Ablegen", color = FiledBlue, weight = FontWeight.SemiBold) } },
        dismissButton = { TextButton(onDismiss) { T("Abbrechen", color = p.text2) } },
    )
}

@Composable
private fun Card(content: @Composable () -> Unit) {
    val p = P
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(p.card).border(1.dp, p.separator, RoundedCornerShape(14.dp)),
    ) { content() }
}

@Composable
private fun Line(title: String, summary: String, trailing: @Composable () -> Unit) {
    val p = P
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            T(title, size = 15f)
            if (summary.isNotEmpty()) T(summary, size = 12.5f, color = p.text3, maxLines = 1)
        }
        Box(Modifier.padding(start = 12.dp)) { trailing() }
    }
}

@Composable
private fun Divider() {
    Box(Modifier.fillMaxWidth().padding(start = 16.dp).height(0.7.dp).background(P.separator))
}

@Composable
private fun Small(text: String, color: Color = FiledBlue, onClick: () -> Unit) {
    T(text, size = 13.5f, color = color, weight = FontWeight.Medium,
        modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable(onClick = onClick).padding(horizontal = 8.dp, vertical = 8.dp))
}

private fun davHost(url: String): String = runCatching { Uri.parse(url).host ?: url }.getOrDefault(url)

/** „Wo sollen Anhänge hin?“ – drei Wege, ohne Fachwörter. */
@Composable
private fun WhereDialog(onDismiss: () -> Unit, onDrive: () -> Unit, onFolder: () -> Unit, onCloud: () -> Unit) {
    val p = P
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = p.card,
        title = { T("Wo sollen Anhänge hin?", size = 18f, weight = FontWeight.SemiBold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Choice("Google Drive", "Anmelden mit Google", onDrive)
                Choice("Ordner auf dem Gerät", "Zum Beispiel Downloads › Mail42", onFolder)
                Choice("Nextcloud oder Strato HiDrive", "Nur Adresse, Benutzer und Passwort", onCloud)
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = onDismiss) { T("Abbrechen", size = 14f, color = p.text2) } },
    )
}

@Composable
private fun Choice(title: String, line: String, onClick: () -> Unit) {
    val p = P
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).border(1.dp, p.separator, RoundedCornerShape(12.dp))
            .clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 11.dp),
    ) {
        T(title, size = 15f, weight = FontWeight.Medium)
        T(line, size = 12.5f, color = p.text3)
    }
}

/** Eigene Cloud verbinden: Adresse, Benutzer, (App-)Passwort. */
@Composable
private fun DavDialog(onDismiss: () -> Unit, onConnect: (String, String, String, (String?) -> Unit) -> Unit) {
    val p = P
    var url by remember { mutableStateOf("") }
    var user by remember { mutableStateOf("") }
    var pass by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        containerColor = p.card,
        title = { T("Nextcloud · HiDrive", size = 18f, weight = FontWeight.SemiBold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                T("Bei Nextcloud reicht die Adresse, z. B. cloud.firma.de. Bei HiDrive: hidrive.strato.com. Am besten ein App-Passwort nehmen.", size = 13f, color = p.text2)
                OutlinedTextField(url, { url = it; error = "" }, label = { T("Adresse", size = 13f) }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(user, { user = it; error = "" }, label = { T("Benutzer", size = 13f) }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(
                    pass, { pass = it; error = "" }, label = { T("Passwort", size = 13f) }, singleLine = true,
                    visualTransformation = androidx.compose.ui.text.input.PasswordVisualTransformation(),
                    modifier = Modifier.fillMaxWidth(),
                )
                if (error.isNotEmpty()) T(error, size = 13f, color = Achtung)
            }
        },
        confirmButton = {
            TextButton(enabled = !busy && url.isNotBlank() && user.isNotBlank() && pass.isNotEmpty(), onClick = {
                busy = true
                onConnect(url, user, pass) { e -> busy = false; if (e != null) error = e }
            }) { T(if (busy) "Prüfe …" else "Verbinden", size = 14f, color = FiledBlue, weight = FontWeight.Medium) }
        },
        dismissButton = { TextButton(enabled = !busy, onClick = onDismiss) { T("Abbrechen", size = 14f, color = p.text2) } },
    )
}

/** Lesbarer Name eines freigegebenen Ordners („primary:Download/Mail42“ → „Download › Mail42“). */
private fun folderName(uri: String): String = runCatching {
    val id = DocumentsContract.getTreeDocumentId(Uri.parse(uri))
    id.substringAfter(':').ifEmpty { "Telefon" }.replace("/", " › ")
}.getOrDefault("Gewählter Ordner")

/** Leise graue Zeile, wenn ein Konto seit über 15 Minuten nicht erreichbar ist (Kai 15.12.2026, statt Meldung). */
@Composable
fun OfflineStrip(model: AppModel) {
    val line = model.offlineLine
    androidx.compose.animation.AnimatedVisibility(
        visible = line.isNotEmpty(),
        enter = androidx.compose.animation.expandVertically(Motion.spec()) + androidx.compose.animation.fadeIn(Motion.spec()),
        exit = androidx.compose.animation.shrinkVertically(Motion.spec()) + androidx.compose.animation.fadeOut(Motion.spec()),
    ) {
        val p = P
        Row(
            Modifier.fillMaxWidth().background(p.surface).padding(start = 16.dp, end = 12.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Outlined.CloudOff, null, tint = p.text3, modifier = Modifier.size(15.dp))
            T(line, size = 13f, color = p.text3, maxLines = 2, modifier = Modifier.padding(start = 8.dp).weight(1f))
        }
    }
}

/** Die leise Zeile über der Mailliste, nur wenn die Ablage etwas braucht. */
@Composable
fun FilingHintStrip(model: AppModel) {
    val hint = model.filingHint
    if (hint.isEmpty()) return
    val p = P
    Row(
        Modifier.fillMaxWidth().background(p.surface).clickable { model.go(Screen.Filing) }.padding(start = 16.dp, end = 12.dp, top = 9.dp, bottom = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Outlined.CloudDone, null, tint = FiledBlue, modifier = Modifier.size(15.dp))
        T(hint, size = 13f, color = p.text2, maxLines = 1, modifier = Modifier.padding(start = 8.dp).weight(1f))
        T("Ansehen", size = 13.5f, color = FiledBlue, weight = FontWeight.SemiBold)
    }
}

/** Abgelegt-Marke auf einer Anhang-Kachel: kleiner Haken, ein Tipp zeigt, wo die Datei liegt. */
@Composable
fun FiledBadge(model: AppModel, item: FiledItem) {
    val p = P
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var open by remember { mutableStateOf(false) }
    var moving by remember { mutableStateOf(false) }
    Box(
        Modifier.size(22.dp).clip(CircleShape).background(p.card.copy(alpha = 0.92f)).clickable { open = true },
        contentAlignment = Alignment.Center,
    ) {
        Icon(Icons.Outlined.CloudDone, "Abgelegt: ${item.place}", tint = if (item.state == "done") FiledBlue else p.text3, modifier = Modifier.size(14.dp))
    }
    Menu42(expanded = open, onDismissRequest = { open = false }, containerColor = p.card) {
        T(
            if (item.state == "done") "Abgelegt in ${item.place}" else if (item.state == "wait") "Wartet auf ein Ja zum Ordner „${item.folder.substringBefore('/')}“" else "Wird abgelegt in ${item.folder.replace("/", " › ")}",
            size = 13f, color = p.text2, maxLines = 3, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
        )
        if (item.driveLink.isNotEmpty()) MenuItem("In Drive öffnen", Icons.Outlined.CloudDone) {
            open = false
            runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(item.driveLink))) }
        }
        MenuItem("Woanders ablegen", Icons.Outlined.Folder) { open = false; moving = true }
        MenuItem("Rückgängig", Icons.AutoMirrored.Outlined.Undo) {
            open = false
            scope.launch {
                Core.call { it.filingUndo(item.id) }
                    .onSuccess { model.toast("Ablage zurückgenommen. Der Anhang bleibt in der Mail.") }
                    .onFailure { model.toast(it.message ?: "Ging nicht") }
                model.filingChanged()
            }
        }
    }
    if (moving) {
        MoveDialog(item, onDismiss = { moving = false }) { folder ->
            moving = false
            scope.launch {
                Core.call { it.filingMove(item.id, folder) }
                    .onSuccess { model.toast("Verschoben nach ${it.folder.replace("/", " › ")}. Mail42 merkt sich das.") }
                    .onFailure { model.toast(it.message ?: "Verschieben ging nicht") }
                model.filingChanged()
            }
        }
    }
}

/** Schreibt in einen freigegebenen Ordner (Android-Speicherzugriff). Unterordner werden bei Bedarf angelegt. */
object SafFiles {
    fun run(context: Context, tree: Uri, job: FilingLocalJob): String {
        val cr = context.contentResolver
        val root = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        if (job.op == "delete") {
            dir(context, tree, root, job.folder, create = false)?.let { d -> child(context, tree, d, job.name)?.let { DocumentsContract.deleteDocument(cr, it) } }
            return ""
        }
        val d = dir(context, tree, root, job.folder, create = true) ?: error("Ordner „${job.folder}“ lässt sich nicht anlegen")
        val existing = child(context, tree, d, job.name)
        val same = existing != null && runCatching { cr.openInputStream(existing)!!.use { it.readBytes() }.contentEquals(job.data) }.getOrDefault(false)
        if (!same) {
            val mime = android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(job.name.substringAfterLast('.', "").lowercase()) ?: "application/octet-stream"
            val doc = DocumentsContract.createDocument(cr, d, mime, job.name) ?: error("Datei lässt sich nicht anlegen")
            cr.openOutputStream(doc, "w")!!.use { it.write(job.data) }
        }
        if (job.oldName.isNotEmpty() && (job.oldFolder != job.folder || job.oldName != job.name)) {
            dir(context, tree, root, job.oldFolder, create = false)?.let { od -> child(context, tree, od, job.oldName)?.let { runCatching { DocumentsContract.deleteDocument(cr, it) } } }
        }
        return "${job.folder}/${job.name}"
    }

    private fun dir(context: Context, tree: Uri, root: Uri, path: String, create: Boolean): Uri? {
        var cur = root
        for (part in path.split('/').filter { it.isNotBlank() }) {
            cur = child(context, tree, cur, part)
                ?: if (create) DocumentsContract.createDocument(context.contentResolver, cur, DocumentsContract.Document.MIME_TYPE_DIR, part) ?: return null
                else return null
        }
        return cur
    }

    private fun child(context: Context, tree: Uri, parent: Uri, name: String): Uri? {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getDocumentId(parent))
        context.contentResolver.query(
            children,
            arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                if (c.getString(1) == name) return DocumentsContract.buildDocumentUriUsingTree(tree, c.getString(0))
            }
        }
        return null
    }
}
