package de.klug.browse42

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Farben aus Mail42 (core/src/theme.rs). Orange ist der einzige Akzent, Blau nur für Links und Schalter, Rot nur zum Löschen. */
class Colors(val dark: Boolean, val page: Color, val card: Color, val surface: Color, val strong: Color, val line: Color, val text: Color, val muted: Color, val brand: Color, val link: Color, val danger: Color, val success: Color)
private val Light = Colors(false, Color(0xFFFAFAF9), Color.White, Color(0xFFF1F1EE), Color(0xFFE2E2DD), Color(0xFFEBEBE7), Color(0xFF1C1C1A), Color(0xFF6E6E69), Color(0xFFE86F00), Color(0xFF0068D9), Color(0xFFC4001F), Color(0xFF0A7A3D))
val Dark = Colors(true, Color.Black, Color(0xFF0D0D0D), Color(0xFF1A1A19), Color(0xFF2E2E2C), Color(0xFF262624), Color(0xFFF2F2EF), Color(0xFFA3A39E), Color(0xFFFF9A3C), Color(0xFF0A84FF), Color(0xFFFF6B81), Color(0xFF52D48F))
val LocalColors = staticCompositionLocalOf { Light }
val c: Colors @Composable get() = LocalColors.current

@OptIn(ExperimentalTextApi::class)
private fun family(res: Int, vararg weights: Int) = FontFamily(weights.map { Font(res, FontWeight(it), variationSettings = FontVariation.Settings(FontVariation.weight(it))) })
val Inter = family(R.font.inter, 400, 500, 600)
val Grotesk = family(R.font.grotesk, 500, 600, 700)

@Composable
fun Theme(content: @Composable () -> Unit) {
    val colors = if (isSystemInDarkTheme()) Dark else Light
    val scheme = if (colors.dark) darkColorScheme(primary = colors.link, onSurface = colors.text, surface = colors.card) else lightColorScheme(primary = colors.link, onSurface = colors.text, surface = colors.card)
    MaterialTheme(colorScheme = scheme) { CompositionLocalProvider(LocalColors provides colors, content = content) }
}

