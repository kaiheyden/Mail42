package de.klug.mail42

import androidx.compose.animation.animateContentSize

import androidx.compose.foundation.interaction.MutableInteractionSource

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.windowInsetsTopHeight
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.automirrored.outlined.Article
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.animation.core.tween
import androidx.compose.ui.graphics.graphicsLayer
import android.provider.DocumentsContract
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.FilterAlt
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Forward
import androidx.compose.material.icons.automirrored.outlined.Reply
import androidx.compose.material.icons.automirrored.outlined.ReplyAll
import androidx.compose.material.icons.outlined.Archive
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.EventAvailable
import androidx.compose.material.icons.outlined.Category
import androidx.compose.material.icons.outlined.AttachFile
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.DriveFileMove
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.MarkEmailUnread
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.Unsubscribe
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.DropdownMenu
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.FileProvider
import de.klug.mail42.core.InviteAnswer
import de.klug.mail42.core.MessageDetail
import de.klug.mail42.core.UnsubscribeWay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/**
 * Eine Mail lesen, ruhig und aufgeräumt: kompakter Kopf (Tipp zeigt Details), unten eine Leiste
 * mit Archiv, Löschen, Antworten und Weiterleiten, oben nur Zurück und „…“. Beim Lesen nach unten
 * blenden beide Leisten aus, beim Hochwischen wieder ein. Seitlich wischen blättert zur nächsten Mail.
 */
