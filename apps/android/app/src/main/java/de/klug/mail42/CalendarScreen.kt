package de.klug.mail42

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.PersonAdd
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.filled.Check
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.zIndex
import de.klug.mail42.core.Attendee
import de.klug.mail42.core.CalendarWeek
import de.klug.mail42.core.Reminder
import de.klug.mail42.core.ReminderChoice
import de.klug.mail42.core.SendOutcome
import de.klug.mail42.core.TimedEvent
import de.klug.mail42.core.WeekDay
import kotlinx.coroutines.delay
import kotlin.math.roundToInt
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ChevronLeft
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Place
import androidx.compose.material.icons.outlined.Repeat
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.AgendaDay
import de.klug.mail42.core.CalendarEvent
import de.klug.mail42.core.CalendarInfo
import de.klug.mail42.core.CalendarMonth
import de.klug.mail42.core.EventDraft
import de.klug.mail42.core.RepeatRule
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * Kalender fürs Handy: oben schwarz mit Monat und Blättern, darunter Monat, Woche oder Tag.
 * Was wo steht, rechnet der Kern aus (wie bei Windows und Mac).
 */
@Composable
fun CalendarScreen(model: AppModel) {
    val p = P
    val mode = model.calendarMode
    var target by remember { mutableStateOf(0 to 0u) } // 0/0 = heutiger Monat
    var weekStart by remember { mutableLongStateOf(0L) } // 0 = heute
    var month by remember { mutableStateOf<CalendarMonth?>(null) }
    var week by remember { mutableStateOf<CalendarWeek?>(null) }
    var agenda by remember { mutableStateOf<List<AgendaDay>>(emptyList()) }
    var selected by remember { mutableStateOf("") }
    var searching by remember { mutableStateOf(false) }
    var query by remember { mutableStateOf("") }
    // Zurück beendet zuerst die Terminsuche.
    androidx.activity.compose.BackHandler(searching) { searching = false; query = "" }
    var found by remember { mutableStateOf<List<CalendarEvent>>(emptyList()) }

    LaunchedEffect(target, model.calendarVersion) {
        val (y, m) = target
        Core.call { e ->
            Pair(if (y == 0) e.calendarToday() else e.calendarMonth(y, m), e.calendarAgenda(14u))
        }.onSuccess { (data, days) ->
            month = data
            agenda = days
            if (selected.isEmpty() || data.days.none { it.dateKey == selected && it.inMonth }) {
                selected = (data.days.firstOrNull { it.today } ?: data.days.first { it.inMonth }).dateKey
            }
        }.onFailure { model.toast(it.message ?: "Der Kalender ließ sich nicht laden") }
    }
    LaunchedEffect(mode, weekStart, model.calendarVersion) {
        if (mode == CalendarMode.MONTH) return@LaunchedEffect
        Core.call { it.calendarWeek(weekStart, if (mode == CalendarMode.WEEK) 7u else 1u) }
            .onSuccess { week = it }
            .onFailure { model.toast(it.message ?: "Der Kalender ließ sich nicht laden") }
    }
    LaunchedEffect(query, model.calendarVersion) {
        if (query.trim().length < 2) { found = emptyList(); return@LaunchedEffect }
        delay(150)
        found = Core.call { it.searchEvents(query.trim(), 50u) }.getOrDefault(emptyList())
    }

    val m = month
    val w = week?.takeIf { mode != CalendarMode.MONTH }
    val day = m?.days?.firstOrNull { it.dateKey == selected }
    // Kopf: immer Monat und Jahr, in der Woche nach ihrem ersten Tag.
    val headTitle = if (w != null && w.days.isNotEmpty()) {
        toLocal((w.days.firstOrNull { it.today } ?: w.days[w.days.size / 2]).start).format(DateTimeFormatter.ofPattern("LLLL yyyy", Locale.GERMANY))
    } else m?.title ?: "Kalender"

    fun page(forward: Boolean) {
        if (mode == CalendarMode.MONTH) {
            m?.let { target = if (forward) it.nextYear to it.nextMonth else it.prevYear to it.prevMonth }
        } else {
            w?.let { weekStart = if (forward) it.nextStart else it.prevStart }
        }
    }

    Box(Modifier.fillMaxSize().background(p.list)) {
        Column(Modifier.fillMaxSize()) {
            Row(
                Modifier.fillMaxWidth().background(Color.Black).statusBarsPadding().height(60.dp).padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = { model.back() }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = Color.White) }
                T(
                    headTitle.uppercase(), size = 15f, color = Color.White, weight = FontWeight.SemiBold,
                    spacing = 2.5.sp, maxLines = 1, modifier = Modifier.weight(1f).padding(start = 4.dp),
                )
                IconButton(onClick = { page(false) }) {
                    Icon(Icons.Outlined.ChevronLeft, "Zurückblättern", tint = Color.White.copy(alpha = 0.85f))
                }
                IconButton(onClick = { page(true) }) {
                    Icon(Icons.Outlined.ChevronRight, "Weiterblättern", tint = Color.White.copy(alpha = 0.85f))
                }
                T(
                    "Heute", size = 14f, color = Color.White.copy(alpha = 0.85f),
                    modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable { target = 0 to 0u; weekStart = 0L; selected = "" }
                        .padding(horizontal = 10.dp, vertical = 8.dp),
                )
            }
            Box(Modifier.fillMaxWidth().weight(1f).background(Color.Black)) {
                Column(
                    Modifier.fillMaxSize().clip(RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp)).background(p.list),
                ) {
                    // Monat · Woche · Tag, rechts die Suche
                    Row(Modifier.fillMaxWidth().padding(start = 14.dp, end = 6.dp, top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (searching) {
                            OutlinedTextField(
                                value = query,
                                onValueChange = { query = it },
                                placeholder = { T("Termine suchen", size = 15f, color = p.text3) },
                                leadingIcon = { Icon(Icons.Outlined.Search, null, tint = p.text3) },
                                singleLine = true,
                                textStyle = TextStyle(fontFamily = Fonts.ui, fontSize = (15 * p.scale).sp, color = p.text),
                                colors = fieldColors(),
                                shape = RoundedCornerShape(12.dp),
                                modifier = Modifier.weight(1f).heightIn(min = 48.dp),
                            )
                            TextButton(onClick = { searching = false; query = "" }) { T("Fertig", size = 14.5f, color = p.text) }
                        } else {
                            Segments(mode) { model.calendarMode = it }
                            Spacer(Modifier.weight(1f))
                            IconButton(onClick = { searching = true }) { Icon(Icons.Outlined.Search, "Termine suchen", tint = p.text2) }
                        }
                    }
                    when {
                        searching -> SearchResults(model, query, found)
                        w != null -> {
                            T(w.title, size = 13f, color = p.text2, weight = FontWeight.Medium, maxLines = 1, modifier = Modifier.padding(start = 18.dp, top = 8.dp, bottom = 4.dp))
                            WeekGrid(model, w) { d -> model.calendarMode = CalendarMode.DAY; weekStart = d.start }
                        }
                        mode != CalendarMode.MONTH -> Box(Modifier.weight(1f))
                        else -> Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(bottom = 96.dp).navigationBarsPadding()) {
                            Box(Modifier.padding(horizontal = 10.dp, vertical = 8.dp)) { if (m != null) MonthGrid(m, selected) { selected = it } }
                            Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp).height(0.6.dp).background(p.separator))
                            if (day != null) {
                                Caps(day.label, modifier = Modifier.padding(start = 18.dp, top = 16.dp, bottom = 6.dp), color = if (day.today) p.brand else p.text3)
                                if (day.events.isEmpty()) {
                                    T("Keine Termine. Tippe auf „Neuer Termin“, um einen anzulegen.", size = 14f, color = p.text3, modifier = Modifier.padding(horizontal = 18.dp, vertical = 6.dp))
                                }
                                for (ev in day.events) EventRow(ev) { model.openEvent(ev) }
                            }
                            // Kai 08.12.2026: Vorbei ist vorbei, und was oben beim gewählten Tag schon steht, nicht noch einmal.
                            val nowSec = System.currentTimeMillis() / 1000
                            val above = day?.events.orEmpty().map { it.id to it.start }.toSet()
                            val next = agenda.map { a -> a.copy(events = a.events.filter { ev -> (ev.allDay || ev.end > nowSec) && (ev.id to ev.start) !in above }) }
                                .filter { it.events.isNotEmpty() }
                            Caps("Als Nächstes", modifier = Modifier.padding(start = 18.dp, top = 24.dp, bottom = 2.dp))
                            if (next.isEmpty()) {
                                T("In den nächsten zwei Wochen steht nichts an.", size = 14f, color = p.text3, modifier = Modifier.padding(horizontal = 18.dp, vertical = 6.dp))
                            }
                            for (a in next) {
                                T(a.title, size = 13f, color = if (a.title == "Heute") p.brand else p.text2, weight = FontWeight.Medium, modifier = Modifier.padding(start = 18.dp, top = 12.dp, bottom = 2.dp))
                                for (ev in a.events) EventRow(ev) { model.openEvent(ev) }
                            }
                            GoogleCalendarCard(model)
                        }
                    }
                }
            }
        }
        if (!searching) {
            ExtendedFloatingActionButton(
                onClick = {
                    val start = when {
                        w != null -> w.days.firstOrNull { it.today }?.let { 0L } ?: (w.days.first().start)
                        else -> day?.start ?: 0L
                    }
                    model.newEvent(start)
                },
                containerColor = p.accent,
                contentColor = p.onAccent,
                shape = RoundedCornerShape(18.dp),
                icon = { Icon(Icons.Outlined.Add, null) },
                text = { Text("Neuer Termin", fontFamily = Fonts.ui, fontWeight = FontWeight.SemiBold) },
                modifier = Modifier.align(Alignment.BottomEnd).navigationBarsPadding().padding(16.dp),
            )
        }
    }
}

