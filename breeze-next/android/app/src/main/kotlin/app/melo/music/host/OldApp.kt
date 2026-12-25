package app.melo.music.host

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.cache.SimpleCache
import java.io.ByteArrayInputStream
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONArray
import org.json.JSONObject

/**
 * What Breeze 0.6 left on this phone. It was a web page, so its library sits in the storage of a page that no longer
 * exists: an empty one from the same address reads it. Nothing here changes the old library.
 */
object OldApp {
    private const val ORIGIN = "https://appassets.androidplatform.net"
    private const val ACCOUNT = "breeze_cloud_account"
    private const val CODES = "breeze_backup_codes"
    private const val TIMEOUT_MS = 12_000L

    fun present(context: Context) = File(context.dataDir, "app_webview").isDirectory

    /** Answers with `web`, `account`, `codes` and `lockScreenPlayer`, or null when the storage could not be opened. */
    fun read(context: Context, done: (Map<String, Any?>?) -> Unit) = storage(context) { web ->
        done(web?.let {
            mapOf(
                "web" to it, "account" to account(context), "codes" to codes(context),
                "lockScreenPlayer" to context.getSharedPreferences("playback", Context.MODE_PRIVATE).getBoolean("lockScreenPlayer", true),
            )
        })
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun storage(context: Context, done: (Map<String, String>?) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        var view: WebView? = null
        var answered = false
        fun finish(result: Map<String, String>?) {
            if (answered) return
            answered = true
            main.removeCallbacksAndMessages(null)
            // Not from inside its own callback.
            main.post { view?.destroy() }
            done(result)
        }
        try {
            view = WebView(context).apply {
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                webViewClient = object : WebViewClient() {
                    /** The page is empty and nothing is ever fetched. */
                    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest) = WebResourceResponse(
                        "text/html", "utf-8", ByteArrayInputStream("<!doctype html><title>Breeze</title>".toByteArray()),
                    )
                    override fun onPageFinished(view: WebView, url: String) {
                        view.evaluateJavascript("JSON.stringify(Object.assign({}, localStorage))") { reply ->
                            // The reply is a JSON string holding JSON.
                            finish(runCatching { strings(JSONObject(JSONArray("[$reply]").getString(0))) }.getOrNull())
                        }
                    }
                    override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) = finish(null)
                }
                loadUrl("$ORIGIN/index.html")
            }
            main.postDelayed({ finish(null) }, TIMEOUT_MS)
        } catch (missing: RuntimeException) {
            // Android's web view is switched off or being updated. The next start tries again.
            finish(null)
        }
    }

    private fun strings(json: JSONObject) = json.keys().asSequence().associateWith(json::optString)

    private fun account(context: Context): Map<String, String> {
        val prefs = context.getSharedPreferences(ACCOUNT, Context.MODE_PRIVATE)
        return mapOf("access" to "access_token", "refresh" to "refresh_token", "user" to "user_json", "device" to "device_id")
            .mapValues { prefs.getString(it.value, "").orEmpty() }
    }

    /** Backup codes by the SHA-256 of the account's email, opened with the key Android keeps for them. */
    private fun codes(context: Context): Map<String, List<String>> = context.getSharedPreferences(CODES, Context.MODE_PRIVATE).all
        .filterKeys { it.startsWith("codes.") }.mapNotNull { (name, value) ->
            runCatching {
                val (iv, sealed) = JSONObject(value as String).getString("sealed").split(":", limit = 2).map { Base64.decode(it, Base64.NO_WRAP) }
                val key = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.getKey("breeze_backup_codes_v1", null) as SecretKey
                val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv)) }
                val codes = JSONArray(String(cipher.doFinal(sealed), Charsets.UTF_8))
                name.removePrefix("codes.") to List(codes.length(), codes::getString)
            }.getOrNull()
        }.toMap()

    /** Everything arrived. The sign-in now lives in Android Keystore, so its plain copy goes, and so does what can be fetched again. */
    fun done(context: Context) {
        context.getSharedPreferences(ACCOUNT, Context.MODE_PRIVATE).edit().remove("access_token").remove("refresh_token").commit()
        runCatching { SimpleCache.delete(File(context.cacheDir, "playback-audio"), StandaloneDatabaseProvider(context)) }
        File(context.filesDir, "updates").deleteRecursively()
        File(context.filesDir, "artwork-cache").deleteRecursively()
    }
}
