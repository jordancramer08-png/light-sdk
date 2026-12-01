package com.jordan.watch.logic

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/** The plain reason under "Can't play this file." and the error log's text (Session 23). */
class PlayErrorsTest {

    private val oom = """
        error: ERROR_CODE_IO_UNSPECIFIED (2000)
        cause: androidx.media3.exoplayer.ExoPlaybackException: Source error
        cause: androidx.media3.exoplayer.upstream.Loader${'$'}UnexpectedLoaderException: Unexpected OutOfMemoryError: Failed to allocate a 75620008 byte allocation
        cause: java.lang.OutOfMemoryError: Failed to allocate a 75620008 byte allocation with 25165824 free bytes
    """.trimIndent()

    @Test
    fun `the 16-hour video is out of memory`() {
        assertEquals(PlayErrors.OUT_OF_MEMORY, PlayErrors.reason("ERROR_CODE_IO_UNSPECIFIED", oom, fileExists = true))
        assertTrue(PlayErrors.hint(PlayErrors.OUT_OF_MEMORY).contains("in parts"))
    }

    @Test
    fun `file missing`() {
        assertEquals(PlayErrors.FILE_MISSING, PlayErrors.reason(null, "", fileExists = false))
        assertEquals(PlayErrors.FILE_MISSING, PlayErrors.reason("ERROR_CODE_IO_FILE_NOT_FOUND", "", fileExists = true))
    }

    @Test
    fun `cut off`() {
        assertEquals(PlayErrors.CUT_OFF, PlayErrors.reason("ERROR_CODE_IO_UNSPECIFIED", "", true, fileBytes = 500, sentBytes = 900))
        assertEquals(PlayErrors.CUT_OFF, PlayErrors.reason("ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE", "", true))
        assertEquals(PlayErrors.CUT_OFF, PlayErrors.reason("ERROR_CODE_IO_UNSPECIFIED", "cause: java.io.EOFException", true))
    }

    @Test
    fun `bad index`() {
        assertEquals(PlayErrors.BAD_INDEX, PlayErrors.reason("ERROR_CODE_PARSING_CONTAINER_MALFORMED", "", true))
        assertEquals(PlayErrors.BAD_INDEX, PlayErrors.reason("ERROR_CODE_IO_UNSPECIFIED", "cause: androidx.media3.common.ParserException: Atom size too big", true))
    }

    @Test
    fun `other reasons`() {
        assertEquals(PlayErrors.NO_PERMISSION, PlayErrors.reason("ERROR_CODE_IO_NO_PERMISSION", "", true))
        assertEquals(PlayErrors.UNKNOWN_TYPE, PlayErrors.reason("ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED", "", true))
        assertEquals(PlayErrors.CANT_DECODE_PICTURE, PlayErrors.reason("ERROR_CODE_DECODER_INIT_FAILED", "MediaCodecVideoRenderer error", true))
        assertEquals(PlayErrors.CANT_DECODE_SOUND, PlayErrors.reason("ERROR_CODE_DECODING_FAILED", "MediaCodecAudioRenderer error", true))
        assertEquals(PlayErrors.SOUND_OUTPUT, PlayErrors.reason("ERROR_CODE_AUDIO_TRACK_INIT_FAILED", "", true))
        assertEquals("Unknown error (remote error)", PlayErrors.reason("ERROR_CODE_REMOTE_ERROR", "", true))
        assertEquals("Unknown error", PlayErrors.reason(null, "", true))
    }

    @Test
    fun `a full file is not cut off`() {
        assertEquals(PlayErrors.BAD_INDEX, PlayErrors.reason("ERROR_CODE_PARSING_CONTAINER_MALFORMED", "", true, fileBytes = 900, sentBytes = 900))
    }

    @Test
    fun `log entry starts with the line the PC script looks for`() {
        val entry = PlayErrors.logEntry("2026-12-01 10:15:00", "yt/4OEsXpxqCPc", PlayErrors.OUT_OF_MEMORY, listOf("title: Deep Dive", oom))
        val lines = entry.lines()
        assertEquals("2026-12-01 10:15:00  yt/4OEsXpxqCPc  Out of memory", lines[0])
        assertEquals("  title: Deep Dive", lines[1])
        assertEquals("  error: ERROR_CODE_IO_UNSPECIFIED (2000)", lines[2])
        assertTrue(lines.any { it.startsWith("  cause: java.lang.OutOfMemoryError") })
        assertTrue(entry.endsWith("\n\n"))
        // the PC script's pattern (Watch-Why-Wont-It-Play.ps1, Split-PlayerLog)
        assertTrue(Regex("""^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}  (\S.*?)  (.+)$""").matches(lines[0]))
    }

    @Test
    fun `a movie id with spaces is fine`() {
        val first = PlayErrors.logEntry("2026-12-01 10:15:00", "Harry Potter/01 Stone (2001)", PlayErrors.BAD_INDEX, emptyList()).lines()[0]
        val m = Regex("""^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}  (\S.*?)  (.+)$""").matchEntire(first)
        assertEquals("Harry Potter/01 Stone (2001)", m?.groupValues?.get(1))
        assertEquals("Bad index", m?.groupValues?.get(2))
    }

    @Test
    fun `the log keeps the newest entries when it gets long`() {
        var log: String? = null
        repeat(50) { i -> log = PlayErrors.appendTrimmed(log, PlayErrors.logEntry("2026-12-01 10:00:${"%02d".format(i)}", "id$i", "Bad index", listOf("x".repeat(80))), maxChars = 2_000) }
        val text = log.orEmpty()
        assertTrue(text.length <= 2_000)
        assertTrue(text.contains("  id49  "))
        assertTrue(!text.contains("  id0  "))
        assertTrue(Regex("""^\d{4}-""").containsMatchIn(text.lines().first()))   // starts on a whole entry
    }

    @Test
    fun `sizes for the log`() {
        assertEquals("7.2 GB", PlayErrors.sizeText(7_223_989_982))
        assertEquals("75.6 MB", PlayErrors.sizeText(75_620_000))
    }
}