/** Ein Termin einer Serie wurde angetippt: nur diesen oder die ganze Serie? (überall, wo Termine stehen) */
@Composable
fun SeriesQuestion(model: AppModel) {
    val p = P
    model.seriesQuestion?.let { ev ->
        AlertDialog(
            onDismissRequest = { model.seriesQuestion = null },
            containerColor = p.card,
            title = { T("Wiederkehrender Termin", size = 19f, weight = FontWeight.SemiBold) },
            text = { T("„${ev.title}“ gehört zu einer Serie. Nur diesen einen Termin öffnen oder die ganze Serie?", size = 14.5f, color = p.text2) },
            confirmButton = { TextButton(onClick = { model.openOccurrence(ev, whole = false) }) { T("Nur diesen", size = 14f, color = p.text, weight = FontWeight.SemiBold) } },
            dismissButton = { TextButton(onClick = { model.openOccurrence(ev, whole = true) }) { T("Ganze Serie", size = 14f, color = p.text) } },
        )
    }
}

/** Monat · Woche · Tag als schmale Umschaltung. */
@Composable
private fun Segments(mode: CalendarMode, onPick: (CalendarMode) -> Unit) {
    val p = P
    Row(Modifier.clip(RoundedCornerShape(10.dp)).background(p.surface).padding(3.dp)) {
        for ((m, label) in listOf(CalendarMode.MONTH to "Monat", CalendarMode.WEEK to "Woche", CalendarMode.DAY to "Tag")) {
            val on = m == mode
            T(
                label, size = 13.5f, weight = if (on) FontWeight.SemiBold else FontWeight.Normal, color = if (on) p.text else p.text2,
                modifier = Modifier.clip(RoundedCornerShape(8.dp)).background(if (on) p.card else Color.Transparent)
                    .clickable { onPick(m) }.padding(horizontal = 14.dp, vertical = 6.dp),
            )
        }
    }
}

