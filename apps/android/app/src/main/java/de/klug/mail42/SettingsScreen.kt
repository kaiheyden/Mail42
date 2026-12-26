package de.klug.mail42

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.material.icons.outlined.Event
import androidx.compose.material.icons.outlined.FilterAlt
import androidx.compose.material.icons.outlined.Contacts
import androidx.compose.material.icons.outlined.CloudDone
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.UnfoldMore
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.MailOutline
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.RecordVoiceOver
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.animation.animateContentSize
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.size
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.Account
import de.klug.mail42.core.Density
import de.klug.mail42.core.FontScale
import de.klug.mail42.core.ImapAccountSettings
import de.klug.mail42.core.Security
import de.klug.mail42.core.ThemeMode
import kotlinx.coroutines.launch

@Composable
fun ScreenBar(title: String, onBack: () -> Unit, actions: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().statusBarsPadding().height(56.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = P.text) }
        T(title, size = 20f, weight = FontWeight.SemiBold, modifier = Modifier.weight(1f).padding(start = 4.dp))
        actions()
    }
}

/** Welcher Bereich der Einstellungen gerade offen ist (immer nur einer, wie bei einem Akkordeon). */
private val OpenSection = androidx.compose.runtime.compositionLocalOf<androidx.compose.runtime.MutableState<String?>> { mutableStateOf(null) }

/**
 * Ein Bereich der Einstellungen: eine ruhige Zeile mit Symbol, Titel und kurzer Zusammenfassung. Erst ein Tippen
 * klappt die Einstellungen darunter auf (Kai: übersichtlich statt lang gezogen).
 */
/** Zeile wie ein Abschnitt, öffnet aber eine eigene Seite. */
@Composable
private fun LinkRow(title: String, summary: String, icon: androidx.compose.ui.graphics.vector.ImageVector, onClick: () -> Unit) {
    val p = P
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).clip(RoundedCornerShape(14.dp)).background(p.card)
            .border(1.dp, p.separator, RoundedCornerShape(14.dp)).clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = p.text2, modifier = Modifier.padding(end = 14.dp).size(21.dp))
        Column(Modifier.weight(1f)) {
            T(title, size = 15.5f, weight = FontWeight.Medium)
            T(summary, size = 12.5f, color = p.text3, maxLines = 1)
        }
        T("›", size = 18f, color = p.text3)
    }
}

@Composable
private fun Section(
    title: String,
    summary: String = "",
    icon: androidx.compose.ui.graphics.vector.ImageVector? = null,
    content: @Composable () -> Unit,
) {
    val p = P
    val openState = OpenSection.current
    val open = openState.value == title
    val turn by androidx.compose.animation.core.animateFloatAsState(if (open) 90f else 0f, label = "pfeil")
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).clip(RoundedCornerShape(14.dp)).background(p.card)
            .border(1.dp, p.separator, RoundedCornerShape(14.dp)),
        // Kai 13.12.2026 abends: kein animateContentSize mehr, das kämpfte mit AnimatedVisibility -> erste Zeilen zitterten.
    ) {
        Row(
            Modifier.fillMaxWidth().clickable { openState.value = if (open) null else title }.padding(horizontal = 16.dp, vertical = 13.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (icon != null) Icon(icon, null, tint = if (open) p.link else p.text2, modifier = Modifier.padding(end = 14.dp).size(21.dp))
            Column(Modifier.weight(1f)) {
                T(title, size = 15.5f, weight = if (open) FontWeight.SemiBold else FontWeight.Medium)
                if (summary.isNotEmpty()) androidx.compose.animation.AnimatedVisibility(
                    visible = !open,
                    enter = androidx.compose.animation.expandVertically(Motion.spec(), expandFrom = Alignment.Top) + androidx.compose.animation.fadeIn(Motion.spec()),
                    exit = androidx.compose.animation.shrinkVertically(Motion.spec(), shrinkTowards = Alignment.Top) + androidx.compose.animation.fadeOut(Motion.spec()),
                ) { T(summary, size = 12.5f, color = p.text3, maxLines = 1) }
            }
            Icon(
                Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, tint = p.text3,
                modifier = Modifier.size(20.dp).graphicsLayer { rotationZ = turn },
            )
        }
        // Kai 13.12.2026: Auf- und Zuklappen immer weich, nie ein harter Schnitt.
        androidx.compose.animation.AnimatedVisibility(
            visible = open,
            enter = androidx.compose.animation.expandVertically(Motion.spec(), expandFrom = Alignment.Top) + androidx.compose.animation.fadeIn(Motion.spec()),
            exit = androidx.compose.animation.shrinkVertically(Motion.spec(), shrinkTowards = Alignment.Top) + androidx.compose.animation.fadeOut(Motion.spec()),
        ) {
            // Innen dieselbe Ruhe wie die Übersicht: kompakte Zeilen, jede mit feiner Linie darüber.
            Column(Modifier.padding(bottom = 2.dp)) { content() }
        }
    }
}

/** Feine Linie über einer Zeile innerhalb eines Bereichs (eingerückt wie die Texte). */
@Composable
private fun RowLine() {
    Box(Modifier.fillMaxWidth().padding(start = 16.dp).height(0.7.dp).background(P.separator))
}

/** Eine Zeile mit Schalter: nur der Titel, kompakt wie in den Systemeinstellungen. */
@Composable
private fun SwitchRow(title: String, hint: String = "", on: Boolean, onChange: (Boolean) -> Unit) {
    RowLine()
    Row(
        Modifier.fillMaxWidth().heightIn(min = 50.dp).clickable { onChange(!on) }.padding(horizontal = 16.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        T(title, size = 15f, maxLines = 2, modifier = Modifier.weight(1f))
        SlimSwitch(checked = on, onCheckedChange = onChange, modifier = Modifier.padding(start = 12.dp))
    }
}

/** Eine Auswahl als Zeile: links der Titel, rechts der gewählte Wert; Tippen öffnet ein kleines Menü. */
@Composable
private fun <V> Choice(title: String, options: List<Pair<V, String>>, value: V, onPick: (V) -> Unit) {
    val p = P
    var menu by remember { mutableStateOf(false) }
    RowLine()
    Box {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 50.dp).clickable { menu = true }.padding(horizontal = 16.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            T(title, size = 15f, maxLines = 1, modifier = Modifier.weight(1f))
            T(options.firstOrNull { it.first == value }?.second ?: "", size = 15f, color = p.text2, maxLines = 1)
            Icon(Icons.Outlined.UnfoldMore, null, tint = p.text3, modifier = Modifier.padding(start = 4.dp).size(16.dp))
        }
        Menu42(
            expanded = menu,
            onDismissRequest = { menu = false },
            offset = androidx.compose.ui.unit.DpOffset(x = 180.dp, y = 0.dp),
            shape = RoundedCornerShape(12.dp),
            containerColor = p.card,
        ) {
            for ((v, label) in options) {
                androidx.compose.material3.DropdownMenuItem(
                    text = { T(label, size = 15f, weight = if (v == value) FontWeight.SemiBold else FontWeight.Normal) },
                    trailingIcon = if (v == value) { { Icon(Icons.Outlined.Check, null, tint = p.text, modifier = Modifier.size(18.dp)) } } else null,
                    onClick = { menu = false; onPick(v) },
                )
            }
        }
    }
}

