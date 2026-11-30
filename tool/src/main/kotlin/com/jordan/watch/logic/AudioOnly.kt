package com.jordan.watch.logic

/**
 * "Audio only" rules: when the player opens in it, where the other player picks up after a
 * switch, when the sound has finished, and the page's small texts.
 */
object AudioOnly {

    /** Setting values ([WatchSettings.audioOnlyStart]). */
    const val NEVER = "NEVER"
    const val YOUTUBE = "YOUTUBE"
    const val ALWAYS = "ALWAYS"
    val starts = listOf(NEVER, YOUTUBE, ALWAYS)

    /** Stopped within this much of the end counts as finished. */
    const val END_SLACK_MS = 1_000L

    /** How long the sound player may take to open the file before Watch stays on the picture. */
    const val OPEN_TIMEOUT_MS = 10_000L

    /** Whether the player opens in Audio only. Always false while the feature switch is off. */
    fun startsInAudio(setting: String, isYouTube: Boolean, featureOn: Boolean): Boolean =
        featureOn && when (setting) {
            ALWAYS -> true
            YOUTUBE -> isYouTube
            else -> false
        }

    /** Where the other player starts after a switch: the same second, kept inside the file. */
    fun handoffPosition(positionMs: Long, durationMs: Long): Long =
        if (durationMs > 0) positionMs.coerceIn(0L, durationMs) else positionMs.coerceAtLeast(0L)

    /** The sound has stopped at the end of the file. */
    fun isAtEnd(positionMs: Long, durationMs: Long, isPlaying: Boolean): Boolean =
        !isPlaying && durationMs > 0 && positionMs >= durationMs - END_SLACK_MS

    /** "1:10:05 of 2:19:00" (just the elapsed time while the length is unknown). */
    fun timeLine(positionMs: Long, durationMs: Long): String =
        if (durationMs <= 0) PlayerMath.timeLabel(positionMs)
        else "${PlayerMath.timeLabel(positionMs)} of ${PlayerMath.timeLabel(durationMs)}"

    /** The sleep button steps Off → 15 → 30 → 45 → 60 min → End of this one → Off. */
    fun nextSleep(choice: Int?): Int? {
        val all = listOf<Int?>(null) + SleepTimer.choices + SleepTimer.END_OF_TITLE
        val at = all.indexOf(choice)
        return all[(at + 1) % all.size]
    }

    /** The setting's words. */
    fun startName(setting: String): String = when (setting) {
        ALWAYS -> "Everything starts in Audio only"
        YOUTUBE -> "YouTube videos start in Audio only"
        else -> "Only when I press Audio only"
    }
}
