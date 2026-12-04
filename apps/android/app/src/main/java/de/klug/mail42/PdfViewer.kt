package de.klug.mail42

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File

fun isPdf(mime: String, name: String): Boolean =
    mime.lowercase().contains("pdf") || name.lowercase().endsWith(".pdf")

/** Ein offenes PDF: Android rendert die Seiten selbst, ohne fremde App. Nicht gleichzeitig benutzen (Mutex). */
private class OpenPdf(val file: File) {
    private val fd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    private val renderer = PdfRenderer(fd)
    val lock = Mutex()
    val pages = renderer.pageCount
    /** Seitenverhältnis Breite/Höhe jeder Seite, damit die Liste vorab die richtige Höhe kennt. */
    val ratios: List<Float> = List(pages) { i -> renderer.openPage(i).use { it.width.toFloat() / it.height.coerceAtLeast(1) } }

    fun render(index: Int, widthPx: Int): Bitmap = renderer.openPage(index).use { page ->
        val w = widthPx.coerceIn(200, 2400)
        val h = (w * page.height.toFloat() / page.width.coerceAtLeast(1)).toInt().coerceAtLeast(1)
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        bmp.eraseColor(android.graphics.Color.WHITE)
        page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
        bmp
    }

    fun close() {
        runCatching { renderer.close() }
        runCatching { fd.close() }
    }
}

/**
 * PDF direkt in Mail42 ansehen: Seiten untereinander, mit zwei Fingern zoomen, doppelt tippen für
 * doppelte Größe. Oben Schließen, Name, Seitenzahl, Teilen und Speichern.
 */
@Composable
fun PdfViewer(id: Long, index: Int, name: String, onSave: () -> Unit, onClose: () -> Unit) {
    val context = LocalContext.current
    var pdf by remember { mutableStateOf<OpenPdf?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(id, index) {
        val result = withContext(Dispatchers.IO) {
            runCatching {
                val a = Core.e.attachment(id, index.toUInt())
                val dir = File(context.cacheDir, "anhaenge").apply { mkdirs() }
                val safe = a.name.replace(Regex("[\\\\/:*?\"<>|]"), "_").ifEmpty { "dokument.pdf" }
                val file = File(dir, safe).apply { writeBytes(a.data) }
                OpenPdf(file)
            }
        }
        result.onSuccess { pdf = it }.onFailure { error = "Dieses PDF lässt sich nicht anzeigen (${it.message ?: "unbekannter Fehler"})." }
    }
    DisposableEffect(Unit) {
        // Erst schließen, wenn gerade keine Seite mehr gezeichnet wird.
        onDispose { pdf?.let { d -> CoroutineScope(Dispatchers.IO).launch { d.lock.withLock { d.close() } } } }
    }

    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(hex("#1C1C1E"))) {
            val doc = pdf
            val list = rememberLazyListState()
            when {
                error != null -> T(error!!, color = Color.White, modifier = Modifier.align(Alignment.Center).padding(32.dp))
                doc == null -> CircularProgressIndicator(Modifier.align(Alignment.Center), color = Color.White)
                else -> PdfPages(doc, list)
            }
            Column(Modifier.fillMaxWidth().safeDrawingPadding()) {
                Row(
                    Modifier.fillMaxWidth().background(Color.Black.copy(alpha = 0.55f)).padding(horizontal = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(onClick = onClose) { Icon(Icons.Outlined.Close, "Schließen", tint = Color.White) }
                    Column(Modifier.weight(1f)) {
                        T(name, size = 14f, color = Color.White, maxLines = 1)
                        if (doc != null) {
                            val page by remember { derivedStateOf { list.firstVisibleItemIndex + 1 } }
                            T("Seite $page von ${doc.pages}", size = 11.5f, color = Color.White.copy(alpha = 0.6f))
                        }
                    }
                    if (doc != null) {
                        IconButton(onClick = { share(context, doc.file, name) }) { Icon(Icons.Outlined.Share, "Teilen", tint = Color.White) }
                    }
                    IconButton(onClick = onSave) { Icon(Icons.Outlined.Download, "Speichern", tint = Color.White) }
                }
            }
        }
    }
}