@Composable
fun SettingsScreen(model: AppModel) {
    val p = P
    val s = model.settings ?: return
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var undoSeconds by remember { mutableIntStateOf(10) }
    var signature by remember { mutableStateOf(s.signature) }
    var removing by remember { mutableStateOf<Account?>(null) }
    // Eigenes Logo je Konto (z. B. das Firmenlogo): Bild aussuchen, in den App-Ordner kopieren, im Kern merken.
    var logoFor by remember { mutableStateOf<Account?>(null) }
    val logoPicker = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia(),
    ) { uri ->
        val a = logoFor ?: return@rememberLauncherForActivityResult
        logoFor = null
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val path = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                runCatching {
                    val dir = java.io.File(Mail42App.app.filesDir, "logos").apply { mkdirs() }
                    val file = java.io.File(dir, "konto-${a.id}-${System.currentTimeMillis()}.img")
                    Mail42App.app.contentResolver.openInputStream(uri)!!.use { input -> file.outputStream().use { input.copyTo(it) } }
                    dir.listFiles()?.filter { it.name.startsWith("konto-${a.id}-") && it != file }?.forEach { it.delete() }
                    file.absolutePath
                }.getOrNull()
            }
            if (path == null) { model.toast("Das Bild ließ sich nicht laden"); return@launch }
            Core.call { it.setAccountLook(a.id, a.label, path) }
                .onSuccess { model.refreshAll(); model.toast("Logo gesetzt") }
                .onFailure { e -> model.toast(e.message ?: "Logo ging nicht") }
        }
    }
    var teamName by remember { mutableStateOf("") }
    var teamLoaded by remember { mutableStateOf("") }
    LaunchedEffect(Unit) {
        undoSeconds = Core.call { it.undoSendSeconds().toInt() }.getOrDefault(10)
        teamName = Core.call { it.teamName() }.getOrDefault("")
        teamLoaded = teamName
    }
    fun saveTeamName() {
        if (teamName.trim() != teamLoaded.trim()) {
            val name = teamName.trim()
            teamLoaded = name
            scope.launch { Core.quiet("Name im Team") { it.setTeamName(name) } }
        }
    }
    LaunchedEffect(teamName) {
        kotlinx.coroutines.delay(700)
        saveTeamName()
    }

    Column(Modifier.fillMaxSize().background(p.background).imePadding()) {
        ScreenBar("Einstellungen", onBack = {
            if (signature != s.signature) model.saveSettings(s.copy(signature = signature))
            saveTeamName()
            model.back()
        })
        // Zwei Stufen wie auf Windows und Mac: Normal ist bewusst knapp, Pro zeigt alles (Schlüssel, Server, Stimme).
        var pro by remember { mutableStateOf(false) }
        LaunchedEffect(Unit) { pro = Core.call { it.uiState("settings_pro") }.getOrDefault("") == "1" }
        val openSection = remember { mutableStateOf<String?>(model.settingsOpen.also { model.settingsOpen = null }) }
        // Zurück klappt zuerst den offenen Bereich zu, erst dann geht es aus den Einstellungen heraus.
        androidx.activity.compose.BackHandler(openSection.value != null) { openSection.value = null }
        androidx.compose.runtime.CompositionLocalProvider(OpenSection provides openSection) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).navigationBarsPadding()) {
            Choice("Einstellungen", listOf(false to "Normal", true to "Pro"), pro) { on ->
                pro = on
                scope.launch { Core.quiet("Pro-Einstellungen") { it.setUiState("settings_pro", if (on) "1" else "0") } }
            }
            Section("Konten", model.accounts.joinToString(" · ") { it.label }.ifEmpty { "Noch kein Konto" }, androidx.compose.material.icons.Icons.Outlined.AccountCircle) {
                for (a in model.accounts) {
                    // Kompakt: Zeichen, Name und Adresse; alles Weitere hinter „…“.
                    var more by remember { mutableStateOf(false) }
                    fun pickLogo() {
                        logoFor = a
                        logoPicker.launch(androidx.activity.result.PickVisualMediaRequest(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageOnly))
                    }
                    RowLine()
                    Row(Modifier.fillMaxWidth().clickable { model.go(Screen.EditAccount(a.id)) }.padding(start = 16.dp, end = 4.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        ProviderMark(a, 28.dp)
                        Column(Modifier.weight(1f).padding(start = 12.dp)) {
                            T(a.label, size = 15f, maxLines = 1)
                            T(a.email, size = 12.5f, color = p.text3, maxLines = 1)
                        }
                        Box {
                            IconButton(onClick = { more = true }) { Icon(Icons.Outlined.MoreHoriz, "Mehr", tint = p.text2) }
                            Menu42(expanded = more, onDismissRequest = { more = false }, shape = RoundedCornerShape(12.dp), containerColor = p.card) {
                                androidx.compose.material3.DropdownMenuItem(text = { T("Bearbeiten …", size = 15f) }, onClick = { more = false; model.go(Screen.EditAccount(a.id)) })
                                androidx.compose.material3.DropdownMenuItem(text = { T(if (a.logo.isEmpty()) "Logo wählen" else "Logo ändern", size = 15f) }, onClick = { more = false; pickLogo() })
                                if (a.logo.isNotEmpty()) androidx.compose.material3.DropdownMenuItem(text = { T("Logo entfernen", size = 15f) }, onClick = {
                                    more = false
                                    scope.launch { Core.call { it.setAccountLook(a.id, a.label, "") }.onSuccess { model.refreshAll() } }
                                })
                                androidx.compose.material3.DropdownMenuItem(text = { T("Konto entfernen", size = 15f, color = p.danger) }, onClick = { more = false; removing = a })
                            }
                        }
                    }
                }
                RowLine()
                Row(Modifier.fillMaxWidth().heightIn(min = 50.dp).clickable { model.go(Screen.AddAccount) }.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    T("Konto hinzufügen", size = 15f, color = p.link)
                }
            }
            Section("Aussehen und Start", "Hell oder dunkel, Schrift, Liste, Intro", androidx.compose.material.icons.Icons.Outlined.Palette) {
                Choice(
                    "Darstellung",
                    listOf(ThemeMode.SYSTEM to "Wie Telefon", ThemeMode.LIGHT to "Hell", ThemeMode.DARK to "Dunkel"),
                    s.themeMode,
                ) { model.saveSettings(s.copy(themeMode = it)) }
                Choice(
                    "Schriftgröße",
                    listOf(FontScale.SMALL to "Klein", FontScale.MEDIUM to "Normal", FontScale.LARGE to "Groß"),
                    s.fontScale,
                ) { model.saveSettings(s.copy(fontScale = it)) }
                Choice(
                    "Mailliste",
                    listOf(Density.COMFORTABLE to "Luftig", Density.MEDIUM to "Mittel", Density.COMPACT to "Kompakt"),
                    s.density,
                ) { model.saveSettings(s.copy(density = it)) }
                Choice("Trennstriche zwischen den Mails", listOf(0 to "Fein", 1 to "Mittel", 2 to "Kräftig"), model.rowLines) { model.changeRowLines(it) }
                Choice("Vorschau", listOf(1 to "1 Zeile", 2 to "2 Zeilen"), model.previewLines) { model.changePreviewLines(it) }
                SwitchRow("Nach Wochen gruppieren", "", model.weekGroups) { model.changeWeekGroups(it) }
                SwitchRow("Startseite immer dunkel", "Wie im Leitstand", s.homeDark) { model.saveSettings(s.copy(homeDark = it)) }
                SwitchRow("Einstellungen immer dunkel", "", model.settingsDark) { model.changeSettingsDark(it) }
                if (model.wide) SwitchRow("Lesebereich unten", "Tablet: Liste oben mit Spalten, die Mail darunter", model.readerBelow) { model.changeReaderBelow(it) }
                SwitchRow("Mailketten als Chat", "Antworten als Sprechblasen", model.chatView) { model.changeChatView(it) }
                SwitchRow("Panik-Modus", "Pixelstaub, Spiel und 42-Witze", model.playful) { if (it != model.playful) model.togglePlayful() }
                // Kai 13.12.2026: klar benannt, nur in Pro. Panik = alles mit Spaß, Seriös = weiche Übergänge ohne Spaß,
                // Animationen aus = nichts bewegt sich.
                if (pro || model.animOff) SwitchRow(
                    "Animationen aus (für ältere Geräte)",
                    if (model.systemAnimOff) "Am Telefon sind Animationen ausgeschaltet, Mail42 folgt dem" else "Alles erscheint sofort, nichts gleitet oder wackelt",
                    model.animOff,
                ) { model.changeAnimOff(it) }
                SwitchRow("Mit der Startseite beginnen", "Sonst geht es direkt zum Eingang", s.startOnHome) { model.saveSettings(s.copy(startOnHome = it)) }
                SwitchRow("42-Intro zeigen", "Mit Start-Knopf", s.showIntro) { model.saveSettings(s.copy(showIntro = it)) }
            }
            Section("Mails", "Wischen, Mitteilungen, Signatur, Senden rückgängig", androidx.compose.material.icons.Icons.Outlined.MailOutline) {
                val swipes = listOf("archive" to "Archivieren", "delete" to "Löschen", "later" to "Später", "pin" to "Anheften", "read" to "Gelesen / Ungelesen")
                Choice("Wischen nach rechts", swipes, model.swipeRight) { model.changeSwipe(false, it) }
                Choice("Wischen nach links", swipes, model.swipeLeft) { model.changeSwipe(true, it) }
                SwitchRow("Morgenbriefing", "Deep Thought sagt um 7:30, was heute ansteht", model.briefing) { model.changeBriefing(it) }
                SwitchRow("Neue Mails sofort", "Dauerhafte Verbindung zum Server. Aus: alle 15 Minuten", model.pushAlways) { model.changePushAlways(it) }
                if (model.pushAlways) {
                    // Android verlangt für die Verbindung eine Meldung. Ausblenden lässt sie sich, die Verbindung bleibt (Kai).
                    val ctx = androidx.compose.ui.platform.LocalContext.current
                    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                        T("Hinweis „Mail42 ist verbunden“ in der Leiste", size = 13f, color = P.text3, modifier = Modifier.weight(1f))
                        Pill("Ausblenden") {
                            runCatching {
                                ctx.startActivity(
                                    android.content.Intent(android.provider.Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                                        .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, ctx.packageName)
                                        .putExtra(android.provider.Settings.EXTRA_CHANNEL_ID, PushService.CHANNEL),
                                )
                            }
                        }
                    }
                }
                SwitchRow("Neue Mails melden", "Nur Wichtiges, keine Newsletter", s.notifications) {
                    model.saveSettings(s.copy(notifications = it))
                }
                Choice(
                    "Senden rückgängig",
                    listOf(0 to "Aus", 5 to "5 s", 10 to "10 s", 30 to "30 s"),
                    undoSeconds,
                ) { v ->
                    undoSeconds = v
                    scope.launch { Core.quiet("Senden rückgängig") { it.setUndoSendSeconds(v.toUInt()) } }
                }
                if (pro) SwitchRow(
                    "Firmenlogos der Absender",
                    "Nur bei echten Absendern, lädt Logos aus dem Netz",
                    model.senderLogos,
                ) { model.changeSenderLogos(it) }
                RowLine()
                Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                    T("Signatur", size = 15f)
                    OutlinedTextField(
                        value = signature,
                        onValueChange = { signature = it },
                        modifier = Modifier.fillMaxWidth().padding(top = 8.dp).heightIn(min = 110.dp),
                        textStyle = androidx.compose.ui.text.TextStyle(fontFamily = Fonts.ui, fontSize = 15.sp, color = p.text),
                        colors = fieldColors(),
                    )
                    T("Wird unter jede neue Mail gesetzt.", size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 4.dp))
                }
                RowLine()
                Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                    Labeled("Dein Name in gemeinsamen Postfächern", teamName) { teamName = it.take(30) }
                    T("Steht an Mails, die du übernimmst. Leer = Name des Kontos.", size = 12.5f, color = p.text3)
                }
            }
            Section("KI und Deep Thought", if (s.aiEnabled) "KI an" + (if (pro) " · Stimme, Postfach" else "") else "KI aus", androidx.compose.material.icons.Icons.Outlined.AutoAwesome) {
                SwitchRow("Vorschläge von Deep Thought", "Termine und offene Antworten auf der Startseite", model.suggestionsOn) { model.changeSuggestionsOn(it) }
                AiSetupRows(model, s, pro)
            }
            if (pro && s.aiEnabled) Section("Stimme von Deep Thought", "Vorlesen und Gespräch", androidx.compose.material.icons.Icons.Outlined.RecordVoiceOver) { VoiceSetupRows(model) }
            Section("Kalender", "Google, iCloud, eigener Server, Abos per Link", androidx.compose.material.icons.Icons.Outlined.Event) { CalendarSourcesRows(model) }
            // Kai 13.12.2026: Regeln wie bei Outlook, eigene Seite.
            LinkRow("Regeln", "Neue Mails automatisch einsortieren", androidx.compose.material.icons.Icons.Outlined.FilterAlt) { model.go(Screen.Rules()) }
            LinkRow("Kontakte", "Adressbuch ansehen und bearbeiten", androidx.compose.material.icons.Icons.Outlined.Contacts) { model.go(Screen.Contacts) }
            // Kai 13.12.2026: Anhänge automatisch in Google Drive und/oder einen Ordner ablegen.
            LinkRow("Anhänge ablegen", "Automatisch in Google Drive oder einen Ordner", androidx.compose.material.icons.Icons.Outlined.CloudDone) { model.go(Screen.Filing) }
            // Kai 13.12.2026: keine Kennung mehr von Hand. Google/Microsoft-Anmeldung nur mit der eingebauten Kennung.
            Section("Über Mail42", "Version, Fehler melden", androidx.compose.material.icons.Icons.Outlined.Info) {
                val version = runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }.getOrNull() ?: ""
                RowLine()
                Row(
                    Modifier.fillMaxWidth().clickable { model.reportBug() }.padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    BugIcon(p.text2)
                    Column(Modifier.padding(start = 12.dp).weight(1f)) {
                        T("Fehler melden", size = 15f)
                        T("Kurz beschreiben, die Mail geht direkt an den Entwickler", size = 12.5f, color = p.text3)
                    }
                }
                RowLine()
                Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp)) {
                    T("Mail42 für Android $version", size = 15f)
                    T("Gleicher Kern wie unter Windows und auf dem Mac. Deine Mails bleiben auf diesem Telefon und deinem Mailserver.", size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 4.dp))
                    if (LocalPlayful.current) {
                        T("Keine Panik spielen", size = 15.5f, color = p.link, modifier = Modifier.padding(top = 12.dp).clickable { model.openGame() })
                    }
                }
            }
            Box(Modifier.height(40.dp))
        }
        }
    }

    if (model.askBugAddress) BugAddressDialog(model)

    removing?.let { a ->
        AlertDialog(
            onDismissRequest = { removing = null },
            containerColor = p.card,
            title = { T("Konto entfernen?", size = 19f, weight = FontWeight.SemiBold) },
            text = { T("${a.email} wird von diesem Telefon entfernt. Auf dem Server bleibt alles erhalten.", size = 14.5f, color = p.text2) },
            confirmButton = { TextButton(onClick = { removing = null; model.removeAccount(a.id) }) { T("Entfernen", size = 14.5f, color = p.danger) } },
            dismissButton = { TextButton(onClick = { removing = null }) { T("Abbrechen", size = 14.5f) } },
        )
    }
}