@Composable
fun ReaderScreen(model: AppModel, id: Long) {
    val p = P
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var detail by remember(id) { mutableStateOf<MessageDetail?>(null) }
    var reload by remember(id) { mutableStateOf(0) }
    var images by remember(id) { mutableStateOf(false) }
    var more by remember { mutableStateOf(false) }
    var moving by remember { mutableStateOf(false) }
    var team by remember { mutableStateOf(false) }
    var summary by remember(id) { mutableStateOf<String?>(null) }
    // Antwortketten zeigt Mail42 aufgeräumt; „Original anzeigen“ im Menü schaltet um.
    var original by remember(id) { mutableStateOf(model.openOriginal == id).also { if (model.openOriginal == id) model.openOriginal = 0L } }
    // Mailketten als Chat (Schalter in den Einstellungen); eigene Antworten erscheinen gleich als Blase.
    var chat by remember(id) { mutableStateOf<de.klug.mail42.core.ChatView?>(null) }
    val pending = remember(id) { androidx.compose.runtime.mutableStateListOf<String>() }
    // Anhänge speichern: erst den Zielordner wählen lassen, dann die gemerkten Anhänge dort ablegen.
    val pictures = remember(id) { androidx.compose.runtime.mutableStateMapOf<Int, androidx.compose.ui.graphics.ImageBitmap>() }
    val thumbs = remember(id) { androidx.compose.runtime.mutableStateMapOf<Int, androidx.compose.ui.graphics.ImageBitmap>() }
    var viewing by remember(id) { mutableStateOf<Int?>(null) }
    var pdfOpen by remember(id) { mutableStateOf<Int?>(null) }
    var officeOpen by remember(id) { mutableStateOf<Int?>(null) }
    var toSave by remember { mutableStateOf<List<Int>>(emptyList()) }
    val folderPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { tree ->
        val wanted = toSave
        toSave = emptyList()
        val list = detail?.attachments ?: return@rememberLauncherForActivityResult
        if (tree != null && wanted.isNotEmpty()) {
            lastSaveFolder = tree
            scope.launch { saveAttachments(context, model, id, wanted, list, tree) }
        }
    }
    fun save(indexes: List<Int>) {
        toSave = indexes
        try { folderPicker.launch(lastSaveFolder) } catch (_: ActivityNotFoundException) { model.toast("Keine Ordnerauswahl auf diesem Gerät") }
    }

    // Kai 13.12.2026: abgelegte Anhänge tragen auf der Kachel einen kleinen Haken.
    var filed by remember(id) { mutableStateOf<List<de.klug.mail42.core.FiledItem>>(emptyList()) }
    LaunchedEffect(id, model.filingVersion) { filed = Core.call { it.filingForMessage(id) }.getOrDefault(emptyList()) }
    LaunchedEffect(id, images, p.dark, reload) {
        val isDraft = Core.call { it.isDraft(id) }.getOrDefault(false)
        if (isDraft) {
            model.editDraft(id)
            return@LaunchedEffect
        }
        // Vorgeladen? Dann steht die Mail sofort da, ohne Warten.
        val ready = if (!images) model.preparedDetail(id, p.dark) else null
        model.forgetPrepared(id)
        (if (ready != null) Result.success(ready) else Core.call { it.messageDetail(id, p.dark, images) }).onSuccess { d ->
            detail = d
            if (d.unread) {
                Core.quiet("Gelesen") { it.setRead(id, true) }
            }
        }.onFailure { model.toast(it.message ?: "Die Mail ließ sich nicht öffnen"); model.back() }
    }

    LaunchedEffect(id, model.chatView, reload) {
        chat = if (model.chatView) Core.call { it.chatView(id) }.getOrNull() else null
    }

    // Leisten aus- und einblenden: nach unten lesen blendet aus, hochwischen blendet ein.
    val scroll = rememberScrollState()
    var barsHidden by remember { mutableStateOf(false) }
    LaunchedEffect(id) { barsHidden = false; scroll.scrollTo(0) }
    val bars = remember {
        object : NestedScrollConnection {
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                if (available.y < -4f) barsHidden = true else if (available.y > 4f) barsHidden = false
                return Offset.Zero
            }
        }
    }
    val hide by androidx.compose.animation.core.animateFloatAsState(if (barsHidden && scroll.value > 0) 1f else 0f, tween(Motion.MS), label = "leisten")

    // Seitlich wischen: nächste (nach links) oder vorige Mail (nach rechts) aus der Liste.
    val slide = remember { Animatable(0f) }
    val rows = model.rows
    val at = rows.indexOfFirst { it.id == id }
    val newer = if (at > 0) rows[at - 1].id else null
    val older = if (at >= 0) rows.getOrNull(at + 1)?.id else null

    val d = detail
    val c = chat?.takeIf { !original }
    // KI-aufbereitete Fassung (Kai): ein Aufruf pro Mail, der Kern merkt sie sich. Geht es nicht, bleibt die normale Ansicht.
    val tidyOn = model.aiTidy && model.settings?.aiEnabled == true && chat == null
    var tidy by remember(id) { mutableStateOf<de.klug.mail42.core.AiTidy?>(null) }
    var tidyBusy by remember(id) { mutableStateOf(false) }
    LaunchedEffect(id, tidyOn) {
        if (!tidyOn) { tidy = null; return@LaunchedEffect }
        tidyBusy = true
        tidy = Core.call { it.aiTidy(id) }.getOrNull()
        tidyBusy = false
    }
    // Im Chat steht die neueste Nachricht unten: dorthin springen, sobald er da ist.
    LaunchedEffect(c, pending.size) { if (c != null) { kotlinx.coroutines.delay(60); scroll.animateScrollTo(scroll.maxValue) } }
    // Inhalt blendet weich ein, sobald er da ist, statt hart aufzuspringen.
    val shown by androidx.compose.animation.core.animateFloatAsState(if (d == null) 0f else 1f, tween(Motion.MS), label = "inhalt")
    BoxWithConstraints(Modifier.fillMaxSize().background(p.background)) {
        val widthPx = constraints.maxWidth.toFloat()
        Column(
            Modifier.fillMaxSize()
                .graphicsLayer { translationX = slide.value; alpha = shown * (1f - (kotlin.math.abs(slide.value) / widthPx).coerceIn(0f, 1f) * 0.6f) }
                .pointerInput(id, newer, older) {
                    detectHorizontalDragGestures(
                        onDragEnd = {
                            val target = when {
                                slide.value < -widthPx * 0.22f -> older
                                slide.value > widthPx * 0.22f -> newer
                                else -> null
                            }
                            scope.launch {
                                if (target == null) { slide.animateTo(0f, tween(Motion.MS)); return@launch }
                                val dir = if (slide.value < 0) -1f else 1f
                                slide.animateTo(dir * widthPx, tween(160))
                                model.showMessage(target)
                                slide.snapTo(-dir * widthPx * 0.35f)
                                slide.animateTo(0f, tween(Motion.MS))
                            }
                        },
                        onDragCancel = { scope.launch { slide.animateTo(0f, tween(Motion.MS)) } },
                    ) { change, dx ->
                        change.consume()
                        // Gibt es in die Richtung keine Mail mehr, gibt die Seite nur leicht nach.
                        val free = (dx < 0 && older != null) || (dx > 0 && newer != null)
                        scope.launch { slide.snapTo(slide.value + if (free) dx else dx * 0.25f) }
                    }
                }
                .nestedScroll(bars)
                .verticalScroll(scroll),
        ) {
            Spacer(Modifier.statusBarsPadding().height(56.dp))
            if (d != null) {
                Column(Modifier.padding(horizontal = 22.dp)) {
                    T(d.subject.ifEmpty { "(kein Betreff)" }, size = 19f, weight = FontWeight.SemiBold, lineHeight = 25.sp, modifier = Modifier.padding(top = 4.dp, bottom = 2.dp))
                    if (c != null) {
                        if (c.title.isNotEmpty()) T("Chat mit ${c.title}", size = 12.5f, color = p.text3, maxLines = 1, modifier = Modifier.padding(top = 4.dp))
                    } else MailHead(model, id, d)
                    model.rows.firstOrNull { it.id == id }?.let { row ->
                        if (workLabel(row).isNotEmpty() || row.categories.isNotEmpty()) {
                            Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                WorkBadge(row)
                                for (c in row.categories) {
                                    val color = hex(c.color)
                                    Box(Modifier.clip(RoundedCornerShape(6.dp)).background(color.copy(alpha = 0.16f)).padding(horizontal = 7.dp, vertical = 2.dp)) {
                                        T(c.name, size = 11.5f, color = color, weight = FontWeight.Medium)
                                    }
                                }
                            }
                        }
                    }
                    // Lange Verläufe: worum es geht, in einem Satz (nur wenn die KI von selbst mitlesen darf).
                    // Die aufbereitete Fassung bringt ihre eigene Einordnung mit.
                    if (d.cleanDocument.isNotEmpty() && model.aiAuto && !(tidy != null && !original)) {
                        var gist by remember(id) { mutableStateOf<String?>(null) }
                        LaunchedEffect(id) { gist = Core.call { it.aiGist(id) }.getOrNull()?.text }
                        gist?.takeIf { it.isNotBlank() }?.let { g ->
                            Row(
                                Modifier.fillMaxWidth().padding(top = 10.dp).clip(RoundedCornerShape(12.dp)).background(p.aiBackground)
                                    .padding(horizontal = 12.dp, vertical = 9.dp),
                            ) {
                                Icon(Icons.Outlined.AutoAwesome, null, tint = p.brand, modifier = Modifier.padding(top = 1.dp).size(16.dp))
                                T("Worum geht's: $g", size = 13.5f, color = p.text, lineHeight = 18.sp, modifier = Modifier.padding(start = 8.dp))
                            }
                        }
                    }
                    // Warnungen dezent in einer Zeile; „Das bin ich“, wenn die eigene (z. B. private) Adresse gemeint ist.
                    for (w in d.warnings) {
                        val mine = "wie eines deiner Konten" in w && d.senderEmail.isNotEmpty()
                        WarningLine(w, action = if (mine) "Das bin ich" else null) {
                            scope.launch {
                                Core.call { it.addOwnAddress(d.senderEmail) }
                                    .onSuccess { model.toast("Gemerkt: ${d.senderEmail} gehört zu dir"); reload++ }
                                    .onFailure { e -> model.toast(e.message ?: "Ging nicht") }
                            }
                        }
                    }
                    summary?.let { Banner(Icons.Outlined.AutoAwesome, it, p.text, background = p.aiBackground) }
                    d.invitation?.let { inv -> InvitationCard(model, id, inv.title, inv.whenLabel, inv.location, inv.statusText, inv.conflicts, inv.canAnswer) }
                    d.eventHint?.let { h -> EventHintCard(model, id, h) { detail = detail?.copy(eventHint = it) } }
                    d.contactHint?.let { c -> ContactHintCard(model, id, c) { detail = detail?.copy(contactHint = it) } }
                    if (d.remoteContentBlocked && !d.remoteContentLoaded) {
                        Banner(Icons.Outlined.Image, "Bilder aus dem Internet wurden zum Schutz nicht geladen.", p.text2, action = "Laden") { images = true }
                    }
                    if (d.unsubscribe != UnsubscribeWay.NONE && d.unsubscribe != UnsubscribeWay.DONE) {
                        Banner(Icons.Outlined.Unsubscribe, "Newsletter, den du abbestellen kannst.", p.text2, action = "Abmelden") {
                            scope.launch {
                                Core.call { it.unsubscribe(id) }.onSuccess { o -> model.toast(o.message) }
                                    .onFailure { e -> model.toast(e.message ?: "Abmelden ging nicht") }
                            }
                        }
                    }
                }
                if (d.attachments.isNotEmpty()) {
                    val imageIdx = remember(d) { d.attachments.indices.filter { isPreviewableImage(d.attachments[it].mimeType, d.attachments[it].name) } }
                    if (imageIdx.isNotEmpty()) LoadImages(id, imageIdx, pictures)
                    LaunchedEffect(d) {
                        for (i in d.attachments.indices) {
                            if (isPdf(d.attachments[i].mimeType, d.attachments[i].name) && !thumbs.containsKey(i)) pdfThumb(context, id, i)?.let { thumbs[i] = it }
                        }
                    }
                    LaunchedEffect(d) {
                        if (model.options.view == "pdf") d.attachments.indexOfFirst { isPdf(it.mimeType, it.name) }.takeIf { it >= 0 }?.let { pdfOpen = it }
                        if (model.options.view == "office") d.attachments.indexOfFirst { isOffice(it.mimeType, it.name) }.takeIf { it >= 0 }?.let { officeOpen = it }
                    }
                    viewing?.let { start ->
                        ImageViewer(imageIdx, imageIdx.associateWith { d.attachments[it].name }, pictures, start, onSave = { save(listOf(it)) }, onClose = { viewing = null })
                    }
                    pdfOpen?.let { pi ->
                        PdfViewer(id, pi, d.attachments[pi].name, onSave = { save(listOf(pi)) }, onClose = { pdfOpen = null })
                    }
                    officeOpen?.let { oi ->
                        OfficeViewer(id, oi, d.attachments[oi].name, d.attachments[oi].mimeType, onSave = { save(listOf(oi)) }, onClose = { officeOpen = null })
                    }
                    fun open(i: Int) {
                        val a = d.attachments[i]
                        // PDFs und Bilder direkt in Mail42 ansehen; nur andere Dateien gehen an eine fremde App.
                        when {
                            isPdf(a.mimeType, a.name) -> pdfOpen = i
                            // Word, Excel & Co. ebenfalls direkt in Mail42 (Kai 15.12.2026).
                            isOffice(a.mimeType, a.name) -> officeOpen = i
                            pictures.containsKey(i) -> viewing = i
                            i in imageIdx -> scope.launch {
                                val bmp = decodeImage(id, i)
                                if (bmp != null) { pictures[i] = bmp; viewing = i } else openAttachment(context, model, id, i, a.mimeType)
                            }
                            else -> scope.launch { openAttachment(context, model, id, i, a.mimeType) }
                        }
                    }
                    // Kleine Kacheln mit Vorschau: höchstens zwei, der Rest hinter „+N“.
                    var allShown by remember(id) { mutableStateOf(false) }
                    val folded = !allShown && d.attachments.size > 2
                    Row(
                        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 18.dp, vertical = 10.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        d.attachments.forEachIndexed { i, a ->
                            if (folded && i >= 2) return@forEachIndexed
                            val f = filed.firstOrNull { it.index.toInt() == i }
                            AttachmentTile(a, pictures[i] ?: thumbs[i], onOpen = { open(i) }, onSave = { save(listOf(i)) }, model = model, filed = f)
                        }
                        if (folded) {
                            Box(
                                Modifier.size(width = 64.dp, height = 128.dp).clip(RoundedCornerShape(12.dp)).background(p.surface).clickable { allShown = true },
                                contentAlignment = Alignment.Center,
                            ) { T("+${d.attachments.size - 2}", size = 16f, weight = FontWeight.SemiBold, color = p.text2) }
                        }
                    }
                }
                if (c == null && tidyOn && (tidy != null || tidyBusy)) {
                    // Leise Zeile über der Mail: aufbereitet oder Original, ein Tipp wechselt.
                    Row(
                        Modifier.padding(horizontal = 22.dp, vertical = 4.dp).clip(RoundedCornerShape(8.dp))
                            .clickable(enabled = tidy != null) { original = !original }.padding(vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Outlined.AutoAwesome, null, tint = p.brand, modifier = Modifier.size(14.dp))
                        T(
                            when {
                                tidy == null -> "Wird aufbereitet …"
                                original -> "Original · Aufbereitet zeigen"
                                else -> "Aufbereitet · Original zeigen"
                            },
                            size = 12.5f, color = p.text3, modifier = Modifier.padding(start = 6.dp),
                        )
                    }
                }
                val t = tidy
                if (c == null && t != null && !original) {
                    TidyBody(t)
                } else if (c != null) {
                    ChatBubbles(c, pending) { mid -> if (mid == id) original = true else { model.openOriginal = mid; model.go(Screen.Reader(mid)) } }
                } else MailBody(
                    if (!original && d.cleanDocument.isNotEmpty()) d.cleanDocument else d.htmlDocument,
                    Modifier.fillMaxWidth().padding(top = 4.dp).heightIn(min = 200.dp),
                    openAll = model.options.view == "verlauf-offen",
                )
            }
            if (d != null && c == null && model.settings?.aiEnabled == true) ReplyOptions(model, id, auto = model.aiAuto)
            Spacer(Modifier.navigationBarsPadding().imePadding().height(76.dp))
        }

        // Oben nur Zurück und „…“.
        Row(
            Modifier.fillMaxWidth().graphicsLayer { translationY = -hide * size.height }.background(p.background)
                .statusBarsPadding().height(56.dp).padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = { model.back() }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = p.text) }
            Box(Modifier.weight(1f))
            // Gut sichtbar: wieder ungelesen machen und zurück zur Liste (Kai, 11.12.2026).
            IconButton(onClick = { model.setRead(listOf(id), false); model.back(); model.toast("Als ungelesen markiert") }) {
                Icon(Icons.Outlined.MarkEmailUnread, "Als ungelesen markieren", tint = p.text)
            }
            Box {
                IconButton(onClick = { more = true }) { Icon(Icons.Outlined.MoreVert, "Mehr", tint = p.text) }
                Menu42(expanded = more, onDismissRequest = { more = false }, containerColor = p.card) {
                    MenuItem("Allen antworten", Icons.AutoMirrored.Outlined.ReplyAll) { more = false; model.reply(id, true) }
                    MenuItem("Als ungelesen markieren", Icons.Outlined.MarkEmailUnread) { more = false; model.setRead(listOf(id), false); model.back() }
                    val flagged = d?.flagged == true
                    MenuItem(if (flagged) "Markierung entfernen" else "Markieren", Icons.Outlined.Flag) {
                        more = false
                        model.setFlagged(listOf(id), !flagged)
                        detail = d?.copy(flagged = !flagged)
                    }
                    val pinned = model.rows.any { it.id == id && it.pinned }
                    MenuItem(if (pinned) "Lösen" else "Anheften", Icons.Outlined.PushPin) { more = false; model.setPinned(listOf(id), !pinned) }
                    MenuItem("Verschieben …", Icons.Outlined.DriveFileMove) { more = false; moving = true }
                    MenuItem("Bearbeitung und Kategorie …", Icons.Outlined.Category) { more = false; team = true }
                    MenuItem("Als Termin …", Icons.Outlined.CalendarMonth) { more = false; model.eventFromMessage(id) }
                    MenuItem("Regel erstellen …", Icons.Outlined.FilterAlt) { more = false; model.go(Screen.Rules(id)) }
                    if (d?.cleanDocument?.isNotEmpty() == true || chat != null) {
                        MenuItem(if (original) (if (chat != null) "Als Chat anzeigen" else "Aufgeräumt anzeigen") else "Original anzeigen", Icons.AutoMirrored.Outlined.Article) { more = false; original = !original }
                    }
                    if (c != null) {
                        MenuItem("Archivieren", Icons.Outlined.Archive) { more = false; model.archive(listOf(id)); model.back() }
                        MenuItem("Löschen", Icons.Outlined.Delete) { more = false; model.back(); model.deleteWithDust(listOf(id)) }
                        MenuItem("Weiterleiten", Icons.AutoMirrored.Outlined.Forward) { more = false; model.forward(id) }
                    }
                    if ((d?.attachments?.size ?: 0) > 1) {
                        MenuItem("Alle Anhänge speichern", Icons.Outlined.Download) { more = false; save(d!!.attachments.indices.toList()) }
                    }
                    if (model.settings?.aiEnabled == true) {
                        MenuItem("Kurz gesagt (KI)", Icons.Outlined.AutoAwesome) {
                            more = false
                            summary = "Deep Thought fasst zusammen …"
                            scope.launch {
                                summary = Core.call { it.aiSummary(id) }.fold({ a -> a.text }, { e -> e.message })
                            }
                        }
                    }
                }
            }
        }
        // Die Statusleiste bleibt immer ruhig hinterlegt, auch wenn die obere Leiste weg ist.
        Box(Modifier.fillMaxWidth().background(p.background).windowInsetsTopHeight(WindowInsets.statusBars))

        // Im Chat unten das Antwortfeld (bleibt immer stehen, wandert mit der Tastatur).
        if (c != null) {
            Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(p.list).navigationBarsPadding().imePadding()) {
                ChatInput(model, c.replyTo) { said -> pending.add(said) }
            }
        } else
        // Unten eine einzige Leiste: Archiv, Löschen, Antworten (hervorgehoben), Weiterleiten.
        Row(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().graphicsLayer { translationY = hide * size.height }
                .background(p.list).navigationBarsPadding().padding(horizontal = 12.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.SpaceEvenly,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = { model.archive(listOf(id)); model.back() }) { Icon(Icons.Outlined.Archive, "Archivieren", tint = p.text2) }
            IconButton(onClick = { model.back(); model.deleteWithDust(listOf(id)) }) { Icon(Icons.Outlined.Delete, "Löschen", tint = p.text2) }
            Row(
                Modifier.clip(RoundedCornerShape(22.dp)).background(p.accent).clickable { model.reply(id, false) }
                    .padding(horizontal = 22.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.AutoMirrored.Outlined.Reply, null, tint = p.onAccent, modifier = Modifier.size(19.dp))
                T("Antworten", size = 14.5f, color = p.onAccent, weight = FontWeight.SemiBold, modifier = Modifier.padding(start = 8.dp))
            }
            IconButton(onClick = { model.forward(id) }) { Icon(Icons.AutoMirrored.Outlined.Forward, "Weiterleiten", tint = p.text2) }
        }
    }

    if (team) TeamDialog(model, listOf(id), onDismiss = { team = false })
    if (moving) {
        MoveDialog(listOf(id), onDismiss = { moving = false }) { key ->
            moving = false
            model.move(listOf(id), key)
            model.back()
        }
    }
}

