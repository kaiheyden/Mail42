package de.klug.mail42

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.RemoteInput
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * „Löschen“ und „Antworten“ direkt in der Meldung einer neuen Mail (Kai 16.12.2026).
 * Löschen legt die Mail im Hintergrund in den Papierkorb, ohne die App zu öffnen.
 * Antworten nimmt den Text in der Meldung entgegen und schickt ihn als ganz normale Antwort
 * (mit Signatur und zitiertem Verlauf) über den Postausgang, mit der eingestellten Rückholzeit.
 */
object MailActions {
    const val GROUP = "mail42.neu"
    const val MAX_SINGLE = 8
    private const val ACTION_DELETE = "de.klug.mail42.MAIL_DELETE"
    private const val ACTION_REPLY = "de.klug.mail42.MAIL_REPLY"
    private const val EXTRA_ID = "message"
    const val REPLY_KEY = "antwort"

    fun notificationId(messageId: Long): Int = 50_000 + (messageId % 1_000_000).toInt()

    /** Eine Meldung für genau eine Mail, mit den beiden Knöpfen. */
    fun single(ctx: Context, m: de.klug.mail42.core.MessageRow, grouped: Boolean): android.app.Notification {
        val nid = notificationId(m.id)
        val open = PendingIntent.getActivity(
            ctx, nid,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                .putExtra("widget", "message:${m.id}"),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val delete = PendingIntent.getBroadcast(
            ctx, nid,
            Intent(ctx, MailActionReceiver::class.java).setAction(ACTION_DELETE).putExtra(EXTRA_ID, m.id),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        // Für die Texteingabe muss der Auftrag veränderbar sein, sonst kommt der Text nicht an.
        val reply = PendingIntent.getBroadcast(
            ctx, nid,
            Intent(ctx, MailActionReceiver::class.java).setAction(ACTION_REPLY).putExtra(EXTRA_ID, m.id),
            PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val input = RemoteInput.Builder(REPLY_KEY).setLabel("Antwort an ${m.sender}").build()
        val replyAction = NotificationCompat.Action.Builder(R.drawable.ic_launcher_monochrome, "Antworten", reply)
            .addRemoteInput(input)
            .setAllowGeneratedReplies(false)
            .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
            .build()
        val deleteAction = NotificationCompat.Action.Builder(R.drawable.ic_launcher_monochrome, "Löschen", delete)
            .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_DELETE)
            .setShowsUserInterface(false)
            .build()
        val text = listOf(m.subject, m.preview).filter { it.isNotBlank() }.joinToString("\n")
        return NotificationCompat.Builder(ctx, Mail42App.CHANNEL)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setContentTitle(m.sender)
            .setContentText(m.subject)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(open)
            .addAction(deleteAction)
            .addAction(replyAction)
            .setAutoCancel(true)
            .setWhen(if (m.timestamp > 0) m.timestamp * 1000 else System.currentTimeMillis())
            .apply { if (grouped) setGroup(GROUP).setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_SUMMARY) }
            .build()
    }

    internal fun handle(ctx: Context, intent: Intent) {
        val id = intent.getLongExtra(EXTRA_ID, 0L)
        if (id == 0L) return
        val engine = Core.open(ctx)
        val manager = NotificationManagerCompat.from(ctx)
        when (intent.action) {
            ACTION_DELETE -> {
                val wait = runCatching { engine.deleteMessages(listOf(id)).undoSeconds.toLong() }
                    .onFailure { Core.log("Löschen aus Meldung: ${it.message}") }.getOrDefault(0L)
                manager.cancel(notificationId(id))
                dropSummaryIfAlone(ctx)
                // Nach der Rückholzeit des Kerns zum Server, auch bei geschlossener App.
                schedule(ctx, wait + 1)
                MailWidget.update(ctx)
            }
            ACTION_REPLY -> {
                val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(REPLY_KEY)?.toString()?.trim().orEmpty()
                if (text.isEmpty()) { manager.cancel(notificationId(id)); return }
                val result = runCatching {
                    val draft = engine.replyDraftWith(id, text)
                    engine.sendWithUndo(draft)
                }
                result.onSuccess { entry ->
                    // Die Meldung bestätigt kurz und verschwindet dann; gesendet wird nach der Rückholzeit.
                    confirm(ctx, id, if (entry.error.isNotEmpty()) entry.error else "Antwort wird gesendet")
                    schedule(ctx, (entry.due - System.currentTimeMillis() / 1000 + 1).coerceIn(1L, 600L))
                }.onFailure {
                    Core.log("Antworten aus Meldung: ${it.message}")
                    confirm(ctx, id, "Antworten ging nicht. Bitte in Mail42 öffnen.")
                }
            }
        }
    }

    /** Kurze Bestätigung an Stelle der Meldung, damit Android den Eingabe-Kreisel beendet. */
    private fun confirm(ctx: Context, id: Long, text: String) {
        val n = NotificationCompat.Builder(ctx, Mail42App.CHANNEL)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setContentText(text)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setTimeoutAfter(4000)
            .setAutoCancel(true)
            .build()
        try {
            NotificationManagerCompat.from(ctx).notify(notificationId(id), n)
        } catch (e: SecurityException) {
            Core.log("Benachrichtigung: ${e.message}")
        }
    }

    /** Ist nur noch die Sammelmeldung übrig, verschwindet sie auch. */
    private fun dropSummaryIfAlone(ctx: Context) {
        val nm = ctx.getSystemService(android.app.NotificationManager::class.java) ?: return
        val left = nm.activeNotifications.count { it.notification.group == GROUP && it.id != 42 }
        if (left == 0) nm.cancel(42)
    }

    /** Postausgang und Änderungen kurz danach zum Server, auch wenn die App geschlossen ist. */
    private fun schedule(ctx: Context, seconds: Long) {
        val request = OneTimeWorkRequestBuilder<OutboxWorker>().setInitialDelay(seconds, TimeUnit.SECONDS).build()
        WorkManager.getInstance(ctx).enqueueUniqueWork("meldung-senden", ExistingWorkPolicy.REPLACE, request)
    }
}

/** Ein Knopf in der Meldung wurde getippt. */
class MailActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val done = goAsync()
        val ctx = context.applicationContext
        thread(name = "meldung") {
            try {
                MailActions.handle(ctx, intent)
            } catch (e: Exception) {
                Core.log("Meldung: ${e.message}")
            } finally {
                done.finish()
            }
        }
    }
}

/** Schickt Fälliges aus dem Postausgang und Änderungen (Papierkorb) zum Server. */
class OutboxWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = try {
        val engine = Core.open(applicationContext)
        engine.sendDue()
        engine.pushChanges()
        MailWidget.update(applicationContext)
        Result.success()
    } catch (e: Exception) {
        Core.log("Postausgang aus Meldung: ${e.message}")
        Result.retry()
    }
}
