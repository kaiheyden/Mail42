package de.klug.mail42

import android.net.Uri
import android.provider.OpenableColumns
import android.Manifest
import android.content.pm.PackageManager
import android.provider.ContactsContract
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.core.content.ContextCompat
import kotlinx.coroutines.delay
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.border
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.AttachFile
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.Draft
import de.klug.mail42.core.DraftAttachment
import de.klug.mail42.core.DraftKind
import de.klug.mail42.core.LaterOption
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/** Neue Mail, Antwort oder Weiterleitung schreiben. „Zurück“ legt einen Entwurf ab, wenn etwas drinsteht. */
@Composable
fun ComposeScreen(model: AppModel, start: Draft) {
    val p = P
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var draft by remember(start) { mutableStateOf(start) }
    val editor = remember(start) { RichEditorState() }
    var showCc by remember { mutableStateOf(start.cc.isNotEmpty() || start.bcc.isNotEmpty()) }
    var suggestions by remember { mutableStateOf<List<String>>(emptyList()) }
    // Wofür gerade Vorschläge gesucht werden: „to“ oder „cc“, und mit welchem Text.
    var suggestFor by remember { mutableStateOf("") }
    var query by remember { mutableStateOf("") }
    var askedContacts by remember { mutableStateOf(false) }
    var contactsAllowed by remember {
        mutableStateOf(ContextCompat.checkSelfPermission(context, Manifest.permission.READ_CONTACTS) == PackageManager.PERMISSION_GRANTED)
    }
    val contactsPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { contactsAllowed = it }
    // Erst suchen, wenn kurz nicht getippt wird; eine neue Eingabe bricht die alte Suche ab.
    LaunchedEffect(query, suggestFor, contactsAllowed) {
        if (query.length < 2) { suggestions = emptyList(); return@LaunchedEffect }
        delay(120)
        val fromMail = Core.call { it.suggestContacts(query) }.getOrDefault(emptyList())
        val fromPhone = if (contactsAllowed) withContext(Dispatchers.IO) { phoneContacts(context, query) } else emptyList()
        suggestions = mergeSuggestions(fromMail, fromPhone)
    }
    fun typed(field: String, v: String) {
        suggestFor = field
        query = v.substringAfterLast(',').trim()
        if (!contactsAllowed && !askedContacts && query.isNotEmpty()) {
            askedContacts = true
            contactsPermission.launch(Manifest.permission.READ_CONTACTS)
        }
    }
    fun pick(s: String) {
        fun join(old: String) = old.substringBeforeLast(',', "").trim().let { b -> (if (b.isEmpty()) "" else "$b, ") + s + ", " }
        draft = if (suggestFor == "cc") draft.copy(cc = join(draft.cc)) else draft.copy(to = join(draft.to))
        suggestions = emptyList()
        query = ""
    }
    var laterMenu by remember { mutableStateOf(false) }
    var laterOptions by remember { mutableStateOf<List<LaterOption>>(emptyList()) }
    val accounts = model.accounts
    var accountMenu by remember { mutableStateOf(false) }

    LaunchedEffect(start) {
        laterOptions = Core.call { it.sendLaterOptions() }.getOrDefault(emptyList())
    }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris: List<Uri> ->
        scope.launch {
            val added = withContext(Dispatchers.IO) { uris.mapNotNull { copyToCache(context, it) } }
            draft = draft.copy(attachments = draft.attachments + added)
        }
    }

    // Diktieren: Mail42 hört zu, Deep Thought macht daraus eine saubere Mail.
    // Der Text kommt als Entwurf über die Signatur, gesendet wird nur auf Knopfdruck.
    var polishing by remember { mutableStateOf(false) }
    // Rechtschreibprüfung (Kai 14.12.2026): Ergebnis und noch offene Korrekturen.
    var checking by remember { mutableStateOf(false) }
    var check by remember { mutableStateOf<de.klug.mail42.core.TextCheck?>(null) }
    var open by remember { mutableStateOf<List<de.klug.mail42.core.TextFix>>(emptyList()) }
    // Kai 13.12.2026: kein Google-Fenster mehr, Mail42 hört selbst zu (kleine orange Leiste unten).
    fun polish(spoken: String) {
        polishing = true
        scope.launch {
            Core.call { it.aiDictation(draft.originalId, spoken) }.onSuccess { a ->
                editor.prepend(textToEditorHtml(a.text.trim()) + "<br><br>")
                if (a.note.isNotEmpty()) model.toast(a.note)
            }.onFailure { model.toast(it.message ?: "Diktat ging nicht") }
            polishing = false
        }
    }
    val dictate = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { r ->
        val spoken = r.data?.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
        if (spoken.isNullOrBlank()) return@rememberLauncherForActivityResult
        polish(spoken)
    }
    fun dictateWithWindow() {
        val intent = android.content.Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL, android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE, "de-DE")
            .putExtra(android.speech.RecognizerIntent.EXTRA_PROMPT, "Sprich deine Mail, Deep Thought macht sie sauber")
        try { dictate.launch(intent) } catch (_: android.content.ActivityNotFoundException) { model.toast("Keine Spracheingabe auf diesem Gerät") }
    }
    val dictation = remember { Dictation(context, onDone = { polish(it) }, onFail = { model.toast(it) }) }
    DisposableEffect(Unit) { onDispose { dictation.cancel() } }
    fun listenNow() { if (!dictation.start()) dictateWithWindow() }
    val micPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        if (ok) listenNow() else model.toast("Ohne Mikrofon-Freigabe kann Deep Thought nicht zuhören")
    }
    fun startDictation() {
        if (dictation.listening) { dictation.finish(); return }
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) listenNow()
        else micPermission.launch(Manifest.permission.RECORD_AUDIO)
    }

    fun hasContent() = draft.to.isNotBlank() || draft.subject.isNotBlank() || draft.body.isNotBlank() || draft.attachments.isNotEmpty()

    var askClose by remember { mutableStateOf(false) }
    fun leave() {
        // Nur wenn sich wirklich etwas geändert hat: bloßes Öffnen und Schließen legt keinen Entwurf an (Kai 09.12.2026).
        val changed = draft.to != start.to || draft.cc != start.cc || draft.bcc != start.bcc || draft.subject != start.subject ||
            draft.body != start.body || draft.bodyHtml != start.bodyHtml || draft.attachments != start.attachments
        // Kai 13.12.2026: bei einer angefangenen Mail fragen (Entwurf, Verwerfen, Weiter schreiben).
        if (changed && hasContent()) askClose = true else model.closeCompose()
    }

    BackHandler { leave() }
    check?.let { c ->
        CheckDialog(c, open,
            onTake = { f -> editor.replace(f.from, f.to); open = open - f },
            onAll = { open.forEach { f -> editor.replace(f.from, f.to) }; open = emptyList(); check = null },
            onClose = { check = null })
    }
    if (askClose) CloseDialog(
        onSave = { askClose = false; model.saveDraft(draft); model.closeCompose() },
        onDiscard = { askClose = false; model.closeCompose() },
        onStay = { askClose = false },
    )

    Column(Modifier.fillMaxSize().background(p.background).imePadding()) {
        Row(Modifier.fillMaxWidth().statusBarsPadding().height(56.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { leave() }) { Icon(Icons.Outlined.Close, "Schließen", tint = p.text) }
            // Kai 13.12.2026 (Vorschlag A): ruhiger Kopf, nur X, leiser Titel, Büroklammer, „···“ und runder Senden-Knopf.
            T(
                when (draft.kind) {
                    DraftKind.REPLY, DraftKind.REPLY_ALL -> "Antworten"
                    DraftKind.FORWARD -> "Weiterleiten"
                    else -> "Neue Mail"
                },
                size = 15.5f, color = p.text3, maxLines = 1, modifier = Modifier.weight(1f).padding(start = 2.dp),
            )
            IconButton(onClick = { picker.launch(arrayOf("*/*")) }) { Icon(Icons.Outlined.AttachFile, "Anhang", tint = p.text3) }
            Box {
                IconButton(onClick = { laterMenu = true }) { Icon(Icons.Outlined.MoreHoriz, "Mehr", tint = p.text3) }
                Menu42(expanded = laterMenu, onDismissRequest = { laterMenu = false }, containerColor = p.card) {
                    DropdownMenuItem(text = { T("Diktieren", size = 15f) }, onClick = { laterMenu = false; startDictation() })
                    HorizontalDivider(color = p.separator, thickness = 0.5.dp)
                    T("Später senden", size = 13f, color = p.text3, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
                    for (o in laterOptions) {
                        DropdownMenuItem(text = { T(o.label, size = 15f) }, onClick = {
                            laterMenu = false
                            scope.launch {
                                Core.call { it.sendLater(draft, o.at) }.onSuccess { e ->
                                    model.closeCompose()
                                    model.toast("Wird gesendet: ${e.dueLabel}")
                                }.onFailure { model.toast(it.message ?: "Das ging nicht") }
                            }
                        })
                    }
                }
            }
            Box(
                Modifier.padding(start = 2.dp, end = 8.dp).size(40.dp).clip(CircleShape).background(p.text)
                    .clickable(onClickLabel = "Senden") {
                        if (draft.to.isBlank()) model.toast("Bitte einen Empfänger eintragen") else model.send(draft)
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.AutoMirrored.Outlined.Send, "Senden", tint = p.background, modifier = Modifier.size(19.dp))
            }
        }

        Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
            if (accounts.size > 1) {
                val current = accounts.firstOrNull { it.id == draft.accountId }
                Box {
                    Field("Von") {
                        // Kai 13.12.2026: einzeilig, nur der Kontoname (die Adresse steht im Auswahlmenü).
                        T(current?.let { it.label.ifBlank { it.email } } ?: "", size = 15.5f, maxLines = 1,
                            modifier = Modifier.fillMaxWidth().clickable { accountMenu = true }.padding(vertical = 12.dp))
                    }
                    Menu42(expanded = accountMenu, onDismissRequest = { accountMenu = false }, containerColor = p.card) {
                        for (a in accounts) {
                            DropdownMenuItem(text = { T("${a.label} · ${a.email}", size = 15f) }, onClick = {
                                accountMenu = false
                                draft = draft.copy(accountId = a.id)
                            })
                        }
                    }
                }
            }
            Field("An") {
                // Volle Breite: sonst ist das leere Adressfeld nur so breit wie der Cursor und
                // lässt sich kaum antippen.
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    RecipientField(draft.to, Modifier.weight(1f)) { v ->
                        draft = draft.copy(to = v)
                        typed("to", v)
                    }
                    if (!showCc) T("Cc/Bcc", size = 13.5f, color = p.text3, modifier = Modifier.clickable { showCc = true }.padding(8.dp))
                }
            }
            @Composable
            fun SuggestionList(field: String) {
                if (suggestFor != field) return
                for (s in suggestions) {
                    Row(
                        Modifier.fillMaxWidth().clickable { pick(s) }.padding(horizontal = 18.dp, vertical = 10.dp),
                    ) { T(s, size = 14.5f, color = p.text2, maxLines = 1) }
                }
            }
            SuggestionList("to")
            androidx.compose.animation.AnimatedVisibility(
                visible = showCc,
                enter = androidx.compose.animation.expandVertically(Motion.spec()) + androidx.compose.animation.fadeIn(Motion.spec()),
                exit = androidx.compose.animation.shrinkVertically(Motion.spec()) + androidx.compose.animation.fadeOut(Motion.spec()),
            ) { Column {
                Field("Cc") { RecipientField(draft.cc, Modifier.fillMaxWidth()) { draft = draft.copy(cc = it); typed("cc", it) } }
                SuggestionList("cc")
                Field("Bcc") { RecipientField(draft.bcc, Modifier.fillMaxWidth()) { draft = draft.copy(bcc = it) } }
            } }
            Field("Betreff") { Input(draft.subject, Modifier.fillMaxWidth()) { draft = draft.copy(subject = it) } }
            for (a in draft.attachments) {
                Row(Modifier.padding(horizontal = 18.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.AttachFile, null, tint = p.text2, modifier = Modifier.size(18.dp))
                    T(a.name, size = 14f, modifier = Modifier.padding(start = 8.dp).weight(1f), maxLines = 1)
                    T(a.sizeLabel, size = 12.5f, color = p.text3)
                    IconButton(onClick = { draft = draft.copy(attachments = draft.attachments - a) }) {
                        Icon(Icons.Outlined.Close, "Entfernen", tint = p.text3, modifier = Modifier.size(18.dp))
                    }
                }
            }
            // Kai 13.12.2026: Formatierung wie in einer Textverarbeitung. Der Text liegt im kleinen Editor,
            // body bleibt der reine Text (für KI, Vorschau, Textteil der Mail), bodyHtml die Formatierung.
            RichEditor(
                state = editor,
                initialHtml = remember(start) { start.bodyHtml.ifBlank { textToEditorHtml(start.body) } },
                textColor = p.text,
                linkColor = p.link,
                fontScale = p.scale,
                onChange = { html, text -> draft = draft.copy(body = text, bodyHtml = html) },
                modifier = Modifier.fillMaxWidth().heightIn(min = 190.dp),
            )
            if (draft.historyText.isNotBlank()) {
                // Der ganze Verlauf steht direkt darunter, ohne Aufklappen (Kai 14.12.2026). Nur ruhig angezeigt:
                // ohne lange Links und Leerblöcke.
                val clean = remember(draft.historyText) { tidyQuote(draft.historyText) }
                Column(Modifier.padding(horizontal = 18.dp).padding(bottom = 24.dp)) {
                    T(draft.historyLabel, size = 12.5f, color = p.text3)
                    Row(Modifier.padding(top = 6.dp).height(androidx.compose.foundation.layout.IntrinsicSize.Min)) {
                        Box(Modifier.width(2.dp).fillMaxHeight().background(p.separator))
                        // Kai 30.12.2026: im Verlauf Text markieren und kopieren können.
                        androidx.compose.foundation.text.selection.SelectionContainer {
                            T(clean, size = 13.5f, color = p.text2, modifier = Modifier.padding(start = 10.dp), lineHeight = 19.sp)
                        }
                    }
                }
            }
            Box(Modifier.height(12.dp))
        }
        // Formatierung unten über der Tastatur (Kai 13.12.2026), nicht oben unter dem Systemmenü der Textauswahl.
        androidx.compose.animation.AnimatedVisibility(
            visible = dictation.listening || polishing,
            enter = androidx.compose.animation.expandVertically(Motion.spec()) + androidx.compose.animation.fadeIn(Motion.spec()),
            exit = androidx.compose.animation.shrinkVertically(Motion.spec()) + androidx.compose.animation.fadeOut(Motion.spec()),
        ) {
            ListenStrip(listening = dictation.listening, live = dictation.live, onDone = { dictation.finish() }, onCancel = { dictation.cancel() })
        }
        Box(Modifier.fillMaxWidth().height(0.7.dp).background(p.separator))
        FormatBar(editor, Modifier.background(p.background).navigationBarsPadding(), onSpark = { startDictation() }, sparkWorking = dictation.listening || polishing,
            onCheck = {
                checking = true
                scope.launch {
                    Core.call { it.checkText(draft.body) }
                        .onSuccess { check = it; open = it.fixes }
                        .onFailure { model.toast(it.message ?: "Prüfen hat nicht geklappt") }
                    checking = false
                }
            }, checking = checking)
    }
}

