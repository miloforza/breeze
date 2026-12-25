package app.melo.music.host

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/** Small artwork loader for the widgets and lock screen: HTTPS or the app's own offline files. */
object Artwork {
    private const val MAX_BYTES = 8 * 1024 * 1024
    private val io = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())
    private val cache = object : LruCache<String, Bitmap>(24 * 1024 * 1024) {
        override fun sizeOf(key: String, value: Bitmap) = value.byteCount
    }

    fun load(source: String, maxPx: Int, done: (Bitmap?) -> Unit) {
        if (source.isEmpty()) return done(null)
        val key = "$maxPx|$source"
        cache.get(key)?.let { return done(it) }
        io.execute {
            val bitmap = try { decode(readSharpest(source), maxPx) } catch (_: Exception) { null }
            main.post { if (bitmap != null) cache.put(key, bitmap); done(bitmap) }
        }
    }

    /** Some old videos have no 720p still. */
    private fun readSharpest(source: String): ByteArray = try {
        read(source)
    } catch (e: Exception) {
        if (!source.contains("/hq720.jpg")) throw e
        read(source.replace("/hq720.jpg", "/hqdefault.jpg"))
    }

    private fun read(source: String): ByteArray {
        val uri = Uri.parse(source)
        if (uri.scheme == "file") return File(uri.path!!).also { require(it.length() < MAX_BYTES) }.readBytes()
        require(uri.scheme == "https")
        val c = URL(source).openConnection() as HttpURLConnection
        c.connectTimeout = 10_000; c.readTimeout = 10_000
        try {
            require(c.responseCode == 200)
            val out = ByteArrayOutputStream()
            c.inputStream.use { input ->
                val buffer = ByteArray(16 * 1024)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    require(out.size() + n <= MAX_BYTES)
                    out.write(buffer, 0, n)
                }
            }
            return out.toByteArray()
        } finally { c.disconnect() }
    }

    private fun decode(bytes: ByteArray, maxPx: Int): Bitmap? {
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, o)
        var sample = 1
        while (maxOf(o.outWidth, o.outHeight) / (sample * 2) >= maxPx) sample *= 2
        val full = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        val longest = maxOf(full.width, full.height)
        if (longest <= maxPx) return full
        val r = maxPx.toFloat() / longest
        return Bitmap.createScaledBitmap(full, maxOf(1, (full.width * r).toInt()), maxOf(1, (full.height * r).toInt()), true)
    }
}
