package de.klug.browse42

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

data class Entry(val id: Long, val origin: String, val username: String, val at: Long, val other: Boolean = false) {
    val host get() = Urls.bareHost(origin)
}

/** Verschlüsselt mit einem Schlüssel, der das Handy nie verlässt (Android Keystore). */
interface Vault { fun encrypt(text: String): ByteArray; fun decrypt(data: ByteArray): String }

class KeystoreVault : Vault {
    private val alias = "browse42-passwoerter"
    private val key: SecretKey by lazy {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(alias, null) as? SecretKey) ?: KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT).setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
            generateKey()
        }
    }
    override fun encrypt(text: String): ByteArray = Cipher.getInstance("AES/GCM/NoPadding").run { init(Cipher.ENCRYPT_MODE, key); iv + doFinal(text.toByteArray()) }
    override fun decrypt(data: ByteArray): String = Cipher.getInstance("AES/GCM/NoPadding").run { init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, data, 0, 12)); String(doFinal(data, 12, data.size - 12)) }
}

class Passwords(private val store: Store, private val vault: Vault = KeystoreVault()) {
    enum class Action { NONE, ADD, UPDATE }

    fun list() = store.secrets().map { Entry(it.id, it.origin, it.username, it.at) }
    fun reveal(id: Long): Login? = store.secrets().firstOrNull { it.id == id }?.let { r -> Login(r.origin, r.username, vault.decrypt(r.secret), r.note?.let(vault::decrypt) ?: "") }
    fun save(l: Login) = store.putSecret(l.origin, l.username, vault.encrypt(l.password), l.note.takeIf(String::isNotEmpty)?.let(vault::encrypt))
    fun remove(id: Long) = store.removeSecret(id)
    fun import(logins: List<Login>) = store.tx { logins.forEach(::save) }

    fun matches(url: String): List<Entry> = matching(list(), url)

    fun compare(url: String, username: String, password: String): Pair<Action, Entry?> {
        val same = matches(url).filter { !it.other || it.username == username }
        val hit = same.firstOrNull { it.username == username } ?: same.singleOrNull()?.takeIf { username.isEmpty() } ?: return Action.ADD to null
        return if (reveal(hit.id)?.password == password) Action.NONE to hit else Action.UPDATE to hit
    }

    companion object {
        /** Gleicher Host zuerst; andere Hosts derselben Domain nur mit Hinweis. Nie von https auf http. */
        fun matching(all: List<Entry>, url: String): List<Entry> {
            val https = url.startsWith("https:"); val host = Urls.bareHost(url); val site = Urls.site(url)
            if (host.isEmpty()) return emptyList()
            return all.filter { e ->
                if (e.origin.startsWith("https:") && !https) false
                else if (Urls.isIp(host)) e.origin.substringAfter("://") == Urls.origin(url).substringAfter("://")
                else e.host == host || Urls.site(e.origin) == site
            }.map { it.copy(other = it.host != host) }.sortedWith(compareBy<Entry> { it.other }.thenByDescending { it.at })
        }
        fun generate(): String {
            val sets = listOf("abcdefghijkmnpqrstuvwxyz", "ABCDEFGHJKLMNPQRSTUVWXYZ", "23456789"); val all = sets.joinToString(""); val rnd = SecureRandom()
            while (true) {
                val s = String(CharArray(18) { all[rnd.nextInt(all.length)] })
                if (sets.all { x -> s.any { it in x } }) return s.chunked(6).joinToString("-")
            }
        }
    }
}
