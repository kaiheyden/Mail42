package de.klug.browse42

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

data class Visit(val id: Long, val url: String, val title: String, val at: Long)
data class Page(val url: String, val title: String, val visits: Int, val typed: Int, val last: Long)
data class Bookmark(val id: Long, val url: String, val title: String, val folder: String)
data class SavedTab(val url: String, val title: String, val active: Boolean, val space: String = Raum.PRIVAT)
data class Tile(val title: String, val url: String)

/** Alles, was Browse42 sich merkt. Private Tabs schreiben hier nichts hinein. */
class Store(context: Context, name: String? = "browse42.db") : SQLiteOpenHelper(context, name, null, 2) {
    override fun onConfigure(db: SQLiteDatabase) { db.enableWriteAheadLogging(); db.rawQuery("PRAGMA secure_delete=ON", null).close() }
    override fun onCreate(db: SQLiteDatabase) {
        listOf(
            "CREATE TABLE pages(url TEXT PRIMARY KEY, title TEXT NOT NULL, visits INTEGER NOT NULL, typed INTEGER NOT NULL, last INTEGER NOT NULL)",
            "CREATE TABLE visits(id INTEGER PRIMARY KEY, url TEXT NOT NULL, at INTEGER NOT NULL)", "CREATE INDEX v_at ON visits(at)", "CREATE INDEX v_url ON visits(url)",
            "CREATE TABLE bookmarks(id INTEGER PRIMARY KEY, url TEXT NOT NULL, title TEXT NOT NULL, folder TEXT NOT NULL)",
            "CREATE TABLE icons(host TEXT PRIMARY KEY, png BLOB NOT NULL)",
            "CREATE TABLE tabs(pos INTEGER PRIMARY KEY, url TEXT NOT NULL, title TEXT NOT NULL, active INTEGER NOT NULL, space TEXT NOT NULL DEFAULT 'privat')",
            "CREATE TABLE tiles(pos INTEGER PRIMARY KEY, title TEXT NOT NULL, url TEXT NOT NULL)",
            "CREATE TABLE downloads(id INTEGER PRIMARY KEY, name TEXT NOT NULL, url TEXT NOT NULL, at INTEGER NOT NULL)",
            "CREATE TABLE permissions(origin TEXT NOT NULL, kind TEXT NOT NULL, allow INTEGER NOT NULL, PRIMARY KEY(origin, kind))",
            "CREATE TABLE passwords(id INTEGER PRIMARY KEY, origin TEXT NOT NULL, username TEXT NOT NULL, secret BLOB NOT NULL, note BLOB, at INTEGER NOT NULL, UNIQUE(origin, username))",
            "CREATE TABLE kv(k TEXT PRIMARY KEY, v TEXT NOT NULL)", "CREATE TABLE sync_out(id INTEGER PRIMARY KEY, event TEXT NOT NULL)",
        ).forEach(db::execSQL)
        listOf(Tile("Google", "https://www.google.com/"), Tile("YouTube", "https://m.youtube.com/"), Tile("Maps", "https://www.google.com/maps"), Tile("Wikipedia", "https://de.wikipedia.org/"), Tile("Tagesschau", "https://www.tagesschau.de/"))
            .forEachIndexed { i, t -> db.execSQL("INSERT INTO tiles VALUES(?,?,?)", arrayOf<Any>(i, t.title, t.url)) }
    }
    override fun onUpgrade(db: SQLiteDatabase, old: Int, new: Int) { if (old < 2) db.execSQL("ALTER TABLE tabs ADD COLUMN space TEXT NOT NULL DEFAULT 'privat'") }

    private val db get() = writableDatabase
    private fun <T> all(sql: String, vararg args: String, read: (Cursor) -> T): List<T> = db.rawQuery(sql, args).use { c -> buildList { while (c.moveToNext()) add(read(c)) } }
    private fun run(sql: String, vararg args: Any?) = db.execSQL(sql, args)
    fun <T> tx(fn: () -> T): T { db.beginTransaction(); try { return fn().also { db.setTransactionSuccessful() } } finally { db.endTransaction() } }
    private fun like(q: String) = "%" + q.replace(Regex("[\\\\%_]"), "\\\\$0") + "%"

