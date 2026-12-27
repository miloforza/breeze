package app.melo.music.host

import app.melo.music.BuildConfig
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest

/** One release. The checksum comes from its own `breeze-android.json` or `breeze-android-beta.json`. */
data class UpdateAsset(val version: String, val code: Int, val url: String, val sha256: String, val size: Long) {
    /** Only this repository's releases of the same app: Breeze never takes a beta, nor the beta a `v*` release. */
    fun allowed(installed: Int, beta: Boolean = BuildConfig.BETA) = HASH.matches(sha256) && code > installed && size in 1..MAX_BYTES &&
        (if (beta) BETA else STABLE).matches(version) && url == "https://github.com/$REPOSITORY/releases/download/" +
        if (beta) "android-beta-v$version/breeze-android-beta.apk" else "v$version/Breeze-Android.apk"

    companion object {
        const val REPOSITORY = "miloforza/breeze"
        private const val MAX_BYTES = 400L shl 20
        private val STABLE = Regex("""\d+\.\d+\.\d+""")
        private val BETA = Regex("""\d+\.\d+\.\d+-beta\.\d+""")
        private val HASH = Regex("[a-f0-9]{64}")
    }
}

/** Fetches an update into a `.part` file, continues it after an interruption, and only then names it `.apk`. */
object UpdateTransfer {
    /** The bytes are not the release's: starting over is the only way on. */
    class Damaged : IOException("The update failed its checksum.")

    /** The release is gone; trying again will not help. */
    class Missing : IOException("The update is no longer available.")

    /** [from] is where [body] starts in the file, as the server says. */
    class Reply(val status: Int, val from: Long, val body: InputStream)

    fun target(dir: File, asset: UpdateAsset) = File(dir, "${asset.sha256}.apk")
    fun part(dir: File, asset: UpdateAsset) = File(dir, "${asset.sha256}.part")

    /** Deletes every other version, finished or not. */
    fun keepOnly(dir: File, asset: UpdateAsset?) {
        val keep = asset?.let { setOf(target(dir, it), part(dir, it)) }.orEmpty()
        dir.listFiles()?.forEach { if (it !in keep) it.delete() }
    }

    fun matches(file: File, asset: UpdateAsset) =
        file.length() == asset.size && hex(MessageDigest.getInstance("SHA-256").also { feed(file, it) }) == asset.sha256

    fun fetch(
        asset: UpdateAsset, dir: File, open: (from: Long) -> Reply,
        stopped: () -> Boolean = { false }, progress: (bytes: Long) -> Unit = {},
    ): File {
        val target = target(dir, asset)
        val part = part(dir, asset)
        dir.mkdirs()
        keepOnly(dir, asset)
        if (target.exists()) {
            if (matches(target, asset)) return target
            target.delete()
        }
        if (part.length() >= asset.size) part.delete()
        val reply = open(part.length())
        reply.body.use { body ->
            when (reply.status) {
                200 -> part.delete()
                206 -> if (reply.from != part.length()) { part.delete(); throw IOException("Wrong range.") }
                404, 410 -> throw Missing()
                416 -> { part.delete(); throw IOException("Range refused.") }
                else -> throw IOException("HTTP ${reply.status}")
            }
            val digest = MessageDigest.getInstance("SHA-256")
            if (part.exists()) feed(part, digest)
            var bytes = part.length()
            progress(bytes)
            FileOutputStream(part, true).use { out ->
                val buffer = ByteArray(1 shl 16)
                while (true) {
                    if (stopped()) throw InterruptedIOException("Stopped.")
                    val n = body.read(buffer)
                    if (n < 0) break
                    bytes += n
                    if (bytes > asset.size) { part.delete(); throw Damaged() }
                    digest.update(buffer, 0, n)
                    out.write(buffer, 0, n)
                    progress(bytes)
                }
                out.fd.sync()
            }
            // A connection that ends early keeps its bytes for the next try.
            if (bytes < asset.size) throw IOException("The download ended early.")
            if (hex(digest) != asset.sha256) { part.delete(); throw Damaged() }
        }
        Files.move(part.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        return target
    }

    private fun feed(file: File, digest: MessageDigest) = file.inputStream().use { input ->
        val buffer = ByteArray(1 shl 16)
        while (true) { val n = input.read(buffer); if (n < 0) break; digest.update(buffer, 0, n) }
    }

    private fun hex(digest: MessageDigest) = digest.digest().joinToString("") { "%02x".format(it) }
}