@Composable
fun fieldColors() = OutlinedTextFieldDefaults.colors(
    focusedBorderColor = P.text2,
    unfocusedBorderColor = P.separator,
    cursorColor = P.brand,
    focusedLabelColor = P.text2,
    unfocusedLabelColor = P.text3,
    focusedTextColor = P.text,
    unfocusedTextColor = P.text,
)

/** Konto hinzufügen: Name, Adresse, Passwort. Server und Anschlüsse schlägt der Kern vor; wer will, ändert sie. */
@Composable
fun AddAccountScreen(model: AppModel) {
    val p = P
    val scope = rememberCoroutineScope()
    var name by remember { mutableStateOf("") }
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var expert by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    var imapHost by remember { mutableStateOf("") }
    var imapPort by remember { mutableStateOf("993") }
    var smtpHost by remember { mutableStateOf("") }
    var smtpPort by remember { mutableStateOf("465") }
    var username by remember { mutableStateOf("") }
    var guessedFor by remember { mutableStateOf("") }
    // Moderne Anmeldung, wenn die Adresse zu Microsoft oder Google gehört und die IT sie eingerichtet hat.
    val context = androidx.compose.ui.platform.LocalContext.current
    // Wie am Mac: jede eingerichtete Anmeldung (Google, Microsoft) steht oben als Knopf, unabhängig von der
    // Adresse. So geht es auch mit eigener Domain bei Google Workspace oder Microsoft 365.
    var providers by remember { mutableStateOf<List<de.klug.mail42.core.OAuthProvider>>(emptyList()) }
    LaunchedEffect(Unit) {
        providers = Core.call { e -> e.oauthSetups().filter { it.builtIn }.map { it.provider } }.getOrDefault(emptyList())
    }
    // Die Anmeldung wartet im Modell weiter, auch während der Browser vorne ist (kein Abbruch beim Verlassen).
    val waiting = model.oauthWaiting
    fun signIn(pv: de.klug.mail42.core.OAuthProvider) {
        model.browserSignIn(context.applicationContext, pv, name, email) { model.accountAdded() }
    }

    suspend fun guess() {
        if (!email.contains('@') || guessedFor == email) return
        guessedFor = email
        Core.call { it.suggestSettings(email) }.onSuccess { g ->
            imapHost = g.imapHost; imapPort = g.imapPort.toString()
            smtpHost = g.smtpHost; smtpPort = g.smtpPort.toString()
            username = g.username
        }
    }

    fun settings(): ImapAccountSettings {
        val ip = imapPort.toIntOrNull() ?: 993
        val sp = smtpPort.toIntOrNull() ?: 465
        return ImapAccountSettings(
            name = name.trim(), email = email.trim(),
            imapHost = imapHost.trim(), imapPort = ip.toUShort(), imapSecurity = if (ip == 143) Security.START_TLS else Security.TLS,
            username = username.trim().ifEmpty { email.trim() }, password = password,
            smtpHost = smtpHost.trim(), smtpPort = sp.toUShort(), smtpSecurity = if (sp == 587) Security.START_TLS else Security.TLS,
        )
    }

    Column(Modifier.fillMaxSize().background(p.background).imePadding()) {
        ScreenBar("Konto hinzufügen", onBack = { model.back() })
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).navigationBarsPadding()) {
            T("Mail42 verbindet sich direkt mit deinem Mailserver (IMAP und SMTP).", size = 14.5f, color = p.text2, modifier = Modifier.padding(bottom = 12.dp))
            Labeled("Dein Name", name) { name = it }
            Labeled("E-Mail-Adresse", email, KeyboardType.Email) { email = it; if (expert) scope.launch { guess() } }
            if (providers.isNotEmpty()) {
                Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (pv in providers) {
                        val label = if (pv == de.klug.mail42.core.OAuthProvider.GOOGLE) "Mit Google anmelden" else "Mit Microsoft anmelden"
                        Pill(if (waiting) "Warte auf die Anmeldung …" else label, filled = true) {
                            if (!email.contains('@')) model.oauthError = "Bitte zuerst die E-Mail-Adresse eingeben." else signIn(pv)
                        }
                    }
                }
                if (waiting) {
                    T("Abbrechen", size = 14f, color = p.link, modifier = Modifier.padding(top = 10.dp).clickable { model.cancelBrowserSignIn() })
                }
                T("Du meldest dich im Browser an, mit zweitem Faktor, falls dein Konto das verlangt. Mail42 erfährt dein Passwort nicht.",
                    size = 13f, color = p.text2, modifier = Modifier.padding(top = 8.dp))
                if (model.oauthError.isNotEmpty()) T(model.oauthError, size = 14f, color = p.danger, modifier = Modifier.padding(top = 8.dp))
                T("Oder mit Passwort:", size = 13f, color = p.text3, modifier = Modifier.padding(top = 16.dp, bottom = 4.dp))
            }
            Labeled("Passwort", password, KeyboardType.Password, secret = true) { password = it }
            T(
                if (expert) "Server ausblenden" else "Server selbst einstellen",
                size = 14.5f, color = p.link,
                modifier = Modifier.padding(vertical = 10.dp).clickable { expert = !expert; scope.launch { guess() } },
            )
            if (expert) {
                Labeled("Benutzername (meist die Adresse)", username) { username = it }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.weight(2f)) { Labeled("Posteingang (IMAP)", imapHost) { imapHost = it } }
                    Box(Modifier.weight(1f)) { Labeled("Port", imapPort, KeyboardType.Number) { imapPort = it } }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.weight(2f)) { Labeled("Postausgang (SMTP)", smtpHost) { smtpHost = it } }
                    Box(Modifier.weight(1f)) { Labeled("Port", smtpPort, KeyboardType.Number) { smtpPort = it } }
                }
                T("Port 993/465: TLS. Port 143/587: STARTTLS.", size = 12.5f, color = p.text3)
            }
            if (error.isNotEmpty()) T(error, size = 14f, color = p.danger, modifier = Modifier.padding(top = 10.dp))
            Row(Modifier.padding(top = 18.dp, bottom = 30.dp), verticalAlignment = Alignment.CenterVertically) {
                Pill(if (busy) "Verbinde …" else "Verbinden", filled = true) {
                    if (busy) return@Pill
                    if (!email.contains('@') || password.isEmpty()) {
                        error = "Bitte Adresse und Passwort eingeben."
                        return@Pill
                    }
                    busy = true
                    error = ""
                    scope.launch {
                        guess()
                        val s = settings()
                        val result = Core.call { e ->
                            e.testImap(s)
                            e.addImapAccount(s)
                        }
                        busy = false
                        result.onSuccess { model.accountAdded() }.onFailure {
                            error = it.message ?: "Verbindung fehlgeschlagen"
                            expert = true
                        }
                    }
                }
                if (busy) CircularProgressIndicator(Modifier.padding(start = 14.dp).height(22.dp), color = p.brand, strokeWidth = 2.dp)
            }
        }
    }
}

