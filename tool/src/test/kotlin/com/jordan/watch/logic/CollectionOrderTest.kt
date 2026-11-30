package com.jordan.watch.logic

import java.io.File
import java.nio.file.Files
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Session 15: collections in release or story order (Marvel), with seasons and Next up. */
class CollectionOrderTest {

    private val dir: File = Files.createTempDirectory("watch-order").toFile()

    @AfterTest
    fun cleanUp() {
        dir.deleteRecursively()
    }

    private val mcu = "Marvel Cinematic Universe"

    private fun movie(title: String, year: Int, collection: String?, release: Int?, story: Int? = null, group: String = "Phase") =
        MovieEntry(
            folder = "Movies/$group/$title ($year)", video = "movie.mp4", fingerprint = "x",
            movie = Movie(id = "$group/$title ($year)", title = title, year = year, collection = collection,
                collectionNumber = release, collectionNumberChrono = story),
        )

    private fun episode(show: String, s: Int, e: Int, release: Int?, story: Int?, collection: String? = mcu) = EpisodeEntry(
        folder = "TV/$show/Season 0$s", video = "S0${s}E0$e.mp4", fingerprint = "x",
        episode = Episode(id = "$show/S0${s}E0$e", title = "Ep $e", season = s, episode = e,
            collection = collection, collectionNumber = release, collectionNumberChrono = story),
    )

    // Release: Iron Man 1, Captain America 2, Loki S1 3, Captain Marvel 4, Loki S2 5, Zombies S1 6 (not placed).
    // Story:   Captain America 1, Captain Marvel 2, Iron Man 3, Loki S1 4, Loki S2 5.
    private val loki = ShowEntry(
        folder = "TV/Loki (2021)", fingerprint = "x", show = Show(id = "Loki (2021)", title = "Loki", year = 2021),
        episodes = listOf(
            episode("Loki (2021)", 1, 2, 3, 4), episode("Loki (2021)", 1, 1, 3, 4),
            episode("Loki (2021)", 2, 1, 5, 5), episode("Loki (2021)", 2, 2, 5, 5),
        ),
    )
    private val zombies = ShowEntry(
        folder = "TV/Marvel Zombies (2025)", fingerprint = "x", show = Show(id = "Marvel Zombies (2025)", title = "Marvel Zombies", year = 2025),
        episodes = listOf(episode("Marvel Zombies (2025)", 1, 1, 6, null)),
    )
    private val bluey = ShowEntry(
        folder = "TV/Bluey", fingerprint = "x", show = Show(id = "Bluey", title = "Bluey"),
        episodes = listOf(episode("Bluey", 1, 1, null, null, collection = null), episode("Bluey", 1, 2, null, null, collection = null)),
    )
    private val library = Library(
        LibraryIndex(
            movies = listOf(
                movie("Iron Man", 2008, mcu, 1, 3),
                movie("Captain America", 2011, mcu, 2, 1),
                movie("Captain Marvel", 2019, mcu, 4, 2),
                movie("Chamber of Secrets", 2002, "Harry Potter", 2, group = "Harry Potter"),
                movie("Philosopher's Stone", 2001, "Harry Potter", 1, group = "Harry Potter"),
                movie("Up", 2009, null, null, group = "_Singles"),
            ),
            shows = listOf(loki, zombies, bluey),
        ),
    )

    private fun titles(order: CollectionOrder, name: String = mcu) =
        TitleLists.collection(library, name, emptyMap(), emptyMap(), order).map { it.title }

    @Test
    fun `old json without the new fields still loads`() {
        val movieDir = File(dir, "Movies/Saga/Old (2001)").apply { mkdirs() }
        File(movieDir, "movie.json").writeText("""{ "schema": 1, "id": "Saga/Old (2001)", "title": "Old", "collection": "Saga", "collectionNumber": 2 }""")
        val m = MediaJson.readMovie(movieDir, "Saga/Old (2001)")
        assertEquals(2, m.collectionNumber)
        assertNull(m.collectionNumberChrono)
        val epFile = File(dir, "S01E01.json").apply { writeText("""{ "schema": 1, "id": "Show/S01E01", "title": "Pilot", "season": 1, "episode": 1 }""") }
        val e = MediaJson.readEpisode(epFile, "Show")
        assertNull(e.collection)
        assertNull(e.collectionNumberChrono)
    }