@Composable
private fun Field(label: String, content: @Composable () -> Unit) {
    val p = P
    // Kai 16./17.12.2026: Ein Tipp auf „An“, „Betreff“ … oder irgendwo in die Zeile setzt den Cursor ins Feld.
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    val keyboard = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    Column {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 50.dp)
                .clickable(
                    interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() },
                    indication = null,
                ) { runCatching { focus.requestFocus() }; keyboard?.show() }
                .padding(horizontal = 18.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            T(label, size = 14.5f, color = p.text3, modifier = Modifier.width(64.dp))
            Box(Modifier.weight(1f)) {
                androidx.compose.runtime.CompositionLocalProvider(LocalFieldFocus provides focus) { content() }
            }
        }
        HorizontalDivider(color = p.separator, thickness = 0.5.dp, modifier = Modifier.padding(start = 18.dp))
    }
}

/** Das Eingabefeld einer Kopfzeile meldet sich hier an, damit ein Tipp auf die Beschriftung hineinspringt. */
private val LocalFieldFocus = androidx.compose.runtime.compositionLocalOf<androidx.compose.ui.focus.FocusRequester?> { null }

@Composable
private fun Input(value: String, modifier: Modifier, type: KeyboardType = KeyboardType.Text, onChange: (String) -> Unit) {
    val p = P
    // Mit TextFieldValue statt nur Text: so bleiben Cursor und das gerade getippte Wort der Tastatur
    // erhalten. Mit reinem Text verschluckt manche Tastatur Zeichen oder reagiert träge.
    // Cursor am Anfang: lange Adressen und Betreffzeilen zeigen so ihren Anfang, nicht das Ende.
    var field by remember { mutableStateOf(TextFieldValue(value, TextRange(0))) }
    if (field.text != value) field = TextFieldValue(value, TextRange(value.length))
    BasicTextField(
        value = field,
        onValueChange = {
            field = it
            if (it.text != value) onChange(it.text)
        },
        singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = type, autoCorrectEnabled = type != KeyboardType.Email),
        textStyle = TextStyle(color = p.text, fontSize = (15.5f * p.scale).sp, fontFamily = Fonts.ui),
        cursorBrush = SolidColor(p.brand),
        modifier = modifier.then(LocalFieldFocus.current?.let { Modifier.focusRequester(it) } ?: Modifier)
            .heightIn(min = 48.dp).padding(vertical = 12.dp),
    )
}

