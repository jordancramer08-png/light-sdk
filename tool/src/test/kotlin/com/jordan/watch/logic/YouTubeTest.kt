package com.jordan.watch.logic

import java.io.File
import java.nio.file.Files
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** YouTube: reading video.json, scanning YouTube/, browsing channels and videos, chapters, speeds. */
class YouTubeTest {

    private val root: File = Files.createTempDirectory("watch-yt").toFile()
    private var videoReads = 0
    private var channelReads = 0

    private val scanner = LibraryScanner(
        root,
        readChannel = { folder -> channelReads++; YouTubeJson.readChannel(folder) },
        readVideo = { folder, channel -> videoReads++; YouTubeJson.readVideo(folder, channel) },
    )

    @AfterTest
    fun cleanUp() {
        root.deleteRecursively()
    }

    private fun file(path: String, text: String = "x"): File =
        File(root, path).apply { parentFile.mkdirs(); writeText(text) }

    private fun videoJson(id: String, title: String, channel: String, day: String, sec: Int = 600) =
        """{"schema":1,"id":"yt/$id","videoId":"$id","title":"$title","channel":"$channel","uploadDate":"$day",
            "description":"About it","chapters":[{"startSec":0,"title":"Intro"},{"startSec":120,"title":"Main"}],
            "durationSec":$sec,"width":1920,"height":1080,"videoCodec":"h264","audioCodec":"aac",
            "thumb":"thumb.jpg","file":"video.mp4","bytes":1000,"subtitles":["en"],"sentAt":"2026-10-12T15:00:00"}"""

    private fun buildYouTube() {
        file("YouTube/Fireship/channel.json", """{"schema":1,"id":"yt-channel/Fireship","title":"Fireship"}""")
        val older = "YouTube/Fireship/2026-05-01 - New thing (AAAAAAAAAAA)"
        file("$older/video.mp4")
        file("$older/video.json", videoJson("AAAAAAAAAAA", "New thing", "Fireship", "2026-05-01"))
        file("$older/thumb.jpg")
        // No video.json: everything comes from the folder name.
        file("YouTube/Fireship/2026-06-10 - Newer (BBBBBBBBBBB)/video.mp4")
        // No channel.json either: the folder name is the channel.
        val solo = "YouTube/The Daily Bible/2025-01-01 - Genesis 1 (CCCCCCCCCCC)"
        file("$solo/video.mp4")
        file("$solo/video.json", videoJson("CCCCCCCCCCC", "Genesis 1", "The Daily Bible", "2025-01-01", sec = 1800))
        // Things that must be ignored: half-sent work, an empty channel, a folder with no video.
        file("YouTube/Fireship/.sending/video.mp4")
        File(root, "YouTube/Empty").mkdirs()
        file("YouTube/Fireship/2026-07-01 - No video (DDDDDDDDDDD)/video.json", "{}")
    }

    // ---- video.json and channel.json ----

    @Test
    fun `reads video json and falls back to the folder name`() {
        val folder = File(root, "YouTube/Fireship/2026-05-01 - New thing (AAAAAAAAAAA)").apply { mkdirs() }
        File(folder, "video.json").writeText(videoJson("AAAAAAAAAAA", "New thing", "Fireship", "2026-05-01"))
        val read = YouTubeJson.readVideo(folder, "Fireship")
        assertEquals("yt/AAAAAAAAAAA", read.id)
        assertEquals("2026-05-01", read.uploadDay)
        assertEquals(10, read.durationMin)
        assertEquals(listOf(Chapter(0, "Intro"), Chapter(120, "Main")), read.chapters)
        assertEquals(listOf("en"), read.subtitles)

        File(folder, "video.json").writeText("{ this is not json")
        val fallback = YouTubeJson.readVideo(folder, "Fireship")
        assertEquals("yt/AAAAAAAAAAA", fallback.id)
        assertEquals("New thing", fallback.title)
        assertEquals("2026-05-01", fallback.uploadDate)
        assertEquals("Fireship", fallback.channel)

        val odd = File(root, "YouTube/Fireship/odd folder").apply { mkdirs() }
        assertEquals("yt/odd folder", YouTubeJson.readVideo(odd, "Fireship").id)
    }