@Composable
private fun SearchResults(model: AppModel, query: String, found: List<CalendarEvent>) {
    val p = P
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(top = 8.dp, bottom = 24.dp).navigationBarsPadding()) {
        when {
            query.trim().length < 2 -> T("Titel, Ort, Notizen oder Teilnehmer eingeben.", size = 14f, color = p.text3, modifier = Modifier.padding(horizontal = 18.dp, vertical = 8.dp))
            found.isEmpty() -> T("Nichts gefunden.", size = 14f, color = p.text3, modifier = Modifier.padding(horizontal = 18.dp, vertical = 8.dp))
        }
        for (ev in found) EventRow(ev, withDate = true) { model.openEvent(ev) }
    }
}

/**
 * Woche oder Tag mit Stundenraster. Antippen einer freien Stelle legt dort einen Termin an,
 * lange drücken und ziehen verschiebt einen Termin (auf Viertelstunden, in der Woche auch auf andere Tage).
 */
@Composable
private fun WeekGrid(model: AppModel, w: CalendarWeek, onDay: (WeekDay) -> Unit) {
    val p = P
    val hourH = 54.dp
    val gutter = 46.dp
    val density = LocalDensity.current
    val hourPx = with(density) { hourH.toPx() }
    val scroll = rememberScrollState()
    val cols = w.days.size.coerceAtLeast(1)
    LaunchedEffect(w.days.firstOrNull()?.start, cols) {
        scroll.scrollTo(((w.firstMinute.toInt() / 60f) * hourPx).toInt())
    }
    Column(Modifier.fillMaxSize()) {
        if (cols > 1) {
            Row(Modifier.fillMaxWidth().padding(start = gutter, end = 4.dp, bottom = 4.dp)) {
                for (d in w.days) {
                    Column(
                        Modifier.weight(1f).clip(RoundedCornerShape(8.dp)).clickable { onDay(d) }.padding(vertical = 2.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        T(d.weekday, size = 11f, color = if (d.weekend) p.text3 else p.text2, weight = FontWeight.Medium)
                        Box(
                            Modifier.padding(top = 2.dp).size(26.dp).clip(CircleShape).background(if (d.today) p.brand else Color.Transparent),
                            contentAlignment = Alignment.Center,
                        ) { T("${d.day}", size = 13.5f, color = if (d.today) Color.White else p.text, weight = if (d.today) FontWeight.SemiBold else FontWeight.Normal) }
                    }
                }
            }
        }
        if (w.days.any { it.allDay.isNotEmpty() }) {
            Row(Modifier.fillMaxWidth().padding(start = gutter, end = 4.dp, bottom = 4.dp)) {
                for (d in w.days) {
                    Column(Modifier.weight(1f).padding(horizontal = 1.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        for (ev in d.allDay.take(3)) {
                            val c = hex(ev.color)
                            T(
                                ev.title.ifEmpty { "(Ohne Titel)" }, size = if (cols > 1) 10.5f else 13f, maxLines = 1, color = p.text,
                                modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(5.dp)).background(c.copy(alpha = 0.2f))
                                    .clickable { model.openEvent(ev) }.padding(horizontal = 4.dp, vertical = 2.dp),
                            )
                        }
                    }
                }
            }
        }
        Box(Modifier.fillMaxWidth().height(0.6.dp).background(p.separator))
        Box(Modifier.weight(1f).fillMaxWidth().verticalScroll(scroll)) {
            Row(Modifier.fillMaxWidth().height(hourH * 24).padding(end = 4.dp)) {
                Box(Modifier.width(gutter).fillMaxHeight()) {
                    for (h in 1 until 24) {
                        T(
                            "%02d:00".format(h), size = 10.5f, color = p.text3,
                            modifier = Modifier.offset(y = hourH * h - 7.dp).padding(start = 6.dp),
                        )
                    }
                }
                BoxWithConstraints(Modifier.weight(1f).fillMaxHeight()) {
                    val colW = maxWidth / cols
                    val colPx = with(density) { colW.toPx() }
                    val line = p.separator
                    Canvas(Modifier.matchParentSize()) {
                        for (h in 0..24) drawLine(line, Offset(0f, h * hourPx), Offset(size.width, h * hourPx), strokeWidth = 1f)
                        for (c in 0..cols) drawLine(line, Offset(c * colPx, 0f), Offset(c * colPx, size.height), strokeWidth = 1f)
                    }
                    // Freie Stellen: Antippen legt einen Termin zur nächsten halben Stunde an.
                    w.days.forEachIndexed { i, d ->
                        Box(
                            Modifier.offset(x = colW * i).width(colW).fillMaxHeight()
                                .background(if (d.weekend && cols > 1) p.surface.copy(alpha = 0.35f) else Color.Transparent)
                                .pointerInput(d.start) {
                                    detectTapGestures { o ->
                                        val minute = ((o.y / hourPx) * 60f).toInt() / 30 * 30
                                        model.newEvent(d.start + minute * 60L + if (minute == 0) 1 else 0)
                                    }
                                },
                        )
                    }
                    w.days.forEachIndexed { i, d ->
                        for (te in d.timed) {
                            TimedBlock(te, x = colW * i, colW = colW, hourH = hourH, hourPx = hourPx, colPx = colPx, cols = cols, model = model)
                        }
                        if (d.today) {
                            val y = hourH * (w.nowMinute.toInt() / 60f)
                            Box(Modifier.offset(x = colW * i, y = y - 1.dp).width(colW).height(2.dp).background(p.brand))
                            Box(Modifier.offset(x = colW * i - 4.dp, y = y - 4.dp).size(8.dp).clip(CircleShape).background(p.brand))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun TimedBlock(
    te: TimedEvent, x: Dp, colW: Dp, hourH: Dp, hourPx: Float, colPx: Float, cols: Int, model: AppModel,
) {
    val p = P
    val ev = te.event
    val lanes = te.lanes.toInt().coerceAtLeast(1)
    val laneW = colW / lanes
    val top = hourH * (te.startMinute.toInt() / 60f)
    val height = hourH * ((te.endMinute.toInt() - te.startMinute.toInt()) / 60f)
    val c = hex(ev.color)
    var drag by remember(ev.id, ev.start) { mutableStateOf(Offset.Zero) }
    var dragging by remember(ev.id, ev.start) { mutableStateOf(false) }
    // Beim Ziehen auf Viertelstunden (und in der Woche auf ganze Tage) einrasten.
    val snapMin = ((drag.y / hourPx) * 60f / 15f).roundToInt() * 15
    val snapDays = if (cols > 1) (drag.x / colPx).roundToInt() else 0
    Column(
        Modifier.offset(x = x + laneW * te.lane.toInt(), y = top)
            .width(laneW).height(height)
            .zIndex(if (dragging) 1f else 0f)
            .graphicsLayer {
                translationX = snapDays * colPx
                translationY = snapMin / 60f * hourPx
                shadowElevation = if (dragging) 12f else 0f
                shape = RoundedCornerShape(6.dp)
                clip = true
            }
            .padding(1.dp)
            .clip(RoundedCornerShape(6.dp))
            .background(if (dragging) c.copy(alpha = 0.35f).compositeOver(p.list) else c.copy(alpha = 0.18f).compositeOver(p.list))
            .pointerInput(ev.id, ev.start) {
                detectDragGesturesAfterLongPress(
                    onDragStart = { dragging = true },
                    onDragEnd = {
                        val mins = ((drag.y / hourPx) * 60f / 15f).roundToInt() * 15
                        val days = if (cols > 1) (drag.x / colPx).roundToInt() else 0
                        dragging = false
                        drag = Offset.Zero
                        if (mins != 0 || days != 0) model.moveEvent(ev, ev.start + days * 86_400L + mins * 60L)
                    },
                    onDragCancel = { dragging = false; drag = Offset.Zero },
                ) { change, amount ->
                    change.consume()
                    drag += amount
                }
            }
            .clickable { model.openEvent(ev) }
            .padding(start = 0.dp),
    ) {
        Row(Modifier.fillMaxSize()) {
            Box(Modifier.width(3.dp).fillMaxHeight().background(c))
            Column(Modifier.padding(horizontal = if (cols > 1) 3.dp else 4.dp, vertical = 2.dp)) {
                T(ev.title.ifEmpty { "(Ohne Titel)" }, size = if (cols > 1) 10f else 13f, weight = FontWeight.Medium, maxLines = if (cols > 1) 3 else 1, lineHeight = if (cols > 1) 12.sp else 16.sp)
                if (cols == 1 && height > 34.dp) {
                    val extra = listOf(ev.timeLabel, ev.location).filter { it.isNotEmpty() }.joinToString(" · ")
                    T(extra, size = 12f, color = p.text2, maxLines = 1)
                }
            }
        }
    }
}

/** Fällige Erinnerung, oben über allem: „In 5 Minuten“ oder „OK“. */
@Composable
fun ReminderCard(model: AppModel, r: Reminder, modifier: Modifier) {
    val p = P
    Row(
        modifier.fillMaxWidth().shadow(10.dp, RoundedCornerShape(16.dp)).clip(RoundedCornerShape(16.dp)).background(p.card)
            .clickable { /* Antippen schließt nicht versehentlich */ }
            .padding(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.width(4.dp).height(52.dp).clip(RoundedCornerShape(2.dp)).background(hex(r.color)))
        Column(Modifier.padding(start = 12.dp).weight(1f)) {
            Caps(r.distance, color = p.brand)
            T(r.title, size = 15.5f, weight = FontWeight.SemiBold, maxLines = 1)
            T(listOf(r.whenLabel, r.location).filter { it.isNotEmpty() }.joinToString(" · "), size = 12.5f, color = p.text2, maxLines = 2)
            Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Pill("In 5 Minuten") { model.reminderDone(r, 5) }
                Pill("OK", filled = true) { model.reminderDone(r, 0) }
            }
        }
    }
}

@Composable
private fun MonthGrid(m: CalendarMonth, selected: String, onPick: (String) -> Unit) {
    val p = P
    // Eigene Spalte: sonst liegen die Wochen in einer Box (z. B. beim Blättern) übereinander.
    Column(Modifier.fillMaxWidth()) {
    Row(Modifier.fillMaxWidth()) {
        m.weekdays.take(7).forEachIndexed { i, name ->
            T(name, size = 11.5f, color = if (i >= 5) p.text3 else p.text2, weight = FontWeight.Medium, align = androidx.compose.ui.text.style.TextAlign.Center, modifier = Modifier.weight(1f))
        }
    }
    val days = m.days.take(42)
    // Nur so viele Wochen zeigen, wie der Monat braucht (letzte Zeile ohne Monatstage weglassen).
    val rows = (0 until 6).filter { r -> days.subList(r * 7, (r + 1) * 7).any { it.inMonth } }
    for (r in rows) {
        Row(Modifier.fillMaxWidth().padding(top = 4.dp)) {
            for (c in 0 until 7) {
                val d = days[r * 7 + c]
                val isSel = d.dateKey == selected
                Column(
                    Modifier.weight(1f).height(46.dp).clip(RoundedCornerShape(10.dp)).clickable { onPick(d.dateKey) },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Box(
                        Modifier.padding(top = 3.dp).size(30.dp).clip(CircleShape)
                            .background(
                                when {
                                    d.today -> p.brand
                                    isSel -> p.selection
                                    else -> Color.Transparent
                                }
                            )
                            .then(if (isSel && d.today) Modifier.border(2.dp, p.text, CircleShape) else Modifier),
                        contentAlignment = Alignment.Center,
                    ) {
                        T(
                            "${d.day}", size = 14.5f,
                            color = when {
                                d.today -> Color.White
                                !d.inMonth -> p.text3.copy(alpha = 0.6f)
                                d.weekend -> p.text2
                                else -> p.text
                            },
                            weight = if (d.today || isSel) FontWeight.SemiBold else FontWeight.Normal, maxLines = 1,
                        )
                    }
                    // Bis zu drei Punkte in den Farben der Kalender.
                    Row(Modifier.padding(top = 3.dp), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                        for (ev in d.events.take(3)) {
                            Box(Modifier.size(5.dp).clip(CircleShape).background(hex(ev.color).copy(alpha = if (d.inMonth) 1f else 0.4f)))
                        }
                    }
                }
            }
        }
    }
}
}

@Composable
private fun EventRow(ev: CalendarEvent, withDate: Boolean = false, onClick: () -> Unit) {
    val p = P
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 18.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.width(4.dp).height(38.dp).clip(RoundedCornerShape(2.dp)).background(hex(ev.color)))
        Column(Modifier.padding(start = 12.dp).weight(1f)) {
            T(ev.title.ifEmpty { "(Ohne Titel)" }, size = 15f, weight = FontWeight.Medium, maxLines = 1)
            val extra = listOf(if (withDate) ev.whenLabel else ev.timeLabel, ev.location).filter { it.isNotEmpty() }.joinToString(" · ")
            T(extra, size = 13f, color = p.text2, maxLines = 1)
        }
        if (ev.repeatLabel.isNotEmpty()) Icon(Icons.Outlined.Repeat, ev.repeatLabel, tint = p.text3, modifier = Modifier.size(16.dp))
    }
}

// ---------------------------------------------------------------- Termin bearbeiten

private val zone: ZoneId get() = ZoneId.systemDefault()
private fun toLocal(sec: Long): LocalDateTime = LocalDateTime.ofInstant(Instant.ofEpochSecond(sec), zone)
private fun toSec(t: LocalDateTime): Long = t.atZone(zone).toEpochSecond()
private val dateFmt = DateTimeFormatter.ofPattern("EEE, d. MMM yyyy", Locale.GERMANY)
private val timeFmt = DateTimeFormatter.ofPattern("HH:mm", Locale.GERMANY)

private val repeatChoices = listOf(
    RepeatRule.NONE to "Nie",
    RepeatRule.DAILY to "Jeden Tag",
    RepeatRule.WEEKLY to "Jede Woche",
    RepeatRule.EVERY_TWO_WEEKS to "Alle zwei Wochen",
    RepeatRule.MONTHLY to "Jeden Monat",
    RepeatRule.YEARLY to "Jedes Jahr",
)

/**
 * Termin anlegen oder ändern, mit Erinnerung und Teilnehmern. Ein einzelner Termin einer Serie
 * (seriesId ≠ 0) ändert nur sich selbst; Wiederholung und Kalender gehören dann zur Serie.
 */
@Composable
fun EventScreen(model: AppModel, start: EventDraft, hintMessage: Long = 0) {
    val p = P
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var d by remember(start) { mutableStateOf(start) }
    var calendars by remember { mutableStateOf<List<CalendarInfo>>(emptyList()) }
    var repeatMenu by remember { mutableStateOf(false) }
    var calendarMenu by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var deleteDays by remember { mutableStateOf<List<CalendarEvent>>(emptyList()) }
    var pickedDays by remember { mutableStateOf<Set<Pair<Long, Long>>>(emptySet()) }
    var saving by remember { mutableIntStateOf(0) }
    var reminders by remember { mutableStateOf<List<ReminderChoice>>(emptyList()) }
    var reminderMenu by remember { mutableStateOf(false) }
    var person by remember { mutableStateOf("") }
    var personSuggestions by remember { mutableStateOf<List<String>>(emptyList()) }
    val single = start.seriesId != 0L
    val occurrenceStart = start.start
    LaunchedEffect(Unit) {
        Core.call { e -> e.calendars() to e.reminderChoices(start.reminderMinutes) }.onSuccess { (c, r) ->
            calendars = c
            reminders = r
        }
    }
    LaunchedEffect(person) {
        val q = person.substringAfterLast(',').trim()
        if (q.length < 2) { personSuggestions = emptyList(); return@LaunchedEffect }
        delay(120)
        personSuggestions = Core.call { it.suggestContacts(q) }.getOrDefault(emptyList())
            .filter { s -> d.attendees.none { s.contains(it.email, ignoreCase = true) } }.take(5)
    }
    // Nimmt Adressen auf: „Name <mail>“ oder nur die Adresse, mehrere mit Komma oder Semikolon.
    fun addPeople(text: String) {
        val added = text.split(',', ';').map { it.trim() }.filter { it.contains('@') }.mapNotNull { part ->
            val email = part.substringAfterLast('<').substringBefore('>').trim()
            val name = if (part.contains('<')) part.substringBefore('<').trim().trim('"') else ""
            if (d.attendees.any { it.email.equals(email, ignoreCase = true) }) null
            else Attendee(name = name, email = email, status = "", statusLabel = "")
        }
        if (added.isNotEmpty()) d = d.copy(attendees = d.attendees + added)
        person = ""
    }
    fun tell(o: SendOutcome) = model.toast(listOf(o.message, o.warning).filter { it.isNotEmpty() }.joinToString(". "))

    val from = toLocal(d.start)
    val to = toLocal(d.end)

    fun setStart(t: LocalDateTime) {
        // Die Dauer bleibt beim Verschieben des Beginns erhalten.
        val length = d.end - d.start
        val s = toSec(t)
        d = d.copy(start = s, end = s + maxOf(length, 0))
    }
    fun setEnd(t: LocalDateTime) {
        val e = toSec(t)
        d = d.copy(end = maxOf(e, d.start))
    }
    fun pickDate(current: LocalDateTime, onPicked: (LocalDate) -> Unit) {
        DatePickerDialog(context, { _, y, mo, day -> onPicked(LocalDate.of(y, mo + 1, day)) }, current.year, current.monthValue - 1, current.dayOfMonth).show()
    }
    fun pickTime(current: LocalDateTime, onPicked: (LocalTime) -> Unit) {
        TimePickerDialog(context, { _, h, min -> onPicked(LocalTime.of(h, min)) }, current.hour, current.minute, true).show()
    }
    fun save() {
        if (saving > 0) return
        saving = 1
        scope.launch {
            if (d.canInvite && person.isNotBlank()) addPeople(person) // was noch im Feld steht, zählt mit
            val draft = d.copy(title = d.title.trim())
            Core.call { it.saveEventAndInvite(draft) }.onSuccess { o ->
                if (hintMessage != 0L) Core.call { it.dismissEventHint(hintMessage) }
                model.calendarChanged()
                model.checkReminders()
                model.back()
                tell(o)
            }.onFailure { model.toast(it.message ?: "Speichern ging nicht") }
            saving = 0
        }
    }

    Column(Modifier.fillMaxSize().background(p.background).imePadding()) {
        val existing = d.id != 0L || single
        ScreenBar(if (!existing) "Neuer Termin" else if (single) "Einzeltermin" else "Termin", onBack = { model.back() }) {
            if (existing) IconButton(onClick = {
                // Serie oder mehrere Tage: erst die Tage holen und fragen, welche wegfallen (Kai, 11.12.2026).
                scope.launch {
                    val key = if (d.id != 0L) d.id else d.seriesId
                    val list = if (key > 0) Core.call { it.seriesDays(key) }.getOrDefault(emptyList()) else emptyList()
                    if (list.size > 1) {
                        deleteDays = list
                        val pre = if (single) occurrenceStart else model.tappedStart
                        pickedDays = list.filter { it.start == pre }.map { it.id to it.start }.toSet()
                    } else confirmDelete = true
                }
            }) { Icon(Icons.Outlined.Delete, "Löschen", tint = p.text2) }
            val sends = d.canInvite && d.attendees.isNotEmpty()
            TextButton(onClick = { save() }) { T(if (sends) "Senden" else "Sichern", size = 15f, color = p.brand, weight = FontWeight.SemiBold) }
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).navigationBarsPadding()) {
            OutlinedTextField(
                value = d.title,
                onValueChange = { d = d.copy(title = it) },
                placeholder = { T("Titel", size = 18f, color = p.text3) },
                singleLine = true,
                textStyle = TextStyle(fontFamily = Fonts.ui, fontSize = (18 * p.scale).sp, color = p.text, fontWeight = FontWeight.Medium),
                colors = fieldColors(),
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
            )
            Card {
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    T("Ganztägig", size = 15.5f, modifier = Modifier.weight(1f))
                    SlimSwitch(checked = d.allDay, onCheckedChange = { d = d.copy(allDay = it) })
                }
                Line()
                WhenRow("Beginn", from, d.allDay, onDate = { pickDate(from) { day -> setStart(LocalDateTime.of(day, from.toLocalTime())) } }) {
                    pickTime(from) { t -> setStart(LocalDateTime.of(from.toLocalDate(), t)) }
                }
                Line()
                WhenRow("Ende", to, d.allDay, onDate = { pickDate(to) { day -> setEnd(LocalDateTime.of(day, to.toLocalTime())) } }) {
                    pickTime(to) { t -> setEnd(LocalDateTime.of(to.toLocalDate(), t)) }
                }
            }
            Card {
                if (single) {
                    T("Gilt nur für diesen einen Termin der Serie.", size = 13.5f, color = p.text2, modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp))
                } else Box {
                    ChoiceRow("Wiederholen", repeatChoices.firstOrNull { it.first == d.repeat }?.second ?: "Eigene Regel") { repeatMenu = true }
                    DropdownMenu(expanded = repeatMenu, onDismissRequest = { repeatMenu = false }, containerColor = p.card) {
                        for ((rule, label) in repeatChoices) {
                            DropdownMenuItem(text = { T(label, size = 15f) }, onClick = { repeatMenu = false; d = d.copy(repeat = rule) })
                        }
                    }
                }
                if (calendars.size > 1 && !single) {
                    Line()
                    Box {
                        val current = calendars.firstOrNull { it.id == d.calendarId }
                        ChoiceRow("Kalender", current?.name ?: "", dot = current?.color) { calendarMenu = true }
                        DropdownMenu(expanded = calendarMenu, onDismissRequest = { calendarMenu = false }, containerColor = p.card) {
                            for (c in calendars) {
                                DropdownMenuItem(
                                    text = { T(c.name, size = 15f) },
                                    leadingIcon = { Box(Modifier.size(10.dp).clip(CircleShape).background(hex(c.color))) },
                                    onClick = { calendarMenu = false; d = d.copy(calendarId = c.id) },
                                )
                            }
                        }
                    }
                }
                if (reminders.isNotEmpty()) {
                    Line()
                    Box {
                        ChoiceRow("Erinnerung", reminders.firstOrNull { it.minutes == d.reminderMinutes }?.label ?: "") { reminderMenu = true }
                        DropdownMenu(expanded = reminderMenu, onDismissRequest = { reminderMenu = false }, containerColor = p.card) {
                            for (r in reminders) {
                                DropdownMenuItem(text = { T(r.label, size = 15f) }, onClick = { reminderMenu = false; d = d.copy(reminderMinutes = r.minutes) })
                            }
                        }
                    }
                }
            }
            if (d.canInvite || d.attendees.isNotEmpty()) {
                Card {
                    val head = when {
                        d.canInvite -> "Teilnehmer"
                        d.organizer.isEmpty() -> "Teilnehmer der Serie"
                        else -> "Teilnehmer · eingeladen von ${d.organizer}"
                    }
                    T(head, size = 15.5f, modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 6.dp))
                    for (a in d.attendees) {
                        Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp).heightIn(min = 40.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                T(a.name.ifEmpty { a.email }, size = 14.5f, maxLines = 1)
                                if (a.name.isNotEmpty()) T(a.email, size = 12f, color = p.text3, maxLines = 1)
                            }
                            T(
                                a.statusLabel.ifEmpty { "Wird eingeladen" }, size = 12f, maxLines = 1,
                                color = when (a.status) { "accepted" -> p.success; "declined" -> p.danger; else -> p.text2 },
                                modifier = Modifier.padding(horizontal = 8.dp),
                            )
                            if (d.canInvite) {
                                IconButton(onClick = { d = d.copy(attendees = d.attendees - a) }) {
                                    Icon(Icons.Outlined.Close, "${a.email} entfernen", tint = p.text3, modifier = Modifier.size(16.dp))
                                }
                            }
                        }
                    }
                    if (d.canInvite) {
                        OutlinedTextField(
                            value = person,
                            onValueChange = { v -> if (v.endsWith(",") || v.endsWith(";")) addPeople(v) else person = v },
                            placeholder = { T("Name oder Mailadresse", size = 14.5f, color = p.text3) },
                            leadingIcon = { Icon(Icons.Outlined.PersonAdd, null, tint = p.text3) },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                            keyboardActions = KeyboardActions(onDone = { addPeople(person) }),
                            textStyle = TextStyle(fontFamily = Fonts.ui, fontSize = (15 * p.scale).sp, color = p.text),
                            colors = fieldColors(),
                            shape = RoundedCornerShape(12.dp),
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 8.dp),
                        )
                        for (s in personSuggestions) {
                            T(
                                s, size = 14f, maxLines = 1,
                                modifier = Modifier.fillMaxWidth().clickable { addPeople(s) }.padding(horizontal = 18.dp, vertical = 10.dp),
                            )
                        }
                        if (d.attendees.isNotEmpty()) {
                            T("Beim Senden bekommen sie eine Einladung per Mail.", size = 12f, color = p.text3, modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp))
                        }
                    } else {
                        Spacer(Modifier.height(8.dp))
                    }
                }
            }
            OutlinedTextField(
                value = d.location,
                onValueChange = { d = d.copy(location = it) },
                placeholder = { T("Ort", size = 15f, color = p.text3) },
                leadingIcon = { Icon(Icons.Outlined.Place, null, tint = p.text3) },
                singleLine = true,
                textStyle = TextStyle(fontFamily = Fonts.ui, fontSize = (15 * p.scale).sp, color = p.text),
                colors = fieldColors(),
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth().padding(top = 14.dp),
            )
            OutlinedTextField(
                value = d.notes,
                onValueChange = { d = d.copy(notes = it) },
                placeholder = { T("Notizen", size = 15f, color = p.text3) },
                textStyle = TextStyle(fontFamily = Fonts.ui, fontSize = (15 * p.scale).sp, color = p.text),
                colors = fieldColors(),
                shape = RoundedCornerShape(12.dp),
                modifier = Modifier.fillMaxWidth().padding(top = 10.dp, bottom = 24.dp).heightIn(min = 120.dp),
            )
        }
    }

    if (deleteDays.isNotEmpty()) {
        val all = pickedDays.size == deleteDays.size
        AlertDialog(
            onDismissRequest = { deleteDays = emptyList() },
            containerColor = p.card,
            title = { T("Welche Tage löschen?", size = 19f, weight = FontWeight.SemiBold) },
            text = {
                Column {
                    T("„${d.title}“ steht an mehreren Tagen. Tippe an, was ausfällt.", size = 14f, color = p.text2)
                    Row(Modifier.fillMaxWidth().padding(top = 10.dp, bottom = 4.dp)) {
                        T(if (all) "Keine auswählen" else "Alle auswählen", size = 13.5f, color = p.accent, weight = FontWeight.SemiBold,
                            modifier = Modifier.clickable { pickedDays = if (all) emptySet() else deleteDays.map { it.id to it.start }.toSet() })
                    }
                    Column(Modifier.heightIn(max = 340.dp).verticalScroll(rememberScrollState())) {
                        for (day in deleteDays) {
                            val key = day.id to day.start
                            val on = key in pickedDays
                            Row(
                                Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp))
                                    .clickable { pickedDays = if (on) pickedDays - key else pickedDays + key }
                                    .padding(vertical = 9.dp, horizontal = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Box(
                                    Modifier.size(20.dp).clip(CircleShape)
                                        .background(if (on) p.danger else Color.Transparent)
                                        .border(1.5.dp, if (on) p.danger else p.text3, CircleShape),
                                    contentAlignment = Alignment.Center,
                                ) { if (on) Icon(Icons.Filled.Check, null, tint = Color.White, modifier = Modifier.size(14.dp)) }
                                T(day.whenLabel, size = 14.5f, color = if (on) p.text else p.text2, modifier = Modifier.padding(start = 12.dp))
                            }
                        }
                    }
                }
            },
            confirmButton = {
                val n = pickedDays.size
                TextButton(enabled = n > 0, onClick = {
                    val chosen = deleteDays.filter { (it.id to it.start) in pickedDays }
                    val key = if (d.id != 0L) d.id else d.seriesId
                    deleteDays = emptyList()
                    scope.launch {
                        Core.call { it.deleteSeriesDays(key, chosen) }
                            .onSuccess { o -> model.calendarChanged(); model.back(); tell(o) }
                            .onFailure { model.toast(it.message ?: "Löschen ging nicht") }
                    }
                }) {
                    T(when { n == 0 -> "Löschen"; all -> "Alle löschen"; n == 1 -> "1 Tag löschen"; else -> "$n Tage löschen" },
                        size = 14f, color = if (n > 0) p.danger else p.text3, weight = FontWeight.SemiBold)
                }
            },
            dismissButton = { TextButton(onClick = { deleteDays = emptyList() }) { T("Abbrechen", size = 14f, color = p.text) } },
        )
    }

    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            containerColor = p.card,
            title = { T("Termin löschen?", size = 19f, weight = FontWeight.SemiBold) },
            text = {
                val what = when {
                    single -> "Nur dieser eine Termin der Serie wird gelöscht."
                    d.repeat != RepeatRule.NONE -> "Das löscht die ganze Serie."
                    else -> "„${d.title}“ verschwindet aus dem Kalender."
                }
                val mail = if (d.canInvite && d.attendees.isNotEmpty()) " Die Teilnehmer bekommen eine Absage." else ""
                T(what + mail, size = 14.5f, color = p.text2)
            },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = false
                    scope.launch {
                        Core.call {
                            if (single && d.id == 0L) it.deleteOccurrenceAndCancel(d.seriesId, occurrenceStart) else it.deleteEventAndCancel(d.id)
                        }.onSuccess { o ->
                            model.calendarChanged()
                            model.back()
                            tell(o)
                        }.onFailure { model.toast(it.message ?: "Löschen ging nicht") }
                    }
                }) { T("Löschen", size = 14f, color = p.danger, weight = FontWeight.SemiBold) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { T("Abbrechen", size = 14f, color = p.text) } },
        )
    }
}