/**
 * Ruhiger Kopf: „Absender · an dich + 2“ links, Uhrzeit rechts. Ein Tipp zeigt kurz, wer die Mail
 * noch bekommen hat (nur Namen), ein zweiter Tipp die Adressen. Er startet immer zugeklappt.
 */
@Composable
private fun MailHead(model: AppModel, id: Long, d: MessageDetail) {
    val p = P
    // 0 = zu, 1 = Namen, 2 = Adressen.
    var level by remember(id) { mutableStateOf(0) }
    val mine = remember(model.accounts) { model.accounts.map { it.email.lowercase() }.toSet() }
    val people = d.to + d.cc
    fun mail(a: String) = a.substringAfterLast('<').substringBefore('>').trim().lowercase()
    fun isMe(a: String) = mail(a) in mine
    fun short(a: String): String {
        if (isMe(a)) return "dir"
        val n = nameOnly(a)
        return if (n.contains('@')) n.substringBefore('@') else n
    }
    val first = people.firstOrNull { isMe(it) } ?: people.firstOrNull()
    val toLine = when {
        first == null -> ""
        isMe(first) -> "an dich"
        else -> "an ${short(first)}"
    } + if (people.size > 1) " + ${people.size - 1}" else ""
    val time = model.rows.firstOrNull { it.id == id }?.dateLabel ?: ""
    val addresses = level == 2
    Column(
        Modifier.padding(top = 6.dp).fillMaxWidth()
            .clickable(remember { MutableInteractionSource() }, indication = null) { level = (level + 1) % 3 }
            .animateContentSize(),
    ) {
        androidx.compose.runtime.LaunchedEffect(id) { model.wantLogo(id) }
        Row(verticalAlignment = Alignment.CenterVertically) {
            model.logos[id]?.let { logo ->
                androidx.compose.foundation.Image(
                    logo, null,
                    modifier = Modifier.padding(end = 8.dp).size(22.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(5.dp)),
                )
            }
            val line = buildAnnotatedString {
                // Nur der Betreff ist fett, der Absender ruhig (wie in der Liste).
                withStyle(SpanStyle(color = p.text, fontWeight = FontWeight.Medium)) { append(d.sender.ifEmpty { d.senderEmail }) }
                if (toLine.isNotEmpty() && level == 0) withStyle(SpanStyle(color = p.text2)) { append("  ·  $toLine") }
            }
            androidx.compose.material3.Text(
                line, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                fontSize = (TypeScale.TEXT * p.scale).sp, fontFamily = Fonts.ui, modifier = Modifier.weight(1f),
            )
            if (d.flagged) Icon(Icons.Outlined.Flag, "Markiert", tint = p.flag, modifier = Modifier.padding(start = 6.dp).size(15.dp))
            T(time.ifEmpty { d.dateLong }, size = 12.5f, color = p.text3, maxLines = 1, modifier = Modifier.padding(start = 8.dp))
        }
        if (level > 0) {
            Column(Modifier.padding(top = 4.dp)) {
                if (addresses) {
                    if (d.senderEmail.isNotEmpty()) T(d.senderEmail, size = 12.5f, color = p.text2)
                    if (d.to.isNotEmpty()) T("An  ${d.to.joinToString(", ")}", size = 12.5f, color = p.text2)
                    if (d.cc.isNotEmpty()) T("Cc  ${d.cc.joinToString(", ")}", size = 12.5f, color = p.text2)
                } else {
                    if (d.to.isNotEmpty()) T("An  ${d.to.joinToString(", ") { short(it) }}", size = 12.5f, color = p.text2, maxLines = 2)
                    if (d.cc.isNotEmpty()) T("Cc  ${d.cc.joinToString(", ") { short(it) }}", size = 12.5f, color = p.text2, maxLines = 2)
                }
                T(d.dateLong, size = 12f, color = p.text3)
            }
        }
    }
}

