@file:OptIn(ExperimentalTextApi::class)

package de.klug.mail42

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.WorkOutline
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.foundation.layout.offset
import androidx.compose.runtime.remember
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.FontScale
import de.klug.mail42.core.Theme

/** Farbe aus „#RRGGBB“ oder „#AARRGGBB“, wie der Kern sie liefert. Unbekanntes wird grau. */
fun hex(value: String, fallback: Color = Color.Gray): Color {
    val v = value.trim().removePrefix("#")
    return try {
        when (v.length) {
            6 -> Color(0xFF000000 or v.toLong(16))
            8 -> Color(v.toLong(16))
            else -> fallback
        }
    } catch (_: NumberFormatException) {
        fallback
    }
}

/** Die Schriften: Inter für alles, Jost für den Schriftzug, Space Grotesk für die 42 und das Spiel. */
/** Eine Bewegung für alle Übergänge: gleich lang, gleich weich (Kai, 2026-12-05). */
object Motion {
    /** Kai 13.12.2026: „Animationen aus (für ältere Geräte)“: dann springt alles sofort, nichts gleitet. */
    var off by androidx.compose.runtime.mutableStateOf(false)
    val MS: Int get() = if (off) 0 else 300
    val easing = androidx.compose.animation.core.FastOutSlowInEasing
    fun <T> spec(delay: Int = 0): androidx.compose.animation.core.FiniteAnimationSpec<T> =
        if (off) androidx.compose.animation.core.snap() else androidx.compose.animation.core.tween(300, delayMillis = delay, easing = easing)
}

object Fonts {
    private fun variable(res: Int) = FontFamily(
        listOf(300, 400, 500, 600, 700).map { w ->
            Font(res, FontWeight(w), variationSettings = FontVariation.Settings(FontVariation.weight(w)))
        }
    )

    val ui = variable(R.font.inter)
    val wordmark = variable(R.font.jost)
    val grotesk = variable(R.font.space_grotesk)
}

/** Alle Farben einer Ansicht, aus dem Kern (core/src/theme.rs), damit alle Plattformen gleich aussehen. */
@Immutable
data class Palette(
    val dark: Boolean,
    val page: Color,
    val card: Color,
    val background: Color,
    val list: Color,
    val surface: Color,
    val surfaceStrong: Color,
    val aiBackground: Color,
    val text: Color,
    val text2: Color,
    val text3: Color,
    val separator: Color,
    val accent: Color,
    val onAccent: Color,
    val brand: Color,
    val onBrand: Color,
    val brandGlow: Color,
    val link: Color,
    val selection: Color,
    val unread: Color,
    val flag: Color,
    val danger: Color,
    val success: Color,
    val successBackground: Color,
    val radius: Dp,
    val tileRadius: Dp,
    val scale: Float,
) {
    companion object {
        fun from(t: Theme, fontScale: FontScale): Palette {
            val c = t.colors
            return Palette(
                dark = t.dark,
                page = hex(c.page),
                card = hex(c.card),
                background = hex(c.background),
                list = hex(c.list),
                surface = hex(c.surface),
                surfaceStrong = hex(c.surfaceStrong),
                aiBackground = hex(c.aiBackground),
                text = hex(c.textPrimary),
                text2 = hex(c.textSecondary),
                text3 = hex(c.textTertiary),
                separator = hex(c.separator),
                accent = hex(c.accent),
                onAccent = hex(c.onAccent),
                brand = hex(c.brand),
                onBrand = hex(c.onBrand),
                brandGlow = hex(c.brandGlow),
                link = hex(c.link),
                selection = hex(c.selection),
                unread = hex(c.unreadDot),
                flag = hex(c.flag),
                danger = hex(c.danger),
                success = hex(c.success),
                successBackground = hex(c.successBackground),
                radius = t.metrics.cornerRadius.dp,
                tileRadius = t.metrics.tileRadius.dp,
                scale = when (fontScale) {
                    FontScale.SMALL -> 0.93f
                    FontScale.MEDIUM -> 1f
                    FontScale.LARGE -> 1.1f
                },
            )
        }
    }

    fun colorScheme(): ColorScheme = if (dark) {
        darkColorScheme(
            primary = accent, onPrimary = onAccent, secondary = brand, onSecondary = onBrand,
            background = background, onBackground = text, surface = list, onSurface = text,
            surfaceVariant = surface, onSurfaceVariant = text2, outline = separator, outlineVariant = separator,
            error = danger, surfaceContainer = card, surfaceContainerHigh = card, surfaceContainerHighest = surfaceStrong,
            surfaceContainerLow = list, surfaceContainerLowest = background,
        )
    } else {
        lightColorScheme(
            primary = accent, onPrimary = onAccent, secondary = brand, onSecondary = onBrand,
            background = background, onBackground = text, surface = list, onSurface = text,
            surfaceVariant = surface, onSurfaceVariant = text2, outline = separator, outlineVariant = separator,
            error = danger, surfaceContainer = card, surfaceContainerHigh = card, surfaceContainerHighest = surfaceStrong,
            surfaceContainerLow = list, surfaceContainerLowest = background,
        )
    }
}

