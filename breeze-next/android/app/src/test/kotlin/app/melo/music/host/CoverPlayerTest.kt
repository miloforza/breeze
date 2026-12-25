package app.melo.music.host

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class CoverPlayerTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun playsOnlyClipsBreezeSaved() {
        val home = folder.newFolder("home")
        val clip = File(home, "covers/1.mp4").apply { parentFile!!.mkdirs(); writeText("x") }
        val other = folder.newFile("2.mp4")
        assertTrue(CoverPlayer.allowed(clip, home))
        assertFalse(CoverPlayer.allowed(other, home))
        assertFalse(CoverPlayer.allowed(File(home, "../2.mp4"), home))
        assertFalse(CoverPlayer.allowed(File(home, "covers/none.mp4"), home))
        assertFalse(CoverPlayer.allowed(File(home, "covers/1.txt").apply { writeText("x") }, home))
    }
}
