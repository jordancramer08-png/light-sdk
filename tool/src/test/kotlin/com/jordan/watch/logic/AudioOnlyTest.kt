package com.jordan.watch.logic

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AudioOnlyTest {

    @Test
    fun startsInAudioFollowsSettingOnlyWithSwitchOn() {
        assertFalse(AudioOnly.startsInAudio(AudioOnly.ALWAYS, isYouTube = true, featureOn = false))
        assertTrue(AudioOnly.startsInAudio(AudioOnly.ALWAYS, isYouTube = false, featureOn = true))
        assertTrue(AudioOnly.startsInAudio(AudioOnly.YOUTUBE, isYouTube = true, featureOn = true))
        assertFalse(AudioOnly.startsInAudio(AudioOnly.YOUTUBE, isYouTube = false, featureOn = true))
        assertFalse(AudioOnly.startsInAudio(AudioOnly.NEVER, isYouTube = true, featureOn = true))
        assertFalse(AudioOnly.startsInAudio("nonsense", isYouTube = true, featureOn = true))
    }

    @Test
    fun handoffKeepsTheSameSecondInsideTheFile() {
        assertEquals(4_205_000L, AudioOnly.handoffPosition(4_205_000L, 8_340_000L))
        assertEquals(8_340_000L, AudioOnly.handoffPosition(9_000_000L, 8_340_000L))
        assertEquals(0L, AudioOnly.handoffPosition(-50L, 8_340_000L))
        assertEquals(12_000L, AudioOnly.handoffPosition(12_000L, 0L))
    }

    @Test
    fun endOnlyWhenStoppedInTheLastSecond() {
        assertTrue(AudioOnly.isAtEnd(8_339_500L, 8_340_000L, isPlaying = false))
        assertFalse(AudioOnly.isAtEnd(8_339_500L, 8_340_000L, isPlaying = true))
        assertFalse(AudioOnly.isAtEnd(4_000_000L, 8_340_000L, isPlaying = false))
        assertFalse(AudioOnly.isAtEnd(0L, 0L, isPlaying = false))
    }

    @Test
    fun timeLineAndSleepSteps() {
        assertEquals("1:10:05 of 2:19:00", AudioOnly.timeLine(4_205_000L, 8_340_000L))
        assertEquals("0:12", AudioOnly.timeLine(12_000L, 0L))
        assertEquals(15, AudioOnly.nextSleep(null))
        assertEquals(60, AudioOnly.nextSleep(45))
        assertEquals(SleepTimer.END_OF_TITLE, AudioOnly.nextSleep(60))
        assertNull(AudioOnly.nextSleep(SleepTimer.END_OF_TITLE))
        assertNull(AudioOnly.nextSleep(99))
    }

    @Test
    fun oldSettingsReadAsNever() {
        assertEquals(AudioOnly.NEVER, WatchSettings().audioOnlyStart)
        assertEquals("Only when I press Audio only", AudioOnly.startName("nonsense"))
    }
}