/**
 * Kai 14.12.2026: Konto bearbeiten. Name in Mail42 (z. B. zwei Klug-Konten unterscheiden), Absendername,
 * Adresse und die Server. Ein neues Passwort wird erst geprüft; leer lassen behält das gespeicherte.
 */
@Composable
fun EditAccountScreen(model: AppModel, id: Long) {
    val p = P
    val scope = rememberCoroutineScope()
    val acc = model.accounts.firstOrNull { it.id == id }
    var label by remember { mutableStateOf(acc?.label ?: "") }
    var loaded by remember { mutableStateOf<ImapAccountSettings?>(null) }
    var name by remember { mutableStateOf("") }
    var email by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var imapHost by remember { mutableStateOf("") }
    var imapPort by remember { mutableStateOf("") }
    var smtpHost by remember { mutableStateOf("") }
    var smtpPort by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    val demo = acc?.kind == de.klug.mail42.core.AccountKind.DEMO
    LaunchedEffect(id) {
        if (demo) return@LaunchedEffect
        Core.call { it.accountSettings(id) }.onSuccess { s ->
            loaded = s; name = s.name; email = s.email; username = s.username
            imapHost = s.imapHost; imapPort = s.imapPort.toString(); smtpHost = s.smtpHost; smtpPort = s.smtpPort.toString()
        }
    }
    fun security(port: Int, old: Security?): Security = when (port) {
        143, 587 -> Security.START_TLS
        993, 465 -> Security.TLS
        else -> old ?: Security.TLS
    }
    Column(Modifier.fillMaxSize().background(p.background).imePadding()) {
        ScreenBar("Konto bearbeiten", onBack = { model.back() })
        if (acc == null) { T("Dieses Konto gibt es nicht mehr.", size = 14.5f, color = p.text2, modifier = Modifier.padding(20.dp)); return@Column }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).navigationBarsPadding()) {
            Labeled("Name in Mail42 (z. B. „Klug Kai“)", label) { label = it }
            T("So heißt das Konto in der Seitenleiste und oben im Kopf. Leer = Name des Anbieters.", size = 12.5f, color = p.text3, modifier = Modifier.padding(bottom = 6.dp))
            val l = loaded
            if (!demo && l != null) {
                Labeled("Absendername", name) { name = it }
                Labeled("E-Mail-Adresse", email, KeyboardType.Email) { email = it }
                T("SERVER", size = 11.5f, color = p.text3, weight = FontWeight.SemiBold, modifier = Modifier.padding(top = 14.dp, bottom = 2.dp))
                Labeled("Benutzername", username) { username = it }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.weight(2f)) { Labeled("Posteingang (IMAP)", imapHost) { imapHost = it } }
                    Box(Modifier.weight(1f)) { Labeled("Port", imapPort, KeyboardType.Number) { imapPort = it } }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.weight(2f)) { Labeled("Postausgang (SMTP)", smtpHost) { smtpHost = it } }
                    Box(Modifier.weight(1f)) { Labeled("Port", smtpPort, KeyboardType.Number) { smtpPort = it } }
                }
                T("Port 993/465: TLS. Port 143/587: STARTTLS.", size = 12.5f, color = p.text3)
                Labeled("Neues Passwort (leer lassen = bleibt)", password, KeyboardType.Password, secret = true) { password = it }
            } else if (!demo) {
                CircularProgressIndicator(Modifier.padding(top = 16.dp).height(22.dp), color = p.brand, strokeWidth = 2.dp)
            }
            if (error.isNotEmpty()) T(error, size = 14f, color = p.danger, modifier = Modifier.padding(top = 10.dp))
            Row(Modifier.padding(top = 18.dp, bottom = 30.dp), verticalAlignment = Alignment.CenterVertically) {
                Pill(if (busy) "Speichere …" else "Speichern", filled = true) {
                    if (busy) return@Pill
                    busy = true; error = ""
                    scope.launch {
                        val result = Core.call { e ->
                            if (l != null) {
                                val ip = imapPort.toIntOrNull() ?: l.imapPort.toInt()
                                val sp = smtpPort.toIntOrNull() ?: l.smtpPort.toInt()
                                e.updateImapAccount(id, ImapAccountSettings(
                                    name = name.trim(), email = email.trim(),
                                    imapHost = imapHost.trim(), imapPort = ip.toUShort(), imapSecurity = security(ip, l.imapSecurity),
                                    username = username.trim().ifEmpty { email.trim() }, password = password,
                                    smtpHost = smtpHost.trim(), smtpPort = sp.toUShort(), smtpSecurity = security(sp, l.smtpSecurity),
                                ))
                            }
                            e.setAccountLook(id, label.trim(), acc.logo)
                        }
                        busy = false
                        result.onSuccess { model.refreshAll(); model.toast("Gespeichert"); model.back() }
                            .onFailure { error = it.message ?: "Speichern hat nicht geklappt" }
                    }
                }
                if (busy) CircularProgressIndicator(Modifier.padding(start = 14.dp).height(22.dp), color = p.brand, strokeWidth = 2.dp)
            }
        }
    }
}

