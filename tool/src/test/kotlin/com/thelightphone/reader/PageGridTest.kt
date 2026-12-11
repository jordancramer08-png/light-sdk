package com.thelightphone.reader

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PageGridTest {

    @Test
    fun rowsHoldThreePagesInPageOrder() {
        assertEquals(0, gridRowCount(0))
        assertEquals(1, gridRowCount(1))
        assertEquals(1, gridRowCount(3))
        assertEquals(2, gridRowCount(4))
        assertEquals(10, gridRowCount(30))
        assertEquals(200, gridRowCount(600))

        assertEquals(0..2, pagesInGridRow(0, 30))
        assertEquals(27..29, pagesInGridRow(9, 30))
        assertEquals(30..30, pagesInGridRow(10, 31)) // a short last row
        assertTrue(pagesInGridRow(10, 30).isEmpty())
        assertTrue(pagesInGridRow(-1, 30).isEmpty())

        assertEquals(0, gridRowOf(0))
        assertEquals(0, gridRowOf(2))
        assertEquals(1, gridRowOf(3))
        assertEquals(166, gridRowOf(499))
    }

    @Test
    fun opensOnTheRowOfThePageBeingRead() {
        assertEquals(0, gridOpeningRow(0, 30))
        assertEquals(3, gridOpeningRow(11, 30)) // page 12
        assertEquals(9, gridOpeningRow(29, 30))
        assertEquals(9, gridOpeningRow(99, 30)) // past the end: the last row
        assertEquals(0, gridOpeningRow(-1, 30))
        assertEquals(0, gridOpeningRow(0, 0))
    }

    @Test
    fun marksThePageBeingReadInWords() {
        assertTrue(isCurrentGridPage(11, 11))
        assertFalse(isCurrentGridPage(10, 11))
        assertEquals("12 · Now", gridPageLabel(11, 11))
        assertEquals("11", gridPageLabel(10, 11))
        assertEquals("1", gridPageLabel(0, 11))
    }

    @Test
    fun makesTheRowsOnScreenFirstThenAheadThenBehind() {
        // Rows 3–5 on screen of a 30-page comic: rows 6 and 7 ahead, row 2 behind.
        val order = thumbnailOrder(firstVisibleRow = 3, lastVisibleRow = 5, pageCount = 30)
        assertEquals((9..17) + (18..23) + (6..8), order)
    }

    @Test
    fun theOrderStaysInsideTheComic() {
        assertEquals((0..8) + (9..10), thumbnailOrder(0, 2, pageCount = 11)) // nothing above the first row, short last row
        assertEquals((24..29) + (21..23), thumbnailOrder(8, 9, pageCount = 30)) // nothing below the last row
        assertEquals(listOf(0), thumbnailOrder(0, 0, pageCount = 1))
        assertEquals(emptyList(), thumbnailOrder(0, 3, pageCount = 0))
        // A visible row past the end (the list not measured yet) is kept inside.
        assertEquals((27..29) + (24..26), thumbnailOrder(40, 50, pageCount = 30))
    }

    @Test
    fun aHugeComicOnlyWantsAFewRows() {
        val order = thumbnailOrder(firstVisibleRow = 150, lastVisibleRow = 152, pageCount = 600)
        assertEquals(18, order.size) // 3 on screen, 2 ahead, 1 behind
        assertEquals(450, order.first())
        assertTrue(order.all { it in 447..464 })
    }

    @Test
    fun nextThumbnailIsTheFirstNotDone() {
        val order = listOf(9, 10, 11, 12)
        assertEquals(9, nextThumbnail(order, emptySet()))
        assertEquals(11, nextThumbnail(order, setOf(9, 10)))
        assertEquals(12, nextThumbnail(order, setOf(9, 10, 11, 40)))
        assertNull(nextThumbnail(order, setOf(9, 10, 11, 12)))
        assertNull(nextThumbnail(emptyList(), emptySet()))
    }

    @Test
    fun dropsTheOldestUnwantedThumbnailsFromMemory() {
        assertEquals(emptyList(), thumbnailsToDrop(listOf(1, 2, 3), wanted = listOf(1), max = 3))
        // Over by two: 1 and 3 aren't wanted (oldest first), 2 and 4 are.
        assertEquals(listOf(1, 3), thumbnailsToDrop(listOf(1, 2, 3, 4, 5), wanted = listOf(2, 4, 5), max = 3))
        // Everything kept is wanted: the oldest go.
        assertEquals(listOf(1), thumbnailsToDrop(listOf(1, 2, 3), wanted = listOf(1, 2, 3), max = 2))
        val many = (0 until 100).toList()
        assertEquals(100 - MAX_THUMBNAILS_IN_MEMORY, thumbnailsToDrop(many, wanted = listOf(99)).size)
    }

    @Test
    fun thumbnailFileNames() {
        assertEquals("0001.jpg", thumbnailFileName(0))
        assertEquals("0030.jpg", thumbnailFileName(29))
        assertEquals("12345.jpg", thumbnailFileName(12344))
        assertEquals("thumbnails-$THUMBNAIL_VERSION", thumbnailFolderName())
        assertEquals("thumbnails-7", thumbnailFolderName(7))
        assertFalse(isOtherThumbnailFolder(thumbnailFolderName()))
        assertTrue(isOtherThumbnailFolder(thumbnailFolderName(THUMBNAIL_VERSION + 1)))
        assertFalse(isOtherThumbnailFolder("panels.json"))
    }

    @Test
    fun aThumbnailFitsItsGridBox() {
        // A thumbnail is never bigger than it's drawn: about 7.5 × 8 grid units of 40 px.
        assertTrue(THUMBNAIL_WIDTH_PX <= 300)
        assertTrue(THUMBNAIL_HEIGHT_PX <= 8 * 40)
    }
}