    @Test
    fun `new json fields are read`() {
        val movieDir = File(dir, "Movies/Phase One (2008-2012)/Iron Man (2008)").apply { mkdirs() }
        File(movieDir, "movie.json").writeText(
            """{ "id": "Phase One (2008-2012)/Iron Man (2008)", "title": "Iron Man", "collection": "$mcu", "collectionNumber": 1, "collectionNumberChrono": 5 }""",
        )
        assertEquals(5, MediaJson.readMovie(movieDir, "x").collectionNumberChrono)
        val epFile = File(dir, "S01E02.json").apply {
            writeText("""{ "id": "Loki (2021)/S01E02", "title": "x", "season": 1, "episode": 2, "collection": "$mcu", "collectionNumber": 45, "collectionNumberChrono": 46 }""")
        }
        val e = MediaJson.readEpisode(epFile, "Loki (2021)")
        assertEquals(mcu, e.collection)
        assertEquals(45, e.collectionNumber)
        assertEquals(46, e.collectionNumberChrono)
    }

    @Test
    fun `the order setting is remembered and old settings read as release`() {
        val store = StateStore(File(dir, ".state"))
        assertEquals(CollectionOrder.RELEASE, store.loadSettings().chosenCollectionOrder)
        store.saveSettings(WatchSettings(collectionOrder = CollectionOrder.STORY.name))
        assertEquals(CollectionOrder.STORY, store.loadSettings().chosenCollectionOrder)
        File(dir, ".state/settings.json").writeText("""{ "version": 1, "theme": "LIGHT" }""")
        assertEquals(CollectionOrder.RELEASE, store.loadSettings().chosenCollectionOrder)
        assertEquals(CollectionOrder.RELEASE, WatchSettings(collectionOrder = "SIDEWAYS").chosenCollectionOrder)
        assertEquals(CollectionOrder.STORY, CollectionOrder.RELEASE.other())
    }

    @Test
    fun `seasons join their collection and other shows do not`() {
        val c = library.collections.first { it.name == mcu }
        assertEquals(3, c.movies.size)
        assertEquals(listOf("Loki (2021)" to 1, "Loki (2021)" to 2, "Marvel Zombies (2025)" to 1), c.seasons.map { it.show.show.id to it.season })
        assertEquals(listOf("Harry Potter", mcu), library.collections.map { it.name })
        assertEquals("3 films · 3 seasons", Shelves.collections(library).first { it.title == mcu }.detail)
        assertEquals("2 films", Shelves.collections(library).first { it.title == "Harry Potter" }.detail)
    }

    @Test
    fun `release and story order, with a title not placed at the end`() {
        assertEquals(
            listOf("1. Iron Man", "2. Captain America", "3. Loki · Season 1", "4. Captain Marvel", "5. Loki · Season 2", "6. Marvel Zombies · Season 1"),
            titles(CollectionOrder.RELEASE),
        )
        assertEquals(
            listOf("1. Captain America", "2. Captain Marvel", "3. Iron Man", "4. Loki · Season 1", "5. Loki · Season 2", "Marvel Zombies · Season 1"),
            titles(CollectionOrder.STORY),
        )
    }

    @Test
    fun `a collection without story numbers looks the same in both orders`() {
        val expected = listOf("1. Philosopher's Stone", "2. Chamber of Secrets")
        assertEquals(expected, titles(CollectionOrder.RELEASE, "Harry Potter"))
        assertEquals(expected, titles(CollectionOrder.STORY, "Harry Potter"))
        assertFalse(CollectionOrders.hasStory(library.collections.first { it.name == "Harry Potter" }))
        assertTrue(CollectionOrders.hasStory(library.collections.first { it.name == mcu }))
    }