    // Verlauf
    /** Meldet dem Abgleich, was hier passiert ist. Was von anderen Geräten kommt, geht direkt über putVisit und drop…. */
    var sync: Sync? = null
    fun addVisit(url: String, title: String, typed: Boolean, at: Long = System.currentTimeMillis()) { tx { putVisit(url, title, typed, at) }; sync?.visit(url, at) }
    fun putVisit(url: String, title: String, typed: Boolean, at: Long) {
        val known = all("SELECT 1 FROM pages WHERE url=?", url) { 1 }.isNotEmpty()
        if (known) run("UPDATE pages SET visits=visits+1, typed=typed+?, last=MAX(last,?), title=CASE WHEN ?<>'' THEN ? ELSE title END WHERE url=?", if (typed) 1 else 0, at, title, title, url)
        else run("INSERT INTO pages VALUES(?,?,1,?,?)", url, title, if (typed) 1 else 0, at)
        run("INSERT INTO visits(url,at) VALUES(?,?)", url, at)
    }
    fun setTitle(url: String, title: String) = run("UPDATE pages SET title=? WHERE url=?", title, url)
    fun history(q: String = "", limit: Int = 500) = all("SELECT v.id, v.url, p.title, v.at FROM visits v JOIN pages p ON p.url=v.url WHERE v.url LIKE ? ESCAPE '\\' OR p.title LIKE ? ESCAPE '\\' ORDER BY v.at DESC, v.id DESC LIMIT $limit", like(q), like(q)) { Visit(it.getLong(0), it.getString(1), it.getString(2), it.getLong(3)) }
    fun deleteVisit(id: Long) { val (url, at) = all("SELECT url, at FROM visits WHERE id=$id") { it.getString(0) to it.getLong(1) }.firstOrNull() ?: return; tx { dropVisit(url, at) }; sync?.removed(url, at) }
    fun dropVisit(url: String, at: Long) { run("DELETE FROM visits WHERE url=? AND at=?", url, at); run("DELETE FROM pages WHERE url=? AND NOT EXISTS(SELECT 1 FROM visits WHERE url=?)", url, url) }
    fun dropRange(from: Long, to: Long) { run("DELETE FROM visits WHERE at>=? AND at<=?", from, to); run("DELETE FROM pages WHERE url NOT IN (SELECT url FROM visits)") }
    fun hasVisit(url: String, at: Long) = all("SELECT 1 FROM visits WHERE url=? AND at=$at", url) { 1 }.isNotEmpty()
    fun visitsSince(at: Long, limit: Int) = all("SELECT url, at FROM visits WHERE at>$at ORDER BY at DESC LIMIT $limit") { it.getString(0) to it.getLong(1) }.reversed()
    fun title(url: String) = all("SELECT title FROM pages WHERE url=?", url) { it.getString(0) }.firstOrNull() ?: ""

    // Abgleich: Einstellungen und was noch hinausmuss
    fun kv(k: String) = all("SELECT v FROM kv WHERE k=?", k) { it.getString(0) }.firstOrNull()
    fun setKv(k: String, v: String?) = if (v == null) run("DELETE FROM kv WHERE k=?", k) else run("INSERT OR REPLACE INTO kv VALUES(?,?)", k, v)
    fun addOut(event: String) = run("INSERT INTO sync_out(event) VALUES(?)", event)
    fun out(limit: Int) = all("SELECT id, event FROM sync_out ORDER BY id LIMIT $limit") { it.getLong(0) to it.getString(1) }
    fun clearOut(to: Long = Long.MAX_VALUE) = run("DELETE FROM sync_out WHERE id<=?", to)
    fun dropOutVisits() = run("DELETE FROM sync_out WHERE event LIKE '%\"k\":\"v\"%'")

    fun clearHistory(since: Long = 0) { tx { dropRange(since, Long.MAX_VALUE); run("DELETE FROM icons") }; sync?.cleared(since) }

    /** Treffer für die Adresszeile: häufig und kürzlich besucht zuerst, jedes Wort muss vorkommen. */
    fun searchPages(q: String, limit: Int = 5): List<Page> {
        val words = q.lowercase().split(Regex("\\s+")).filter(String::isNotEmpty).take(6)
        if (words.isEmpty()) return emptyList()
        val where = words.joinToString(" AND ") { "(url LIKE ? ESCAPE '\\' OR title LIKE ? ESCAPE '\\')" }
        val now = System.currentTimeMillis()
        return all("SELECT * FROM pages WHERE $where ORDER BY last DESC LIMIT 300", *words.flatMap { listOf(like(it), like(it)) }.toTypedArray()) { Page(it.getString(0), it.getString(1), it.getInt(2), it.getInt(3), it.getLong(4)) }
            .sortedByDescending { p ->
                val days = (now - p.last) / 864e5
                (p.visits + p.typed * 4) * (if (days < 4) 1.0 else if (days < 14) 0.7 else if (days < 60) 0.4 else 0.2) + (if (Urls.bareHost(p.url).startsWith(words[0])) 50 else 0) - p.url.length / 200.0
            }.take(limit)
    }

