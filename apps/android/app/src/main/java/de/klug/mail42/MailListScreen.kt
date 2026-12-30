@file:OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)

package de.klug.mail42

import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.ui.unit.Dp
import de.klug.mail42.core.Account
import androidx.compose.foundation.Canvas
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.style.TextOverflow
import de.klug.mail42.core.Density
import de.klug.mail42.core.FontScale
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.activity.compose.BackHandler
import androidx.compose.ui.draw.drawBehind
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.StarOutline
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.DriveFileMove
import androidx.compose.material.icons.automirrored.outlined.Forward
import androidx.compose.material.icons.automirrored.outlined.Reply
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.Archive
import androidx.compose.material.icons.outlined.AttachFile
import androidx.compose.material.icons.outlined.CloudDone
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.Category
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Drafts
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.SwapVert
import androidx.compose.material.icons.outlined.ViewSidebar
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.statusBars
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.Event
import androidx.compose.material.icons.outlined.HourglassEmpty
import androidx.compose.material.icons.outlined.Inbox
import androidx.compose.material.icons.outlined.MarkEmailRead
import androidx.compose.material.icons.outlined.MarkEmailUnread
import androidx.compose.material.icons.outlined.Menu
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.People
import androidx.compose.material.icons.outlined.Report
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.SelectAll
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.animation.togetherWith
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.material.icons.outlined.Snooze
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.FilterList
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.FilterListOff
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.rememberDrawerState
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.animation.core.animateFloat
import androidx.compose.ui.draw.alpha
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.draw.clip
import androidx.compose.material.icons.outlined.HorizontalSplit
import androidx.compose.material.icons.outlined.VerticalSplit
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.layout.heightIn
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.material.icons.outlined.CheckBoxOutlineBlank
import androidx.compose.material.icons.outlined.CheckBox
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.MessageRow
import de.klug.mail42.core.SidebarIcon
import de.klug.mail42.core.SidebarItem
import kotlinx.coroutines.launch

fun sidebarIcon(icon: SidebarIcon): ImageVector = when (icon) {
    SidebarIcon.HOME -> Icons.Outlined.Home
    SidebarIcon.INBOX -> Icons.Outlined.Inbox
    SidebarIcon.FLAGGED -> Icons.Outlined.Flag
    SidebarIcon.UNREAD -> Icons.Outlined.MarkEmailUnread
    SidebarIcon.SENT -> Icons.AutoMirrored.Outlined.Send
    SidebarIcon.DRAFTS -> Icons.Outlined.Drafts
    SidebarIcon.ARCHIVE -> Icons.Outlined.Archive
    SidebarIcon.TRASH -> Icons.Outlined.Delete
    SidebarIcon.JUNK -> Icons.Outlined.Report
    SidebarIcon.FOLDER -> Icons.Outlined.Folder
    SidebarIcon.ACCOUNT -> Icons.Outlined.Inbox
    SidebarIcon.WAITING -> Icons.Outlined.HourglassEmpty
    SidebarIcon.CATEGORY -> Icons.Outlined.Category
    SidebarIcon.ATTACHMENT -> Icons.Outlined.AttachFile
    SidebarIcon.SCHEDULED -> Icons.Outlined.Schedule
    SidebarIcon.CALENDAR -> Icons.Outlined.CalendarMonth
    SidebarIcon.CONTACTS -> Icons.Outlined.People
}

/** Die Mailliste: Wischen nach rechts archiviert, nach links löscht, langes Drücken wählt aus. */
@Composable
fun MailListScreen(model: AppModel, fixedSidebar: Boolean = false) {
    // fixedSidebar = Tablet: Kopf, Seitenleiste und „Neue Mail“ stellt WideMail, hier nur die Liste.
    val p = P
    val drawer = rememberDrawerState(DrawerValue.Closed)
    LaunchedEffect(Unit) { if (model.options.view == "drawer" && !fixedSidebar) drawer.open() }
    val scope = rememberCoroutineScope()
    var moving by remember { mutableStateOf<List<Long>?>(null) }
    // Zurück schließt zuerst die offene Ordnerleiste.
    BackHandler(drawer.isOpen || drawer.targetValue == DrawerValue.Open) { scope.launch { drawer.close() } }

    // Tablet quer (Kai, 12.12.2026): die Seitenleiste steht fest links daneben, kein Schubfach.
    val listContent: @Composable () -> Unit = {
      var accountSheet by remember { mutableStateOf(model.options.view == "kopf-offen") }
      ListBody(model, accountSheet, { accountSheet = it }, moving = { moving = it }, openDrawer = { if (!fixedSidebar) scope.launch { drawer.open() } }, bare = fixedSidebar)
    }
    if (fixedSidebar) listContent() else ModalNavigationDrawer(
        drawerState = drawer,
        gesturesEnabled = !model.selecting,
        drawerContent = {
            // Die aufgeklappte Ordnerliste ist immer OLED-schwarz, auch im hellen Aussehen (Kai).
            val fs = model.settings?.fontScale ?: FontScale.MEDIUM
            val oled = remember(fs) { Palette.from(Core.e.theme(true), fs).let { it.copy(page = Color.Black, background = Color.Black, list = Color.Black) } }
            androidx.compose.runtime.CompositionLocalProvider(LocalPalette provides oled) {
            ModalDrawerSheet(drawerContainerColor = Color.Black, drawerContentColor = oled.text, modifier = Modifier.width(300.dp)) {
                Sidebar(model, open = drawer.targetValue == DrawerValue.Open) { key ->
                    when (key) {
                        // Kai 13.12.2026: erst schließt die Leiste, dann gleitet die neue Seite weich herein.
                        "close" -> scope.launch { drawer.close() }
                        "home" -> scope.launch { drawer.close(); model.goHome() }
                        "settings" -> scope.launch { drawer.close(); model.go(Screen.Settings) }
                        "calendar" -> scope.launch { drawer.close(); model.go(Screen.Calendar) }
                        "outbox", "planned", "contacts", "attachments" -> scope.launch { drawer.close(); model.openMailbox(key) }
                        else -> { scope.launch { drawer.close() }; model.openMailbox(key) }
                    }
                }
            }
            }
        },
    ) { listContent() }

    if (model.chipEditor) ChipEditor(model) { model.chipEditor = false }
    model.chipPicker?.let { ids -> ChipPicker(model, ids) { model.chipPicker = null } }
    model.teamDialog?.let { ids -> TeamDialog(model, ids, onDismiss = { model.teamDialog = null; model.endSelection() }) }
    moving?.let { ids ->
        MoveDialog(ids, onDismiss = { moving = null }) { key ->
            moving = null
            model.suckThen(ids, "move") { model.move(ids, key) }
        }
    }
}

/** Kopf, Liste und „Neue Mail“; auf dem Handy im Schubfach-Rahmen, auf dem Tablet neben der festen Seitenleiste. */
@Composable
private fun ListBody(model: AppModel, accountSheet: Boolean, setAccountSheet: (Boolean) -> Unit, moving: (List<Long>) -> Unit, openDrawer: () -> Unit, bare: Boolean = false) {
    val p = P
      Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().background(p.list)) {
            // Kai 14.12.2026: nach Löschen/Ablegen zuckte es, weil Kopf und Ecken hart zurücksprangen.
            // Jetzt blenden Auswahlkopf und schwarzer Streifen weich ineinander, Ecken und Hintergrund gleiten mit.
            androidx.compose.animation.AnimatedContent(
                targetState = model.selecting,
                transitionSpec = {
                    (androidx.compose.animation.fadeIn(Motion.spec(60)) togetherWith androidx.compose.animation.fadeOut(Motion.spec()))
                        .using(androidx.compose.animation.SizeTransform(clip = false) { _, _ -> Motion.spec() })
                },
                label = "kopf",
            ) { sel ->
                if (sel) {
                    SelectionBar(model, onMove = { moving(model.selection.toList()) }, onTeam = { model.teamDialog = model.selection.toList() })
                } else if (!bare) {
                    ListBar(model, onMenu = { setAccountSheet(true) }, onFolders = { openDrawer() })
                } else Spacer(Modifier.fillMaxWidth())
            }
            val corner by androidx.compose.animation.core.animateDpAsState(if (model.selecting) 0.dp else p.tileRadius, Motion.spec(), label = "ecke")
            val under by androidx.compose.animation.animateColorAsState(if (model.selecting) p.list else Color.Black, Motion.spec(), label = "unter")
            // Die Liste verschwindet sauber an der runden weißen Kante unter dem schwarzen Streifen.
            Box(
                Modifier.weight(1f).background(under)
                    .clip(RoundedCornerShape(topStart = corner, topEnd = corner))
                    .background(p.list),
            ) {
                PullToRefreshBox(isRefreshing = model.syncing, onRefresh = { model.sync() }, modifier = Modifier.fillMaxSize()) {
                    val rows = model.rows
                    // Ein Reiter (z. B. „Ungelesen“) findet im ersten Teil kaum Mails: gleich weiter nachladen.
                    LaunchedEffect(rows.size, model.listComplete) { if (rows.size < 40 && !model.listComplete) model.loadMore() }
                    if (rows.isEmpty() && !model.loadingList && !model.syncing) {
                        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                        if (!model.selecting) ListControls(model, onFolders = { openDrawer() }) else FilterRow(model)
                        Column(
                            Modifier.fillMaxWidth().padding(32.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Spacer(Modifier.height(80.dp))
                            T("Keine Mails", size = 17f, weight = FontWeight.SemiBold)
                            T(
                                if (model.search.isNotEmpty()) "Nichts gefunden für „${model.search}“." else "Hier ist gerade alles erledigt.",
                                size = 14f, color = p.text2, modifier = Modifier.padding(top = 6.dp),
                            )
                        }
                        }
                    } else {
                        // Einmal für die ganze Liste statt einer eigenen Animation in jeder Zeile.
                        val lead = androidx.compose.animation.core.animateDpAsState(
                            32.dp, androidx.compose.animation.core.tween(Motion.MS), label = "markieren",
                        )
                        // Tempo (Kai 17.12.2026): Kurz vor dem Ende der geladenen Mails den nächsten Teil holen.
                        val listState = androidx.compose.foundation.lazy.rememberLazyListState()
                        LaunchedEffect(listState) {
                            androidx.compose.runtime.snapshotFlow {
                                val info = listState.layoutInfo
                                val last = info.visibleItemsInfo.lastOrNull()?.index ?: 0
                                if (last >= info.totalItemsCount - 25) info.totalItemsCount else -1
                            }.collect { if (it >= 0) model.loadMore() }
                        }
                        LazyColumn(Modifier.fillMaxSize(), state = listState) {
                            item(key = "bedienung", contentType = "bedienung") {
                                if (!model.selecting) ListControls(model, onFolders = { openDrawer() }) else FilterRow(model)
                            }
                            // Tablet, Lesebereich unten: Spaltenköpfe wie Outlook, bleiben beim Rollen oben stehen.
                            if (model.columnsMode) stickyHeader(key = "spalten", contentType = "spalten") { ColumnHeader(model) }
                            if (model.search.isNotEmpty() && !model.selecting) {
                                if (model.canAiSearch && model.search.trim().length >= 3) {
                                    item(key = "ki-suche", contentType = "ki-suche") { AiSearchLine(model) }
                                }
                                model.aiResult?.let { res ->
                                    item(key = "ki-kopf", contentType = "kopf") {
                                        T(if (res.hits.isEmpty()) "Die KI hat nichts Passendes gefunden." else "MIT KI GEFUNDEN", size = 11.5f, color = p.text3, weight = FontWeight.SemiBold,
                                            modifier = Modifier.padding(start = 32.dp, top = 10.dp, bottom = 4.dp))
                                    }
                                    for (hit in res.hits) {
                                        item(key = "ki-" + hit.row.id, contentType = "ki-treffer") {
                                            Column {
                                                MessageRowView(model, hit.row, lead)
                                                if (hit.reason.isNotEmpty()) T(hit.reason, size = 12.5f, color = p.brand, maxLines = 2,
                                                    modifier = Modifier.background(p.list).fillMaxWidth().padding(start = 32.dp, end = 20.dp, bottom = 10.dp))
                                            }
                                        }
                                    }
                                    item(key = "ki-fuss", contentType = "kopf") {
                                        T(res.note + "  ·  Alle Treffer:", size = 11.5f, color = p.text3,
                                            modifier = Modifier.padding(start = 32.dp, end = 20.dp, top = 4.dp, bottom = 8.dp))
                                    }
                                }
                            }
                            (if (model.serverSearching && model.search.isNotEmpty()) "Suche auch auf dem Server …" else null)?.let { info ->
                                item(key = "index", contentType = "index") {
                                    T(info, size = 12f, color = p.text3, modifier = Modifier.padding(start = 32.dp, top = 2.dp, bottom = 6.dp))
                                }
                            }
                            // Beim Laden ruhige, kurz schimmernde Platzhalterzeilen statt leerer Fläche.
                            if (rows.isEmpty()) item(key = "platzhalter", contentType = "platzhalter") { PlaceholderRows() }
                            var lastSection = ""
                            val perSection = rows.groupingBy { it.section }.eachCount()
                            for (row in rows) {
                                // Dünner, dezenter Strich zwischen zwei Mails derselben Gruppe, eingerückt bis zum Text.
                                val divider = row.section == lastSection || (row.section in NO_HEADER && lastSection in NO_HEADER && lastSection.isNotEmpty())
                                // Angeheftete Mails sind normale Zeilen mit Nadel, ohne eigenen grauen Block.
                                // Wie im Leitstand ohne Datums-Überschriften („Heute“, „Gestern“ …); echte Bereiche bleiben.
                                val week = row.section.takeIf { it.startsWith("W:") }
                                val weekKey = week?.substringAfter("W:")?.substringBefore('|')
                                if (row.section != lastSection && row.section.isNotEmpty() && row.section !in NO_HEADER) {
                                    val title = row.section
                                    if (week != null) {
                                        val label = week.substringAfter('|')
                                        val current = label == "Diese Woche"
                                        val count = perSection[row.section] ?: 0
                                        item(key = "w-$weekKey", contentType = "woche") {
                                            WeekHeader(label, count, open = current || weekKey !in model.closedWeeks, foldable = !current) { model.toggleWeek(weekKey!!) }
                                        }
                                    } else item(key = "s-$title-${row.id}", contentType = "abschnitt") {
                                        Caps(title, modifier = Modifier.padding(start = 32.dp, top = 16.dp, bottom = 6.dp), color = p.text3)
                                    }
                                }
                                val firstOfWeek = week != null && row.section != lastSection
                                lastSection = row.section
                                // Eingeklappte Woche: nur die Überschrift bleibt stehen.
                                if (week != null && weekKey in model.closedWeeks && week.substringAfter('|') != "Diese Woche") continue
                                item(key = row.id, contentType = "mail") {
                                    // Weich nachrücken: Wird eine Mail gelöscht oder archiviert, blendet sie aus
                                    // und die Zeilen darunter gleiten sanft (ohne Federn) nach oben.
                                    Column(Modifier.animateItem(
                                        fadeInSpec = androidx.compose.animation.core.tween(Motion.MS),
                                        placementSpec = androidx.compose.animation.core.spring(
                                            dampingRatio = androidx.compose.animation.core.Spring.DampingRatioNoBouncy,
                                            stiffness = 260f,
                                        ),
                                        fadeOutSpec = androidx.compose.animation.core.tween(220),
                                    )) {
                                        // Wie im Leitstand: feine Haarlinie mit Rand links und rechts.
                                        if (divider && !firstOfWeek) Box(Modifier.fillMaxWidth().background(p.list).padding(horizontal = 16.dp).height(rowLineHeight(model)).background(rowLineColor(model, p)))
                                        SwipeRow(model, row, lead)
                                    }
                                }
                            }
                            item(contentType = "ende") { Spacer(Modifier.height(96.dp).navigationBarsPadding()) }
                        }
                    }
                }
                // Sanftes Ausblenden oben, damit keine halb abgeschnittene Zeile an der Kante steht.
                Box(
                    Modifier.align(Alignment.TopCenter).fillMaxWidth().height(18.dp)
                        .background(androidx.compose.ui.graphics.Brush.verticalGradient(listOf(p.list, p.list.copy(alpha = 0f)))),
                )
                if (!model.selecting && !bare) {
                    // Kai 13.12.2026: nur ein runder Knopf mit Stift, ohne Text.
                    androidx.compose.material3.FloatingActionButton(
                        onClick = { model.newMail() },
                        containerColor = p.text,
                        contentColor = p.background,
                        shape = CircleShape,
                        modifier = Modifier.align(Alignment.BottomEnd).navigationBarsPadding().padding(18.dp).size(58.dp),
                    ) { Icon(Icons.Outlined.Edit, "Neue Mail", modifier = Modifier.size(24.dp)) }
                }
            }
        }
        androidx.compose.animation.AnimatedVisibility(
            visible = model.selecting,
            enter = androidx.compose.animation.slideInVertically(Motion.spec()) { it } + androidx.compose.animation.fadeIn(Motion.spec()),
            exit = androidx.compose.animation.slideOutVertically(Motion.spec()) { it } + androidx.compose.animation.fadeOut(Motion.spec()),
            modifier = Modifier.align(Alignment.BottomCenter),
        ) {
            BulkBar(model, onMove = { moving(model.selection.toList()) }, onTeam = { model.teamDialog = model.selection.toList() })
        }
        SuckOverlay(model)
        AccountSheet(model, accountSheet, onClose = { setAccountSheet(false) })
      }
}