    @Test
    fun `a season tile opens that season`() {
        val tile = TitleLists.collection(library, mcu, emptyMap(), mapOf("Loki (2021)/S01E01" to 1L), CollectionOrder.RELEASE)[2]
        assertEquals("season:1:Loki (2021)", tile.id)
        assertEquals("2 episodes · 1 watched", tile.detail)
        assertEquals("TV/Loki (2021)/poster.jpg", tile.poster)
        assertEquals("Loki (2021)" to 1, CollectionOrders.parseSeasonId(tile.id))
        assertNull(CollectionOrders.parseSeasonId("collection:Saga"))
        assertNull(CollectionOrders.parseSeasonId("season:x:Loki"))
    }

    @Test
    fun `next up follows the chosen order across films and seasons`() {
        val ironMan = "Phase/Iron Man (2008)"
        val capMarvel = "Phase/Captain Marvel (2019)"
        val release = CollectionOrder.RELEASE
        val story = CollectionOrder.STORY
        // Release: Iron Man -> Captain America; Captain America -> Loki S1 E1 (first episode)
        assertEquals("Phase/Captain America (2011)", CollectionOrders.step(library, ironMan, release, +1))
        assertEquals("Loki (2021)/S01E01", CollectionOrders.step(library, "Phase/Captain America (2011)", release, +1))
        // Inside a season, then out of it to the next part: Loki S1 E2 -> Captain Marvel in release order
        assertEquals("Loki (2021)/S01E02", CollectionOrders.step(library, "Loki (2021)/S01E01", release, +1))
        assertEquals(capMarvel, CollectionOrders.step(library, "Loki (2021)/S01E02", release, +1))
        // Going back from Captain Marvel lands on the last episode of Loki S1
        assertEquals("Loki (2021)/S01E02", CollectionOrders.step(library, capMarvel, release, -1))
        // Story: Captain Marvel -> Iron Man; Iron Man -> Loki S1; Loki S1 end -> Loki S2
        assertEquals(ironMan, CollectionOrders.step(library, capMarvel, story, +1))
        assertEquals("Loki (2021)/S01E01", CollectionOrders.step(library, ironMan, story, +1))
        assertEquals("Loki (2021)/S02E01", CollectionOrders.step(library, "Loki (2021)/S01E02", story, +1))
        // Ends of the list
        assertNull(CollectionOrders.step(library, "Phase/Captain America (2011)", story, -1))
        assertEquals("Marvel Zombies (2025)/S01E01", CollectionOrders.step(library, "Loki (2021)/S02E02", story, +1))
        assertNull(CollectionOrders.step(library, "Marvel Zombies (2025)/S01E01", story, +1))
    }

    @Test
    fun `titles outside a collection are not affected`() {
        assertTrue(CollectionOrders.isInCollection(library, "Loki (2021)/S01E01"))
        assertTrue(CollectionOrders.isInCollection(library, "Harry Potter/Philosopher's Stone (2001)"))
        assertFalse(CollectionOrders.isInCollection(library, "Bluey/S01E01"))
        assertFalse(CollectionOrders.isInCollection(library, "_Singles/Up (2009)"))
        // Harry Potter's next film is the same in both orders
        val stone = "Harry Potter/Philosopher's Stone (2001)"
        assertEquals("Harry Potter/Chamber of Secrets (2002)", CollectionOrders.step(library, stone, CollectionOrder.RELEASE, +1))
        assertEquals("Harry Potter/Chamber of Secrets (2002)", CollectionOrders.step(library, stone, CollectionOrder.STORY, +1))
    }

    @Test
    fun `an index from before this change is rebuilt`() {
        val file = File(dir, "index.json")
        file.writeText("""{ "version": 2, "stamp": "old", "movies": [] }""")
        assertEquals("", LibraryIndexStore(file).load().stamp)
    }
}