@Composable
private fun Card(content: @Composable () -> Unit) {
    val p = P
    Column(
        Modifier.fillMaxWidth().padding(top = 14.dp).clip(RoundedCornerShape(14.dp)).background(p.card)
            .border(1.dp, p.separator, RoundedCornerShape(14.dp)),
    ) { content() }
}

@Composable
private fun Line() {
    Box(Modifier.fillMaxWidth().padding(start = 16.dp).height(0.6.dp).background(P.separator))
}

@Composable
private fun WhenRow(label: String, t: LocalDateTime, allDay: Boolean, onDate: () -> Unit, onTime: () -> Unit) {
    val p = P
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        T(label, size = 15.5f, modifier = Modifier.weight(1f))
        Chip(t.format(dateFmt), onDate)
        if (!allDay) {
            Spacer(Modifier.width(8.dp))
            Chip(t.format(timeFmt), onTime)
        }
    }
}

@Composable
private fun Chip(text: String, onClick: () -> Unit) {
    val p = P
    T(
        text, size = 14.5f, maxLines = 1,
        modifier = Modifier.clip(RoundedCornerShape(8.dp)).background(p.surface).clickable(onClick = onClick).padding(horizontal = 10.dp, vertical = 7.dp),
    )
}

@Composable
private fun ChoiceRow(label: String, value: String, dot: String? = null, onClick: () -> Unit) {
    val p = P
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        T(label, size = 15.5f, modifier = Modifier.weight(1f))
        if (dot != null) Box(Modifier.padding(end = 8.dp).size(10.dp).clip(CircleShape).background(hex(dot)))
        T(value, size = 15f, color = p.text2, maxLines = 1)
    }
}


