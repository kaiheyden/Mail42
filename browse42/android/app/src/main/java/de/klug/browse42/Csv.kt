package de.klug.browse42

data class Login(val origin: String, val username: String, val password: String, val note: String = "")
data class CsvResult(val logins: List<Login>, val skipped: Int, val valid: Boolean)

object Csv {
    /** RFC 4180: Anführungszeichen, Zeilenumbrüche im Feld, Komma oder Semikolon. */
    fun parse(text: String): List<List<String>> {
        val src = text.removePrefix("\uFEFF")
        val first = src.lineSequence().firstOrNull() ?: return emptyList()
        val sep = if (first.count { it == ';' } > first.count { it == ',' }) ';' else ','
        val rows = mutableListOf<List<String>>()
        var row = mutableListOf<String>()
        val field = StringBuilder()
        var quoted = false
        fun endField() { row.add(field.toString()); field.clear() }
        fun endRow() { endField(); if (row.any(String::isNotEmpty)) rows.add(row); row = mutableListOf() }
        var i = 0
        while (i < src.length) {
            val c = src[i]
            when {
                quoted && c == '"' -> if (src.getOrNull(i + 1) == '"') { field.append('"'); i++ } else quoted = false
                quoted -> field.append(c)
                c == '"' && field.isEmpty() -> quoted = true
                c == sep -> endField()
                c == '\n' || c == '\r' -> { if (c == '\r' && src.getOrNull(i + 1) == '\n') i++; endRow() }
                else -> field.append(c)
            }
            i++
        }
        endRow()
        return rows
    }

    /** Export aus dem Google Passwortmanager (auch Edge, Firefox, Safari): name,url,username,password,note. */
    fun passwords(text: String): CsvResult {
        val rows = parse(text)
        val head = rows.firstOrNull()?.map { it.trim().lowercase() } ?: return CsvResult(emptyList(), 0, false)
        fun col(vararg n: String) = head.indexOfFirst { it in n }
        val url = col("url", "website", "login_uri", "webseite")
        val user = col("username", "user", "login", "login_username", "benutzername")
        val pass = col("password", "login_password", "passwort")
        val note = col("note", "notes", "notizen")
        if (url < 0 || pass < 0) return CsvResult(emptyList(), 0, false)
        var skipped = 0
        val out = rows.drop(1).mapNotNull { r ->
            val raw = r.getOrElse(url) { "" }.trim()
            val origin = Urls.origin(if ("://" in raw) raw else "https://$raw")
            val p = r.getOrElse(pass) { "" }
            if (origin.isEmpty() || p.isEmpty()) { skipped++; null } else Login(origin, r.getOrElse(user) { "" }, p, r.getOrElse(note) { "" })
        }
        return CsvResult(out, skipped, true)
    }
}