/**
 * Kennungen, unter denen Mail42 bei Microsoft und Google eingetragen ist (macht die IT einmal, siehe
 * docs/ANMELDUNG-MICROSOFT-GOOGLE.md). Erst dann bietet „Konto hinzufügen“ die Anmeldung im Browser an.
 */
@Composable
private fun OAuthSetupRows(model: AppModel) {
    val p = P
    val scope = rememberCoroutineScope()
    var setups by remember { mutableStateOf<List<de.klug.mail42.core.OAuthSetup>>(emptyList()) }
    LaunchedEffect(Unit) { setups = Core.call { it.oauthSetups() }.getOrDefault(emptyList()) }
    Column(Modifier.padding(16.dp)) {
        T("Die Anmeldung über Google und Microsoft funktioniert ohne Eintrag, Mail42 bringt seine Kennung mit. Nur nötig, wenn deine Firma eine eigene Google- oder Microsoft-Kennung vorgibt. Normalerweise leer lassen.", size = 12.5f, color = p.text3, modifier = Modifier.padding(bottom = 8.dp))
        for (s in setups) {
            var id by remember(s.provider) { mutableStateOf(s.clientId) }
            var secret by remember(s.provider) { mutableStateOf(s.clientSecret) }
            T(s.name, size = 15.5f, weight = FontWeight.Medium, modifier = Modifier.padding(top = 8.dp, bottom = 4.dp))
            Labeled("Client-ID", id) { id = it.trim() }
            if (s.needsSecret) Labeled("Clientschlüssel", secret, secret = true) { secret = it.trim() }
            val changed = id != s.clientId || secret != s.clientSecret
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(top = 2.dp, bottom = 6.dp)) {
                // Immer sichtbar, damit klar ist, wie die Eingabe übernommen wird (Kai).
                Pill("Speichern", filled = changed) {
                    if (!changed) { model.toast(if (s.clientId.isEmpty()) (if (s.builtIn) "${s.name}: die eingebaute Kennung ist aktiv" else "Erst die Client-ID eintragen") else "${s.name}: schon gespeichert"); return@Pill }
                    scope.launch {
                        Core.call { it.setOauthSetup(s.provider, id, secret) }
                            .onSuccess {
                                setups = Core.call { it.oauthSetups() }.getOrDefault(setups)
                                model.toast(if (id.isEmpty()) (if (s.builtIn) "${s.name}: wieder die eingebaute Kennung" else "${s.name}: Anmeldung abgeschaltet") else "Gespeichert. „Mit ${s.name} anmelden“ steht jetzt beim Konto hinzufügen")
                            }
                            .onFailure { model.toast(it.message ?: "Speichern ging nicht") }
                    }
                }
                val status = when {
                    changed -> "Noch nicht gespeichert"
                    s.clientId.isNotEmpty() -> "✓ Eigene Kennung"
                    s.builtIn -> "Eingebaute Kennung aktiv"
                    else -> "Nicht eingerichtet"
                }
                T(status, size = 12.5f, color = if (!changed && (s.clientId.isNotEmpty() || s.builtIn)) Color(0xFF34C759) else p.text3, modifier = Modifier.padding(start = 12.dp))
            }
        }
    }
}