val LocalPalette = staticCompositionLocalOf<Palette> { error("Keine Farben gesetzt") }

/** Kurzform in den Ansichten: `P.text`. */
val P: Palette @Composable get() = LocalPalette.current

/** Panik-Modus (true, Standard) oder Seriöser Modus (false): ohne Pixelstaub, Spiel und 42-Witze. */
val LocalPlayful = androidx.compose.runtime.compositionLocalOf { true }

@Composable
fun M42Theme(palette: Palette, content: @Composable () -> Unit) {
    // Ohne feste Farbe: Material-Bausteine (Knöpfe, Meldungen) setzen ihre eigene Textfarbe.
    // Normale Laufweite wie im Leitstand: Material gibt Fließtext sonst 0,5 sp Sperrung mit (wirkte „gesperrt“).
    val base = TextStyle(fontFamily = Fonts.ui, letterSpacing = 0.sp)
    MaterialTheme(
        colorScheme = palette.colorScheme(),
        typography = MaterialTheme.typography.let { t ->
            t.copy(
                bodyLarge = t.bodyLarge.merge(base),
                bodyMedium = t.bodyMedium.merge(base),
                bodySmall = t.bodySmall.merge(base),
                titleLarge = t.titleLarge.merge(base),
                titleMedium = t.titleMedium.merge(base),
                titleSmall = t.titleSmall.merge(base),
                labelLarge = t.labelLarge.merge(base),
                labelMedium = t.labelMedium.merge(base),
                labelSmall = t.labelSmall.merge(base),
                headlineSmall = t.headlineSmall.merge(base),
                headlineMedium = t.headlineMedium.merge(base),
            )
        },
    ) {
        CompositionLocalProvider(LocalPalette provides palette, content = content)
    }
}

/**
 * Wie im Leitstand nur drei Textgrößen (Kai, 2026-12-05): klein für Zeit und Hinweise, normal für Text,
 * betont für Namen und Zeilentitel. Überschriften, Großbuchstaben-Etiketten und Zierschriften bleiben, wie sie sind.
 */
object TypeScale {
    const val SMALL = 12.5f
    const val TEXT = 14f
    const val EMPHASIS = 15.5f
    fun snap(size: Float, family: FontFamily): Float = when {
        family != Fonts.ui || size < 12f || size >= 17f -> size
        size < 13f -> SMALL
        size < 15f -> TEXT
        else -> EMPHASIS
    }
}