/** Eine Warnung, leise in einer Zeile. Antippen zeigt den ganzen Satz. */
@Composable
private fun WarningLine(text: String, action: String? = null, onAction: () -> Unit = {}) {
    val p = P
    var full by remember(text) { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().padding(top = 8.dp)
            .clickable(remember { MutableInteractionSource() }, indication = null) { full = !full }
            .animateContentSize(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Outlined.WarningAmber, null, tint = p.danger.copy(alpha = 0.8f), modifier = Modifier.size(14.dp))
        T(text, size = 12.5f, color = p.text2, maxLines = if (full) 6 else 1, modifier = Modifier.padding(start = 6.dp).weight(1f))
        if (action != null) {
            T(action, size = 12.5f, color = p.accent, weight = FontWeight.SemiBold,
                modifier = Modifier.padding(start = 8.dp).clip(RoundedCornerShape(8.dp)).clickable(onClick = onAction).padding(horizontal = 6.dp, vertical = 3.dp))
        }
    }
}

/**
 * Antwort-Bausteine der KI unter der Mail: drei kurze Varianten, Antippen öffnet die fertige Antwort
 * (mit Verlauf). Liest die KI nicht von selbst mit, gibt es erst einen Knopf zum Holen.
 */
@Composable
private fun ReplyOptions(model: AppModel, id: Long, auto: Boolean) {
    val p = P
    val scope = rememberCoroutineScope()
    var options by remember(id) { mutableStateOf<List<de.klug.mail42.core.ReplyOption>?>(null) }
    var busy by remember(id) { mutableStateOf(false) }
    // Von selbst geladen bleibt ein Fehler still (z. B. Mail ohne Text, Kai 11.12.2026); nur auf Tipp gibt es einen Hinweis.
    fun load(manual: Boolean = true) {
        if (busy) return
        busy = true
        scope.launch {
            Core.call { it.aiReplyOptions(id) }.onSuccess { options = it }.onFailure { if (manual) model.toast(it.message ?: "Keine Vorschläge") else options = emptyList() }
            busy = false
        }
    }
    LaunchedEffect(id, auto) { if (auto && options == null) load(manual = false) }
    Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.AutoAwesome, null, tint = p.brand, modifier = Modifier.size(15.dp))
            T("Antwort-Bausteine", size = 12.5f, color = p.text3, modifier = Modifier.padding(start = 6.dp))
        }
        Row(
            Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(top = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            val list = options
            when {
                list != null -> for (o in list) {
                    Pill(o.label) { model.replyWith(id, o.text) }
                }
                busy -> T("Deep Thought überlegt …", size = 13.5f, color = p.text2, modifier = Modifier.padding(vertical = 6.dp))
                else -> Pill("Vorschläge holen", icon = Icons.Outlined.AutoAwesome) { load() }
            }
        }
    }
}