/** KI an oder aus, Claude oder eigene KI, und die Schlüssel dafür. Gilt für Deep Thought und den KI-Knopf in Mails. */
@Composable
private fun AiSetupRows(model: AppModel, s: de.klug.mail42.core.AppSettings, pro: Boolean) {
    val p = P
    val scope = rememberCoroutineScope()
    var setup by remember { mutableStateOf<de.klug.mail42.core.AiSetup?>(null) }
    var claudeKey by remember { mutableStateOf("") }
    var localUrl by remember { mutableStateOf("") }
    var localModel by remember { mutableStateOf("") }
    var localKey by remember { mutableStateOf("") }
    var cloudKey by remember { mutableStateOf("") }
    var cloudModel by remember { mutableStateOf("") }
    var models by remember { mutableStateOf<List<String>>(emptyList()) }
    LaunchedEffect(Unit) {
        Core.call { it.aiSetup() }.onSuccess { setup = it; localUrl = it.localUrl; localModel = it.localModel }
    }
    SwitchRow("KI einschalten", "Für Deep Thought, Zusammenfassen und Antwortvorschläge", s.aiEnabled) { model.saveSettings(s.copy(aiEnabled = it)) }
    if (!s.aiEnabled) return
    // Was die KI kostet, wohin Mails gehen, Schlüssel und Server: nur in Pro.
    if (!pro) {
        setup?.let { T(it.hint, size = 12.5f, color = p.text3, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) }
        return
    }
    SwitchRow("Liste mit KI vereinfachen", "", model.aiList) { model.changeAiList(it) }
    SwitchRow("Mails aufbereitet anzeigen", "", model.aiTidy) { model.changeAiTidy(it) }
    SwitchRow("KI liest von selbst mit", "Über langen Verläufen „Worum geht's“ in einem Satz und drei Antwort-Bausteine unter jeder Mail. Mit eigener KI an; mit Claude kostet es je Mail", model.aiAuto) { model.changeAiAuto(it) }
    Choice(
        "Welche KI",
        listOf(
            de.klug.mail42.core.AiProvider.CLAUDE to "Claude",
            de.klug.mail42.core.AiProvider.OPEN_AI to "OpenAI",
            de.klug.mail42.core.AiProvider.GEMINI to "Gemini",
            de.klug.mail42.core.AiProvider.LOCAL to "Eigene KI",
        ),
        s.aiProvider,
    ) { model.saveSettings(s.copy(aiProvider = it)); cloudKey = ""; models = emptyList() }
    val cloud = s.aiProvider == de.klug.mail42.core.AiProvider.OPEN_AI || s.aiProvider == de.klug.mail42.core.AiProvider.GEMINI
    fun loadModels() {
        if (!cloud) return
        scope.launch {
            Core.call { it.aiModels(s.aiProvider) }.onSuccess { models = it }.onFailure { models = emptyList() }
        }
    }
    LaunchedEffect(s.aiProvider, setup) {
        cloudModel = if (s.aiProvider == de.klug.mail42.core.AiProvider.GEMINI) setup?.geminiModel ?: "" else setup?.openaiModel ?: ""
        val has = if (s.aiProvider == de.klug.mail42.core.AiProvider.GEMINI) setup?.hasGeminiKey == true else setup?.hasOpenaiKey == true
        if (cloud && has && models.isEmpty()) loadModels()
    }
    Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        if (cloud) {
            val openAi = s.aiProvider == de.klug.mail42.core.AiProvider.OPEN_AI
            val name = if (openAi) "OpenAI" else "Gemini"
            val has = if (openAi) setup?.hasOpenaiKey == true else setup?.hasGeminiKey == true
            Labeled(if (has) "$name-Schlüssel (gespeichert, neu eintragen zum Ändern)" else "$name-Schlüssel", cloudKey, secret = true) { cloudKey = it.trim() }
            T(if (openAi) "Den Schlüssel gibt es auf platform.openai.com unter „API keys“." else "Den Schlüssel gibt es auf aistudio.google.com unter „Get API key“.", size = 12.5f, color = p.text3)
            T("Modell: " + cloudModel.ifEmpty { "noch keins gewählt" }, size = 14.5f, modifier = Modifier.padding(top = 10.dp))
            if (models.isNotEmpty()) {
                var menu by remember { mutableStateOf(false) }
                Box {
                    T("Modell wählen", size = 15f, color = p.link, weight = FontWeight.SemiBold,
                        modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable { menu = true }.padding(vertical = 8.dp))
                    Menu42(expanded = menu, onDismissRequest = { menu = false }, containerColor = p.card, modifier = Modifier.heightIn(max = 420.dp)) {
                        for (m in models) androidx.compose.material3.DropdownMenuItem(text = { T(m, size = 15f) }, onClick = {
                            menu = false
                            cloudModel = m
                            scope.launch {
                                Core.call { it.setAiCloud(s.aiProvider, m, "") }
                                    .onSuccess { setup = it; model.toast(if (it.ready) "KI ist bereit" else it.hint); model.refreshCleanup() }
                                    .onFailure { model.toast(it.message ?: "Ließ sich nicht speichern") }
                            }
                        })
                    }
                }
            } else if (has) {
                T("Nach dem Speichern erscheint hier die Liste der Modelle.", size = 12.5f, color = p.text3)
            }
        } else if (s.aiProvider == de.klug.mail42.core.AiProvider.CLAUDE) {
            Labeled(if (setup?.hasClaudeKey == true) "Claude-Schlüssel (gespeichert, neu eintragen zum Ändern)" else "Claude-Schlüssel (sk-ant-…)", claudeKey, secret = true) { claudeKey = it.trim() }
            T("Den Schlüssel gibt es auf console.anthropic.com unter „API Keys“. Er bleibt verschlüsselt auf diesem Telefon.", size = 12.5f, color = p.text3)
        } else {
            Labeled("Adresse der eigenen KI (z. B. http://server:11434/v1)", localUrl, KeyboardType.Uri) { localUrl = it.trim() }
            Labeled("Modell", localModel) { localModel = it.trim() }
            Labeled(if (setup?.hasLocalKey == true) "Schlüssel (gespeichert)" else "Schlüssel (falls nötig)", localKey, secret = true) { localKey = it.trim() }
        }
        Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            T("Speichern", size = 15f, color = p.link, weight = FontWeight.SemiBold, modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                scope.launch {
                    if (cloud) {
                        Core.call { it.setAiCloud(s.aiProvider, cloudModel, cloudKey) }
                            .onSuccess { setup = it; cloudKey = ""; model.toast(if (it.ready) "KI ist bereit" else if (cloudModel.isEmpty()) "Schlüssel gespeichert. Jetzt ein Modell wählen." else it.hint); loadModels() }
                            .onFailure { model.toast(it.message ?: "Ließ sich nicht speichern") }
                    } else {
                        Core.call { it.setAiSetup(localUrl, localModel, localKey, claudeKey) }
                            .onSuccess { setup = it; claudeKey = ""; localKey = ""; model.toast(if (it.ready) "KI ist bereit" else it.hint) }
                            .onFailure { model.toast(it.message ?: "Ließ sich nicht speichern") }
                    }
                    model.refreshCleanup()
                }
            }.padding(vertical = 6.dp))
        }
        setup?.let { T(it.hint, size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 6.dp)) }
    }
    McpSetupRows(model)
}

/**
 * Stimme von Deep Thought: eingebaute Stimme des Geräts (kostenlos) oder eine natürliche Stimme aus dem
 * Netz (OpenAI oder ElevenLabs, mit eigenem Schlüssel). Der vorgelesene Text geht dann an den Anbieter.
 */
@Composable
private fun VoiceSetupRows(model: AppModel) {
    val p = P
    val scope = rememberCoroutineScope()
    var setup by remember { mutableStateOf<de.klug.mail42.core.VoiceSetup?>(null) }
    var provider by remember { mutableStateOf("") }
    var voice by remember { mutableStateOf("") }
    var key by remember { mutableStateOf("") }
    LaunchedEffect(Unit) { Core.call { it.voiceSetup() }.onSuccess { setup = it; provider = it.provider; voice = it.voice } }
    SwitchRow("Deep Thought spricht", "Antworten laut vorlesen; mit dem Mikrofon wird ein Gespräch daraus", model.voiceOn) { model.changeVoiceOn(it) }
    Choice("Stimme", listOf("" to "Gerät", "openai" to "OpenAI", "elevenlabs" to "ElevenLabs"), provider) { provider = it; key = ""; voice = "" }
    Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        if (provider.isNotEmpty()) {
            val has = if (provider == "openai") setup?.hasOpenaiKey == true else setup?.hasElevenKey == true
            val name = if (provider == "openai") "OpenAI" else "ElevenLabs"
            Labeled(if (has) "$name-Schlüssel (gespeichert, neu eintragen zum Ändern)" else "$name-Schlüssel", key, secret = true) { key = it.trim() }
            if (provider == "openai") {
                Labeled("Stimme (leer = onyx; z. B. alloy, nova, shimmer)", voice) { voice = it.trim() }
            } else {
                // ElevenLabs: Stimmen aus dem eigenen Konto laden, antippen = wählen und gleich probehören.
                var voices by remember { mutableStateOf<List<de.klug.mail42.core.VoiceChoice>>(emptyList()) }
                var loading by remember { mutableStateOf(false) }
                fun load() {
                    loading = true
                    scope.launch {
                        Core.call { it.elevenVoices(key) }
                            .onSuccess { voices = it; if (it.isEmpty()) model.toast("Im Konto sind noch keine Stimmen") }
                            .onFailure { model.toast(it.message ?: "Stimmen ließen sich nicht laden") }
                        loading = false
                    }
                }
                LaunchedEffect(has) { if (has && voices.isEmpty()) load() }
                if (voices.isEmpty()) {
                    T(if (loading) "Stimmen werden geladen …" else "Stimmen aus meinem Konto laden", size = 15f, color = p.link, weight = FontWeight.SemiBold,
                        modifier = Modifier.padding(vertical = 6.dp).clip(RoundedCornerShape(8.dp)).clickable(enabled = !loading) { load() }.padding(vertical = 6.dp))
                } else {
                    T("Stimme wählen (Antippen spielt eine Probe)", size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 6.dp, bottom = 2.dp))
                    for (v in voices) {
                        val chosen = v.id == voice || (voice.isEmpty() && v.id == "JBFqnCBsd6RMkjVDRZzb")
                        Row(
                            Modifier.fillMaxWidth().heightIn(min = 44.dp).clip(RoundedCornerShape(8.dp)).clickable {
                                voice = v.id
                                scope.launch {
                                    Core.call { it.setVoiceSetup(provider, v.id, "", key) }
                                        .onSuccess { setup = it; key = ""; model.speakText("Hallo, ich bin Deep Thought. So klinge ich.") }
                                        .onFailure { model.toast(it.message ?: "Ließ sich nicht speichern") }
                                }
                            }.padding(horizontal = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(Modifier.weight(1f)) {
                                T(v.name, size = 15f, maxLines = 1)
                                if (v.description.isNotEmpty()) T(v.description, size = 12f, color = p.text3, maxLines = 1)
                            }
                            if (chosen) Icon(androidx.compose.material.icons.Icons.Outlined.Check, "Gewählt", tint = p.link, modifier = Modifier.size(18.dp))
                        }
                    }
                }
            }
            T(
                if (provider == "openai") "Den Schlüssel gibt es auf platform.openai.com unter „API keys“." else "Den Schlüssel gibt es auf elevenlabs.io unter Developers, API Keys (Rechte: Text to Speech und Voices lesen). Gesprochen wird mit dem mehrsprachigen Modell, also gutes Deutsch.",
                size = 12.5f, color = p.text3,
            )
        }
        Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            T("Speichern", size = 15f, color = p.link, weight = FontWeight.SemiBold, modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                scope.launch {
                    Core.call { it.setVoiceSetup(provider, voice, if (provider == "openai") key else "", if (provider == "elevenlabs") key else "") }
                        .onSuccess { setup = it; key = ""; model.toast("Stimme gespeichert") }
                        .onFailure { model.toast(it.message ?: "Ließ sich nicht speichern") }
                }
            }.padding(vertical = 6.dp))
            Spacer(Modifier.width(18.dp))
            T("Probehören", size = 15f, color = p.link, weight = FontWeight.SemiBold, modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                model.speakText("Hallo, ich bin Deep Thought. Was kann ich für dich tun?")
            }.padding(vertical = 6.dp))
        }
        setup?.let { T(it.hint, size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 6.dp)) }
    }
}