@Composable
private fun PdfPages(doc: OpenPdf, list: androidx.compose.foundation.lazy.LazyListState) {
    val cache = remember { mutableStateMapOf<Int, ImageBitmap>() }
    var scale by remember { mutableStateOf(1f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    BoxWithConstraints(
        Modifier.fillMaxSize()
            .pointerInput(Unit) {
                detectTapGestures(onDoubleTap = { tap ->
                    if (scale > 1.01f) { scale = 1f; offset = Offset.Zero }
                    else { scale = 2f; offset = Offset((size.width / 2f - tap.x), 0f) }
                })
            }
            .pointerInput(Unit) {
                // Zwei Finger zoomen und schieben; ein Finger blättert (die Liste scrollt selbst).
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    do {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        val fingers = event.changes.count { it.pressed }
                        if (fingers > 1 || (scale > 1.01f && fingers == 1)) {
                            val s = (scale * event.calculateZoom()).coerceIn(1f, 5f)
                            val pan = event.calculatePan()
                            val maxX = size.width * (s - 1f) / 2f
                            offset = if (s <= 1.01f) Offset.Zero else Offset((offset.x + pan.x).coerceIn(-maxX, maxX), 0f)
                            scale = s
                            // Bei einem Finger nur seitlich schieben; hoch und runter bleibt Blättern.
                            if (fingers > 1) event.changes.forEach { it.consume() }
                        }
                    } while (event.changes.any { it.pressed })
                }
            },
    ) {
        val widthPx = with(LocalDensity.current) { maxWidth.toPx() }.toInt()
        LazyColumn(
            state = list,
            modifier = Modifier.fillMaxSize().graphicsLayer {
                scaleX = scale; scaleY = scale
                translationX = offset.x
            },
            contentPadding = PaddingValues(top = 72.dp, bottom = 24.dp, start = 10.dp, end = 10.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            items(doc.pages) { i ->
                LaunchedEffect(i) {
                    if (cache.containsKey(i)) return@LaunchedEffect
                    val bmp = withContext(Dispatchers.IO) {
                        doc.lock.withLock { runCatching { doc.render(i, (widthPx * 1.6f).toInt()) }.getOrNull() }
                    }
                    if (bmp != null) {
                        cache[i] = bmp.asImageBitmap()
                        // Nur Seiten in der Nähe im Speicher halten.
                        cache.keys.filter { kotlin.math.abs(it - i) > 6 }.forEach { cache.remove(it) }
                    }
                }
                Box(
                    Modifier.fillMaxWidth().aspectRatio(doc.ratios[i].coerceIn(0.2f, 5f))
                        .clip(RoundedCornerShape(3.dp)).background(Color.White),
                ) {
                    cache[i]?.let { Image(it, "Seite ${i + 1}", contentScale = ContentScale.FillBounds, modifier = Modifier.fillMaxSize()) }
                }
            }
        }
    }
}

private fun share(context: Context, file: File, name: String) {
    runCatching {
        val uri = FileProvider.getUriForFile(context, "de.klug.mail42.files", file)
        val send = Intent(Intent.ACTION_SEND).setType("application/pdf").putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startActivity(Intent.createChooser(send, name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}

/** Vorschau für die Anhang-Kachel: die erste Seite eines PDFs, klein gerendert. Null, wenn es nicht geht. */
suspend fun pdfThumb(context: Context, id: Long, index: Int, widthPx: Int = 420): ImageBitmap? = withContext(Dispatchers.IO) {
    runCatching {
        val a = Core.e.attachment(id, index.toUInt())
        val dir = File(context.cacheDir, "vorschau").apply { mkdirs() }
        val file = File(dir, "$id-$index.pdf").apply { writeBytes(a.data) }
        val pdf = OpenPdf(file)
        try { pdf.render(0, widthPx).asImageBitmap() } finally { pdf.close(); file.delete() }
    }.getOrNull()
}