    @Test
    fun `an unknown upload date is none, not a fake date`() {
        assertNull(YouTubeVideo(id = "yt/x", title = "t", uploadDate = "0000-00-00").uploadDay)
        assertNull(YouTubeVideo(id = "yt/x", title = "t", uploadDate = null).uploadDay)
        assertNull(YouTubeVideo(id = "yt/x", title = "t", uploadDate = "last week").uploadDay)
        assertEquals("2026-05-01", YouTubeVideo(id = "yt/x", title = "t", uploadDate = "2026-05-01").uploadDay)
        assertEquals(1, YouTubeVideo(id = "yt/x", title = "t", durationSec = 20).durationMin)
        assertNull(YouTubeVideo(id = "yt/x", title = "t").durationMin)
    }

    @Test
    fun `channel json falls back to its folder name`() {
        val folder = File(root, "YouTube/Some Channel").apply { mkdirs() }
        assertEquals(YouTubeChannel(id = "yt-channel/Some Channel", title = "Some Channel"), YouTubeJson.readChannel(folder))
        File(folder, "channel.json").writeText("""{"id":"yt-channel/Some Channel","title":"Some Channel!"}""")
        assertEquals("Some Channel!", YouTubeJson.readChannel(folder).title)
    }

    // ---- Scanning YouTube/ ----

    @Test
    fun `scan finds channels A-Z with their videos newest first`() {
        buildYouTube()
        val library = Library(scanner.scan(LibraryIndex()))

        assertEquals(listOf("The Daily Bible", "Fireship"), library.channels.map { it.channel.title })
        val fireship = assertNotNull(library.channel("yt-channel/Fireship"))
        assertEquals(listOf("Newer", "New thing"), fireship.videos.map { it.info.title })
        assertEquals(2, library.channels.sumOf { it.videos.count { v -> v.info.channel == "Fireship" } })

        val (channel, entry) = assertNotNull(library.video("yt/AAAAAAAAAAA"))
        assertEquals("Fireship", channel.channel.title)
        assertEquals("video.mp4", entry.file)
        assertEquals("YouTube/Fireship/2026-05-01 - New thing (AAAAAAAAAAA)", entry.folder)

        // The folder-name fallback video and the channel without channel.json.
        assertEquals("Newer", library.video("yt/BBBBBBBBBBB")!!.second.info.title)
        assertEquals("yt-channel/The Daily Bible", library.channels.first().channel.id)
        assertFalse(library.isEmpty)
    }

    @Test
    fun `an empty YouTube folder or none at all gives no channels`() {
        assertTrue(Library(scanner.scan(LibraryIndex())).isEmpty)
        File(root, "YouTube/Empty").mkdirs()
        assertTrue(Library(scanner.scan(LibraryIndex())).channels.isEmpty())
    }

    @Test
    fun `a rescan re-reads only the video that changed`() {
        buildYouTube()
        val first = scanner.scan(LibraryIndex())
        assertEquals(3, videoReads)

        val same = scanner.scan(first)
        assertEquals(3, videoReads)
        assertEquals(first.channels, same.channels)

        val json = file(
            "YouTube/Fireship/2026-05-01 - New thing (AAAAAAAAAAA)/video.json",
            videoJson("AAAAAAAAAAA", "New thing, edited", "Fireship", "2026-05-01"),
        )
        json.setLastModified(json.lastModified() + 5_000)
        val after = Library(scanner.scan(same))
        assertEquals(4, videoReads)
        assertEquals("New thing, edited", after.video("yt/AAAAAAAAAAA")!!.second.info.title)
    }

    @Test
    fun `removed videos drop out and the stamp notices YouTube changes`() {
        buildYouTube()
        val stamp = scanner.stamp()
        val first = scanner.scan(LibraryIndex(), stamp)

        file("YouTube/Fireship/2026-08-01 - Added (EEEEEEEEEEE)/video.mp4")
        assertNotEquals(stamp, scanner.stamp())

        File(root, "YouTube/The Daily Bible").deleteRecursively()
        val after = Library(scanner.scan(first))
        assertNull(after.channel("yt-channel/The Daily Bible"))
        assertEquals(3, after.channel("yt-channel/Fireship")!!.videos.size)
    }

