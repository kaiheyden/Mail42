package de.klug.mail42

import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import de.klug.mail42.core.WorkState
import de.klug.mail42.core.Account
import de.klug.mail42.core.AppSettings
import de.klug.mail42.core.Draft
import de.klug.mail42.core.CalendarEvent
import de.klug.mail42.core.EventDraft
import de.klug.mail42.core.Reminder
import de.klug.mail42.core.HomeScreen
import de.klug.mail42.core.MessageRow
import de.klug.mail42.core.MoveOutcome
import de.klug.mail42.core.SidebarSection
import de.klug.mail42.core.ThemeMode
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Die Ansichten der App. Es gibt nur ein Fenster; „Zurück“ geht eine Ansicht zurück. */
sealed interface Screen {
    data object Intro : Screen
    data object Welcome : Screen
    data object Home : Screen
    data object Mail : Screen
    data class Reader(val id: Long) : Screen
    data class Compose(val draft: Draft) : Screen
    data object Settings : Screen
    /** Postausgang: was noch nicht verschickt ist (geplant oder beim Senden gescheitert). */
    data object Outbox : Screen
    /** „Geplant“: Mails mit „Später senden“, eigener Bereich (Kai 30.12.2026). */
    data object Planned : Screen
    data object AddAccount : Screen
    /** Kai 14.12.2026: Konto bearbeiten (Name in Mail42, Absendername, Server). */
    data class EditAccount(val id: Long) : Screen
    data object Game : Screen
    data object Calendar : Screen
    data object BigThought : Screen
    /** Nur für Bildschirmfotos: die Widgets. */
    data object WidgetPreview : Screen
    /** Anhänge in Alltagssprache finden („letzte Rechnung von PayPal“). */
    data object Attachments : Screen
    /** hintMessage: Der Termin kommt aus der Terminfrage dieser Mail; nach dem Sichern wird sie ausgeblendet. */
    data class Event(val draft: EventDraft, val hintMessage: Long = 0) : Screen
    /** „Mails mit KI aufräumen“; Zeitraum 0/0 = erst fragen. */
    data class Cleanup(val from: Long = 0, val to: Long = 0) : Screen
    /** Kontakte: Liste, Suche, ansehen und bearbeiten. */
    data object Contacts : Screen
    /** Regeln für neue Mails; fromMessage ≠ 0 öffnet gleich eine neue Regel mit dem Absender dieser Mail. */
    data class Rules(val fromMessage: Long = 0) : Screen
    /** Anhänge automatisch ablegen (Google Drive, Ordner auf dem Telefon). */
    data object Filing : Screen
}

enum class CalendarMode { MONTH, WEEK, DAY }

/** Kurze Meldung unten am Rand, wahlweise mit „Rückgängig“. */
class Toast(val text: String, val action: String? = null, val onAction: (() -> Unit)? = null)

/**
 * Filter über der Liste. ALL ist der Fokus-Posteingang (ohne Newsletter und Werbung, sobald es welche gibt),
 * EVERYTHING zeigt wirklich alles, OTHER nur Newsletter und Werbung (wie auf dem Mac).
 */
enum class ListFilter(val title: String) { EVERYTHING("Alle"), ALL("Fokus"), OTHER("Sonstige"), UNREAD("Ungelesen"), IMPORTANT("Wichtig"), TO_ME("An mich"), FLAGGED("Markiert"), ATTACHMENTS("Mit Anhang"), PINNED("Angeheftet") }

/** Startoptionen für Tests und Bildschirmfotos (siehe .github/workflows/android.yml). */
data class LaunchOptions(
    val demo: Boolean = false,
    val view: String = "",
    val theme: String = "",
    /** Nur für Bildschirmfotos: Dichte der Liste („compact“, „medium“). */
    val density: String = "",
    /** Nur für Bildschirmfotos: „serious“ schaltet den Seriösen Modus ein. */
    val funMode: String = "",
    val noIntro: Boolean = false,
)

private const val FIRST_PAGE = 300
private const val MAX_LIST = 5000

class AppModel : ViewModel() {
    // ---------------------------------------------------------------- Zustand

    val stack = mutableStateListOf<Screen>()
    val screen: Screen? get() = stack.lastOrNull()

    var settings by mutableStateOf<AppSettings?>(null)
        private set
    var accounts by mutableStateOf<List<Account>>(emptyList())
        private set
    var home by mutableStateOf<HomeScreen?>(null)
        private set
    var sidebar by mutableStateOf<List<SidebarSection>>(emptyList())
        private set

    var mailboxKey by mutableStateOf("all-inboxes")
        private set
    var mailboxTitle by mutableStateOf("Eingang")
        private set
    private var allRows by mutableStateOf<List<MessageRow>>(emptyList())
    // Kai 06.12.2026 (wie Outlook): nur die Reiter „Fokus“ und „Sonstige“; man landet immer auf „Fokus“.
    // Ohne Newsletter im Ordner zeigt „Fokus“ einfach alles.
    var filter by mutableStateOf(ListFilter.ALL)

    /** Reiter „Fokus“ und „Sonstige“ lassen sich ausblenden (Kai 13.12.2026: außer „Alle“ alles abwählbar). */
    var showFocusTab by mutableStateOf(true)
        private set
    var showOtherTab by mutableStateOf(true)
        private set

    /** Wohin die Liste beim Öffnen springt: Fokus, oder „Alle“, wenn Fokus ausgeblendet ist. */
    val defaultFilter: ListFilter get() = if (showFocusTab) ListFilter.ALL else ListFilter.EVERYTHING

    fun setFocusTabs(focus: Boolean, other: Boolean) {
        showFocusTab = focus
        showOtherTab = other
        if ((!focus && filter == ListFilter.ALL) || (!other && filter == ListFilter.OTHER)) filter = defaultFilter
        viewModelScope.launch {
            Core.quiet("Filter") { it.setUiState("tab_focus", if (focus) "1" else "0"); it.setUiState("tab_other", if (other) "1" else "0") }
        }
    }
    var search by mutableStateOf("")
        private set
    var loadingList by mutableStateOf(false)
        private set

    /** Zeilen, die gerade gelöscht oder verschoben wurden und bis zur Bestätigung durch den Kern verschwinden. */
    private val hidden = mutableStateListOf<Long>()

    /** Kai 12.12.2026: Ein Konto hat eigene Adressen gewählt (Familienpostfach), dann gibt es den Reiter „An mich“. */
    var hasMine by mutableStateOf(false)

