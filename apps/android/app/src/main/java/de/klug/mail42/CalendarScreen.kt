package de.klug.mail42

import android.app.DatePickerDialog
import android.app.TimePickerDialog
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
 * Kalender fürs Handy: oben der Monat als ruhiges Raster mit farbigen Punkten für Termine, darunter die
 * Termine des gewählten Tages und „Als Nächstes“. Was wo steht, rechnet der Kern aus (wie bei Windows und Mac).
 */
@Composable
fun CalendarScreen(model: AppModel) {
    val p = P
    var target by remember { mutableStateOf(0 to 0u) } // 0/0 = heutiger Monat
    var month by remember { mutableStateOf<CalendarMonth?>(null) }
    var agenda by remember { mutableStateOf<List<AgendaDay>>(emptyList()) }
    var selected by remember { mutableStateOf("") }

    LaunchedEffect(target, model.calendarVersion) {
        val (y, m) = target
        Core.call { e ->
            Triple(if (y == 0) e.calendarToday() else e.calendarMonth(y, m), e.calendarAgenda(14u), Unit)
        }.onSuccess { (data, days, _) ->
            month = data
            agenda = days
            if (selected.isEmpty() || data.days.none { it.dateKey == selected && it.inMonth }) {
                selected = (data.days.firstOrNull { it.today } ?: data.days.first { it.inMonth }).dateKey
            }
        }.onFailure { model.toast(it.message ?: "Der Kalender ließ sich nicht laden") }
    }

    val m = month
    val day = m?.days?.firstOrNull { it.dateKey == selected }
    Box(Modifier.fillMaxSize().background(p.list)) {
        Column(Modifier.fillMaxSize()) {
            Row(
                Modifier.fillMaxWidth().background(Color.Black).statusBarsPadding().height(60.dp).padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = { model.back() }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = Color.White) }
                T(
                    (m?.title ?: "Kalender").uppercase(), size = 15f, color = Color.White, weight = FontWeight.SemiBold,
                    spacing = 2.5.sp, maxLines = 1, modifier = Modifier.weight(1f).padding(start = 4.dp),
                )
                IconButton(onClick = { m?.let { target = it.prevYear to it.prevMonth } }) {
                    Icon(Icons.Outlined.ChevronLeft, "Vorheriger Monat", tint = Color.White.copy(alpha = 0.85f))
                }
                IconButton(onClick = { m?.let { target = it.nextYear to it.nextMonth } }) {
                    Icon(Icons.Outlined.ChevronRight, "Nächster Monat", tint = Color.White.copy(alpha = 0.85f))
                }
                T(
                    "Heute", size = 14f, color = Color.White.copy(alpha = 0.85f),
                    modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable { target = 0 to 0u; selected = "" }.padding(horizontal = 10.dp, vertical = 8.dp),
                )
            }
            Box(Modifier.fillMaxWidth().background(Color.Black)) {
                Column(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp)).background(p.list)
                        .padding(horizontal = 10.dp, vertical = 12.dp),
                ) {
                    if (m != null) MonthGrid(m, selected) { selected = it }
                }
            }
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(bottom = 96.dp).navigationBarsPadding()) {
                Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp).height(0.6.dp).background(p.separator))
                if (day != null) {
                    Caps(day.label, modifier = Modifier.padding(start = 18.dp, top = 16.dp, bottom = 6.dp), color = if (day.today) p.brand else p.text3)
                    if (day.events.isEmpty()) {
                        T("Keine Termine. Tippe auf „Neuer Termin“, um einen anzulegen.", size = 14f, color = p.text3, modifier = Modifier.padding(horizontal = 18.dp, vertical = 6.dp))
                    }
                    for (ev in day.events) EventRow(ev) { model.editEvent(ev.id) }
                }
                Caps("Als Nächstes", modifier = Modifier.padding(start = 18.dp, top = 24.dp, bottom = 2.dp))
                if (agenda.isEmpty()) {
                    T("In den nächsten zwei Wochen steht nichts an.", size = 14f, color = p.text3, modifier = Modifier.padding(horizontal = 18.dp, vertical = 6.dp))
                }
                for (a in agenda) {
                    T(a.title, size = 13f, color = if (a.title == "Heute") p.brand else p.text2, weight = FontWeight.Medium, modifier = Modifier.padding(start = 18.dp, top = 12.dp, bottom = 2.dp))
                    for (ev in a.events) EventRow(ev) { model.editEvent(ev.id) }
                }
            }
        }
        ExtendedFloatingActionButton(
            onClick = { model.newEvent(day?.start ?: 0L) },
            containerColor = p.accent,
            contentColor = p.onAccent,
            shape = RoundedCornerShape(18.dp),
            icon = { Icon(Icons.Outlined.Add, null) },
            text = { Text("Neuer Termin", fontFamily = Fonts.ui, fontWeight = FontWeight.SemiBold) },
            modifier = Modifier.align(Alignment.BottomEnd).navigationBarsPadding().padding(16.dp),
        )
    }
}