/**
 * Postfach für Deep Thought: Adresse und Schlüssel des eigenen Postfach-Servers (MCP). Damit kann
 * Deep Thought Mails suchen, lesen und Entwürfe anlegen. Senden fragt Deep Thought immer vorher.
 */
@Composable
private fun McpSetupRows(model: AppModel) {
    val p = P
    val scope = rememberCoroutineScope()
    val context = androidx.compose.ui.platform.LocalContext.current
    var setup by remember { mutableStateOf<de.klug.mail42.core.McpSetup?>(null) }
    var url by remember { mutableStateOf("") }
    var token by remember { mutableStateOf("") }
    var status by remember { mutableStateOf("") }
    var signingIn by remember { mutableStateOf(false) }
    var withKey by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { Core.call { it.mcpSetup() }.onSuccess { setup = it; url = it.url; withKey = it.hasToken } }
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { if (signingIn) Thread { runCatching { Core.e.mcpSignInCancel() } }.start() } }
    Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        T("Postfach für Deep Thought", size = 15.5f, weight = FontWeight.SemiBold)
        T("Deep Thought sucht und liest Mails über euren Server (MCP). Senden und Löschen nur nach Rückfrage.", size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 2.dp, bottom = 8.dp))
        Labeled("Adresse des Postfach-Servers (https://…)", url, KeyboardType.Uri) { url = it.trim() }
        val s = setup
        if (s?.signedIn == true && s.url == url) {
            T("Angemeldet. Deep Thought kann ins Postfach schauen.", size = 13f, color = p.text2, modifier = Modifier.padding(bottom = 4.dp))
        }
        Row(Modifier.padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(18.dp)) {
            if (s?.signedIn == true && s.url == url) {
                T("Abmelden", size = 15f, color = p.link, weight = FontWeight.SemiBold, modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                    scope.launch { Core.call { it.mcpSignOut() }.onSuccess { setup = it; status = "Abgemeldet." } }
                }.padding(vertical = 6.dp))
            } else if (!signingIn) {
                // Anmelden im Browser: Adresse eintragen, tippen, im Browser anmelden, fertig.
                T("Anmelden", size = 15f, color = p.link, weight = FontWeight.SemiBold, modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                    status = "Frage den Server …"
                    scope.launch {
                        Core.call { it.mcpSignInBegin(url) }.onSuccess { page ->
                            signingIn = true
                            status = "Bitte im Browser anmelden. Danach geht es hier von selbst weiter."
                            runCatching {
                                context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(page)))
                            }
                            Core.call { it.mcpSignInFinish() }
                                .onSuccess { setup = it; token = ""; withKey = false; status = "Angemeldet. Deep Thought ist verbunden." }
                                .onFailure { status = it.message ?: "Anmeldung nicht abgeschlossen" }
                            signingIn = false
                        }.onFailure { status = it.message ?: "Anmeldung kann nicht starten" }
                    }
                }.padding(vertical = 6.dp))
            } else {
                T("Abbrechen", size = 15f, color = p.link, modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                    Thread { runCatching { Core.e.mcpSignInCancel() } }.start()
                }.padding(vertical = 6.dp))
            }
            T("Verbindung prüfen", size = 15f, color = p.link, modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                status = "Prüfe …"
                scope.launch {
                    if (url != setup?.url) Core.call { it.setMcpSetup(url, "") }.onSuccess { setup = it }
                    Core.call { it.mcpCheck() }
                        .onSuccess { status = it }
                        .onFailure { status = it.message ?: "Keine Verbindung" }
                }
            }.padding(vertical = 6.dp))
        }
        if (status.isNotEmpty()) T(status, size = 12.5f, color = p.text3, modifier = Modifier.padding(top = 4.dp))
        // Für Server ohne Anmeldung im Browser: fester Zugangsschlüssel.
        T(if (withKey) "Fester Zugangsschlüssel" else "Stattdessen festen Zugangsschlüssel verwenden", size = 13.5f, color = if (withKey) p.text else p.link,
            modifier = Modifier.padding(top = 12.dp).clip(RoundedCornerShape(8.dp)).clickable { withKey = !withKey }.padding(vertical = 6.dp))
        if (setup?.hasToken == true) {
            T("Gespeicherten Schlüssel löschen", size = 13.5f, color = p.danger, modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                scope.launch {
                    Core.call { it.setMcpSetup(url, "-") }
                        .onSuccess { setup = it; token = ""; status = "Fester Schlüssel gelöscht. Jetzt „Anmelden“ tippen." }
                }
            }.padding(vertical = 6.dp))
        }
        if (withKey) {
            Labeled(if (setup?.hasToken == true) "Zugangsschlüssel (gespeichert, neu eintragen zum Ändern)" else "Zugangsschlüssel", token, secret = true) { token = it.trim() }
            T("Speichern", size = 15f, color = p.link, weight = FontWeight.SemiBold, modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                scope.launch {
                    Core.call { it.setMcpSetup(url, token) }
                        .onSuccess { setup = it; token = ""; status = if (it.url.isEmpty()) "Postfach-Zugriff ist aus." else "Gespeichert." }
                        .onFailure { status = it.message ?: "Ließ sich nicht speichern" }
                }
            }.padding(vertical = 6.dp))
        }
    }
}

@Composable
private fun Labeled(label: String, value: String, type: KeyboardType = KeyboardType.Text, secret: Boolean = false, onChange: (String) -> Unit) {
    // Kai, 12.12.2026: Passwörter und Schlüssel lassen sich wie überall mit dem Auge sichtbar machen.
    var visible by remember { mutableStateOf(false) }
    OutlinedTextField(
        trailingIcon = if (secret) {
            {
                androidx.compose.material3.IconButton(onClick = { visible = !visible }) {
                    androidx.compose.material3.Icon(
                        if (visible) androidx.compose.material.icons.Icons.Outlined.VisibilityOff else androidx.compose.material.icons.Icons.Outlined.Visibility,
                        if (visible) "Verbergen" else "Anzeigen", tint = P.text2,
                    )
                }
            }
        } else null,
        value = value,
        onValueChange = onChange,
        label = { T(label, size = 13f, color = P.text3) },
        singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = type),
        visualTransformation = if (secret && !visible) PasswordVisualTransformation() else androidx.compose.ui.text.input.VisualTransformation.None,
        modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
        textStyle = androidx.compose.ui.text.TextStyle(fontFamily = Fonts.ui, fontSize = 15.sp, color = P.text),
        colors = fieldColors(),
        shape = RoundedCornerShape(12.dp),
    )
}

/** Einstellungen › Kalender: alle eingebundenen Kalender mit Schaltern, und neue einbinden
 *  (Google je Konto, iCloud, eigener CalDAV-Server, Kalender-Abo per Link). */
