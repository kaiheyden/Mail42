package de.klug.mail42

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.MailRule
import de.klug.mail42.core.RuleAction
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val ACTIONS = listOf(
    RuleAction.MOVE to "Verschieben",
    RuleAction.ARCHIVE to "Archivieren",
    RuleAction.DELETE to "Löschen",
    RuleAction.FLAG to "Markieren",
    RuleAction.MARK_READ to "Als gelesen",
    RuleAction.CATEGORY to "Kategorie",
)

private fun emptyRule() = MailRule(
    id = 0, name = "", enabled = true, accountId = 0, fromContains = "", toContains = "", subjectContains = "",
    action = RuleAction.MOVE, folderKey = "", category = "", markRead = false, since = 0,
)

/**
 * Regeln für neue Mails (Kai, 13.12.2026), wie bei Outlook und Thunderbird: „Wenn der Absender amazon.de
 * enthält, verschiebe nach Bestellungen.“ Sie laufen nach jedem Abholen für neue Mails im Eingang.
 * [fromMessage] ≠ 0: gleich eine neue Regel mit dem Absender dieser Mail öffnen.
 */
@Composable
fun RulesScreen(model: AppModel, fromMessage: Long) {
    val p = P
    val scope = rememberCoroutineScope()
    var rules by remember { mutableStateOf<List<MailRule>?>(null) }
    var editing by remember { mutableStateOf<MailRule?>(null) }
    var version by remember { mutableIntStateOf(0) }
    LaunchedEffect(version) { rules = Core.call { it.mailRules() }.getOrDefault(emptyList()) }
    LaunchedEffect(fromMessage) {
        if (fromMessage != 0L) editing = Core.call { it.mailRuleFromMessage(fromMessage) }.getOrNull() ?: emptyRule()
        else if (model.options.view == "regel") editing = Core.call { it.mailRules() }.getOrNull()?.firstOrNull()
    }
    androidx.activity.compose.BackHandler(editing != null) { editing = null }

    Column(Modifier.fillMaxSize().background(p.background).imePadding()) {
        Row(Modifier.fillMaxWidth().statusBarsPadding().height(56.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { if (editing != null) editing = null else model.back() }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = p.text) }
            T(if (editing == null) "Regeln" else if (editing!!.id == 0L) "Neue Regel" else "Regel bearbeiten", size = 18f, weight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.padding(start = 4.dp).weight(1f))
            if (editing == null) IconButton(onClick = { editing = emptyRule() }) { Icon(Icons.Outlined.Add, "Neue Regel", tint = p.link) }
        }
        val e = editing
        if (e != null) {
            RuleEditor(model, e, onDone = { editing = null; version++ })
            return@Column
        }
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            T("Regeln sortieren neue Mails gleich nach dem Abholen, zum Beispiel alles von amazon.de in „Bestellungen“. Sie gelten für Mails, die nach dem Anlegen ankommen.", size = 14f, color = p.text2)
            val list = rules
            when {
                list == null -> {}
                list.isEmpty() -> T("Noch keine Regel. Tipp: In einer Mail über „…“ › „Regel erstellen …“ ist der Absender schon eingetragen.", size = 14f, color = p.text3, modifier = Modifier.padding(top = 8.dp))
                else -> for (r in list) {
                    Row(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(p.surface).clickable { editing = r }.padding(start = 14.dp, top = 12.dp, bottom = 12.dp, end = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(Modifier.weight(1f)) {
                            T(r.name, size = 15.5f, weight = FontWeight.SemiBold, maxLines = 1, color = if (r.enabled) p.text else p.text3)
                            T(describe(model, r), size = 13f, color = p.text2, maxLines = 3, modifier = Modifier.padding(top = 2.dp))
                        }
                        Switch(
                            checked = r.enabled,
                            onCheckedChange = { on ->
                                scope.launch { Core.call { it.saveMailRule(r.copy(enabled = on)) }; version++ }
                            },
                            colors = SwitchDefaults.colors(checkedTrackColor = p.link),
                        )
                    }
                }
            }
        }
    }
}