// ---------- Symbole: dieselben Pfade wie auf Mac und Windows ----------
private fun dot(x: Double, y: Double, r: Double) = "M${x - r} ${y}a$r $r 0 1 0 ${2 * r} 0a$r $r 0 1 0 ${-2 * r} 0z"
private fun vec(vararg d: String, width: Float = 1.6f) = ImageVector.Builder(defaultWidth = 22.dp, defaultHeight = 22.dp, viewportWidth = 16f, viewportHeight = 16f).apply {
    d.forEach { addPath(PathParser().parsePathString(it).toNodes(), stroke = SolidColor(Color.Black), strokeLineWidth = width, strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round) }
}.build()
object Icons {
    val back = vec("M10 3 5 8l5 5"); val forward = vec("m6 3 5 5-5 5"); val reload = vec("M13 8a5 5 0 1 1-1.5-3.6M13 2.5v2.6h-2.6"); val close = vec("m4.5 4.5 7 7m0-7-7 7")
    val plus = vec("M8 3.2v9.6M3.2 8h9.6"); val more = vec("M8 3.5h.01M8 8h.01M8 12.5h.01", width = 2.3f)
    private const val STAR = "m8 2.3 1.75 3.6 3.95.55-2.87 2.77.7 3.93L8 11.28l-3.53 1.87.7-3.93L2.3 6.45l3.95-.55z"
    val star = vec(STAR)
    val starFull = ImageVector.Builder(defaultWidth = 22.dp, defaultHeight = 22.dp, viewportWidth = 16f, viewportHeight = 16f).apply { addPath(PathParser().parsePathString(STAR).toNodes(), fill = SolidColor(Color.Black), stroke = SolidColor(Color.Black), strokeLineWidth = 1.6f, strokeLineJoin = StrokeJoin.Round) }.build()
    val down = vec("M8 2.8v7.4m-3-2.9 3 3 3-3M3.2 13.2h9.6"); val shield = vec("M8 1.9 13 3.7v3.9c0 3-2 5.3-5 6.5-3-1.2-5-3.5-5-6.5V3.7z"); val warn = vec("M8 2.5 14 13H2zM8 6.6v3M8 11.3h.01")
    val mail = vec("M3.400 3.800h9.200a1.200 1.200 0 0 1 1.200 1.200v6a1.200 1.200 0 0 1-1.200 1.200H3.400A1.200 1.200 0 0 1 2.200 11V5a1.200 1.200 0 0 1 1.200-1.200z", "m2.600 4.500 5.400 4.300 5.400-4.300")
    val read = vec("M8 4.6C6.700 3.500 4.700 3.100 2.300 3.200v8.900c2.400-.1 4.400.3 5.700 1.300 1.300-1 3.300-1.400 5.700-1.300V3.200C11.300 3.100 9.300 3.500 8 4.600zM8 4.600v8.800")
    val search = vec(dot(7.0, 7.0, 4.2), "m10.2 10.2 3.3 3.3"); val globe = vec(dot(8.0, 8.0, 5.7), "M2.3 8h11.4M8 2.3c3.5 3.7 3.5 7.7 0 11.4M8 2.3c-3.5 3.7-3.5 7.7 0 11.4"); val clock = vec(dot(8.0, 8.0, 5.7), "M8 4.8V8l2.2 1.5")
    val tab = vec("M4.5 3.5h7a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-7a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2zM2.5 6.5h11"); val folder = vec("M2.3 12V4.6c0-.6.5-1.1 1.1-1.1h2.9l1.5 1.7h4.8c.6 0 1.1.5 1.1 1.1V12c0 .6-.5 1-1.1 1H3.4c-.6 0-1.1-.4-1.1-1z")
    val room = vec("M2.2 5.6h11.6v7.2H2.2z", "M5.8 5.4V3.4h4.4v2M2.2 8.8h11.6"); val mask = vec("M1.8 5.4c4-1.5 8.4-1.5 12.4 0 0 3.6-1.2 5.6-3.3 5.6-1.6 0-1.9-1.5-2.9-1.5S6.7 11 5.1 11C3 11 1.8 9 1.8 5.4z", "M4.5 7.3h1.7M9.8 7.3h1.7"); val key = vec(dot(5.3, 10.7, 2.8), "m7.3 8.7 5.5-5.5M10.5 5.5l1.8 1.8")
    val up = vec("m4 10 4-4 4 4"); val dn = vec("m4 6 4 4 4-4"); val trash = vec("M3 4.5h10M6.2 4.5V3h3.6v1.5M4.3 4.5l.6 8.5h6.2l.6-8.5"); val edit = vec("M10.7 3 13 5.3 5.7 12.6l-2.9.6.6-2.9z")
    val eye = vec("M1.8 8S4 3.9 8 3.9 14.2 8 14.2 8 12 12.1 8 12.1 1.8 8 1.8 8z", dot(8.0, 8.0, 1.8)); val copy = vec("M7.3 5.5h4.1a1.8 1.8 0 0 1 1.8 1.8v4.1a1.8 1.8 0 0 1-1.8 1.8H7.3a1.8 1.8 0 0 1-1.8-1.8V7.3a1.8 1.8 0 0 1 1.8-1.8z", "M10.5 3.2v-.1c0-.2-.6-.3-1-.3H4.2c-.8 0-1.4.6-1.4 1.4v5.3c0 .5.1 1 .4 1")
    val file = vec("M4 2.5h5l3 3v8H4zM9 2.5v3h3"); val gear = vec(dot(8.0, 8.0, 2.0), "M8 1.8v1.7M8 12.5v1.7M1.8 8h1.7M12.5 8h1.7M3.6 3.6l1.2 1.2M11.2 11.2l1.2 1.2M3.6 12.4l1.2-1.2M11.2 4.8l1.2-1.2")
    val phone = vec("M6.200 1.800h3.600a1.700 1.700 0 0 1 1.700 1.700v9a1.700 1.700 0 0 1-1.700 1.700H6.200a1.700 1.700 0 0 1-1.700-1.700v-9a1.700 1.700 0 0 1 1.700-1.700z", "M7.300 12h1.400"); val send = vec("M13.700 2.300 7.300 8.700M13.700 2.300 9.600 13.700 7.300 8.700 2.300 6.400z")
    val chev = vec("m6 3.5 4 4.5-4 4.5"); val update = vec("M8 12.8V4.5M4.7 7.5 8 4.2l3.3 3.3"); val home = vec("M2.8 7.5 8 3l5.2 4.5V13H9.7V9.7H6.3V13H2.8z"); val lock = vec("M4.7 7.3h6.6c.6 0 1 .4 1 1v3.9c0 .6-.4 1-1 1H4.7c-.6 0-1-.4-1-1V8.300c0-.6.4-1 1-1z", "M5.500 7.300V5.200a2.500 2.500 0 0 1 5 0v2.100")
    val share = vec(dot(4.0, 8.0, 1.7), dot(11.8, 4.0, 1.7), dot(11.8, 12.0, 1.7), "m5.500 7.200 4.800-2.400M5.500 8.800l4.800 2.400"); val screen = vec("M3.500 3h9c.6 0 1 .4 1 1v6c0 .6-.4 1-1 1h-9c-.6 0-1-.4-1-1V4c0-.6.4-1 1-1zM6 13.500h4"); val print = vec("M4.500 6V2.500h7V6M4.500 11H3c-.4 0-.7-.3-.7-.7V6.700c0-.4.3-.7.700-.7h10c.4 0 .7.3.7.7v3.600c0 .4-.3.700-.7.700h-1.500M4.500 9.300h7v4.200h-7z"); val undo = vec("M5.500 3 2.800 5.700l2.700 2.700M3 5.700h6.200a3.600 3.600 0 0 1 0 7.200H6")
    val sound = vec("M2.8 6.3v3.4h2.3L8.3 12.4V3.6L5.1 6.3zM10.7 5.9a3 3 0 0 1 0 4.2M12.4 4.2a5.4 5.4 0 0 1 0 7.6"); val mute = vec("M2.8 6.3v3.4h2.3L8.3 12.4V3.6L5.1 6.3zM10.8 6.3l3.4 3.4m0-3.4-3.4 3.4"); val quote = vec("M3 4h10M3 7h10M3 10h6"); val arrowUp = vec("M8 13V3.500M3.800 7.500 8 3.300l4.200 4.200")
    val mic = vec("M8 2.2a2 2 0 0 1 2 2v3.6a2 2 0 0 1-4 0V4.200a2 2 0 0 1 2-2z", "M3.800 7.700a4.200 4.200 0 0 0 8.400 0M8 11.900v2"); val fresh = vec("M12.800 8.600v3.100c0 .9-.7 1.600-1.600 1.600H4.300c-.9 0-1.600-.7-1.600-1.600V4.800c0-.9.7-1.600 1.600-1.600h3.100M6.500 9.500l.4-1.900 5.300-5.300 1.500 1.500-5.300 5.300z")
    val stop = ImageVector.Builder(defaultWidth = 22.dp, defaultHeight = 22.dp, viewportWidth = 16f, viewportHeight = 16f).apply { addPath(PathParser().parsePathString("M5.500 4.500h5a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1h-5a1 1 0 0 1-1-1v-5a1 1 0 0 1 1-1z").toNodes(), fill = SolidColor(Color.Black)) }.build()
}