/** Ein Anhang als kleine Kachel: oben die Vorschau (Bild oder erste PDF-Seite), unten Name und Größe. */
@Composable
private fun AttachmentTile(
    a: de.klug.mail42.core.Attachment,
    preview: androidx.compose.ui.graphics.ImageBitmap?,
    onOpen: () -> Unit,
    onSave: () -> Unit,
    model: AppModel? = null,
    filed: de.klug.mail42.core.FiledItem? = null,
) {
    val p = P
    Column(
        Modifier.width(150.dp).clip(RoundedCornerShape(12.dp)).border(1.dp, p.separator, RoundedCornerShape(12.dp)).clickable(onClick = onOpen),
    ) {
        Box(Modifier.fillMaxWidth().height(82.dp).background(p.surface), contentAlignment = Alignment.Center) {
            if (preview != null) {
                androidx.compose.foundation.Image(
                    preview, null, contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                    alignment = Alignment.TopCenter, modifier = Modifier.fillMaxSize(),
                )
            } else {
                val icon = when {
                    isPdf(a.mimeType, a.name) -> Icons.Outlined.PictureAsPdf
                    isPreviewableImage(a.mimeType, a.name) -> Icons.Outlined.Image
                    else -> Icons.Outlined.Description
                }
                Icon(icon, null, tint = p.text3, modifier = Modifier.size(28.dp))
            }
            if (model != null && filed != null) Box(Modifier.align(Alignment.TopEnd).padding(5.dp)) { FiledBadge(model, filed) }
        }
        Row(Modifier.padding(start = 9.dp, top = 5.dp, bottom = 5.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                T(a.name, size = 12.5f, maxLines = 1)
                T(a.sizeLabel, size = 11f, color = p.text3, maxLines = 1)
            }
            Box(Modifier.size(34.dp).clip(RoundedCornerShape(10.dp)).clickable(onClick = onSave), contentAlignment = Alignment.Center) {
                Icon(Icons.Outlined.Download, "„${a.name}“ speichern", tint = p.accent, modifier = Modifier.size(18.dp))
            }
        }
    }
}

@Composable
private fun Banner(
    icon: ImageVector,
    text: String,
    tint: Color,
    background: Color = P.surface,
    action: String? = null,
    onAction: () -> Unit = {},
) {
    Row(
        Modifier.fillMaxWidth().padding(top = 12.dp).clip(RoundedCornerShape(12.dp)).background(background).padding(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(20.dp))
        T(text, size = 13.5f, color = P.text, modifier = Modifier.padding(start = 10.dp).weight(1f), lineHeight = 18.sp)
        if (action != null) Pill(action, modifier = Modifier.padding(start = 8.dp), onClick = onAction)
    }
}

/**
 * Die Mail handelt von einem Termin: kleine Karte mit „Eintragen“, „Anpassen“ und ×.
 * Der Kern erkennt Datum und Uhrzeit (gleich wie unter Windows und auf dem Mac).
 */
