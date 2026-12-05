package de.klug.mail42

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Bilder unter den Anhängen direkt in der Mail: eine Reihe kleiner Vorschaubilder,
 * Antippen öffnet den Betrachter im Vollbild (wischen, mit zwei Fingern zoomen, doppelt tippen).
 */
fun isPreviewableImage(mime: String, name: String): Boolean {
    val m = mime.lowercase()
    if (m.startsWith("image/")) return !m.contains("svg") && !m.contains("tiff")
    val n = name.lowercase()
    return listOf(".jpg", ".jpeg", ".png", ".gif", ".webp", ".heic", ".bmp").any { n.endsWith(it) }
}

/** Ein Bild-Anhang, auf handliche Größe verkleinert (null, wenn Android es nicht lesen kann). */
suspend fun decodeImage(id: Long, i: Int): ImageBitmap? = withContext(Dispatchers.IO) {
    runCatching {
        val data = Core.e.attachment(id, i.toUInt()).data
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 2400) sample *= 2
        BitmapFactory.decodeByteArray(data, 0, data.size, BitmapFactory.Options().apply { inSampleSize = sample })?.asImageBitmap()
    }.getOrNull()
}

/** Lädt die Bilder einer Mail einmal und verkleinert sie auf eine handliche Größe. */
@Composable
fun LoadImages(id: Long, indexes: List<Int>, into: SnapshotStateMap<Int, ImageBitmap>) {
    LaunchedEffect(id, indexes) {
        for (i in indexes) {
            if (into.containsKey(i)) continue
            decodeImage(id, i)?.let { into[i] = it }
        }
    }
}

@Composable
fun ImageStrip(indexes: List<Int>, images: Map<Int, ImageBitmap>, onOpen: (Int) -> Unit) {
    val p = P
    val shown = indexes.filter { images.containsKey(it) }
    if (shown.isEmpty()) return
    Row(
        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        for (i in shown) {
            Image(
                images.getValue(i), null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.height(if (shown.size == 1) 200.dp else 130.dp)
                    .widthIn(min = 110.dp, max = if (shown.size == 1) 600.dp else 170.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .border(1.dp, p.separator, RoundedCornerShape(12.dp))
                    .clickable { onOpen(i) },
            )
        }
    }
}

@Composable
fun ImageViewer(
    indexes: List<Int>,
    names: Map<Int, String>,
    images: Map<Int, ImageBitmap>,
    start: Int,
    onSave: (Int) -> Unit,
    onClose: () -> Unit,
) {
    val shown = indexes.filter { images.containsKey(it) }
    if (shown.isEmpty()) { onClose(); return }
    val pager = rememberPagerState(initialPage = shown.indexOf(start).coerceAtLeast(0)) { shown.size }
    var zoomed by remember { mutableStateOf(false) }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            HorizontalPager(pager, Modifier.fillMaxSize(), userScrollEnabled = !zoomed, key = { shown[it] }) { page ->
                ZoomableImage(images.getValue(shown[page]), active = pager.currentPage == page, onZoom = { zoomed = it })
            }
            Column(Modifier.fillMaxWidth().safeDrawingPadding()) {
                Row(
                    Modifier.fillMaxWidth().background(Color.Black.copy(alpha = 0.45f)).padding(horizontal = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(onClick = onClose) { Icon(Icons.Outlined.Close, "Schließen", tint = Color.White) }
                    val cur = shown.getOrElse(pager.currentPage) { shown.first() }
                    Column(Modifier.weight(1f)) {
                        T(names[cur] ?: "", size = 14f, color = Color.White, maxLines = 1)
                        if (shown.size > 1) T("${pager.currentPage + 1} von ${shown.size}", size = 11.5f, color = Color.White.copy(alpha = 0.6f))
                    }
                    IconButton(onClick = { onSave(cur) }) { Icon(Icons.Outlined.Download, "Speichern", tint = Color.White) }
                }
            }
        }
    }
}

@Composable
private fun ZoomableImage(bitmap: ImageBitmap, active: Boolean, onZoom: (Boolean) -> Unit) {
    var scale by remember { mutableStateOf(1f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    LaunchedEffect(active) { if (!active) { scale = 1f; offset = Offset.Zero } }
    fun set(s: Float, o: Offset) {
        scale = s
        offset = if (s <= 1.01f) Offset.Zero else o
        if (active) onZoom(s > 1.01f)
    }
    Box(
        Modifier.fillMaxSize()
            .pointerInput(Unit) {
                detectTapGestures(onDoubleTap = { tap ->
                    if (scale > 1.01f) set(1f, Offset.Zero)
                    else set(2.5f, (Offset(size.width / 2f, size.height / 2f) - tap) * 1.5f)
                })
            }
            .pointerInput(Unit) {
                // Zwei Finger zoomen; ist das Bild vergrößert, verschiebt ein Finger. Sonst wischt die Seite weiter.
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    do {
                        val event = awaitPointerEvent()
                        if (event.changes.count { it.pressed } > 1 || scale > 1.01f) {
                            val s = (scale * event.calculateZoom()).coerceIn(1f, 6f)
                            set(s, offset + event.calculatePan())
                            event.changes.forEach { it.consume() }
                        }
                    } while (event.changes.any { it.pressed })
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Image(
            bitmap, null,
            contentScale = ContentScale.Fit,
            modifier = Modifier.fillMaxSize().graphicsLayer {
                scaleX = scale; scaleY = scale
                translationX = offset.x; translationY = offset.y
            },
        )
    }
}