    /** Newsletter und Werbung im geöffneten Ordner (für „Sonstige“). */
    /**
     * Kai 13.12.2026: „Animationen aus (für ältere Geräte)“ in Pro › Aussehen. Schaltet sich auch ein, wenn am
     * Telefon die Animationen ausgeschaltet sind (Entwickleroptionen / Bedienungshilfen).
     */
    private var animOffChoice by mutableStateOf(false)
    val systemAnimOff: Boolean by lazy {
        runCatching { android.provider.Settings.Global.getFloat(Mail42App.app.contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }.getOrDefault(false)
    }
    val animOff: Boolean get() = animOffChoice || systemAnimOff
    fun changeAnimOff(on: Boolean) {
        animOffChoice = on
        Motion.off = animOff
        viewModelScope.launch { Core.quiet("Animationen") { it.setUiState("anim_off", if (on) "1" else "0") } }
    }

    /** Filter, die Kai als feste Reiter angeheftet hat (Kai 13.12.2026), z. B. „unread“. */
    var tabPins by mutableStateOf<List<String>>(emptyList())
        private set
    /** Reiter „Angeheftet“ fest eingeblendet: angeheftete Mails verschwinden dann aus „Alle“ und „Fokus“. */
    val pinnedApart: Boolean get() = "f:PINNED" in tabPins
    fun toggleTabPin(id: String) {
        tabPins = if (id in tabPins) tabPins - id else tabPins + id
        val v = tabPins.joinToString(",")
        viewModelScope.launch { Core.quiet("Reiter") { it.setUiState("tab_pins", v) } }
    }

    /** Termine von morgen, solange Kai sie noch nicht angesehen hat (Funke pulsiert im Kopf). */
    var tomorrow by mutableStateOf<de.klug.mail42.core.AgendaDay?>(null)
        private set
    fun refreshTomorrow() {
        viewModelScope.launch {
            val key = java.time.LocalDate.now().plusDays(1).toString()
            val seen = Core.call { it.uiState("tomorrow_seen") }.getOrDefault("")
            tomorrow = if (seen == key) null else Core.call { it.calendarAgenda(2u) }.getOrDefault(emptyList())
                .firstOrNull { it.dateKey == key && it.events.isNotEmpty() }
        }
    }
    fun tomorrowSeen() {
        val key = tomorrow?.dateKey ?: return
        tomorrow = null
        viewModelScope.launch { Core.quiet("Termine") { it.setUiState("tomorrow_seen", key) } }
    }

    /** Mails im Reiter „Fokus“ (für die Zahl in Klammern, Kai 13.12.2026). */
    val focusCount: Int get() {
        val c = listCounts
        if (listComplete || c == null) return allRows.count { !(it.bulk && !it.pinned) && it.id !in hidden && !(pinnedApart && it.pinned) }
        // Nur ein Teil geladen: Zahlen vom Kern, minus was gerade ausgeblendet ist (gelöscht, verschoben).
        val gone = allRows.count { it.id in hidden && !(it.bulk && !it.pinned) && !(pinnedApart && it.pinned) }
        return (c.total.toInt() - c.bulk.toInt() - (if (pinnedApart) c.pinned.toInt() else 0) - gone).coerceAtLeast(0)
    }
    val otherCount: Int get() {
        val c = listCounts
        if (listComplete || c == null) return allRows.count { it.bulk && !it.pinned && it.id !in hidden }
        return (c.bulk.toInt() - allRows.count { it.bulk && !it.pinned && it.id in hidden }).coerceAtLeast(0)
    }

    /**
     * Tempo (Kai 17.12.2026): Lange Ordner kommen in Teilen. Erst die neuesten 300 Mails, beim Scrollen ans
     * Ende mehr (900, 2700, 5000). Das spart Speicher und Akku, und Auffrischen nach Löschen oder Verschieben
     * lädt nur, was schon geladen war.
     */
    private var listLimit = FIRST_PAGE
    /** Zahlen der ganzen Liste (für „Fokus (N)“ und „Sonstige (N)“), solange nur ein Teil geladen ist. */
    private var listCounts by mutableStateOf<de.klug.mail42.core.ListCounts?>(null)
    private var loadedLimit by mutableStateOf(5000)
    /** Ob die ganze Liste geladen ist (dann zählt die App selbst). */
    val listComplete: Boolean get() = loadedLimit >= MAX_LIST || allRows.size < loadedLimit
    private var loadingMore = false

    /** Die Liste ist ans Ende gescrollt: den nächsten Teil laden. */
    fun loadMore() {
        if (listComplete || loadingMore) return
        loadingMore = true
        listLimit = (loadedLimit * 3).coerceAtMost(MAX_LIST)
        viewModelScope.launch { loadRows(); loadingMore = false }
    }

    /**
     * Die sichtbaren Zeilen. Einmal berechnet und gemerkt, bis sich Ordner, Filter oder ausgeblendete
     * Zeilen ändern: Vorher lief das Filtern und Sortieren von bis zu 1000 Mails bei jedem Zugriff,
     * auch mitten im Scrollen.
     */
    val rows: List<MessageRow> get() = rowsState.value
    private val rowsState = androidx.compose.runtime.derivedStateOf { computeRows() }

    private fun computeRows(): List<MessageRow> {
            val other = otherCount
            val chosen = chip
            val everywhere = searchEverywhere && search.isNotBlank()
            val f = if (chosen != null || everywhere) ListFilter.EVERYTHING else if (other == 0 && filter == ListFilter.OTHER) ListFilter.ALL else filter
            // Kai 14.12.2026: Ist der Reiter „Angeheftet“ fest eingeblendet, stehen angeheftete Mails nur dort.
            val apart = pinnedApart && !everywhere
            val list = allRows.filter { r ->
            r.id !in hidden && (chosen == null || chosen in r.chips) && when (f) {
                ListFilter.EVERYTHING -> !(apart && r.pinned)
                // Angeheftete Mails stehen immer im Fokus, nie unter „Sonstige“ (Kai 13.12.2026: 11 am Mac, 9 auf Android).
                ListFilter.ALL -> (other == 0 || !r.bulk || r.pinned) && !(apart && r.pinned)
                ListFilter.OTHER -> r.bulk && !r.pinned
                ListFilter.PINNED -> r.pinned
                ListFilter.UNREAD -> r.unread
                ListFilter.IMPORTANT -> r.important
                ListFilter.TO_ME -> r.toMe
                ListFilter.FLAGGED -> r.flagged || r.pinned
                ListFilter.ATTACHMENTS -> r.hasAttachments
            }
            }
            // Sortieren über den Knopf neben der Lupe (Kai 12.12.2026, wie am Mac, UiState „sort“).
            if (sort != "newest") {
                val c = java.text.Collator.getInstance(java.util.Locale.GERMAN)
                val plain = { t: String -> t.replace(Regex("^((re|aw|wg|fw|fwd)\\s*:\\s*)+", RegexOption.IGNORE_CASE), "") }
                val ordered = when (sort) {
                    "oldest" -> list.sortedBy { it.timestamp }.map { it.copy(section = if (it.pinned) it.section else dateGroup(it.timestamp)) }
                    "sender" -> list.sortedWith(compareBy<MessageRow, String>(c) { it.sender }.thenByDescending { it.timestamp }).map { it.copy(section = it.sender) }
                    else -> list.sortedWith(compareBy<MessageRow, String>(c) { plain(it.subject) }.thenByDescending { it.timestamp }).map { it.copy(section = "") }
                }
                if (ordered.none { it.pinned }) return ordered
                return ordered.filter { it.pinned }.map { it.copy(section = "Angeheftet") } + ordered.filter { !it.pinned }
            }
            // „Fokus“ und „Sonstige“ behalten die Bereiche des Kerns („Wichtig“ mit den markierten Mails oben,
            // wie am iPhone, Kai 12.12.2026). „Alle“, „Ungelesen“ und „Wichtig“ zeigen jede Mail schlicht nach Datum.
            val tabs = f == ListFilter.ALL || f == ListFilter.OTHER
            val sorted = if (tabs || list.none { it.section in focusSections }) list
            else list.sortedByDescending { it.timestamp }.map { it.copy(section = if (it.pinned) it.section else dateGroup(it.timestamp)) }
            // Nach Wochen (Kai): leise Überschriften, ältere Wochen lassen sich einklappen. Nicht in Fokus/Sonstige.
            val weekly = if (weekGroups && !(tabs && list.any { it.section in focusSections }) && mailboxKey != "smart:snoozed")
                sorted.sortedByDescending { it.timestamp }.map { if (it.pinned) it else it.copy(section = weekSection(it.timestamp)) }
            else sorted
            // Angeheftete Mails bleiben oben, in jeder Ansicht (der Kern sortiert sie schon nach vorn).
            if (weekly.none { it.pinned }) return weekly
            return weekly.filter { it.pinned }.map { it.copy(section = "Angeheftet") } + weekly.filter { !it.pinned }
    }

    /** „W:2026-48|Diese Woche“: Schlüssel der Woche (ISO) und die leise Überschrift dazu. */
    private fun weekSection(ts: Long): String {
        val zone = java.time.ZoneId.systemDefault()
        val day = java.time.Instant.ofEpochSecond(ts).atZone(zone).toLocalDate()
        val wf = java.time.temporal.WeekFields.ISO
        val monday = day.with(java.time.DayOfWeek.MONDAY)
        val thisMonday = java.time.LocalDate.now(zone).with(java.time.DayOfWeek.MONDAY)
        val key = "${day.get(wf.weekBasedYear())}-${day.get(wf.weekOfWeekBasedYear())}"
        val weeksAgo = java.time.temporal.ChronoUnit.WEEKS.between(monday, thisMonday)
        val label = when {
            weeksAgo <= 0L -> "Diese Woche"
            weeksAgo == 1L -> "Letzte Woche"
            else -> {
                val sunday = monday.plusDays(6)
                val m = java.time.format.DateTimeFormatter.ofPattern("d. MMM", java.util.Locale.GERMAN)
                val from = if (monday.month == sunday.month) "${monday.dayOfMonth}." else monday.format(m)
                "KW ${day.get(wf.weekOfWeekBasedYear())} · $from–${sunday.format(m)}" +
                    if (monday.year != java.time.LocalDate.now(zone).year) " ${monday.year}" else ""
            }
        }
        return "W:$key|$label"
    }

    /** Sortierung der Liste: newest, oldest, sender, subject (UiState „sort“, wie am Mac). */
    var sort by mutableStateOf("newest")
        private set

    fun changeSort(value: String) {
        sort = value
        viewModelScope.launch {
            Core.quiet("Sortierung") { it.setUiState("sort", value) }
            // Anders als „Neueste“ sortiert die App selbst und braucht dafür alle Mails der Liste.
            if (value != "newest" && !listComplete) loadRows()
        }
    }

    /** Mailliste nach Wochen gruppieren (UiState „week_groups“, Standard an). */
    var weekGroups by mutableStateOf(true)
        private set

    /** Kai 12.12.2026: „Konten“ in der Seitenleiste einklappbar, damit unten mehr Platz für die Termine bleibt. */
    var accountsClosed by mutableStateOf(false)
        private set

    fun toggleAccountsClosed() {
        accountsClosed = !accountsClosed
        val v = if (accountsClosed) "1" else "0"
        viewModelScope.launch { Core.quiet("Leiste") { it.setUiState("sidebar_accounts_closed", v) } }
    }

    fun changeWeekGroups(on: Boolean) {
        weekGroups = on
        viewModelScope.launch { Core.quiet("Wochen") { it.setUiState("week_groups", if (on) "1" else "0") } }
    }

    /** Eingeklappte Wochen (Schlüssel wie „2026-47“), gemerkt in UiState „weeks_closed“. */
    val closedWeeks = androidx.compose.runtime.mutableStateListOf<String>()

    fun toggleWeek(key: String) {
        if (key in closedWeeks) closedWeeks.remove(key) else closedWeeks.add(key)
        val v = closedWeeks.takeLast(60).joinToString(",")
        viewModelScope.launch { Core.quiet("Wochen") { it.setUiState("weeks_closed", v) } }
    }

    private val focusSections = setOf("Wichtig", "Newsletter und Werbung", "Braucht dich", "Alles andere")

    /** Wie format::date_group im Kern. */
    private fun dateGroup(ts: Long): String {
        val zone = java.time.ZoneId.systemDefault()
        val day = java.time.Instant.ofEpochSecond(ts).atZone(zone).toLocalDate()
        val days = java.time.temporal.ChronoUnit.DAYS.between(day, java.time.LocalDate.now(zone))
        return when {
            days <= 0 -> "Heute"
            days == 1L -> "Gestern"
            days <= 6 -> "Diese Woche"
            else -> "Früher"
        }
    }

    /** Mehrfachauswahl: leer = keine Auswahl. */
    val selection = mutableStateListOf<Long>()

    /** Mails, für die gerade „Bearbeitung und Kategorie“ offen ist. */
    var teamDialog by mutableStateOf<List<Long>?>(null)
    /** Markier-Modus ohne markierte Mail („Auswählen“ oben), wie auf dem Mac. */
    var marking by mutableStateOf(false)
    val selecting: Boolean get() = marking || selection.isNotEmpty()

    fun endSelection() {
        selection.clear()
        marking = false
    }

    var syncing by mutableStateOf(false)
        private set
    var status by mutableStateOf("")
        private set

    private val _toasts = MutableSharedFlow<Toast>(extraBufferCapacity = 8)
    val toasts = _toasts.asSharedFlow()

    var options = LaunchOptions()
        private set
    private var started = false
    private var loops: Job? = null
    private var lastSync = 0L

    // ---------------------------------------------------------------- Start

    fun start(options: LaunchOptions) {
        if (started) return
        started = true
        this.options = options
        viewModelScope.launch {
            Core.call { e ->
                if (options.demo && e.accounts().isEmpty()) e.addDemoAccount()
                if (options.funMode == "serious") e.setUiState("fun_mode", "0")
                playful = runCatching { e.uiState("fun_mode") }.getOrDefault("") != "0"
                animOffChoice = runCatching { e.uiState("anim_off") }.getOrDefault("") == "1"
                Motion.off = animOff
                tabPins = runCatching { e.uiState("tab_pins") }.getOrDefault("").split(',').filter { it.isNotBlank() }
                showAccountName = runCatching { e.uiState("header_name") }.getOrDefault("") == "1"
                showAddresses = runCatching { e.uiState("header_addresses") }.getOrDefault("") == "1"
                chatView = runCatching { e.uiState("chat_view") }.getOrDefault("") == "1"
                settingsDark = runCatching { e.uiState("settings_dark") }.getOrDefault("") == "1"
                briefing = runCatching { e.uiState("briefing") }.getOrDefault("") != "0"
                pushAlways = runCatching { e.uiState("push_always") }.getOrDefault("") != "0"
                swipeRight = runCatching { e.uiState("swipe_right") }.getOrDefault("").ifEmpty { "archive" }
                swipeLeft = runCatching { e.uiState("swipe_left") }.getOrDefault("").ifEmpty { "delete" }
                previewLines = if (runCatching { e.uiState("preview_lines") }.getOrDefault("") == "2") 2 else 1
                chips = e.listChips()
                aiTidy = runCatching { e.uiState("ai_tidy") }.getOrDefault("") != "0"
                weekGroups = runCatching { e.uiState("week_groups") }.getOrDefault("") != "0"
                accountsClosed = runCatching { e.uiState("sidebar_accounts_closed") }.getOrDefault("") == "1"
                sort = runCatching { e.uiState("sort") }.getOrDefault("").ifEmpty { "newest" }
                sideChoice = runCatching { e.uiState("tablet_sidebar") }.getOrDefault("").takeIf { it.isNotEmpty() }
                runCatching { e.uiState("tablet_list_width") }.getOrDefault("").toFloatOrNull()?.let { listWidth = it }
                readerBelow = runCatching { e.uiState("reader_below") }.getOrDefault("") == "1"
                rowLines = runCatching { e.uiState("row_lines") }.getOrDefault("").toIntOrNull()?.coerceIn(0, 2) ?: 0
                runCatching { e.uiState("list_height") }.getOrDefault("").toFloatOrNull()?.let { listHeight = it }
                runCatching { e.uiState("list_columns") }.getOrDefault("").takeIf { it.isNotEmpty() }?.let { v ->
                    listColumns = v.split(',').filter { it.isNotBlank() && it != "-" && COLUMN_CHOICES.any { c -> c.first == it } }
                }
                runCatching { e.uiState("list_column_widths") }.getOrDefault("").split(',').forEach { pair ->
                    val kv = pair.split(':')
                    if (kv.size == 2) kv[1].toFloatOrNull()?.let { columnWidths[kv[0]] = it }
                }
                bugAddress = runCatching { e.uiState("bug_address") }.getOrDefault("")
                showFocusTab = runCatching { e.uiState("tab_focus") }.getOrDefault("") != "0"
                showOtherTab = runCatching { e.uiState("tab_other") }.getOrDefault("") != "0"
                if (!showFocusTab && filter == ListFilter.ALL) filter = ListFilter.EVERYTHING
                aiList = runCatching { e.uiState("ai_list") }.getOrDefault("") != "0"
                closedWeeks.addAll(runCatching { e.uiState("weeks_closed") }.getOrDefault("").split(',').filter { it.isNotBlank() })
                when (options.density) {
                    "compact" -> e.saveSettings(e.settings().copy(density = de.klug.mail42.core.Density.COMPACT))
                    "medium" -> e.saveSettings(e.settings().copy(density = de.klug.mail42.core.Density.MEDIUM))
                }
                when (options.theme) {
                    "dark" -> e.saveSettings(e.settings().copy(themeMode = ThemeMode.DARK))
                    "light" -> e.saveSettings(e.settings().copy(themeMode = ThemeMode.LIGHT))
                    else -> {}
                }
            }
            reloadSettings()
            refreshNow()
            val s = settings
            val first: Screen = when {
                accounts.isEmpty() -> Screen.Welcome
                s?.startOnHome != false -> Screen.Home
                else -> Screen.Mail
            }
            stack.clear()
            if (s?.showIntro != false && !options.noIntro && options.view.isEmpty()) {
                stack.add(first)
                stack.add(Screen.Intro)
            } else {
                stack.add(first)
            }
            aiAuto = Core.call { it.aiAuto() }.getOrDefault(false)
            senderLogos = Core.call { it.uiState("sender_logos") }.getOrDefault("") == "1"
            voiceOn = Core.call { it.uiState("bt_voice") }.getOrDefault("") == "1"
            if (accounts.isNotEmpty()) applyView(options.view)
            ready = true
            pendingWidget?.let { pendingWidget = null; widgetAction(it) }
            startLoops()
        }
    }

    private var ready = false
    private var pendingWidget: String? = null

    /** Ein Tipp auf ein Widget des Startbildschirms (siehe Widgets in MailWidget.kt). */
    fun widgetAction(action: String) {
        if (!ready) { pendingWidget = action; return }
        if (accounts.isEmpty()) return
        // Vom Startbildschirm aus immer von der Startseite her: Zurück führt dorthin.
        while (stack.size > 1) stack.removeAt(stack.lastIndex)
        when {
            action == "inbox" -> go(Screen.Mail)
            action == "compose" -> newMail()
            action == "bigthought" -> openBigThought(null)
            action == "calendar" -> go(Screen.Calendar)
            action == "new-event" -> { go(Screen.Calendar); newEvent(0L) }
            action.startsWith("message:") -> action.removePrefix("message:").toLongOrNull()?.let {
                go(Screen.Mail)
                go(Screen.Reader(it))
            }
        }
    }

    /** Springt für Bildschirmfotos direkt in eine Ansicht. */
    private suspend fun applyView(view: String) {
        when (view) {
            "list", "selection", "message", "compose", "unten" -> {
                if (view == "unten") readerBelow = true
                stack.add(Screen.Mail)
                val first = rows.firstOrNull()
                if (view == "selection" && first != null) {
                    selection.add(first.id)
                    rows.getOrNull(2)?.let { selection.add(it.id) }
                }
                if ((view == "message" || view == "unten") && first != null) stack.add(Screen.Reader(first.id))
                if (view == "compose") newMail()
            }
            // Bildschirmfoto: Empfänger als Namens-Chips, die Formatierungsleiste unten.
            "schreiben-an" -> { stack.add(Screen.Mail); newMail("Anna Schmidt <anna@example.com>, Markus Becker <m.becker@example.com>, info@example.com, ") }
            "postausgang" -> { stack.add(Screen.Mail); stack.add(Screen.Outbox) }
            "office" -> {
                stack.add(Screen.Mail)
                val csv = "Objekt;Anlage;Letzte Wartung;Nächste Wartung;Kosten\nLagerhalle Süd;Videoüberwachung;12.03.2026;12.03.2027;480,00\nBüro Nord;Alarmanlage;02.06.2026;02.06.2027;320,50\nKita Neubau;Brandmelder;—;15.01.2027;890,00\n"
                officeDemo = Core.call { it.officeHtmlBytes("Wartungsplan.csv", csv.toByteArray(), false) }.getOrNull()
            }
            "offline" -> { stack.add(Screen.Mail); offlineLine = "Klug: Server nicht erreichbar seit 10:05" }
            "striche" -> { stack.add(Screen.Mail); rowLines = 2 }
            "rollen" -> {
                // Zum Messen des Rollens eine lange Liste: 300 Entwürfe im Demo-Postfach.
                Core.call { e ->
                    val acc = e.accounts().first().id
                    val names = listOf("Anna Schmidt", "Markus Becker", "Elektro Süd", "Julia Hoffmann", "Thomas Weber", "Steuerbüro Lindner")
                    for (i in 1..300) {
                        val d = e.newDraft(acc)
                        e.saveDraft(d.copy(to = "${names[i % names.size]} <t$i@mail42.example>", subject = "Testmail $i zum Rollen",
                            body = "Hallo, das ist die Testmail Nummer $i mit etwas Vorschautext, damit die Zeile wie echt aussieht."))
                    }
                }
                stack.add(Screen.Mail)
                openMailbox("all-drafts", remember = false)
            }
            "meldung" -> { stack.add(Screen.Mail); notifyNew(Mail42App.app, rows.take(2)) }
            "antwort" -> {
                // Bildschirmfoto: Antwort mit ganzem Verlauf darunter (Kai 14.12.2026).
                stack.add(Screen.Mail)
                viewModelScope.launch { kotlinx.coroutines.delay(1500); rows.firstOrNull()?.let { reply(it.id, false) } }
            }
            "ki-mails" -> {
                // Bildschirmfoto/Fehlersuche: KI an, Startseite, dann wie Kai zu den Mails.
                Core.call { e -> e.saveSettings(e.settings().copy(aiEnabled = true)) }
                settings = Core.call { it.settings() }.getOrNull() ?: settings
                refreshCleanup()
                viewModelScope.launch { kotlinx.coroutines.delay(3000); go(Screen.Mail) }
            }
            "aufraeumen", "aufraeumen-start", "aufraeumen-denken" -> {
                // Bildschirmfoto: Aufräumen mit Beispielvorschlägen (Beispielkonto, ohne echte KI).
                Core.call { e -> e.saveSettings(e.settings().copy(aiEnabled = true)) }
                settings = Core.call { it.settings() }.getOrNull() ?: settings
                aiReady = true
                stack.add(Screen.Mail)
                val now = System.currentTimeMillis() / 1000
                stack.add(if (view == "aufraeumen") Screen.Cleanup(1, now + 86_400L * 400) else Screen.Cleanup(0, 0))
            }
            "liste-ki" -> {
                // Bildschirmfoto: Liste mit KI-Zeilen (Beispielkonto, ohne echte KI).
                Core.call { e -> e.saveSettings(e.settings().copy(aiEnabled = true)) }
                settings = Core.call { it.settings() }.getOrNull() ?: settings
                stack.add(Screen.Mail)
                loadAiLines()
            }
            "aufbereitet" -> {
                // Bildschirmfoto: KI an (Beispielkonto antwortet ohne echte KI), Mail aufbereitet.
                Core.call { e -> e.saveSettings(e.settings().copy(aiEnabled = true)) }
                settings = Core.call { it.settings() }.getOrNull() ?: settings
                stack.add(Screen.Mail)
                rows.getOrNull(1)?.let { stack.add(Screen.Reader(it.id)) }
            }
            "team" -> {
                // Beispiel für gemeinsame Postfächer: eine Mail in Arbeit, eine erledigt, Auswahl offen.
                stack.add(Screen.Mail)
                rows.getOrNull(0)?.let { r -> Core.quiet("Beispiel") { it.setWorkState(listOf(r.id), WorkState.IN_PROGRESS) } }
                rows.getOrNull(2)?.let { r -> Core.quiet("Beispiel") { it.setWorkState(listOf(r.id), WorkState.DONE) } }
                refreshNow()
                rows.getOrNull(1)?.let { teamDialog = listOf(it.id) }
            }
            "settings" -> stack.add(Screen.Settings)
            // Bildschirmfotos: Anhänge ablegen (Beispielkonto, Ziel ein Ordner in der App) und die Liste mit den Wolken.
            "ablage" -> { stack.add(Screen.Settings); stack.add(Screen.Filing); demoFiling() }
            "ablage-liste" -> { stack.add(Screen.Mail); demoFiling() }
            // Bildschirmfoto (Kai 14.12.2026): „Ungelesen“ angeheftet, danach auf „Markiert“ gewechselt.
            // „Ungelesen“ muss als fester Reiter stehen bleiben, „Markiert ×“ zeigt die Nadel zum Anheften.
            "reiter" -> {
                stack.add(Screen.Mail)
                viewModelScope.launch {
                    kotlinx.coroutines.delay(1500)
                    if ("f:UNREAD" !in tabPins) toggleTabPin("f:UNREAD")
                    chip = null; filter = ListFilter.UNREAD
                    kotlinx.coroutines.delay(300)
                    filter = ListFilter.FLAGGED
                }
            }
            "konto-bearbeiten" -> { stack.add(Screen.Settings); accounts.firstOrNull()?.let { stack.add(Screen.EditAccount(it.id)) } }
            "filter" -> { stack.add(Screen.Mail); chipEditor = true } // Bildschirmfoto: Filter oben bestimmen
            "settings-open" -> { settingsOpen = "Mails"; stack.add(Screen.Settings) } // Bildschirmfoto: ein Bereich aufgeklappt
            "calendar" -> stack.add(Screen.Calendar)
            "syncing" -> { stack.add(Screen.Mail); syncing = true } // Bildschirmfoto: die 42 glüht beim Abholen
            "drawer" -> stack.add(Screen.Mail) // die Liste öffnet dann die Seitenleiste
            "kopf-offen" -> stack.add(Screen.Mail) // die Liste zeigt dann den aufgeklappten Streifen
            "kacheln" -> stack.add(Screen.Home) // Startseite im Bearbeiten der Kacheln
            "angeheftet" -> {
                // Bildschirmfoto: zwei angeheftete Mails stehen oben.
                stack.add(Screen.Mail)
                val ids = listOfNotNull(rows.getOrNull(3)?.id, rows.getOrNull(5)?.id)
                Core.quiet("Beispiel") { it.setPinned(ids, true) }
                refreshNow()
            }
            "suche", "suche-ki" -> {
                // Bildschirmfoto: Suche „Überall“, beim zweiten mit dem Ergebnis von „Mit KI suchen“.
                stack.add(Screen.Mail)
                updateSearch("Rechnung")
                if (view == "suche-ki") { delay(600); aiSearch() }
            }
            "anhang-suche" -> { stack.add(Screen.Mail); stack.add(Screen.Attachments) }
            "kontakte", "kontakt" -> {
                // Bildschirmfoto: die Kontakte des Beispielkontos.
                stack.add(Screen.Mail); stack.add(Screen.Contacts)
            }
            "regeln", "regel" -> {
                // Bildschirmfoto: eine Regel „amazon.de → Ordner“ im Beispielkonto.
                val account = accounts.firstOrNull()?.id ?: 0L
                val folder = Core.call { e -> e.sidebar() }.getOrNull()?.filter { it.accountId == account }?.flatMap { it.items }?.firstOrNull { it.key.startsWith("folder:") && it.icon == de.klug.mail42.core.SidebarIcon.ARCHIVE }?.key ?: ""
                Core.quiet("Beispiel") {
                    it.saveMailRule(de.klug.mail42.core.MailRule(0, "", true, account, "amazon.de, ebay.de", "", "",
                        if (folder.isEmpty()) de.klug.mail42.core.RuleAction.FLAG else de.klug.mail42.core.RuleAction.MOVE, folder, "", true, 0))
                }
                stack.add(Screen.Settings); stack.add(Screen.Rules())
            }
            "verlauf", "verlauf-offen", "chat" -> {
                // Bildschirmfoto: eine Antwortkette in der aufgeräumten Ansicht oder als Chat.
                chatView = view == "chat"
                stack.add(Screen.Mail)
                val hit = rows.firstOrNull { r -> Core.call { it.messageDetail(r.id, false, false) }.getOrNull()?.cleanDocument?.isNotEmpty() == true }
                hit?.let { stack.add(Screen.Reader(it.id)) }
            }
            "pdf", "anhaenge" -> {
                // Bildschirmfoto: eine Mail mit PDF, der Betrachter öffnet sich dann von selbst.
                stack.add(Screen.Mail)
                val hit = rows.firstOrNull { r -> Core.call { it.messageDetail(r.id, false, false) }.getOrNull()?.attachments?.any { a -> isPdf(a.mimeType, a.name) } == true }
                hit?.let { stack.add(Screen.Reader(it.id)) }
            }
            "hint", "hint-kalender" -> {
                // Eine Mail, in der Mail42 einen Termin erkannt hat.
                stack.add(Screen.Mail)
                val hit = rows.firstOrNull { r -> Core.call { it.messageDetail(r.id, false, false) }.getOrNull()?.eventHint != null }
                hit?.let { stack.add(Screen.Reader(it.id)) }
            }
            "week", "day" -> { calendarMode = if (view == "week") CalendarMode.WEEK else CalendarMode.DAY; stack.add(Screen.Calendar) }
            "reminder" -> {
                stack.add(Screen.Calendar)
                reminders = listOf(
                    Reminder(
                        eventId = 0, start = 0, title = "Wartung Brandmeldeanlage",
                        whenLabel = "Freitag, 4. Dezember 2026, 08:00–10:00", location = "Rathaus, Technikraum",
                        color = "#3B82F6", distance = "in 15 Minuten",
                    ),
                )
            }
            "event" -> {
                stack.add(Screen.Calendar)
                Core.call { it.newEvent(0L) }.onSuccess { d ->
                    stack.add(
                        Screen.Event(
                            d.copy(
                                title = "Termin beim Kunden", location = "Bad Vilbel",
                                attendees = listOf(
                                    de.klug.mail42.core.Attendee("Anna Schmidt", "anna@example.com", "accepted", "Zugesagt"),
                                    de.klug.mail42.core.Attendee("", "technik@example.com", "", ""),
                                ),
                            ),
                        ),
                    )
                }
            }
            "game", "spiel-boss", "spiel-wahnsinn" -> stack.add(Screen.Game)
            "bigthought" -> stack.add(Screen.BigThought)
            "widgets" -> stack.add(Screen.WidgetPreview)
            "intro" -> stack.add(Screen.Intro)
            "account" -> stack.add(Screen.AddAccount)
            "welcome" -> { stack.clear(); stack.add(Screen.Welcome) }
        }
    }

    private fun startLoops() {
        loops?.cancel()
        loops = viewModelScope.launch {
            // Verschickt, was fällig ist (auch „Senden rückgängig“ läuft darüber ab).
            launch {
                while (isActive) {
                    delay(2000)
                    if (accounts.isNotEmpty()) sendDue()
                }
            }
            launch {
                while (isActive) {
                    checkReminders()
                    delay(30_000)
                }
            }
            // Anhänge ablegen: Warteschlange (z. B. nach einer Zeit ohne Netz) alle paar Minuten abarbeiten.
            launch {
                delay(8_000)
                while (isActive) {
                    if (accounts.isNotEmpty()) runFiling()
                    delay(4 * 60_000)
                }
            }
            // Holt regelmäßig neue Mails, solange die App offen ist.
            launch {
                if (accounts.isNotEmpty() && !options.demo) sync(manual = false)
                while (isActive) {
                    delay(60_000)
                    // Mit der dauerhaften Verbindung meldet der Server neue Mails selbst; dann reicht der große Abgleich
                    // (alle Ordner, blockiert den schnellen Posteingang solange) alle 15 Minuten.
                    val every = if (PushService.active) 15 * 60_000 else 3 * 60_000
                    if (accounts.isNotEmpty() && System.currentTimeMillis() - lastSync > every) sync(manual = false)
                    status = statusLine()
                }
            }
        }
    }

    // ---------------------------------------------------------------- Navigation

    /** Tablet: Liste und Lesefenster nebeneinander (ab ~700 dp); sideFixed: Seitenleiste fest links (ab ~1000 dp). */
    var wide by mutableStateOf(false)
    var sideFixed by mutableStateOf(false)
    /** Tablet: Seitenleiste offen (gemerkt; ohne Wahl quer offen, hochkant zu) und Breite der Liste in dp. */
    private var sideChoice by mutableStateOf<String?>(null)
    val sideOpen: Boolean get() = sideChoice?.let { it == "1" } ?: sideFixed
    private var lastSideToggle = 0L
    fun toggleSide() {
        // Doppelte Berührung (Finger wackelt) klappte sofort wieder zu: kurz sperren.
        val now = android.os.SystemClock.uptimeMillis()
        if (now - lastSideToggle < 350) return
        lastSideToggle = now
        val v = if (sideOpen) "0" else "1"
        sideChoice = v
        viewModelScope.launch { Core.quiet("Seitenleiste") { it.setUiState("tablet_sidebar", v) } }
    }
    var listWidth by mutableStateOf(400f)
    fun saveListWidth() {
        val v = listWidth.toInt().toString()
        viewModelScope.launch { Core.quiet("Listenbreite") { it.setUiState("tablet_list_width", v) } }
    }

    // ------------- Tablet: Lesebereich unten mit Spalten wie Outlook (Kai 15.12.2026, = Mac) -------------

    /** Bildschirmfoto „office“: fertige HTML-Seite für die Office-Ansicht. */
    var officeDemo by mutableStateOf<String?>(null)

    /** Trennstriche zwischen den Mails: 0 fein, 1 mittel, 2 kräftig (UiState „row_lines“, alle Plattformen). */
    var rowLines by mutableStateOf(0)
        private set
    fun changeRowLines(level: Int) {
        rowLines = level.coerceIn(0, 2)
        viewModelScope.launch { Core.quiet("Trennstriche") { it.setUiState("row_lines", rowLines.toString()) } }
    }
    /** Lesebereich unter der Liste statt daneben (UiState „reader_below“, wie am Mac). Nur auf dem Tablet. */
    var readerBelow by mutableStateOf(false)
        private set
    fun changeReaderBelow(on: Boolean) {
        readerBelow = on
        viewModelScope.launch { Core.quiet("Lesebereich") { it.setUiState("reader_below", if (on) "1" else "0") } }
    }
    /** Spaltenliste: Tablet und Lesebereich unten. */
    val columnsMode: Boolean get() = wide && readerBelow

    /** Höhe der Liste über der Mail in dp (UiState „list_height“). */
    var listHeight by mutableStateOf(0f)
    fun saveListHeight() {
        val v = listHeight.toInt().toString()
        viewModelScope.launch { Core.quiet("Listenhöhe") { it.setUiState("list_height", v) } }
    }

    var listColumns by mutableStateOf(DEFAULT_COLUMNS)
        private set
    val columnWidths = androidx.compose.runtime.mutableStateMapOf<String, Float>()
    fun columnWidth(id: String): Float = columnWidths[id] ?: DEFAULT_WIDTHS[id] ?: 100f

    fun setColumnWidth(id: String, w: Float, save: Boolean) {
        columnWidths[id] = w.coerceIn(60f, 420f)
        if (save) {
            val v = columnWidths.entries.map { "${it.key}:${it.value.toInt()}" }.sorted().joinToString(",")
            viewModelScope.launch { Core.quiet("Spalten") { it.setUiState("list_column_widths", v) } }
        }
    }

    fun toggleColumn(id: String) {
        listColumns = if (id in listColumns) listColumns - id
        else COLUMN_CHOICES.map { it.first }.filter { it in listColumns || it == id }
        saveColumns()
    }

    /** Spalte [id] vor [before] setzen (null = ans Ende). */
    fun moveColumn(id: String, before: String?) {
        if (id == before) return
        val list = listColumns.filter { it != id }.toMutableList()
        val at = before?.let { list.indexOf(it) }?.takeIf { it >= 0 } ?: list.size
        list.add(at, id)
        listColumns = list
        saveColumns()
    }

    fun resetColumns() {
        listColumns = DEFAULT_COLUMNS
        columnWidths.clear()
        saveColumns()
        viewModelScope.launch { Core.quiet("Spalten") { it.setUiState("list_column_widths", "") } }
    }

    private fun saveColumns() {
        val v = listColumns.joinToString(",").ifEmpty { "-" }
        viewModelScope.launch { Core.quiet("Spalten") { it.setUiState("list_columns", v) } }
    }

    /** Sortieren über einen Spaltenkopf: Datum dreht die Richtung, sonst an/aus (zurück auf Neueste). */
    fun sortByColumn(id: String) {
        when (id) {
            "datum" -> changeSort(if (sort == "newest") "oldest" else "newest")
            "von" -> changeSort(if (sort == "sender") "newest" else "sender")
            "betreff" -> changeSort(if (sort == "subject") "newest" else "subject")
        }
    }

    fun go(s: Screen) {
        if (s is Screen.Mail && stack.lastOrNull() is Screen.Mail) return
        // Nebeneinander ersetzt eine neu gewählte Mail die offene, statt sich darüber zu stapeln.
        if (wide && s is Screen.Reader && stack.lastOrNull() is Screen.Reader) { stack[stack.lastIndex] = s; return }
        if (s is Screen.Mail) { filter = defaultFilter; chip = null }
        stack.add(s)
    }

    /** Im Lesefenster zur nächsten oder vorigen Mail blättern (ersetzt die offene Mail, Zurück führt zur Liste). */
    fun showMessage(id: Long) {
        val i = stack.indexOfLast { it is Screen.Reader }
        if (i >= 0) stack[i] = Screen.Reader(id) else stack.add(Screen.Reader(id))
    }

    /** Eine Ansicht zurück. Liefert false, wenn es nichts mehr zurück gibt (dann schließt Android die App). */
    fun back(): Boolean {
        if (selecting && screen is Screen.Mail) {
            endSelection()
            return true
        }
        if (screen is Screen.Mail && search.isNotEmpty()) {
            updateSearch("")
            return true
        }
        // In der Liste: erst ein gewählter Filter zurück auf „Alle“, dann der vorige Ordner, dann die Startseite.
        if (screen is Screen.Mail && (chip != null || filter != defaultFilter)) {
            filter = defaultFilter; chip = null
            return true
        }
        if (screen is Screen.Mail && mailboxHistory.isNotEmpty()) {
            openMailbox(mailboxHistory.removeAt(mailboxHistory.lastIndex), remember = false)
            return true
        }
        if (stack.size <= 1) return false
        stack.removeAt(stack.lastIndex)
        if (screen is Screen.Home || screen is Screen.Mail) refreshAll()
        return true
    }

    /** Nach dem Start-Knopf direkt zu den Mails (ohne Konto bleibt es beim Willkommen). */
    fun finishIntro() {
        // Nach dem Startbild geht es immer zuerst auf die Startseite mit den Kacheln.
        if (screen is Screen.Intro) stack.removeAt(stack.lastIndex)
        if (screen !is Screen.Home && accounts.isNotEmpty()) { stack.clear(); stack.add(Screen.Home) }
    }

    /** Das Spiel hinter der 42 gibt es nur im Panik-Modus. */
    fun openGame() {
        if (!playful) return
        // Der Bildschirm zerfällt beim Übergang in Pixel, die ins Spiel gesogen werden.
        gameSnapshot = screenshot?.invoke()
        go(Screen.Game)
    }

    /** Bild des Bildschirms vor dem Spiel (für den Pixel-Übergang). */
    var gameSnapshot by mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null)

