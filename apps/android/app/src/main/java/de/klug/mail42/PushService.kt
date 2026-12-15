package de.klug.mail42

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Neue Mails sofort, auch wenn Mail42 zu ist (Kai, 11.12.2026: „andere Apps bekommen Mails fast instant“).
 * Ohne eigenen Push-Server geht das auf Android nur so, wie es auch Thunderbird und K-9 machen: Ein Dienst im
 * Vordergrund hält die IMAP-IDLE-Verbindung offen. Meldet der Server etwas, wird nur der Posteingang
 * abgeglichen, dann kommt die Meldung (oder in der offenen App die Liste). Android verlangt dafür ein
 * dauerhaftes, leises Symbol in der Leiste; der Kanal ist auf „minimal“ gestellt und lässt sich ausblenden.
 * Abschaltbar unter Einstellungen › Mails (UiState `push_always`, Standard an).
 */
class PushService : Service() {
    @Volatile private var running = false
    private var worker: Thread? = null
    private var netCallback: ConnectivityManager.NetworkCallback? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val note = notification(this)
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(ID, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(ID, note)
            }
        } catch (e: Exception) {
            // Etwa wenn Android den Start aus dem Hintergrund nicht erlaubt: dann bleibt es beim 15-Minuten-Abgleich.
            Core.log("Push-Dienst: ${e.message}")
            stopSelf()
            return START_NOT_STICKY
        }
        if (!running) {
            running = true
            active = true
            watchNetwork()
            worker = Thread({ loop() }, "mail42-push").also { it.start() }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        active = false
        netCallback?.let { cb -> runCatching { getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(cb) } }
        netCallback = null
        Thread { runCatching { Core.open(applicationContext).stopWaiting() } }.start()
        super.onDestroy()
    }

    private fun loop() {
        val ctx = applicationContext
        val engine = try { Core.open(ctx) } catch (e: Throwable) { Core.log("Push-Dienst: $e"); stopSelf(); return }
        var quiet = 0
        // Gleich zu Beginn einmal abgleichen: Was ankam, während keine Verbindung bestand, ist sofort da.
        check(ctx)
        while (running) {
            if (runCatching { engine.accounts().isEmpty() }.getOrDefault(true)) { Thread.sleep(60_000); continue }
            // Alle 90 s meldet sich die Verbindung kurz beim Server (hält sie über Mobilfunk am Leben); eine neue
            // Mail meldet der Server sofort, unabhängig davon.
            val changed = runCatching { engine.waitForMailEvery(25u * 60u, 90u) }.getOrDefault(false)
            if (!running) break
            if (changed) {
                quiet = 0
                check(ctx)
            } else if (++quiet > 3) {
                Thread.sleep(30_000) // Server ohne Verbindung: nicht im Kreis drehen
            }
        }
    }

    /** Posteingang abgleichen und melden, was neu ist. Hält das Handy so lange wach. */
    private fun check(ctx: Context) {
        val lock = getSystemService(PowerManager::class.java)
            ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "mail42:abgleich")
        lock?.acquire(60_000)
        try {
            val engine = Core.open(ctx)
            runCatching { engine.sendDue() }
            val report = engine.syncInbox()
            val n = report.newMessages.toInt()
            MailWidget.update(ctx)
            Mail42App.onOffline?.invoke(report.offline)
            // Wie beim 15-Minuten-Abgleich: immer abhaken, was gemeldet wäre, aber nur melden, wenn die App zu ist.
            val worth = if (n > 0) runCatching { engine.mailsToNotify() }.getOrDefault(emptyList()) else emptyList()
            if (Mail42App.visible) {
                Mail42App.onNewMail?.invoke(n)
            } else if (worth.isNotEmpty() && engine.settings().notifications) {
                notifyNew(ctx, worth)
            }
        } catch (e: Exception) {
            Core.log("Push-Abgleich: ${e.message}")
        } finally {
            runCatching { if (lock?.isHeld == true) lock.release() }
        }
    }

    /** Netz zurück oder gewechselt (WLAN ↔ Mobilfunk): sofort nachsehen und die Verbindung neu aufbauen. */
    private fun watchNetwork() {
        val cm = getSystemService(ConnectivityManager::class.java) ?: return
        var first = true
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (first) { first = false; return }
                Thread {
                    runCatching { Core.open(applicationContext).stopWaiting() }
                    check(applicationContext)
                }.start()
            }
        }
        runCatching { cm.registerDefaultNetworkCallback(cb); netCallback = cb }
    }

    companion object {
        /** Wartet der Dienst gerade auf neue Mails? Dann braucht die offene App keine eigene Verbindung. */
        @Volatile
        var active = false

        const val CHANNEL = "verbindung"
        private const val ID = 4200

        /** Ist die dauerhafte Verbindung eingeschaltet? (Standard an) */
        fun enabled(ctx: Context): Boolean =
            runCatching { Core.open(ctx).uiState("push_always") }.getOrDefault("") != "0"

        /** Startet den Dienst, wenn eingeschaltet und ein Konto da ist; sonst hält er an. Nicht auf dem Hauptfaden. */
        fun sync(ctx: Context) {
            val app = ctx.applicationContext
            val want = enabled(app) && runCatching { Core.open(app).accounts().isNotEmpty() }.getOrDefault(false)
            val intent = Intent(app, PushService::class.java)
            if (want) {
                runCatching { ContextCompat.startForegroundService(app, intent) }
                    .onFailure { Core.log("Push-Dienst nicht gestartet: ${it.message}") }
            } else {
                app.stopService(intent)
            }
        }

        private fun notification(ctx: Context): Notification {
            val manager = ctx.getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Verbindung für neue Mails", NotificationManager.IMPORTANCE_MIN).apply {
                    description = "Hält die Verbindung zum Mailserver, damit neue Mails sofort ankommen. Lässt sich hier ausblenden."
                    setShowBadge(false)
                }
            )
            val open = PendingIntent.getActivity(
                ctx, 4200,
                Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    .putExtra("noIntro", true).putExtra("widget", "inbox"),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            return NotificationCompat.Builder(ctx, CHANNEL)
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setContentTitle("Mail42 ist verbunden")
                .setContentText("Neue Mails kommen sofort an")
                .setPriority(NotificationCompat.PRIORITY_MIN)
                .setCategory(NotificationCompat.CATEGORY_SERVICE)
                .setOngoing(true)
                .setShowWhen(false)
                .setContentIntent(open)
                .build()
        }
    }
}