/** Text in der Schrift der App, mit der eingestellten Schriftgröße. */
@Composable
fun T(
    text: String,
    size: Float = 15f,
    color: Color = P.text,
    weight: FontWeight = FontWeight.Normal,
    modifier: Modifier = Modifier,
    maxLines: Int = Int.MAX_VALUE,
    family: FontFamily = Fonts.ui,
    spacing: TextUnit = TextUnit.Unspecified,
    lineHeight: TextUnit = TextUnit.Unspecified,
    align: androidx.compose.ui.text.style.TextAlign? = null,
    /** Genau diese Größe, ohne Einrasten auf die drei Stufen (Mailliste wie im Leitstand). */
    exact: Boolean = false,
) {
    val sized = if (exact) size else TypeScale.snap(size, family)
    Text(
        text = text,
        modifier = modifier,
        color = color,
        fontSize = (sized * P.scale).sp,
        fontWeight = weight,
        fontFamily = family,
        // Ohne Angabe: normale Laufweite und enge Zeilenhöhe wie im Leitstand (nicht die 24 sp von Material).
        letterSpacing = if (spacing == TextUnit.Unspecified) 0.sp else spacing,
        lineHeight = if (lineHeight == TextUnit.Unspecified) (sized * P.scale * 1.32f).sp else lineHeight,
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
        textAlign = align,
    )
}

/** Kleine Überschrift in Großbuchstaben, wie im Leitstand („WICHTIG“). */
@Composable
fun Caps(text: String, modifier: Modifier = Modifier, color: Color = P.text2) {
    T(text.uppercase(), size = 11f, color = color, weight = FontWeight.SemiBold, spacing = 1.2.sp, modifier = modifier)
}

/** Runder Knopf wie „Zu den Mails“: gefüllt oder nur umrandet. */
@Composable
fun Pill(
    text: String,
    filled: Boolean = false,
    icon: ImageVector? = null,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val p = P
    val shape = RoundedCornerShape(50)
    Row(
        modifier = modifier
            .height(36.dp)
            .clip(shape)
            .then(if (filled) Modifier.background(p.accent) else Modifier.border(1.dp, p.separator, shape))
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (icon != null) Icon(icon, null, tint = if (filled) p.onAccent else p.text, modifier = Modifier.size(16.dp))
        T(text, size = 13.5f, weight = FontWeight.Medium, color = if (filled) p.onAccent else p.text, maxLines = 1)
    }
}

/** Runder Kreis mit Initialen, Farbe aus dem Kern. */
@Composable
fun Avatar(initials: String, color: String, size: Dp = 40.dp) {
    Box(
        modifier = Modifier.size(size).clip(CircleShape).background(hex(color)),
        contentAlignment = Alignment.Center,
    ) {
        T(initials, size = (size.value * 0.36f), color = Color.White, weight = FontWeight.SemiBold, maxLines = 1)
    }
}


/**
 * Umschalter oben in der Ecke: „Panik“ (Funken, blau) oder „Seriös“ (Aktentasche, grau). Gleicher
 * gespeicherter Wert wie auf dem Mac (UiState „fun_mode“). compact = nur das Symbol, für enge Kopfzeilen.
 */
@Composable
fun FunModeToggle(model: AppModel, compact: Boolean = false, onBlack: Boolean = false, height: Dp = 26.dp) {
    val p = P
    val on = model.playful
    val blue = hex("#9DBBFF")
    val grey = if (onBlack) Color.White.copy(alpha = 0.6f) else p.text2
    val shape = RoundedCornerShape(50)
    Row(
        Modifier.padding(horizontal = 4.dp).height(height).clip(shape)
            .border(1.dp, if (on) hex("#5B8CFF").copy(alpha = 0.45f) else grey.copy(alpha = 0.35f), shape)
            .clickable { model.togglePlayful() }
            .padding(horizontal = if (compact) 7.dp else 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            if (on) Icons.Outlined.AutoAwesome else Icons.Outlined.WorkOutline,
            if (on) "Panik-Modus, umschalten auf seriös" else "Seriöser Modus, umschalten auf Panik",
            tint = if (on) blue else grey, modifier = Modifier.size(14.dp),
        )
        if (!compact) T(if (on) "Panik" else "Seriös", size = 12f, color = if (on) blue else grey, weight = FontWeight.Medium, modifier = Modifier.padding(start = 5.dp), maxLines = 1)
    }
}

/**
 * Schlanker Schalter (Kai: nicht so fett, dezentes Hellblau). Schmale Bahn, kleiner Knopf,
 * an = helles Blau, aus = zartes Grau. Ersetzt den dicken Material-Schalter überall.
 */