/** Das Konto, zu dem die offene Liste gehört (oder das einzige Konto). Null bei „Alle Konten“. */
private fun currentAccount(model: AppModel): Account? {
    val key = model.mailboxKey
    if (key.startsWith("account:")) key.removePrefix("account:").toLongOrNull()?.let { id -> return model.accounts.firstOrNull { it.id == id } }
    // Ordner eines Kontos (z. B. dessen Eingang): das Konto aus der Seitenleiste ablesen.
    model.sidebar.firstOrNull { s -> s.accountId != 0L && s.items.any { it.key == key } }?.let { s ->
        model.accounts.firstOrNull { it.id == s.accountId }?.let { return it }
    }
    return model.accounts.singleOrNull()
}

/** Kurzname des Anbieters aus der Adresse: „GMAIL“, „OUTLOOK“, sonst der Name vor der Endung. */
private fun providerName(email: String): String {
    val domain = email.substringAfter('@', "").lowercase()
    return when {
        domain.isEmpty() -> ""
        domain == "gmail.com" || domain == "googlemail.com" -> "GMAIL"
        domain in setOf("outlook.com", "outlook.de", "hotmail.com", "hotmail.de", "live.com", "live.de") -> "OUTLOOK"
        domain == "icloud.com" || domain == "me.com" -> "ICLOUD"
        else -> domain.substringBeforeLast('.').substringAfterLast('.').uppercase()
    }
}

/**
 * Dezentes, farbiges Zeichen des Anbieters: bei Google ein vierfarbiges „G“ aus Bögen, bei Microsoft
 * vier Quadrate, sonst ein Kreis in der Kontofarbe mit dem Anfangsbuchstaben.
 */
@Composable
fun ProviderMark(account: Account?, size: Dp = 26.dp) {
    // Eigenes Logo (in den Einstellungen gewählt) hat Vorrang vor dem Anbieterzeichen.
    val logoPath = account?.logo ?: ""
    val logo = remember(logoPath) {
        if (logoPath.isEmpty()) null
        else runCatching {
            val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
            android.graphics.BitmapFactory.decodeFile(logoPath, bounds)
            var sample = 1
            while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= 192) sample *= 2
            android.graphics.BitmapFactory.decodeFile(logoPath, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample })?.asImageBitmap()
        }.getOrNull()
    }
    if (logo != null) {
        // Eigenes Logo ohne Kreis drumherum, nur leicht gerundet.
        androidx.compose.foundation.Image(logo, null, contentScale = androidx.compose.ui.layout.ContentScale.Fit, modifier = Modifier.size(size).clip(RoundedCornerShape(size * 0.18f)))
        return
    }
    // Nur das Zeichen selbst in seiner Farbe, kein Kreis und kein Hintergrund (Kai: Kreise wirken billig).
    val brand = account?.let { BrandMarks.map[it.id] } ?: account?.let {
        when (providerName(it.email)) { "GMAIL" -> "google"; "OUTLOOK" -> "microsoft"; else -> "" }
    } ?: ""
    when (brand) {
        "google" -> Canvas(Modifier.size(size)) {
            val w = this.size.minDimension
            val stroke = w * 0.2f
            val inset = stroke / 2
            val box = Size(w - stroke, w - stroke)
            val tl = Offset(inset, inset)
            // Bögen im Uhrzeigersinn ab 3 Uhr: Blau unten rechts, Grün unten, Gelb links unten, Rot oben.
            drawArc(Color(0xFF4285F4), 0f, 45f, false, tl, box, style = Stroke(stroke))
            drawArc(Color(0xFF34A853), 45f, 90f, false, tl, box, style = Stroke(stroke))
            drawArc(Color(0xFFFBBC05), 135f, 70f, false, tl, box, style = Stroke(stroke))
            drawArc(Color(0xFFEA4335), 205f, 115f, false, tl, box, style = Stroke(stroke))
            // Querbalken des G
            drawRect(Color(0xFF4285F4), Offset(w / 2, w / 2 - stroke / 2), Size(w / 2, stroke))
        }
        "microsoft" -> Canvas(Modifier.size(size)) {
            val w = this.size.minDimension
            val g = w * 0.08f
            val q = (w - g) / 2
            drawRect(Color(0xFFF25022), Offset(0f, 0f), Size(q, q))
            drawRect(Color(0xFF7FBA00), Offset(q + g, 0f), Size(q, q))
            drawRect(Color(0xFF00A4EF), Offset(0f, q + g), Size(q, q))
            drawRect(Color(0xFFFFB900), Offset(q + g, q + g), Size(q, q))
        }
        "strato" -> BrandLetter("S", Color(0xFFFF8800), size)
        "klug" -> BrandLetter("K", Color(0xFFE30613), size)
        else -> if (account == null) Mail42Mark(size) else BrandLetter(account.label.take(1).uppercase(), hex(account.color), size)
    }
}

