package com.jordan.watch

/**
 * Switches for anything Phone Day hasn't confirmed yet. Each one is OFF until it's tested
 * on the phone, and the app works (with a simpler fallback) while it's off.
 */
object FeatureFlags {
    /** Landscape by drawing the video turned 90 degrees inside the portrait app. Off = portrait only. */
    const val ROTATED_PLAYER = true

    /**
     * Debug builds only: show a made-up library of 300 movies and 25 shows (held in memory,
     * nothing written to the phone) instead of /sdcard/Watch. Release builds ignore it.
     */
    const val FAKE_LIBRARY = false

    /**
     * "Audio only" in the player: the sound keeps playing with the screen off, through the SDK's
     * background audio player (picture not decoded). Off = the button and its setting are
     * hidden and the normal player is used.
     * Confirmed on the phone on 2026-11-30: the sound continues from the same second, keeps
     * playing with the screen off for about 30 s, and Show picture returns to the same second.
     * Headphone-unplug pause and the other checks are still to be seen in normal use.
     */
    const val AUDIO_ONLY = true
}
