package de.klug.browse42

import android.app.DownloadManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.Base64
import android.webkit.URLUtil
import android.webkit.WebView
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

data class DownloadItem(val id: Long, val name: String, val url: String, val at: Long, val state: State, val done: Long, val total: Long) {
    enum class State { RUNNING, DONE, FAILED, GONE }
}

/** Dateien lädt der Download-Dienst von Android: läuft weiter, auch wenn der Browser zu ist. */
object Downloads {
    private fun manager(c: Context) = c.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager

    fun start(b: Browser, tab: Tab, url: String, agent: String?, disposition: String?, mime: String?) {
        if (url.startsWith("data:")) return data(b, url)
        if (!Urls.isWeb(url)) return
        val a = Web.activity ?: return
        val name = URLUtil.guessFileName(url, disposition, mime?.takeIf { it != "application/octet-stream" }).replace(Regex("[\\u202a-\\u202e\\u2066-\\u2069]"), "_")
        val go = {
            runCatching {
                val r = DownloadManager.Request(Uri.parse(url)).setTitle(name).setMimeType(mime).setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED).setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, name)
                Web.cookies(tab).getCookie(url)?.let { r.addRequestHeader("Cookie", it) }
                agent?.let { r.addRequestHeader("User-Agent", it) }
                if (Urls.isWeb(tab.url)) r.addRequestHeader("Referer", if (Urls.origin(tab.url) == Urls.origin(url)) tab.url else Urls.origin(tab.url) + "/")
                val id = manager(b.app).enqueue(r); if (!tab.isPrivate) b.store.addDownload(id, name, url)
                b.version++; b.say("Lädt: $name")
            }.onFailure { b.say("Der Download hat nicht geklappt.") }
        }
        if (Build.VERSION.SDK_INT < 29) a.rights(listOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE)) { if (it) go() } else go()
    }

    fun list(b: Browser): List<DownloadItem> {
        val rows = b.store.downloads(); if (rows.isEmpty()) return emptyList()
        val ids = rows.map { it.id }.filter { it > 0 }.ifEmpty { listOf(-1L) }.toLongArray()
        val states = HashMap<Long, Triple<Int, Long, Long>>()
        runCatching { manager(b.app).query(DownloadManager.Query().setFilterById(*ids)).use { c ->
            while (c.moveToNext()) states[c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_ID))] = Triple(c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)), c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)), c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)))
        } }
        return rows.map { r ->
            val s = states[r.id]
            DownloadItem(r.id, r.name, r.url, r.at, when { r.id < 0 -> DownloadItem.State.DONE; s == null -> DownloadItem.State.GONE; s.first == DownloadManager.STATUS_SUCCESSFUL -> DownloadItem.State.DONE; s.first == DownloadManager.STATUS_FAILED -> DownloadItem.State.FAILED; else -> DownloadItem.State.RUNNING }, s?.second ?: 0, s?.third ?: 0)
        }
    }
    fun open(b: Browser, d: DownloadItem) {
        val uri = if (d.id < 0) Uri.parse(d.url) else manager(b.app).getUriForDownloadedFile(d.id)
        val type = uri?.let { b.app.contentResolver.getType(it) } ?: android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(d.name.substringAfterLast('.', "").lowercase()) ?: "*/*"
        runCatching { b.app.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri!!, type).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)) }.onFailure { b.say("Keine App kann diese Datei öffnen.") }
    }
    fun remove(b: Browser, d: DownloadItem) { if (d.state == DownloadItem.State.RUNNING) manager(b.app).remove(d.id); b.store.removeDownload(d.id); b.version++ }

    // ---------- Dateien, die eine Seite selbst erzeugt ----------
    fun askBlob(tab: Tab, w: WebView, url: String, name: String) {
        // Die Seite hat sich die Datei samt Namen beim Tippen gemerkt. Ohne Rückweg holen wir sie direkt.
        if (runCatching { tab.reply!!.postMessage(JSONObject().put("blob", url).put("name", name).toString()) }.isSuccess) return
        w.evaluateJavascript("(async()=>{try{const b=await(await fetch(${JSONObject.quote(url)})).blob();const r=new FileReader();r.onload=()=>b42bruecke.postMessage(JSON.stringify({t:'blob',name:${JSONObject.quote(name)},type:b.type,data:b.size>4e7?'':r.result.split(',')[1]||''}));r.readAsDataURL(b)}catch(e){b42bruecke.postMessage('{\"t\":\"blob\"}')}})()", null)
    }
    fun blob(b: Browser, m: JSONObject) = save(b, m.optString("name"), m.optString("type")) { Base64.decode(m.optString("data"), Base64.DEFAULT) }
    private fun data(b: Browser, url: String) {
        val head = url.substring(5).substringBefore(','); val body = url.substringAfter(',', ""); val mime = head.substringBefore(';').ifEmpty { "text/plain" }
        save(b, URLUtil.guessFileName("https://x/Datei", null, mime), mime) { if (head.endsWith(";base64")) Base64.decode(Uri.decode(body), Base64.DEFAULT) else Uri.decode(body).toByteArray() }
    }
    private fun save(b: Browser, name: String, mime: String, bytes: () -> ByteArray) {
        b.scope.launch {
            val clean = name.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001f]"), "_").trimStart('.').take(120).ifEmpty { "Datei" }
            val uri = withContext(Dispatchers.IO) { runCatching {
                val data = bytes(); check(data.isNotEmpty())
                if (Build.VERSION.SDK_INT >= 29) {
                    val r = b.app.contentResolver
                    r.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, ContentValues().apply { put(MediaStore.Downloads.DISPLAY_NAME, clean); put(MediaStore.Downloads.MIME_TYPE, mime.ifEmpty { "application/octet-stream" }) })!!.also { u -> r.openOutputStream(u)!!.use { it.write(data) } }
                } else File(b.app.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), clean).also { it.writeBytes(data) }.let(Uri::fromFile)
            }.getOrNull() }
            if (uri == null) return@launch b.say("Der Download hat nicht geklappt.")
            if (b.active?.isPrivate != true) b.store.addDownload(-System.currentTimeMillis(), clean, uri.toString())
            val item = DownloadItem(-1, clean, uri.toString(), 0, DownloadItem.State.DONE, 0, 0)
            b.version++; b.say("Gesichert: $clean", "Öffnen") { open(b, item) }
        }
    }
}