/**
 * „Kalender und Kontakte von Google“ (wie am Mac): für jedes Gmail-Konto der Stand und der passende Knopf.
 * Ein Konto mit App-Passwort meldet sich dafür einmal im Browser bei Google an, dann wird verbunden.
 */
@Composable
private fun GoogleCalendarCard(model: AppModel) {
    val p = P
    val context = androidx.compose.ui.platform.LocalContext.current
    var rows by remember { mutableStateOf<List<Triple<de.klug.mail42.core.Account, Int, String>>>(emptyList()) }
    var reload by remember { mutableStateOf(0) }
    LaunchedEffect(model.calendarVersion, reload, model.oauthWaiting) {
        rows = Core.call { e ->
            val open = e.calendarAccounts().map { it.id }.toSet()
            val dav = e.davConnections()
            // Gmail-Adressen, und jedes Konto, das schon über Google angemeldet oder verbunden ist (auch eigene Domain).
            e.accounts().filter { a -> a.id in open || dav.any { it.accountId == a.id } || e.oauthProviderFor(a.email) == de.klug.mail42.core.OAuthProvider.GOOGLE }.map { a ->
                val c = dav.firstOrNull { it.accountId == a.id }
                // 2 = verbunden, 1 = mit Google angemeldet, aber noch nicht verbunden, 0 = erst anmelden
                Triple(a, if (c != null) 2 else if (a.id in open) 1 else 0, c?.let { it.error.ifEmpty { "${it.calendars} Kalender · ${it.lastSyncLabel}" } } ?: "")
            }
        }.getOrDefault(emptyList())
    }
    if (rows.isEmpty()) return
    Caps("Kalender und Kontakte von Google", modifier = Modifier.padding(start = 18.dp, top = 28.dp, bottom = 6.dp))
    for ((a, state, note) in rows) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                T(a.label.ifEmpty { a.email }, size = 15f, maxLines = 1)
                T(when (state) {
                    2 -> "Verbunden · $note"
                    1 -> "Mit Google angemeldet"
                    else -> "Läuft mit App-Passwort. Für Kalender und Kontakte einmal mit Google anmelden."
                }, size = 12.5f, color = p.text3, maxLines = 2)
            }
            when (state) {
                1 -> TextButton(onClick = { model.connectGoogleCalendar(a.id) { reload++ } }) { T("Verbinden", size = 14.5f, color = p.link, weight = FontWeight.SemiBold) }
                0 -> TextButton(onClick = {
                    model.browserSignIn(context.applicationContext, de.klug.mail42.core.OAuthProvider.GOOGLE, a.label, a.email) { id ->
                        model.connectGoogleCalendar(id) { reload++ }
                    }
                }) { T(if (model.oauthWaiting) "Warte …" else "Mit Google anmelden", size = 14.5f, color = p.link, weight = FontWeight.SemiBold) }
                else -> TextButton(onClick = { model.syncCalendarsNow { reload++ } }) { T(if (model.calendarSyncing) "Gleiche ab …" else "Abgleichen", size = 14.5f, color = p.link, weight = FontWeight.SemiBold) }
            }
        }
    }
    // Welche Kalender im Kalender erscheinen: neue sind immer eingeblendet, hier lassen sie sich ausblenden.
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var remote by remember { mutableStateOf<List<CalendarInfo>>(emptyList()) }
    LaunchedEffect(model.calendarVersion, reload) { remote = Core.call { e -> e.calendars().filter { it.remote } }.getOrDefault(emptyList()) }
    if (remote.isNotEmpty()) T("Diese Kalender anzeigen", size = 12.5f, color = p.text3, modifier = Modifier.padding(start = 18.dp, top = 10.dp, bottom = 4.dp))
    for (c in remote) {
        Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 18.dp, top = 2.dp, bottom = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(10.dp).clip(CircleShape).background(runCatching { Color(android.graphics.Color.parseColor(c.color)) }.getOrDefault(p.link)))
            T(c.name, size = 14.5f, maxLines = 1, modifier = Modifier.weight(1f).padding(start = 10.dp))
            SlimSwitch(c.visible, { on ->
                scope.launch { Core.call { it.setCalendarVisible(c.id, on) }; model.calendarChanged() }
            })
        }
    }
    if (model.oauthWaiting) T("Abbrechen", size = 14f, color = p.link, modifier = Modifier.padding(start = 18.dp, top = 2.dp).clickable { model.cancelBrowserSignIn() })
    if (model.oauthError.isNotEmpty()) T(model.oauthError, size = 13.5f, color = p.danger, modifier = Modifier.padding(horizontal = 18.dp, vertical = 4.dp))
}