@Composable
private fun MonthGrid(m: CalendarMonth, selected: String, onPick: (String) -> Unit) {
    val p = P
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

@Composable
private fun EventRow(ev: CalendarEvent, onClick: () -> Unit) {
    val p = P
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 18.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.width(4.dp).height(38.dp).clip(RoundedCornerShape(2.dp)).background(hex(ev.color)))
        Column(Modifier.padding(start = 12.dp).weight(1f)) {
            T(ev.title.ifEmpty { "(Ohne Titel)" }, size = 15f, weight = FontWeight.Medium, maxLines = 1)
            val extra = listOf(ev.timeLabel, ev.location).filter { it.isNotEmpty() }.joinToString(" · ")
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

/** Termin anlegen oder ändern. Bei Serien gilt die Änderung für die ganze Serie. */
@Composable
fun EventScreen(model: AppModel, start: EventDraft) {
    val p = P
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var d by remember(start) { mutableStateOf(start) }
    var calendars by remember { mutableStateOf<List<CalendarInfo>>(emptyList()) }
    var repeatMenu by remember { mutableStateOf(false) }
    var calendarMenu by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var saving by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) { calendars = Core.call { it.calendars() }.getOrDefault(emptyList()) }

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
            val draft = d.copy(title = d.title.trim())
            Core.call { it.saveEvent(draft) }.onSuccess {
                model.calendarChanged()
                model.back()
                model.toast("Termin gespeichert")
            }.onFailure { model.toast(it.message ?: "Speichern ging nicht") }
            saving = 0
        }
    }

    Column(Modifier.fillMaxSize().background(p.background).imePadding()) {
        ScreenBar(if (d.id == 0L) "Neuer Termin" else "Termin", onBack = { model.back() }) {
            if (d.id != 0L) IconButton(onClick = { confirmDelete = true }) { Icon(Icons.Outlined.Delete, "Löschen", tint = p.text2) }
            TextButton(onClick = { save() }) { T("Sichern", size = 15f, color = p.brand, weight = FontWeight.SemiBold) }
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
                    Switch(
                        checked = d.allDay,
                        onCheckedChange = { d = d.copy(allDay = it) },
                        colors = SwitchDefaults.colors(checkedTrackColor = p.brand, checkedThumbColor = Color.White),
                    )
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
                Box {
                    ChoiceRow("Wiederholen", repeatChoices.firstOrNull { it.first == d.repeat }?.second ?: "Eigene Regel") { repeatMenu = true }
                    DropdownMenu(expanded = repeatMenu, onDismissRequest = { repeatMenu = false }, containerColor = p.card) {
                        for ((rule, label) in repeatChoices) {
                            DropdownMenuItem(text = { T(label, size = 15f) }, onClick = { repeatMenu = false; d = d.copy(repeat = rule) })
                        }
                    }
                }
                if (calendars.size > 1) {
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

    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            containerColor = p.card,
            title = { T("Termin löschen?", size = 19f, weight = FontWeight.SemiBold) },
            text = { T(if (d.repeat != RepeatRule.NONE) "Das löscht die ganze Serie." else "„${d.title}“ verschwindet aus dem Kalender.", size = 14.5f, color = p.text2) },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = false
                    scope.launch {
                        Core.call { it.deleteEvent(d.id) }.onSuccess {
                            model.calendarChanged()
                            model.back()
                            model.toast("Termin gelöscht")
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
