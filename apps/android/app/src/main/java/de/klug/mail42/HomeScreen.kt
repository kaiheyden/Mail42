package de.klug.mail42

import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.draw.drawBehind
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Email
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.HomeSize
import de.klug.mail42.core.HomeWidget
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** Die „42“ mit Umlaufbahn. Während Deep Thought arbeitet, kreist ein Lichtpunkt. Antippen öffnet das Spiel. */
@Composable
fun OrbitLogo(active: Boolean, size: Dp = 30.dp, color: Color = P.text, onClick: () -> Unit) {
    val p = P
    val motion = rememberInfiniteTransition(label = "bahn")
    val turn by motion.animateFloat(
        0f, 1f, infiniteRepeatable(tween(1600, easing = LinearEasing), RepeatMode.Restart), label = "punkt",
    )
    val breathe by motion.animateFloat(
        0.55f, 1f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "glut",
    )
    // Holt Mail42 gerade Mails, dreht sich der Kreis und glüht leicht rot (wie Deep Thought beim Rechnen).
    val glow by animateFloatAsState(if (active) 1f else 0f, tween(400), label = "an")
    Box(
        Modifier.size(size).drawBehind {
            if (glow > 0f) {
                drawCircle(
                    Brush.radialGradient(
                        listOf(p.brand.copy(alpha = 0.42f * glow * breathe), p.brand.copy(alpha = 0.12f * glow * breathe), Color.Transparent),
                        center = center, radius = this.size.minDimension * 0.95f,
                    ),
                    radius = this.size.minDimension * 0.95f,
                )
            }
        }.clip(CircleShape).clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.fillMaxSize()) {
            val r = this.size.minDimension / 2 - 2.dp.toPx()
            drawCircle(color.copy(alpha = 0.28f * (1f - glow) + 0.12f * glow), radius = r, style = Stroke(1.dp.toPx()))
            if (glow > 0f) {
                // Ein roter Bogen, der ausläuft und mitdreht.
                rotate(turn * 360f) {
                    drawArc(
                        Brush.sweepGradient(listOf(Color.Transparent, p.brand.copy(alpha = glow), Color.Transparent, Color.Transparent)),
                        startAngle = 0f, sweepAngle = 300f, useCenter = false,
                        topLeft = Offset(center.x - r, center.y - r), size = Size(r * 2, r * 2),
                        style = Stroke(1.6.dp.toPx(), cap = StrokeCap.Round),
                    )
                }
            }
            val a = (if (active) turn else 0.12f) * 2 * PI.toFloat() - PI.toFloat() / 2
            val dot = Offset(center.x + cos(a) * r, center.y + sin(a) * r)
            drawCircle(p.brand, radius = 2.6.dp.toPx(), center = dot)
        }
        T("42", size = size.value * 0.36f, family = Fonts.grotesk, weight = FontWeight.Bold, color = color)
    }
}

