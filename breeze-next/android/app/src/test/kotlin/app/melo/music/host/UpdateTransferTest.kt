package app.melo.music.host

import androidx.work.NetworkType
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.security.MessageDigest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class UpdateTransferTest {
    @get:Rule val folder = TemporaryFolder()
    private val apk = ByteArray(200_000) { (it * 31).toByte() }
    private val asset = UpdateAsset(
        "0.7.0-beta.2", 700002, "https://github.com/miloforza/breeze/releases/download/android-beta-v0.7.0-beta.2/breeze-android-beta.apk",
        MessageDigest.getInstance("SHA-256").digest(apk).joinToString("") { "%02x".format(it) }, apk.size.toLong(),
    )
    private val dir get() = File(folder.root, "updates")

    /** Breaks off after [limit] bytes, as a lost connection does. */
    private class Broken(private val bytes: ByteArray, private val limit: Int) : InputStream() {
        private var at = 0
        override fun read(): Int = if (at >= limit) throw IOException("lost") else bytes[at++].toInt() and 255
    }

    private fun whole(bytes: ByteArray = apk) = { _: Long -> UpdateTransfer.Reply(200, 0, ByteArrayInputStream(bytes)) }

    @Test fun onlyNewerBetasOfThisRepositoryAreAllowed() {
        assertTrue(asset.allowed(700001, beta = true))
        assertFalse("same version", asset.allowed(700002, beta = true))
        val base = "https://github.com/miloforza/breeze/releases/download"
        listOf(
            asset.copy(version = "0.6.89", url = "$base/v0.6.89/breeze-android-beta.apk"),
            asset.copy(url = "$base/v0.7.0/breeze-android-beta.apk"),
            asset.copy(url = "$base/android-beta-v0.7.0-beta.2/breeze-android-arm64.apk"),
            asset.copy(url = asset.url.replace("miloforza", "someone")),
            asset.copy(url = asset.url.replace("https", "http")),
            asset.copy(sha256 = "x"),
            asset.copy(size = 0),
            asset.copy(size = 1L shl 40),
        ).forEach { assertFalse("$it", it.allowed(700001, beta = true)) }
    }

    @Test fun breezeTakesOnlyItsOwnReleases() {
        val stable = asset.copy(version = "0.7.1", code = 701, url = "https://github.com/miloforza/breeze/releases/download/v0.7.1/Breeze-Android.apk")
        assertTrue(stable.allowed(700, beta = false))
        assertFalse("older", stable.allowed(701, beta = false))
        assertFalse("a beta", asset.allowed(700, beta = false))
        assertFalse("for the beta", stable.allowed(700, beta = true))
        assertFalse(stable.copy(url = stable.url.replace("v0.7.1", "v0.7.2")).allowed(700, beta = false))
    }

    @Test fun aVerifiedDownloadIsNamedApkAndNotFetchedTwice() {
        dir.mkdirs()
        File(dir, "older.apk").writeText("old")
        val seen = mutableListOf<Long>()
        val file = UpdateTransfer.fetch(asset, dir, whole(), progress = seen::add)
        assertArrayEquals(apk, file.readBytes())
        assertEquals(listOf("${asset.sha256}.apk"), dir.list()!!.toList())
        assertEquals(seen.sorted(), seen)
        assertEquals(asset.size, seen.last())
        assertEquals(file, UpdateTransfer.fetch(asset, dir, { throw AssertionError("fetched again") }))
        // A file changed on disk is fetched anew.
        file.writeBytes(ByteArray(apk.size))
        assertArrayEquals(apk, UpdateTransfer.fetch(asset, dir, whole()).readBytes())
    }

    @Test fun onlyTheWantedVersionStays() {
        dir.mkdirs()
        val newer = asset.copy(version = "0.7.0-beta.3", code = 700003, sha256 = "b".repeat(64))
        listOf(asset, newer).forEach { UpdateTransfer.target(dir, it).writeText("a"); UpdateTransfer.part(dir, it).writeText("p") }
        UpdateTransfer.keepOnly(dir, newer)
        assertEquals(setOf(UpdateTransfer.target(dir, newer), UpdateTransfer.part(dir, newer)), dir.listFiles()!!.toSet())
        UpdateTransfer.keepOnly(dir, null)
        assertEquals(0, dir.list()!!.size)
        UpdateTransfer.keepOnly(File(folder.root, "none"), null)
    }

    @Test fun onlyADownloadAskedForUsesAnyConnection() {
        assertEquals(NetworkType.CONNECTED, Updates.network(quiet = false, name = "any"))
        assertEquals(NetworkType.UNMETERED, Updates.network(quiet = true, name = "wifi"))
        assertEquals(NetworkType.METERED, Updates.network(quiet = true, name = "mobile"))
        assertEquals(NetworkType.NOT_ROAMING, Updates.network(quiet = true, name = "any"))
    }

    @Test fun aLostConnectionContinuesWhereItEnded() {
        assertThrows(IOException::class.java) {
            UpdateTransfer.fetch(asset, dir, { UpdateTransfer.Reply(200, 0, Broken(apk, 150_000)) })
        }
        val kept = UpdateTransfer.part(dir, asset).length()
        assertTrue("kept $kept", kept > 0)
        assertFalse(UpdateTransfer.target(dir, asset).exists())
        var asked = -1L
        val file = UpdateTransfer.fetch(asset, dir, { from ->
            asked = from
            UpdateTransfer.Reply(206, from, ByteArrayInputStream(apk, from.toInt(), apk.size))
        })
        assertEquals(kept, asked)
        assertArrayEquals(apk, file.readBytes())
    }

    @Test fun aServerWithoutRangesStartsOver() {
        assertThrows(IOException::class.java) { UpdateTransfer.fetch(asset, dir, { UpdateTransfer.Reply(200, 0, Broken(apk, 90_000)) }) }
        assertArrayEquals(apk, UpdateTransfer.fetch(asset, dir, whole()).readBytes())
        // An answer from the wrong place is not glued on.
        UpdateTransfer.target(dir, asset).delete()
        UpdateTransfer.part(dir, asset).writeBytes(apk.copyOf(500))
        assertThrows(IOException::class.java) { UpdateTransfer.fetch(asset, dir, { UpdateTransfer.Reply(206, 0, ByteArrayInputStream(apk)) }) }
        assertFalse(UpdateTransfer.part(dir, asset).exists())
    }

    @Test fun wrongBytesAreDeletedAndNeverOffered() {
        val changed = apk.clone().also { it[1000] = 7 }
        listOf(changed, apk + 1).forEach { bytes ->
            assertThrows(UpdateTransfer.Damaged::class.java) { UpdateTransfer.fetch(asset, dir, whole(bytes)) }
            assertEquals(0, dir.list()!!.size)
        }
    }

    @Test fun stoppingKeepsThePartAndMissingReleasesGiveUp() {
        var bytes = 0L
        assertThrows(InterruptedIOException::class.java) {
            UpdateTransfer.fetch(asset, dir, whole(), stopped = { bytes > 0 }, progress = { bytes = it })
        }
        assertTrue(UpdateTransfer.part(dir, asset).length() in 1 until asset.size)
        val none = ByteArrayInputStream(ByteArray(0))
        assertThrows(UpdateTransfer.Missing::class.java) { UpdateTransfer.fetch(asset, dir, { UpdateTransfer.Reply(404, 0, none) }) }
        assertThrows(IOException::class.java) { UpdateTransfer.fetch(asset, dir, { UpdateTransfer.Reply(503, 0, none) }) }
        assertTrue("kept for the next try", UpdateTransfer.part(dir, asset).exists())
    }
}
