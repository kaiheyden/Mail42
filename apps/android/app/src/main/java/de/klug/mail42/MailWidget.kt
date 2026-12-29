package de.klug.mail42

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import de.klug.mail42.core.WidgetEvent
import de.klug.mail42.core.WidgetSummary

/**
 * Widgets auf dem Handy-Startbildschirm (Kai, 11.12.2026: „schicke Widgets“), alle im OLED-Schwarz der App mit
 * orangem Akzent:
 * - „Eingang“ ([MailWidget]): neue Mails zum Antippen, Neue Mail, Deep Thought, nächster Termin.
 * - „Termine“ ([AgendaWidget]): heutiges Datum und die nächsten Termine in Kalenderfarbe.
 * - „Kompakt“ ([CountWidget]): die Zahl der ungelesenen Mails groß.
 * - „Deep Thought“ ([BigThoughtWidget]): ein Tipp, und Deep Thought hört zu.
 * Sie fragen nie selbst beim Server nach (das kostet Akku), sondern zeigen, was Mail42 gerade weiß, und werden
 * nach jedem Abgleich und beim Verlassen der App neu gezeichnet.
 */
class MailWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = Widgets.later(this, context)
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: android.os.Bundle) = Widgets.later(this, context)

    companion object {
        /** Alle Widgets neu zeichnen. Nicht auf dem Hauptfaden aufrufen (fragt den Kern). */
        fun update(context: Context) = Widgets.updateAll(context)

        /** Im Hintergrund neu zeichnen. */
        fun refresh(context: Context) {
            val app = context.applicationContext
            Thread { runCatching { Widgets.updateAll(app) } }.start()
        }
    }
}

class AgendaWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = Widgets.later(this, context)
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: android.os.Bundle) = Widgets.later(this, context)
}

class CountWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = Widgets.later(this, context)
}

class NextWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = Widgets.later(this, context)
}

class BigThoughtWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = Widgets.later(this, context)
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: android.os.Bundle) = Widgets.later(this, context)
}

object Widgets {
    private const val ORANGE = 0xFFFF8A2B.toInt()

    fun later(receiver: AppWidgetProvider, context: Context) {
        val pending = receiver.goAsync()
        Thread {
            try { updateAll(context) } finally { pending.finish() }
        }.start()
    }