    @Test
    fun `the index with YouTube survives saving and an old version is thrown away`() {
        buildYouTube()
        val index = scanner.scan(LibraryIndex())
        val store = LibraryIndexStore(File(root, "cache/library_index.json"))
        store.save(index)
        assertEquals(index, store.load())
        assertEquals(2, store.load().channels.size)

        File(root, "cache/library_index.json").writeText("""{"version":1,"movies":[],"shows":[]}""")
        assertEquals(LibraryIndex(), store.load())
    }

    // ---- Browsing ----

    private fun video(channel: String, day: String, title: String, id: String, sec: Int = 600, height: Int? = 1080) = VideoEntry(
        folder = "YouTube/$channel/$day - $title ($id)", file = "video.mp4", fingerprint = "x",
        info = YouTubeVideo(
            id = "yt/$id", videoId = id, title = title, channel = channel, uploadDate = day, durationSec = sec,
            height = height, sentAt = "2026-10-12T15:00:00",
            chapters = listOf(Chapter(0, "Intro"), Chapter(120, "Main")),
        ),
    )

    private val fireship = ChannelEntry(
        folder = "YouTube/Fireship", fingerprint = "x", channel = YouTubeChannel(id = "yt-channel/Fireship", title = "Fireship"),
        videos = listOf(video("Fireship", "2026-06-10", "Newer", "BBBBBBBBBBB"), video("Fireship", "2026-05-01", "New thing", "AAAAAAAAAAA")),
    )
    private val daily = ChannelEntry(
        folder = "YouTube/The Daily Bible", fingerprint = "x", channel = YouTubeChannel(id = "yt-channel/The Daily Bible", title = "The Daily Bible"),
        videos = listOf(video("The Daily Bible", "2025-01-01", "Genesis 1", "CCCCCCCCCCC", sec = 1800, height = 720)),
    )
    private val library = Library(LibraryIndex(channels = listOf(daily, fireship)))

    private fun videoTiles(view: TabView, query: String = "", positions: Map<String, Position> = emptyMap(), watched: Map<String, Long> = emptyMap()) =
        Browse.tiles(BrowseTab.YT_VIDEOS, library, positions, watched, view, query)

    @Test
    fun `the YouTube tab lists channels with their newest thumbnail`() {
        val tiles = Browse.tiles(BrowseTab.YOUTUBE, library, emptyMap(), emptyMap(), WatchSettings().tabView(BrowseTab.YOUTUBE))
        assertEquals(listOf("The Daily Bible", "Fireship"), tiles.map { it.title })
        val tile = tiles.last()
        assertEquals("yt-channel/Fireship", tile.id)
        assertEquals("2 videos", tile.detail)
        assertEquals("YouTube/Fireship/2026-06-10 - Newer (BBBBBBBBBBB)/thumb.jpg", tile.poster)
        assertTrue(tile.wide)
        assertEquals("1 video", tiles.first().detail)
    }

    @Test
    fun `videos start newest upload first and sort, filter and search like movies`() {
        val settings = WatchSettings()
        val newest = videoTiles(settings.tabView(BrowseTab.YT_VIDEOS))
        assertEquals(listOf("Newer", "New thing", "Genesis 1"), newest.map { it.title })
        assertEquals("Fireship · 2026-06-10 · 10:00", newest.first().detail)
        assertEquals(TabView(), settings.tabView(BrowseTab.MOVIES))

        val oldest = settings.tabView(BrowseTab.YT_VIDEOS).copy(ascending = true)
        assertEquals(listOf("Genesis 1", "New thing", "Newer"), videoTiles(oldest).map { it.title })

        val longest = TabView(sort = SortKey.Runtime, ascending = false)
        assertEquals("Genesis 1", videoTiles(longest).first().title)

        val oneChannel = TabView(filter = LibraryFilter(collection = "Fireship"))
        assertEquals(setOf("Newer", "New thing"), videoTiles(oneChannel).map { it.title }.toSet())
        val hd = TabView(filter = LibraryFilter(quality = Quality.HD720))
        assertEquals(listOf("Genesis 1"), videoTiles(hd).map { it.title })

        // The channel name is searchable, in any order with the title.
        assertEquals(2, videoTiles(TabView(), "fireship").size)
        assertEquals(listOf("Genesis 1"), videoTiles(TabView(), "genesis daily").map { it.title })
        assertTrue(videoTiles(TabView(), "nothing here").isEmpty())
    }

