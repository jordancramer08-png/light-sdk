package com.thelightphone.reader

import com.thelightphone.reader.comics.ComicFolderItem
import com.thelightphone.reader.comics.ComicItemKind
import com.thelightphone.reader.comics.ComicReadingMode
import com.thelightphone.reader.comics.folderItems
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ComicOverlayTest {

    private val items = folderItems(
        "DC",
        listOf(
            "01. Extras" to true,
            "00101. Action Comics #1.cbz" to false,
            "00102. Detective Comics #27.cbz" to false,
            "00102a. Event Notes.txt" to false,
            "00103. Superman #1.cbz" to false,
        ),
    )

    private fun names(list: List<ComicFolderItem>) = list.map { it.name }

    @Test
    fun pageTextIsPageSlashCount() {
        assertEquals("1 / 30", pageOfText(0, 30))
        assertEquals("12 / 30", pageOfText(11, 30))
        assertEquals("1 / 1", pageOfText(0, 1))
    }

    @Test
    fun thePagesButtonShowsOnlyWhenThereIsAPageToPick() {
        assertFalse(showsPagesButton(0))
        assertFalse(showsPagesButton(1))
        assertTrue(showsPagesButton(2))
        assertTrue(showsPagesButton(600))
    }

    @Test
    fun modeButtonNamesTheModeInUseAndSwitchesToTheOther() {
        assertEquals("PANELS", modeButtonLabel(ComicReadingMode.PANELS))
        assertEquals("FULL PAGE", modeButtonLabel(ComicReadingMode.FULL_PAGE))
        assertEquals(ComicReadingMode.FULL_PAGE, otherMode(ComicReadingMode.PANELS))
        assertEquals(ComicReadingMode.PANELS, otherMode(ComicReadingMode.FULL_PAGE))
    }

    @Test
    fun itemsBeforeAreNearestFirstAndNeverFolders() {
        assertEquals(
            listOf("00102a. Event Notes.txt", "00102. Detective Comics #27.cbz", "00101. Action Comics #1.cbz"),
            names(itemsBefore(items, "DC/00103. Superman #1.cbz")),
        )
        assertEquals(emptyList<ComicFolderItem>(), itemsBefore(items, "DC/00101. Action Comics #1.cbz"))
        assertEquals(emptyList<ComicFolderItem>(), itemsBefore(items, "DC/gone.cbz"))
    }

    @Test
    fun neighbourIsTheNearestOneThatOpensEachWay() {
        val path = "DC/00102. Detective Comics #27.cbz"
        val anything = { item: ComicFolderItem -> item.name }
        assertEquals("00102a. Event Notes.txt", neighbourInFolder(items, path, forward = true, anything))
        assertEquals("00101. Action Comics #1.cbz", neighbourInFolder(items, path, forward = false, anything))
    }

    @Test
    fun aComicThatCantOpenIsSkipped() {
        val path = "DC/00101. Action Comics #1.cbz"
        // Detective Comics can't be opened, and notes are left out here: Superman is next.
        val onlySuperman = { item: ComicFolderItem ->
            item.name.takeIf { item.kind == ComicItemKind.COMIC && it.contains("Superman") }
        }
        assertEquals("00103. Superman #1.cbz", neighbourInFolder(items, path, forward = true, onlySuperman))
    }

    @Test
    fun nothingBeforeTheFirstOrAfterTheLast() {
        val anything = { item: ComicFolderItem -> item.name }
        assertNull(neighbourInFolder(items, "DC/00101. Action Comics #1.cbz", forward = false, anything))
        assertNull(neighbourInFolder(items, "DC/00103. Superman #1.cbz", forward = true, anything))
        assertNull(neighbourInFolder(items, "DC/gone.cbz", forward = true, anything))
    }
}