// ---------- Bausteine ----------
@Composable
fun T(text: String, modifier: Modifier = Modifier, size: TextUnit = 15.sp, color: Color = c.text, weight: Int = 400, lines: Int = Int.MAX_VALUE, family: FontFamily = Inter, spacing: TextUnit = 0.sp) =
    Text(text, modifier, color, style = TextStyle(fontFamily = family, fontWeight = FontWeight(weight), fontSize = size, lineHeight = size * 1.35f, letterSpacing = spacing), maxLines = lines, overflow = TextOverflow.Ellipsis)

@Composable
fun Ic(icon: ImageVector, size: Dp = 22.dp, color: Color = c.text, modifier: Modifier = Modifier) = Icon(icon, null, modifier.size(size), tint = color)

/** Runder Knopf nur mit Symbol, Trefferfläche 48 dp. */
@Composable
fun IconBtn(icon: ImageVector, label: String, enabled: Boolean = true, color: Color = c.text, size: Dp = 22.dp, box: Dp = 48.dp, onClick: () -> Unit) =
    Box(Modifier.size(box).clip(CircleShape).clickable(enabled = enabled, role = Role.Button, onClick = onClick).semantics { contentDescription = label }, Alignment.Center) { Ic(icon, size, if (enabled) color else color.copy(alpha = .3f)) }