/** Ein einzelner kräftiger Buchstabe als Zeichen, ohne Kreis. */
/** Abschnitte, die keine eigene Überschrift bekommen (Datum wie im Leitstand nur rechts in der Zeile). */
/** Leise Wochen-Überschrift wie im Leitstand: grau, klein, rechts die Anzahl und ein kleiner Pfeil. */
@Composable
private fun WeekHeader(label: String, count: Int, open: Boolean, foldable: Boolean, onToggle: () -> Unit) {
    val p = P
    val turn = androidx.compose.animation.core.animateFloatAsState(if (open) 0f else -90f, Motion.spec(), label = "pfeil").value
    Row(
        Modifier.fillMaxWidth().background(p.list)
            .then(if (foldable) Modifier.clickable(onClick = onToggle) else Modifier)
            .padding(start = 32.dp, end = 20.dp, top = 14.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        T(label, size = 13f, color = p.text3, weight = FontWeight.Medium, modifier = Modifier.weight(1f), maxLines = 1, exact = true)
        if (!open) T("$count", size = 13f, color = p.text3, modifier = Modifier.padding(end = 6.dp), exact = true)
        if (foldable) Icon(Icons.Outlined.ExpandMore, if (open) "Einklappen" else "Aufklappen", tint = p.text3,
            modifier = Modifier.size(18.dp).graphicsLayer { rotationZ = turn })
    }
}

private val NO_HEADER = setOf("Angeheftet", "Heute", "Gestern", "Diese Woche", "Früher")

/** Graue Platzhalter in Form der Mailzeilen, über die ein sanfter Lichtschimmer läuft (ruhig in „Seriös“). */
@Composable
fun PlaceholderRows(count: Int = 7) {
    val p = P
    val playful = LocalPlayful.current
    val shift = if (playful) {
        val t = androidx.compose.animation.core.rememberInfiniteTransition(label = "schimmer")
        t.animateFloat(
            -1f, 2f,
            androidx.compose.animation.core.infiniteRepeatable(androidx.compose.animation.core.tween(1300, easing = androidx.compose.animation.core.LinearEasing)),
            label = "schimmer",
        )
    } else null
    val base = p.text.copy(alpha = 0.07f)
    val light = p.text.copy(alpha = 0.13f)
    Column {
        repeat(count) { i ->
            if (i > 0) Box(Modifier.fillMaxWidth().height(1.dp).background(p.separator))
            Column(Modifier.fillMaxWidth().padding(start = 32.dp, end = 20.dp, top = 15.dp, bottom = 15.dp)) {
                val widths = listOf(0.42f, 0.7f, 0.9f)
                widths.forEachIndexed { j, w ->
                    Box(
                        Modifier.padding(top = if (j == 0) 0.dp else 8.dp).fillMaxWidth(w - (i % 3) * 0.06f).height(if (j == 0) 13.dp else 10.dp)
                            .clip(RoundedCornerShape(5.dp))
                            .drawBehind {
                                val x = (shift?.value ?: -1f) * size.width
                                drawRect(
                                    androidx.compose.ui.graphics.Brush.linearGradient(
                                        listOf(base, light, base),
                                        start = Offset(x - size.width * 0.5f, 0f), end = Offset(x + size.width * 0.5f, 0f),
                                    ),
                                )
                            },
                    )
                }
            }
        }
    }
}

/** Das Brief-Zeichen aus dem App-Icon, klein: feiner oranger Ring mit Punkt, darin ein Briefumschlag. */
@Composable
fun Mail42Mark(size: Dp = 26.dp) {
    Canvas(Modifier.size(size)) {
        val w = this.size.minDimension
        val c = Offset(w / 2, w / 2)
        val r = w * 0.44f
        val orange = Color(0xFFFFB05A)
        drawCircle(Color(0x40FF8A1F), r, c, style = Stroke(w * 0.11f))
        drawCircle(orange, r, c, style = Stroke(w * 0.045f))
        // Brief: Rechteck mit Klappe, in hellem Blau wie der Icon-Hintergrund (auf Schwarz und Weiß gut sichtbar).
        val env = Color(0xFF58B4FF)
        val bw = w * 0.46f
        val bh = w * 0.32f
        val tl = Offset(c.x - bw / 2, c.y - bh / 2)
        val sw = w * 0.06f
        drawRoundRect(env, tl, Size(bw, bh), androidx.compose.ui.geometry.CornerRadius(sw), style = Stroke(sw))
        val flap = androidx.compose.ui.graphics.Path().apply {
            moveTo(tl.x + sw, tl.y + sw)
            lineTo(c.x, c.y + bh * 0.12f)
            lineTo(tl.x + bw - sw, tl.y + sw)
        }
        drawPath(flap, env, style = Stroke(sw, join = androidx.compose.ui.graphics.StrokeJoin.Round, cap = androidx.compose.ui.graphics.StrokeCap.Round))
        // Der Punkt oben rechts auf dem Ring.
        val a = Math.toRadians(-45.0)
        drawCircle(orange, w * 0.075f, Offset(c.x + r * Math.cos(a).toFloat(), c.y + r * Math.sin(a).toFloat()))
    }
}

@Composable
private fun BrandLetter(letter: String, color: Color, size: Dp) {
    Box(Modifier.size(size), contentAlignment = Alignment.Center) {
        androidx.compose.material3.Text(
            letter,
            color = color,
            fontSize = with(androidx.compose.ui.platform.LocalDensity.current) { (size * 0.92f).toSp() },
            fontWeight = FontWeight.Black,
            maxLines = 1,
            style = TextStyle(platformStyle = androidx.compose.ui.text.PlatformTextStyle(includeFontPadding = false), lineHeight = with(androidx.compose.ui.platform.LocalDensity.current) { (size * 0.92f).toSp() }),
        )
    }
}

/**
 * Kopf der Mailliste wie in der Klug Zentrale: oben schwarz (auf OLED-Bildschirmen echtes Schwarz)
 * mit Anbieter-Zeichen und Kontoname in Großbuchstaben, darunter der helle Bereich mit runder Kante.
 */
@Composable
private fun ListBar(model: AppModel, onMenu: () -> Unit, onFolders: () -> Unit, wide: Boolean = false) {
    val p = P
    val account = currentAccount(model)
    val primary = (account?.label ?: "Alle Konten").uppercase()
    val provider = account?.let { providerName(it.email) } ?: ""
    val secondary = if (provider.isEmpty() || provider == primary) "" else provider
    // Am Handy nur ein schmaler schwarzer Streifen mit dezenten Zeichen, damit viel Platz für Mails bleibt.
    // Antippen (Logo oder Streifen) lässt von oben „Konto wählen“ mit Konten und Ordnern herunterfahren.
    LaunchedEffect(model.calendarVersion) { model.refreshTomorrow() }
    Column(Modifier.fillMaxWidth().background(Color.Black)) {
        Row(
            Modifier.fillMaxWidth().statusBarsPadding().height(40.dp)
                .padding(start = 10.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            // Tablet: links der Knopf zum Ein- und Ausklappen der Seitenleiste (wie am Mac).
            // Kai 13.12.2026: reagierte am Tablet nicht immer: jetzt eine volle Fingerfläche (48 dp).
            if (wide) Box(
                Modifier.padding(end = 2.dp).size(48.dp, 40.dp).clip(RoundedCornerShape(10.dp)).clickable(onClick = onFolders),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Outlined.ViewSidebar, "Seitenleiste", tint = Color.White.copy(alpha = 0.85f), modifier = Modifier.size(22.dp).graphicsLayer { scaleX = -1f })
            }
            // Kai 07.12.2026: das Zeichen links (etwas größer) öffnet die Ordner, der Name daneben wechselt das Konto.
            Box(
                Modifier.clip(RoundedCornerShape(8.dp)).clickable(onClick = onFolders).padding(4.dp),
                contentAlignment = Alignment.Center,
            ) { ProviderMark(account, 26.dp) }
            Row(Modifier.weight(1f).height(40.dp).clickable(onClick = onMenu).padding(start = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                T(primary, size = 11f, color = Color.White.copy(alpha = 0.55f), weight = FontWeight.Medium, spacing = 2.sp, maxLines = 1)
            }
            // Tablet mit eingeklappter Seitenleiste: „Neue Mail“ als Stift im Kopf.
            if (wide && !model.sideOpen) Box(
                Modifier.clip(RoundedCornerShape(10.dp)).clickable { model.newMail() }.padding(horizontal = 8.dp, vertical = 4.dp),
            ) {
                Icon(Icons.Outlined.Edit, "Neue Mail", tint = Color.White.copy(alpha = 0.85f), modifier = Modifier.size(22.dp))
            }
            AiSparkMenu(model)
            // Kai 08.12.2026: Kalender wieder oben, direkt links neben dem Haus, gleich groß.
            Box(
                Modifier.padding(start = 6.dp).clip(RoundedCornerShape(10.dp))
                    .clickable { model.go(Screen.Calendar) }
                    .padding(horizontal = 8.dp, vertical = 4.dp),
            ) {
                Icon(Icons.Outlined.Event, "Kalender", tint = Color.White.copy(alpha = 0.85f), modifier = Modifier.size(22.dp))
            }
            Box(
                Modifier.clip(RoundedCornerShape(10.dp))
                    .clickable { model.goHome() }
                    .padding(horizontal = 8.dp, vertical = 4.dp),
            ) {
                Icon(Icons.Outlined.Home, "Übersicht", tint = Color.White.copy(alpha = 0.85f), modifier = Modifier.size(22.dp))
            }
        }
    }
}

/**
 * Bedienleiste über der Liste: Ordner, Auswählen, Suche und Filter. Sie steht als erste Zeile in der Liste
 * und schiebt sich beim Scrollen mit weg, damit die Mails bis auf den schwarzen Streifen die ganze Fläche haben.
 */
@Composable
private fun ListControls(model: AppModel, onFolders: () -> Unit) {
    val p = P
    // Kai 06.12.2026 (Vorbild Outlook): ruhig, ohne Kästen. Suche nur als Lupe; erst nach dem Tippen
    // erscheint eine schlichte Eingabezeile ohne Rahmen.
    var searching by remember { mutableStateOf(false) }
    val open = searching || model.search.isNotEmpty()
    Row(
        Modifier.fillMaxWidth().background(p.list).height(52.dp).padding(start = 16.dp, end = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (open) {
            val focus = remember { androidx.compose.ui.focus.FocusRequester() }
            LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
            Icon(Icons.Outlined.Search, null, tint = p.text3, modifier = Modifier.size(20.dp))
            BasicTextField(
                value = model.search,
                onValueChange = { model.updateSearch(it) },
                singleLine = true,
                textStyle = TextStyle(color = p.text, fontSize = (15.5f * p.scale).sp, fontFamily = Fonts.ui),
                cursorBrush = SolidColor(p.brand),
                modifier = Modifier.weight(1f).padding(start = 12.dp).focusRequester(focus),
                decorationBox = { inner ->
                    Box(contentAlignment = Alignment.CenterStart) {
                        if (model.search.isEmpty()) T(if (model.searchEverywhere) "Überall suchen" else "In ${model.mailboxTitle} suchen", size = 15.5f, color = p.text3, maxLines = 1)
                        inner()
                    }
                },
            )
            T("Abbrechen", size = 14f, color = p.link,
                modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable { model.updateSearch(""); searching = false }.padding(horizontal = 10.dp, vertical = 10.dp))
        } else {
            val unread = model.rows.count { it.unread }
            val line = when {
                model.syncing -> "Deep Thought holt Mails ab …"
                else -> model.mailboxTitle + " · " + (if (unread > 0) "$unread ungelesen" else "${model.rows.size} Mails")
            }
            T(line, size = 13.5f, color = p.text2, maxLines = 1, modifier = Modifier.weight(1f))
            SortMenu(model)
            // Tablet (Kai 15.12.2026, = Mac): Lesebereich unten (Spalten wie Outlook) oder daneben.
            if (model.wide) Icon(
                if (model.readerBelow) Icons.Outlined.VerticalSplit else Icons.Outlined.HorizontalSplit,
                if (model.readerBelow) "Lesebereich rechts" else "Lesebereich unten", tint = p.text2,
                modifier = Modifier.clip(CircleShape).clickable { model.changeReaderBelow(!model.readerBelow) }.padding(10.dp).size(21.dp),
            )
            // Kai 07.12.2026: oben nur die Lupe, im Blau des Mail-Zeichens. Termine stehen in der Seitenleiste,
            // Ordner öffnet das Zeichen oben links, Auswählen geht mit langem Druck auf eine Mail.
            Icon(
                Icons.Outlined.Search, "Suchen", tint = Color(0xFF58B4FF),
                modifier = Modifier.clip(CircleShape).clickable { searching = true }.padding(10.dp).size(22.dp),
            )
        }
    }
    CleanupHintStrip(model)
    OfflineStrip(model)
    FilingHintStrip(model)
    // Kai 13.12.2026 abends: sobald die Suche offen ist, oben wählen „Nur Eingang“ oder „Überall“ statt der Reiter.
    if (open) SearchScope(model) else FilterRow(model)
}

/** Kai 12.12.2026: kleiner Knopf neben der Lupe zum Sortieren und Filtern (wie der Sortierknopf am Mac). */
/** Unter dem Suchfeld: „Hier · Überall“ und ob Papierkorb und Spam mitgesucht werden (Kai 13.12.2026). */
@Composable
private fun SearchScope(model: AppModel) {
    val p = P
    Row(
        Modifier.fillMaxWidth().background(p.list).padding(start = 24.dp, end = 16.dp, top = 2.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        @Composable
        fun Choice(label: String, on: Boolean, click: () -> Unit) {
            Box(
                Modifier.clip(RoundedCornerShape(14.dp)).background(if (on) p.text.copy(alpha = 0.09f) else Color.Transparent)
                    .clickable(onClick = click).padding(horizontal = 11.dp, vertical = 5.dp),
            ) { T(label, size = 13f, color = if (on) p.text else p.text3, weight = if (on) FontWeight.SemiBold else FontWeight.Normal) }
        }
        Choice("Nur " + model.mailboxTitle, !model.searchEverywhere) { model.setSearchScope(false, model.searchTrash) }
        Choice("Überall", model.searchEverywhere) { model.setSearchScope(true, model.searchTrash) }
        Spacer(Modifier.weight(1f))
        if (model.searchEverywhere) {
            Choice(if (model.searchTrash) "Mit Papierkorb ✓" else "Mit Papierkorb", model.searchTrash) { model.setSearchScope(true, !model.searchTrash) }
        }
    }
}

/** „Mit KI suchen“ mit dem Funken: Frage in normaler Sprache über alle Postfächer. */
@Composable
private fun AiSearchLine(model: AppModel) {
    val p = P
    if (model.aiResult != null) return
    Row(
        Modifier.fillMaxWidth().background(p.list).clickable(enabled = !model.aiSearching) { model.aiSearch() }
            .padding(start = 28.dp, end = 16.dp, top = 6.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        BigThoughtMark(Modifier.size(20.dp), 0f, 1f, working = model.aiSearching)
        T(
            if (model.aiSearching) "Deep Thought sucht in allen Postfächern …" else "Mit KI suchen: „${model.search.trim()}“",
            size = 14f, color = p.link, maxLines = 1, modifier = Modifier.padding(start = 10.dp),
        )
    }
}

@Composable
private fun SortMenu(model: AppModel) {
    val p = P
    var open by remember { mutableStateOf(false) }
    val active = model.sort != "newest" || model.filter in setOf(ListFilter.UNREAD, ListFilter.FLAGGED, ListFilter.ATTACHMENTS, ListFilter.TO_ME)
    Box {
        Icon(
            Icons.Outlined.SwapVert, "Sortieren und Filtern", tint = if (active) Color(0xFF58B4FF) else p.text3,
            modifier = Modifier.clip(CircleShape).clickable { open = true }.padding(10.dp).size(22.dp),
        )
        Menu42(open, onDismissRequest = { open = false }, containerColor = p.card) {
            @Composable
            fun Item(title: String, on: Boolean, onClick: () -> Unit) {
                androidx.compose.material3.DropdownMenuItem(
                    text = { T(title, size = 15f, weight = if (on) FontWeight.SemiBold else FontWeight.Normal) },
                    trailingIcon = { if (on) Icon(Icons.Outlined.Check, null, tint = p.brand, modifier = Modifier.size(18.dp)) },
                    onClick = { onClick(); open = false },
                )
            }
            Caps("Sortieren", modifier = Modifier.padding(start = 16.dp, top = 8.dp, bottom = 4.dp), color = p.text3)
            for ((key, title) in listOf("newest" to "Neueste zuerst", "oldest" to "Älteste zuerst", "sender" to "Nach Absender", "subject" to "Nach Betreff")) {
                Item(title, model.sort == key) { model.changeSort(key) }
            }
            Box(Modifier.padding(vertical = 4.dp).fillMaxWidth().height(1.dp).background(p.separator))
            Caps("Zeigen", modifier = Modifier.padding(start = 16.dp, top = 8.dp, bottom = 4.dp), color = p.text3)
            val filters = buildList {
                add(ListFilter.ALL to "Fokus")
                add(ListFilter.EVERYTHING to "Alle")
                add(ListFilter.UNREAD to "Ungelesen")
                add(ListFilter.FLAGGED to "Markiert")
                add(ListFilter.ATTACHMENTS to "Mit Anhang")
                if (model.hasMine) add(ListFilter.TO_ME to "An mich")
            }
            for ((f, title) in filters) {
                val on = model.chip == null && (model.filter == f || (f == ListFilter.ALL && model.filter == ListFilter.OTHER))
                Item(title, on) { model.chip = null; model.filter = f }
            }
        }
    }
}

/**
 * Kleiner Kalenderknopf neben der Suche: zeigt, wann der nächste Termin ist (heute orange).
 * Antippen klappt die Termine der nächsten 3 Tage auf; von dort geht es in den Termin oder den Kalender.
 */
@Composable
private fun CalendarPeek(model: AppModel) {
    val p = P
    var open by remember { mutableStateOf(false) }
    var agenda by remember { mutableStateOf<List<de.klug.mail42.core.AgendaDay>>(emptyList()) }
    LaunchedEffect(model.calendarVersion) {
        agenda = Core.call { it.calendarAgenda(3u) }.getOrDefault(emptyList())
    }
    val days = agenda.filter { it.events.isNotEmpty() }
    val firstDay = days.firstOrNull()
    val next = firstDay?.events?.firstOrNull()
    val today = firstDay?.title == "Heute"
    val label = when {
        next == null -> ""
        today -> if (next.allDay) "Heute" else next.timeLabel.substringBefore('–').trim()
        else -> firstDay!!.title.take(6)
    }
    Box(Modifier.padding(start = 8.dp)) {
        Row(
            Modifier.height(40.dp).clip(RoundedCornerShape(12.dp)).border(1.dp, p.separator, RoundedCornerShape(12.dp))
                .clickable { open = true }.padding(horizontal = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Outlined.CalendarMonth, "Nächste Termine", tint = if (today) p.brand else p.text2, modifier = Modifier.size(19.dp))
            if (label.isNotEmpty()) T(label, size = 13f, exact = true, color = if (today) p.brand else p.text2, weight = FontWeight.Medium, maxLines = 1, modifier = Modifier.padding(start = 6.dp))
        }
        Menu42(expanded = open, onDismissRequest = { open = false }, containerColor = p.card, modifier = Modifier.width(280.dp)) {
            T("Nächste Termine", size = 12.5f, color = p.text3, weight = FontWeight.Medium, modifier = Modifier.padding(start = 16.dp, top = 6.dp, bottom = 4.dp))
            if (days.isEmpty()) T("Keine Termine in den nächsten 3 Tagen.", size = 14f, color = p.text2, modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
            var count = 0
            for (d in days) {
                if (count >= 8) break
                T(d.title, size = 12f, color = if (d.title == "Heute") p.brand else p.text3, weight = FontWeight.Medium, modifier = Modifier.padding(start = 16.dp, top = 8.dp, bottom = 2.dp))
                for (ev in d.events) {
                    if (count >= 8) break
                    count++
                    Row(
                        Modifier.fillMaxWidth().clickable { open = false; model.go(Screen.Calendar); model.openEvent(ev) }
                            .padding(horizontal = 16.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(Modifier.size(6.dp).clip(CircleShape).background(hex(ev.color)))
                        T(if (ev.allDay) "Ganztägig" else ev.timeLabel.substringBefore('–').trim(), size = 13f, color = p.text2, maxLines = 1, modifier = Modifier.padding(start = 10.dp).width(64.dp))
                        T(ev.title.ifEmpty { "(Ohne Titel)" }, size = 14f, maxLines = 1, modifier = Modifier.weight(1f))
                    }
                }
            }
            Box(Modifier.padding(top = 6.dp).fillMaxWidth().height(0.7.dp).background(p.separator))
            T("Kalender öffnen", size = 14f, color = p.link, modifier = Modifier.fillMaxWidth().clickable { open = false; model.go(Screen.Calendar) }.padding(horizontal = 16.dp, vertical = 11.dp))
        }
    }
}

/** Ordner-Symbol statt des Worts: beim Antippen springt der Ordner auf, dann gleitet die Ordnerliste herein. */
@Composable
private fun FolderButton(onOpen: () -> Unit) {
    val p = P
    val playful = LocalPlayful.current
    val scope = rememberCoroutineScope()
    var opening by remember { mutableStateOf(false) }
    val scale by androidx.compose.animation.core.animateFloatAsState(
        if (opening) 1.3f else 1f,
        androidx.compose.animation.core.spring(dampingRatio = 0.45f, stiffness = 500f), label = "ordner",
    )
    val tilt by androidx.compose.animation.core.animateFloatAsState(if (opening) -14f else 0f, androidx.compose.animation.core.tween(Motion.MS), label = "kippen")
    Box(
        Modifier.clip(CircleShape).clickable {
            if (!playful) { onOpen(); return@clickable }
            if (opening) return@clickable
            opening = true
            scope.launch {
                kotlinx.coroutines.delay(260)
                onOpen()
                kotlinx.coroutines.delay(350)
                opening = false
            }
        }.padding(8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            if (opening) Icons.Outlined.FolderOpen else Icons.Outlined.Folder, "Ordner",
            tint = if (opening) p.brand else p.text2,
            modifier = Modifier.size(22.dp).graphicsLayer { scaleX = scale; scaleY = scale; rotationZ = tilt },
        )
    }
}

/** Kai 13.12.2026: oben im Markier-Modus nur X, „3 markiert“ und „Alle“; die Aktionen stehen unten in der BulkBar. */
@Composable
private fun SelectionBar(model: AppModel, @Suppress("UNUSED_PARAMETER") onMove: () -> Unit, @Suppress("UNUSED_PARAMETER") onTeam: () -> Unit) {
    val p = P
    Row(
        Modifier.fillMaxWidth().statusBarsPadding().height(56.dp).padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        IconButton(onClick = { model.endSelection() }) { Icon(Icons.Outlined.Close, "Auswahl beenden", tint = p.text) }
        T(markedText(model.selection.size, LocalPlayful.current), size = 16f, weight = FontWeight.Medium, maxLines = 1,
            modifier = Modifier.weight(1f).padding(start = 2.dp))
        // Alle auf einmal markieren (Kai); noch einmal tippen hebt alles auf.
        val all = model.rows.isNotEmpty() && model.selection.size == model.rows.size
        T(
            if (all) "Keine" else "Alle", size = 15f, weight = FontWeight.Medium, color = p.link,
            modifier = Modifier.padding(end = 6.dp).clip(RoundedCornerShape(8.dp)).clickable { model.selectAll() }.padding(horizontal = 10.dp, vertical = 6.dp),
        )
    }
}

/** Schwebende Leiste unten im Markier-Modus: Archiv, Verschieben, Gelesen, Löschen (rot), Mehr. */
@Composable
private fun BulkBar(model: AppModel, onMove: () -> Unit, onTeam: () -> Unit) {
    val p = P
    var more by remember { mutableStateOf(false) }
    val ids = model.selection.toList()
    val rows = model.rows.filter { it.id in model.selection }
    val dark = p.list.luminance() < 0.3f
    val open = rememberSuckProgress(model.sucking).let { t -> when { t <= 0f || t >= 1f -> 0f; t < 0.18f -> t / 0.18f; t < 0.82f -> 1f; else -> (1f - t) / 0.18f } }
    val kind = model.sucking?.kind
    Row(
        Modifier.navigationBarsPadding().padding(horizontal = 14.dp, vertical = 14.dp).fillMaxWidth().height(64.dp)
            // Kai 13.12.2026: muss sich deutlich von der Liste abheben, auch auf Grau und im Dunkeln.
            .shadow(28.dp, RoundedCornerShape(20.dp), ambientColor = Color.Black.copy(alpha = 0.45f), spotColor = Color.Black.copy(alpha = 0.45f))
            // Kai 13.12.2026 abends: dunkelgrau wie die aufgeklappten Menüs (Menu42), in hell und dunkel.
            .clip(RoundedCornerShape(20.dp)).background(Color(0xFF18181B))
            .border(0.8.dp, Color.White.copy(alpha = if (dark) 0.16f else 0.08f), RoundedCornerShape(20.dp)),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val lift = with(androidx.compose.ui.platform.LocalDensity.current) { 20.dp.toPx() }
        @Composable
        fun Btn(key: String, label: String, color: Color, onClick: () -> Unit, icon: @Composable () -> Unit) {
            Column(
                Modifier.weight(1f).fillMaxHeight().clickable(onClickLabel = label, onClick = onClick)
                    .onGloballyPositioned { c -> model.barTargets[key] = c.boundsInRoot().let { Offset(it.center.x, it.top + lift) } },
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
            ) {
                icon()
                T(label, size = 11.5f, color = color, maxLines = 1, modifier = Modifier.padding(top = 3.dp))
            }
        }
        val ink = Color(0xFFE8E8EA)
        val label = Color(0xFFC8C8CC)
        val red = Color(0xFFFF5A52)
        Btn("archive", "Archiv", label, { model.suckThen(ids, "archive") { model.archive(ids) } }) {
            LidIcon("archive", if (kind == "archive") open else 0f, ink)
        }
        Btn("move", "Verschieben", label, onMove) { LidIcon("move", if (kind == "move") open else 0f, ink) }
        val anyUnread = rows.any { it.unread }
        Btn("read", if (anyUnread) "Gelesen" else "Ungelesen", label, { model.setRead(ids, anyUnread) }) {
            Icon(if (anyUnread) Icons.Outlined.MarkEmailRead else Icons.Outlined.MarkEmailUnread, null, tint = ink, modifier = Modifier.size(22.dp))
        }
        Btn("delete", "Löschen", red, { model.suckThen(ids, "delete") { model.delete(ids) } }) {
            LidIcon("delete", if (kind == "delete") open else 0f, red)
        }
        Box(Modifier.weight(1f).fillMaxHeight()) {
            Column(
                Modifier.fillMaxSize().clickable(onClickLabel = "Mehr") { more = true },
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
            ) {
                Icon(Icons.Outlined.MoreHoriz, null, tint = ink, modifier = Modifier.size(22.dp))
                T("Mehr", size = 11.5f, color = label, modifier = Modifier.padding(top = 3.dp))
            }
            Menu42(expanded = more, onDismissRequest = { more = false }) {
                MenuItem("Weiterleiten", Icons.AutoMirrored.Outlined.Forward) { more = false; model.forwardMany(ids) }
                val allPinned = rows.isNotEmpty() && rows.all { it.pinned }
                MenuItem(if (allPinned) "Lösen" else "Anheften", Icons.Outlined.PushPin) { more = false; model.setPinned(ids, !allPinned) }
                MenuItem(if (anyUnread) "Gelesen" else "Ungelesen", if (anyUnread) Icons.Outlined.MarkEmailRead else Icons.Outlined.MarkEmailUnread) { more = false; model.setRead(ids, anyUnread) }
                val anyFlagged = rows.any { it.flagged }
                MenuItem(if (anyFlagged) "Markierung entfernen" else "Markieren", Icons.Outlined.Flag) { more = false; model.setFlagged(ids, !anyFlagged) }
                MenuItem("Bearbeitung und Kategorie …", Icons.Outlined.Category) { more = false; onTeam() }
                MenuItem("In Filter aufnehmen …", Icons.Outlined.FilterList) { more = false; model.chipPicker = ids }
                model.chips.firstOrNull { it.id == model.chip && it.id !in setOf("unread", "important") }?.let { c ->
                    MenuItem("Nicht mehr in „${c.name}“", Icons.Outlined.FilterListOff) { more = false; model.chipSenders(c.id, ids, false) }
                }
            }
        }
    }
}

/** Läuft einmal von 0 bis 1, solange eine Saug-Animation läuft (Löschen etwas länger); sonst 0. */
@Composable
private fun rememberSuckProgress(s: AppModel.Suck?): Float {
    val a = remember { androidx.compose.animation.core.Animatable(0f) }
    LaunchedEffect(s) {
        if (s == null) { a.snapTo(0f); return@LaunchedEffect }
        a.snapTo(0f)
        a.animateTo(1f, androidx.compose.animation.core.tween(if (s.kind == "delete") 1250 else 1000, easing = androidx.compose.animation.core.LinearEasing))
    }
    return if (s == null) 0f else a.value
}

/** Papierkorb, Archiv-Kiste und Ordner als feine Linien; `open` (0 bis 1) hebt Deckel bzw. klappt den Ordner auf. */
@Composable
private fun LidIcon(kind: String, open: Float, color: Color) {
    Canvas(Modifier.size(22.dp)) {
        val u = size.minDimension / 24f
        fun o(x: Float, y: Float) = Offset(x * u, y * u)
        val st = androidx.compose.ui.graphics.drawscope.Stroke(1.8f * u, cap = androidx.compose.ui.graphics.StrokeCap.Round, join = androidx.compose.ui.graphics.StrokeJoin.Round)
        when (kind) {
            "delete" -> {
                drawPath(androidx.compose.ui.graphics.Path().apply { moveTo(6f * u, 8f * u); lineTo(7f * u, 20f * u); lineTo(17f * u, 20f * u); lineTo(18f * u, 8f * u) }, color, style = st)
                drawLine(color, o(10f, 11f), o(10f, 17f), st.width, androidx.compose.ui.graphics.StrokeCap.Round)
                drawLine(color, o(14f, 11f), o(14f, 17f), st.width, androidx.compose.ui.graphics.StrokeCap.Round)
                rotate(-38f * open, pivot = o(4f, 6.5f)) {
                    drawLine(color, o(4f, 6.5f), o(20f, 6.5f), st.width, androidx.compose.ui.graphics.StrokeCap.Round)
                    drawPath(androidx.compose.ui.graphics.Path().apply { moveTo(9.5f * u, 6.5f * u); lineTo(9.5f * u, 4f * u); lineTo(14.5f * u, 4f * u); lineTo(14.5f * u, 6.5f * u) }, color, style = st)
                }
            }
            "archive" -> {
                drawPath(androidx.compose.ui.graphics.Path().apply { moveTo(5f * u, 10f * u); lineTo(5f * u, 20f * u); lineTo(19f * u, 20f * u); lineTo(19f * u, 10f * u) }, color, style = st)
                drawLine(color, o(10f, 14f), o(14f, 14f), st.width, androidx.compose.ui.graphics.StrokeCap.Round)
                translate(top = -3.5f * u * open) {
                    rotate(-14f * open, pivot = o(3f, 9f)) {
                        drawRoundRect(color, o(3f, 4.5f), Size(18f * u, 5f * u), CornerRadius(1.2f * u), style = st)
                    }
                }
            }
            else -> {
                drawPath(androidx.compose.ui.graphics.Path().apply {
                    moveTo(3f * u, 19f * u); lineTo(3f * u, 6f * u); lineTo(9.5f * u, 6f * u); lineTo(11.5f * u, 8.5f * u); lineTo(21f * u, 8.5f * u); lineTo(21f * u, 19f * u); close()
                }, color, style = st)
                // Die vordere Klappe kippt nach vorn und gibt die Öffnung frei.
                val top = 11.5f + 4.5f * open
                val out = 2.2f * open
                drawPath(androidx.compose.ui.graphics.Path().apply {
                    moveTo(3f * u, 19f * u); lineTo((3f - out) * u, top * u); lineTo((21f + out) * u, top * u); lineTo(21f * u, 19f * u)
                }, color, style = st)
            }
        }
    }
}

/**
 * Kai 13.12.2026: Beim Löschen werden die Mails zerknüllt und fliegen als Papierkugel in den Papierkorb;
 * beim Archivieren und Verschieben werden sie zu kleinen Briefen, die in Kiste bzw. Ordner fliegen.
 */
@Composable
private fun SuckOverlay(model: AppModel) {
    val s = model.sucking ?: return
    val t = rememberSuckProgress(s)
    val p = P
    var origin by remember { mutableStateOf(Offset.Zero) }
    val target = model.barTargets[s.kind] ?: return
    val rects = remember(s) {
        s.ids.mapNotNull { model.rowBounds[it] }.filter { it.height > 0f }.sortedBy { it.top }.take(12)
    }
    val crumple = s.kind == "delete"
    // Zufällige, aber feste Knitterpunkte je Mail.
    val seeds = remember(s) { rects.indices.map { i -> FloatArray(10) { k -> (((i + 3) * 7919 + k * 104729) % 1000) / 1000f } } }
    Canvas(Modifier.fillMaxSize().onGloballyPositioned { origin = it.boundsInRoot().topLeft }) {
        val end = target - origin
        val ease = androidx.compose.animation.core.FastOutSlowInEasing
        rects.forEachIndexed { i, r0 ->
            val r = r0.translate(-origin)
            val local = ((t - i * 0.04f) / 0.9f).coerceIn(0f, 1f)
            if (local >= 1f) return@forEachIndexed
            // Erst verwandeln (Knüllen bzw. Falten), dann fliegen.
            val morph = ease.transform((local / 0.42f).coerceIn(0f, 1f))
            val fly = ease.transform(((local - 0.38f) / 0.62f).coerceIn(0f, 1f))
            val small = if (crumple) 26.dp.toPx() else 30.dp.toPx()
            val smallH = if (crumple) 26.dp.toPx() else 21.dp.toPx()
            val w0 = r.width + (small - r.width) * morph
            val h0 = r.height + (smallH - r.height) * morph
            val shrink = 1f - 0.55f * fly
            val w = w0 * shrink
            val h = h0 * shrink
            val cx = r.center.x + (end.x - r.center.x) * fly
            val cy = r.center.y + (end.y - r.center.y) * fly * fly - kotlin.math.sin(Math.PI * fly).toFloat() * 46.dp.toPx()
            val a = (if (fly > 0.85f) 1f - (fly - 0.85f) / 0.15f else 1f).coerceIn(0f, 1f)
            val spin = if (crumple) 220f * fly + 25f * morph else 18f * kotlin.math.sin(Math.PI * fly).toFloat()
            rotate(spin, pivot = Offset(cx, cy)) {
                if (crumple && morph > 0.55f) {
                    // Papierkugel: unruhiger Umriss mit Knitterlinien.
                    val k = seeds[i]
                    val path = androidx.compose.ui.graphics.Path()
                    val n = 10
                    for (j in 0 until n) {
                        val ang = (j / n.toFloat()) * 2 * Math.PI
                        val rad = (w / 2) * (0.78f + 0.3f * k[j])
                        val x = cx + (kotlin.math.cos(ang) * rad).toFloat()
                        val y = cy + (kotlin.math.sin(ang) * rad).toFloat()
                        if (j == 0) path.moveTo(x, y) else path.lineTo(x, y)
                    }
                    path.close()
                    drawPath(path, Color(0xFFF4F4F1).copy(alpha = a))
                    drawPath(path, Color(0xFFB8B8B2).copy(alpha = a), style = androidx.compose.ui.graphics.drawscope.Stroke(1.dp.toPx()))
                    for (j in 0 until 4) {
                        val ang = k[j + 4] * 6.28f
                        val ln = w * 0.32f
                        drawLine(Color(0xFFC6C6C0).copy(alpha = a), Offset(cx - kotlin.math.cos(ang) * ln * 0.3f, cy - kotlin.math.sin(ang) * ln * 0.3f),
                            Offset(cx + kotlin.math.cos(ang) * ln, cy + kotlin.math.sin(ang) * ln), 0.9.dp.toPx())
                    }
                } else {
                    val tl = Offset(cx - w / 2, cy - h / 2)
                    val rad = CornerRadius(if (crumple) 10.dp.toPx() * (1f - morph) + 3.dp.toPx() else 10.dp.toPx() * (1f - morph) + 2.dp.toPx())
                    val paper = if (crumple) Color(0xFFF4F4F1) else p.card
                    drawRoundRect(lerpColor(p.selection, paper, morph).copy(alpha = a), tl, Size(w, h), rad)
                    drawRoundRect(p.separator.copy(alpha = a), tl, Size(w, h), rad, style = androidx.compose.ui.graphics.drawscope.Stroke(1.dp.toPx()))
                    if (morph < 0.6f) {
                        val la = a * (1f - morph / 0.6f)
                        val lx = tl.x + w * 0.08f
                        drawRoundRect(p.text.copy(alpha = 0.55f * la), Offset(lx, tl.y + h * 0.28f), Size(w * 0.35f, h * 0.1f), CornerRadius(h * 0.05f))
                        drawRoundRect(p.text2.copy(alpha = 0.35f * la), Offset(lx, tl.y + h * 0.55f), Size(w * 0.7f, h * 0.08f), CornerRadius(h * 0.04f))
                    }
                    if (crumple && morph > 0.15f) {
                        // Erste Knitterfalten, bevor das Blatt zur Kugel wird.
                        val fa = a * ((morph - 0.15f) / 0.4f).coerceIn(0f, 1f)
                        drawLine(Color(0xFFBDBDB6).copy(alpha = fa), Offset(tl.x + w * 0.1f, tl.y + h * 0.2f), Offset(tl.x + w * 0.6f, tl.y + h * 0.9f), 1.dp.toPx())
                        drawLine(Color(0xFFBDBDB6).copy(alpha = fa), Offset(tl.x + w * 0.9f, tl.y + h * 0.15f), Offset(tl.x + w * 0.35f, tl.y + h * 0.7f), 1.dp.toPx())
                    }
                    if (!crumple && morph > 0.5f) {
                        // Briefumschlag: Klappe als V.
                        val va = a * ((morph - 0.5f) / 0.5f)
                        val path = androidx.compose.ui.graphics.Path().apply {
                            moveTo(tl.x + 1.5f, tl.y + 1.5f); lineTo(cx, tl.y + h * 0.58f); lineTo(tl.x + w - 1.5f, tl.y + 1.5f)
                        }
                        drawPath(path, p.text2.copy(alpha = va), style = androidx.compose.ui.graphics.drawscope.Stroke(1.1.dp.toPx(), join = androidx.compose.ui.graphics.StrokeJoin.Round))
                    }
                }
            }
        }
    }
}

private fun lerpColor(a: Color, b: Color, t: Float) = androidx.compose.ui.graphics.lerp(a, b, t.coerceIn(0f, 1f))

@Composable
fun MenuItem(text: String, icon: ImageVector, onClick: () -> Unit) {
    DropdownMenuItem(
        text = { T(text, size = 15f) },
        leadingIcon = { Icon(icon, null, tint = P.text2) },
        onClick = onClick,
    )
}

/** Nadel fürs Anheften: blau wie die Lupe (Kai 14.12.2026: „der pin blau nicht orange“). */
internal val PinBlue = Color(0xFF58B4FF)

@Composable
private fun FilterRow(model: AppModel) {
    val p = P
    val other = model.otherCount
    // Reiter unterstrichen statt Kästchen (Kai 06.12.2026).
    Column(Modifier.fillMaxWidth().background(p.list)) {
        val extra = model.chip == null && model.filter in setOf(ListFilter.UNREAD, ListFilter.FLAGGED, ListFilter.ATTACHMENTS, ListFilter.TO_ME, ListFilter.IMPORTANT, ListFilter.PINNED)
        // Kai 13.12.2026 (ruhig wie im Vorbild): nur Alle, Fokus (N), Sonstige (N) in Mail-Schriftgröße, ein aktiver
        // Filter erscheint als Reiter mit ×. Weitere Filter holt das leise „+“ rechts (Menü), nicht als feste Reiter.
        Row(Modifier.fillMaxWidth().padding(start = 8.dp, end = 6.dp), verticalAlignment = Alignment.Bottom) {
            @Composable
            fun Tab(title: String, on: Boolean, onLong: (() -> Unit)? = null, pin: (() -> Unit)? = null, lead: Boolean = false, onClick: () -> Unit) {
                Column(
                    Modifier.width(androidx.compose.foundation.layout.IntrinsicSize.Max).clip(RoundedCornerShape(8.dp))
                        .combinedClickable(onClick = onClick, onLongClick = onLong)
                        .padding(horizontal = 10.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (lead) Icon(Icons.Filled.PushPin, null, tint = PinBlue,
                            modifier = Modifier.padding(end = 4.dp, bottom = 3.dp).size(14.dp).graphicsLayer { rotationZ = 35f })
                        T(title, size = 15f, weight = if (on) FontWeight.SemiBold else FontWeight.Medium, color = if (on) p.text else p.text3, maxLines = 1,
                            modifier = Modifier.padding(top = 6.dp, bottom = 9.dp))
                        // Kai 14.12.2026: ein gewählter Filter lässt sich direkt am Reiter mit der Nadel anheften.
                        if (pin != null) Box(
                            Modifier.padding(start = 4.dp, bottom = 3.dp).size(28.dp).clip(CircleShape).clickable(onClickLabel = "Als Reiter anheften", onClick = pin),
                            contentAlignment = Alignment.Center,
                        ) { Icon(Icons.Outlined.PushPin, "Als Reiter anheften", tint = PinBlue, modifier = Modifier.size(16.dp)) }
                    }
                    Box(Modifier.fillMaxWidth().height(2.5.dp).clip(RoundedCornerShape(2.dp)).background(if (on) p.brand else Color.Transparent))
                }
            }
            val tabScroll = rememberScrollState()
            // Ein neu gewählter Filter steht ganz rechts: dorthin rollen, damit sein × und die Nadel sichtbar sind.
            val loose = (extra && "f:" + model.filter.name !in model.tabPins) || (model.chip != null && model.chip !in model.tabPins)
            LaunchedEffect(model.filter, model.chip, loose) { if (loose) { kotlinx.coroutines.delay(50); tabScroll.animateScrollTo(tabScroll.maxValue) } }
            Row(Modifier.weight(1f).horizontalScroll(tabScroll), verticalAlignment = Alignment.Bottom) {
                val plain = model.chip == null
                Tab("Alle", plain && (model.filter == ListFilter.EVERYTHING || (other == 0 && model.filter == ListFilter.ALL))) { model.chip = null; model.filter = ListFilter.EVERYTHING }
                if (other > 0) {
                    if (model.showFocusTab) Tab("Fokus (${model.focusCount})", plain && model.filter == ListFilter.ALL) { model.chip = null; model.filter = ListFilter.ALL }
                    if (model.showOtherTab) Tab("Sonstige ($other)", plain && model.filter == ListFilter.OTHER) { model.chip = null; model.filter = ListFilter.OTHER }
                }
                // Angeheftete Filter stehen als feste Reiter da (Kai 13.12.2026), ein anderer gewählter mit ×.
                // Lösen: langer Druck auf den angehefteten Reiter.
                for (c in model.chips.filter { it.id in model.tabPins }) {
                    Tab(c.name, model.chip == c.id, onLong = { model.toggleTabPin(c.id); model.toast("„${c.name}“ gelöst") }) { model.chip = if (model.chip == c.id) null else c.id }
                }
                // Filter aus dem Sortierknopf (Ungelesen, Wichtig, …) lassen sich genauso anheften: „f:UNREAD“.
                for (f in ListFilter.entries.filter { "f:" + it.name in model.tabPins }) {
                    Tab(f.title, model.chip == null && model.filter == f, lead = f == ListFilter.PINNED, onLong = { model.toggleTabPin("f:" + f.name); model.toast("„${f.title}“ gelöst") }) {
                        model.chip = null; model.filter = if (model.filter == f) ListFilter.ALL else f
                    }
                }
                model.chips.firstOrNull { it.id == model.chip && it.id !in model.tabPins }?.let { c ->
                    Tab("${c.name}  ×", true, pin = { model.toggleTabPin(c.id) }) { model.chip = null }
                }
                // Filter aus dem Sortierknopf (Kai 12.12.2026): als eigener Reiter mit ×, ein Tipp nimmt ihn weg, die Nadel heftet ihn an.
                if (extra && "f:" + model.filter.name !in model.tabPins) {
                    val f = model.filter
                    Tab("${f.title}  ×", true, pin = { model.toggleTabPin("f:" + f.name) }) { model.filter = ListFilter.ALL }
                }
            }
            var pick by remember { mutableStateOf(false) }
            Box {
                Box(
                    Modifier.padding(start = 2.dp, bottom = 6.dp).size(32.dp).clip(CircleShape).clickable { pick = true },
                    contentAlignment = Alignment.Center,
                ) { Icon(Icons.Outlined.Add, "Filter wählen", tint = p.text3, modifier = Modifier.size(19.dp)) }
                Menu42(expanded = pick, onDismissRequest = { pick = false }) {
                    T("Antippen zeigt, Nadel heftet als Reiter an", size = 12f, color = P.text3, modifier = Modifier.padding(start = 12.dp, end = 12.dp, top = 6.dp, bottom = 2.dp))
                    for (c in model.chips) {
                        val pinned = c.id in model.tabPins
                        DropdownMenuItem(
                            text = { T(c.name, size = 15f, weight = if (model.chip == c.id) FontWeight.SemiBold else FontWeight.Normal) },
                            onClick = { pick = false; model.chip = if (model.chip == c.id) null else c.id },
                            trailingIcon = {
                                Box(
                                    Modifier.size(36.dp).clip(CircleShape).clickable(onClickLabel = if (pinned) "Reiter lösen" else "Als Reiter anheften") { model.toggleTabPin(c.id) },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Icon(if (pinned) Icons.Filled.PushPin else Icons.Outlined.PushPin, null,
                                        tint = if (pinned) PinBlue else P.text3, modifier = Modifier.size(18.dp))
                                }
                            },
                        )
                    }
                    // Kai 14.12.2026: angeheftete Mails als eigener Reiter; mit der Nadel fest eingeblendet stehen sie nur dort.
                    val pinOn = model.pinnedApart
                    DropdownMenuItem(
                        text = { T("Angeheftet", size = 15f, weight = if (model.chip == null && model.filter == ListFilter.PINNED) FontWeight.SemiBold else FontWeight.Normal) },
                        leadingIcon = { Icon(Icons.Filled.PushPin, null, tint = PinBlue, modifier = Modifier.size(17.dp)) },
                        onClick = { pick = false; model.chip = null; model.filter = ListFilter.PINNED },
                        trailingIcon = {
                            Box(
                                Modifier.size(36.dp).clip(CircleShape).clickable(onClickLabel = if (pinOn) "Reiter lösen" else "Als Reiter anheften") { model.toggleTabPin("f:PINNED") },
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(if (pinOn) Icons.Filled.PushPin else Icons.Outlined.PushPin, null,
                                    tint = if (pinOn) PinBlue else P.text3, modifier = Modifier.size(18.dp))
                            }
                        },
                    )
                    androidx.compose.material3.HorizontalDivider(color = P.separator, thickness = 0.5.dp, modifier = Modifier.padding(vertical = 2.dp))
                    DropdownMenuItem(text = { T("Filter bearbeiten …", size = 15f, color = P.text2) }, onClick = { pick = false; model.chipEditor = true })
                }
            }
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(p.separator))
    }
}

@Composable
private fun SwipeRow(model: AppModel, row: MessageRow, lead: androidx.compose.runtime.State<androidx.compose.ui.unit.Dp>) {
    val p = P
    // Löschen und Archivieren nur mit deutlichem Ziehen über die halbe Breite. Ein kurzer Schubs
    // (auch ein schneller) zählt nicht.
    // Breite nur merken, nicht als Zustand: sonst wird jede neu hereinscrollende Zeile zweimal aufgebaut.
    val width = remember { FloatArray(1) }
    val holder = remember { arrayOfNulls<androidx.compose.material3.SwipeToDismissBoxState>(1) }
    fun farEnough(): Boolean {
        val off = runCatching { holder[0]!!.requireOffset() }.getOrDefault(0f)
        return width[0] > 0f && kotlin.math.abs(off) >= width[0] * 0.5f
    }
    val state = rememberSwipeToDismissBoxState(
        confirmValueChange = { value ->
            if (value != SwipeToDismissBoxValue.Settled && !farEnough()) return@rememberSwipeToDismissBoxState false
            when (value) {
                SwipeToDismissBoxValue.StartToEnd -> model.swipe(model.swipeRight, row)
                SwipeToDismissBoxValue.EndToStart -> model.swipe(model.swipeLeft, row)
                SwipeToDismissBoxValue.Settled -> false
            }
        },
        positionalThreshold = { it * 0.5f },
    )
    holder[0] = state
    SwipeToDismissBox(
        state = state,
        modifier = Modifier.onSizeChanged { width[0] = it.width.toFloat() },
        enableDismissFromStartToEnd = !model.selecting,
        enableDismissFromEndToStart = !model.selecting,
        backgroundContent = {
            // Farbe und Schrift kommen erst, wenn man wirklich zieht, und werden kräftiger, je weiter es geht.
            val off = runCatching { state.requireOffset() }.getOrDefault(0f)
            val frac = if (width[0] > 0f) kotlin.math.abs(off) / width[0] else 0f
            val strength = ((frac - 0.12f) / 0.38f).coerceIn(0f, 1f)
            val right = state.dismissDirection == SwipeToDismissBoxValue.StartToEnd && strength > 0f
            val left = state.dismissDirection == SwipeToDismissBoxValue.EndToStart && strength > 0f
            val action = if (right) model.swipeRight else model.swipeLeft
            // Farben nach der Regel: Rot nur für Löschen, Orange für „Später“ und „Anheften“, Grün fürs Archiv.
            val color = when (action) {
                "delete" -> p.danger
                "later", "pin" -> p.brand
                "read" -> p.link
                else -> p.success
            }
            val (icon, label) = when (action) {
                "delete" -> Icons.Outlined.Delete to "Löschen"
                "later" -> Icons.Outlined.Snooze to "Später"
                "pin" -> Icons.Filled.PushPin to if (row.pinned) "Lösen" else "Anheften"
                "read" -> Icons.Outlined.Drafts to if (row.unread) "Gelesen" else "Ungelesen"
                else -> Icons.Outlined.Archive to "Archivieren"
            }
            Box(
                Modifier.fillMaxSize().background(
                    if (right || left) color.copy(alpha = 0.35f + 0.65f * strength) else Color.Transparent
                ).padding(horizontal = 24.dp),
                contentAlignment = if (right) Alignment.CenterStart else Alignment.CenterEnd,
            ) {
                if (right || left) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(icon, null, tint = Color.White)
                        T(label, size = 14f, color = Color.White, weight = FontWeight.SemiBold)
                    }
                }
            }
        },
    ) {
        MessageRowView(model, row, lead)
    }
}

/** Kleiner Markier-Kreis: leer ein feiner Ring, markiert ein roter Punkt mit sanft pulsierendem Hof. */
@Composable
fun SelectDot(checked: Boolean, modifier: Modifier = Modifier) {
    val p = P
    val red = p.danger
    val pulse = if (checked && LocalPlayful.current) {
        androidx.compose.animation.core.rememberInfiniteTransition(label = "puls").animateFloat(
            0f, 1f,
            androidx.compose.animation.core.infiniteRepeatable(androidx.compose.animation.core.tween(1300, easing = Motion.easing)),
            label = "puls",
        ).value
    } else 0f
    val grow = androidx.compose.animation.core.animateFloatAsState(if (checked) 1f else 0f, Motion.spec(), label = "punkt").value
    androidx.compose.foundation.Canvas(modifier.size(12.dp)) {
        val c = center
        val r = 4.5.dp.toPx()
        if (pulse > 0f) drawCircle(red.copy(alpha = 0.35f * (1f - pulse)), radius = r * (1f + 0.9f * pulse), center = c)
        drawCircle(p.text3.copy(alpha = 0.55f * (1f - grow)), radius = r, center = c, style = androidx.compose.ui.graphics.drawscope.Stroke(1.2.dp.toPx()))
        if (grow > 0f) drawCircle(red, radius = r * grow, center = c)
    }
}

/** „3 markiert“, bei 42 mit der Antwort auf alles (wie auf dem Mac). */
fun markedText(n: Int, playful: Boolean = true) = if (n == 42 && playful) "42 markiert · die Antwort" else "$n markiert"

/**
 * Zum Markieren ein kleines Handtuch statt eines großen Kreises (wie auf dem Mac):
 * leer ein feiner Umriss mit zwei Streifen, markiert blau gefüllt.
 */
@Composable
fun TowelMark(checked: Boolean, modifier: Modifier = Modifier, faint: Boolean = false) {
    val p = P
    val color = when {
        checked -> p.link
        faint -> p.text3.copy(alpha = 0.45f)
        else -> p.text3
    }
    val stripe = if (checked) Color.White.copy(alpha = 0.9f) else color
    Canvas(modifier.size(18.dp)) {
        val u = size.width / 14f // gezeichnet in einem 14er-Raster, wie auf dem Mac
        // Stange
        drawRoundRect(color, topLeft = Offset(0f, 0f), size = Size(14 * u, 1.6f * u), cornerRadius = CornerRadius(0.8f * u))
        // Handtuch
        val left = 2 * u
        val top = 1.6f * u
        val w = 10 * u
        val h = 12 * u
        if (checked) drawRoundRect(color, Offset(left, top), Size(w, h), CornerRadius(2 * u))
        else drawRoundRect(color, Offset(left + 0.5f * u, top + 0.5f * u), Size(w - u, h - u), CornerRadius(2 * u), style = Stroke(width = u))
        val y2 = top + h - 2.6f * u - 0.5f * u
        val y1 = y2 - 2.6f * u
        drawRect(stripe, Offset(left + u, y1), Size(w - 2 * u, u))
        drawRect(stripe, Offset(left + u, y2), Size(w - 2 * u, u))
    }
}

@Composable
private fun MessageRowView(model: AppModel, row: MessageRow, leadState: androidx.compose.runtime.State<androidx.compose.ui.unit.Dp>) {
    if (model.columnsMode) { ColumnRowView(model, row); return }
    val p = P
    val selected = row.id in model.selection
    val density = model.settings?.density ?: Density.COMFORTABLE
    val compact = density == Density.COMPACT
    val medium = density == Density.MEDIUM
    val pad = when (density) { Density.COMPACT -> 8.dp; Density.MEDIUM -> 11.dp; Density.COMFORTABLE -> 13.dp }
    Row(
        Modifier
            .fillMaxWidth()
            // Lage nur merken, wo der Saug-Effekt sie braucht (markierte Zeilen); sonst kostet es bei jedem Bild beim Rollen.
            .then(if (model.selecting && row.id in model.selection) Modifier.onGloballyPositioned { model.rowBounds[row.id] = it.boundsInRoot() } else Modifier)
            .dissolve(row.id in model.dusting, p.text2)
            .background(if (selected || (model.wide && (model.screen as? Screen.Reader)?.id == row.id)) p.selection else p.list)
            .combinedClickable(
                onClick = {
                    if (model.selecting) model.toggleSelect(row.id) else model.go(Screen.Reader(row.id))
                },
                onLongClick = { model.toggleSelect(row.id) },
            )
            .padding(end = 20.dp, top = pad, bottom = pad),
    ) {
        // Normal nutzt die Mail die ganze Breite (Kai). Erst beim Markieren (lange drücken) fährt vorn
        // im Rand ein kleiner Kreis statt des Ungelesen-Punkts. Ungelesen zeigt wie im Leitstand ein Punkt im linken Rand,
        // der Text bleibt dabei bündig (Kai: orange statt rot).
        val lead = leadState.value
        Box(
            Modifier.width(lead).height(if (compact) 36.dp else 40.dp)
                .then(if (model.selecting) Modifier.clickable { model.toggleSelect(row.id) } else Modifier),
            contentAlignment = Alignment.TopCenter,
        ) {
            if (model.selecting) {
                // Markieren (Kai): kein Handtuch mehr, sondern ein kleiner Kreis im Rand, so groß wie der
                // Ungelesen-Punkt. Markiert wird er rot und pulsiert leicht (Rot = gleich weg).
                SelectDot(selected, Modifier.padding(top = 5.dp))
            } else if (row.unread) {
                Box(Modifier.padding(top = 7.dp).size(8.dp).clip(CircleShape).background(p.unread))
            }
        }
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                model.logos[row.id]?.let { logo ->
                    androidx.compose.foundation.Image(
                        logo, null,
                        modifier = Modifier.padding(end = 7.dp).size(18.dp).clip(RoundedCornerShape(4.dp)),
                    )
                }
                // Nur der Absender ist kräftig, wie im Leitstand: halbfett wenn ungelesen, sonst mittel.
                // Wie im Leitstand: Absender kaum größer als der Betreff, nur etwas kräftiger.
                T(row.sender, size = 15f, weight = if (row.unread) FontWeight.SemiBold else FontWeight.Medium, maxLines = 1, modifier = Modifier.weight(1f), exact = true)
                if (row.flagged) Icon(Icons.Outlined.Flag, "Markiert", tint = p.flag, modifier = Modifier.padding(start = 6.dp).size(15.dp))
                if (row.pinned) Icon(Icons.Filled.PushPin, "Angeheftet", tint = PinBlue, modifier = Modifier.padding(start = 6.dp).size(15.dp).graphicsLayer { rotationZ = 35f })
                // Kai 13.12.2026: Ist der Anhang abgelegt (Drive oder Ordner), wird die Büroklammer zur kleinen Wolke mit Haken.
                if (row.filed) Icon(Icons.Outlined.CloudDone, "Anhang abgelegt", tint = FiledBlue.copy(alpha = 0.85f), modifier = Modifier.padding(start = 4.dp).size(14.dp))
                else if (row.hasAttachments) Icon(Icons.Outlined.AttachFile, "Anhang", tint = p.text3, modifier = Modifier.padding(start = 4.dp).size(14.dp))
                if (row.answered) Icon(Icons.AutoMirrored.Outlined.Reply, "Beantwortet", tint = p.text3, modifier = Modifier.padding(start = 4.dp).size(14.dp))
                T(row.dateLabel, size = 13f, color = p.text3, modifier = Modifier.padding(start = 8.dp), maxLines = 1, exact = true)
            }
            if (compact && row.place.isNotEmpty()) T(row.place, size = 12f, color = p.text3, maxLines = 1)
            if (compact) {
                // Kompakt: zwei Zeilen je Mail, unten „Betreff · Vorschau“.
                val line = buildAnnotatedString {
                    withStyle(SpanStyle(color = p.text, fontWeight = FontWeight.Normal)) { append(row.subject) }
                    val pv = (if (model.aiList) model.aiLines[row.id] else null) ?: row.preview
                    if (pv.isNotEmpty()) withStyle(SpanStyle(color = p.text2)) { append("  ·  " + pv) }
                }
                Text(
                    line, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    fontFamily = Fonts.ui, fontSize = (14f * p.scale).sp, modifier = Modifier.padding(top = 2.dp),
                )
                if (workLabel(row).isNotEmpty()) Row(Modifier.padding(top = 4.dp)) { WorkBadge(row) }
            } else {
                if (row.place.isNotEmpty()) T(row.place, size = 12f, color = p.text3, maxLines = 1, modifier = Modifier.padding(top = 1.dp))
                T(row.subject, size = 15f, weight = FontWeight.Normal, maxLines = 1, modifier = Modifier.padding(top = 3.dp), exact = true)
                // Wie im Leitstand bis zu zwei Zeilen Vorschau, eng gesetzt.
                // Mit KI (Pro-Schalter): kurze Einordnung statt der Vorschau, sonst die normale Vorschau.
                val line = (if (model.aiList) model.aiLines[row.id] else null) ?: row.preview
                if (line.isNotEmpty()) T(line, size = 14f, color = p.text3, maxLines = model.previewLines, modifier = Modifier.padding(top = 3.dp), exact = true)
                if (row.categories.isNotEmpty() || workLabel(row).isNotEmpty()) {
                    Row(Modifier.padding(top = if (medium) 4.dp else 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        WorkBadge(row)
                        for (c in row.categories) {
                            val color = hex(c.color)
                            Box(
                                Modifier.clip(RoundedCornerShape(6.dp)).background(color.copy(alpha = 0.16f)).padding(horizontal = 7.dp, vertical = 2.dp),
                            ) { T(c.name, size = 11.5f, color = color, weight = FontWeight.Medium) }
                        }
                    }
                }
            }
        }
    }
}

/**
 * Seitenleiste wie am Mac (Ansicht D, Kai 06.12.2026): oben die drei Sammelorte, dann jedes Konto genau
 * eine Zeile. Ordner stehen nie von selbst da: „···“ (oder langes Tippen) öffnet die Ordner des Kontos mit
 * Suche, „Mehr …“ das Seltene (Kategorien, Anhänge …). Unten der Knopf zum Aufräumen mit KI.
 */
@Composable
fun Sidebar(model: AppModel, open: Boolean = true, fixed: Boolean = false, onPick: (String) -> Unit) {
    val p = P
    val account = currentAccount(model)
    // Welche Ordnerliste gerade offen ist: Konto-ID, -1 = „Mehr …“, null = Übersicht.
    var drill by remember { mutableStateOf<Long?>(null) }
    var query by remember { mutableStateOf("") }
    LaunchedEffect(open) { if (!open) { drill = null; query = "" } }
    BackHandler(open && drill != null) { drill = null; query = "" }
    val top = model.sidebar.firstOrNull { it.accountId == 0L && it.title.isEmpty() }?.items.orEmpty()
    val accounts = model.sidebar.filter { it.accountId != 0L }
    // Kai, 07.12.2026: fest oben nur „Alle Eingänge“, darunter die Ordner, die er per Stern zu Favoriten macht.
    val scope = rememberCoroutineScope()
    var favVersion by remember { mutableStateOf(0) }
    var favorites by remember { mutableStateOf<List<SidebarItem>>(emptyList()) }
    var places by remember { mutableStateOf<List<SidebarItem>>(emptyList()) }
    LaunchedEffect(open, model.sidebar, favVersion) {
        favorites = Core.call { it.sidebarFavorites() }.getOrDefault(favorites)
        places = Core.call { it.sidebarPlaces() }.getOrDefault(places)
    }
    val favKeys = favorites.map { it.key }.toSet()
    val toggleFavorite: (String) -> Unit = { key ->
        val on = key !in favKeys
        scope.launch {
            Core.call { it.setSidebarFavorite(key, on) }
                .onSuccess { favVersion++; model.toast(if (on) "Als Favorit oben in der Leiste" else "Aus den Favoriten genommen") }
                .onFailure { e -> model.toast(e.message ?: "Ging nicht") }
        }
    }
    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        // Tablet: Konto steht schon im Kopf; oben stattdessen „Neue Mail“.
        if (fixed) Row(
            Modifier.padding(start = 12.dp, end = 12.dp, top = 12.dp, bottom = 8.dp).fillMaxWidth().clip(RoundedCornerShape(12.dp))
                .background(p.accent).clickable { model.newMail() }.padding(horizontal = 14.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Outlined.Edit, null, tint = p.onAccent, modifier = Modifier.size(18.dp))
            T("Neue Mail", size = 15f, color = p.onAccent, weight = FontWeight.SemiBold, modifier = Modifier.padding(start = 10.dp))
        }
        // Oben dasselbe Logo wie im Kopf; der Kontoname gleitet beim Öffnen sanft daneben ein.
        // Kai 13.12.2026: Antippen des Zeichens oben klappt die Leiste wieder ein.
        if (!fixed) Row(Modifier.height(50.dp).fillMaxWidth().clickable(onClickLabel = "Leiste einklappen") { onPick("close") }.padding(start = 16.dp, end = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            ProviderMark(account)
            val shown = remember { androidx.compose.animation.core.MutableTransitionState(false) }
            shown.targetState = open
            val playful = LocalPlayful.current
            androidx.compose.animation.AnimatedVisibility(
                visibleState = shown,
                enter = if (playful) androidx.compose.animation.fadeIn(androidx.compose.animation.core.tween(Motion.MS, delayMillis = 140)) +
                    androidx.compose.animation.slideInHorizontally(androidx.compose.animation.core.tween(Motion.MS, delayMillis = 140, easing = androidx.compose.animation.core.FastOutSlowInEasing)) { -it / 3 }
                else androidx.compose.animation.EnterTransition.None,
                exit = androidx.compose.animation.fadeOut(androidx.compose.animation.core.tween(150)),
            ) {
                Column(Modifier.padding(start = 12.dp)) {
                    T((account?.label ?: "Alle Konten").uppercase(), size = 14f, weight = FontWeight.SemiBold, spacing = 2.2.sp, maxLines = 1)
                    val mail = account?.email ?: ""
                    if (mail.isNotEmpty()) T(mail, size = 11.5f, color = p.text3, maxLines = 1)
                }
            }
        }
        // Kai 13.12.2026: auch das Öffnen der Ordner eines Kontos gleitet weich herein, kein harter Schnitt.
        androidx.compose.animation.AnimatedContent(
            targetState = drill,
            transitionSpec = {
                val deeper = targetState != null
                (androidx.compose.animation.fadeIn(Motion.spec()) + androidx.compose.animation.slideInHorizontally(Motion.spec()) { if (deeper) it / 5 else -it / 5 }) togetherWith
                    (androidx.compose.animation.fadeOut(Motion.spec()) + androidx.compose.animation.slideOutHorizontally(Motion.spec()) { if (deeper) -it / 5 else it / 5 })
            },
            modifier = Modifier.weight(1f),
            label = "ordner",
        ) { d ->
        Column(Modifier.fillMaxSize()) {
        if (d != null) {
            val section = if (d == -1L) null else accounts.firstOrNull { it.accountId == d }
            val items = if (d == -1L) moreItems(model, places) else section?.items.orEmpty().filter { it.key != "calendar" }
            FolderPanel(
                favorites = favKeys,
                onStar = toggleFavorite,
                title = section?.title ?: "Mehr",
                items = items,
                query = query,
                onQuery = { query = it },
                selected = model.mailboxKey,
                onBack = { drill = null; query = "" },
                onPick = onPick,
                search = d != -1L,
            )
        } else {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 10.dp)) {
            top.firstOrNull { it.key == "all-inboxes" }?.let { item ->
                PlaceRow("Alle Eingänge", item.unread, accent = true, selected = model.mailboxKey == item.key) { onPick(item.key) }
            }
            // Favoriten: langes Tippen nimmt einen wieder heraus. Gesetzt wird der Stern bei den Ordnern („···“, „Mehr …“).
            for (item in favorites) {
                PlaceRow(placeTitle(item), item.unread, selected = model.mailboxKey == item.key,
                    onLongClick = { toggleFavorite(item.key) }) { onPick(item.key) }
            }
            // Kai 07.12.2026: der Postausgang steht immer hier bei den Ordnern, mit Anzahl, wenn etwas wartet.
            // Kai 30.12.2026: geplante Mails („Später senden“) haben einen eigenen Bereich „Geplant“.
            var waiting by remember { mutableStateOf(0) }
            var planned by remember { mutableStateOf(0) }
            LaunchedEffect(open, model.outboxVersion) {
                val all = Core.call { it.outbox() }.getOrDefault(emptyList())
                planned = all.count { isPlanned(it) }
                waiting = all.size - planned
            }
            PlaceRow("Postausgang", waiting.toUInt(), accent = true) { onPick("outbox") }
            if (planned > 0) PlaceRow("Geplant", planned.toUInt()) { onPick("planned") }
            // Kai 12.12.2026: „Konten“ lässt sich einklappen (gemerkt); eingeklappt bleibt nur die Überschrift mit der Summe.
            val closed = model.accountsClosed
            if (accounts.isNotEmpty()) {
                val turn by androidx.compose.animation.core.animateFloatAsState(if (closed) -90f else 0f, label = "konten")
                Row(
                    Modifier.padding(top = 14.dp).fillMaxWidth().height(36.dp).clip(RoundedCornerShape(8.dp))
                        .clickable { model.toggleAccountsClosed() }.padding(start = 12.dp, end = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Caps("Konten", color = Color(0xFF77777D))
                    T("⌄", size = 15f, color = Color(0xFF77777D), modifier = Modifier.padding(start = 6.dp, bottom = 4.dp).graphicsLayer { rotationZ = turn })
                    Spacer(Modifier.weight(1f))
                    if (closed) {
                        val sum = accounts.sumOf { s -> (s.items.firstOrNull { it.icon == SidebarIcon.INBOX } ?: s.items.firstOrNull())?.unread?.toInt() ?: 0 }
                        T(if (sum > 0) "${accounts.size} · $sum neu" else "${accounts.size}", size = 12.5f, color = Color(0xFF8A8A90))
                    }
                }
            }
            androidx.compose.animation.AnimatedVisibility(
                visible = !closed,
                enter = androidx.compose.animation.expandVertically() + androidx.compose.animation.fadeIn(),
                exit = androidx.compose.animation.shrinkVertically() + androidx.compose.animation.fadeOut(),
            ) { Column {
            for (section in accounts) {
                val inbox = section.items.firstOrNull { it.icon == SidebarIcon.INBOX } ?: section.items.firstOrNull()
                val inside = section.items.any { it.key == model.mailboxKey }
                val acc = model.accounts.firstOrNull { it.id == section.accountId }
                Row(
                    Modifier.fillMaxWidth().height(48.dp).clip(RoundedCornerShape(10.dp))
                        .background(if (inside) Color(0xFF1C1C1F) else Color.Transparent)
                        .combinedClickable(onLongClick = { drill = section.accountId }) { inbox?.let { onPick(it.key) } }
                        .padding(start = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    ProviderMark(acc, size = 20.dp)
                    T(section.title, size = 15f, weight = if (inside) FontWeight.Medium else FontWeight.Normal, color = Color.White, maxLines = 1,
                        modifier = Modifier.padding(start = 12.dp).weight(1f))
                    val n = inbox?.unread ?: 0u
                    if (n > 0u) T(n.toString(), size = 13f, color = Color(0xFF8A8A90))
                    Box(Modifier.size(44.dp).clip(CircleShape).clickable { drill = section.accountId }, contentAlignment = Alignment.Center) {
                        T("···", size = 16f, weight = FontWeight.SemiBold, color = Color(0xFF8A8A90))
                    }
                }
            }
            } }
            if (moreItems(model, places).isNotEmpty()) {
                PlaceRow("Mehr …", 0u, dim = true, chevron = true, modifier = Modifier.padding(top = 10.dp)) { drill = -1L }
            }
            // Kai 07.12.2026 (wie am Mac): die Termine der nächsten 7 Tage stehen hier statt oben in der Liste.
            // Kai 13.12.2026: Sind die Konten aufgeklappt, blendet der Kalender darunter weich aus (und wieder ein).
            androidx.compose.animation.AnimatedVisibility(
                visible = closed || accounts.isEmpty(),
                enter = androidx.compose.animation.expandVertically(androidx.compose.animation.core.tween(Motion.MS)) + androidx.compose.animation.fadeIn(androidx.compose.animation.core.tween(Motion.MS)),
                exit = androidx.compose.animation.shrinkVertically(androidx.compose.animation.core.tween(Motion.MS)) + androidx.compose.animation.fadeOut(androidx.compose.animation.core.tween(Motion.MS)),
            ) { SidebarWeek(model, open, onPick) }
            Spacer(Modifier.height(12.dp))
        }
        // Kai 11.12.2026: Aufräumen mit KI steht nicht mehr hier, sondern hinter dem Funken oben in der Leiste.
        Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 12.dp, end = 12.dp, top = 6.dp, bottom = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            // Kai 13.12.2026: „+ Konto hinzufügen“ etwas größer, rechts nur das Zahnrad statt des Wortes „Einstellungen“.
            T("+  Konto hinzufügen", size = 16f, color = Color(0xFFB0B0B6), weight = FontWeight.Medium,
                modifier = Modifier.weight(1f).clip(RoundedCornerShape(8.dp)).clickable { model.go(Screen.AddAccount) }.padding(horizontal = 10.dp, vertical = 12.dp))
            Box(
                Modifier.size(44.dp).clip(CircleShape).clickable { onPick("settings") }.semantics { contentDescription = "Einstellungen" },
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Outlined.Settings, null, tint = Color(0xFFB0B0B6), modifier = Modifier.size(24.dp)) }
        }
        }
        }
        }
    }
}

/**
 * Termine der nächsten 7 Tage untereinander; Tage ohne Termin fallen weg. Kai 12.12.2026: schöner, wie am Mac:
 * pro Tag eine ruhige Überschrift (Heute orange, mit Datum), jeder Termin als dunkle Karte mit Farbstreifen,
 * Uhrzeit klein oben, Titel darf umbrechen, Ort darunter. Tippen öffnet den Termin.
 */
@Composable
private fun SidebarWeek(model: AppModel, open: Boolean, onPick: (String) -> Unit) {
    var days by remember { mutableStateOf<List<de.klug.mail42.core.AgendaDay>>(emptyList()) }
    LaunchedEffect(model.calendarVersion, open) {
        days = Core.call { it.calendarAgenda(7u) }.getOrDefault(emptyList()).filter { it.events.isNotEmpty() }
    }
    Column(Modifier.padding(top = 20.dp)) {
        Box(Modifier.padding(horizontal = 12.dp).fillMaxWidth().height(1.dp).background(Color(0xFF1E1E22)))
        Row(
            Modifier.padding(top = 10.dp).fillMaxWidth().clip(RoundedCornerShape(8.dp)).clickable { onPick("calendar") }.padding(horizontal = 12.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Caps("Termine", color = Color(0xFF77777D), modifier = Modifier.weight(1f))
            T("Kalender ›", size = 12.5f, color = Color(0xFF8A8A90))
        }
        if (days.isEmpty()) T("Keine Termine in den nächsten 7 Tagen", size = 13f, color = Color(0xFF77777D), modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp))
        for (d in days) {
            val today = d.title == "Heute"
            val date = runCatching { java.time.LocalDate.parse(d.dateKey).format(java.time.format.DateTimeFormatter.ofPattern("d. MMMM", java.util.Locale.GERMAN)) }.getOrDefault("")
            Row(Modifier.padding(start = 12.dp, end = 12.dp, top = 12.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                if (today) Box(Modifier.padding(end = 7.dp).size(6.dp).clip(CircleShape).background(Color(0xFFFF9A3C)))
                T(d.title, size = 13f, weight = FontWeight.SemiBold, color = if (today) Color(0xFFFF9A3C) else Color(0xFFC8C8CE))
                if (date.isNotEmpty() && !d.title.contains('.')) T("  $date", size = 12.5f, color = Color(0xFF66666C))
            }
            for (ev in d.events) {
                Row(
                    Modifier.padding(start = 8.dp, end = 4.dp, bottom = 6.dp).fillMaxWidth().height(androidx.compose.foundation.layout.IntrinsicSize.Min)
                        .clip(RoundedCornerShape(10.dp)).background(Color(0xFF141417))
                        .clickable { onPick("calendar"); model.openEvent(ev) },
                ) {
                    Box(Modifier.width(3.dp).fillMaxHeight().background(hex(ev.color)))
                    Column(Modifier.weight(1f).padding(start = 10.dp, end = 10.dp, top = 8.dp, bottom = 9.dp)) {
                        T(if (ev.allDay) "Ganztägig" else ev.timeLabel, size = 11.5f, exact = true, color = Color(0xFF8A8A90), maxLines = 1)
                        T(ev.title.ifEmpty { "(Ohne Titel)" }, size = 14f, weight = FontWeight.Medium, color = Color(0xFFE6E6EA), maxLines = 3,
                            modifier = Modifier.padding(top = 2.dp))
                        if (ev.location.isNotBlank()) T(ev.location, size = 12f, color = Color(0xFF77777D), maxLines = 1, modifier = Modifier.padding(top = 2.dp))
                    }
                }
            }
        }
    }
}

private fun placeTitle(item: SidebarItem): String = when (item.key) {
    "all-inboxes" -> "Alle Eingänge"
    "smart:waiting" -> "Wartet auf Antwort"
    else -> item.title
}

/**
 * „Mehr …“: Orte über alle Konten (Gesendet, Entwürfe, Markiert, Wartet auf Antwort) und das Seltene aus den
 * allgemeinen Abschnitten (Kategorien, Anhänge, Kontakte …). Jeder lässt sich per Stern zum Favoriten machen.
 */
private fun moreItems(model: AppModel, places: List<SidebarItem>): List<SidebarItem> {
    val skip = setOf("home", "calendar", "outbox", "all-inboxes")
    val rest = model.sidebar.filter { it.accountId == 0L }.flatMap { it.items }
        .filter { it.key !in skip && places.none { p -> p.key == it.key } }
    return places.map { it.copy(title = placeTitle(it)) } + rest
}

/** Ruhige Zeile der Leiste: Text, rechts leise die Zahl. */
@Composable
private fun PlaceRow(
    title: String,
    count: UInt,
    accent: Boolean = false,
    selected: Boolean = false,
    dim: Boolean = false,
    chevron: Boolean = false,
    indent: Int = 0,
    dot: String = "",
    modifier: Modifier = Modifier,
    star: Boolean? = null,
    onStar: () -> Unit = {},
    onLongClick: (() -> Unit)? = null,
    onClick: () -> Unit,
) {
    Row(
        modifier.fillMaxWidth().height(46.dp).clip(RoundedCornerShape(10.dp))
            .background(if (selected) Color(0xFF1C1C1F) else Color.Transparent)
            .combinedClickable(onLongClick = onLongClick, onClick = onClick)
            .padding(start = (12 + indent).dp, end = if (star != null) 0.dp else 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (dot.isNotEmpty()) Box(Modifier.padding(end = 12.dp).size(8.dp).clip(CircleShape).background(hex(dot)))
        T(title, size = 15f, weight = if (selected) FontWeight.Medium else FontWeight.Normal, maxLines = 1,
            color = if (dim) Color(0xFF8A8A90) else if (selected) Color.White else Color(0xFFD8D8DC), modifier = Modifier.weight(1f))
        if (count > 0u) T(count.toString(), size = 13f, color = if (accent) Color(0xFFFF9A3C) else Color(0xFF8A8A90))
        if (chevron) T("›", size = 17f, color = Color(0xFF8A8A90), modifier = Modifier.padding(start = 6.dp))
        // Stern: Favorit oben in der Leiste. Gesetzt leise orange, sonst nur ein feiner Umriss.
        if (star != null) {
            Box(Modifier.size(44.dp).clip(CircleShape).clickable(onClick = onStar), contentAlignment = Alignment.Center) {
                Icon(
                    if (star) Icons.Filled.Star else Icons.Outlined.StarOutline,
                    if (star) "Favorit entfernen" else "Als Favorit",
                    tint = if (star) Color(0xFFFF9A3C) else Color(0xFF55555B),
                    modifier = Modifier.size(18.dp),
                )
            }
        }
    }
}

/** Ordner eines Kontos (oder „Mehr“): oben Zurück und Suche, erst die festen Ordner, dann die eigenen. */
@Composable
private fun FolderPanel(
    favorites: Set<String>,
    onStar: (String) -> Unit,
    title: String,
    items: List<SidebarItem>,
    query: String,
    onQuery: (String) -> Unit,
    selected: String,
    onBack: () -> Unit,
    onPick: (String) -> Unit,
    search: Boolean,
) {
    Column(Modifier.fillMaxSize().padding(horizontal = 10.dp)) {
        Row(
            Modifier.fillMaxWidth().height(46.dp).clip(RoundedCornerShape(10.dp)).clickable(onClick = onBack).padding(start = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = Color(0xFFD8D8DC), modifier = Modifier.size(20.dp))
            T(title, size = 15.5f, weight = FontWeight.SemiBold, color = Color.White, maxLines = 1, modifier = Modifier.padding(start = 12.dp))
        }
        if (search) {
            Box(
                Modifier.padding(top = 4.dp, bottom = 8.dp).fillMaxWidth().height(40.dp).clip(RoundedCornerShape(10.dp))
                    .background(Color(0xFF1E1E22)).padding(horizontal = 12.dp),
                contentAlignment = Alignment.CenterStart,
            ) {
                if (query.isEmpty()) T("Ordner suchen", size = 14f, color = Color(0xFF8A8A90))
                androidx.compose.foundation.text.BasicTextField(
                    query, onQuery, singleLine = true,
                    textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontSize = 14.sp),
                    cursorBrush = androidx.compose.ui.graphics.SolidColor(Color(0xFFFF9A3C)),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
        val q = query.trim().lowercase()
        val shown = items.filter { q.isEmpty() || it.title.lowercase().contains(q) }
        val fixed = shown.filter { it.icon != SidebarIcon.FOLDER && it.icon != SidebarIcon.CATEGORY }
        val own = shown.filter { it.icon == SidebarIcon.FOLDER || it.icon == SidebarIcon.CATEGORY }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).navigationBarsPadding()) {
            for (item in fixed) PlaceRow(item.title, item.unread, selected = item.key == selected,
                star = item.key in favorites, onStar = { onStar(item.key) }) { onPick(item.key) }
            if (fixed.isNotEmpty() && own.isNotEmpty()) Box(Modifier.padding(horizontal = 8.dp, vertical = 6.dp).fillMaxWidth().height(1.dp).background(Color(0xFF2C2C31)))
            for (item in own) {
                PlaceRow(item.title, item.unread, selected = item.key == selected, dot = if (item.icon == SidebarIcon.CATEGORY) item.color else "",
                    indent = if (q.isEmpty()) 14 * minOf(item.depth.toInt(), 4) else 0,
                    star = item.key in favorites, onStar = { onStar(item.key) }) { onPick(item.key) }
            }
            if (shown.isEmpty()) T("Nichts gefunden", size = 14f, color = Color(0xFF77777D), modifier = Modifier.padding(12.dp))
            Spacer(Modifier.height(12.dp))
        }
    }
}

/** Zielordner wählen. */
@Composable
fun MoveDialog(ids: List<Long>, onDismiss: () -> Unit, onPick: (String) -> Unit) {
    val p = P
    var targets by remember { mutableStateOf<List<SidebarItem>>(emptyList()) }
    LaunchedEffect(ids) {
        Core.call { it.moveTargets(ids.first()) }.onSuccess { targets = it }
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = p.card,
        title = { T("Verschieben nach", size = 19f, weight = FontWeight.SemiBold) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                for (t in targets) {
                    Row(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp)).clickable { onPick(t.key) }
                            .padding(start = (8 + 14 * t.depth.toInt()).dp, top = 12.dp, bottom = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(sidebarIcon(t.icon), null, tint = p.text2, modifier = Modifier.size(20.dp))
                        T(t.title, size = 15f, modifier = Modifier.padding(start = 12.dp))
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = onDismiss) { T("Abbrechen", size = 14f, color = p.text) } },
    )
}


/** Hauptfarbe eines Anbieterzeichens, für das Leuchten der gewählten Kontokarte. */
private fun brandColor(account: Account): Color = when (BrandMarks.map[account.id]) {
    "google" -> Color(0xFF4285F4)
    "microsoft" -> Color(0xFF00A4EF)
    "strato" -> Color(0xFFFF8800)
    "klug" -> Color(0xFFE30613)
    else -> hex(account.color)
}

/**
 * „Konto wählen“: fährt schwarz von oben herunter, Konten als Karten (gewähltes leuchtet in seiner Farbe),
 * Die Ordner bleiben links in der Seitenleiste (Kai). Die Liste dahinter wird abgedunkelt.
 */
@Composable
private fun AccountSheet(model: AppModel, open: Boolean, onClose: () -> Unit) {
    val playful = LocalPlayful.current
    androidx.compose.animation.AnimatedVisibility(
        open,
        enter = androidx.compose.animation.fadeIn(androidx.compose.animation.core.tween(if (playful) 220 else 0)),
        exit = androidx.compose.animation.fadeOut(androidx.compose.animation.core.tween(if (playful) 180 else 0)),
    ) {
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f))
            .clickable(interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null, onClick = onClose))
    }
    BackHandler(open) { onClose() }
    androidx.compose.animation.AnimatedVisibility(
        open,
        enter = if (playful) androidx.compose.animation.slideInVertically(androidx.compose.animation.core.tween(Motion.MS, easing = androidx.compose.animation.core.FastOutSlowInEasing)) { -it }
        else androidx.compose.animation.EnterTransition.None,
        exit = if (playful) androidx.compose.animation.slideOutVertically(androidx.compose.animation.core.tween(Motion.MS)) { -it }
        else androidx.compose.animation.ExitTransition.None,
    ) {
        val current = currentAccount(model)
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(bottomStart = 26.dp, bottomEnd = 26.dp)).background(Color.Black)
                .clickable(interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null) {}
                .statusBarsPadding().padding(bottom = 18.dp),
        ) {
            Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 6.dp, top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                T("KONTO WÄHLEN", size = 13f, color = Color.White.copy(alpha = 0.7f), weight = FontWeight.SemiBold, spacing = 2.5.sp, modifier = Modifier.weight(1f))
                IconButton(onClick = onClose) { Icon(Icons.Outlined.Close, "Schließen", tint = Color.White.copy(alpha = 0.8f)) }
            }
            Row(
                Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // Erste Karte: alle Konten zusammen, das Sammelpostfach (nur bei mehr als einem Konto nötig).
                if (model.accounts.size > 1) {
                    val allSelected = model.mailboxKey == "all-inboxes"
                    val glow = Color(0xFFFF9A3C)
                    val shape = RoundedCornerShape(18.dp)
                    val total = model.accounts.sumOf { it.unread.toInt() }
                    Column(
                        Modifier.width(196.dp)
                            .then(if (allSelected) Modifier.drawBehind {
                                drawRoundRect(
                                    androidx.compose.ui.graphics.Brush.radialGradient(listOf(glow.copy(alpha = 0.35f), Color.Transparent), center = Offset(size.width * 0.2f, size.height * 0.2f), radius = size.width),
                                    topLeft = Offset(-12f, -12f), size = Size(size.width + 24f, size.height + 24f), cornerRadius = CornerRadius(60f),
                                )
                            } else Modifier)
                            .clip(shape).background(Color(0xFF0E0E10))
                            .border(if (allSelected) 1.5.dp else 1.dp, if (allSelected) glow.copy(alpha = 0.75f) else Color.White.copy(alpha = 0.14f), shape)
                            .clickable { model.openMailbox("all-inboxes"); onClose() }
                            .padding(16.dp),
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Mail42Mark(30.dp)
                            Spacer(Modifier.weight(1f))
                            if (total > 0) T(total.toString(), size = 13.5f, color = glow, weight = FontWeight.SemiBold)
                        }
                        T("Alle Konten", size = 15.5f, color = Color.White, weight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.padding(top = 18.dp))
                        T("Sammelpostfach · ${model.accounts.size} Konten", size = 12.5f, color = Color.White.copy(alpha = 0.6f), maxLines = 1, modifier = Modifier.padding(top = 2.dp))
                    }
                }
                for (a in model.accounts) {
                    val selected = a.id == current?.id && model.mailboxKey != "all-inboxes"
                    val glow = brandColor(a)
                    val shape = RoundedCornerShape(18.dp)
                    Column(
                        Modifier.width(196.dp)
                            .then(if (selected) Modifier.drawBehind {
                                drawRoundRect(
                                    androidx.compose.ui.graphics.Brush.radialGradient(listOf(glow.copy(alpha = 0.35f), Color.Transparent), center = Offset(size.width * 0.2f, size.height * 0.2f), radius = size.width),
                                    topLeft = Offset(-12f, -12f), size = Size(size.width + 24f, size.height + 24f), cornerRadius = CornerRadius(60f),
                                )
                            } else Modifier)
                            .clip(shape).background(Color(0xFF0E0E10))
                            .border(if (selected) 1.5.dp else 1.dp, if (selected) glow.copy(alpha = 0.75f) else Color.White.copy(alpha = 0.14f), shape)
                            .clickable {
                                val inbox = model.sidebar.firstOrNull { it.accountId == a.id }?.items?.firstOrNull { it.icon == SidebarIcon.INBOX }?.key
                                model.openMailbox(inbox ?: "account:${a.id}")
                                onClose()
                            }
                            .padding(16.dp),
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            ProviderMark(a, 30.dp)
                            Spacer(Modifier.weight(1f))
                            if (a.unread > 0u) T(a.unread.toString(), size = 13.5f, color = glow, weight = FontWeight.SemiBold)
                        }
                        val provider = providerName(a.email).lowercase().replaceFirstChar { it.uppercase() }
                        val title = if (provider.isEmpty() || provider.equals(a.label, true)) a.label else "${a.label} · $provider"
                        T(title, size = 15.5f, color = Color.White, weight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.padding(top = 18.dp))
                        T(a.email, size = 12.5f, color = Color.White.copy(alpha = 0.6f), maxLines = 1, modifier = Modifier.padding(top = 2.dp))
                    }
                }
                val dashed = RoundedCornerShape(18.dp)
                Column(
                    Modifier.width(184.dp).clip(dashed).border(1.dp, Color.White.copy(alpha = 0.18f), dashed)
                        .clickable { onClose(); model.go(Screen.AddAccount) }.padding(16.dp),
                ) {
                    Icon(Icons.Outlined.Add, null, tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.size(30.dp))
                    T("Konto hinzufügen", size = 15.5f, color = Color.White.copy(alpha = 0.85f), weight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.padding(top = 18.dp))
                    T("Google oder andere", size = 12.5f, color = Color.White.copy(alpha = 0.5f), maxLines = 1, modifier = Modifier.padding(top = 2.dp))
                }
            }
        }
    }
}


