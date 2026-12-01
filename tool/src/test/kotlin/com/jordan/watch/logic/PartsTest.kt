package com.jordan.watch.logic

import java.io.File
import java.nio.file.Files
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** A video in parts plays as one (Session 23): the whole-video time, the part labels, the files. */
class PartsTest {

    /** The 16-hour Kingdom Hearts video as the PC split it: 8 parts of about 2 hours. */
    private val listed = listOf(
        VideoPart("video.part01.mp4", 0.0, 7214.423, 899_654_723),
        VideoPart("video.part02.mp4", 7214.4, 7163.833, 905_836_799),
        VideoPart("video.part03.mp4", 14372.933, 6583.1, 818_508_702),
        VideoPart("video.part04.mp4", 20961.333, 7797.7, 982_974_793),
        VideoPart("video.part05.mp4", 28750.7, 7182.167, 914_329_643),
        VideoPart("video.part06.mp4", 35941.2, 7191.133, 879_826_424),
        VideoPart("video.part07.mp4", 43124.0, 7195.7, 940_116_526),
        VideoPart("video.part08.mp4", 50319.733, 7181.432, 868_952_235),
    )
    private val parts = Parts.of(listed, "video.part01.mp4")

    @Test
    fun `eight parts, in order, with the whole length`() {
        assertEquals(8, parts.size)
        assertEquals("video.part03.mp4", parts[2].file)
        assertEquals(14_372_933L, parts[2].startMs)
        assertEquals(57_501_165L, Parts.totalMs(parts))   // 50319.733 + 7181.432 s
    }

    @Test
    fun `parts listed out of order are sorted by start`() {
        val shuffled = Parts.of(listOf(listed[1], listed[0], listed[2]), "x.mp4")
        assertEquals(listOf("video.part01.mp4", "video.part02.mp4", "video.part03.mp4"), shuffled.map { it.file })
    }

    @Test
    fun `a title in one file is a single part`() {
        val one = Parts.of(emptyList(), "movie.mp4")
        assertEquals(listOf(PlayPart("movie.mp4", 0L, 0L)), one)
        assertEquals(0 to 5_000L, Parts.toPart(one, 5_000L))
        assertEquals(5_000L, Parts.toWhole(one, 0, 5_000L))
        assertNull(Parts.label(0, one.size))
    }

    @Test
    fun `a second on the whole video is a part and a second inside it`() {
        assertEquals(0 to 0L, Parts.toPart(parts, 0L))
        assertEquals(0 to 7_000_000L, Parts.toPart(parts, 7_000_000L))
        assertEquals(1 to 0L, Parts.toPart(parts, 7_214_400L))
        assertEquals(1 to 785_600L, Parts.toPart(parts, 8_000_000L))       // 2:13:20 is 13:05.6 into part 2
        assertEquals(7 to 7_181_432L, Parts.toPart(parts, 99_000_000L))     // past the end: the end of the last
        assertEquals(0 to 0L, Parts.toPart(parts, -5L))
    }

    @Test
    fun `and back again`() {
        assertEquals(8_000_000L, Parts.toWhole(parts, 1, 785_600L))
        for (ms in listOf(0L, 3_600_000L, 20_961_333L, 40_000_000L, 57_000_000L)) {
            val (i, inside) = Parts.toPart(parts, ms)
            assertEquals(ms, Parts.toWhole(parts, i, inside))
        }
    }

    @Test
    fun `part 2 of 8`() {
        assertEquals("Part 2 of 8", Parts.label(Parts.indexAt(parts, 8_000_000L), parts.size))
        assertEquals("Part 8 of 8", Parts.label(7, 8))
        assertEquals(2, Parts.next(1, 8))
        assertNull(Parts.next(7, 8))
    }

    @Test
    fun `the resume point finds the part and the second`() {
        // Saved at 5:00:00 on the whole video (part 3 runs 3:59:33 - 5:49:21); reopening rewinds 5 s
        val start = Resume.startPosition(18_000_000L, Parts.totalMs(parts))
        val (index, inside) = Parts.toPart(parts, start)
        assertEquals(2, index)
        assertEquals(17_995_000L - 14_372_933L, inside)
        assertFalse(Resume.isWatched(18_000_000L, Parts.totalMs(parts)))
        assertTrue(Resume.isWatched(Parts.totalMs(parts) - 60_000L, Parts.totalMs(parts)))   // watched only in the last part
    }