/** Empfänger aufteilen: Komma oder Semikolon, aber nicht in "…" oder <…>. */
internal fun splitRecipients(value: String): List<String> {
    val out = mutableListOf<String>()
    val cur = StringBuilder()
    var quote = false
    var angle = false
    for (c in value) {
        when {
            c == '"' -> { quote = !quote; cur.append(c) }
            c == '<' -> { angle = true; cur.append(c) }
            c == '>' -> { angle = false; cur.append(c) }
            (c == ',' || c == ';') && !quote && !angle -> { out.add(cur.toString().trim()); cur.clear() }
            else -> cur.append(c)
        }
    }
    out.add(cur.toString().trim())
    return out.filter { it.isNotEmpty() }
}

/** „Anna Schmidt <anna@x.de>“ → („Anna Schmidt“, „anna@x.de“); ohne Namen bleibt die Adresse. */
internal fun recipientParts(entry: String): Pair<String, String> {
    val m = Regex("""^\s*"?([^"<]*?)"?\s*<([^>]+)>\s*$""").find(entry)
    if (m != null) {
        val email = m.groupValues[2].trim()
        return (m.groupValues[1].trim().ifEmpty { email }) to email
    }
    return entry.trim() to entry.trim()
}

/**
 * Empfänger als dezente Namens-Chips (Kai 13.12.2026: „die komplette Adresse ausblenden, der Name reicht“).
 * Antippen zeigt die Adresse und „Entfernen“. Ohne Namen steht die Adresse da. Getippt wird dahinter weiter;
 * ein Komma oder eine Auswahl aus den Vorschlägen macht daraus einen Chip.
 */
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun RecipientField(value: String, modifier: Modifier, onChange: (String) -> Unit) {
    val p = P
    val parts = splitRecipients(value)
    val trimmed = value.trimEnd()
    // Vorbelegte Empfänger (Antworten, Weiterleiten, Entwurf) sind fertig: alle als Chips zeigen (15.12.2026).
    val first = remember { value }
    val open = parts.isNotEmpty() && !(trimmed.endsWith(",") || trimmed.endsWith(";")) && value != first
    val chips = if (open) parts.dropLast(1) else parts
    val typing = if (open) parts.last() else ""
    fun build(list: List<String>, t: String) = list.joinToString(", ") + (if (list.isNotEmpty()) ", " else "") + t
    var shown by remember { mutableStateOf<Int?>(null) }
    // Rücktaste im leeren Feld (Kai 14.12.2026, wie am Mac): erst markiert sie den letzten Empfänger, dann löscht sie ihn.
    var marked by remember { mutableStateOf(false) }
    if (marked && (typing.isNotEmpty() || chips.isEmpty())) marked = false
    androidx.compose.foundation.layout.FlowRow(
        modifier,
        horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(6.dp),
        verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center,
    ) {
        chips.forEachIndexed { i, c ->
            val (name, email) = recipientParts(c)
            Box(Modifier.align(Alignment.CenterVertically).padding(vertical = 4.dp)) {
                val hot = marked && i == chips.lastIndex
                Box(
                    Modifier.clip(RoundedCornerShape(14.dp)).background(if (hot) p.link.copy(alpha = 0.28f) else p.text.copy(alpha = 0.07f))
                        .clickable { shown = i }.padding(horizontal = 11.dp, vertical = 6.dp),
                ) { T(name, size = 14.5f, maxLines = 1) }
                Menu42(expanded = shown == i, onDismissRequest = { shown = null }, containerColor = p.card) {
                    T(email, size = 13.5f, color = p.text2, modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
                    DropdownMenuItem(text = { T("Entfernen", size = 15f, color = p.danger) }, onClick = {
                        shown = null
                        onChange(build(chips.filterIndexed { j, _ -> j != i }, typing))
                    })
                }
            }
        }
        Input(
            typing,
            Modifier.weight(1f).widthIn(min = 90.dp).onPreviewKeyEvent { e ->
                val back = e.key == androidx.compose.ui.input.key.Key.Backspace
                if (!back || typing.isNotEmpty() || chips.isEmpty()) {
                    if (e.type == androidx.compose.ui.input.key.KeyEventType.KeyDown && !back) marked = false
                    false
                } else {
                    if (e.type == androidx.compose.ui.input.key.KeyEventType.KeyDown) {
                        if (marked) {
                            marked = false
                            onChange(build(chips.dropLast(1), ""))
                        } else {
                            marked = true
                        }
                    }
                    true
                }
            },
            KeyboardType.Email,
        ) { t -> marked = false; onChange(build(chips, t)) }
    }
}

/** Zitat nur für die Anzeige aufräumen: Links in Klammern weg, nackte Links auf die Domain kürzen, Leerblöcke raus. */
private fun tidyQuote(text: String): String {
    var t = text.replace("\r", "")
    t = Regex("""\s*\(\s*https?://[^)\s]+\s*\)""").replace(t, "")
    t = Regex("""<https?://[^>\s]+>""").replace(t, "")
    t = Regex("""https?://([^/\s)]+)[^\s)]*""").replace(t) { it.groupValues[1].removePrefix("www.") }
    t = t.lines().joinToString("\n") { Regex("""[ \t\u00A0]+""").replace(it, " ").trim() }
    t = Regex("""\n{3,}""").replace(t, "\n\n")
    return t.trim()
}

/** Adressen aus den Kontakten des Telefons, die zur Eingabe passen („Name <adresse>“). */
private fun phoneContacts(context: android.content.Context, query: String): List<String> = try {
    val uri = Uri.withAppendedPath(ContactsContract.CommonDataKinds.Email.CONTENT_FILTER_URI, Uri.encode(query))
    val out = mutableListOf<String>()
    context.contentResolver.query(
        uri,
        arrayOf(ContactsContract.CommonDataKinds.Email.DISPLAY_NAME_PRIMARY, ContactsContract.CommonDataKinds.Email.ADDRESS),
        null, null, null,
    )?.use { c ->
        while (c.moveToNext() && out.size < 12) {
            val name = c.getString(0)?.trim().orEmpty()
            val address = c.getString(1)?.trim().orEmpty()
            if (address.isEmpty()) continue
            out += if (name.isEmpty() || name == address) address else "$name <$address>"
        }
    }
    out
} catch (e: Exception) {
    Core.log("Kontakte des Telefons: ${e.message}")
    emptyList()
}

/** Vorschläge aus Mails und Telefon zusammenführen, ohne dieselbe Adresse doppelt. Höchstens 8. */
private fun mergeSuggestions(a: List<String>, b: List<String>): List<String> {
    fun address(s: String) = s.substringAfterLast('<').trimEnd('>').trim().lowercase()
    val out = mutableListOf<String>()
    for (s in a + b) if (out.none { address(it) == address(s) }) out += s
    return out.take(8)
}

/** Eine gewählte Datei für den Kern greifbar machen: Er braucht einen echten Pfad. */
private fun copyToCache(context: android.content.Context, uri: Uri): DraftAttachment? = try {
    var name = "Anhang"
    var size = 0L
    context.contentResolver.query(uri, null, null, null, null)?.use { c ->
        if (c.moveToFirst()) {
            val n = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            val s = c.getColumnIndex(OpenableColumns.SIZE)
            if (n >= 0) name = c.getString(n) ?: name
            if (s >= 0) size = c.getLong(s)
        }
    }
    val dir = File(context.cacheDir, "senden/${System.nanoTime()}").apply { mkdirs() }
    val file = File(dir, name.replace(Regex("[\\\\/:*?\"<>|]"), "_"))
    context.contentResolver.openInputStream(uri)?.use { input -> file.outputStream().use { input.copyTo(it) } }
    if (size <= 0) size = file.length()
    DraftAttachment(name = name, path = file.absolutePath, originalIndex = -1, sizeLabel = sizeLabel(size))
} catch (e: Exception) {
    Core.log("Anhang: ${e.message}")
    null
}

private fun sizeLabel(bytes: Long): String = when {
    bytes >= 1024 * 1024 -> String.format(java.util.Locale.GERMANY, "%.1f MB", bytes / 1048576.0)
    bytes >= 1024 -> "${bytes / 1024} KB"
    else -> "$bytes Byte"
}

/** Frage beim Schließen einer angefangenen Mail, wie in anderen Mail-Programmen. */
@Composable
private fun CloseDialog(onSave: () -> Unit, onDiscard: () -> Unit, onStay: () -> Unit) {
    val p = P
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onStay,
        containerColor = p.card,
        title = { T("Mail schließen?", size = 18f, weight = FontWeight.SemiBold) },
        text = {
            Column {
                T("Die Mail ist noch nicht gesendet.", size = 14f, color = p.text2)
                Column(Modifier.padding(top = 14.dp)) {
                    CloseChoice("Als Entwurf speichern", p.accent, onSave)
                    CloseChoice("Verwerfen", p.danger, onDiscard)
                    CloseChoice("Weiter schreiben", p.text2, onStay)
                }
            }
        },
        confirmButton = {},
    )
}