    @Test
    fun `without the channel in the detail line a channel screen reads cleanly`() {
        val tiles = Browse.tiles(BrowseTab.YT_VIDEOS, library, emptyMap(), emptyMap(), TabView(filter = LibraryFilter(collection = "Fireship")), showChannel = false)
        assertTrue(tiles.all { it.detail.startsWith("2026-") })
    }

    @Test
    fun `watched marks, progress and Continue Watching work for videos`() {
        val watched = mapOf("yt/AAAAAAAAAAA" to 1L)
        val positions = mapOf("yt/BBBBBBBBBBB" to Position(positionMs = 120_000, lastPlayedAt = 5))
        val tiles = videoTiles(WatchSettings().tabView(BrowseTab.YT_VIDEOS), positions = positions, watched = watched)
        assertTrue(tiles.first { it.id == "yt/AAAAAAAAAAA" }.watched)
        assertEquals(0.2f, tiles.first { it.id == "yt/BBBBBBBBBBB" }.progress)
        assertNull(tiles.first { it.id == "yt/CCCCCCCCCCC" }.progress)

        val unwatched = TabView(filter = LibraryFilter(watchState = WatchState.Unwatched))
        assertEquals(listOf("Genesis 1"), videoTiles(unwatched, positions = positions, watched = watched).map { it.title })

        val shelf = Shelves.continueWatching(library, positions, watched)
        assertEquals(listOf("yt/BBBBBBBBBBB"), shelf.map { it.id })
        assertEquals("Fireship · 8m left", shelf.single().detail)
        assertEquals(0.2f, shelf.single().progress)

        val channelItem = Browse.items(BrowseTab.YOUTUBE, library, positions, watched).first { it.title == "Fireship" }
        assertEquals(WatchState.InProgress, channelItem.watchState)
        assertEquals("2026-06-10", channelItem.uploadedAt)
    }

    @Test
    fun `videos waiting to be removed disappear, and an emptied channel with them`() {
        val visible = Browse.visible(library, listOf("yt/CCCCCCCCCCC", "yt/AAAAAAAAAAA"))
        assertNull(visible.channel("yt-channel/The Daily Bible"))
        assertEquals(listOf("Newer"), visible.channel("yt-channel/Fireship")!!.videos.map { it.info.title })
        assertEquals(library, Browse.visible(library, emptyList()))
    }

    @Test
    fun `the Watchlist can hold videos`() {
        val tiles = TitleLists.watchlist(library, listOf("yt/CCCCCCCCCCC", "gone"), emptyMap(), emptyMap())
        assertEquals(listOf("Genesis 1"), tiles.map { it.title })
    }

    @Test
    fun `sorts offered per tab, and the upload sort has two different directions`() {
        assertTrue(SortKey.Upload in SortKey.forTab(BrowseTab.YT_VIDEOS))
        assertTrue(SortKey.Upload in SortKey.forTab(BrowseTab.YOUTUBE))
        assertFalse(SortKey.Upload in SortKey.forTab(BrowseTab.MOVIES))
        assertEquals(SortKey.entries.size - 1, SortKey.forTab(BrowseTab.TV).size)
        assertEquals("Oldest first", SortLabels.order(SortKey.Upload, true))
        assertEquals("Newest first", SortLabels.order(SortKey.Upload, false))
        assertEquals("Upload date · Newest first", SortLabels.summary(WatchSettings().tabView(BrowseTab.YT_VIDEOS)))
    }

    // ---- Video details ----