enum class Look { MAIN, SOFT, QUIET, DANGER }
@Composable
fun Btn(text: String, look: Look = Look.SOFT, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    val bg = when (look) { Look.MAIN -> c.text; Look.SOFT -> c.surface; Look.DANGER -> c.danger; Look.QUIET -> Color.Transparent }
    val fg = when (look) { Look.MAIN -> c.page; Look.SOFT -> c.text; Look.DANGER -> if (c.dark) Color.Black else Color.White; Look.QUIET -> c.muted }
    Box(modifier.heightIn(min = 48.dp).clip(CircleShape).background(if (enabled) bg else bg.copy(alpha = .4f)).clickable(enabled = enabled, role = Role.Button, onClick = onClick).padding(horizontal = 20.dp, vertical = 10.dp), Alignment.Center) { T(text, size = 15.sp, color = fg, weight = 500, lines = 2) }
}

@Composable
fun Row42(title: String, sub: String? = null, icon: ImageVector? = null, tint: Color = c.muted, titleColor: Color = c.text, onClick: (() -> Unit)? = null, lead: (@Composable () -> Unit)? = null, tail: (@Composable RowScope.() -> Unit)? = null) =
    Row(Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(role = Role.Button, onClick = onClick) else Modifier).heightIn(min = 54.dp).padding(horizontal = 18.dp, vertical = 9.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        if (lead != null) lead() else if (icon != null) Ic(icon, 21.dp, tint)
        Column(Modifier.weight(1f)) { T(title, color = titleColor, lines = 2); if (!sub.isNullOrEmpty()) T(sub, size = 13.sp, color = c.muted, lines = 3) }
        tail?.invoke(this)
    }

@Composable
fun Toggle(on: Boolean, label: String, onChange: (Boolean) -> Unit) = Switch(on, onChange, Modifier.semantics { contentDescription = label }, colors = SwitchDefaults.colors(checkedTrackColor = c.link, checkedThumbColor = Color.White, uncheckedTrackColor = c.strong, uncheckedThumbColor = Color.White, uncheckedBorderColor = Color.Transparent, checkedBorderColor = Color.Transparent), thumbContent = { Box(Modifier.size(20.dp)) })

@Composable
fun SwitchRow(title: String, sub: String? = null, icon: ImageVector? = null, on: Boolean, onChange: (Boolean) -> Unit) = Row42(title, sub, icon, onClick = { onChange(!on) }) { Toggle(on, title, onChange) }

@Composable
fun Group(title: String? = null, content: @Composable ColumnScope.() -> Unit) = Column(Modifier.fillMaxWidth().padding(bottom = 18.dp)) {
    if (title != null) T(title, Modifier.padding(start = 6.dp, bottom = 8.dp), 13.sp, c.muted, 500)
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(c.card).border(1.dp, c.line, RoundedCornerShape(18.dp)), content = content)
}

@Composable
fun Segments(options: List<String>, selected: Int, modifier: Modifier = Modifier, onSelect: (Int) -> Unit) = Row(modifier.clip(CircleShape).background(c.surface).padding(4.dp)) {
    options.forEachIndexed { i, o ->
        Box(Modifier.weight(1f).height(38.dp).clip(CircleShape).background(if (i == selected) c.text else Color.Transparent).clickable(role = Role.Tab) { onSelect(i) }, Alignment.Center) { T(o, size = 14.sp, color = if (i == selected) c.page else c.muted, weight = 500, lines = 1) }
    }
}