    @Test
    fun `chapters stay on the whole video`() {
        val chapters = listOf(Chapter(0, "Intro"), Chapter(7_500, "Deep Jungle"), Chapter(30_000, "Hollow Bastion"))
        assertEquals("Deep Jungle", Chapters.at(chapters, Parts.toWhole(parts, 1, 600_000L))?.title)   // part 2, 10 min in
        assertEquals(30_000_000L, Chapters.jumpTarget(chapters, Parts.toWhole(parts, 1, 600_000L), +1))
        assertEquals(4, Parts.indexAt(parts, 30_000_000L))   // that chapter is in part 5 (so the jump opens part 5)
    }

    @Test
    fun `part file names`() {
        assertEquals(2, Parts.partNumber("S01E01.part02"))
        assertNull(Parts.partNumber("S01E01"))
        assertEquals("S01E01", Parts.baseName("S01E01.part02"))
        assertEquals("S01E01", Parts.baseName("S01E01"))
        assertTrue(Parts.isLaterPart("movie.part02"))
        assertFalse(Parts.isLaterPart("movie.part01"))
        assertFalse(Parts.isLaterPart("movie"))
        assertEquals("video.mp4", Parts.wholeFileName("video.part01.mp4"))
        assertEquals("S01E01.mp4", Parts.wholeFileName("S01E01.mp4"))
    }

    @Test
    fun `the json written by the PC script is read`() {
        val dir = Files.createTempDirectory("watch-parts").toFile()
        try {
            val folder = File(dir, "2026-03-21 - A Kingdom Hearts 1 Deep Dive (4OEsXpxqCPc)").apply { mkdirs() }
            File(folder, "video.json").writeText(
                """
                {
                    "schema":  1, "id":  "yt/4OEsXpxqCPc", "title":  "A Kingdom Hearts 1 Deep Dive",
                    "chapters":  [ { "startSec":  0, "title":  "Intro" } ], "durationSec":  57509,
                    "file":  "video.part01.mp4", "bytes":  7210200845,
                    "parts":  [
                                  { "file":  "video.part01.mp4", "startSec":  0, "durationSec":  7214.423, "bytes":  899654723 },
                                  { "file":  "video.part02.mp4", "startSec":  7214.4, "durationSec":  7163.833, "bytes":  905836799 }
                              ]
                }
                """.trimIndent(),
            )
            val video = YouTubeJson.readVideo(folder, "2CPhoenix")
            assertEquals(2, video.parts.size)
            assertEquals("video.part02.mp4", video.parts[1].file)
            assertEquals(7214.4, video.parts[1].startSec)
            assertEquals("video.part01.mp4", video.file)
            assertEquals(959, video.durationMin)
        } finally {
            dir.deleteRecursively()
        }
    }
}

/** The library scan of titles in parts. */
class PartsScanTest {

    private val root: File = Files.createTempDirectory("watch-parts-root").toFile()

    @AfterTest
    fun cleanUp() {
        root.deleteRecursively()
    }

    private fun file(path: String, text: String = "x"): File =
        File(root, path).apply { parentFile.mkdirs(); writeText(text) }

    @Test
    fun `an episode in parts is one episode, with its own json`() {
        file("TV/Long Show/show.json", """{"id":"Long Show","title":"Long Show"}""")
        file("TV/Long Show/Season 01/S01E01.part01.mp4")
        file("TV/Long Show/Season 01/S01E01.part02.mp4")
        file("TV/Long Show/Season 01/S01E01.part03.mp4")
        file(
            "TV/Long Show/Season 01/S01E01.json",
            """{"id":"Long Show/S01E01","title":"The Long One","season":1,"episode":1,"file":"S01E01.part01.mp4",""" +
                """"parts":[{"file":"S01E01.part01.mp4","startSec":0,"durationSec":7200},{"file":"S01E01.part02.mp4","startSec":7200,"durationSec":7200},{"file":"S01E01.part03.mp4","startSec":14400,"durationSec":3600}]}""",
        )
        file("TV/Long Show/Season 01/S01E02.mp4")
        val library = Library(LibraryScanner(root).scan(LibraryIndex()))
        val show = assertNotNull(library.show("Long Show"))
        assertEquals(listOf("S01E01.part01.mp4", "S01E02.mp4"), show.episodes.map { it.video })
        val (_, long) = assertNotNull(library.episode("Long Show/S01E01"))
        assertEquals("The Long One", long.episode.title)
        assertEquals(3, long.episode.parts.size)
    }

    @Test
    fun `an episode in parts without its json still reads as S01E01`() {
        file("TV/Other/Season 01/S01E01.part01.mp4")
        file("TV/Other/Season 01/S01E01.part02.mp4")
        val library = Library(LibraryScanner(root).scan(LibraryIndex()))
        val show = assertNotNull(library.show("Other"))
        assertEquals(1, show.episodes.size)
        assertEquals("Other/S01E01", show.episodes[0].episode.id)
    }