@Composable
fun SlimSwitch(checked: Boolean, onCheckedChange: (Boolean) -> Unit, modifier: Modifier = Modifier) {
    val p = P
    val on = if (p.dark) Color(0xFF7FA8E0) else Color(0xFF9CC3F5)
    val pos by androidx.compose.animation.core.animateFloatAsState(if (checked) 1f else 0f, androidx.compose.animation.core.tween(160), label = "schalter")
    val track = androidx.compose.ui.graphics.lerp(p.separator, on, pos)
    Box(
        modifier.size(width = 36.dp, height = 20.dp).clip(RoundedCornerShape(10.dp)).background(track)
            .clickable(remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, indication = null) { onCheckedChange(!checked) }
            .padding(3.dp),
    ) {
        Box(
            Modifier.offset(x = (16 * pos).dp).size(14.dp).clip(CircleShape)
                .background(Color.White),
        )
    }
}

/** Hintergrund aller Aufklapp-Menüs: fast schwarz wie der Kopfstreifen (Kai 13.12.2026, Vorschlag B). */
private val MenuBg = Color(0xFF18181B)

/** Die Farben im Menü: immer dunkel, egal ob die App hell oder dunkel ist. */
private fun menuPalette(p: Palette) = p.copy(
    dark = true, card = MenuBg, background = MenuBg, list = MenuBg, page = MenuBg,
    surface = Color(0xFF242428), surfaceStrong = Color(0xFF2C2C30),
    text = Color(0xFFEDEDEF), text2 = Color(0xFFB8B8BE), text3 = Color(0xFF8A8A90),
    separator = Color(0xFF2C2C30), selection = Color(0xFF2A2A2E), danger = Color(0xFFFF6369),
)

/**
 * Alle Aufklapp-Menüs von Mail42 (Kai 13.12.2026): fast schwarz, stark abgerundet, weicher Schatten, und der
 * Inhalt wächst weich aus dem Knopf heraus, statt hart aufzuspringen. Gleiche Parameter wie DropdownMenu;
 * `shape` und `containerColor` der Aufrufer werden bewusst übergangen, damit alle Menüs gleich aussehen.
 */
@Composable
fun Menu42(
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    offset: androidx.compose.ui.unit.DpOffset = androidx.compose.ui.unit.DpOffset(0.dp, 0.dp),
    @Suppress("UNUSED_PARAMETER") shape: androidx.compose.ui.graphics.Shape? = null,
    @Suppress("UNUSED_PARAMETER") containerColor: Color = Color.Unspecified,
    content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit,
) {
    val p = P
    val dark = remember(p) { menuPalette(p) }
    MaterialTheme(colorScheme = dark.colorScheme(), typography = MaterialTheme.typography) {
        CompositionLocalProvider(LocalPalette provides dark) {
            androidx.compose.material3.DropdownMenu(
                expanded = expanded,
                onDismissRequest = onDismissRequest,
                modifier = modifier,
                offset = offset,
                shape = RoundedCornerShape(20.dp),
                containerColor = MenuBg,
                tonalElevation = 0.dp,
                shadowElevation = 14.dp,
                border = androidx.compose.foundation.BorderStroke(0.5.dp, Color.White.copy(alpha = 0.08f)),
            ) {
                val shown = remember { androidx.compose.animation.core.MutableTransitionState(Motion.off) }
                shown.targetState = true
                androidx.compose.animation.AnimatedVisibility(
                    visibleState = shown,
                    enter = androidx.compose.animation.expandVertically(
                        androidx.compose.animation.core.tween(260, easing = androidx.compose.animation.core.FastOutSlowInEasing),
                        expandFrom = Alignment.Top,
                    ) + androidx.compose.animation.fadeIn(androidx.compose.animation.core.tween(220)),
                ) {
                    androidx.compose.foundation.layout.Column(Modifier.padding(horizontal = 6.dp)) { content() }
                }
            }
        }
    }
}
