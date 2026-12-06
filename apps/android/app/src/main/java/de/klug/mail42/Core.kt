package de.klug.mail42

import android.content.Context
import android.system.Os
import de.klug.mail42.core.Mail42Exception
import de.klug.mail42.core.MailEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Zugriff auf den gemeinsamen Rust-Kern. Der Kern läuft einmal pro App; alle Aufrufe gehen im Hintergrund
 * an ihn, damit die Oberfläche nie hängt.
 */
object Core {
    @Volatile
    private var engine: MailEngine? = null
    private lateinit var dataDir: File

    @Synchronized
    fun open(context: Context): MailEngine {
        engine?.let { return it }
        dataDir = File(context.filesDir, "mail42").apply { mkdirs() }
        // Der Kern spricht TLS über OpenSSL. Android legt seine vertrauenswürdigen Zertifikate in diesem
        // Ordner ab, im Format, das OpenSSL versteht.
        try {
            Os.setenv("SSL_CERT_DIR", "/system/etc/security/cacerts", true)
        } catch (e: Exception) {
            log("SSL_CERT_DIR: ${e.message}")
        }
        val e = MailEngine.open(dataDir.absolutePath)
        engine = e
        return e
    }

    val e: MailEngine get() = engine ?: error("Kern nicht gestartet")

    /** Ruft den Kern im Hintergrund auf. Fehler kommen als lesbarer Text zurück. */
    suspend fun <T> call(work: (MailEngine) -> T): Result<T> = withContext(Dispatchers.IO) {
        try {
            Result.success(work(e))
        } catch (ex: Mail42Exception) {
            log("Kern: ${ex.message}")
            Result.failure(Problem(ex.message ?: "Unbekannter Fehler"))
        } catch (ex: Exception) {
            log("Fehler: $ex")
            Result.failure(Problem(ex.message ?: ex.toString()))
        }
    }

    /** Wie [call], aber ohne Ergebnis; Fehler landen nur im Protokoll. */
    suspend fun quiet(what: String, work: (MailEngine) -> Unit) {
        call(work).onFailure { log("$what: ${it.message}") }
    }

    private val stamp = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.GERMANY)

    fun log(text: String) {
        try {
            if (::dataDir.isInitialized) {
                File(dataDir, "mail42.log").appendText("${stamp.format(Date())} $text\n")
            }
        } catch (_: Exception) {
            // Das Protokoll ist nur eine Hilfe, nie ein Grund für einen Absturz.
        }
        android.util.Log.i("Mail42", text)
    }
}

/** Ein Fehler mit einem Satz, den man Menschen zeigen kann. */
class Problem(message: String) : Exception(message)