@Composable
private fun EventHintCard(model: AppModel, id: Long, h: de.klug.mail42.core.EventHint, onChange: (de.klug.mail42.core.EventHint?) -> Unit) {
    val p = P
    val scope = rememberCoroutineScope()
    var busy by remember(h) { mutableStateOf(false) }
    // Kai, 12.12.2026: Gibt es mehrere Kalender, fragt „Ja, eintragen“ erst, in welchen.
    var choosing by remember(h) { mutableStateOf<List<de.klug.mail42.core.CalendarInfo>?>(null) }
    // Nur für Bildschirmfotos: die Kalenderwahl gleich offen.
    LaunchedEffect(h) {
        if (model.options.view == "hint-kalender" && !h.entered) choosing = Core.call { it.eventTargetCalendars() }.getOrNull()
    }
    fun enter(calendarId: Long) {
        busy = true // kein doppelter Termin durch Doppeltippen
        scope.launch {
            Core.call { it.enterEventHintIn(id, calendarId) }
                .onSuccess { done -> choosing = null; onChange(done); model.calendarChanged(); model.checkReminders() }
                .onFailure { e -> busy = false; model.toast(e.message ?: "Eintragen ging nicht") }
        }
    }
    // Die KI fragt gleich beim Öffnen, ob der gefundene Termin in den Kalender soll; die Frage gleitet sanft ein.
    val shown = remember(id) { androidx.compose.animation.core.MutableTransitionState(false) }
    shown.targetState = true
    androidx.compose.animation.AnimatedVisibility(
        visibleState = shown,
        enter = androidx.compose.animation.fadeIn(androidx.compose.animation.core.tween(Motion.MS, delayMillis = 250)) +
            androidx.compose.animation.expandVertically(androidx.compose.animation.core.tween(Motion.MS, delayMillis = 250)),
    ) {
    Column(
        Modifier.fillMaxWidth().padding(top = 12.dp).clip(RoundedCornerShape(14.dp))
            .background(if (h.entered) p.surface else p.aiBackground)
            .padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 12.dp),
    ) {
        if (!h.entered) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.AutoAwesome, null, tint = p.brand, modifier = Modifier.size(18.dp))
                T(if (h.undated) "Klingt nach einer Anfrage für einen Termin vor Ort. Soll ich einen Kalendereintrag anlegen?"
                    else "Termin gefunden. Soll ich ihn in deinen Kalender eintragen?", size = 13.5f, color = p.text, weight = FontWeight.Medium,
                    modifier = Modifier.padding(start = 10.dp).weight(1f))
            }
        }
        Row(Modifier.padding(top = if (h.entered) 0.dp else 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(
                if (h.entered) Icons.Outlined.EventAvailable else Icons.Outlined.CalendarMonth, null,
                tint = if (h.entered) p.text2 else p.text2, modifier = Modifier.size(18.dp),
            )
            Column(Modifier.padding(start = 10.dp).weight(1f)) {
                T(if (h.entered) h.headline else h.whenLabel, size = 14.5f, weight = FontWeight.SemiBold, maxLines = 2)
                T(if (h.entered) h.whenLabel else if (h.undated && h.draft.location.isNotEmpty()) h.draft.location else h.headline,
                    size = 12.5f, color = p.text2, maxLines = 1)
            }
        }
        if (!h.entered) {
            val busyDay = h.conflict.isNotEmpty()
            val note = if (busyDay) h.conflict else if (h.quote.isNotEmpty()) "„${h.quote}“" else ""
            if (note.isNotEmpty()) {
                T(note, size = 12.5f, color = if (busyDay) p.danger else p.text3, maxLines = 2, modifier = Modifier.padding(start = 28.dp, top = 2.dp))
            }
        }
        Row(Modifier.padding(start = 28.dp, top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (h.entered) {
                Pill("Öffnen") { model.editEvent(h.eventId) }
            } else if (h.undated) {
                // Ohne Datum gibt es nichts blind einzutragen: gleich den Termin-Dialog mit allem Erkannten öffnen.
                Pill("Termin anlegen", filled = true) { model.go(Screen.Event(h.draft, hintMessage = id)) }
                Pill("Nein") {
                    if (busy) return@Pill
                    busy = true
                    scope.launch { Core.call { it.dismissEventHint(id) }; onChange(null) }
                }
            } else {
                Pill("Ja, eintragen", filled = true) {
                    if (busy || choosing != null) return@Pill
                    scope.launch {
                        val list = Core.call { it.eventTargetCalendars() }.getOrDefault(emptyList())
                        if (list.size > 1) choosing = list else enter(list.firstOrNull()?.id ?: 0L)
                    }
                }
                Pill("Anpassen") { model.go(Screen.Event(h.draft, hintMessage = id)) }
                Pill("Nein") {
                    if (busy) return@Pill
                    busy = true
                    scope.launch { Core.call { it.dismissEventHint(id) }; onChange(null) }
                }
            }
        }
        choosing?.let { list ->
            Column(Modifier.padding(start = 28.dp, top = 12.dp)) {
                T("In welchen Kalender?", size = 12.5f, color = p.text2, weight = FontWeight.Medium)
                for (c in list) {
                    Row(
                        Modifier.fillMaxWidth().padding(top = 6.dp).clip(RoundedCornerShape(10.dp)).background(p.surface)
                            .clickable(enabled = !busy) { enter(c.id) }.padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(Modifier.size(10.dp).clip(androidx.compose.foundation.shape.CircleShape).background(runCatching { Color(android.graphics.Color.parseColor(c.color)) }.getOrDefault(p.brand)))
                        Column(Modifier.padding(start = 10.dp).weight(1f)) {
                            T(c.name, size = 14f, weight = FontWeight.SemiBold, maxLines = 1)
                            T(c.source + if (c.isDefault) " · Standard" else "", size = 12f, color = p.text3, maxLines = 1)
                        }
                    }
                }
                T("Abbrechen", size = 13f, color = p.link, modifier = Modifier.padding(top = 8.dp).clickable { choosing = null })
            }
        }
    }
    }
}

/**
 * Kai, 07.12.2026: Geht es um einen Termin, fragt die KI auch, ob der Absender als Kontakt soll.
 * „Ja, speichern“ legt ihn im Adressbuch von Mail42 an, „Ins Handy“ öffnet ihn als .vcf in den Kontakten
 * des Telefons, „Teilen“ schickt die .vcf weiter.
 */