@Composable
fun Field(value: String, onChange: (String) -> Unit, hint: String, modifier: Modifier = Modifier, secret: Boolean = false, options: KeyboardOptions = KeyboardOptions.Default, icon: ImageVector? = null, onDone: (() -> Unit)? = null) =
    BasicTextField(value, onChange, modifier.fillMaxWidth(), singleLine = true, textStyle = TextStyle(fontFamily = Inter, fontSize = 16.sp, color = c.text), cursorBrush = SolidColor(c.brand), keyboardOptions = options,
        keyboardActions = KeyboardActions(onAny = { onDone?.invoke() ?: defaultKeyboardAction(androidx.compose.ui.text.input.ImeAction.Done) }), visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None) { inner ->
        Row(Modifier.heightIn(min = 50.dp).clip(RoundedCornerShape(16.dp)).background(c.surface).padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            if (icon != null) Ic(icon, 19.dp, c.muted)
            Box(Modifier.weight(1f)) { if (value.isEmpty()) T(hint, size = 16.sp, color = c.muted, lines = 1); inner() }
        }
    }

/** Symbol einer Webseite, sonst ihr Anfangsbuchstabe. */
@Composable
fun SiteIcon(url: String, size: Dp = 34.dp, big: Boolean = false, name: String = "") {
    val host = Urls.host(url); val b = App.browser
    val image by produceState<android.graphics.Bitmap?>(null, host, b.version) { value = withContext(Dispatchers.IO) { runCatching { b.iconFor(host) }.getOrNull() } }
    Box(Modifier.size(size).clip(RoundedCornerShape(size * .3f)).background(if (big) c.card else c.surface).then(if (big) Modifier.border(1.dp, c.line, RoundedCornerShape(size * .3f)) else Modifier), Alignment.Center) {
        image?.let { Image(it.asImageBitmap(), null, Modifier.size(size * .52f).clip(RoundedCornerShape(4.dp))) } ?: T(name.ifBlank { Urls.bareHost(url) }.take(1).uppercase().ifEmpty { "?" }, size = (size.value * .4f).sp, weight = 600, family = Grotesk)
    }
}

/** Blatt, das von unten kommt. Tippen daneben, Zurück und Wischen nach unten schließen es. */
@Composable
fun Sheet(open: Boolean, onClose: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val source = remember { MutableInteractionSource() }
    AnimatedVisibility(open, enter = fadeIn(), exit = fadeOut()) { Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = .55f)).clickable(source, null, onClickLabel = "Schließen", onClick = onClose)) }
    AnimatedVisibility(open, enter = slideInVertically { it }, exit = slideOutVertically { it }) {
        BackHandler { onClose() }
        var drag by remember { mutableStateOf(0f) }
        Box(Modifier.fillMaxSize(), Alignment.BottomCenter) {
            Column(Modifier.statusBarsPadding().padding(top = 24.dp).widthIn(max = 560.dp).fillMaxWidth().offset(y = with(androidx.compose.ui.platform.LocalDensity.current) { drag.coerceAtLeast(0f).toDp() }).clip(RoundedCornerShape(topStart = 26.dp, topEnd = 26.dp)).background(c.card).clickable(source, null, enabled = false) {}.windowInsetsPadding(WindowInsets.ime.union(WindowInsets.navigationBars))) {
                Box(Modifier.fillMaxWidth().height(26.dp).draggableDown({ drag += it }) { if (drag > 120) onClose(); drag = 0f }, Alignment.Center) { Box(Modifier.size(36.dp, 4.dp).clip(CircleShape).background(c.strong)) }
                Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 10.dp), content = content)
            }
        }
    }
}
@Composable
private fun Modifier.draggableDown(move: (Float) -> Unit, end: () -> Unit) = this.then(Modifier.pointerDrag(move, end))
