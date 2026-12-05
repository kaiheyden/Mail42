package de.klug.mail42

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import kotlin.random.Random

/**
 * Schlichter Menüpunkt ohne Rahmen: kleines Symbol und Text. Beim Antippen zerfällt er von links
 * nach rechts zu Pixelstaub, der leicht nach oben weht; erst danach geht es weiter.
 */
@Composable
fun DustLink(text: String, icon: ImageVector, strong: Boolean = false, onClick: () -> Unit) {
    val p = P
    val scope = rememberCoroutineScope()
    val progress = remember { Animatable(0f) }
    var busy by remember { mutableStateOf(false) }
    // Feste Zufallswerte je Staubkorn: Lage (x, y), Flugweite, Größe.
    val grains = remember(text) { List(140) { FloatArray(4) { Random.nextFloat() } } }
    val color = if (strong) p.text else p.text2
    val playful = LocalPlayful.current

    Row(
        Modifier
            .drawWithContent {
                val t = progress.value
                if (t <= 0f) {
                    drawContent()
                    return@drawWithContent
                }
                // Die Kante, an der sich der Text auflöst, wandert in 70 % der Zeit über die ganze Breite.
                val front = size.width * (t / 0.7f)
                clipRect(left = front.coerceAtMost(size.width)) { this@drawWithContent.drawContent() }
                for (g in grains) {
                    val x = g[0] * size.width
                    val born = g[0] * 0.7f
                    val life = (t - born) / 0.3f
                    if (life <= 0f || life >= 1f) continue
                    val drift = Offset((6 + g[2] * 26).dp.toPx() * life, -(4 + g[3] * 22).dp.toPx() * life)
                    drawCircle(
                        color.copy(alpha = (1f - life) * 0.85f),
                        radius = (0.7f + g[3] * 1.1f).dp.toPx(),
                        center = Offset(x, size.height * (0.2f + g[1] * 0.6f)) + drift,
                    )
                }
            }
            .clip(RoundedCornerShape(8.dp))
            .clickable(enabled = !busy) {
                if (!playful) { onClick(); return@clickable }
                busy = true
                scope.launch {
                    progress.animateTo(1f, tween(620, easing = LinearEasing))
                    onClick()
                    progress.snapTo(0f)
                    busy = false
                }
            }
            .padding(horizontal = 6.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Icon(icon, null, tint = color, modifier = Modifier.size(17.dp))
        T(text, size = 14f, color = color, weight = if (strong) FontWeight.Medium else FontWeight.Normal, maxLines = 1)
    }
}

private val dustGrains by lazy { List(320) { FloatArray(4) { Random.nextFloat() } } }

/**
 * Lässt einen Bereich (z. B. eine Mailzeile beim Löschen) von links nach rechts zu Pixelstaub zerfallen,
 * der nach oben weht. Wird [active] wieder falsch, steht der Inhalt sofort wieder da.
 */
@Composable
fun Modifier.dissolve(active: Boolean, color: androidx.compose.ui.graphics.Color): Modifier {
    // Beim Scrollen kommt jede Zeile neu dazu: deshalb hier nichts anlegen, solange sie nicht zerfällt.
    // Die Körnchen sind für alle Zeilen dieselben (einmal ausgewürfelt).
    val progress = remember { Animatable(0f) }
    if (active || progress.value > 0f) {
        androidx.compose.runtime.LaunchedEffect(active) {
            if (active) progress.animateTo(1f, tween(620, easing = LinearEasing)) else progress.snapTo(0f)
        }
    }
    val grains = dustGrains
    return this.drawWithContent {
        val t = progress.value
        if (t <= 0f) {
            drawContent()
            return@drawWithContent
        }
        val front = size.width * (t / 0.7f)
        clipRect(left = front.coerceAtMost(size.width)) { this@drawWithContent.drawContent() }
        for (g in grains) {
            val born = g[0] * 0.7f
            val life = (t - born) / 0.3f
            if (life <= 0f || life >= 1f) continue
            val drift = Offset((8 + g[2] * 34).dp.toPx() * life, -(6 + g[3] * 30).dp.toPx() * life)
            drawCircle(
                color.copy(alpha = (1f - life) * 0.8f),
                radius = (0.8f + g[3] * 1.3f).dp.toPx(),
                center = Offset(g[0] * size.width, size.height * (0.1f + g[1] * 0.8f)) + drift,
            )
        }
    }
}