    // Symbole
    fun icon(host: String): ByteArray? = all("SELECT png FROM icons WHERE host=?", host) { it.getBlob(0) }.firstOrNull()
    fun setIcon(host: String, png: ByteArray) = run("INSERT OR REPLACE INTO icons VALUES(?,?)", host, png)

    // Lesezeichen
    fun bookmarks() = all("SELECT id,url,title,folder FROM bookmarks ORDER BY folder<>'', folder COLLATE NOCASE, id") { Bookmark(it.getLong(0), it.getString(1), it.getString(2), it.getString(3)) }
    fun bookmark(url: String) = bookmarks().firstOrNull { it.url == url }
    fun addBookmark(url: String, title: String, folder: String = "") = run("INSERT INTO bookmarks(url,title,folder) VALUES(?,?,?)", url, title.ifBlank { url }, folder)
    fun updateBookmark(b: Bookmark) = run("UPDATE bookmarks SET url=?, title=?, folder=? WHERE id=?", b.url, b.title, b.folder, b.id)
    fun removeBookmark(id: Long) = run("DELETE FROM bookmarks WHERE id=?", id)
    fun importBookmarks(list: List<Bookmark>): Int = tx {
        val have = bookmarks().map { it.url to it.folder }.toHashSet()
        list.count { b -> have.add(b.url to b.folder).also { if (it) addBookmark(b.url, b.title, b.folder) } }
    }

    // Tabs der letzten Sitzung, Kacheln
    fun saveTabs(tabs: List<SavedTab>) = tx { run("DELETE FROM tabs"); tabs.forEachIndexed { i, t -> run("INSERT INTO tabs(pos,url,title,active,space) VALUES(?,?,?,?,?)", i, t.url, t.title, if (t.active) 1 else 0, t.space) } }
    fun tabs() = all("SELECT url,title,active,space FROM tabs ORDER BY pos") { SavedTab(it.getString(0), it.getString(1), it.getInt(2) == 1, it.getString(3)) }
    fun tiles() = all("SELECT title,url FROM tiles ORDER BY pos") { Tile(it.getString(0), it.getString(1)) }
    fun saveTiles(tiles: List<Tile>) = tx { run("DELETE FROM tiles"); tiles.forEachIndexed { i, t -> run("INSERT INTO tiles VALUES(?,?,?)", i, t.title, t.url) } }

    // Downloads (id vom Android-Download-Manager, negativ für selbst gespeicherte Dateien)
    fun addDownload(id: Long, name: String, url: String) = run("INSERT OR REPLACE INTO downloads VALUES(?,?,?,?)", id, name, url, System.currentTimeMillis())
    fun downloads() = all("SELECT id,name,url,at FROM downloads ORDER BY at DESC LIMIT 200") { DownloadRow(it.getLong(0), it.getString(1), it.getString(2), it.getLong(3)) }
    fun removeDownload(id: Long) = run("DELETE FROM downloads WHERE id=?", id)

    // Berechtigungen
    fun permission(origin: String, kind: String) = all("SELECT allow FROM permissions WHERE origin=? AND kind=?", origin, kind) { it.getInt(0) == 1 }.firstOrNull()
    fun setPermission(origin: String, kind: String, allow: Boolean) = run("INSERT OR REPLACE INTO permissions VALUES(?,?,?)", origin, kind, if (allow) 1 else 0)
    fun permissions() = all("SELECT origin,kind,allow FROM permissions ORDER BY origin") { Triple(it.getString(0), it.getString(1), it.getInt(2) == 1) }
    fun removePermission(origin: String, kind: String) = run("DELETE FROM permissions WHERE origin=? AND kind=?", origin, kind)

    // Passwörter (verschlüsselt, siehe Passwords)
    fun secrets() = all("SELECT id,origin,username,secret,note,at FROM passwords ORDER BY origin, username") { SecretRow(it.getLong(0), it.getString(1), it.getString(2), it.getBlob(3), if (it.isNull(4)) null else it.getBlob(4), it.getLong(5)) }
    fun putSecret(origin: String, username: String, secret: ByteArray, note: ByteArray?) {
        val v = ContentValues().apply { put("origin", origin); put("username", username); put("secret", secret); put("note", note); put("at", System.currentTimeMillis()) }
        db.insertWithOnConflict("passwords", null, v, SQLiteDatabase.CONFLICT_REPLACE)
    }
    fun removeSecret(id: Long) = run("DELETE FROM passwords WHERE id=?", id)
}
data class DownloadRow(val id: Long, val name: String, val url: String, val at: Long)
class SecretRow(val id: Long, val origin: String, val username: String, val secret: ByteArray, val note: ByteArray?, val at: Long)
