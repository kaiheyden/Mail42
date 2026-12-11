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
 * - „Eingang“ ([MailWidget]): neue Mails zum Antippen, Neue Mail, Big Thought, nächster Termin.
 * - „Termine“ ([AgendaWidget]): heutiges Datum und die nächsten Termine in Kalenderfarbe.
 * - „Kompakt“ ([CountWidget]): die Zahl der ungelesenen Mails groß.
 * - „Big Thought“ ([BigThoughtWidget]): ein Tipp, und Big Thought hört zu.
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
        val bt = ids(BigThoughtWidget::class.java)
        // Größe in dp (hochkant zählt die größte Höhe und die kleinste Breite).
        fun height(id: Int) = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0)
        fun width(id: Int) = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0)
        for (id in bt) manager.updateAppWidget(id, bigThought(context, width(id).let { it == 0 || it >= 220 }))
        if (inbox.isEmpty() && agenda.isEmpty() && count.isEmpty()) return
        val summary = try {
            Core.open(context).widgetSummary()
        } catch (e: Throwable) {
            Core.log("Widget: $e")
            return
        }
        // So viele Zeilen, wie ganz hineinpassen: nie eine abgeschnittene Zeile am unteren Rand.
        for (id in inbox) manager.updateAppWidget(id, inbox(context, summary, height(id).let { if (it == 0) 4 else ((it - 120) / 48).coerceIn(1, 4) }))
        for (id in agenda) manager.updateAppWidget(id, agenda(context, summary, height(id).let { if (it == 0) 4 else ((it - 92) / 48).coerceIn(1, 5) }))
        if (count.isNotEmpty()) manager.updateAppWidget(count, count(context, summary))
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
        listOf(R.id.mail0, R.id.mail0_from, R.id.mail0_text, R.id.mail0_time),
        listOf(R.id.mail1, R.id.mail1_from, R.id.mail1_text, R.id.mail1_time),
        listOf(R.id.mail2, R.id.mail2_from, R.id.mail2_text, R.id.mail2_time),
        listOf(R.id.mail3, R.id.mail3_from, R.id.mail3_text, R.id.mail3_time),
    )

    fun inbox(context: Context, s: WidgetSummary, rows: Int = 3): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.widget_mail42)
        v.setTextViewText(R.id.unread, s.unread.toString())
        MAILS.forEachIndexed { i, (row, from, text, time) ->
            val m = if (i < rows) s.mails.getOrNull(i) else null
            v.setViewVisibility(row, if (m == null) View.GONE else View.VISIBLE)
            if (m != null) {
                v.setTextViewText(from, m.sender)
                v.setTextViewText(text, m.title)
                v.setTextViewText(time, m.time)
                v.setOnClickPendingIntent(row, open(context, 100 + i, "message:${m.messageId}"))
            }
        }
        v.setViewVisibility(R.id.empty, if (s.mails.isEmpty()) View.VISIBLE else View.GONE)
        // Der nächste Termin nur, wenn unten noch Platz ist (oder gar keine Mail wartet).
        val next = s.events.firstOrNull()?.takeIf { s.mails.size < rows || rows >= 3 }
        v.setViewVisibility(R.id.next, if (next == null) View.GONE else View.VISIBLE)
        if (next != null) {
            v.setTextViewText(R.id.next_when, whenText(next))
            v.setTextViewText(R.id.next_text, next.title)
            v.setInt(R.id.next_bar, "setColorFilter", color(next.color))
            v.setOnClickPendingIntent(R.id.next, open(context, 110, "calendar"))
        }
        v.setOnClickPendingIntent(R.id.widget_root, open(context, 111, "inbox"))
        v.setOnClickPendingIntent(R.id.compose, open(context, 112, "compose"))
        v.setOnClickPendingIntent(R.id.bigthought, open(context, 113, "bigthought"))
        return v
    }

    private val EVENTS = listOf(
        listOf(R.id.ev0, R.id.ev0_bar, R.id.ev0_start, R.id.ev0_end, R.id.ev0_title, R.id.ev0_sub),
        listOf(R.id.ev1, R.id.ev1_bar, R.id.ev1_start, R.id.ev1_end, R.id.ev1_title, R.id.ev1_sub),
        listOf(R.id.ev2, R.id.ev2_bar, R.id.ev2_start, R.id.ev2_end, R.id.ev2_title, R.id.ev2_sub),
        listOf(R.id.ev3, R.id.ev3_bar, R.id.ev3_start, R.id.ev3_end, R.id.ev3_title, R.id.ev3_sub),
        listOf(R.id.ev4, R.id.ev4_bar, R.id.ev4_start, R.id.ev4_end, R.id.ev4_title, R.id.ev4_sub),
    )

    fun agenda(context: Context, s: WidgetSummary, rows: Int = 4): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.widget_agenda)
        v.setTextViewText(R.id.today, s.today)
        EVENTS.forEachIndexed { i, ids ->
            val e = if (i < rows) s.events.getOrNull(i) else null
            v.setViewVisibility(ids[0], if (e == null) View.GONE else View.VISIBLE)
            if (e != null) {
                v.setInt(ids[1], "setColorFilter", color(e.color))
                v.setTextViewText(ids[2], if (e.time == "ganztägig") "Tag" else e.time)
                v.setTextViewText(ids[3], e.end)
                v.setTextViewText(ids[4], e.title)
                val sub = listOf(if (e.day == "Heute") "" else e.day, e.location).filter { it.isNotBlank() }.joinToString(" · ")
                v.setTextViewText(ids[5], sub)
                v.setViewVisibility(ids[5], if (sub.isEmpty()) View.GONE else View.VISIBLE)
            }
        }
        v.setViewVisibility(R.id.empty, if (s.events.isEmpty()) View.VISIBLE else View.GONE)
        v.setOnClickPendingIntent(R.id.widget_root, open(context, 120, "calendar"))
        v.setOnClickPendingIntent(R.id.add_event, open(context, 121, "new-event"))
        return v
    }

    fun count(context: Context, s: WidgetSummary): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.widget_count)
        v.setTextViewText(R.id.unread, s.unread.toString())
        v.setTextViewText(R.id.unread_label, if (s.unread == 0u) "alles gelesen" else "ungelesen")
        val next = s.events.firstOrNull()
        v.setViewVisibility(R.id.next_line, if (next == null) View.GONE else View.VISIBLE)
        if (next != null) v.setTextViewText(R.id.next_line, "${whenText(next)} · ${next.title}")
        v.setOnClickPendingIntent(R.id.widget_root, open(context, 130, "inbox"))
        return v
    }

    fun bigThought(context: Context, wide: Boolean = true): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.widget_bigthought)
        // Schmal: nur Funke und Schriftzug, ohne Knopf für Neue Mail.
        v.setViewVisibility(R.id.compose, if (wide) View.VISIBLE else View.GONE)
        if (!wide) v.setTextViewText(R.id.bt_title, "BIG\nTHOUGHT")
        v.setOnClickPendingIntent(R.id.widget_root, open(context, 140, "bigthought"))
        v.setOnClickPendingIntent(R.id.compose, open(context, 141, "compose"))
        return v
    }
}