    @Test
    fun `a movie in parts plays from its first part`() {
        file("Movies/_Singles/Long (2020)/movie.part01.mp4")
        file("Movies/_Singles/Long (2020)/movie.part02.mp4")
        file(
            "Movies/_Singles/Long (2020)/movie.json",
            """{"id":"_Singles/Long (2020)","title":"Long","file":"movie.part01.mp4","parts":[{"file":"movie.part01.mp4","startSec":0,"durationSec":9000},{"file":"movie.part02.mp4","startSec":9000,"durationSec":9000}]}""",
        )
        val library = Library(LibraryScanner(root).scan(LibraryIndex()))
        val movie = assertNotNull(library.movie("_Singles/Long (2020)"))
        assertEquals("movie.part01.mp4", movie.video)
        assertEquals(18_000_000L, Parts.totalMs(Parts.of(movie.movie.parts, movie.video)))
    }

    @Test
    fun `a collection movie in parts is one movie with its whole size`() {
        file("Movies/Marvel - Phase One/Long Hero (2008)/movie.part01.mp4")
        file("Movies/Marvel - Phase One/Long Hero (2008)/movie.part02.mp4")
        file("Movies/Marvel - Phase One/Long Hero (2008)/movie.part03.mp4")
        file(
            "Movies/Marvel - Phase One/Long Hero (2008)/movie.json",
            """{"id":"Marvel - Phase One/Long Hero (2008)","title":"Long Hero","year":2008,"file":"movie.part01.mp4","bytes":600,""" +
                """"parts":[{"file":"movie.part01.mp4","startSec":0,"durationSec":7200,"bytes":200},{"file":"movie.part02.mp4","startSec":7200,"durationSec":7200,"bytes":200},{"file":"movie.part03.mp4","startSec":14400,"durationSec":3600,"bytes":200}]}""",
        )
        val library = Library(LibraryScanner(root).scan(LibraryIndex()))
        assertEquals(1, library.movies.size)
        val movie = assertNotNull(library.movie("Marvel - Phase One/Long Hero (2008)"))
        assertEquals("movie.part01.mp4", movie.video)
        assertEquals(600L, movie.movie.bytes)
        assertEquals(3, movie.movie.parts.size)
    }

    @Test
    fun `a movie in parts without its json still opens, from part 1`() {
        file("Movies/_Singles/No Json (2020)/movie.part02.mp4")
        file("Movies/_Singles/No Json (2020)/movie.part01.mp4")
        val library = Library(LibraryScanner(root).scan(LibraryIndex()))
        val movie = assertNotNull(library.movie("_Singles/No Json (2020)"))
        assertEquals("movie.part01.mp4", movie.video)
        assertEquals("No Json", movie.movie.title)
    }

    @Test
    fun `a YouTube video in parts is one video`() {
        file("YouTube/Chan/channel.json", """{"schema":1,"id":"yt-channel/Chan","title":"Chan"}""")
        val folder = "YouTube/Chan/2026-01-02 - Long Stream (JJJJJJJJJJJ)"
        file("$folder/video.part01.mp4")
        file("$folder/video.part02.mp4")
        file(
            "$folder/video.json",
            """{"schema":1,"id":"yt/JJJJJJJJJJJ","videoId":"JJJJJJJJJJJ","title":"Long Stream","channel":"Chan","uploadDate":"2026-01-02",""" +
                """"durationSec":36000,"file":"video.part01.mp4","bytes":400,"parts":[{"file":"video.part01.mp4","startSec":0,"durationSec":18000,"bytes":200},{"file":"video.part02.mp4","startSec":18000,"durationSec":18000,"bytes":200}]}""",
        )
        val library = Library(LibraryScanner(root).scan(LibraryIndex()))
        val (_, video) = assertNotNull(library.video("yt/JJJJJJJJJJJ"))
        assertEquals("video.part01.mp4", video.file)
        assertEquals(2, video.info.parts.size)
        assertEquals(400L, video.info.bytes)
    }

    @Test
    fun `an episode in 10 or more parts is still one episode`() {
        for (n in 1..11) file("TV/Huge/Season 01/S01E01.part%02d.mp4".format(n))
        file("TV/Huge/Season 01/S01E02.mp4")
        val library = Library(LibraryScanner(root).scan(LibraryIndex()))
        val show = assertNotNull(library.show("Huge"))
        assertEquals(listOf("S01E01.part01.mp4", "S01E02.mp4"), show.episodes.map { it.video })
    }
}
