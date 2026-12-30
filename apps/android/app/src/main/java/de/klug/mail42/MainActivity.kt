package de.klug.mail42

import android.Manifest
import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.ui.graphics.toArgb
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material3.Snackbar
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.core.view.WindowCompat
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import de.klug.mail42.core.FontScale
import de.klug.mail42.core.ThemeMode
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val model: AppModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
        )
        try {
            Core.open(applicationContext)
        } catch (e: Throwable) {
            Core.log("Start: $e")
            setContent { StartFailed(e.message ?: e.toString()) }
            return
        }
        // Tempo: ein Anzeigefenster für Mails schon vorbereiten, sobald die App kurz nichts zu tun hat.
        MailWebPool.warmLater(this)
        model.start(
            LaunchOptions(
                demo = intent.getBooleanExtra("demo", false),
                view = intent.getStringExtra("view") ?: "",
                theme = intent.getStringExtra("theme") ?: "",
                density = intent.getStringExtra("density") ?: "",
                funMode = intent.getStringExtra("fun") ?: "",
                noIntro = intent.getBooleanExtra("noIntro", false),
            )
        )
        handleMailto(intent)
        handleSpeak(intent)
        handleWidget(intent)
        Mail42App.scheduleBackgroundSync(applicationContext)
        if (!intent.getBooleanExtra("demo", false)) {
            Thread { PushService.sync(applicationContext) }.start()
            model.askBattery = { askBatteryOnce(force = true) }
            askBatteryOnce(force = false)
        }
        if (Build.VERSION.SDK_INT >= 33 && !intent.getBooleanExtra("demo", false)) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
        setContent { Root(model, this) }
        // Erst zeichnen, wenn die erste Seite feststeht: Sonst blitzt kurz eine leere Fläche auf, bevor die
        // (oft helle) Startseite kommt (Kai, 11.12.2026). Höchstens 3 s, damit nichts hängen bleibt.
        val since = android.os.SystemClock.uptimeMillis()
        val content = findViewById<android.view.View>(android.R.id.content)
        content.viewTreeObserver.addOnPreDrawListener(object : android.view.ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                if (model.screen == null && android.os.SystemClock.uptimeMillis() - since < 3000) return false
                content.viewTreeObserver.removeOnPreDrawListener(this)
                return true
            }
        })
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleMailto(intent)
        handleSpeak(intent)
        handleWidget(intent)
    }

    /**
     * Für die Sofort-Zustellung muss Mail42 vom Akkusparen ausgenommen sein, sonst trennt Android die Verbindung
     * im Ruhezustand. Fragt einmal (oder wenn der Schalter eingeschaltet wird), nur bei eingeschalteter Verbindung.
     */
    private fun askBatteryOnce(force: Boolean) {
        Thread {
            val e = runCatching { Core.open(applicationContext) }.getOrNull() ?: return@Thread
            if (!PushService.enabled(applicationContext) || e.accounts().isEmpty()) return@Thread
            val pm = getSystemService(android.os.PowerManager::class.java) ?: return@Thread
            if (pm.isIgnoringBatteryOptimizations(packageName)) return@Thread
            if (!force && runCatching { e.uiState("push_battery_asked") }.getOrDefault("") == "1") return@Thread
            runCatching { e.setUiState("push_battery_asked", "1") }
            runOnUiThread {
                runCatching {
                    startActivity(
                        Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                            .setData(android.net.Uri.parse("package:$packageName")),
                    )
                }.onFailure { Core.log("Akku-Ausnahme: ${it.message}") }
            }
        }.start()
    }

    /** Ein Tipp auf ein Widget: Mail, Neue Mail, Kalender, Deep Thought. */
    private fun handleWidget(intent: Intent?) {
        val action = intent?.getStringExtra("widget") ?: return
        intent.removeExtra("widget")
        model.widgetAction(action)
    }

    /** „Vorlesen“ aus dem Morgenbriefing. */
    private fun handleSpeak(intent: Intent?) {
        val text = intent?.getStringExtra("speak") ?: return
        intent.removeExtra("speak")
        model.speakText(text)
    }

    private fun handleMailto(intent: Intent?) {
        val data = intent?.data ?: return
        if (data.scheme == "mailto") model.newMail(data.schemeSpecificPart.substringBefore('?'))
    }

    override fun onStart() {
        super.onStart()
        Mail42App.visible = true
        model.startPush()
    }

    override fun onStop() {
        super.onStop()
        Mail42App.visible = false
        model.stopPush()
        model.flush()
        MailWidget.refresh(this)
    }

}

