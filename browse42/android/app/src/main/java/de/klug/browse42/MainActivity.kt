package de.klug.browse42

import android.app.Activity
import android.app.DownloadManager
import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import android.app.UiModeManager
import android.app.role.RoleManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.print.PrintAttributes
import android.print.PrintManager
import android.provider.MediaStore
import android.view.WindowManager
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import java.io.File

/** Zusatz im Aufruf von Mail42: die Adresse des Mailkontos. */
const val MAIL_ACCOUNT = "de.klug.browse42.MAIL_ACCOUNT"

class MainActivity : ComponentActivity() {
    private val b get() = App.browser
    private var files: ValueCallback<Array<Uri>>? = null
    private var photo: Uri? = null
    private var rightsDone: ((Boolean) -> Unit)? = null
    private var rightsAny = false
    private var unlocked: (() -> Unit)? = null
    private var unlockedUntil = 0L
    private var opened: ((Uri) -> Unit)? = null

    private val pickFiles = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { r ->
        val picked = WebChromeClient.FileChooserParams.parseResult(r.resultCode, r.data)?.takeIf { it.isNotEmpty() }
            ?: r.data?.clipData?.let { c -> Array(c.itemCount) { c.getItemAt(it).uri } }?.takeIf { r.resultCode == RESULT_OK && it.isNotEmpty() }
            ?: photo?.takeIf { r.resultCode == RESULT_OK && (File(cacheDir, "foto/${it.lastPathSegment}").length() > 0) }?.let { arrayOf(it) }
        files?.onReceiveValue(picked); files = null; photo = null
    }
    private val askRights = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { r -> val f = rightsDone; rightsDone = null; f?.invoke(if (rightsAny) r.values.any { it } else r.values.all { it }) }
    private val unlock = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { r -> val f = unlocked; unlocked = null; if (r.resultCode == RESULT_OK) { unlockedUntil = System.currentTimeMillis() + 300_000; f?.invoke() } }
    private val open = registerForActivityResult(ActivityResultContracts.OpenDocument()) { u -> val f = opened; opened = null; if (u != null) f?.invoke(u) }
    private var said: ((String?) -> Unit)? = null
    private val listen = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { r -> val f = said; said = null; f?.invoke(r.data?.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()?.trim()?.ifEmpty { null }) }
    /** Spracheingabe von Android. Liefert null, wenn nichts gesagt wurde. */
    fun hear(prompt: String, then: (String?) -> Unit) {
        said = then; val i = Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH).putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL, android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM).putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE, "de-DE").putExtra(android.speech.RecognizerIntent.EXTRA_PROMPT, prompt)
        runCatching { listen.launch(i) }.onFailure { said = null; then(null); b.say("Auf diesem Handy gibt es keine Spracheingabe.") }
    }
    private val role = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { b.version++ }

    private val downloaded = object : BroadcastReceiver() {
        override fun onReceive(context: Context, i: Intent) {
            b.version++; val id = i.getLongExtra(DownloadManager.EXTRA_DOWNLOAD_ID, -1)
            Downloads.list(b).firstOrNull { it.id == id }?.let { d -> if (d.state == DownloadItem.State.DONE) b.say("Fertig: ${d.name}", "Öffnen") { Downloads.open(b, d) } else if (d.state == DownloadItem.State.FAILED) b.say("Der Download von ${d.name} hat nicht geklappt.") }
        }
    }

    /** Vor Android 12 gibt es keinen Hell/Dunkel-Schalter je App, dort überschreibt ihn die Activity selbst. */
    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
        val t = App.browser.settings.theme.value
        if (Build.VERSION.SDK_INT < 31 && t != 0) applyOverrideConfiguration(Configuration().apply { uiMode = if (t == 2) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO })
    }
    fun setTheme42(mode: Int) {
        b.settings.theme.value = mode
        if (Build.VERSION.SDK_INT >= 31) getSystemService(UiModeManager::class.java).setApplicationNightMode(when (mode) { 1 -> UiModeManager.MODE_NIGHT_NO; 2 -> UiModeManager.MODE_NIGHT_YES; else -> UiModeManager.MODE_NIGHT_AUTO }) else recreate()
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // Kopf und Fuß sind immer schwarz, also immer helle Systemsymbole.
        val black = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        enableEdgeToEdge(black, black)
        Web.activity = this
        if (b.tabs.isEmpty()) Web.cleanProfiles()
        b.restore()
        if (state == null) handle(intent) else b.active?.let(b::select)
        ContextCompat.registerReceiver(this, downloaded, IntentFilter(DownloadManager.ACTION_DOWNLOAD_COMPLETE), ContextCompat.RECEIVER_EXPORTED)
        setContent { Theme { Root(b, this) } }
        b.daily()
    }
    override fun onNewIntent(i: Intent) { super.onNewIntent(i); handle(i) }
    private fun handle(i: Intent) {
        // „Deep Thought“ im Menü über markiertem Text, auch in anderen Apps.
        if (i.action == Intent.ACTION_PROCESS_TEXT) { val t = i.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString(); if (!t.isNullOrBlank()) { b.editing = false; b.menu = false; b.active?.let { if (it.web == null) b.select(it) }; b.talk.open(t) }; return }
        val text = when (i.action) {
            Intent.ACTION_VIEW -> i.dataString?.takeIf(Urls::isWeb)
            Intent.ACTION_WEB_SEARCH -> i.getStringExtra("query")
            Intent.ACTION_SEND -> i.getStringExtra(Intent.EXTRA_TEXT)?.let { t -> Regex("https?://\\S+").find(t)?.value ?: t.take(500) }
            else -> null
        }
        if (text.isNullOrBlank()) { b.active?.let { if (it.web == null) b.select(it) }; return }
        val url = Urls.resolve(text, b.settings.engine.value)?.url ?: return
        b.editing = false; b.menu = false
        // Mail42 nennt das Konto, in dem die Mail liegt.
        val account = i.getStringExtra(MAIL_ACCOUNT)?.trim()?.lowercase()?.takeIf { it.length <= 254 && Regex("[^\\s@|<>\"]+@[^\\s@|<>\"]+").matches(it) }
        if (account != null && i.action == Intent.ACTION_VIEW) return b.openMail(url, account)
        if (b.active?.let { it.url.isEmpty() && !it.isPrivate } == true) b.load(url) else b.newTab(url, false)
        b.active?.external = i.action != Intent.ACTION_MAIN && i.getStringExtra("from") == null
    }

    override fun onStart() { super.onStart(); b.awake(); b.tabs.forEach { it.web?.onResume() }; b.active?.web?.resumeTimers() }
    override fun onStop() { super.onStop(); b.shoot(); b.tabs.forEach { it.web?.onPause() }; b.active?.web?.pauseTimers(); b.save()
        if (Web.activity === this) b.rest(); Web.flush(); unlockedUntil = 0 }
    override fun onDestroy() {
        unregisterReceiver(downloaded)
        if (Web.activity === this) { b.asks.toList().forEach { it.cancel() }; b.asks.clear(); b.fullscreen = null; files?.onReceiveValue(null); b.sleepAll(); Web.activity = null }
        super.onDestroy()
    }
    @Deprecated("Deprecated in Java")
    override fun onTrimMemory(level: Int) { super.onTrimMemory(level); @Suppress("DEPRECATION") if (level == TRIM_MEMORY_RUNNING_CRITICAL || level >= TRIM_MEMORY_MODERATE) b.trim(1) else if (level == TRIM_MEMORY_RUNNING_LOW) b.trim(3) }

    // ---------- Android-Dinge für Seiten und Oberfläche ----------
    fun rights(names: List<String>, any: Boolean = false, done: (Boolean) -> Unit) {
        val missing = names.filter { ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isEmpty() || any && missing.size < names.size) return done(true)
        rightsDone?.invoke(false); rightsAny = any; rightsDone = done; askRights.launch(missing.toTypedArray())
    }
    fun chooseFiles(p: WebChromeClient.FileChooserParams, cb: ValueCallback<Array<Uri>>) {
        files?.onReceiveValue(null); files = cb
        val types = p.acceptTypes.flatMap { it.split(',') }.map(String::trim).filter(String::isNotEmpty)
        val images = types.any { it.startsWith("image/") || it in setOf(".jpg", ".jpeg", ".png") }
        val pick = Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_ALLOW_MULTIPLE, p.mode == WebChromeClient.FileChooserParams.MODE_OPEN_MULTIPLE)
        val mimes = types.mapNotNull { if (it.startsWith(".")) android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(it.drop(1).lowercase()) else it.takeIf { t -> '/' in t } }.distinct()
        // Unbekannte Endungen: lieber alles zeigen, als die passende Datei auszublenden.
        pick.type = if (mimes.size == 1 && types.size == 1) mimes[0] else "*/*"
        if (mimes.size > 1 && mimes.size == types.size) pick.putExtra(Intent.EXTRA_MIME_TYPES, mimes.toTypedArray())
        fun show(camera: Boolean) {
            val shot = if (camera) runCatching {
                val f = File(cacheDir, "foto").apply { mkdirs(); listFiles()?.forEach { if (System.currentTimeMillis() - it.lastModified() > 864e5) it.delete() } }.resolve("foto-${System.currentTimeMillis()}.jpg")
                photo = FileProvider.getUriForFile(this, "$packageName.dateien", f)
                Intent(MediaStore.ACTION_IMAGE_CAPTURE).putExtra(MediaStore.EXTRA_OUTPUT, photo).addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            }.getOrNull() else null
            val i = if (shot != null && p.isCaptureEnabled) shot else Intent.createChooser(pick, "Datei auswählen").apply { if (shot != null) putExtra(Intent.EXTRA_INITIAL_INTENTS, arrayOf(shot)) }
            runCatching { pickFiles.launch(i) }.onFailure { files?.onReceiveValue(null); files = null; b.say("Keine App zum Auswählen gefunden.") }
        }
        if (images) rights(listOf(android.Manifest.permission.CAMERA)) { show(it) } else show(false)
    }
    /** Passwörter nur nach Fingerabdruck, Gesicht oder PIN des Handys. Gilt fünf Minuten, höchstens bis man die App verlässt. */
    fun unlock(why: String = "Passwort anzeigen", now: Boolean = false, then: () -> Unit) {
        val k = getSystemService(KeyguardManager::class.java)
        if (!k.isDeviceSecure || !now && System.currentTimeMillis() < unlockedUntil) return then()
        // Ab Android 11 als Blatt über der Seite, davor als eigener Bildschirm.
        if (Build.VERSION.SDK_INT >= 30) return BiometricPrompt.Builder(this).setTitle(why).setConfirmationRequired(false)
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG or BiometricManager.Authenticators.DEVICE_CREDENTIAL).build()
            .authenticate(CancellationSignal(), mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult) { unlockedUntil = System.currentTimeMillis() + 300_000; then() }
            })
        unlocked = then
        @Suppress("DEPRECATION") unlock.launch(k.createConfirmDeviceCredentialIntent("Browse42", why))
    }
    fun openFile(vararg types: String, then: (Uri) -> Unit) { opened = then; runCatching { open.launch(arrayOf(*types)) }.onFailure { b.say("Keine App zum Auswählen gefunden.") } }
    fun share(url: String, title: String = "") = startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url).putExtra(Intent.EXTRA_SUBJECT, title), null))
    fun print(t: Tab) { t.web?.let { val name = t.name.take(80); getSystemService(PrintManager::class.java).print(name, it.createPrintDocumentAdapter(name), PrintAttributes.Builder().build()) } }
    fun pin(t: Tab) {
        val icon = t.icon?.let { i -> val s = android.graphics.Bitmap.createBitmap(216, 216, android.graphics.Bitmap.Config.ARGB_8888); android.graphics.Canvas(s).apply { drawColor(android.graphics.Color.WHITE); drawBitmap(i, null, android.graphics.Rect(66, 66, 150, 150), android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG)) }; IconCompat.createWithAdaptiveBitmap(s) } ?: IconCompat.createWithResource(this, R.mipmap.ic_launcher)
        val i = Intent(this, MainActivity::class.java).setAction(Intent.ACTION_VIEW).setData(Uri.parse(t.url)).putExtra("from", "start")
        if (!ShortcutManagerCompat.requestPinShortcut(this, ShortcutInfoCompat.Builder(this, "seite-" + t.url.hashCode()).setShortLabel(t.name.take(40)).setIcon(icon).setIntent(i).build(), null)) b.say("Dein Startbildschirm erlaubt das nicht.")
    }
    val isDefault get() = packageManager.resolveActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com")), PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName == packageName
    fun becomeDefault() {
        val r = if (Build.VERSION.SDK_INT >= 29) getSystemService(RoleManager::class.java).takeIf { it.isRoleAvailable(RoleManager.ROLE_BROWSER) }?.createRequestRoleIntent(RoleManager.ROLE_BROWSER) else null
        runCatching { role.launch(r ?: Intent(android.provider.Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS)) }
    }
    fun fullscreen(on: Boolean) {
        WindowCompat.getInsetsController(window, window.decorView).apply { systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE; if (on) hide(WindowInsetsCompat.Type.systemBars()) else show(WindowInsetsCompat.Type.systemBars()) }
        if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        requestedOrientation = if (on) ActivityInfo.SCREEN_ORIENTATION_FULL_USER else ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
    }
    fun secret(on: Boolean) = if (on) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE) else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    fun copy(text: String, sensitive: Boolean = false) {
        val clip = android.content.ClipData.newPlainText("Browse42", text)
        if (sensitive) clip.description.extras = android.os.PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
        getSystemService(android.content.ClipboardManager::class.java).setPrimaryClip(clip); if (Build.VERSION.SDK_INT < 33) b.say("Kopiert")
    }
}
