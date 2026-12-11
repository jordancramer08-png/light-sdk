package com.thelightphone.reader.data

import com.thelightphone.reader.comics.ComicItemKind
import com.thelightphone.reader.comics.PANEL_DETECTOR_VERSION
import com.thelightphone.reader.comics.PageLevels
import com.thelightphone.reader.comics.PixelRect
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ComicStoreTest {

    private val root: File = Files.createTempDirectory("comicstore").toFile()
    private val comicsDir = File(root, "shared/comics").apply { mkdirs() }
    private val cacheDir = File(root, "comic-library")

    /** Stands in for CoverImages (Android's image classes don't run on the PC): writes the bytes as the cover. */
    private val savedCovers = mutableListOf<ByteArray>()

    private fun fakeSaveCover(bytes: ByteArray, folder: File): Boolean {
        savedCovers.add(bytes)
        File(folder, CoverSize.COMIC_ROW.fileName).writeBytes(bytes)
        return true
    }

    /** Stands in for the detector: page bytes [n] give n panels on a 100 × 200 page; 0 can't be read. */
    private val pagesLookedAt = mutableListOf<Int>()

    private fun fakeFindPanels(bytes: ByteArray): PagePanels? {
        val n = bytes.first().toInt()
        pagesLookedAt.add(n)
        if (n == 0) return null
        val levels = LevelsBox(black = listOf(10, 12, 14), white = listOf(240, 230, 180))
        return PagePanels(100, 200, (0 until n).map { PanelBox(0, it * 10, 100, it * 10 + 10) }, PanelBox(5, 6, 95, 194), levels)
    }

    private val store = ComicStore(comicsDir, cacheDir, ::fakeSaveCover, ::fakeFindPanels)

    @AfterTest
    fun cleanUp() {
        root.deleteRecursively()
    }

    /** Puts a CBZ with [pages] (name -> bytes) at [path] in the comics folder. */
    private fun addComic(path: String, vararg pages: Pair<String, ByteArray>) {
        val bytes = ByteArrayOutputStream()
        ZipOutputStream(bytes).use { zip ->
            for ((name, data) in pages) {
                zip.putNextEntry(ZipEntry(name))
                zip.write(data)
                zip.closeEntry()
            }
        }
        File(comicsDir, path).apply { parentFile.mkdirs() }.writeBytes(bytes.toByteArray())
    }

    @Test
    fun listsAFolderInReadingOrder() {
        addComic("DC Comics/01. Book I/00002. Detective Comics #27 (1939).cbz", "1.jpg" to byteArrayOf(1))
        addComic("DC Comics/01. Book I/00001. Action Comics #1 (1938).cbz", "1.jpg" to byteArrayOf(1))
        File(comicsDir, "DC Comics/01. Book I/00001a. Notes.txt").writeText("A note")
        File(comicsDir, "DC Comics/01. Book I/10. Later").mkdirs()
        File(comicsDir, "DC Comics/01. Book I/2. Sooner").mkdirs()

        val items = store.list("DC Comics/01. Book I")
        assertEquals(
            listOf("2. Sooner", "10. Later", "00001. Action Comics #1 (1938).cbz", "00001a. Notes.txt", "00002. Detective Comics #27 (1939).cbz"),
            items.map { it.name },
        )
        assertEquals(
            listOf(ComicItemKind.FOLDER, ComicItemKind.FOLDER, ComicItemKind.COMIC, ComicItemKind.NOTE, ComicItemKind.COMIC),
            items.map { it.kind },
        )
        assertEquals("DC Comics/01. Book I/2. Sooner", items.first().path)
        assertEquals(listOf("DC Comics"), store.list("").map { it.path })
        assertEquals(1 to 0, store.folderCounts("DC Comics"))
        assertEquals(2 to 2, store.folderCounts("DC Comics/01. Book I"))
    }

    @Test
    fun readsPagesAndCoverOnceThenUsesTheCache() {
        val path = "Marvel/001. Fantastic Four #1.cbz"
        addComic(path, "p10.jpg" to byteArrayOf(10), "p2.jpg" to byteArrayOf(2), "ComicInfo.xml" to byteArrayOf(0))
        assertNull(store.cached(path))

        val meta = assertNotNull(store.prepared(path))
        assertEquals(listOf("p2.jpg", "p10.jpg"), meta.pages)
        assertFalse(meta.problem)
        assertContentEquals(byteArrayOf(2), store.coverFile(meta).readBytes())

        assertEquals(meta, store.cached(path))
        assertEquals(meta, store.prepared(path))
        assertEquals(1, savedCovers.size) // not read again
    }

    @Test
    fun theRowCoverIsTheLargerJpegAndTheFirstPageCanBeReadForDetails() {
        val path = "a.cbz"
        addComic(path, "2.jpg" to byteArrayOf(7), "1.jpg" to byteArrayOf(5))
        val meta = assertNotNull(store.prepared(path))
        assertEquals("cover-row.jpg", store.coverFile(meta).name)
        assertContentEquals(byteArrayOf(5), store.firstPageBytes(meta))
        assertNull(store.firstPageBytes(meta.copy(pages = emptyList())))
    }

    @Test
    fun aNewCacheVersionReadsTheComicAgainButKeepsItsPanels() {
        val path = "a.cbz"
        addComic(path, "1.jpg" to byteArrayOf(2))
        val meta = assertNotNull(store.prepared(path))
        assertEquals(2, store.panels(meta, "1.jpg")?.panels?.size)
        // As if cached by the last version: same file, older cache version, the old small cover.
        val folder = store.coverFile(meta).parentFile
        val metaFile = File(folder, "meta.json")
        metaFile.writeText(metaFile.readText().replace("\"version\":${ComicStore.COMIC_CACHE_VERSION}", "\"version\":1"))
        File(folder, "cover-small.png").writeBytes(byteArrayOf(1))
        assertNull(store.cached(path))

        val again = assertNotNull(store.prepared(path))
        assertEquals(2, savedCovers.size) // the cover was made again
        assertFalse(File(folder, "cover-small.png").exists())
        assertTrue(File(folder, "panels.json").isFile)
        assertEquals(2, store.panels(again, "1.jpg")?.panels?.size)
        assertEquals(listOf(2), pagesLookedAt) // not looked at again
    }

    /** Saves a stand-in thumbnail (the byte [b]) for [page], as the grid does. */
    private fun saveThumbnail(meta: ComicMeta, page: Int, b: Byte = 7): Boolean =
        store.saveThumbnail(meta, page) { file -> file.writeBytes(byteArrayOf(b)); true }

    @Test
    fun keepsEachPagesThumbnailInTheComicsCacheFolder() {
        addComic("a.cbz", "1.jpg" to byteArrayOf(1), "2.jpg" to byteArrayOf(2))
        val meta = assertNotNull(store.prepared("a.cbz"))
        val file = store.thumbnailFile(meta, 1)
        assertEquals("0002.jpg", file.name)
        assertEquals(store.coverFile(meta).parentFile, file.parentFile.parentFile)
        assertFalse(file.exists()) // nothing is made until the grid shows it

        assertTrue(saveThumbnail(meta, 1))
        assertContentEquals(byteArrayOf(7), file.readBytes())
        assertFalse(File(file.parentFile, "0002.jpg.tmp").exists())
        // A failed write leaves nothing behind.
        assertFalse(store.saveThumbnail(meta, 0) { false })
        assertFalse(store.thumbnailFile(meta, 0).exists())
        assertEquals(listOf("0002.jpg"), file.parentFile.list().orEmpty().toList())
    }

    @Test
    fun aNewCacheVersionKeepsTheThumbnails() {
        val path = "a.cbz"
        addComic(path, "1.jpg" to byteArrayOf(1))
        val meta = assertNotNull(store.prepared(path))
        saveThumbnail(meta, 0)
        val metaFile = File(store.coverFile(meta).parentFile, "meta.json")
        metaFile.writeText(metaFile.readText().replace("\"version\":${ComicStore.COMIC_CACHE_VERSION}", "\"version\":1"))

        val again = assertNotNull(store.prepared(path))
        assertTrue(store.thumbnailFile(again, 0).isFile)
    }

    @Test
    fun aChangedFileLosesItsThumbnails() {
        val path = "a.cbz"
        addComic(path, "1.jpg" to byteArrayOf(1))
        val meta = assertNotNull(store.prepared(path))
        saveThumbnail(meta, 0)
        addComic(path, "1.jpg" to byteArrayOf(3), "2.jpg" to byteArrayOf(3))
        File(comicsDir, path).setLastModified(File(comicsDir, path).lastModified() + 5_000)

        // A thumbnail made from the old file isn't saved for the new one.
        assertFalse(saveThumbnail(meta, 1))
        val again = assertNotNull(store.prepared(path))
        assertFalse(store.thumbnailFile(again, 0).exists())
        assertFalse(store.thumbnailFile(again, 1).exists())
    }

    @Test
    fun removingAComicRemovesItsThumbnails() {
        addComic("x/a.cbz", "1.jpg" to byteArrayOf(1))
        val meta = assertNotNull(store.prepared("x/a.cbz"))
        saveThumbnail(meta, 0, b = 9)
        val withThumbnail = store.removal("x/a.cbz").bytes
        assertTrue(store.thumbnailFile(meta, 0).isFile)

        assertTrue(store.remove("x/a.cbz"))
        assertFalse(store.thumbnailFile(meta, 0).exists())
        assertFalse(File(cacheDir, ComicStore.cacheId("x/a.cbz")).exists())
        assertTrue(withThumbnail > 0)
        // Nothing is saved for a comic that's gone.
        assertFalse(saveThumbnail(meta, 0))
    }

    @Test
    fun thumbnailsOfAnotherVersionAreDropped() {
        addComic("a.cbz", "1.jpg" to byteArrayOf(1))
        val meta = assertNotNull(store.prepared("a.cbz"))
        saveThumbnail(meta, 0)
        val folder = store.coverFile(meta).parentFile
        File(folder, "thumbnails-0").mkdirs()
        File(folder, "thumbnails-0/0001.jpg").writeBytes(byteArrayOf(1))

        store.dropOldThumbnails(meta)
        assertFalse(File(folder, "thumbnails-0").exists())
        assertTrue(store.thumbnailFile(meta, 0).isFile)
        assertTrue(File(folder, "meta.json").isFile)
    }

    @Test
    fun aChangedFileLosesItsPanels() {
        val path = "a.cbz"
        addComic(path, "1.jpg" to byteArrayOf(2))
        val meta = assertNotNull(store.prepared(path))
        store.panels(meta, "1.jpg")
        addComic(path, "1.jpg" to byteArrayOf(3), "2.jpg" to byteArrayOf(3))
        store.prepared(path)
        assertFalse(File(store.coverFile(meta).parentFile, "panels.json").exists())
    }

    @Test
    fun aChangedFileIsReadAgain() {
        val path = "a.cbz"
        addComic(path, "1.jpg" to byteArrayOf(1))
        store.prepared(path)
        addComic(path, "1.jpg" to byteArrayOf(1), "2.jpg" to byteArrayOf(2))
        File(comicsDir, path).setLastModified(File(comicsDir, path).lastModified() + 5_000)

        assertNull(store.cached(path))
        assertEquals(2, store.prepared(path)?.pageCount)
    }

    @Test
    fun aBrokenFileIsCachedAsAProblem() {
        File(comicsDir, "broken.cbz").writeText("not a zip")
        val meta = assertNotNull(store.prepared("broken.cbz"))
        assertTrue(meta.problem)
        assertFalse(store.coverFile(meta).exists())
        assertNull(store.prepared("gone.cbz"))
    }

    @Test
    fun removesTheCacheOfComicsTakenOffThePhone() {
        addComic("keep.cbz", "1.jpg" to byteArrayOf(1))
        addComic("remove.cbz", "1.jpg" to byteArrayOf(1))
        store.prepared("keep.cbz")
        store.prepared("remove.cbz")
        File(comicsDir, "remove.cbz").delete()
        File(cacheDir, "half-written").mkdirs()

        store.removeOrphans()
        assertEquals(setOf(ComicStore.cacheId("keep.cbz")), cacheDir.list().orEmpty().toSet())
    }

    @Test
    fun readsNotes() {
        File(comicsDir, "n.txt").writeText("﻿Line one\r\nLine two")
        assertEquals("Line one\nLine two", store.noteText("n.txt"))
    }

    @Test
    fun looksForEachPagesPanelsOnceThenUsesTheCache() {
        addComic("a.cbz", "1.jpg" to byteArrayOf(2), "2.jpg" to byteArrayOf(3))
        val meta = assertNotNull(store.prepared("a.cbz"))
        assertNull(store.cachedPanels(meta, "1.jpg"))

        assertEquals(2, store.panels(meta, "1.jpg")?.panels?.size)
        assertEquals(3, store.panels(meta, "2.jpg")?.panels?.size)
        assertEquals(2, store.panels(meta, "1.jpg")?.panels?.size)
        assertEquals(listOf(2, 3), pagesLookedAt) // each page looked at once

        // Another screen's store reads the same panels.json.
        val again = ComicStore(comicsDir, cacheDir, ::fakeSaveCover, ::fakeFindPanels)
        assertEquals(PanelBox(0, 10, 100, 20), again.cachedPanels(meta, "1.jpg")?.panels?.get(1))
        assertEquals(listOf(2, 3), pagesLookedAt)
    }

    @Test
    fun panelsFromThePcAreUsedAndThePhoneNeverLooks() {
        addComic("x/a.cbz", "1.jpg" to byteArrayOf(2), "2.jpg" to byteArrayOf(3), "3.jpg" to byteArrayOf(4))
        val size = File(comicsDir, "x/a.cbz").length()
        File(comicsDir, "x/a.panels.json").writeText(
            """{"version":1,"tool":1,"fileSize":$size,"cropped":true,"cleaned":true,"pages":{
            "1.jpg":{"pageWidth":100,"pageHeight":200,"panels":[{"left":0,"top":0,"right":50,"bottom":90},{"left":50,"top":0,"right":100,"bottom":90}],"crop":null,"levels":null},
            "2.jpg":{"pageWidth":100,"pageHeight":200,"panels":[],"crop":null,"levels":null}}}""",
        )
        val meta = assertNotNull(store.prepared("x/a.cbz"))
        assertEquals(true, store.pcPanels(meta)?.cleaned)
        assertEquals(2, store.panels(meta, "1.jpg")?.panels?.size)
        assertEquals(0, store.panels(meta, "2.jpg")?.panels?.size)
        assertNull(store.panels(meta, "3.jpg")) // left out on the PC: shown whole
        assertEquals(emptyList(), pagesLookedAt)

        // Removing the comic takes its panels file too.
        assertTrue(store.removal("x/a.cbz").bytes > size)
        store.remove("x/a.cbz")
        assertFalse(File(comicsDir, "x/a.panels.json").exists())
    }

    @Test
    fun aPanelsFileForAnotherVersionOfTheComicIsIgnored() {
        addComic("a.cbz", "1.jpg" to byteArrayOf(2))
        File(comicsDir, "a.panels.json").writeText("""{"version":1,"fileSize":1,"pages":{}}""")
        val meta = assertNotNull(store.prepared("a.cbz"))
        assertNull(store.pcPanels(meta))
        assertEquals(2, store.panels(meta, "1.jpg")?.panels?.size)
        assertEquals(listOf(2), pagesLookedAt) // looked at on the phone, as before
    }

    @Test
    fun aPagesCropAndLevelsAreCachedWithItsPanels() {
        addComic("a.cbz", "1.jpg" to byteArrayOf(2))
        val meta = assertNotNull(store.prepared("a.cbz"))
        store.panels(meta, "1.jpg")
        val cached = ComicStore(comicsDir, cacheDir, ::fakeSaveCover, ::fakeFindPanels).cachedPanels(meta, "1.jpg")
        assertEquals(PixelRect(5, 6, 95, 194), cached?.crop?.rect)
        assertEquals(PageLevels(10, 12, 14, 240, 230, 180), cached?.levels?.levels)
    }

    @Test
    fun anUnreadablePageIsNotCached() {
        addComic("a.cbz", "1.jpg" to byteArrayOf(0))
        val meta = assertNotNull(store.prepared("a.cbz"))
        assertNull(store.panels(meta, "1.jpg"))
        assertNull(store.panels(meta, "missing.jpg"))
        assertNull(store.cachedPanels(meta, "1.jpg"))
    }

    @Test
    fun panelsFromAnOlderDetectorAreLookedForAgain() {
        addComic("a.cbz", "1.jpg" to byteArrayOf(2))
        val meta = assertNotNull(store.prepared("a.cbz"))
        File(cacheDir, "${ComicStore.cacheId("a.cbz")}/panels.json")
            .writeText("""{"version":0,"pages":{"1.jpg":{"pageWidth":1,"pageHeight":1,"panels":[]}}}""")
        assertNull(store.cachedPanels(meta, "1.jpg"))
        assertEquals(2, store.panels(meta, "1.jpg")?.panels?.size)
    }

    @Test
    fun aNewDetectorVersionLooksAgainButKeepsThePageGridsThumbnails() {
        addComic("a.cbz", "1.jpg" to byteArrayOf(2))
        val meta = assertNotNull(store.prepared("a.cbz"))
        assertTrue(saveThumbnail(meta, 0))
        val panelsFile = File(cacheDir, "${ComicStore.cacheId("a.cbz")}/panels.json")
        panelsFile.writeText("""{"version":${PANEL_DETECTOR_VERSION - 1},"pages":{"1.jpg":{"pageWidth":1,"pageHeight":1,"panels":[]}}}""")
        val again = ComicStore(comicsDir, cacheDir, ::fakeSaveCover, ::fakeFindPanels)
        assertEquals(2, again.panels(meta, "1.jpg")?.panels?.size)
        assertTrue(again.thumbnailFile(meta, 0).isFile, "the thumbnails stay")
        assertNotNull(again.cachedPanels(meta, "1.jpg"), "saved again for this version")
    }

    @Test
    fun balloonsAndSectionsAreCachedWithThePage() {
        val found = PagePanels(
            100, 200,
            listOf(PanelBox.of(PixelRect(0, 0, 100, 90), listOf(1, 2, 3), listOf(PixelRect(10, 10, 40, 30), PixelRect(60, 10, 90, 30)))),
            sections = true,
        )
        val store = ComicStore(comicsDir, cacheDir, ::fakeSaveCover, { found })
        addComic("a.cbz", "1.jpg" to byteArrayOf(2))
        val meta = assertNotNull(store.prepared("a.cbz"))
        store.panels(meta, "1.jpg")
        val cached = assertNotNull(ComicStore(comicsDir, cacheDir, ::fakeSaveCover, ::fakeFindPanels).cachedPanels(meta, "1.jpg"))
        assertTrue(cached.sections)
        assertEquals(listOf(PixelRect(10, 10, 40, 30), PixelRect(60, 10, 90, 30)), cached.panels.single().balloons.map { it.rect })
    }

    @Test
    fun aPanelsFileFromAnOlderPcToolStillReadsWithoutBalloons() {
        addComic("a.cbz", "1.jpg" to byteArrayOf(2))
        val size = File(comicsDir, "a.cbz").length()
        File(comicsDir, "a.panels.json").writeText(
            """{"version":1,"tool":3,"fileSize":$size,"pages":{
            "1.jpg":{"pageWidth":100,"pageHeight":200,"panels":[{"left":0,"top":0,"right":50,"bottom":90,"ink":[1,2,3]}],"crop":null,"levels":null,"doubtful":true}}}""",
        )
        val meta = assertNotNull(store.prepared("a.cbz"))
        val page = assertNotNull(store.panels(meta, "1.jpg"))
        assertTrue(page.doubtful)
        assertFalse(page.sections)
        assertEquals(emptyList(), page.panels.single().balloons)
    }

    @Test
    fun aChangedComicDropsItsPanels() {
        val path = "a.cbz"
        addComic(path, "1.jpg" to byteArrayOf(2))
        val old = assertNotNull(store.prepared(path))
        store.panels(old, "1.jpg")
        addComic(path, "1.jpg" to byteArrayOf(4))
        File(comicsDir, path).setLastModified(File(comicsDir, path).lastModified() + 5_000)

        val new = assertNotNull(store.prepared(path))
        assertNull(store.cachedPanels(new, "1.jpg"))
        assertEquals(4, store.panels(new, "1.jpg")?.panels?.size)
        // Asking with the old details neither reads nor writes the new comic's panels.
        assertNull(store.cachedPanels(old, "1.jpg"))
        store.panels(old, "1.jpg")
        assertEquals(4, store.cachedPanels(new, "1.jpg")?.panels?.size)
    }

    // --- details and removing ------------------------------------------------------------

    @Test
    fun detailsComeFromTheDetailsFileThenComicInfoThenTheName() {
        val path = "DC/00001. Action Comics #1 (1938) (First appearance of Superman).cbz"
        val info = "<ComicInfo><Series>Action Comics</Series><Writer>Jerry Siegel</Writer><Publisher>DC</Publisher></ComicInfo>"
        addComic(path, "1.jpg" to byteArrayOf(1), "ComicInfo.xml" to info.toByteArray())
        File(comicsDir, "DC/00001. Action Comics #1 (1938) (First appearance of Superman).details.json")
            .writeText("""{"publisher":"DC Comics"}""")
        val meta = assertNotNull(store.prepared(path))

        val details = store.details(meta)
        assertEquals("DC Comics", details.publisher) // the details file
        assertEquals("Jerry Siegel", details.writer) // ComicInfo.xml
        assertEquals("1", details.issue) // the name
        assertEquals(listOf("First appearance of Superman"), details.notes)
        assertEquals(1, details.pageCount)
    }

    @Test
    fun removingAComicDeletesItsFileDetailsFileAndCacheAndItsEmptyFolder() {
        val path = "DC/Book I/a.cbz"
        addComic(path, "1.jpg" to byteArrayOf(1))
        File(comicsDir, "DC/Book I/a.details.json").writeText("{}")
        File(comicsDir, "DC/other.cbz").writeBytes(byteArrayOf(9))
        val meta = assertNotNull(store.prepared(path))
        val cache = store.coverFile(meta).parentFile
        assertTrue(cache.isDirectory)

        val summary = store.removal(path)
        assertEquals(1, summary.comics)
        assertEquals(0, summary.notes)
        assertTrue(summary.bytes > File(comicsDir, path).length()) // the cache and details file count too

        assertTrue(store.remove(path))
        assertFalse(File(comicsDir, path).exists())
        assertFalse(File(comicsDir, "DC/Book I/a.details.json").exists())
        assertFalse(cache.exists())
        assertFalse(File(comicsDir, "DC/Book I").exists()) // left empty, so gone
        assertTrue(File(comicsDir, "DC/other.cbz").exists()) // "DC" still holds a comic
        assertNull(store.prepared(path))
    }

    @Test
    fun removingAFolderTakesEveryComicAndNoteUnderIt() {
        addComic("DC/Book I/a.cbz", "1.jpg" to byteArrayOf(1))
        addComic("DC/Book I/Part 2/b.cbz", "1.jpg" to byteArrayOf(1))
        File(comicsDir, "DC/Book I/a note.txt").writeText("note")
        File(comicsDir, "DC/Book I/Part 2/cover.jpg").writeBytes(byteArrayOf(1)) // not a comic: stays
        addComic("DC/Book II/c.cbz", "1.jpg" to byteArrayOf(1))
        store.prepared("DC/Book I/a.cbz")

        assertEquals(2, store.removal("DC/Book I").comics)
        assertEquals(1, store.removal("DC/Book I").notes)

        assertTrue(store.remove("DC/Book I"))
        assertEquals(listOf("Part 2"), File(comicsDir, "DC/Book I").list()?.toList())
        assertEquals(listOf("cover.jpg"), File(comicsDir, "DC/Book I/Part 2").list()?.toList())
        assertTrue(File(comicsDir, "DC/Book II/c.cbz").exists())
        store.removeOrphans()
        assertEquals(0, cacheDir.listFiles().orEmpty().size)
    }

    @Test
    fun removingAnEmptiedFolderRemovesTheFolderButNeverTheComicsFolder() {
        addComic("Only/a.cbz", "1.jpg" to byteArrayOf(1))

        assertTrue(store.remove("Only"))
        assertFalse(File(comicsDir, "Only").exists())
        assertTrue(comicsDir.isDirectory)
        assertFalse(store.remove("")) // the whole comics folder is never removed
        assertTrue(comicsDir.isDirectory)
    }
}