@Composable
private fun ContactHintCard(model: AppModel, id: Long, c: de.klug.mail42.core.ContactHint, onChange: (de.klug.mail42.core.ContactHint?) -> Unit) {
    val p = P
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var busy by remember(c) { mutableStateOf(false) }
    val saved = c.savedId != 0L
    fun vcf(send: Boolean) {
        scope.launch {
            val file = withContext(Dispatchers.IO) {
                val dir = File(context.cacheDir, "anhaenge").apply { mkdirs() }
                val safe = c.summary.substringBefore(" · ").replace(Regex("[\\\\/:*?\"<>|]"), "_").ifBlank { "kontakt" }
                File(dir, "$safe.vcf").apply { writeText(c.vcard) }
            }
            val uri = FileProvider.getUriForFile(context, "de.klug.mail42.files", file)
            val intent = if (send) Intent(Intent.ACTION_SEND).setType("text/x-vcard").putExtra(Intent.EXTRA_STREAM, uri)
            else Intent(Intent.ACTION_VIEW).setDataAndType(uri, "text/x-vcard")
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                context.startActivity(if (send) Intent.createChooser(intent, "Kontakt teilen").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) else intent)
            } catch (_: ActivityNotFoundException) {
                model.toast("Keine Kontakte-App gefunden")
            }
        }
    }
    Column(
        Modifier.fillMaxWidth().padding(top = 10.dp).clip(RoundedCornerShape(14.dp))
            .background(if (saved) p.surface else p.aiBackground)
            .padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(if (saved) Icons.Outlined.Check else Icons.Outlined.AutoAwesome, null, tint = if (saved) p.text2 else p.brand, modifier = Modifier.size(18.dp))
            T(if (saved) "Als Kontakt gespeichert" else "Soll ich den Absender als Kontakt anlegen?",
                size = 13.5f, color = p.text, weight = FontWeight.Medium, modifier = Modifier.padding(start = 10.dp).weight(1f))
        }
        T(c.summary, size = 14f, weight = FontWeight.SemiBold, maxLines = 2, modifier = Modifier.padding(start = 28.dp, top = 6.dp))
        val address = c.contact.address.replace("\n", ", ")
        if (address.isNotEmpty()) T(address, size = 12.5f, color = p.text2, maxLines = 1, modifier = Modifier.padding(start = 28.dp, top = 1.dp))
        Row(Modifier.padding(start = 28.dp, top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (!saved) {
                Pill("Ja, speichern", filled = true) {
                    if (busy) return@Pill
                    busy = true
                    scope.launch {
                        Core.call { it.saveContactHint(id, c.contact) }
                            .onSuccess { done -> onChange(done); model.toast("Kontakt gespeichert") }
                            .onFailure { e -> busy = false; model.toast(e.message ?: "Speichern ging nicht") }
                    }
                }
                Pill("Ins Handy") { vcf(send = false) }
                Pill("Nein") {
                    if (busy) return@Pill
                    busy = true
                    scope.launch { Core.call { it.dismissContactHint(id) }; onChange(null) }
                }
            } else {
                Pill("Ins Handy") { vcf(send = false) }
                Pill(".vcf teilen") { vcf(send = true) }
            }
        }
    }
}

@Composable
private fun InvitationCard(
    model: AppModel,
    id: Long,
    title: String,
    whenLabel: String,
    location: String,
    statusText: String,
    conflicts: List<String>,
    canAnswer: Boolean,
) {
    val p = P
    val scope = rememberCoroutineScope()
    Column(
        Modifier.fillMaxWidth().padding(top = 12.dp).clip(RoundedCornerShape(14.dp)).border(1.dp, p.separator, RoundedCornerShape(14.dp)).padding(14.dp),
    ) {
        Caps("Einladung")
        T(title, size = 16f, weight = FontWeight.SemiBold, modifier = Modifier.padding(top = 4.dp))
        T(whenLabel, size = 13.5f, color = p.text2)
        if (location.isNotEmpty()) T(location, size = 13.5f, color = p.text2)
        if (statusText.isNotEmpty()) T(statusText, size = 13.5f, color = p.text, modifier = Modifier.padding(top = 6.dp))
        for (c in conflicts) T("Überschneidung: $c", size = 12.5f, color = p.danger)
        if (canAnswer) {
            Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                fun answer(a: InviteAnswer) {
                    scope.launch {
                        Core.call { it.answerInvitation(id, a) }.onSuccess { o -> model.toast(o.message) }
                            .onFailure { e -> model.toast(e.message ?: "Antwort ging nicht") }
                    }
                }
                Pill("Zusagen", filled = true) { answer(InviteAnswer.ACCEPT) }
                Pill("Vielleicht") { answer(InviteAnswer.TENTATIVE) }
                Pill("Absagen") { answer(InviteAnswer.DECLINE) }
            }
        }
    }
}

/**
 * Der Inhalt der Mail. Der Kern liefert ein fertiges HTML-Dokument mit Sicherheitsrichtlinie (keine Skripte,
 * Bilder aus dem Internet nur nach Freigabe). Links öffnen im Browser.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun MailBody(html: String, modifier: Modifier, openAll: Boolean = false) {
    AndroidView(
        modifier = modifier,
        factory = { ctx ->
            MailWebPool.take(ctx).apply {
                setBackgroundColor(android.graphics.Color.TRANSPARENT)
                // Erst zeigen, wenn die Seite fertig gezeichnet ist: kein weißes Aufblitzen.
                alpha = 0f
                // Skripte aus der Mail sperrt die Sicherheitsregel der Seite (default-src 'none'); an ist
                // JavaScript nur, damit Mail42 breite Mails auf Bildschirmbreite einpassen kann.
                settings.javaScriptEnabled = true
                settings.allowFileAccess = false
                settings.allowContentAccess = false
                settings.loadWithOverviewMode = true
                settings.useWideViewPort = false
                settings.textZoom = 100
                // Notlösung für sehr breite Mails: mit zwei Fingern zoomen (ohne Plus/Minus-Knöpfe).
                settings.setSupportZoom(true)
                settings.builtInZoomControls = true
                settings.displayZoomControls = false
                // Die Farben der Mail nicht vom System abdunkeln lassen (machte hellgraue Signaturen dunkel).
                if (android.os.Build.VERSION.SDK_INT >= 33) settings.isAlgorithmicDarkeningAllowed = false
                else if (android.os.Build.VERSION.SDK_INT >= 29) settings.forceDark = android.webkit.WebSettings.FORCE_DARK_OFF
                isVerticalScrollBarEnabled = false
                webViewClient = object : WebViewClient() {
                    override fun onPageCommitVisible(view: WebView, url: String?) {
                        view.animate().alpha(1f).setDuration(200).start()
                    }
                    override fun onPageFinished(view: WebView, url: String?) {
                        // Zitierten Verlauf und lange Signaturen hinter „···“ einklappen.
                        view.evaluateJavascript(FOLD_JS, null)
                        // Breite Mails (feste Tabellenbreiten, Signaturen) als Ganzes verkleinern, bis sie passen.
                        view.evaluateJavascript(FIT_JS, null)
                        if (openAll) view.evaluateJavascript("document.querySelectorAll('details').forEach(function(d){d.open=true})", null)
                        view.postDelayed({ view.evaluateJavascript(FIT_JS, null) }, 600)
                    }
                    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                        openLink(view.context, request.url)
                        return true
                    }
                }
            }
        },
        update = { web ->
            if (web.tag != html) {
                web.tag = html
                web.loadDataWithBaseURL(null, html, "text/html", "utf-8", null)
            }
        },
        // Tempo: das Fenster nicht wegwerfen, sondern für die nächste Mail zurücklegen.
        onRelease = { web -> MailWebPool.give(web) },
    )
}

/** Misst die Mail und verkleinert sie per CSS-Zoom auf die Breite des Bildschirms (nie vergrößern). */
private const val FIT_JS = """
(function(){
  var w = document.querySelector('.m42-wrap'); if (!w) return;
  w.style.zoom = 1;
  var avail = document.documentElement.clientWidth;
  var need = Math.max(w.scrollWidth, document.documentElement.scrollWidth);
  if (need > avail + 2) w.style.zoom = Math.max(0.35, avail / need);
})();
"""