    /** Macht ein Bild des ganzen Bildschirms (setzt die Activity). */
    var screenshot: (() -> androidx.compose.ui.graphics.ImageBitmap?)? = null

    /** Ordner, aus denen man in der Liste weitergegangen ist; Zurück führt dorthin, bevor es zur Startseite geht. */
    private val mailboxHistory = mutableStateListOf<String>()

    /** Ob Zurück in der App etwas tut (sonst schließt Android die App wie gewohnt). */
    val canGoBack: Boolean get() = stack.size > 1 || selecting ||
        (screen is Screen.Mail && (search.isNotEmpty() || chip != null || filter != defaultFilter || mailboxHistory.isNotEmpty()))

    /** Zur Startseite, ohne Umweg über alles, was dazwischen offen war. */
    fun goHome() {
        endSelection()
        mailboxHistory.clear()
        if (accounts.isEmpty()) return
        stack.clear()
        stack.add(Screen.Home)
        refreshAll()
    }

    fun openMailbox(key: String, remember: Boolean = true) {
        // „Postausgang“ ist kein Ordner mit Mails, sondern die Liste der wartenden Sendungen.
        if (key == "outbox") { go(Screen.Outbox); return }
        if (key == "planned") { go(Screen.Planned); return }
        if (key == "contacts") { go(Screen.Contacts); return }
        if (key == "attachments") { go(Screen.Attachments); return }
        if (screen is Screen.Mail) {
            if (remember && key != mailboxKey) { mailboxHistory.remove(mailboxKey); mailboxHistory.add(mailboxKey) }
        } else mailboxHistory.clear()
        endSelection()
        filter = defaultFilter
        search = ""
        mailboxKey = key
        viewModelScope.launch {
            mailboxTitle = Core.call { it.mailboxTitle(key) }.getOrDefault(mailboxTitle)
            loadRows()
        }
        if (screen !is Screen.Mail) {
            while (stack.size > 1 && stack.last() !is Screen.Home) stack.removeAt(stack.lastIndex)
            stack.add(Screen.Mail)
        }
    }