    @Test
    fun `a video's page has its facts, description, quality and chapters`() {
        val entry = fireship.videos.last()
        val details = DetailsMath.forVideo(fireship, entry)
        assertEquals("Fireship · 2026-05-01 · 10:00", details.facts)
        assertEquals("YouTube/Fireship/2026-05-01 - New thing (AAAAAAAAAAA)/thumb.jpg", details.poster)
        assertEquals(listOf("0:00  Intro", "2:00  Main"), details.chapters)
        assertTrue(details.wide)
        assertTrue(details.canRemove)
        assertFalse(details.isMovie)
        assertEquals(10, details.runtimeMin)
        assertNull(details.overview)

        val long = "word ".repeat(400)
        val cut = DetailsMath.shortDescription(long)
        assertTrue(cut.endsWith("..."))
        assertTrue(cut.length <= 1_203)
        assertEquals("short", DetailsMath.shortDescription("short"))
    }

    // ---- Chapters ----

    private val chapters = listOf(Chapter(0, "Intro"), Chapter(120, "Main"), Chapter(300, "End"))

    @Test
    fun `chapters are cleaned, ticked and found by position`() {
        val messy = listOf(Chapter(300, "End"), Chapter(-5, "Bad"), Chapter(0, "Intro"), Chapter(120, "Main"), Chapter(120, "Dup"), Chapter(900, "Past the end"))
        assertEquals(chapters, Chapters.clean(messy, 600))
        assertEquals(4, Chapters.clean(messy, null).size)

        assertEquals(listOf(0.2f, 0.5f), Chapters.tickFractions(chapters, 600_000))
        assertTrue(Chapters.tickFractions(chapters, 0).isEmpty())
        assertTrue(Chapters.tickFractions(chapters, 200_000).size == 1)

        assertEquals("Intro", Chapters.at(chapters, 0)?.title)
        assertEquals("Main", Chapters.at(chapters, 120_000)?.title)
        assertEquals("End", Chapters.at(chapters, 599_000)?.title)
        assertNull(Chapters.at(listOf(Chapter(10, "Late start")), 5_000))
    }

    @Test
    fun `next and previous chapter jump sensibly`() {
        assertEquals(120_000L, Chapters.jumpTarget(chapters, 10_000, +1))
        assertEquals(300_000L, Chapters.jumpTarget(chapters, 120_000, +1))
        assertNull(Chapters.jumpTarget(chapters, 400_000, +1))

        // More than 3 s into a chapter: back to its start. Within 3 s: the one before.
        assertEquals(120_000L, Chapters.jumpTarget(chapters, 200_000, -1))
        assertEquals(0L, Chapters.jumpTarget(chapters, 121_000, -1))
        assertEquals(0L, Chapters.jumpTarget(chapters, 2_000, -1))
        assertNull(Chapters.jumpTarget(emptyList(), 5_000, +1))
        assertEquals(0L, Chapters.jumpTarget(listOf(Chapter(10, "Late")), 5_000, -1))
    }

    @Test
    fun `chapter lines show the time and the name`() {
        assertEquals(listOf("0:00  Intro", "2:00  Main", "5:00  End"), Chapters.lines(chapters))
        assertEquals(listOf("1:01:05  Chapter"), Chapters.lines(listOf(Chapter(3665, ""))))
    }

    // ---- Channel speed ----

    @Test
    fun `a channel's speed steps through the choices and is remembered`() {
        assertEquals(1.25f, ChannelSpeed.next(1.0f))
        assertEquals(2.0f, ChannelSpeed.next(1.75f))
        assertEquals(1.0f, ChannelSpeed.next(2.0f))
        assertEquals(1.0f, ChannelSpeed.next(0.5f))

        assertEquals(1f, WatchSettings().channelSpeed("yt-channel/Fireship"))
        val settings = WatchSettings(channelSpeeds = mapOf("yt-channel/Fireship" to 1.5f, "yt-channel/Bad" to 9f))
        assertEquals(1.5f, settings.channelSpeed("yt-channel/Fireship"))
        assertEquals(Speed.MAX, settings.channelSpeed("yt-channel/Bad"))

        val dir = File(root, ".state")
        StateStore(dir).saveSettings(settings)
        assertEquals(1.5f, StateStore(dir).loadSettings().channelSpeed("yt-channel/Fireship"))
    }
}
