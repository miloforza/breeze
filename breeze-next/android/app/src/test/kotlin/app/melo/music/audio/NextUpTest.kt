package app.melo.music.audio

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NextUpTest {
    @Test fun `a queued track starts with its own generation, once`() {
        val next = NextUp()
        assertTrue(next.queue(7, loaded = true, fading = false))
        assertTrue(next.waiting)
        assertEquals(7, next.started(automatic = true))
        assertNull(next.started(automatic = true))
        assertFalse(next.waiting)
    }

    @Test fun `opening another track is not a gapless start`() {
        val next = NextUp()
        next.queue(7, loaded = true, fading = false)
        assertNull(next.started(automatic = false))
        assertFalse("The playlist was replaced, so nothing waits any more", next.waiting)
    }

    @Test fun `nothing queues without a loaded track or during a crossfade`() {
        val next = NextUp()
        assertFalse(next.queue(7, loaded = false, fading = false))
        assertFalse(next.queue(7, loaded = true, fading = true))
        assertNull(next.started(automatic = true))
    }

    @Test fun `a newer choice replaces the waiting one, and dropping reports it once`() {
        val next = NextUp()
        next.queue(7, loaded = true, fading = false)
        next.queue(8, loaded = true, fading = false)
        assertTrue(next.drop())
        assertFalse(next.drop())
        next.queue(9, loaded = true, fading = false)
        assertEquals(9, next.started(automatic = true))
    }
}
