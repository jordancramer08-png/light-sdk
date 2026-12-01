package com.thelightphone.sdk.video

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class LightVideoPlayerTest {
    @Test
    fun trackIdRoundTrips() {
        assertEquals(2 to 1, parseTrackId("2:1"))
    }

    @Test
    fun badTrackIdIsNull() {
        assertNull(parseTrackId("2"))
        assertNull(parseTrackId("a:1"))
        assertNull(parseTrackId("1:2:3"))
    }

    @Test
    fun errorDetailListsEveryCause() {
        val oom = OutOfMemoryError("Failed to allocate a 75620008 byte allocation")
        val wrapped = java.io.IOException("Unexpected OutOfMemoryError: Failed to allocate", oom)
        val detail = errorDetail(RuntimeException("Source error", wrapped), "ERROR_CODE_IO_UNSPECIFIED (2000)")
        val lines = detail.lines()
        assertEquals("error: ERROR_CODE_IO_UNSPECIFIED (2000)", lines[0])
        assertEquals("cause: java.lang.RuntimeException: Source error", lines[1])
        assertEquals("cause: java.io.IOException: Unexpected OutOfMemoryError: Failed to allocate", lines[2])
        assertEquals("cause: java.lang.OutOfMemoryError: Failed to allocate a 75620008 byte allocation", lines[3])
        assertTrue(lines.drop(4).all { it.startsWith("  at ") })
    }

    @Test
    fun errorDetailWithoutMessage() {
        val detail = errorDetail(java.io.EOFException(), null)
        assertEquals("cause: java.io.EOFException", detail.lines()[0])
    }
}