/** „Absender enthält amazon.de → nach Bestellungen“ in einer Zeile. */
private fun describe(model: AppModel, r: MailRule): String {
    val ifs = buildList {
        if (r.fromContains.isNotBlank()) add("Absender enthält ${r.fromContains}")
        if (r.toContains.isNotBlank()) add("an ${r.toContains}")
        if (r.subjectContains.isNotBlank()) add("Betreff enthält ${r.subjectContains}")
    }.joinToString(", ")
    val what = when (r.action) {
        RuleAction.MOVE -> "nach „" + (folderName(model, r.folderKey) ?: "?") + "“"
        RuleAction.ARCHIVE -> "archivieren"
        RuleAction.DELETE -> "löschen"
        RuleAction.FLAG -> "markieren"
        RuleAction.MARK_READ -> "als gelesen"
        RuleAction.CATEGORY -> "Kategorie „${r.category}“"
    } + if (r.markRead && r.action != RuleAction.MARK_READ) ", gelesen" else ""
    val account = model.accounts.firstOrNull { it.id == r.accountId }?.label ?: "Alle Konten"
    return "$ifs → $what · $account"
}

private fun folderName(model: AppModel, key: String): String? =
    model.sidebar.flatMap { it.items }.firstOrNull { it.key == key }?.title

