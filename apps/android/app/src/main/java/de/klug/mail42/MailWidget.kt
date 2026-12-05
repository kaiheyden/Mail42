package de.klug.mail42

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews

/**
 * Widget auf dem Handy-Startbildschirm: Zahl der ungelesenen Mails, die neuesten davon und die nächsten
 * Termine. Es fragt nie selbst beim Server nach (das kostet Akku), sondern zeigt, was Mail42 gerade weiß,
 * und wird nach jedem Abgleich und beim Verlassen der App neu gezeichnet.
 */
class MailWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val pending = goAsync()
        Thread {
            try { update(context) } finally { pending.finish() }
        }.start()
    }

    companion object {
        private val MAILS = listOf(
            Triple(R.id.mail0, R.id.mail0_text, R.id.mail0_time),
            Triple(R.id.mail1, R.id.mail1_text, R.id.mail1_time),
            Triple(R.id.mail2, R.id.mail2_text, R.id.mail2_time),
            Triple(R.id.mail3, R.id.mail3_text, R.id.mail3_time),
        )
        private val EVENTS = listOf(R.id.event0, R.id.event1, R.id.event2)

        /** Alle Widgets neu zeichnen. Nicht auf dem Hauptfaden aufrufen (fragt den Kern). */
        fun update(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, MailWidget::class.java))
            if (ids.isEmpty()) return
            val summary = try {
                Core.open(context).widgetSummary()
            } catch (e: Throwable) {
                Core.log("Widget: $e")
                return
            }
            val views = RemoteViews(context.packageName, R.layout.widget_mail42)
            views.setTextViewText(R.id.unread, summary.unread.toString())
            MAILS.forEachIndexed { i, (row, text, time) ->
                val m = summary.mails.getOrNull(i)
                views.setViewVisibility(row, if (m == null) View.GONE else View.VISIBLE)
                if (m != null) {
                    views.setTextViewText(text, "${m.sender} · ${m.title}")
                    views.setTextViewText(time, m.time)
                }
            }
            views.setViewVisibility(R.id.empty, if (summary.mails.isEmpty()) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.events_line, if (summary.events.isEmpty()) View.GONE else View.VISIBLE)
            EVENTS.forEachIndexed { i, id ->
                val e = summary.events.getOrNull(i)
                views.setViewVisibility(id, if (e == null) View.GONE else View.VISIBLE)
                if (e != null) views.setTextViewText(id, "${e.day} ${e.time} · ${e.title}")
            }
            val open = PendingIntent.getActivity(
                context, 7,
                Intent(context, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    .putExtra("view", "list").putExtra("noIntro", true),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            views.setOnClickPendingIntent(R.id.widget_root, open)
            manager.updateAppWidget(ids, views)
        }

        /** Im Hintergrund neu zeichnen. */
        fun refresh(context: Context) {
            val app = context.applicationContext
            Thread { runCatching { update(app) } }.start()
        }
    }
}
