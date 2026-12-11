package de.klug.mail42

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import kotlin.concurrent.thread

/**
 * Termin-Erinnerungen auch bei geschlossener App: Der Kern sagt, wann die nächste fällig wird, Android
 * weckt Mail42 genau dann, und es erscheint eine Benachrichtigung mit „In 5 Minuten“ und „OK“.
 * Ist die App offen, zeigt sie die Erinnerung selbst als Karte oben (wie unter Windows und auf dem Mac).
 */
object Reminders {
    const val CHANNEL = "termine"
    private const val ACTION_FIRE = "de.klug.mail42.ERINNERUNG"
    private const val ACTION_LATER = "de.klug.mail42.ERINNERUNG_SPAETER"
    private const val ACTION_OK = "de.klug.mail42.ERINNERUNG_OK"

    fun createChannel(context: Context) {
        context.getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "Termine", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Erinnert vor Terminen aus dem Kalender"
            }
        )
    }

    /** Stellt den Wecker auf die nächste Erinnerung (oder nimmt ihn weg, wenn keine ansteht). Im Hintergrund aufrufen. */
    fun schedule(context: Context) {
        val ctx = context.applicationContext
        val at = try {
            Core.open(ctx).nextReminderAt()
        } catch (e: Exception) {
            Core.log("Erinnerung planen: ${e.message}")
            return
        }
        val alarm = ctx.getSystemService(AlarmManager::class.java)
        val pending = PendingIntent.getBroadcast(
            ctx, 4200, Intent(ctx, ReminderReceiver::class.java).setAction(ACTION_FIRE),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        alarm.cancel(pending)
        if (at <= 0L) return
        val millis = at * 1000
        try {
            if (Build.VERSION.SDK_INT < 31 || alarm.canScheduleExactAlarms()) {
                alarm.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, millis, pending)
            } else {
                alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, millis, pending)
            }
        } catch (e: SecurityException) {
            alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, millis, pending)
        }
    }

    /** Wie [schedule], aber ohne die Oberfläche aufzuhalten. */
    fun scheduleSoon(context: Context) {
        val ctx = context.applicationContext
        thread(name = "erinnerung") { schedule(ctx) }
    }

    internal fun handle(ctx: Context, intent: Intent) {
        val engine = Core.open(ctx)
        when (intent.action) {
            ACTION_LATER, ACTION_OK -> {
                val id = intent.getLongExtra("event", 0)
                val start = intent.getLongExtra("start", 0)
                engine.reminderDone(id, start, if (intent.action == ACTION_LATER) 5u else 0u)
                NotificationManagerCompat.from(ctx).cancel(tag(id, start), 0)
            }
            else -> if (!Mail42App.visible) {
                for (r in engine.dueReminders()) notify(ctx, r)
            }
        }
        schedule(ctx)
    }

    private fun tag(id: Long, start: Long) = "termin-$id-$start"

    private fun notify(ctx: Context, r: de.klug.mail42.core.Reminder) {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        fun action(what: String, code: Int) = PendingIntent.getBroadcast(
            ctx, code,
            Intent(ctx, ReminderReceiver::class.java).setAction(what).putExtra("event", r.eventId).putExtra("start", r.start),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val base = ((r.eventId * 31 + r.start) % 100_000).toInt() * 2
        val open = PendingIntent.getActivity(
            ctx, base,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                .putExtra("view", "calendar"),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val text = listOf(r.whenLabel, r.location).filter { it.isNotEmpty() }.joinToString(" · ")
        val n = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setContentTitle(r.title.ifEmpty { "Termin" })
            .setContentText("${r.distance.replaceFirstChar { it.uppercase() }} · $text")
            .setStyle(NotificationCompat.BigTextStyle().bigText("${r.distance.replaceFirstChar { it.uppercase() }}\n$text"))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(open)
            .setAutoCancel(true)
            .addAction(0, "In 5 Minuten", action(ACTION_LATER, base + 1))
            .addAction(0, "OK", action(ACTION_OK, base + 2))
            .build()
        try {
            NotificationManagerCompat.from(ctx).notify(tag(r.eventId, r.start), 0, n)
        } catch (e: SecurityException) {
            Core.log("Erinnerung: ${e.message}")
        }
    }
}

/** Der Wecker ist abgelaufen, oder jemand hat in der Benachrichtigung „In 5 Minuten“ / „OK“ getippt. */
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val done = goAsync()
        val ctx = context.applicationContext
        thread(name = "erinnerung") {
            try {
                Reminders.handle(ctx, intent)
            } catch (e: Exception) {
                Core.log("Erinnerung: ${e.message}")
            } finally {
                done.finish()
            }
        }
    }
}

/** Nach dem Neustart des Telefons oder einem Update den Wecker wieder stellen. */
class ReminderBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val done = goAsync()
        val ctx = context.applicationContext
        thread(name = "erinnerung") {
            try {
                Reminders.schedule(ctx)
                // Nach dem Neustart des Handys oder einem Update gleich wieder verbunden sein.
                runCatching { PushService.sync(ctx) }
            } finally { done.finish() }
        }
    }
}
