package de.klug.mail42

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.klug.mail42.core.AttachmentEntry
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Anhänge finden, so wie man fragt: „letzte Rechnung von PayPal“, „Fotos von Anna“, „pdf Angebot“.
 * Die neueste passende Datei steht oben; Antippen öffnet PDFs und Bilder direkt in Mail42.
 */
@Composable
fun AttachmentsScreen(model: AppModel) {
    val p = P
    val scope = rememberCoroutineScope()
    var query by remember { mutableStateOf(if (model.options.view == "anhang-suche") "letzte Rechnung" else "") }
    var found by remember { mutableStateOf<List<AttachmentEntry>>(emptyList()) }
    var searched by remember { mutableStateOf(false) }
    var pdf by remember { mutableStateOf<AttachmentEntry?>(null) }
    var office by remember { mutableStateOf<AttachmentEntry?>(null) }
    var image by remember { mutableStateOf<AttachmentEntry?>(null) }
    val images = remember { mutableStateMapOf<Int, ImageBitmap>() }
    val focus = remember { FocusRequester() }
    BackHandler { model.back() }

    // Beim Tippen suchen, kurz abwarten, damit nicht jeder Buchstabe eine Suche auslöst.
    LaunchedEffect(query) {
        delay(250)
        found = Core.call { it.findAttachments(query) }.getOrDefault(emptyList())
        searched = true
    }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }

    fun open(a: AttachmentEntry) {
        when {
            isPdf(a.mimeType, a.name) -> pdf = a
            isOffice(a.mimeType, a.name) -> office = a
            isPreviewableImage(a.mimeType, a.name) -> scope.launch {
                val bmp = decodeImage(a.messageId, a.index.toInt())
                if (bmp != null) { images.clear(); images[0] = bmp; image = a } else model.go(Screen.Reader(a.messageId))
            }
            else -> model.go(Screen.Reader(a.messageId))
        }
    }

    Column(Modifier.fillMaxSize().background(p.background)) {
        Row(Modifier.fillMaxWidth().statusBarsPadding().height(56.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { model.back() }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Zurück", tint = p.text) }
            T("Anhänge finden", size = 18f, weight = FontWeight.SemiBold, modifier = Modifier.padding(start = 4.dp))
        }
        Row(
            Modifier.padding(horizontal = 16.dp).fillMaxWidth().height(46.dp)
                .border(1.dp, p.separator, RoundedCornerShape(14.dp)).padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Outlined.Search, null, tint = p.text3, modifier = Modifier.size(20.dp))
            BasicTextField(
                value = query,
                onValueChange = { query = it },
                singleLine = true,
                textStyle = TextStyle(color = p.text, fontSize = (15.5f * p.scale).sp, fontFamily = Fonts.ui),
                cursorBrush = SolidColor(p.brand),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { found.firstOrNull()?.let { open(it) } }),
                modifier = Modifier.weight(1f).padding(start = 10.dp).focusRequester(focus),
                decorationBox = { inner ->
                    Box(contentAlignment = Alignment.CenterStart) {
                        if (query.isEmpty()) T("z. B. „letzte Rechnung von PayPal“", size = 15f, color = p.text3, maxLines = 1)
                        inner()
                    }
                },
            )
            if (query.isNotEmpty()) Icon(Icons.Outlined.Close, "Leeren", tint = p.text3, modifier = Modifier.size(19.dp).clickable { query = "" })
        }
        if (searched && found.isEmpty()) {
            T(
                if (query.isBlank()) "Noch keine Anhänge da." else "Nichts gefunden. Versuch es mit einem Wort aus dem Dateinamen, dem Absender oder dem Betreff.",
                size = 14f, color = p.text2, modifier = Modifier.padding(24.dp),
            )
        }
        LazyColumn(Modifier.weight(1f).padding(top = 8.dp)) {
            items(found, key = { "${it.messageId}-${it.index}" }) { a ->
                val first = a == found.firstOrNull() && query.isNotBlank()
                Row(
                    Modifier.fillMaxWidth().clickable { open(a) }.padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        Modifier.size(44.dp).clip(RoundedCornerShape(10.dp)).background(if (first) p.aiBackground else p.surface),
                        contentAlignment = Alignment.Center,
                    ) {
                        val icon = when (a.kind) {
                            "pdf" -> Icons.Outlined.PictureAsPdf
                            "image" -> Icons.Outlined.Image
                            else -> Icons.Outlined.Description
                        }
                        Icon(icon, null, tint = if (a.kind == "pdf") p.danger else p.text2, modifier = Modifier.size(22.dp))
                    }
                    Column(Modifier.padding(start = 12.dp).weight(1f)) {
                        T(a.name, size = 15f, weight = if (first) FontWeight.SemiBold else FontWeight.Normal, maxLines = 1)
                        T("${a.sender} · ${a.dateLabel}", size = 12.5f, color = p.text2, maxLines = 1)
                        T(a.subject, size = 12.5f, color = p.text3, maxLines = 1)
                    }
                    if (first) T("Neueste", size = 11.5f, color = p.brand, weight = FontWeight.SemiBold, modifier = Modifier.padding(start = 8.dp))
                }
            }
            item { Spacer(Modifier.navigationBarsPadding().height(24.dp)) }
        }
    }

    office?.let { a ->
        OfficeViewer(a.messageId, a.index.toInt(), a.name, a.mimeType, onSave = { model.go(Screen.Reader(a.messageId)); office = null }, onClose = { office = null })
    }
    pdf?.let { a ->
        PdfViewer(a.messageId, a.index.toInt(), a.name, onSave = { model.go(Screen.Reader(a.messageId)); pdf = null }, onClose = { pdf = null })
    }
    image?.let { a ->
        ImageViewer(listOf(0), mapOf(0 to a.name), images, 0, onSave = { model.go(Screen.Reader(a.messageId)); image = null }, onClose = { image = null })
    }
}