    fun updateAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        fun ids(c: Class<*>) = manager.getAppWidgetIds(ComponentName(context, c))
        val inbox = ids(MailWidget::class.java)
        val agenda = ids(AgendaWidget::class.java)
        val count = ids(CountWidget::class.java)
        val next = ids(NextWidget::class.java)
        val bt = ids(BigThoughtWidget::class.java)
        // Größe in dp (hochkant zählt die größte Höhe und die kleinste Breite).
        fun height(id: Int) = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0)
        fun width(id: Int) = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0)
        for (id in bt) manager.updateAppWidget(id, bigThought(context, width(id).let { it == 0 || it >= 220 }))
        if (inbox.isEmpty() && agenda.isEmpty() && count.isEmpty() && next.isEmpty()) return
        val summary = try {
            Core.open(context).widgetSummary()
        } catch (e: Throwable) {
            Core.log("Widget: $e")
            return
        }
        // So viele Zeilen, wie ganz hineinpassen: nie eine abgeschnittene Zeile am unteren Rand.
        for (id in inbox) manager.updateAppWidget(id, inbox(context, summary, height(id).let { if (it == 0) 4 else ((it - 112) / 56).coerceIn(1, 4) }))
        for (id in agenda) manager.updateAppWidget(id, agenda(context, summary, height(id).let { if (it == 0) 4 else ((it - 120) / 58).coerceIn(1, 5) }))
        if (count.isNotEmpty()) manager.updateAppWidget(count, count(context, summary))
        if (next.isNotEmpty()) manager.updateAppWidget(next, next(context, summary))
    }

    /** Öffnet Mail42 an der richtigen Stelle; `action` wertet [AppModel.widgetAction] aus. */
    private fun open(context: Context, code: Int, action: String): PendingIntent = PendingIntent.getActivity(
        context, code,
        Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra("noIntro", true).putExtra("widget", action),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun color(hex: String): Int =
        runCatching { android.graphics.Color.parseColor(hex) }.getOrDefault(ORANGE)

    private fun whenText(e: WidgetEvent) = if (e.day == "Heute") e.time else "${e.day} ${e.time}"

    private val MAILS = listOf(
        listOf(R.id.mail0, R.id.mail0_from, R.id.mail0_text, R.id.mail0_time, R.id.mail0_av, R.id.mail0_ini),
        listOf(R.id.mail1, R.id.mail1_from, R.id.mail1_text, R.id.mail1_time, R.id.mail1_av, R.id.mail1_ini),
        listOf(R.id.mail2, R.id.mail2_from, R.id.mail2_text, R.id.mail2_time, R.id.mail2_av, R.id.mail2_ini),
        listOf(R.id.mail3, R.id.mail3_from, R.id.mail3_text, R.id.mail3_time, R.id.mail3_av, R.id.mail3_ini),
    )

    /** Ruhige Farben für die Absenderkreise, fest je Absender. */
    private val AVATAR = intArrayOf(0xFF3B7BFF.toInt(), 0xFFFF8A1F.toInt(), 0xFF2BAE66.toInt(), 0xFF8E4EC6.toInt(), 0xFFE0566B.toInt(), 0xFF1FA3B8.toInt())

    private fun initials(name: String): String {
        val parts = name.split(' ', '-', '.').filter { it.isNotBlank() && it[0].isLetter() }
        return when {
            parts.size >= 2 -> "${parts[0][0]}${parts[1][0]}".uppercase()
            parts.size == 1 -> parts[0].take(2).uppercase()
            else -> "?"
        }
    }

    /** Lichtschein nach Tageszeit: morgens mehr Blau, abends mehr Orange (Kai 20.12.2026, Stil A). */
    private fun glass(): Int = when (java.time.LocalTime.now().hour) {
        in 5..10 -> R.drawable.widget_glass_morning
        in 11..16 -> R.drawable.widget_glass_day
        else -> R.drawable.widget_glass_evening
    }

    /** „in 25 Min“ für einen Termin von heute, der bald anfängt; sonst leer. */
    private fun soon(e: WidgetEvent?): String {
        if (e == null || e.day != "Heute") return ""
        val t = runCatching { java.time.LocalTime.parse(e.time) }.getOrNull() ?: return ""
        val min = java.time.Duration.between(java.time.LocalTime.now(), t).toMinutes()
        return when {
            min < 0 -> ""
            min == 0L -> "jetzt"
            min < 60 -> "in $min Min"
            min < 180 -> "in ${min / 60} Std ${if (min % 60 > 0) "${min % 60} Min" else ""}".trim()
            else -> ""
        }
    }

    fun inbox(context: Context, s: WidgetSummary, rows: Int = 3): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.widget_mail42)
        v.setTextViewText(R.id.unread, s.unread.toString())
        v.setInt(android.R.id.background, "setBackgroundResource", glass())
        MAILS.forEachIndexed { i, ids ->
            val (row, from, text, time) = ids
            val m = if (i < rows) s.mails.getOrNull(i) else null
            v.setViewVisibility(row, if (m == null) View.GONE else View.VISIBLE)
            if (m != null) {
                v.setTextViewText(from, m.sender)
                v.setTextViewText(text, m.title)
                v.setTextViewText(time, m.time)
                v.setInt(ids[4], "setColorFilter", AVATAR[(m.sender.hashCode() and 0x7fffffff) % AVATAR.size])
                v.setTextViewText(ids[5], initials(m.sender))
                v.setOnClickPendingIntent(row, open(context, 100 + i, "message:${m.messageId}"))
            }
        }
        v.setViewVisibility(R.id.empty, if (s.mails.isEmpty()) View.VISIBLE else View.GONE)
        v.setOnClickPendingIntent(android.R.id.background, open(context, 111, "inbox"))
        v.setOnClickPendingIntent(R.id.compose, open(context, 112, "compose"))
        v.setOnClickPendingIntent(R.id.bigthought, open(context, 113, "bigthought"))
        return v
    }

    private val EVENTS = listOf(
        listOf(R.id.ev0, R.id.ev0_bar, R.id.ev0_title, R.id.ev0_sub),
        listOf(R.id.ev1, R.id.ev1_bar, R.id.ev1_title, R.id.ev1_sub),
        listOf(R.id.ev2, R.id.ev2_bar, R.id.ev2_title, R.id.ev2_sub),
        listOf(R.id.ev3, R.id.ev3_bar, R.id.ev3_title, R.id.ev3_sub),
        listOf(R.id.ev4, R.id.ev4_bar, R.id.ev4_title, R.id.ev4_sub),
    )

    fun agenda(context: Context, s: WidgetSummary, rows: Int = 4): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.widget_agenda)
        v.setInt(android.R.id.background, "setBackgroundResource", glass())
        val today = java.time.LocalDate.now()
        val de = java.util.Locale.GERMAN
        v.setTextViewText(R.id.weekday, today.dayOfWeek.getDisplayName(java.time.format.TextStyle.FULL, de).uppercase(de))
        v.setTextViewText(R.id.daynum, today.dayOfMonth.toString())
        v.setTextViewText(R.id.month, today.month.getDisplayName(java.time.format.TextStyle.SHORT, de).trimEnd('.'))
        val soon = soon(s.events.firstOrNull())
        v.setViewVisibility(R.id.soon, if (soon.isEmpty()) View.GONE else View.VISIBLE)
        v.setTextViewText(R.id.soon, soon)
        EVENTS.forEachIndexed { i, ids ->
            val e = if (i < rows) s.events.getOrNull(i) else null
            v.setViewVisibility(ids[0], if (e == null) View.GONE else View.VISIBLE)
            if (e != null) {
                v.setInt(ids[1], "setColorFilter", color(e.color))
                val time = if (e.time == "ganztägig") "Ganztägig" else e.time
                val day = if (e.day == "Heute") "" else e.day + " "
                v.setTextViewText(ids[2], "$day$time  ${e.title}")
                val sub = listOf(e.location, if (e.end.isNotBlank() && e.time != "ganztägig") "bis ${e.end}" else "").filter { it.isNotBlank() }.joinToString(" · ")
                v.setTextViewText(ids[3], sub)
                v.setViewVisibility(ids[3], if (sub.isEmpty()) View.GONE else View.VISIBLE)
            }
        }
        v.setViewVisibility(R.id.empty, if (s.events.isEmpty()) View.VISIBLE else View.GONE)
        v.setOnClickPendingIntent(android.R.id.background, open(context, 120, "calendar"))
        v.setOnClickPendingIntent(R.id.add_event, open(context, 121, "new-event"))
        return v
    }

    fun next(context: Context, s: WidgetSummary): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.widget_next)
        v.setInt(android.R.id.background, "setBackgroundResource", glass())
        val e = s.events.firstOrNull()
        v.setTextViewText(R.id.`when`, if (e == null) "TERMINE" else whenText(e).uppercase())
        v.setTextViewText(R.id.next_title, e?.title ?: "Keine Termine")
        v.setTextViewText(R.id.next_soon, soon(e).ifEmpty { e?.location ?: "Freie Bahn." })
        v.setOnClickPendingIntent(android.R.id.background, open(context, 150, "calendar"))
        return v
    }

    fun count(context: Context, s: WidgetSummary): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.widget_count)
        v.setInt(android.R.id.background, "setBackgroundResource", glass())
        v.setTextViewText(R.id.unread, s.unread.toString())
        v.setTextViewText(R.id.unread_label, if (s.unread == 0u) "alles gelesen" else "ungelesen")
        v.setOnClickPendingIntent(android.R.id.background, open(context, 130, "inbox"))
        return v
    }

    fun bigThought(context: Context, wide: Boolean = true): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.widget_bigthought)
        // Schmal: nur Funke und Schriftzug, ohne Knopf für Neue Mail.
        v.setViewVisibility(R.id.compose, if (wide) View.VISIBLE else View.GONE)
        if (!wide) v.setTextViewText(R.id.bt_title, "DEEP\nTHOUGHT")
        v.setOnClickPendingIntent(android.R.id.background, open(context, 140, "bigthought"))
        v.setOnClickPendingIntent(R.id.compose, open(context, 141, "compose"))
        return v
    }
}
