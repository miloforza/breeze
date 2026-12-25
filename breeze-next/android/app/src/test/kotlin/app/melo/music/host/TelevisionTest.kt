package app.melo.music.host

import android.content.res.Configuration
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TelevisionTest {
    @Test fun `only the television mode is a TV, day or night`() {
        assertTrue(Television.isTelevision(Configuration.UI_MODE_TYPE_TELEVISION))
        assertTrue(Television.isTelevision(Configuration.UI_MODE_TYPE_TELEVISION or Configuration.UI_MODE_NIGHT_YES))
        for (other in listOf(Configuration.UI_MODE_TYPE_NORMAL, Configuration.UI_MODE_TYPE_CAR, Configuration.UI_MODE_TYPE_WATCH, Configuration.UI_MODE_TYPE_DESK))
            assertFalse(Television.isTelevision(other or Configuration.UI_MODE_NIGHT_YES))
    }

    @Test fun `the TV stays on only while music plays`() {
        val playing = Snapshot(id = "a", title = "Song", intent = true, playing = true)
        assertTrue(Television.keepsAwake(true, playing))
        assertTrue("Loading the next song", Television.keepsAwake(true, playing.copy(playing = false, loading = true)))
        assertFalse("Paused", Television.keepsAwake(true, playing.copy(playing = false, intent = false)))
        assertFalse("Stopped", Television.keepsAwake(true, Snapshot()))
        assertFalse("A phone keeps its own screen timeout", Television.keepsAwake(false, playing))
    }
}
