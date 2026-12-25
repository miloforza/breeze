package app.melo.music.audio

/**
 * Which track waits behind the current one in a player's own playlist, so the change is gapless.
 * Pure bookkeeping: [BreezeAudioEngine] moves the media items, this says when.
 */
class NextUp {
    private var generation: Int? = null

    val waiting get() = generation != null

    /** A next track only fits behind one that is loaded, and never together with a crossfade. */
    fun queue(generation: Int, loaded: Boolean, fading: Boolean): Boolean {
        this.generation = if (loaded && !fading) generation else null
        return waiting
    }

    /** ExoPlayer went on by itself: the generation now playing, or null if that was not ours. */
    fun started(automatic: Boolean): Int? = generation.takeIf { automatic }.also { generation = null }

    /** Forgets the waiting track; true if there was one to take out. */
    fun drop(): Boolean = waiting.also { generation = null }
}