/**
 * Tablet (Kai, 12.12.2026, Vorbild Mac): oben EIN schwarzer Kopf über die ganze Breite (Knopf für die
 * Seitenleiste, Konto, Funke, Kalender, Haus). Darunter die einklappbare Seitenleiste mit „Neue Mail“,
 * die Liste und das Lesefenster; die Trennung zwischen Liste und Mail lässt sich mit dem Finger verschieben.
 * Auf dem Handy wird das nie benutzt.
 */
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun WideMail(model: AppModel, readerId: Long?) {
    val p = P
    var accountSheet by remember { mutableStateOf(false) }
    val density = androidx.compose.ui.platform.LocalDensity.current
    Box(Modifier.fillMaxSize().background(Color.Black)) {
    Column(Modifier.fillMaxSize()) {
        ListBar(model, onMenu = { accountSheet = true }, onFolders = { model.toggleSide() }, wide = true)
        androidx.compose.foundation.layout.BoxWithConstraints(
            Modifier.weight(1f).fillMaxWidth().consumeWindowInsets(androidx.compose.foundation.layout.WindowInsets.statusBars),
        ) {
            val total = maxWidth
            Row(Modifier.fillMaxSize()) {
                androidx.compose.animation.AnimatedVisibility(
                    visible = model.sideOpen,
                    enter = androidx.compose.animation.expandHorizontally(androidx.compose.animation.core.tween(Motion.MS)) + androidx.compose.animation.fadeIn(androidx.compose.animation.core.tween(Motion.MS)),
                    exit = androidx.compose.animation.shrinkHorizontally(androidx.compose.animation.core.tween(Motion.MS)) + androidx.compose.animation.fadeOut(androidx.compose.animation.core.tween(Motion.MS)),
                ) {
                    val fs = model.settings?.fontScale ?: FontScale.MEDIUM
                    val oled = remember(fs) { Palette.from(Core.e.theme(true), fs).let { it.copy(page = Color.Black, background = Color.Black, list = Color.Black) } }
                    androidx.compose.runtime.CompositionLocalProvider(LocalPalette provides oled) {
                        Box(Modifier.width(270.dp).fillMaxHeight().background(Color.Black).navigationBarsPadding()) {
                            Sidebar(model, open = true, fixed = true) { key ->
                                when (key) {
                                    "home" -> model.goHome()
                                    "settings" -> model.go(Screen.Settings)
                                    "calendar" -> model.go(Screen.Calendar)
                                    else -> {
                                        // Anderer Ordner: das offene Lesefenster schließt, die Liste wechselt.
                                        if (model.screen is Screen.Reader) model.back()
                                        model.openMailbox(key)
                                    }
                                }
                            }
                        }
                    }
                }
                if (model.readerBelow) {
                    // Lesebereich unten wie Outlook (Kai 15.12.2026, = Mac): oben die Spaltenliste, unten die Mail,
                    // der Trennstrich dazwischen lässt sich hoch und runter ziehen.
                    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.weight(1f).fillMaxHeight()) {
                        val totalH = maxHeight
                        val maxH = (totalH - 220.dp).coerceAtLeast(180.dp)
                        val listH = (if (model.listHeight > 0f) model.listHeight.dp else totalH * 0.42f).coerceIn(160.dp, maxH)
                        Column(Modifier.fillMaxSize()) {
                            Box(
                                Modifier.fillMaxWidth().height(listH)
                                    .clip(RoundedCornerShape(topStart = p.tileRadius, topEnd = p.tileRadius)).background(p.list),
                            ) { MailListScreen(model, fixedSidebar = true) }
                            Box(
                                Modifier.fillMaxWidth().height(14.dp).background(Color.Black)
                                    .draggable(
                                        androidx.compose.foundation.gestures.rememberDraggableState { delta ->
                                            val now = if (model.listHeight > 0f) model.listHeight else listH.value
                                            model.listHeight = (now + with(density) { delta.toDp().value }).coerceIn(160f, maxH.value)
                                        },
                                        androidx.compose.foundation.gestures.Orientation.Vertical,
                                        onDragStopped = { model.saveListHeight() },
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                Box(Modifier.width(40.dp).height(4.dp).clip(RoundedCornerShape(2.dp)).background(Color.White.copy(alpha = 0.25f)))
                            }
                            ReaderPane(model, readerId, Modifier.weight(1f).fillMaxWidth())
                        }
                    }
                } else {
                    // Liste so breit, wie zuletzt gezogen; die Mail bekommt mindestens 340 dp.
                    val side = if (model.sideOpen) 270.dp else 0.dp
                    val maxList = (total - side - 340.dp).coerceAtLeast(300.dp)
                    val listWidth = model.listWidth.dp.coerceIn(300.dp, maxList)
                    Box(
                        Modifier.width(listWidth).fillMaxHeight()
                            .clip(RoundedCornerShape(topStart = p.tileRadius, topEnd = p.tileRadius)).background(p.list),
                    ) {
                        MailListScreen(model, fixedSidebar = true)
                    }
                    // Griff zum Verschieben der Trennung.
                    Box(
                        Modifier.width(12.dp).fillMaxHeight().background(Color.Black)
                            .draggable(
                                androidx.compose.foundation.gestures.rememberDraggableState { delta ->
                                    model.listWidth = (model.listWidth + with(density) { delta.toDp().value }).coerceIn(300f, maxList.value)
                                },
                                androidx.compose.foundation.gestures.Orientation.Horizontal,
                                onDragStopped = { model.saveListWidth() },
                            ),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(Modifier.width(4.dp).height(40.dp).clip(RoundedCornerShape(2.dp)).background(Color.White.copy(alpha = 0.25f)))
                    }
                    ReaderPane(model, readerId, Modifier.weight(1f).fillMaxHeight())
                }
            }
        }
    }
    AccountSheet(model, accountSheet, onClose = { accountSheet = false })
    }
}

