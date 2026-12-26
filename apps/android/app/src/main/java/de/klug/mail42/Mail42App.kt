package de.klug.mail42

import android.Manifest
import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

class Mail42App : Application() {
    override fun onCreate() {
        super.onCreate()
        app = this
        Reminders.createChannel(this)
        Reminders.scheduleSoon(this)
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, "Neue Mails", NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = "Meldet neue Mails, wenn Mail42 im Hintergrund ist"
            }
        )
    }

    companion object {
        const val CHANNEL = "neue-mails"

        /** Für Stellen ohne eigenen Context (z. B. den Wecker neu stellen nach einer Änderung im Kalender). */
        lateinit var app: Mail42App
            private set

        /** Ist die App gerade sichtbar? Dann meldet der Hintergrundabgleich nichts. */
        @Volatile
        var visible = false

        /** Die offene App hört hier, wenn der Dauer-Dienst neue Mails abgeglichen hat (Zahl der neuen). */
        @Volatile
        var onNewMail: ((Int) -> Unit)? = null
        /** Welche Konten beim letzten Abgleich des Dienstes nicht erreichbar waren (für die leise Zeile). */
        var onOffline: ((List<String>) -> Unit)? = null

        /** Holt alle 15 Minuten (so oft erlaubt Android es) neue Mails, auch wenn die App zu ist. */
        fun scheduleBackgroundSync(context: Context) {
            val request = PeriodicWorkRequestBuilder<SyncWorker>(15, TimeUnit.MINUTES)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .build()
            WorkManager.getInstance(context)
                .enqueueUniquePeriodicWork("abgleich", ExistingPeriodicWorkPolicy.KEEP, request)
            scheduleBriefing(context)
        }

        /** Deep Thought als Morgenbriefing: jeden Morgen gegen 7:30 Uhr eine kurze Meldung, was heute ansteht. */
        fun scheduleBriefing(context: Context) {
            val now = java.time.ZonedDateTime.now()
            var next = now.withHour(7).withMinute(30).withSecond(0).withNano(0)
            if (!next.isAfter(now)) next = next.plusDays(1)
            val delay = java.time.Duration.between(now, next).toMinutes()
            val request = PeriodicWorkRequestBuilder<BriefingWorker>(24, TimeUnit.HOURS)
                .setInitialDelay(delay, TimeUnit.MINUTES)
                .build()
            WorkManager.getInstance(context)
                .enqueueUniquePeriodicWork("morgenbriefing", ExistingPeriodicWorkPolicy.KEEP, request)
        }
    }
}

/** Abgleich im Hintergrund: holt Mails, verschickt Fälliges und meldet Neues. */
class SyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val ctx = applicationContext
        return try {
            val engine = Core.open(ctx)
            if (engine.accounts().isEmpty()) return Result.success()
            engine.sendDue()
            val report = engine.syncAll()
            engine.pushChanges()
            Reminders.schedule(ctx) // Termine können sich beim Abgleich geändert haben
            MailWidget.update(ctx)
            // Nur Wichtiges meldet sich (Kai): keine Newsletter, kein „noreply“, nichts doppelt.
            val worth = engine.mailsToNotify()
            if (worth.isNotEmpty() && !Mail42App.visible && engine.settings().notifications) {
                notifyNew(ctx, worth)
            }
            if (!Mail42App.visible && engine.settings().notifications) notifySuggestion(ctx, engine)
            Result.success()
        } catch (e: Exception) {
            Core.log("Hintergrund: ${e.message}")
            Result.retry()
        }
    }

    /** Hat Deep Thought einen neuen Vorschlag, meldet er ihn einmal (pro Vorschlag nur ein Mal). */
    private fun notifySuggestion(ctx: Context, engine: de.klug.mail42.core.MailEngine) {
        val all = runCatching { engine.bigThoughtSuggestions(3u) }.getOrDefault(emptyList())
        val told = runCatching { engine.uiState("bt_notified") }.getOrDefault("").lines().filter { it.isNotBlank() }
        val fresh = all.firstOrNull { it.key !in told } ?: return
        runCatching { engine.setUiState("bt_notified", (told + fresh.key).takeLast(200).joinToString("\n")) }
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val open = PendingIntent.getActivity(
            ctx, 1,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                .putExtra("noIntro", true),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification = NotificationCompat.Builder(ctx, Mail42App.CHANNEL)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setContentTitle("Deep Thought: ${fresh.title}")
            .setContentText(fresh.detail)
            .setStyle(NotificationCompat.BigTextStyle().bigText(fresh.detail))
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        try {
            NotificationManagerCompat.from(ctx).notify(4242, notification)
        } catch (e: SecurityException) {
            Core.log("Benachrichtigung: ${e.message}")
        }
    }

}