/** Kopfzeile der App: Logo, Schriftzug, Stand des Abgleichs. */
@Composable
fun BrandBar(model: AppModel, actions: @Composable () -> Unit = {}) {
    Row(
        Modifier.fillMaxWidth().statusBarsPadding().padding(start = 16.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        OrbitLogo(model.syncing) { model.openGame() }
        Column(Modifier.padding(start = 10.dp).weight(1f)) {
            T("MAIL42", size = 13f, family = Fonts.wordmark, weight = FontWeight.Medium, spacing = 2.5.sp, maxLines = 1)
            T(model.status, size = 11.5f, color = P.text3, maxLines = 1)
        }
        actions()
    }
}

/** Startseite: der Tag auf einen Blick, Kacheln wie im Leitstand, ruhig und aufgeräumt. */
@Composable
fun HomeScreen(model: AppModel) {
    val p = P
    val home = model.home
    Column(Modifier.fillMaxSize().background(p.background)) {
        BrandBar(model) {
            FunModeToggle(model)
            IconButton(onClick = { model.sync() }) { Icon(Icons.Outlined.Refresh, "Abgleichen", tint = p.text2) }
            IconButton(onClick = { model.go(Screen.Settings) }) { Icon(Icons.Outlined.Settings, "Einstellungen", tint = p.text2) }
        }
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).navigationBarsPadding(),
        ) {
            if (home == null) return@Column
            Spacer(Modifier.height(10.dp))
            T(home.dateLabel, size = 13f, color = p.text2)
            T(home.greeting, size = 30f, weight = FontWeight.Bold, modifier = Modifier.padding(top = 2.dp), lineHeight = 36.sp)
            T(home.brief, size = 14.5f, color = p.text2, modifier = Modifier.padding(top = 4.dp))

            // Schlicht statt dicker Knöpfe: drei ruhige Punkte in einer Reihe, sie passen immer auf den Schirm.
            Row(
                Modifier.padding(top = 12.dp, bottom = 12.dp).padding(start = 0.dp),
                horizontalArrangement = Arrangement.spacedBy(14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                DustLink("Mails", Icons.Outlined.Email, strong = true) { model.openMailbox("all-inboxes") }
                DustLink("Neue Mail", Icons.Outlined.Edit) { model.newMail() }
                DustLink("Kalender", Icons.Outlined.CalendarMonth) { model.go(Screen.Calendar) }
            }

            // Kacheln: große und mittlere über die ganze Breite, kleine zu zweit nebeneinander.
            val pending = mutableListOf<HomeWidget>()
            val rows = mutableListOf<List<HomeWidget>>()
            for (w in home.widgets) {
                if (w.size == HomeSize.SMALL) {
                    pending.add(w)
                    if (pending.size == 2) { rows.add(pending.toList()); pending.clear() }
                } else {
                    rows.add(listOf(w))
                }
            }
            if (pending.isNotEmpty()) rows.add(pending.toList())
            for (row in rows) {
                Row(Modifier.fillMaxWidth().padding(bottom = 10.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    for (w in row) Tile(w, Modifier.weight(1f)) { if (w.mailboxKey.isNotEmpty()) model.openMailbox(w.mailboxKey) }
                    if (row.size == 1 && row[0].size == HomeSize.SMALL) Spacer(Modifier.weight(1f))
                }
            }

            if (home.chips.isNotEmpty()) {
                Caps("Alles andere", modifier = Modifier.padding(top = 10.dp, bottom = 8.dp))
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (c in home.chips) {
                        Row(
                            Modifier.height(34.dp).clip(RoundedCornerShape(50)).border(1.dp, p.separator, RoundedCornerShape(50))
                                .clickable { model.openMailbox(c.mailboxKey) }.padding(horizontal = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            T(c.title, size = 13.5f, weight = FontWeight.SemiBold)
                            T("  ${c.count}", size = 13.5f, color = p.text2)
                        }
                    }
                }
            }
            if (home.note.isNotEmpty()) T(home.note, size = 11.5f, color = p.text3, modifier = Modifier.padding(top = 18.dp, bottom = 24.dp))
            Spacer(Modifier.height(24.dp))
        }
    }
}

@Composable
private fun Tile(w: HomeWidget, modifier: Modifier, onClick: () -> Unit) {
    val p = P
    val shape = RoundedCornerShape(p.tileRadius)
    val large = w.size == HomeSize.LARGE
    val height = when (w.size) {
        HomeSize.LARGE -> 210.dp
        else -> 128.dp
    }
    Box(
        modifier.height(height).clip(shape).background(p.card).border(1.dp, p.separator, shape).clickable(onClick = onClick),
    ) {
        if (large) {
            // Das rote Leuchten oben rechts, wie im Leitstand
            Canvas(Modifier.fillMaxSize()) {
                drawCircle(
                    Brush.radialGradient(listOf(p.brandGlow, Color.Transparent), Offset(size.width * 0.82f, size.height * 0.12f), size.height * 0.6f),
                    radius = size.height * 0.6f, center = Offset(size.width * 0.82f, size.height * 0.12f),
                )
            }
        }
        Column(Modifier.fillMaxSize().padding(16.dp)) {
            Caps(w.title)
            Spacer(Modifier.weight(1f))
            T(
                w.count.toString(), size = if (large) 64f else 34f, weight = FontWeight.Light,
                lineHeight = if (large) 68.sp else 38.sp, maxLines = 1,
            )
            val line = when {
                w.count == 0u && w.emptyText.isNotEmpty() -> w.emptyText
                large && w.caption.isNotEmpty() -> w.caption
                else -> w.hint
            }
            if (line.isNotEmpty()) T(line, size = if (large) 15f else 12.5f, color = if (large) p.text else p.text2, maxLines = 2)
            if (large && w.people.isNotEmpty()) {
                Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    w.faces.take(3).forEachIndexed { i, f ->
                        Box(
                            Modifier.offset(x = (-6 * i).dp).size(22.dp).clip(CircleShape).background(p.surfaceStrong)
                                .border(1.dp, p.card, CircleShape),
                            contentAlignment = Alignment.Center,
                        ) { T(f, size = 8.5f, weight = FontWeight.SemiBold) }
                    }
                    T(w.people, size = 12.5f, color = p.text2, maxLines = 1, modifier = Modifier.padding(start = 4.dp))
                }
            }
        }
    }
}

/** Erster Start ohne Konto: Konto hinzufügen oder erst mal mit Beispielmails schauen. */
@Composable
fun WelcomeScreen(model: AppModel) {
    val p = P
    Column(
        Modifier.fillMaxSize().background(p.background).statusBarsPadding().navigationBarsPadding().padding(28.dp),
        verticalArrangement = Arrangement.Center,
    ) {
        OrbitLogo(active = true, size = 64.dp) { model.openGame() }
        T("Willkommen bei Mail42", size = 28f, weight = FontWeight.SemiBold, modifier = Modifier.padding(top = 20.dp), lineHeight = 34.sp)
        T(
            "Füge dein E-Mail-Konto hinzu. Deine Mails werden direkt vom Server auf dieses Telefon geladen, ohne Umweg über fremde Dienste.",
            size = 16f, color = p.text2, modifier = Modifier.padding(top = 10.dp), lineHeight = 22.sp,
        )
        Column(Modifier.padding(top = 26.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Pill("Konto hinzufügen", filled = true, icon = Icons.Outlined.Add) { model.go(Screen.AddAccount) }
            Pill("Erst mal mit Beispielmails ansehen") { model.addDemo() }
        }
    }
}