/** Die Mail rechts oder unten auf dem Tablet; ohne Auswahl ein ruhiger Platzhalter. */
@Composable
private fun ReaderPane(model: AppModel, readerId: Long?, modifier: Modifier) {
    val p = P
    Box(modifier.clip(RoundedCornerShape(topStart = p.tileRadius, topEnd = p.tileRadius)).background(p.background)) {
        if (readerId != null) {
            androidx.compose.runtime.key(readerId) { ReaderScreen(model, readerId) }
        } else {
            Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Mail42Mark(44.dp)
                T("Keine Mail ausgewählt", size = 15f, color = p.text3, modifier = Modifier.padding(top = 12.dp))
            }
        }
    }
}

// ------------------------- Spaltenliste (Tablet, Lesebereich unten; Kai 15.12.2026, = Mac) -------------------------

/** Abstand zwischen zwei Spalten. Zugleich die unsichtbare Greiffläche zum Ändern der Breite (Finger). */
private val COLUMN_GAP = 22.dp

private val LONG_DATE = java.text.SimpleDateFormat("EE, dd.MM.yy, HH:mm", java.util.Locale.GERMANY)

/** Spalten in Anzeige-Reihenfolge; „Vorschau“ ist keine eigene Spalte, sondern hängt am Betreff. */
private fun shownColumns(model: AppModel) = model.listColumns.filter { it != "vorschau" }

