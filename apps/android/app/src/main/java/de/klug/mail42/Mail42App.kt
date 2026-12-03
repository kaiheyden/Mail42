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

        /** Holt alle 15 Minuten (so oft erlaubt Android es) neue Mails, auch wenn die App zu ist. */
        fun scheduleBackgroundSync(context: Context) {
            val request = PeriodicWorkRequestBuilder<SyncWorker>(15, TimeUnit.MINUTES)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .build()
            WorkManager.getInstance(context)
                .enqueueUniquePeriodicWork("abgleich", ExistingPeriodicWorkPolicy.KEEP, request)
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
            if (report.newMessages > 0u && !Mail42App.visible && engine.settings().notifications) {
                notifyNew(ctx, report.newMessages.toInt())
            }
            Result.success()
        } catch (e: Exception) {
            Core.log("Hintergrund: ${e.message}")
            Result.retry()
        }
    }

    private fun notifyNew(ctx: Context, count: Int) {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val open = PendingIntent.getActivity(
            ctx, 0,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                .putExtra("view", "list"),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val text = if (count == 1) "Keine Panik. 1 neue Mail." else "Keine Panik. $count neue Mails."
        val notification = NotificationCompat.Builder(ctx, Mail42App.CHANNEL)
            .setSmallIcon(R.drawable.ic_launcher_foreground)
            .setContentTitle("Mail42")
            .setContentText(text)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        try {
            NotificationManagerCompat.from(ctx).notify(42, notification)
        } catch (e: SecurityException) {
            Core.log("Benachrichtigung: ${e.message}")
        }
    }
}