/** Ergebnis der Rechtschreibprüfung: jede Korrektur einzeln übernehmen oder alle auf einmal. */
@Composable
private fun CheckDialog(
    check: de.klug.mail42.core.TextCheck,
    open: List<de.klug.mail42.core.TextFix>,
    onTake: (de.klug.mail42.core.TextFix) -> Unit,
    onAll: () -> Unit,
    onClose: () -> Unit,
) {
    val p = P
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onClose,
        containerColor = p.card,
        title = { T(if (open.isEmpty()) "Alles in Ordnung" else "Rechtschreibung", size = 18f, weight = FontWeight.SemiBold) },
        text = {
            Column(Modifier.heightIn(max = 420.dp).verticalScroll(rememberScrollState())) {
                if (open.isEmpty()) T(if (check.fixes.isEmpty()) "Keine Fehler gefunden." else "Alle Korrekturen sind übernommen.", size = 14.5f, color = p.text2)
                for (f in open) {
                    Row(Modifier.fillMaxWidth().padding(vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            androidx.compose.material3.Text(f.from, color = p.danger, fontSize = (14.5f * p.scale).sp, fontFamily = Fonts.ui, maxLines = 2,
                                textDecoration = androidx.compose.ui.text.style.TextDecoration.LineThrough)
                            T(f.to, size = 14.5f, color = p.success, weight = FontWeight.Medium, maxLines = 2)
                            if (f.why.isNotEmpty()) T(f.why, size = 12f, color = p.text3, maxLines = 1)
                        }
                        T("Übernehmen", size = 13.5f, color = p.link,
                            modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable { onTake(f) }.padding(horizontal = 8.dp, vertical = 8.dp))
                    }
                }
                if (check.note.isNotEmpty()) T(check.note, size = 12f, color = p.text3, modifier = Modifier.padding(top = 10.dp))
            }
        },
        confirmButton = {
            if (open.size > 1) T("Alle übernehmen", size = 15f, color = p.link, weight = FontWeight.Medium,
                modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable(onClick = onAll).padding(10.dp))
        },
        dismissButton = {
            T("Fertig", size = 15f, color = p.text2, modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable(onClick = onClose).padding(10.dp))
        },
    )
}