@Composable
private fun RuleEditor(model: AppModel, start: MailRule, onDone: () -> Unit) {
    val p = P
    val scope = rememberCoroutineScope()
    var r by remember(start) { mutableStateOf(start) }
    var hits by remember { mutableStateOf<UInt?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    // Vorschau: wie viele Mails im Eingang würden jetzt passen (kurz nach dem Tippen).
    LaunchedEffect(r.fromContains, r.toContains, r.subjectContains, r.accountId) {
        delay(350)
        hits = Core.call { it.mailRuleMatches(r) }.getOrNull()
    }
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).navigationBarsPadding(),
    ) {
        Field("Name (leer = automatisch)", r.name) { r = r.copy(name = it) }
        Label("Wenn")
        Field("Absender enthält, z. B. amazon.de, ebay.de", r.fromContains) { r = r.copy(fromContains = it) }
        Field("Empfänger enthält", r.toContains) { r = r.copy(toContains = it) }
        Field("Betreff enthält", r.subjectContains) { r = r.copy(subjectContains = it) }
        T("Mehrere Möglichkeiten mit Komma trennen. Alle ausgefüllten Felder müssen passen.", size = 12.5f, color = p.text3)
        hits?.let {
            T(if (it == 0u) "Im Eingang passt gerade keine Mail." else "Im Eingang passen gerade $it Mails.", size = 13f, color = p.link, modifier = Modifier.padding(top = 6.dp))
        }

        Label("Konto")
        Chips {
            if (r.action != RuleAction.MOVE) Choice("Alle Konten", r.accountId == 0L) { r = r.copy(accountId = 0) }
            for (a in model.accounts) Choice(a.label, r.accountId == a.id) { r = r.copy(accountId = a.id, folderKey = "") }
        }

        Label("Dann")
        Chips {
            for ((a, name) in ACTIONS) Choice(name, r.action == a) {
                // Verschieben geht nur innerhalb eines Kontos: dann das erste Konto vorwählen.
                r = if (a == RuleAction.MOVE && r.accountId == 0L) r.copy(action = a, accountId = model.accounts.firstOrNull()?.id ?: 0) else r.copy(action = a)
            }
        }
        when (r.action) {
            RuleAction.MOVE -> {
                val folders = model.sidebar.filter { it.accountId == r.accountId }.flatMap { it.items }.filter {
                    // Eingang, Entwürfe und Gesendet sind als Ziel sinnlos.
                    it.key.startsWith("folder:") && it.icon !in setOf(de.klug.mail42.core.SidebarIcon.INBOX, de.klug.mail42.core.SidebarIcon.DRAFTS, de.klug.mail42.core.SidebarIcon.SENT)
                }
                Label("In den Ordner")
                if (folders.isEmpty()) T("Für dieses Konto sind noch keine Ordner da.", size = 13f, color = p.text3)
                Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(p.surface)) {
                    for (f in folders) {
                        val on = r.folderKey == f.key
                        Row(
                            Modifier.fillMaxWidth().clickable { r = r.copy(folderKey = f.key) }.padding(start = (14 + 14 * f.depth.toInt()).dp, end = 14.dp, top = 11.dp, bottom = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            T(f.title, size = 14.5f, weight = if (on) FontWeight.SemiBold else FontWeight.Normal, color = if (on) p.link else p.text, modifier = Modifier.weight(1f), maxLines = 1)
                            if (on) T("✓", size = 15f, color = p.link)
                        }
                    }
                }
            }
            RuleAction.CATEGORY -> Field("Name der Kategorie", r.category) { r = r.copy(category = it) }
            else -> {}
        }
        if (r.action != RuleAction.MARK_READ) {
            Row(Modifier.padding(top = 8.dp).clickable { r = r.copy(markRead = !r.markRead) }, verticalAlignment = Alignment.CenterVertically) {
                Checkbox(r.markRead, { r = r.copy(markRead = it) }, colors = CheckboxDefaults.colors(checkedColor = p.link))
                T("Außerdem als gelesen markieren", size = 14.5f)
            }
        }

        error?.let { T(it, size = 14f, color = p.danger, modifier = Modifier.padding(top = 8.dp)) }
        Row(Modifier.padding(top = 14.dp, bottom = 24.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier.clip(RoundedCornerShape(12.dp)).background(p.brand).clickable {
                    scope.launch {
                        Core.call { it.saveMailRule(r) }
                            .onSuccess { model.toast("Regel gespeichert. Sie gilt für neue Mails."); onDone() }
                            .onFailure { error = it.message }
                    }
                }.padding(horizontal = 20.dp, vertical = 12.dp),
            ) { T("Speichern", size = 15f, weight = FontWeight.SemiBold, color = Color.White) }
            if (r.id != 0L) {
                T(
                    "Jetzt anwenden", size = 14.5f, weight = FontWeight.SemiBold, color = p.link,
                    modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                        scope.launch {
                            Core.call { it.saveMailRule(r) }.onFailure { error = it.message; return@launch }
                            Core.call { it.applyMailRuleNow(r.id) }
                                .onSuccess { n -> model.toast(if (n == 0u) "Keine Mail im Eingang passt." else "$n Mails bearbeitet."); model.refreshAll(); onDone() }
                                .onFailure { error = it.message }
                        }
                    }.padding(horizontal = 8.dp, vertical = 10.dp),
                )
                T(
                    "Löschen", size = 14.5f, weight = FontWeight.SemiBold, color = p.danger,
                    modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                        scope.launch { Core.call { it.deleteMailRule(r.id) }; onDone() }
                    }.padding(horizontal = 8.dp, vertical = 10.dp),
                )
            }
        }
    }
}

@Composable
private fun Label(text: String) {
    T(text.uppercase(), size = 11.5f, weight = FontWeight.SemiBold, color = P.text3, spacing = 1.2.sp, modifier = Modifier.padding(top = 16.dp, bottom = 6.dp))
}

@Composable
private fun Chips(content: @Composable () -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) { content() }
}

@Composable
private fun Choice(text: String, on: Boolean, onClick: () -> Unit) = Pill(text, filled = on, onClick = onClick)

@Composable
private fun Field(label: String, value: String, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { T(label, size = 13f, color = P.text3) },
        singleLine = true,
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None),
        modifier = Modifier.fillMaxWidth().padding(bottom = 6.dp),
        textStyle = androidx.compose.ui.text.TextStyle(fontFamily = Fonts.ui, fontSize = 15.sp, color = P.text),
        colors = fieldColors(),
        shape = RoundedCornerShape(12.dp),
    )
}