/** Das Morgenbriefing von Deep Thought als Meldung, mit „Vorlesen“. Abschaltbar in den Einstellungen. */
class BriefingWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val ctx = applicationContext
        try {
            val engine = Core.open(ctx)
            if (engine.accounts().isEmpty() || !engine.settings().notifications) return Result.success()
            if (runCatching { engine.uiState("briefing") }.getOrDefault("") == "0") return Result.success()
            // Erst kurz abgleichen, damit das Briefing aktuell ist.
            runCatching { engine.syncInbox() }
            val text = engine.morningBriefing()
            if (text.isEmpty()) return Result.success()
            if (Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) return Result.success()
            fun intent(code: Int, speak: Boolean) = PendingIntent.getActivity(
                ctx, code,
                Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    .putExtra("noIntro", true).apply { if (speak) putExtra("speak", text) },
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val notification = NotificationCompat.Builder(ctx, Mail42App.CHANNEL)
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setContentTitle("Deep Thought · Dein Morgen")
                .setContentText(text)
                .setStyle(NotificationCompat.BigTextStyle().bigText(text))
                .setContentIntent(intent(20, false))
                .addAction(0, "Vorlesen", intent(21, true))
                .setAutoCancel(true)
                .build()
            NotificationManagerCompat.from(ctx).notify(4243, notification)
        } catch (e: Exception) {
            Core.log("Morgenbriefing: ${e.message}")
        }
        return Result.success()
    }
}

/**
 * Meldet neue Mails: jede Mail als eigene Meldung mit „Löschen“ und „Antworten“ (Kai 16.12.2026),
 * bei mehreren zusätzlich eine Sammelmeldung, unter der Android sie bündelt. Antippen öffnet die Mail.
 */
internal fun notifyNew(ctx: Context, mails: List<de.klug.mail42.core.MessageRow>) {
    if (Build.VERSION.SDK_INT >= 33 &&
        ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
    ) return
    val manager = NotificationManagerCompat.from(ctx)
    val shown = mails.take(MailActions.MAX_SINGLE)
    try {
        for (m in shown) manager.notify(MailActions.notificationId(m.id), MailActions.single(ctx, m, grouped = mails.size > 1))
        if (mails.size > 1) {
            val open = PendingIntent.getActivity(
                ctx, 0,
                Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    .putExtra("widget", "inbox"),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val style = NotificationCompat.InboxStyle().also { st -> mails.take(6).forEach { m -> st.addLine("${m.sender}: ${m.subject}") } }
            val summary = NotificationCompat.Builder(ctx, Mail42App.CHANNEL)
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setContentTitle("${mails.size} neue Mails")
                .setContentText(mails.joinToString(", ") { it.sender })
                .setStyle(style)
                .setContentIntent(open)
                .setGroup(MailActions.GROUP)
                .setGroupSummary(true)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_SUMMARY)
                .setAutoCancel(true)
                .build()
            manager.notify(42, summary)
        } else {
            manager.cancel(42)
        }
    } catch (e: SecurityException) {
        Core.log("Benachrichtigung: ${e.message}")
    }
}