    fun toast(text: String, action: String? = null, onAction: (() -> Unit)? = null) {
        _toasts.tryEmit(Toast(text, action, onAction))
    }

    // ---------------------------------------------------------------- Laden

    suspend fun reloadSettings() {
        Core.call { it.settings() }.onSuccess { settings = it }
    }

    fun saveSettings(s: AppSettings) {
        settings = s
        viewModelScope.launch { Core.quiet("Einstellungen") { it.saveSettings(s) }; refreshCleanup() }
    }

    fun refreshAll() {
        viewModelScope.launch { refreshNow() }
    }

    /** Neue Anordnung der Kacheln auf der Startseite merken und die Seite neu aufbauen. */
    fun saveHomeLayout(items: List<de.klug.mail42.core.HomeLayoutItem>) {
        viewModelScope.launch {
            Core.call { it.setHomeLayout(items) }
            Core.call { it.home(true) }.onSuccess { home = it }
        }
    }

    /** Die Startseite ist seit dem letzten Auffrischen nicht neu aufgebaut worden. */
    private var homeStale = false

    /** Die Startseite wird gezeigt: neu aufbauen, falls inzwischen etwas passiert ist. */
    fun homeShown() {
        if (!homeStale) return
        homeStale = false
        viewModelScope.launch {
            Core.call { it.home(true) }.onSuccess { home = it }
            loadSuggestions()
        }
    }

    suspend fun refreshNow() {
        Core.call { it.accounts() }.onSuccess { list ->
            accounts = list
            for (a in list) Core.call { it.accountBrand(a.id) }.onSuccess { b -> BrandMarks.map[a.id] = b }
        }
        Core.call { it.sidebar() }.onSuccess { sidebar = it }
        // Tempo (Kai 17.12.2026): Die Startseite nur neu aufbauen, wenn man sie sieht. Sonst beim nächsten Zeigen.
        if (screen is Screen.Home || home == null) {
            Core.call { it.home(true) }.onSuccess { home = it }
            loadSuggestions()
            homeStale = false
        } else homeStale = true
        hasMine = Core.call { it.hasMyAddresses() }.getOrDefault(hasMine)
        loadRows()
        status = statusLine()
        // Was man bei offener App schon gesehen hat, meldet der Hintergrund später nicht noch einmal.
        if (Mail42App.visible && !options.demo) Core.quiet("Meldungen") { it.mailsToNotify() }
        refreshCleanup()
    }

    // ---------- Deep Thought schlägt vor (Startseite) ----------
    var suggestions by mutableStateOf<List<de.klug.mail42.core.BtSuggestion>>(emptyList())
        private set
    var suggestionsOn by mutableStateOf(true)
        private set

    private suspend fun loadSuggestions() {
        Core.call { e ->
            suggestionsOn = runCatching { e.uiState("bt_suggestions") }.getOrDefault("") != "0"
            e.bigThoughtSuggestions(3u)
        }.onSuccess { suggestions = it }
    }

    fun changeSuggestionsOn(on: Boolean) {
        suggestionsOn = on
        viewModelScope.launch {
            Core.quiet("Vorschläge") { it.setUiState("bt_suggestions", if (on) "1" else "0") }
            loadSuggestions()
        }
    }

    fun dismissSuggestion(key: String) {
        suggestions = suggestions.filterNot { it.key == key }
        viewModelScope.launch {
            Core.quiet("Vorschlag") { it.dismissSuggestion(key) }
            loadSuggestions()
        }
    }

    fun actOnSuggestion(sg: de.klug.mail42.core.BtSuggestion) {
        when (sg.kind) {
            "termin" -> viewModelScope.launch {
                Core.call { it.enterEventHint(sg.messageId) }
                    .onSuccess { toast("Im Kalender eingetragen") }
                    .onFailure { e -> toast(e.message ?: "Eintragen ging nicht") }
                Reminders.schedule(Mail42App.app)
                loadSuggestions()
            }
            "antwort" -> reply(sg.messageId, false)
            else -> if (sg.messageId != 0L) go(Screen.Reader(sg.messageId))
        }
    }

    /** Zu welchem Postfach und welcher Suche die angezeigte Liste gehört. */
    private var shownListKey = ""

    private suspend fun loadRows() {
        loadingList = true
        val box = mailboxKey
        val query = search.trim().ifEmpty { null }
        // Suche „Überall“ (Kai 13.12.2026): alle Ordner aller Konten, Papierkorb und Spam nur zugeschaltet.
        val key = if (query != null && searchEverywhere) (if (searchTrash) "everything-trash" else "everything") else box
        val listKey = "$key|${query ?: ""}"
        // Neue Liste: wieder mit dem ersten Teil beginnen. Anders sortiert (Älteste, Absender, Betreff)
        // sortiert die App selbst und braucht dafür alle Mails.
        if (listKey != shownListKey) listLimit = FIRST_PAGE
        val limit = if (sort != "newest") MAX_LIST else listLimit
        val counts = if (limit < MAX_LIST) Core.call { it.listCounts(key, query) }.getOrNull() else null
        Core.call { it.messagesFirst(key, query, limit.toUInt()) }.onSuccess { list ->
            if (box == mailboxKey && (search.trim().ifEmpty { null }) == query) {
                listCounts = counts
                loadedLimit = limit
                allRows = list
                shownListKey = listKey
                hidden.retainAll(list.map { it.id }.toSet())
                selection.retainAll(list.map { it.id }.toSet())
                loadLogos()
                preload()
                loadAiLines()
            }
        }.onFailure { toast(it.message ?: "Die Liste ließ sich nicht laden") }
        loadingList = false
    }

    // ---------------------------------------------------------------- Vorladen

    /** Fertig aufbereitete Mails (nach Id und hell/dunkel), damit sie sich ohne Warten öffnen. */
    private val prepared = java.util.concurrent.ConcurrentHashMap<String, de.klug.mail42.core.MessageDetail>()
    /** Ob das Lesefenster gerade dunkel ist (setzt die Oberfläche). */
    @Volatile var readerDark = false
    private var preloadJob: Job? = null

    fun preparedDetail(id: Long, dark: Boolean): de.klug.mail42.core.MessageDetail? = prepared["$id:$dark"]

    /** Ist eine Mail geöffnet oder geändert worden, gilt die vorbereitete Fassung nicht mehr. */
    fun forgetPrepared(id: Long) {
        prepared.remove("$id:true"); prepared.remove("$id:false")
    }

    /** Die obersten 20 Mails der Liste leise vorbereiten (Inhalt holen und aufbereiten), eine nach der anderen. */
    private fun preload() {
        if (options.demo && options.view.isNotEmpty()) return
        preloadJob?.cancel()
        preloadJob = viewModelScope.launch {
            delay(700) // erst die Liste zeigen und ruhig scrollen lassen
            val dark = readerDark
            val wanted = rows.take(20).map { it.id }
            for (id in wanted) {
                if (!isActive) break
                val key = "$id:$dark"
                if (prepared.containsKey(key)) continue
                Core.call { it.messageDetail(id, dark, false) }.onSuccess { prepared[key] = it }
            }
            // Nicht unbegrenzt wachsen lassen.
            if (prepared.size > 80) prepared.keys.filter { k -> wanted.none { k.startsWith("$it:") } }.forEach { prepared.remove(it) }
        }
    }

    // ---------------------------------------------------------------- Push

    private var idleJob: Job? = null

    /**
     * Push statt Abholen, solange die App offen ist: Der Kern wartet per IMAP IDLE, bis der Server eine
     * neue Mail meldet, dann wird nur der Posteingang leise abgeglichen (ohne Anzeige oben). Im Hintergrund
     * übernimmt der Abgleich alle 15 Minuten; eine dauernde Verbindung dort würde den Akku leeren.
     */
    fun startPush() {
        if (options.demo || idleJob?.isActive == true) return
        watchNetwork()
        // Neue Mail über den Dauer-Dienst: Liste sofort auffrischen.
        Mail42App.onNewMail = { n ->
            viewModelScope.launch {
                lastSync = System.currentTimeMillis()
                if (n > 0) toast(if (n == 1) "Keine Panik. 1 neue Mail." else "Keine Panik. $n neue Mails.")
                refreshNow()
            }
        }
        Mail42App.onOffline = { list -> viewModelScope.launch { noteOffline(list) } }
        idleJob = viewModelScope.launch {
            var quiet = 0
            while (isActive && Mail42App.visible) {
                // Läuft die dauerhafte Verbindung, wartet sie schon auf neue Mails: keine zweite aufmachen.
                if (PushService.active) { delay(3_000); continue }
                if (accounts.isEmpty()) { delay(1_000); continue }
                val changed = Core.call { it.waitForMail(25u * 60u) }.getOrDefault(false)
                if (!Mail42App.visible || !isActive) break
                if (changed) {
                    quiet = 0
                    pushSync()
                } else if (++quiet > 3) {
                    delay(30_000) // Server ohne Verbindung: nicht im Kreis drehen
                }
            }
        }
    }

    /** Meldet, wenn das Netz zurück ist: dann geht Wartendes sofort raus und der Eingang wird abgeglichen. */
    private var netCallback: android.net.ConnectivityManager.NetworkCallback? = null

