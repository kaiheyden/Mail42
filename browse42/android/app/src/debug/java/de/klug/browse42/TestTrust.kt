package de.klug.browse42

import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.X509TrustManager

/** Nur in der Prüfversion: erlaubt den Tests ein Postfach mit eigenem Zertifikat. In der Auslieferung gibt es das nicht. */
object TestTrust {
    @android.annotation.SuppressLint("CustomX509TrustManager", "TrustAllX509TrustManager")
    fun factory(): SSLSocketFactory = SSLContext.getInstance("TLS").apply { init(null, arrayOf(object : X509TrustManager { override fun checkClientTrusted(c: Array<X509Certificate>, a: String) = Unit; override fun checkServerTrusted(c: Array<X509Certificate>, a: String) = Unit; override fun getAcceptedIssuers() = emptyArray<X509Certificate>() }), null) }.socketFactory
}
