package de.klug.mail42

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.webkit.WebView
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/** Ob Mail42 diesen Anhang selbst als Word, Excel, PowerPoint, Tabelle oder Text zeigen kann (Kern entscheidet). */
fun isOffice(mime: String, name: String): Boolean =
    runCatching { Core.e.officeKind(name, mime).isNotEmpty() }.getOrDefault(false)

/**
 * Word, Excel, PowerPoint, OpenDocument, CSV, RTF und Text direkt in Mail42 (Kai 15.12.2026: „Reader so wie PDF“).
 * Der Kern macht daraus eine ruhige HTML-Seite ohne Skripte; hier zeigt sie eine Webansicht mit Zoom.
 * Oben: Schließen, Name, „Öffnen mit …“ (volle Ansicht in einer anderen App) und Speichern.
 */
@Composable
fun OfficeViewer(id: Long, index: Int, name: String, mime: String, onSave: () -> Unit, onClose: () -> Unit, preset: String? = null) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val dark = P.dark
    var html by remember { mutableStateOf(preset) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(id, index, dark) {
        if (preset != null) return@LaunchedEffect
        withContext(Dispatchers.IO) { runCatching { Core.e.officeHtml(id, index.toUInt(), dark) } }
            .onSuccess { html = it }
            .onFailure { error = it.message ?: "Diese Datei lässt sich nicht anzeigen." }
    }
    val bg = if (dark) Color(0xFF111114) else Color.White
    // Fenster passt sich den Systemleisten selbst an: die Webansicht zeichnet sonst über den Kopf (Bildschirmfoto 15.12.).
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().background(bg)) {
            Column(Modifier.fillMaxSize()) {
                Row(
                    Modifier.fillMaxWidth().background(Color(0xFF18181B)).padding(horizontal = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(onClick = onClose) { Icon(Icons.Outlined.Close, "Schließen", tint = Color.White) }
                    T(name, size = 14f, color = Color.White, maxLines = 1, modifier = Modifier.weight(1f))
                    IconButton(onClick = { scope.launch { openWith(context, id, index, mime) } }) {
                        Icon(Icons.AutoMirrored.Outlined.OpenInNew, "Öffnen mit …", tint = Color.White)
                    }
                    IconButton(onClick = onSave) { Icon(Icons.Outlined.Download, "Speichern", tint = Color.White) }
                }
                Box(Modifier.weight(1f).fillMaxWidth()) {
                    val page = html
                    when {
                        error != null -> Column(Modifier.align(Alignment.Center).padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            T(error!!, color = if (dark) Color.White else Color(0xFF1A1A1E))
                            T("Öffnen mit …", size = 15f, color = PinBlue, modifier = Modifier.padding(top = 16.dp)
                                .clickable { scope.launch { openWith(context, id, index, mime) } })
                        }
                        page == null -> CircularProgressIndicator(Modifier.align(Alignment.Center), color = PinBlue)
                        else -> AndroidView(
                            modifier = Modifier.fillMaxSize(),
                            factory = { ctx ->
                                WebView(ctx).apply {
                                    setBackgroundColor(android.graphics.Color.TRANSPARENT)
                                    // Keine Skripte, kein Netz, keine Dateien: nur die fertige Seite aus dem Kern.
                                    settings.javaScriptEnabled = false
                                    settings.allowFileAccess = false
                                    settings.allowContentAccess = false
                                    settings.blockNetworkLoads = true
                                    settings.builtInZoomControls = true
                                    settings.displayZoomControls = false
                                    settings.loadWithOverviewMode = false
                                    settings.useWideViewPort = true
                                    loadDataWithBaseURL(null, page, "text/html", "utf-8", null)
                                }
                            },
                        )
                    }
                }
            }
        }
    }
}

/** Anhang mit einer anderen App öffnen (volle Ansicht, z. B. Word oder Excel). */
suspend fun openWith(context: Context, id: Long, index: Int, mime: String) {
    val result = withContext(Dispatchers.IO) {
        runCatching {
            val a = Core.e.attachment(id, index.toUInt())
            val dir = File(context.cacheDir, "anhaenge").apply { mkdirs() }
            val safe = a.name.replace(Regex("[\\\\/:*?\"<>|]"), "_").ifEmpty { "anhang" }
            a.name to File(dir, safe).apply { writeBytes(a.data) }
        }
    }
    result.onSuccess { (name, file) ->
        val uri = FileProvider.getUriForFile(context, "de.klug.mail42.files", file)
        val intent = Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime.ifEmpty { "application/octet-stream" })
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(Intent.createChooser(intent, name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: ActivityNotFoundException) {
            android.widget.Toast.makeText(context, "Keine App zum Öffnen von „$name“ gefunden", android.widget.Toast.LENGTH_SHORT).show()
        }
    }
}
