package app.melo.music.host

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest

/** One beta release. The checksum comes from the release's own `breeze-android-beta.json`. */
data class UpdateAsset(val version: String, val code: Int, val url: String, val sha256: String, val size: Long) {
    /** Only this repository's beta prereleases: never the live app's `v*` builds, another host or an older beta. */
    fun allowed(installed: Int) = VERSION.matches(version) && HASH.matches(sha256) && code > installed && size in 1..MAX_BYTES &&
        url == "https://github.com/$REPOSITORY/releases/download/android-beta-v$version/$APK"

    companion object {
        const val REPOSITORY = "miloforza/breeze"
        const val APK = "breeze-android-beta.apk"
        private const val MAX_BYTES = 400L shl 20
        private val VERSION = Regex("""\d+\.\d+\.\d+-beta\.\d+""")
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

    fun matches(file: File, asset: UpdateAsset) =
        file.length() == asset.size && hex(MessageDigest.getInstance("SHA-256").also { feed(file, it) }) == asset.sha256

    fun fetch(
        asset: UpdateAsset, dir: File, open: (from: Long) -> Reply,
        stopped: () -> Boolean = { false }, progress: (bytes: Long) -> Unit = {},
    ): File {
        val target = target(dir, asset)
        val part = part(dir, asset)
        dir.mkdirs()
        dir.listFiles()?.forEach { if (it != target && it != part) it.delete() }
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