@Composable
private fun CloseChoice(label: String, color: androidx.compose.ui.graphics.Color, onClick: () -> Unit) {
    T(label, size = 16f, weight = FontWeight.Medium, color = color,
        modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable(onClick = onClick).padding(vertical = 12.dp, horizontal = 4.dp))
}

/** Kleine orange Leiste beim Diktieren: „Deep Thought hört zu …“ mit den erkannten Worten, „Fertig“ rechts. */
@Composable
private fun ListenStrip(listening: Boolean, live: String, onDone: () -> Unit, onCancel: () -> Unit) {
    val p = P
    val dark = p.background.luminance() < 0.3f
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp).clip(RoundedCornerShape(16.dp))
            .background(if (dark) Color(0xFF2A1A0E) else Color(0xFFFFF4EA))
            .border(0.7.dp, if (dark) Color(0xFF5A3418) else Color(0xFFFFD9B8), RoundedCornerShape(16.dp))
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        OrangeOrb(Modifier.size(20.dp), moving = true)
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            T(if (listening) "Deep Thought hört zu …" else "Deep Thought schreibt die Mail …", size = 14.5f,
                color = if (dark) Color(0xFFFFE2C4) else Color(0xFF2A1406))
            val hint = if (!listening) "Gleich fertig" else live.ifBlank { "Sprich einfach, dann „Fertig“ tippen" }
            T(hint, size = 13f, maxLines = 2, color = if (dark) Color(0xFFC79A76) else Color(0xFF9A7A62), modifier = Modifier.padding(top = 2.dp))
        }
        if (listening) {
            T("Abbrechen", size = 13.5f, color = if (dark) Color(0xFFC79A76) else Color(0xFF9A7A62),
                modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable(onClick = onCancel).padding(horizontal = 8.dp, vertical = 6.dp))
            T("Fertig", size = 14.5f, weight = FontWeight.SemiBold, color = Color(0xFFC2410C),
                modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable(onClick = onDone).padding(horizontal = 8.dp, vertical = 6.dp))
        }
    }
}