@Composable
private fun Root(model: AppModel, activity: MainActivity) {
    val rootView = androidx.compose.ui.platform.LocalView.current
    androidx.compose.runtime.SideEffect { model.screenshot = { snapshotOf(rootView) } }
    val s = model.settings
    val systemDark = isSystemInDarkTheme()
    val dark = when (s?.themeMode) {
        ThemeMode.DARK -> true
        ThemeMode.LIGHT -> false
        else -> systemDark
    }
    val fontScale = s?.fontScale ?: FontScale.MEDIUM
    val palettes = remember(fontScale) {
        val e = Core.e
        Palette.from(e.theme(false), fontScale) to Palette.from(e.theme(true), fontScale)
    }
    val screen = model.screen
    // Tablet (Kai, 12.12.2026): breit genug für Liste + Lesefenster nebeneinander, quer zusätzlich feste Seitenleiste.
    val widthDp = androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp
    model.wide = widthDp >= 700
    model.sideFixed = widthDp >= 1000
    // Die Startseite ist wie im Leitstand dunkel, wenn so eingestellt.
    fun darkFor(sc: Screen?) = dark || sc is Screen.Home || (sc is Screen.Settings && model.settingsDark) || sc is Screen.Intro || sc is Screen.Game || sc is Screen.BigThought
    val screenDark = darkFor(screen)
    val palette = if (screenDark) palettes.second else palettes.first
    model.readerDark = darkFor(Screen.Reader(0L))

    SideEffect {
        val bars = WindowCompat.getInsetsController(activity.window, activity.window.decorView)
        // Die Mailliste hat oben einen schwarzen Kopf: dann helle Symbole in der Statusleiste.
        val blackTop = ((screen is Screen.Mail || (model.wide && screen is Screen.Reader)) && !model.selecting) || screen is Screen.Calendar
        bars.isAppearanceLightStatusBars = !screenDark && !blackTop
        bars.isAppearanceLightNavigationBars = !screenDark
        // Fenstergrund wie die Seite, damit beim Wechsel nie ein dunkler Rand durchscheint.
        if (screen != null && screen !is Screen.Intro) activity.window.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(palette.background.toArgb()))
    }

    BackHandler(enabled = model.canGoBack) {
        model.back()
    }

    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(Unit) {
        model.toasts.collect { t ->
            launch {
                snackbar.currentSnackbarData?.dismiss()
                val result = snackbar.showSnackbar(
                    t.text,
                    actionLabel = t.action,
                    duration = if (t.action != null) SnackbarDuration.Long else SnackbarDuration.Short,
                )
                if (result == SnackbarResult.ActionPerformed) t.onAction?.invoke()
            }
        }
    }

    M42Theme(palette) {
        CompositionLocalProvider(LocalPlayful provides model.playful) {
        // Beim Start weich vom dunklen Startbild in die erste Seite blenden (Kai, 11.12.2026: nicht so hart).
        var shown by remember { androidx.compose.runtime.mutableStateOf(false) }
        LaunchedEffect(screen != null) { if (screen != null) shown = true }
        val behind by androidx.compose.animation.animateColorAsState(
            if (screen is Screen.Intro || !shown) hex("#04060D") else palette.background,
            if (shown) tween(550, easing = FastOutSlowInEasing) else Motion.spec(), label = "grund",
        )
        Box(Modifier.fillMaxSize().background(behind)) {
            AnimatedContent(
                targetState = screen,
                transitionSpec = {
                    // Alle Seitenwechsel gleich lang und gleich weich (Motion in Ui.kt). Mail öffnen: das Lesefenster
                    // gleitet von rechts herein, die Liste weicht leicht zurück; zurück spiegelbildlich. Sonst ruhiges
                    // Überblenden, die neue Seite wächst kaum merklich heran.
                    // Kai 13.12.2026: auch Kalender, Einstellungen & Co. (etwa aus der Seitenleiste) gleiten weich
                    // herein statt hart aufzugehen. Tiefer hinein = von rechts, zurück = von links.
                    fun rank(s: Screen?): Int = when (s) {
                        null, Screen.Intro, Screen.Welcome -> -1
                        Screen.Home -> 0
                        Screen.Mail -> 1
                        is Screen.Compose, is Screen.Event, is Screen.Rules, Screen.Game -> 3
                        else -> 2
                    }
                    val opening = initialState != null && rank(targetState) > rank(initialState) && rank(initialState) >= 0
                    val closing = rank(targetState) < rank(initialState) && rank(targetState) >= 0
                    when {
                        // Der allererste Bildschirm blendet weich aus dem dunklen Startbild auf.
                        initialState == null -> fadeIn(tween(550, easing = FastOutSlowInEasing)) togetherWith ExitTransition.None
                        opening -> (slideInHorizontally(Motion.spec()) { it / 3 } + fadeIn(Motion.spec())) togetherWith
                            (slideOutHorizontally(Motion.spec()) { -it / 8 } + fadeOut(Motion.spec()))
                        closing -> (slideInHorizontally(Motion.spec()) { -it / 8 } + fadeIn(Motion.spec())) togetherWith
                            (slideOutHorizontally(Motion.spec()) { it / 3 } + fadeOut(Motion.spec()))
                        else -> (fadeIn(Motion.spec()) + androidx.compose.animation.scaleIn(Motion.spec(), initialScale = 0.97f)) togetherWith
                            (fadeOut(Motion.spec()) + androidx.compose.animation.scaleOut(Motion.spec(), targetScale = 1.02f))
                    }
                },
                // Nebeneinander sind Liste und Lesefenster eine Seite: kein Wechsel-Übergang zwischen beiden.
                contentKey = { it?.let { s -> if (model.wide && s is Screen.Reader) Screen.Mail::class else s::class } },
                label = "ansicht",
            ) { current ->
                // Jede Seite behält während des Übergangs ihre eigenen Farben: Die dunkle Startseite wird beim
                // Ausblenden nicht schlagartig hell (das wirkte abrupt).
                val own = if (darkFor(current)) palettes.second else palettes.first
                M42Theme(own) {
                Box(Modifier.fillMaxSize().background(if (current is Screen.Intro || current == null) hex("#04060D") else own.background)) {
                when (current) {
                    null -> Box(Modifier.fillMaxSize().background(hex("#04060D")))
                    Screen.Intro -> IntroScreen(onStart = { model.finishIntro() }, onGame = { model.openGame() }, onPanik = { model.setPlayfulQuiet(true) }, onPerformance = { model.startPerformance() })
                    Screen.Welcome -> WelcomeScreen(model)
                    Screen.Home -> HomeScreen(model)
                    Screen.Mail -> if (model.wide) WideMail(model, (model.screen as? Screen.Reader)?.id) else MailListScreen(model)
                    is Screen.Reader -> if (model.wide) WideMail(model, (model.screen as? Screen.Reader)?.id ?: current.id) else ReaderScreen(model, current.id)
                    is Screen.Compose -> ComposeScreen(model, current.draft)
                    Screen.Settings -> SettingsScreen(model)
                    Screen.AddAccount -> AddAccountScreen(model)
                    is Screen.EditAccount -> EditAccountScreen(model, current.id)
                    Screen.Game -> GameScreen(demo = model.options.view, intro = model.gameSnapshot, onIntroDone = { model.gameSnapshot = null }, onClose = { model.back() })
                    Screen.Calendar -> CalendarScreen(model)
                    Screen.BigThought -> BigThoughtScreen(model)
                    Screen.WidgetPreview -> WidgetPreviewScreen()
                    Screen.Attachments -> AttachmentsScreen(model)
                    is Screen.Event -> EventScreen(model, current.draft, current.hintMessage)
                    is Screen.Cleanup -> CleanupScreen(model, current.from, current.to)
                is Screen.Outbox -> OutboxScreen(model)
                is Screen.Planned -> OutboxScreen(model, planned = true)
                Screen.Contacts -> ContactsScreen(model)
                is Screen.Rules -> RulesScreen(model, current.fromMessage)
                Screen.Filing -> FilingScreen(model)
                }
                }
                }
            }
            SnackbarHost(
                snackbar,
                modifier = Modifier.align(Alignment.BottomCenter).navigationBarsPadding().imePadding().padding(bottom = 72.dp),
            ) { data ->
                Snackbar(
                    data,
                    containerColor = palette.accent,
                    contentColor = palette.onAccent,
                    actionColor = if (palette.dark) palette.brand else hex("#FFB05A"),
                    shape = androidx.compose.foundation.shape.RoundedCornerShape(14.dp),
                )
            }
            // Kai 14.12.2026: nach „Performance-Modus“ zerfällt das Startbild in feinem Pixelstaub über der Kachelseite.
            model.introSnapshot?.let { snap -> PixelDissolve(snap, cols = 90, millis = 1100) { model.introSnapshot = null } }
            SeriesQuestion(model)
            // Bildschirmfoto „office“: Word/Excel-Ansicht mit einer Beispieltabelle.
            model.officeDemo?.let { html -> OfficeViewer(0, 0, "Wartungsplan.csv", "text/csv", onSave = {}, onClose = { model.officeDemo = null }, preset = html) }
            // Kai 14.12.2026: nie über dem Start- oder Hauptbildschirm, dort reichen die Termin-Kacheln.
            val calm = screen == null || screen is Screen.Intro || screen is Screen.Welcome || screen is Screen.Home ||
                screen is Screen.Game || screen is Screen.BigThought
            if (!calm) model.reminders.firstOrNull()?.let { r ->
                ReminderCard(model, r, Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(12.dp))
            }
        }
        }
    }
}

@Composable
private fun StartFailed(message: String) {
    Box(Modifier.fillMaxSize().background(Color.Black).padding(32.dp), contentAlignment = Alignment.Center) {
        Text("Mail42 konnte nicht starten.\n\n$message", color = Color.White)
    }
}