/**
 * HTML-Mails: den zitierten Verlauf (Gmail, Outlook, Apple Mail, Thunderbird) und lange Signaturen in ein
 * aufklappbares „···“ legen. Nur, wenn davor eigener Text steht. Plain-Text-Mails klappt schon der Kern ein.
 */
private const val FOLD_JS = """
(function(){
  if (window.__m42f) return; window.__m42f = 1;
  var w = document.querySelector('.m42-wrap'); if (!w || w.querySelector('details.m42-more')) return;
  function before(el){ var r = document.createRange(); r.setStart(w, 0); r.setEndBefore(el); return r.toString().replace(/\s+/g,'').length; }
  // Kai 31.12.2026: Knopf mit Text statt „···“; das Aussehen kommt aus dem CSS des Kerns.
  function box(label){
    var d = document.createElement('details'); d.className = 'm42-more';
    var s = document.createElement('summary');
    s.innerHTML = '<span class="m42-c"></span><span class="m42-o">Ausblenden<span class="m42-v">\u25B2</span></span>';
    s.firstChild.textContent = label;
    var v = document.createElement('span'); v.className = 'm42-v'; v.textContent = '\u25BC'; s.firstChild.appendChild(v);
    d.appendChild(s); return d;
  }
  function fold(el){
    var d = box('Früheren Verlauf anzeigen');
    el.parentNode.insertBefore(d, el);
    var n = el; while (n) { var next = n.nextSibling; d.appendChild(n); n = next; }
  }
  var q = w.querySelector('.gmail_quote, blockquote[type="cite"], #divRplyFwdMsg, #appendonsend, .moz-cite-prefix, #mail-editor-reference-message-container, .yahoo_quoted, div[name="quote"], div[style*="border-top:solid #E1E1E1"], div[style*="border-top: solid #E1E1E1"], div[style*="border-top:solid #B5C4DF"], div[style*="border-top: solid #B5C4DF"]');
  if (q) {
    if (q.previousElementSibling && q.previousElementSibling.tagName == 'HR') q = q.previousElementSibling;
    if (before(q) > 0) fold(q);
  }
  var sig = w.querySelector('.gmail_signature, .moz-signature, [data-smartmail="gmail_signature"]');
  // Nur die Signatur selbst einklappen, nicht alles danach: bei Thunderbird steht eine Weiterleitung
  // unter der Signatur (Kai 30.12.2026: Inhalt und Download-Links fehlten).
  if (sig && !sig.closest('details') && sig.offsetHeight > 140 && before(sig) > 0) {
    var d = box('Signatur anzeigen');
    sig.parentNode.insertBefore(d, sig); d.appendChild(sig);
  }
})();
"""

private fun openLink(context: Context, uri: Uri) {
    try {
        context.startActivity(Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    } catch (_: ActivityNotFoundException) {
        // Kein Programm dafür da: dann passiert eben nichts.
    }
}

/** Zuletzt gewählter Ordner zum Speichern von Anhängen; die Ordnerauswahl startet beim nächsten Mal dort. */
private var lastSaveFolder: Uri? = null

/** Anhänge in den gewählten Ordner schreiben. Gleiche Namen bekommen vom System eine Nummer angehängt. */
private suspend fun saveAttachments(context: Context, model: AppModel, id: Long, indexes: List<Int>, list: List<de.klug.mail42.core.Attachment>, tree: Uri) {
    val (saved, failed) = withContext(Dispatchers.IO) {
        var ok = 0
        var bad = 0
        val folder = runCatching { DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree)) }.getOrNull()
        for (i in indexes) {
            val done = runCatching {
                val a = Core.e.attachment(id, i.toUInt())
                val mime = list.getOrNull(i)?.mimeType?.ifEmpty { null } ?: "application/octet-stream"
                val safe = a.name.replace(Regex("[\\\\/:*?\"<>|]"), "_").ifEmpty { "anhang" }
                val doc = DocumentsContract.createDocument(context.contentResolver, folder!!, mime, safe)!!
                context.contentResolver.openOutputStream(doc)!!.use { it.write(a.data) }
            }.isSuccess
            if (done) ok++ else bad++
        }
        ok to bad
    }
    model.toast(
        when {
            failed == 0 && saved == 1 -> "Anhang gespeichert"
            failed == 0 -> "$saved Anhänge gespeichert"
            saved == 0 -> "Speichern hat nicht geklappt"
            else -> "$saved gespeichert, $failed nicht"
        },
    )
}

/** Anhang in den Zwischenspeicher legen und mit der passenden App öffnen. */
private suspend fun openAttachment(context: Context, model: AppModel, id: Long, index: Int, mime: String) {
    Core.call { it.attachment(id, index.toUInt()) }.onSuccess { a ->
        val file = withContext(Dispatchers.IO) {
            val dir = File(context.cacheDir, "anhaenge").apply { mkdirs() }
            val safe = a.name.replace(Regex("[\\\\/:*?\"<>|]"), "_").ifEmpty { "anhang" }
            File(dir, safe).apply { writeBytes(a.data) }
        }
        val uri = FileProvider.getUriForFile(context, "de.klug.mail42.files", file)
        val intent = Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime.ifEmpty { "application/octet-stream" })
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(Intent.createChooser(intent, a.name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: ActivityNotFoundException) {
            model.toast("Keine App zum Öffnen von „${a.name}“ gefunden")
        }
    }.onFailure { model.toast(it.message ?: "Anhang ließ sich nicht öffnen") }
}

/** „Kai Heyden <kai@…>“ wird zu „Kai Heyden“; steht kein Name dabei, bleibt die Adresse. */
fun nameOnly(address: String): String {
    val lt = address.lastIndexOf('<')
    if (lt <= 0 || !address.trimEnd().endsWith(">")) return address.trim()
    val name = address.substring(0, lt).trim().trim('"').trim()
    return name.ifEmpty { address.trim() }
}

/** Die aufbereitete Mail: ein Satz zur Einordnung, dann ruhiger Text in normaler Schrift. */
@Composable
private fun TidyBody(t: de.klug.mail42.core.AiTidy) {
    val p = P
    Column(Modifier.fillMaxWidth().padding(horizontal = 22.dp).padding(top = 4.dp, bottom = 32.dp)) {
        if (t.gist.isNotBlank()) {
            T(t.gist, size = 14f, color = p.text, lineHeight = 19.sp,
                modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(p.aiBackground).padding(horizontal = 12.dp, vertical = 9.dp))
        }
        androidx.compose.foundation.text.selection.SelectionContainer {
            T(t.text, size = 15.5f, color = p.text, lineHeight = 23.sp, modifier = Modifier.padding(top = 14.dp))
        }
        if (t.note.isNotBlank()) T(t.note, size = 12f, color = p.text3, modifier = Modifier.padding(top = 10.dp))
    }
}
