package app.melo.music.audio

/**
 * Decides whether Breeze resumes after another app or a call briefly takes the audio
 * (ported from InterruptionResume.java, v0.6.89).
 *
 * A permanent focus loss never gives focus back, so Breeze waits for the other audio to go quiet.
 * A transient loss resumes when focus returns. Neither resumes after [LIMIT_MS].
 */
class InterruptionResume {
    enum class Action { WAIT, RESUME, GIVE_UP }

    private var pausedAt = -1L
    private var quietSince = -1L
    private var suppressedAt = -1L

    val waitingToResume get() = pausedAt >= 0
    val suppressed get() = suppressedAt >= 0

    fun focusLost(now: Long) { pausedAt = now; quietSince = -1; suppressedAt = -1 }
    fun suppressionStarted(now: Long) { if (suppressedAt < 0) suppressedAt = now }
    fun clear() { pausedAt = -1; quietSince = -1; suppressedAt = -1 }

    /** Focus came back after a transient loss: true when playback should resume. */
    fun focusReturned(now: Long): Boolean {
        val resume = suppressed && !suppressionTooLong(now)
        suppressedAt = -1
        return resume
    }

    fun check(now: Long, otherAudioActive: Boolean, inCall: Boolean): Action {
        if (pausedAt < 0) return Action.WAIT
        if (now - pausedAt > LIMIT_MS) { clear(); return Action.GIVE_UP }
        if (otherAudioActive || inCall) { quietSince = -1; return Action.WAIT }
        if (quietSince < 0) quietSince = now
        if (now - quietSince < QUIET_MS) return Action.WAIT
        clear()
        return Action.RESUME
    }

    fun suppressionTooLong(now: Long) = suppressedAt >= 0 && now - suppressedAt > LIMIT_MS

    companion object {
        const val LIMIT_MS = 4 * 60_000L
        const val QUIET_MS = 3_000L
    }
}