/** Die Kopfzeile: Tippen sortiert, langes Drücken wählt Spalten, Ziehen (nach kleiner Bewegung) verschiebt, Rand ändert die Breite. */
@Composable
private fun ColumnHeader(model: AppModel) {
    val p = P
    val cols = shownColumns(model)
    val bounds = remember { mutableMapOf<String, androidx.compose.ui.geometry.Rect>() }
    var menu by remember { mutableStateOf(false) }
    var dragging by remember { mutableStateOf<String?>(null) }
    var dragX by remember { mutableStateOf(0f) }
    val density = androidx.compose.ui.platform.LocalDensity.current
    Column(Modifier.fillMaxWidth().background(p.list)) {
        Row(
            Modifier.fillMaxWidth().height(34.dp).padding(start = 20.dp, end = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Spacer(Modifier.width(14.dp))
            cols.forEachIndexed { i, id ->
                val flex = id == "betreff"
                val on = when (id) {
                    "datum" -> model.sort == "newest" || model.sort == "oldest"
                    "von" -> model.sort == "sender"
                    "betreff" -> model.sort == "subject"
                    else -> false
                }
                val target = dragging?.let { d -> d != id && bounds[id]?.let { dragX >= it.left && dragX <= it.right } == true } == true
                Row(
                    (if (flex) Modifier.weight(1f) else Modifier.width(model.columnWidth(id).dp))
                        .fillMaxHeight()
                        .onGloballyPositioned { bounds[id] = it.boundsInRoot() }
                        .clip(RoundedCornerShape(6.dp))
                        .background(if (target) PinBlue.copy(alpha = 0.18f) else if (dragging == id) p.text.copy(alpha = 0.06f) else Color.Transparent)
                        .pointerInput(id) {
                            detectDragGestures(
                                onDragStart = { off -> dragging = id; dragX = (bounds[id]?.left ?: 0f) + off.x },
                                onDrag = { change, amount -> change.consume(); dragX += amount.x },
                                onDragEnd = {
                                    val over = bounds.entries.firstOrNull { (k, r) -> k != id && dragX >= r.left && dragX <= r.right }?.key
                                    if (over != null) {
                                        val from = cols.indexOf(id); val to = cols.indexOf(over)
                                        // Nach rechts gezogen: hinter die Zielspalte, nach links: davor.
                                        model.moveColumn(id, if (to > from) cols.getOrNull(to + 1) else over)
                                    }
                                    dragging = null
                                },
                                onDragCancel = { dragging = null },
                            )
                        }
                        .combinedClickable(onClick = { model.sortByColumn(id) }, onLongClick = { menu = true }),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    when (id) {
                        "wichtig" -> T("!", size = 12.5f, weight = FontWeight.Bold, color = Color(0xFFD93025))
                        "anhang" -> Icon(Icons.Outlined.AttachFile, "Anhang", tint = p.text3, modifier = Modifier.size(14.dp))
                        "zeichen" -> Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterEnd) {
                            Icon(Icons.Outlined.Flag, "Zeichen", tint = p.text3, modifier = Modifier.size(14.dp))
                        }
                        else -> {
                            val title = if (id == "datum") "Empfangsdatum" else COLUMN_CHOICES.firstOrNull { it.first == id }?.second ?: id
                            T(title, size = 12.5f, weight = if (on) FontWeight.SemiBold else FontWeight.Normal, color = if (on) p.text else p.text3, maxLines = 1)
                            if (on) Icon(
                                if (model.sort == "oldest") Icons.Outlined.KeyboardArrowUp else Icons.Outlined.KeyboardArrowDown, null,
                                tint = p.text3, modifier = Modifier.padding(start = 2.dp).size(16.dp),
                            )
                        }
                    }
                }
                if (i < cols.lastIndex) {
                    // Rand zwischen zwei Köpfen: ziehen ändert die Breite der linken Spalte, bei „Betreff“ die der rechten.
                    val right = cols[i + 1]
                    val grab = if (id == "betreff") right else id
                    val sign = if (id == "betreff") -1f else 1f
                    var active by remember(grab) { mutableStateOf(false) }
                    val canResize = grab in RESIZABLE_COLUMNS
                    Box(
                        Modifier.width(COLUMN_GAP).fillMaxHeight()
                            .then(
                                if (canResize) Modifier.draggable(
                                    androidx.compose.foundation.gestures.rememberDraggableState { delta ->
                                        model.setColumnWidth(grab, model.columnWidth(grab) + sign * with(density) { delta.toDp().value }, save = false)
                                    },
                                    androidx.compose.foundation.gestures.Orientation.Horizontal,
                                    onDragStarted = { active = true },
                                    onDragStopped = { active = false; model.setColumnWidth(grab, model.columnWidth(grab), save = true) },
                                ) else Modifier,
                            ),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(Modifier.width(if (active) 2.dp else 1.dp).height(16.dp).background(if (active) PinBlue else p.text3.copy(alpha = 0.45f)))
                    }
                }
            }
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(p.separator))
        Menu42(expanded = menu, onDismissRequest = { menu = false }) {
            T("Spalten zeigen", size = 12.5f, color = Color(0xFF9A9AA0), modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
            for ((id, title) in COLUMN_CHOICES) {
                val shown = id in model.listColumns
                androidx.compose.material3.DropdownMenuItem(
                    text = { T(title, size = 15f, color = Color(0xFFE8E8EA)) },
                    leadingIcon = {
                        Icon(if (shown) Icons.Outlined.CheckBox else Icons.Outlined.CheckBoxOutlineBlank, null,
                            tint = if (shown) PinBlue else Color(0xFF8A8A90), modifier = Modifier.size(20.dp))
                    },
                    onClick = { model.toggleColumn(id) },
                )
            }
            androidx.compose.material3.DropdownMenuItem(
                text = { T("Standard wiederherstellen", size = 15f, color = Color(0xFFE8E8EA)) },
                onClick = { menu = false; model.resetColumns() },
            )
        }
    }
}

/** Eine Mail in einer Zeile, Spalten wie in der Kopfzeile. Tippen öffnet unten, langes Drücken markiert. */
@Composable
private fun ColumnRowView(model: AppModel, row: MessageRow) {
    val p = P
    val selected = row.id in model.selection
    val open = (model.screen as? Screen.Reader)?.id == row.id
    val cols = shownColumns(model)
    Row(
        Modifier.fillMaxWidth()
            // Lage nur merken, wo der Saug-Effekt sie braucht (markierte Zeilen); sonst kostet es bei jedem Bild beim Rollen.
            .then(if (model.selecting && row.id in model.selection) Modifier.onGloballyPositioned { model.rowBounds[row.id] = it.boundsInRoot() } else Modifier)
            .dissolve(row.id in model.dusting, p.text2)
            .background(if (selected || open) p.selection else p.list)
            .combinedClickable(
                onClick = { if (model.selecting) model.toggleSelect(row.id) else model.go(Screen.Reader(row.id)) },
                onLongClick = { model.toggleSelect(row.id) },
            )
            .heightIn(min = 40.dp)
            .padding(start = 20.dp, end = 16.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.width(14.dp), contentAlignment = Alignment.CenterStart) {
            if (model.selecting) SelectDot(selected, Modifier.size(10.dp))
            else if (row.unread) Box(Modifier.size(7.dp).clip(CircleShape).background(p.unread))
        }
        cols.forEachIndexed { i, id ->
            val w = Modifier.width(model.columnWidth(id).dp)
            when (id) {
                "wichtig" -> Box(w) { if (row.important) T("!", size = 13f, weight = FontWeight.Bold, color = Color(0xFFD93025)) }
                "anhang" -> Box(w) {
                    if (row.filed) Icon(Icons.Outlined.CloudDone, "Anhang abgelegt", tint = FiledBlue, modifier = Modifier.size(14.dp))
                    else if (row.hasAttachments) Icon(Icons.Outlined.AttachFile, "Anhang", tint = p.text2, modifier = Modifier.size(14.dp))
                }
                "von" -> T(row.sender, size = 14.5f, weight = if (row.unread) FontWeight.SemiBold else FontWeight.Medium, maxLines = 1, modifier = w)
                "betreff" -> {
                    val pv = (if (model.aiList) model.aiLines[row.id] else null) ?: row.preview
                    val line = buildAnnotatedString {
                        withStyle(SpanStyle(color = p.text, fontWeight = if (row.unread) FontWeight.SemiBold else FontWeight.Normal)) { append(row.subject) }
                        if ("vorschau" in model.listColumns && pv.isNotEmpty()) withStyle(SpanStyle(color = p.text3)) { append("  ·  $pv") }
                    }
                    Text(line, maxLines = 1, overflow = TextOverflow.Ellipsis, fontFamily = Fonts.ui, fontSize = (14.5f * p.scale).sp, modifier = Modifier.weight(1f))
                }
                "datum" -> T(LONG_DATE.format(java.util.Date(row.timestamp * 1000)), size = 13f,
                    weight = if (row.unread) FontWeight.SemiBold else FontWeight.Normal, color = if (row.unread) p.text else p.text2, maxLines = 1, modifier = w)
                "kategorien" -> Row(w.clipToBounds(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    WorkBadge(row)
                    for (c in row.categories) {
                        val color = hex(c.color)
                        Box(Modifier.clip(RoundedCornerShape(6.dp)).background(color.copy(alpha = 0.16f)).padding(horizontal = 6.dp, vertical = 1.dp)) {
                            T(c.name, size = 11f, color = color, weight = FontWeight.Medium, maxLines = 1)
                        }
                    }
                }
                "zeichen" -> Row(w, horizontalArrangement = Arrangement.spacedBy(5.dp, Alignment.End), verticalAlignment = Alignment.CenterVertically) {
                    if (row.answered) Icon(Icons.AutoMirrored.Outlined.Reply, "Beantwortet", tint = p.text3, modifier = Modifier.size(14.dp))
                    if (row.pinned) Icon(Icons.Filled.PushPin, "Angeheftet", tint = PinBlue, modifier = Modifier.size(14.dp).graphicsLayer { rotationZ = 35f })
                    if (row.flagged) Icon(Icons.Outlined.Flag, "Markiert", tint = p.flag, modifier = Modifier.size(14.dp))
                }
            }
            if (i < cols.lastIndex) Spacer(Modifier.width(COLUMN_GAP))
        }
    }
}

/** Dicke der Trennlinie zwischen Mails nach Einstellung „Trennstriche“ (fein / mittel / kräftig). */
internal fun rowLineHeight(model: AppModel) = when (model.rowLines) { 2 -> 1.5.dp; else -> 1.dp }

/** Farbe der Trennlinie: fein = Standard, mittel = Schrift 3 mit 32 %, kräftig = 55 %. */
internal fun rowLineColor(model: AppModel, p: Palette) = when (model.rowLines) {
    1 -> p.text3.copy(alpha = 0.32f)
    2 -> p.text3.copy(alpha = 0.55f)
    else -> p.separator
}