@Composable
private fun CalendarSourcesRows(model: AppModel) {
    val p = P
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = rememberCoroutineScope()
    var reload by remember { mutableStateOf(0) }
    var connections by remember { mutableStateOf<List<de.klug.mail42.core.DavConnection>>(emptyList()) }
    var calendars by remember { mutableStateOf<List<de.klug.mail42.core.CalendarInfo>>(emptyList()) }
    var google by remember { mutableStateOf<List<Pair<de.klug.mail42.core.Account, Boolean>>>(emptyList()) }
    LaunchedEffect(model.calendarVersion, reload, model.oauthWaiting) {
        Core.call { e ->
            val dav = e.davConnections()
            val open = e.calendarAccounts().map { it.id }.toSet()
            // Google-Konten ohne Kalenderverbindung: true = schon über Google angemeldet, nur verbinden.
            val g = e.accounts().filter { a -> dav.none { it.accountId == a.id } && (a.id in open || e.oauthProviderFor(a.email) == de.klug.mail42.core.OAuthProvider.GOOGLE) }
                .map { it to (it.id in open) }
            Triple(dav, e.calendars(), g)
        }.onSuccess { (d, c, g) -> connections = d; calendars = c; google = g }
    }
    @Composable
    fun CalendarSwitch(c: de.klug.mail42.core.CalendarInfo) {
        Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 3.dp, bottom = 3.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(10.dp).clip(androidx.compose.foundation.shape.CircleShape).background(runCatching { Color(android.graphics.Color.parseColor(c.color)) }.getOrDefault(p.link)))
            T(c.name, size = 14.5f, maxLines = 1, modifier = Modifier.weight(1f).padding(start = 10.dp))
            SlimSwitch(c.visible, { on -> scope.launch { Core.call { it.setCalendarVisible(c.id, on) }; model.calendarChanged() } })
        }
    }
    Column(Modifier.padding(vertical = 8.dp)) {
        // Auf diesem Gerät
        T("Auf diesem Gerät", size = 15.5f, weight = FontWeight.Medium, modifier = Modifier.padding(start = 16.dp, top = 6.dp, bottom = 2.dp))
        calendars.filter { it.sourceId == 0L }.forEach { CalendarSwitch(it) }
        for (c in connections) {
            val abo = c.url.startsWith("ics:")
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    T(c.name + if (abo) " · Abo" else "", size = 15.5f, weight = FontWeight.Medium, maxLines = 1)
                    T(c.error.ifEmpty { "${c.calendars} Kalender · ${c.lastSyncLabel}" }, size = 12.5f, color = if (c.error.isEmpty()) p.text3 else p.danger, maxLines = 3)
                }
                TextButton(onClick = { model.syncCalendarsNow { reload++ } }) { T(if (model.calendarSyncing) "…" else "Abgleichen", size = 14f, color = p.link) }
                TextButton(onClick = {
                    scope.launch {
                        Core.call { it.removeDavConnection(c.id) }.onSuccess { model.toast("${c.name} getrennt") }
                        model.calendarChanged(); reload++
                    }
                }) { T("Trennen", size = 14f, color = p.danger) }
            }
            calendars.filter { it.sourceId == c.id }.forEach { CalendarSwitch(it) }
        }
        // Google-Konten, die noch nicht verbunden sind
        for ((a, signedIn) in google) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    T("Google · ${a.label.ifEmpty { a.email }}", size = 15.5f, weight = FontWeight.Medium, maxLines = 1)
                    T(if (signedIn) "Noch nicht verbunden" else "Erst einmal mit Google anmelden", size = 12.5f, color = p.text3)
                }
                TextButton(onClick = {
                    if (signedIn) model.connectGoogleCalendar(a.id) { reload++ }
                    else model.browserSignIn(context.applicationContext, de.klug.mail42.core.OAuthProvider.GOOGLE, a.label, a.email) { id -> model.connectGoogleCalendar(id) { reload++ } }
                }) { T(if (model.oauthWaiting) "Warte …" else if (signedIn) "Verbinden" else "Anmelden", size = 14f, color = p.link, weight = FontWeight.SemiBold) }
            }
        }
        if (model.oauthError.isNotEmpty()) T(model.oauthError, size = 13f, color = p.danger, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))

        // Neu einbinden
        var kind by remember { mutableStateOf("") }
        T("Kalender hinzufügen", size = 15.5f, weight = FontWeight.Medium, modifier = Modifier.padding(start = 16.dp, top = 22.dp, bottom = 8.dp))
        Row(Modifier.padding(horizontal = 16.dp).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            // Kai 13.12.2026: Google-Kalender auch ohne Google-Mailkonto.
            Pill("Google", filled = kind == "google") { kind = if (kind == "google") "" else "google" }
            Pill("Link (Abo)", filled = kind == "abo") { kind = if (kind == "abo") "" else "abo" }
            Pill("iCloud", filled = kind == "icloud") { kind = if (kind == "icloud") "" else "icloud" }
            Pill("CalDAV-Server", filled = kind == "caldav") { kind = if (kind == "caldav") "" else "caldav" }
        }
        if (kind == "google") {
            var mail by remember { mutableStateOf("") }
            Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                T("Nur Kalender und Kontakte von Google, ohne die Mails. Du meldest dich einmal im Browser an.", size = 12.5f, color = p.text3, modifier = Modifier.padding(bottom = 6.dp))
                Labeled("Google-Adresse", mail, KeyboardType.Email) { mail = it.trim() }
                Pill(if (model.oauthWaiting) "Warte auf Google …" else "Mit Google anmelden", filled = true, modifier = Modifier.padding(top = 6.dp)) {
                    if (model.oauthWaiting) model.cancelBrowserSignIn()
                    else model.googleCalendarSignIn(context.applicationContext, mail) { kind = ""; reload++ }
                }
            }
        } else if (kind.isNotEmpty()) {
            var url by remember(kind) { mutableStateOf(if (kind == "icloud") "https://caldav.icloud.com" else "") }
            var user by remember(kind) { mutableStateOf("") }
            var pass by remember(kind) { mutableStateOf("") }
            var name by remember(kind) { mutableStateOf("") }
            var busy by remember(kind) { mutableStateOf(false) }
            var error by remember(kind) { mutableStateOf("") }
            Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                T(when (kind) {
                    "abo" -> "Link zu einem Kalender (.ics oder webcal://), z. B. Feiertage, Schulferien oder ein geteilter Kalender. Nur zum Ansehen."
                    "icloud" -> "Apple-ID und ein App-spezifisches Passwort (appleid.apple.com › Anmeldung und Sicherheit › App-spezifische Passwörter)."
                    else -> "Adresse des Servers (z. B. Nextcloud, Synology, mailbox.org), Benutzername und Passwort."
                }, size = 12.5f, color = p.text3, modifier = Modifier.padding(bottom = 6.dp))
                if (kind != "icloud") Labeled(if (kind == "abo") "Link" else "Adresse", url, KeyboardType.Uri) { url = it.trim() }
                if (kind == "abo") Labeled("Name (freiwillig)", name) { name = it }
                else {
                    Labeled(if (kind == "icloud") "Apple-ID" else "Benutzername", user, KeyboardType.Email) { user = it.trim() }
                    Labeled(if (kind == "icloud") "App-Passwort" else "Passwort", pass, secret = true) { pass = it }
                }
                if (error.isNotEmpty()) T(error, size = 13f, color = p.danger, modifier = Modifier.padding(vertical = 4.dp))
                Pill(if (busy) "Verbinde …" else "Hinzufügen", filled = true, modifier = Modifier.padding(top = 6.dp)) {
                    if (busy) return@Pill
                    busy = true; error = ""
                    scope.launch {
                        Core.call { e -> if (kind == "abo") e.addCalendarSubscription(url, name) else e.addDavConnection(url, user, pass) }
                            .onSuccess { c -> model.toast("${c.name}: ${c.calendars} Kalender"); kind = ""; model.calendarChanged(); reload++ }
                            .onFailure { error = it.message ?: "Hinzufügen ging nicht" }
                        busy = false
                    }
                }
            }
        }
    }
}