    private fun watchNetwork() {
        if (netCallback != null || options.demo) return
        val cm = Mail42App.app.getSystemService(android.net.ConnectivityManager::class.java) ?: return
        var first = true
        val cb = object : android.net.ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: android.net.Network) {
                // Der erste Aufruf kommt sofort beim Anmelden, auch wenn das Netz nie weg war.
                if (first) { first = false; return }
                viewModelScope.launch {
                    Core.call { it.networkBack() }.onSuccess { r -> r.sent.forEach { toast(it) } }
                    offlineSince.clear(); offlineLine = ""
                    pushSync()
                }
            }
        }
        runCatching { cm.registerDefaultNetworkCallback(cb); netCallback = cb }
    }

    fun stopPush() {
        netCallback?.let { cb ->
            runCatching { Mail42App.app.getSystemService(android.net.ConnectivityManager::class.java)?.unregisterNetworkCallback(cb) }
        }
        netCallback = null
        idleJob?.cancel()
        idleJob = null
        // Die dauerhafte Verbindung läuft weiter; nur die eigene Wartezeit der App beenden.
        if (!PushService.active) Thread { runCatching { Core.e.stopWaiting() } }.start()
    }

    private suspend fun pushSync() {
        if (syncing) return
        val report = Core.call { it.syncInbox() }.getOrNull() ?: return
        lastSync = System.currentTimeMillis()
        val n = report.newMessages.toInt()
        if (n > 0) {
            toast(if (n == 1) "Keine Panik. 1 neue Mail." else "Keine Panik. $n neue Mails.")
            refreshNow()
        }
    }

    private var searchJob: Job? = null

    /** Suche „Hier“ oder „Überall“ (voreingestellt), Papierkorb und Spam nur auf Wunsch. */
    var searchEverywhere by mutableStateOf(true)
        private set
    var searchTrash by mutableStateOf(false)
        private set

    fun setSearchScope(everywhere: Boolean, trash: Boolean) {
        searchEverywhere = everywhere
        searchTrash = trash
        aiResult = null
        viewModelScope.launch { loadRows() }
    }

    /** „Mit KI suchen“: Ergebnis zur Frage `aiQuery`, solange der Suchtext gleich bleibt. */
    var aiResult by mutableStateOf<de.klug.mail42.core.AiSearchResult?>(null)
        private set
    var aiSearching by mutableStateOf(false)
        private set
    private var aiQuery = ""

    /** Die Zeile „Mit KI suchen“ zeigt sich nur mit eingeschalteter KI (im Beispielkonto sucht sie ohne). */
    val canAiSearch: Boolean get() = aiReady || (accounts.isNotEmpty() && accounts.all { it.kind == de.klug.mail42.core.AccountKind.DEMO })

    fun aiSearch() {
        val q = search.trim()
        if (q.length < 3 || aiSearching) return
        aiQuery = q
        aiSearching = true
        aiResult = null
        viewModelScope.launch {
            Core.call { it.aiSearch(q, searchTrash) }
                .onSuccess { if (search.trim() == q) aiResult = it }
                .onFailure { toast(it.message ?: "Mit KI suchen ging nicht") }
            aiSearching = false
        }
    }

    fun updateSearch(text: String) {
        if (text.trim() != aiQuery) aiResult = null
        search = text
        searchJob?.cancel()
        searchJob = viewModelScope.launch {
            delay(250)
            loadRows()
            // Danach auch auf den Servern nach älteren Mails suchen, deren Text nicht auf dem Gerät liegt.
            if (text.trim().length >= 3) {
                delay(1200)
                serverSearching = true
                try {
                    val n = Core.call { it.searchServer(text) }.getOrDefault(0u)
                    if (n > 0u && search == text) loadRows()
                } finally {
                    serverSearching = false
                }
            }
        }
    }

    /** Läuft gerade die Suche auf dem Server (kleiner Hinweis unter der Suchzeile)? */
    var serverSearching by mutableStateOf(false)
        private set

    private fun statusLine(): String {
        if (syncing) return "Deep Thought holt Mails ab …"
        val label = accounts.firstOrNull { it.lastSyncLabel.isNotEmpty() }?.lastSyncLabel
        return if (label == null) "Alles aktuell" else "Alles aktuell · $label"
    }

    // ---------------------------------------------------------------- Abgleich

    /**
     * Seit wann welches Konto nicht erreichbar ist (Kai 15.12.2026: die aufpoppende Meldung nervte). Jedes Konto
     * zählt einzeln, nur Fehlschläge bei vorhandenem Netz. Erst nach 15 Minuten am Stück steht eine leise graue
     * Zeile über der Liste ([offlineLine]); sie verschwindet, sobald das Konto wieder antwortet.
     */
    private val offlineSince = mutableMapOf<String, Long>()
    var offlineLine by mutableStateOf("")
        private set

    /** Ergebnis eines Posteingang-Abgleichs (App oder Dienst für sofortige Mails) für die Offline-Zeile merken. */
    fun noteOffline(offline: List<String>) {
        val now = System.currentTimeMillis()
        val down = offline.map { it.substringBefore(": ").trim() }.toSet()
        offlineSince.keys.retainAll(down)
        if (networkUp()) down.forEach { offlineSince.putIfAbsent(it, now) }
        val fmt = java.text.SimpleDateFormat("HH:mm", java.util.Locale.GERMANY)
        offlineLine = offlineSince.entries.filter { now - it.value > 15 * 60_000 }.sortedBy { it.value }
            .joinToString(" · ") { "${it.key}: Server nicht erreichbar seit ${fmt.format(java.util.Date(it.value))}" }
    }

    /** Vollabgleich: Konten, die dort geantwortet haben, aus dem Hinweis nehmen; neue Einträge entstehen hier nicht. */
    fun clearOfflineAnswered(offline: List<String>) {
        val down = offline.map { it.substringBefore(": ").trim() }.toSet()
        if (offlineSince.keys.retainAll(down)) noteOffline(offlineSince.keys.toList())
    }

    private fun networkUp(): Boolean {
        val cm = Mail42App.app.getSystemService(android.net.ConnectivityManager::class.java) ?: return false
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
        return caps.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED)
    }

    /**
     * Abgleich. Ist der Server nur kurz nicht erreichbar (typisch direkt nach dem Öffnen, wenn das Netz
     * noch aufwacht), bleibt es still: Die Mails stehen ja da, der nächste Abgleich holt es nach. Erst
     * wenn es länger als 15 Minuten so bleibt, kommt ein Hinweis. Wer selbst abgleicht (Knopf, nach
     * unten ziehen), erfährt es gleich. Fehler, bei denen man handeln muss (Passwort, Anmeldung), immer.
     */
    /** Läuft gerade der leise Abgleich der übrigen Ordner? */
    private var restSyncing = false

    fun sync(manual: Boolean = true) {
        if (syncing) return
        viewModelScope.launch {
            syncing = true
            status = statusLine()
            // Erst nur die Posteingänge (schnell, alle Konten gleichzeitig): dafür läuft die Anzeige oben.
            // Die übrigen Ordner, Kalender und Kontakte folgen danach leise im Hintergrund.
            val report = Core.call { it.syncInbox() }
            lastSync = System.currentTimeMillis()
            syncing = false
            if (!restSyncing) {
                restSyncing = true
                val told = report.getOrNull()?.errors?.isNotEmpty() == true
                viewModelScope.launch {
                    Core.call { it.syncAll() }.onSuccess { r -> clearOfflineAnswered(r.offline); if (!told) r.errors.firstOrNull()?.let { toast(it) } }
                    restSyncing = false
                    refreshNow()
                    buildIndex()
                    runFiling()
                    prefetchBodies()
                }
            }
            report.onSuccess { r ->
                val n = r.newMessages.toInt()
                if (n > 0) toast(if (n == 1) "Keine Panik. 1 neue Mail." else "Keine Panik. $n neue Mails.")
                r.errors.firstOrNull()?.let { toast(it) }
                // Keine aufpoppende Meldung mehr (Kai 15.12.2026), nur die leise Zeile über der Liste.
                noteOffline(r.offline)
            }.onFailure { if (manual) toast(it.message ?: "Abgleich fehlgeschlagen") }
            refreshNow()
        }
    }

    // ---------------------------------------------------------------- Anhänge ablegen (Kai, 13.12.2026)

    /** Die eine leise Zeile über der Liste („1 neuer Ablage-Ordner vorgeschlagen“), leer wenn nichts zu tun ist. */
    var filingHint by mutableStateOf("")
        private set
    /** Zählt hoch, wenn etwas abgelegt wurde (Ablage-Seite und Lesefenster laden dann neu). */
    var filingVersion by mutableIntStateOf(0)
        private set
    /** Die Anmeldung bei Google Drive läuft im Browser. */
    var driveWaiting by mutableStateOf(false)
        private set
    private var filingRunning = false

    /**
     * Im Hintergrund: neue Anhänge einordnen und hochladen bzw. in den Ordner auf dem Telefon schreiben.
     * Läuft nach jedem Abholen und alle paar Minuten; ist die Ablage aus, kostet es nichts.
     */
    fun runFiling() {
        if (filingRunning) return
        filingRunning = true
        viewModelScope.launch {
            var filed = 0
            for (round in 0 until 40) {
                val st = Core.call { it.filingStep(5u) }.getOrNull() ?: break
                filed += st.filed.toInt()
                filed += writeFilingJobs()
                if (!st.more) break
            }
            filingHint = Core.call { it.filingHint() }.getOrDefault("")
            if (filed > 0) {
                filingVersion++
                refreshNow()
            }
            filingRunning = false
        }
    }

    /** Nur für Bildschirmfotos: Ablage im Beispielkonto einschalten und alles einmal ablegen. */
    private fun demoFiling() {
        viewModelScope.launch {
            val dir = java.io.File(Mail42App.app.filesDir, "ablage-beispiel").absolutePath
            Core.call { it.setFiling(true, false, true, dir) }
            Core.call { it.filingScanStart(0L, System.currentTimeMillis() / 1000 + 60) }
            for (i in 0 until 50) { if (Core.call { it.filingScanStep(20u) }.getOrNull()?.finished != false) break }
            Core.call { it.filingScanApply() }
            runFiling()
        }
    }

    fun filingChanged() {
        filingVersion++
        viewModelScope.launch {
            filingHint = Core.call { it.filingHint() }.getOrDefault("")
            refreshNow()
        }
        runFiling()
    }

    /** Android: Was in den freigegebenen Ordner auf dem Telefon gehört, schreibt die App selbst (der Kern darf dort nicht hin). */
    private suspend fun writeFilingJobs(): Int = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
        val setup = runCatching { Core.e.filingSetup() }.getOrNull() ?: return@withContext 0
        if (!setup.localOn || !setup.localByApp) return@withContext 0
        val tree = android.net.Uri.parse(setup.localPath)
        var n = 0
        for (round in 0 until 10) {
            val jobs = runCatching { Core.e.filingLocalJobs(10u) }.getOrDefault(emptyList())
            if (jobs.isEmpty()) break
            for (j in jobs) {
                val r = runCatching { SafFiles.run(Mail42App.app, tree, j) }
                runCatching { Core.e.filingLocalDone(j.id, r.isSuccess, r.getOrDefault(""), r.exceptionOrNull()?.message ?: "") }
                if (r.isSuccess && j.op == "write") n++
            }
        }
        n
    }

    /** Google Drive verbinden: Anmeldung im Browser, danach legt Mail42 seinen Ordner „Mail42“ an. */
    fun connectDrive(context: android.content.Context) {
        if (driveWaiting) return
        viewModelScope.launch {
            val url = Core.call { it.filingDriveBegin() }.getOrElse { toast(it.message ?: "Drive-Anmeldung ging nicht"); return@launch }
            driveWaiting = true
            val opened = runCatching {
                context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url)).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            if (opened.isFailure) {
                driveWaiting = false
                runCatching { Core.e.filingDriveCancel() }
                toast("Kein Browser gefunden.")
                return@launch
            }
            val result = Core.call { it.filingDriveFinish() }
            driveWaiting = false
            result.onSuccess { s ->
                runCatching {
                    context.startActivity(android.content.Intent(context, MainActivity::class.java)
                        .addFlags(android.content.Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
                }
                toast(if (s.driveEmail.isNotEmpty()) "Google Drive verbunden (${s.driveEmail})" else "Google Drive verbunden")
                filingChanged()
            }.onFailure { toast(it.message ?: "Drive-Anmeldung fehlgeschlagen") }
        }
    }

    fun cancelDrive() {
        runCatching { Core.e.filingDriveCancel() }
        driveWaiting = false
    }

    /**
     * Volltextsuche (Kai, 12.12.2026): Der Suchindex baut sich nach dem Abgleich in kleinen Schritten im
     * Hintergrund auf. Solange viel fehlt, steht dezent „Mail-Index wird erstellt … N %“ über der Liste.
     */
    var indexInfo by mutableStateOf<String?>(null)
        private set
    private var indexing = false

    fun buildIndex() {
        if (indexing) return
        indexing = true
        viewModelScope.launch {
            var shown = false
            while (true) {
                val st = Core.call { it.searchIndexStep(150u) }.getOrNull() ?: break
                val missing = st.total.toLong() - st.indexed.toLong()
                if (!shown && missing > 300) shown = true
                if (shown && st.total > 0u) {
                    val pct = (st.indexed.toDouble() * 100 / st.total.toDouble()).toInt().coerceIn(0, 99)
                    indexInfo = "Mail-Index wird erstellt … $pct %"
                }
                if (st.done) break
                kotlinx.coroutines.delay(40)
            }
            indexInfo = null
            indexing = false
        }
    }

    // ---------------------------------------------------------------- Inhalte vorladen (Tempo)

    private var prefetching = false

    /**
     * Tempo (Kai 14.12.2026): Vom Abgleich kommen nur die neuesten Mails mit Inhalt. Hier lädt Mail42 im
     * Hintergrund die Inhalte der Mails der letzten 12 Monate nach, damit sich jede Mail sofort öffnet und die
     * Suche ihren Text findet. Nur im WLAN (oder sonst ohne Datenvolumen), in kleinen Schritten.
     */
    fun prefetchBodies() {
        if (prefetching || options.demo) return
        prefetching = true
        viewModelScope.launch {
            try {
                var any = false
                while (isActive && unmetered()) {
                    val n = Core.call { it.prefetchBodies(100u) }.getOrNull() ?: break
                    if (n == 0u) break
                    any = true
                    delay(150)
                }
                // Neue Inhalte gleich in den Suchindex.
                if (any) buildIndex()
            } finally {
                prefetching = false
            }
        }
    }

    private fun unmetered(): Boolean {
        val cm = Mail42App.app.getSystemService(android.net.ConnectivityManager::class.java) ?: return false
        return cm.activeNetwork != null && !cm.isActiveNetworkMetered
    }

    private suspend fun sendDue() {
        Core.call { it.sendDue() }.onSuccess { r ->
            r.sent.forEach { toast(it) }
            // Was nicht rausging, liegt im Postausgang; von der Meldung aus kommt man direkt hin.
            r.failed.forEach { toast(it, "Postausgang") { if (screen !is Screen.Outbox) go(Screen.Outbox) } }
            if (r.sent.isNotEmpty() || r.failed.isNotEmpty()) { outboxVersion++; refreshNow() }
        }
    }

    /** Zählt hoch, wenn sich im Postausgang etwas getan hat (der Bildschirm lädt dann neu). */
    var outboxVersion by mutableIntStateOf(0)
        private set

    fun outboxSendNow(id: Long) {
        viewModelScope.launch {
            Core.call { it.sendOutboxNow(id) }
            sendDue()
            outboxVersion++
        }
    }

    /** Aus dem Postausgang zurück ins Schreibfenster holen (dort ändern oder verwerfen). */
    fun outboxEdit(id: Long) {
        viewModelScope.launch {
            Core.call { it.cancelOutbox(id) }.onSuccess { d -> outboxVersion++; refreshNow(); go(Screen.Compose(d)) }
                .onFailure { toast(it.message ?: "Die Mail ist schon unterwegs") }
        }
    }

    fun outboxDelete(id: Long) {
        viewModelScope.launch {
            Core.call { it.cancelOutbox(id) }.onSuccess { outboxVersion++; refreshNow(); toast("Aus dem Postausgang gelöscht") }
                .onFailure { toast(it.message ?: "Die Mail ist schon unterwegs") }
        }
    }

    /** Beim Verlassen der App: Änderungen sofort zum Server, ohne Bedenkzeit. */
    fun flush() {
        Thread { runCatching { Core.e.flushChanges() } }.start()
    }

    // ---------------------------------------------------------------- Aktionen auf Mails

    fun toggleSelect(id: Long) {
        if (id in selection) {
            selection.remove(id)
            if (selection.isEmpty()) marking = false
        } else selection.add(id)
    }

    fun selectAll() {
        // „Alle“ heißt alle, auch die noch nicht geladenen Mails weiter unten.
        if (!listComplete) {
            viewModelScope.launch { listLimit = MAX_LIST; loadRows(); selectAllLoaded() }
            return
        }
        selectAllLoaded()
    }

    private fun selectAllLoaded() {
        val ids = rows.map { it.id }
        if (selection.size == ids.size) selection.clear() else {
            selection.clear()
            selection.addAll(ids)
        }
    }

    fun delete(ids: List<Long>) = remove(ids) { e -> e.deleteMessages(ids) }

    /** Nur für Bildschirmfotos: dieser Einstellungsbereich ist beim Öffnen schon aufgeklappt. */
    var settingsOpen: String? = null

    /** Mails, die gerade zu Pixelstaub zerfallen, bevor sie gelöscht werden. */
    val dusting = androidx.compose.runtime.mutableStateListOf<Long>()

    /** Löschen mit Pixelstaub (Panik-Modus): die Zeile zerfällt erst, dann ist die Mail weg. */
    fun deleteWithDust(ids: List<Long>) {
        if (!playful || animOff || ids.isEmpty()) { delete(ids); return }
        endSelection()
        dusting.addAll(ids)
        viewModelScope.launch {
            kotlinx.coroutines.delay(640)
            dusting.removeAll(ids)
            delete(ids)
        }
    }
    /**
     * Kai 13.12.2026: Beim Archivieren, Verschieben und Löschen aus der Markier-Leiste werden die Mails in den
     * Knopf „gesaugt“, Papierkorb oder Ordner gehen kurz auf. Das ist nur Grafik: die Zeilen verschwinden sofort,
     * die eigentliche Aktion läuft nach der kurzen Animation hier im Modell, unabhängig davon, ob gezeichnet wird.
     */
    class Suck(val ids: List<Long>, val kind: String, val stamp: Long = System.nanoTime())
    var sucking by mutableStateOf<Suck?>(null)
        private set
    /** Wo die Zeilen und die Knöpfe der Markier-Leiste gerade stehen (nur für die Animation). */
    val rowBounds = HashMap<Long, androidx.compose.ui.geometry.Rect>()
    val barTargets = HashMap<String, androidx.compose.ui.geometry.Offset>()

    fun suckThen(ids: List<Long>, kind: String, action: () -> Unit) {
        if (sucking != null) return
        if (!playful || animOff || ids.isEmpty()) { action(); return }
        val s = Suck(ids, kind)
        sucking = s
        hidden.addAll(ids)
        viewModelScope.launch {
            kotlinx.coroutines.delay(if (kind == "delete") 1150 else 900)
            if (sucking === s) sucking = null
            action()
        }
    }

    fun archive(ids: List<Long>) = remove(ids) { e -> e.archiveMessages(ids) }
    fun move(ids: List<Long>, folderKey: String) = remove(ids) { e -> e.moveMessages(ids, folderKey) }

    /** Gemeinsamer Ablauf: sofort ausblenden, im Kern erledigen, „Rückgängig“ anbieten, später zum Server. */
    private fun remove(ids: List<Long>, work: (de.klug.mail42.core.MailEngine) -> MoveOutcome) {
        if (ids.isEmpty()) return
        hidden.addAll(ids)
        endSelection()
        viewModelScope.launch {
            Core.call(work).onSuccess { outcome ->
                toast(outcome.message, "Rückgängig") { undo(outcome.ids) }
                schedulePush(outcome.undoSeconds.toLong())
                refreshNow()
            }.onFailure {
                hidden.removeAll(ids)
                toast(it.message ?: "Das hat nicht geklappt")
            }
        }
    }

    // ---------------------------------------------------------------- Mails mit KI aufräumen

    /** Ob gerade eine KI eingeschaltet und eingerichtet ist (dann gibt es den Aufräum-Knopf). */
    var aiReady by mutableStateOf(false)
        private set
    /** Gelegentlicher Vorschlag, was sich aufzuräumen lohnt (null = keiner). */
    var cleanupHint by mutableStateOf<de.klug.mail42.core.CleanupHint?>(null)
        private set
    /** Das letzte Aufräumen, solange es sich zurücknehmen lässt. */
    var cleanupLast by mutableStateOf(de.klug.mail42.core.CleanupLast(0u, ""))
        private set

    fun refreshCleanup() {
        viewModelScope.launch {
            Core.call { e ->
                // Das Beispielkonto zeigt das Aufräumen auch ohne verbundene KI (mit Beispielvorschlägen).
                val demo = options.demo && e.settings().aiEnabled
                Triple(e.aiSetup().ready || demo, e.cleanupHint(), e.cleanupLast())
            }.onSuccess { (ready, hint, last) ->
                aiReady = ready
                cleanupHint = if (ready && hint.key.isNotEmpty()) hint else null
                cleanupLast = last
            }
        }
    }

    fun openCleanup(hint: de.klug.mail42.core.CleanupHint? = null) {
        if (!aiReady) { toast("Aufräumen geht nur mit eingeschalteter KI (Einstellungen, Pro, „KI und Deep Thought“)."); return }
        go(Screen.Cleanup(hint?.from ?: 0, hint?.to ?: 0))
    }

    fun dismissCleanupHint() {
        cleanupHint = null
        viewModelScope.launch { Core.quiet("Aufräumen") { it.cleanupHintDismiss() } }
    }

    fun applyCleanup(choices: List<de.klug.mail42.core.CleanupChoice>) {
        if (screen is Screen.Cleanup) stack.removeAt(stack.lastIndex)
        if (choices.isEmpty()) return
        viewModelScope.launch {
            Core.call { it.cleanupApply(choices) }.onSuccess { outcome ->
                cleanupHint = null
                toast(outcome.message, "Rückgängig") { undoCleanup() }
                schedulePush(outcome.undoSeconds.toLong())
                refreshNow()
            }.onFailure { toast(it.message ?: "Das Aufräumen hat nicht geklappt") }
            refreshCleanup()
        }
    }

    /** Das letzte Aufräumen zurücknehmen. Was der Server schon bewegt hat, wird nach einem Abgleich gesucht. */
    fun undoCleanup() {
        viewModelScope.launch {
            var back = Core.call { it.cleanupUndo() }.getOrElse { toast(it.message ?: "Ließ sich nicht zurücknehmen"); return@launch }
            if (back.missing > 0u) {
                toast("Hole die Mails zurück …")
                Core.quiet("Aufräumen") { e -> e.flushChanges(); e.syncAll() }
                val again = Core.call { it.cleanupUndo() }.getOrNull()
                if (again != null) {
                    val n = back.restored + again.restored
                    back = de.klug.mail42.core.CleanupUndone(n, again.missing,
                        if (again.missing == 0u) "$n Mails wieder an ihrem Platz" else "$n Mails wieder an ihrem Platz, ${again.missing} noch nicht gefunden")
                }
            }
            toast(back.message)
            refreshNow()
            refreshCleanup()
        }
    }

    private fun undo(ids: List<Long>) {
        viewModelScope.launch {
            Core.call { it.undoMove(ids) }
            hidden.removeAll(ids)
            refreshNow()
        }
    }

    private var pushJob: Job? = null

    private fun schedulePush(seconds: Long) {
        pushJob?.cancel()
        pushJob = viewModelScope.launch {
            delay((seconds + 1) * 1000)
            Core.quiet("Zum Server") { it.pushChanges() }
        }
    }

    fun setRead(ids: List<Long>, read: Boolean) {
        viewModelScope.launch {
            Core.quiet("Gelesen") { it.setReadMany(ids, read) }
            endSelection()
            refreshNow()
            schedulePush(0)
        }
    }

    fun setFlagged(ids: List<Long>, flagged: Boolean) {
        viewModelScope.launch {
            Core.quiet("Markiert") { it.setFlaggedMany(ids, flagged) }
            endSelection()
            refreshNow()
            schedulePush(0)
        }
    }

    /** Anheften: bleibt oben in der Liste, liegt am Server und gilt auf allen Geräten. */
    fun setPinned(ids: List<Long>, pinned: Boolean) {
        viewModelScope.launch {
            Core.quiet("Angeheftet") { it.setPinned(ids, pinned) }
            endSelection()
            refreshNow()
            schedulePush(0)
        }
    }

    // ---------------------------------------------------------------- Gemeinsame Postfächer

    /** Bearbeitungsstand setzen (liegt als Schlüsselwort am Server, alle im Team sehen ihn). */
    fun setWorkState(ids: List<Long>, state: WorkState) {
        viewModelScope.launch {
            Core.call { it.setWorkState(ids, state) }
                .onSuccess { if (it.isNotEmpty()) toast(it) }
                .onFailure { toast(it.message ?: "Bearbeitungsstand ging nicht") }
            endSelection()
            refreshNow()
        }
    }

    /** Kategorie an Mails setzen oder wegnehmen. */
    fun setCategory(ids: List<Long>, name: String, on: Boolean) {
        viewModelScope.launch {
            Core.call { it.setCategory(ids, name, on) }
                .onFailure { toast(it.message ?: "Kategorie ging nicht") }
            refreshNow()
        }
    }

    // ---------------------------------------------------------------- Schreiben

    // ---------------------------------------------------------------- Kalender

    /** Wird nach jeder Änderung erhöht, damit Monatsansicht und Agenda neu laden. */
    var calendarVersion by mutableIntStateOf(0)
        private set

    fun calendarChanged() {
        calendarVersion++
        Reminders.scheduleSoon(Mail42App.app)
    }

    /** Kontoname im schwarzen Kopf der Mailliste: aus (nur Logo), Antippen des Logos blendet ihn ein. */
    var showAccountName by mutableStateOf(false)
        private set

    fun toggleAccountName() {
        showAccountName = !showAccountName
        val v = if (showAccountName) "1" else "0"
        viewModelScope.launch { Core.quiet("Kopf") { it.setUiState("header_name", v) } }
    }

    /** Einstellungen immer dunkel, wie die Startseite (Kai, 06.12.2026); UiState „settings_dark“. */
    var settingsDark by mutableStateOf(false)
        private set

    fun changeSettingsDark(on: Boolean) {
        settingsDark = on
        val v = if (on) "1" else "0"
        viewModelScope.launch { Core.quiet("Aussehen") { it.setUiState("settings_dark", v) } }
    }

    /** Panik-Modus (Standard) oder Seriöser Modus; gleicher Schlüssel wie auf dem Mac. */
    var playful by mutableStateOf(true)
        private set

    /** Kai 14.12.2026: Wahl direkt auf dem Startbild, ohne Hinweis unten. */
    fun setPlayfulQuiet(on: Boolean) {
        if (playful == on) return
        playful = on
        val v = if (on) "1" else "0"
        viewModelScope.launch { Core.quiet("Modus") { it.setUiState("fun_mode", v) } }
    }

    /** Bild des Startbildschirms, das nach „Performance-Modus“ in feinem Pixelstaub zerfällt. */
    var introSnapshot by mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null)

    /** „Performance-Modus“ auf dem Startbild: Seriös einschalten, Startbild zerfällt, Kachelseite. */
    fun startPerformance() {
        introSnapshot = if (animOff) null else screenshot?.invoke()
        setPlayfulQuiet(false)
        finishIntro()
    }

    fun togglePlayful() {
        playful = !playful
        val v = if (playful) "1" else "0"
        viewModelScope.launch { Core.quiet("Modus") { it.setUiState("fun_mode", v) } }
        toast(if (playful) "Panik-Modus: alles Verspielte ist an" else "Seriöser Modus: ohne Effekte")
    }

    /** Im Mailkopf auch die Adressen zeigen (Standard: nur Namen). */
    var showAddresses by mutableStateOf(false)
        private set

    fun changeShowAddresses(on: Boolean) {
        showAddresses = on
        viewModelScope.launch { Core.quiet("Ansicht") { it.setUiState("header_addresses", if (on) "1" else "0") } }
    }

    /** Mailketten als Chat zeigen (Kai: ab Werk aus; UiState „chat_view“ = „1“ schaltet ein). */
    var chatView by mutableStateOf(false)
        private set

    /** Diese Mail beim Öffnen im Original zeigen (langes Drücken auf eine Sprechblase). */
    var openOriginal = 0L

    /** Was Wischen nach rechts und links tut (Kai: selbst wählbar): archive, delete, later, pin, read. */
    var swipeRight by mutableStateOf("archive")
        private set
    var swipeLeft by mutableStateOf("delete")
        private set

    /** Filter-Chips über der Liste (Kai: frei wählbar). Regeln und Zuordnung macht der Kern. */
    var chips by mutableStateOf<List<de.klug.mail42.core.ListChip>>(emptyList())
        private set

    /** Gewählter Chip; null = „Alle“ (bzw. Fokus/Sonstige über [filter]). */
    var chip by mutableStateOf<String?>(null)

    var chipEditor by mutableStateOf(false)

    /** Für markierte Mails: Dialog „In Filter aufnehmen“. */
    var chipPicker by mutableStateOf<List<Long>?>(null)

    private suspend fun chipsChanged() {
        Core.call { it.listChips() }.onSuccess { chips = it }
        if (chip != null && chips.none { it.id == chip && it.visible }) chip = null
        loadRows()
    }

    fun saveChips(list: List<de.klug.mail42.core.ListChip>) {
        chips = list
        viewModelScope.launch { Core.call { it.saveChips(list) }.onFailure { toast(it.message ?: "Das ging nicht") }; chipsChanged() }
    }

    fun addChip(name: String, senders: List<String>, keywords: List<String>, ids: List<Long> = emptyList()) {
        viewModelScope.launch {
            val mails = allRows.filter { it.id in ids }.map { it.senderEmail }.distinct()
            Core.call { e ->
                val c = e.addChip(name, senders, keywords)
                for (m in mails) runCatching { e.chipSender(c.id, m, true) }
                c
            }.onSuccess { c -> toast("Filter „${c.name}“ angelegt") }
                .onFailure { toast(it.message ?: "Das ging nicht") }
            endSelection()
            chipsChanged()
        }
    }

    /** Absender der Mails in einen Chip aufnehmen oder dort nicht mehr zeigen. */
    fun chipSenders(chipId: String, ids: List<Long>, include: Boolean) {
        val mails = allRows.filter { it.id in ids }.map { it.senderEmail }.filter { it.isNotBlank() }.distinct()
        val name = chips.firstOrNull { it.id == chipId }?.name ?: ""
        viewModelScope.launch {
            val keys = mails.mapNotNull { m -> Core.call { it.chipSender(chipId, m, include) }.getOrNull() }.distinct()
            if (keys.isNotEmpty()) toast(if (include) "${keys.joinToString()} kommt in „$name“" else "${keys.joinToString()} nicht mehr in „$name“")
            endSelection()
            chipsChanged()
        }
    }

    /** Zeilen der Textvorschau in der Mailliste (Kai: Standard 1, wahlweise 2). */
    var previewLines by mutableStateOf(1)
        private set

    fun changePreviewLines(n: Int) {
        previewLines = n
        viewModelScope.launch { Core.quiet("Vorschau") { it.setUiState("preview_lines", n.toString()) } }
    }

    /** Morgenbriefing von Deep Thought (Meldung um 7:30, auf Wunsch vorgelesen). */
    var briefing by mutableStateOf(true)
        private set

    /** Dauerhafte Verbindung im Hintergrund (PushService), Standard an. */
    var pushAlways by mutableStateOf(true)

    fun changePushAlways(on: Boolean) {
        pushAlways = on
        viewModelScope.launch {
            Core.quiet("Sofort-Zustellung") { it.setUiState("push_always", if (on) "1" else "0") }
            kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { PushService.sync(Mail42App.app) }
            if (on) askBattery?.invoke()
            startPush()
        }
    }

    /** Fragt Android, ob Mail42 vom Akkusparen ausgenommen werden darf (sonst trennt Doze die Verbindung). */
    var askBattery: (() -> Unit)? = null

    fun changeBriefing(on: Boolean) {
        briefing = on
        viewModelScope.launch { Core.quiet("Briefing") { it.setUiState("briefing", if (on) "1" else "0") } }
    }

    fun changeSwipe(left: Boolean, action: String) {
        if (left) swipeLeft = action else swipeRight = action
        viewModelScope.launch { Core.quiet("Wischen") { it.setUiState(if (left) "swipe_left" else "swipe_right", action) } }
    }

    /** Führt eine Wisch-Aktion aus. `true`: Die Zeile verlässt die Liste (sonst springt sie zurück). */
    fun swipe(action: String, row: MessageRow): Boolean = when (action) {
        "delete" -> { deleteWithDust(listOf(row.id)); !playful }
        "later" -> { snoozeTomorrow(listOf(row.id)); true }
        "pin" -> { setPinned(listOf(row.id), !row.pinned); false }
        "read" -> { setRead(listOf(row.id), row.unread); false }
        else -> { archive(listOf(row.id)); true }
    }

    /** Später: Die Mail verschwindet bis morgen früh um 8 und kommt dann wieder nach oben. */
    fun snoozeTomorrow(ids: List<Long>) {
        val at = java.time.LocalDate.now().plusDays(1).atTime(8, 0)
            .atZone(java.time.ZoneId.systemDefault()).toEpochSecond()
        if (ids.isEmpty()) return
        hidden.addAll(ids)
        endSelection()
        viewModelScope.launch {
            Core.call { it.snoozeMessages(ids, at) }.onSuccess { msg ->
                toast(msg.ifEmpty { "Bis morgen früh weggelegt." })
                refreshNow()
            }.onFailure {
                hidden.removeAll(ids)
                toast(it.message ?: "Das hat nicht geklappt")
            }
        }
    }

    fun changeChatView(on: Boolean) {
        chatView = on
        viewModelScope.launch { Core.quiet("Ansicht") { it.setUiState("chat_view", if (on) "1" else "0") } }
    }

    // ---------- Deep Thought: Vollbild-Chat mit der KI ----------
    val bigThoughtTurns = androidx.compose.runtime.mutableStateListOf<de.klug.mail42.core.AiChatTurn>()
    var bigThinking by mutableStateOf(false)
        private set
    var bigThoughtError by mutableStateOf<String?>(null)
        private set
    /** Bild des Bildschirms vor dem Öffnen; zerfällt in Pixel und wird danach gelöscht. */
    var bigThoughtSnapshot by mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null)
    var bigThoughtSource by mutableStateOf("")
        private set
    /** Was Deep Thought tun möchte und erst nach „Ja“ tut (z. B. eine Mail senden): Aktion und Satz dazu. */
    var bigThoughtAction by mutableStateOf<Pair<String, String>?>(null)
        private set
    var bigThoughtNote by mutableStateOf("")
        private set

    fun openBigThought(snapshot: androidx.compose.ui.graphics.ImageBitmap?) {
        bigThoughtSnapshot = snapshot
        bigThoughtError = null
        go(Screen.BigThought)
        viewModelScope.launch {
            val st = settings
            val setup = Core.call { it.aiSetup() }.getOrNull()
            bigThoughtSource = when {
                st == null || !st.aiEnabled -> "KI ist aus"
                setup?.ready != true -> "Noch nicht eingerichtet"
                st.aiProvider == de.klug.mail42.core.AiProvider.LOCAL -> "Eigene KI"
                st.aiProvider == de.klug.mail42.core.AiProvider.OPEN_AI -> "OpenAI"
                st.aiProvider == de.klug.mail42.core.AiProvider.GEMINI -> "Gemini"
                else -> "Claude"
            }
        }
    }

    /** „Ja“ auf die Rückfrage: erst jetzt führt Mail42 die Aktion aus. */
    fun confirmBigThought() {
        val (action, _) = bigThoughtAction ?: return
        bigThoughtAction = null
        bigThinking = true
        viewModelScope.launch {
            Core.call { it.aiConfirm(action) }
                .onSuccess {
                    bigThoughtTurns.add(de.klug.mail42.core.AiChatTurn(false, it))
                    // Deep Thought hat vielleicht Mails verschoben oder markiert: Liste neu, Änderungen zum Server.
                    if (action.contains("\"mail42_")) { schedulePush(8); refreshNow() }
                    if (action.contains("\"kalender_")) calendarChanged()
                }
                .onFailure { bigThoughtError = it.message ?: "Das hat nicht geklappt." }
            bigThinking = false
        }
    }

    fun declineBigThought() {
        if (bigThoughtAction == null) return
        bigThoughtAction = null
        bigThoughtTurns.add(de.klug.mail42.core.AiChatTurn(false, "Gut, ich lasse es. Es wurde nichts gesendet oder geändert."))
    }

    // ---------------------------------------------------------------- Stimme

    /** Deep Thought liest Antworten vor (UiState `bt_voice`, "1" = an). */
    var voiceOn by mutableStateOf(false)
        private set
    /** Gerade spricht Deep Thought (für das Lautsprecher-Zeichen). */
    var speaking by mutableStateOf(false)
        private set

    fun changeVoiceOn(on: Boolean) {
        voiceOn = on
        if (!on) stopSpeaking()
        viewModelScope.launch { Core.quiet("Stimme") { it.setUiState("bt_voice", if (on) "1" else "0") } }
    }

    fun stopSpeaking() {
        Voice.stop()
        speaking = false
    }

    /** Vorlesen: natürliche Stimme, wenn eingerichtet, sonst die des Geräts. `then` läuft danach. */
    fun speakText(text: String, then: () -> Unit = {}) {
        val ctx = Mail42App.app
        speaking = true
        val done = { speaking = false; then() }
        viewModelScope.launch {
            Core.call { it.speak(text) }
                .onSuccess { mp3 ->
                    if (mp3.isNotEmpty()) Voice.play(ctx, mp3) { done() }
                    else Voice.system(ctx, Core.call { it.speakableText(text) }.getOrDefault(text)) { done() }
                }
                .onFailure { e ->
                    toast(e.message ?: "Die Stimme ist gerade nicht erreichbar")
                    Voice.system(ctx, Core.call { it.speakableText(text) }.getOrDefault(text)) { done() }
                }
        }
    }

    fun askBigThought(question: String) {
        if (question.isBlank() || bigThinking) return
        bigThoughtAction = null
        bigThoughtNote = ""
        bigThoughtTurns.add(de.klug.mail42.core.AiChatTurn(true, question))
        bigThinking = true
        bigThoughtError = null
        val all = bigThoughtTurns.toList()
        viewModelScope.launch {
            Core.call { it.aiChat(all) }
                .onSuccess {
                    bigThoughtTurns.add(de.klug.mail42.core.AiChatTurn(false, it.text))
                    if (voiceOn) speakText(it.text)
                    bigThoughtSource = it.source
                    bigThoughtNote = it.note
                    bigThoughtAction = if (it.action.isNotEmpty()) it.action to it.actionText else null
                }
                .onFailure { bigThoughtError = it.message ?: "Deep Thought hat gerade keine Antwort." }
            bigThinking = false
        }
    }

    fun clearBigThought() {
        if (bigThinking) return
        bigThoughtTurns.clear()
        bigThoughtError = null
        bigThoughtAction = null
        bigThoughtNote = ""
    }

    /** Monat, Woche oder Tag: bleibt beim Zurückkommen erhalten. */
    var calendarMode by mutableStateOf(CalendarMode.MONTH)

    /** Ein Termin einer Serie wurde angetippt: erst fragen, ob nur dieser oder die ganze Serie gemeint ist. */
    var seriesQuestion by mutableStateOf<CalendarEvent?>(null)

    /** Beginn des zuletzt angetippten Termins: beim Löschen einer Serie ist dieser Tag schon ausgewählt. */
    var tappedStart = 0L

    fun openEvent(ev: CalendarEvent) {
        tappedStart = ev.start
        if (ev.series) seriesQuestion = ev else editEvent(ev.id)
    }

    fun openOccurrence(ev: CalendarEvent, whole: Boolean) {
        seriesQuestion = null
        viewModelScope.launch {
            Core.call { if (whole) it.editSeries(ev.id) else it.editOccurrence(ev.id, ev.start) }
                .onSuccess { go(Screen.Event(it)) }
                .onFailure { toast(it.message ?: "Termin ließ sich nicht öffnen") }
        }
    }

    /** Termin im Raster verschoben (lange drücken und ziehen). Bei einer Serie wandert nur dieser eine. */
    fun moveEvent(ev: CalendarEvent, newStart: Long) {
        viewModelScope.launch {
            Core.call { it.moveEvent(ev.id, ev.start, newStart) }
                .onSuccess { o -> if (o.message != "Gespeichert" || o.warning.isNotEmpty()) toast(listOf(o.message, o.warning).filter { it.isNotEmpty() }.joinToString(". ")) }
                .onFailure { toast(it.message ?: "Verschieben ging nicht") }
            calendarChanged()
            checkReminders()
        }
    }

    // Erinnerungen: solange die App offen ist, etwa jede halbe Minute nachsehen (wie unter Windows).
    var reminders by mutableStateOf<List<Reminder>>(emptyList())
        private set

    fun checkReminders() {
        if (options.view.isNotEmpty()) return // Bildschirmfotos: keine echten Erinnerungen dazwischen
        viewModelScope.launch { Core.call { it.dueReminders() }.onSuccess { reminders = it } }
    }

    fun reminderDone(r: Reminder, againMinutes: Int) {
        reminders = reminders.filterNot { it.eventId == r.eventId && it.start == r.start }
        if (r.eventId == 0L) return
        viewModelScope.launch {
            Core.call { it.reminderDone(r.eventId, r.start, againMinutes.toUInt()) }
            Reminders.scheduleSoon(Mail42App.app)
            checkReminders()
        }
    }

    /** Neuer Termin; start 0 heißt: nächste volle Stunde. */
    fun newEvent(start: Long) {
        viewModelScope.launch {
            Core.call { it.newEvent(start) }.onSuccess { go(Screen.Event(it)) }
                .onFailure { toast(it.message ?: "Neuer Termin ging nicht") }
        }
    }

    fun editEvent(id: Long) {
        viewModelScope.launch {
            Core.call { it.editEvent(id) }.onSuccess { go(Screen.Event(it)) }
                .onFailure { toast(it.message ?: "Termin ließ sich nicht öffnen") }
        }
    }

    /** Termin aus einer Mail: Betreff als Titel, erkanntes Datum, Text als Notiz. */
    fun eventFromMessage(id: Long) {
        viewModelScope.launch {
            Core.call { it.eventFromMessage(id) }.onSuccess { go(Screen.Event(it)) }
                .onFailure { toast(it.message ?: "Termin aus Mail ging nicht") }
        }
    }

    fun newMail(to: String = "") {
        viewModelScope.launch {
            val accountId = accounts.firstOrNull()?.id ?: return@launch toast("Bitte zuerst ein Konto hinzufügen")
            Core.call { it.newDraft(accountId) }.onSuccess { d ->
                go(Screen.Compose(if (to.isEmpty()) d else d.copy(to = to)))
            }.onFailure { toast(it.message ?: "Neue Mail ging nicht") }
        }
    }

    /** Wohin „Fehler melden“ schreibt (auf dem Gerät gemerkt, nicht im Code: das Repo ist öffentlich). */
    var bugAddress by mutableStateOf("")
        private set
    var askBugAddress by mutableStateOf(false)

    fun changeBugAddress(a: String) {
        bugAddress = a.trim()
        viewModelScope.launch { Core.quiet("Fehler melden") { it.setUiState("bug_address", bugAddress) } }
    }

    /** Fest eingebaute Adresse für Fehlerberichte (aus dem Repo-Geheimnis beim Bauen), sonst leer. */
    val builtInBugAddress: String by lazy { runCatching { de.klug.mail42.core.bugReportAddress() }.getOrDefault("") }

    /** „Fehler melden“: ein Feld für die Beschreibung, dann geht die Mail direkt an den Entwickler. */
    fun reportBug() { askBugAddress = true }

    fun sendBugReport(description: String, address: String) {
        val to = builtInBugAddress.ifEmpty { address.trim() }
        if (!to.contains('@')) return toast("Bitte eine Adresse eintragen")
        if (builtInBugAddress.isEmpty()) changeBugAddress(to)
        val version = runCatching { Mail42App.app.packageManager.getPackageInfo(Mail42App.app.packageName, 0).versionName }.getOrNull() ?: ""
        val info = "Mail42 $version · Android ${android.os.Build.VERSION.RELEASE} · ${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}"
        askBugAddress = false
        viewModelScope.launch {
            val accountId = accounts.firstOrNull()?.id ?: return@launch toast("Bitte zuerst ein Konto hinzufügen")
            Core.call { e ->
                val d = e.newDraft(accountId)
                val first = description.trim().lineSequence().first().take(60)
                e.send(d.copy(to = to, subject = "Mail42 Fehler: $first", body = description.trim() + "\n\n---\n$info\n"))
            }.onSuccess { toast("Danke, der Fehlerbericht ist raus") }
                .onFailure { toast(it.message ?: "Fehlerbericht ging nicht raus") }
        }
    }

    fun reply(id: Long, all: Boolean) {
        viewModelScope.launch {
            Core.call { e ->
                val warning = runCatching { e.replyWarning(id) }.getOrDefault("")
                warning to e.replyDraft(id, all)
            }.onSuccess { (warning, d) ->
                if (warning.isNotEmpty()) toast(warning)
                go(Screen.Compose(d))
            }.onFailure { toast(it.message ?: "Antworten ging nicht") }
        }
    }

    /** Antworten mit einem KI-Baustein: der Text steht schon über der Signatur. */
    fun replyWith(id: Long, text: String) {
        viewModelScope.launch {
            Core.call { it.replyDraftWith(id, text) }.onSuccess { go(Screen.Compose(it)) }
                .onFailure { toast(it.message ?: "Antworten ging nicht") }
        }
    }

    /** Firmenlogos (BIMI) in Liste und Mailkopf, Pro-Einstellung, Standard aus. */
    var senderLogos by mutableStateOf(false)
        private set

    /** Logo je Mail, schon fertig zum Zeichnen. */
    var logos by mutableStateOf<Map<Long, androidx.compose.ui.graphics.ImageBitmap>>(emptyMap())
        private set
    private val logoBitmaps = HashMap<String, androidx.compose.ui.graphics.ImageBitmap?>()
    private var logoJob: kotlinx.coroutines.Job? = null

    fun changeSenderLogos(on: Boolean) {
        senderLogos = on
        viewModelScope.launch {
            Core.quiet("Firmenlogos") { it.setUiState("sender_logos", if (on) "1" else "0") }
            if (on) loadLogos() else logos = emptyMap()
        }
    }

    /** Logos zu den sichtbaren Mails im Hintergrund holen und einmal je Datei entschlüsseln. */
    private fun loadLogos(extra: List<Long> = emptyList()) {
        if (!senderLogos) return
        // Läuft schon eine Abfrage, danach noch einmal nachsehen statt doppelt zu fragen.
        if (logoJob?.isActive == true) {
            logoAgain = true
            logoExtra = (logoExtra + extra).distinct()
            return
        }
        val ids = (allRows.take(400).map { it.id } + extra + logoExtra).distinct().filter { it !in logos }
        logoExtra = emptyList()
        if (ids.isEmpty()) return
        logoJob = viewModelScope.launch {
            val found = Core.call { it.senderLogos(ids) }.getOrDefault(emptyList())
            val decoded = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                found.mapNotNull { l ->
                    val bmp = synchronized(logoBitmaps) {
                        logoBitmaps.getOrPut(l.path) {
                            runCatching { android.graphics.BitmapFactory.decodeFile(l.path)?.asImageBitmap() }.getOrNull()
                        }
                    }
                    bmp?.let { l.messageId to it }
                }
            }
            if (decoded.isNotEmpty()) logos = logos + decoded
            if (logoAgain) {
                logoAgain = false
                logoJob = null
                loadLogos()
            }
        }
    }
    private var logoAgain = false
    private var logoExtra: List<Long> = emptyList()

    /** Für den Mailkopf: Logo dieser einen Mail nachholen, falls sie nicht in der Liste war. */
    fun wantLogo(id: Long) {
        if (senderLogos && id !in logos) loadLogos(listOf(id))
    }

    /** KI von sich aus fragen (Verlauf in einem Satz, Antwort-Bausteine)? Mit eigener KI an, mit Claude nur nach Wahl. */
    var aiAuto by mutableStateOf(false)
        private set

    fun refreshAiAuto() {
        viewModelScope.launch { aiAuto = Core.call { it.aiAuto() }.getOrDefault(false) }
    }

    fun changeAiAuto(on: Boolean) {
        viewModelScope.launch {
            Core.quiet("KI") { it.setUiState("ai_auto", if (on) "1" else "0") }
            aiAuto = Core.call { it.aiAuto() }.getOrDefault(false)
            if (on && !aiAuto) toast("Erst die KI einrichten, dann geht das automatisch")
        }
    }

    /** Mailliste mit KI vereinfacht (Kai): statt der Vorschau eine kurze Einordnung. In Pro abschaltbar. */
    var aiList by mutableStateOf(true)
        private set
    val aiLines = androidx.compose.runtime.mutableStateMapOf<Long, String>()
    private var aiLinesJob: kotlinx.coroutines.Job? = null

    fun changeAiList(on: Boolean) {
        aiList = on
        viewModelScope.launch { Core.quiet("KI") { it.setUiState("ai_list", if (on) "1" else "0") } }
        if (on) loadAiLines()
    }

    /** Gemerkte KI-Zeilen sofort, fehlende für die obersten Mails im Hintergrund (je 20 in einem Aufruf). */
    private fun loadAiLines() {
        if (!aiList || settings?.aiEnabled != true) return
        aiLinesJob?.cancel()
        val ids = allRows.take(300).map { it.id }
        aiLinesJob = viewModelScope.launch {
            Core.call { it.aiListLines(ids, false) }.onSuccess { l -> l.forEach { aiLines[it.id] = it.text } }
            val missing = ids.take(60).filter { it !in aiLines }
            for (batch in missing.chunked(20)) {
                val got = Core.call { it.aiListLines(batch, true) }.getOrNull() ?: break
                got.forEach { aiLines[it.id] = it.text }
                if (got.isEmpty()) break
            }
        }
    }

    /** Mails beim Öffnen von der KI aufbereitet zeigen (Kai, in Pro abschaltbar; „Original“ zeigt sie unverändert). */
    var aiTidy by mutableStateOf(true)
        private set

    fun changeAiTidy(on: Boolean) {
        aiTidy = on
        viewModelScope.launch { Core.quiet("KI") { it.setUiState("ai_tidy", if (on) "1" else "0") } }
    }

    fun forward(id: Long) {
        viewModelScope.launch {
            Core.call { it.forwardDraft(id) }.onSuccess { go(Screen.Compose(it)) }
                .onFailure { toast(it.message ?: "Weiterleiten ging nicht") }
        }
    }

    /** Kai 21.12.2026: mehrere markierte Mails als Anhänge (.eml) in einer neuen Mail weiterleiten. */
    fun forwardMany(ids: List<Long>) {
        if (ids.isEmpty()) return
        viewModelScope.launch {
            Core.call { it.forwardMany(ids) }.onSuccess { endSelection(); go(Screen.Compose(it)) }
                .onFailure { toast(it.message ?: "Weiterleiten ging nicht") }
        }
    }

    fun editDraft(id: Long) {
        viewModelScope.launch {
            Core.call { it.editDraft(id) }.onSuccess { d ->
                if (screen is Screen.Reader) stack.removeAt(stack.lastIndex)
                go(Screen.Compose(d))
            }.onFailure { toast(it.message ?: "Der Entwurf ließ sich nicht öffnen") }
        }
    }

    /** Senden mit Bedenkzeit: Die Mail wartet kurz im Postausgang und lässt sich zurückholen. */
    fun send(draft: Draft) {
        viewModelScope.launch {
            Core.call { it.sendWithUndo(draft) }.onSuccess { entry ->
                closeCompose()
                if (entry.undo) {
                    toast("Wird gesendet …", "Rückgängig") {
                        viewModelScope.launch {
                            Core.call { it.cancelOutbox(entry.id) }.onSuccess { go(Screen.Compose(it)) }
                                .onFailure { toast(it.message ?: "Die Mail ist schon unterwegs") }
                        }
                    }
                } else {
                    toast(entry.error.ifEmpty { "Gesendet" })
                }
            }.onFailure { toast(it.message ?: "Senden ging nicht") }
        }
    }

    fun saveDraft(draft: Draft) {
        viewModelScope.launch {
            Core.call { it.saveDraft(draft) }.onSuccess { toast("Als Entwurf gespeichert") }
                .onFailure { toast(it.message ?: "Entwurf ließ sich nicht speichern") }
            refreshNow()
        }
    }

    fun closeCompose() {
        if (screen is Screen.Compose) stack.removeAt(stack.lastIndex)
    }

    // ---------------------------------------------------------------- Konten

    fun addDemo() {
        viewModelScope.launch {
            Core.call { it.addDemoAccount() }
            refreshNow()
            stack.clear()
            stack.add(Screen.Home)
            startLoops()
        }
    }

    // ---------------------------------------------------------------- Anmeldung im Browser (Google, Microsoft)

    /** Wartet gerade eine Anmeldung im Browser? Lebt im Modell, damit sie den Wechsel in den Browser übersteht. */
    var oauthWaiting by mutableStateOf(false)
        private set
    var oauthError by mutableStateOf("")

    /**
     * Anmeldung im Browser. Mail42 wartet derweil auf einem kleinen Empfänger auf dem Telefon (127.0.0.1),
     * bis Google oder Microsoft dorthin zurückleiten. Läuft im Modell weiter, solange der Browser vorne ist.
     * Gibt es das Konto mit dieser Adresse schon (z. B. mit App-Passwort), meldet es sich ab jetzt so an.
     */
    fun browserSignIn(context: android.content.Context, provider: de.klug.mail42.core.OAuthProvider, name: String, email: String, onDone: (Long) -> Unit) {
        if (oauthWaiting) return
        oauthError = ""
        viewModelScope.launch {
            val url = Core.call { it.oauthBegin(provider, email.trim()) }.getOrElse { oauthError = it.message ?: "Anmeldung ging nicht"; return@launch }
            oauthWaiting = true
            val opened = runCatching {
                context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url)).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            if (opened.isFailure) { oauthWaiting = false; oauthError = "Kein Browser gefunden."; runCatching { Core.e.oauthCancel() }; return@launch }
            val result = Core.call { it.oauthFinish(name.trim(), email.trim()) }
            oauthWaiting = false
            result.onSuccess { id ->
                // Zurück in die App holen, falls der Browser noch vorne ist.
                runCatching {
                    context.startActivity(android.content.Intent(context, MainActivity::class.java)
                        .addFlags(android.content.Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
                }
                onDone(id)
            }.onFailure { oauthError = it.message ?: "Anmeldung fehlgeschlagen" }
        }
    }

    /** Google-Kalender ohne Google-Mailkonto (Kai 13.12.2026): Anmeldung im Browser nur für Kalender und Kontakte. */
    fun googleCalendarSignIn(context: android.content.Context, email: String, onDone: () -> Unit) {
        if (oauthWaiting) return
        oauthError = ""
        viewModelScope.launch {
            val url = Core.call { it.googleCalendarBegin(email.trim()) }.getOrElse { oauthError = it.message ?: "Anmeldung ging nicht"; return@launch }
            oauthWaiting = true
            val opened = runCatching {
                context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url)).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            if (opened.isFailure) { oauthWaiting = false; oauthError = "Kein Browser gefunden."; runCatching { Core.e.oauthCancel() }; return@launch }
            val result = Core.call { it.googleCalendarFinish(email.trim()) }
            oauthWaiting = false
            result.onSuccess { c ->
                runCatching {
                    context.startActivity(android.content.Intent(context, MainActivity::class.java)
                        .addFlags(android.content.Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
                }
                toast("Google verbunden: ${c.calendars} Kalender")
                calendarChanged()
                onDone()
            }.onFailure { oauthError = it.message ?: "Anmeldung fehlgeschlagen" }
        }
    }

    fun cancelBrowserSignIn() {
        runCatching { Core.e.oauthCancel() }
        oauthWaiting = false
    }

    /** Kalender und Kontakte eines Google-Kontos verbinden und einmal holen. */
    fun connectGoogleCalendar(accountId: Long, onDone: () -> Unit = {}) {
        viewModelScope.launch {
            toast("Kalender und Kontakte werden geholt …")
            Core.call { it.connectAccountCalendar(accountId) }
                .onSuccess { c ->
                    toast("Verbunden: ${c.calendars} Kalender, ${c.addressBooks} Adressbücher")
                    calendarChanged()
                }
                .onFailure { toast(it.message ?: "Verbinden ging nicht") }
            onDone()
        }
    }

    var calendarSyncing by mutableStateOf(false)

    /** Kalender und Kontakte jetzt mit den Servern abgleichen; sagt, was passiert ist oder was scheiterte. */
    fun syncCalendarsNow(onDone: () -> Unit = {}) {
        if (calendarSyncing) return
        calendarSyncing = true
        viewModelScope.launch {
            Core.call { it.syncCalendars() }
                .onSuccess { toast(it) }
                .onFailure { toast(it.message ?: "Abgleich ging nicht") }
            calendarSyncing = false
            calendarChanged()
            onDone()
        }
    }

    fun accountAdded() {
        viewModelScope.launch {
            refreshNow()
            stack.clear()
            stack.add(Screen.Home)
            startLoops()
            sync()
        }
    }

    fun removeAccount(id: Long) {
        viewModelScope.launch {
            Core.call { it.removeAccount(id) }.onFailure { toast(it.message ?: "Entfernen ging nicht") }
            refreshNow()
            if (accounts.isEmpty()) {
                stack.clear()
                stack.add(Screen.Welcome)
            }
        }
    }
}

/** Hinterlegtes Anbieterzeichen je Konto ("google", "microsoft", "strato", "klug" oder leer), aus dem Kern. */
object BrandMarks {
    val map = androidx.compose.runtime.mutableStateMapOf<Long, String>()
}

/** Spalten der Liste bei Lesebereich unten (gleiche Kennungen wie am Mac). */
val COLUMN_CHOICES = listOf(
    "wichtig" to "Wichtigkeit (!)", "anhang" to "Anhang", "von" to "Von", "betreff" to "Betreff",
    "vorschau" to "Vorschau hinter dem Betreff", "datum" to "Empfangsdatum", "kategorien" to "Kategorien",
    "zeichen" to "Markiert, angeheftet, beantwortet",
)
val DEFAULT_COLUMNS = listOf("wichtig", "anhang", "von", "betreff", "datum", "kategorien", "zeichen")
/** Breiten in dp. Betreff nimmt den Rest; Wichtigkeit, Anhang und Zeichen sind fest. */
val DEFAULT_WIDTHS = mapOf("wichtig" to 14f, "anhang" to 18f, "von" to 190f, "datum" to 136f, "kategorien" to 120f, "zeichen" to 56f)
val RESIZABLE_COLUMNS = setOf("von", "datum", "kategorien")
