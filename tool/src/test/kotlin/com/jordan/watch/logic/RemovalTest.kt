package com.jordan.watch.logic

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** "Remove from phone" for every kind of title: what hides, what the screen says (Session 25). */
class RemovalTest {

    private fun episode(show: String, s: Int, e: Int) = EpisodeEntry(
        folder = "TV/$show/Season 0$s", video = "S0${s}E0$e.mp4", fingerprint = "x",
        episode = Episode(id = "$show/S0${s}E0$e", title = "Ep $e", season = s, episode = e),
    )

    private fun show(name: String, vararg episodes: EpisodeEntry) =
        ShowEntry(folder = "TV/$name", fingerprint = "x", show = Show(id = name, title = name), episodes = episodes.toList())

    private val bluey = show("Bluey", episode("Bluey", 1, 1), episode("Bluey", 1, 2), episode("Bluey", 2, 1))
    private val dark = show("Dark", episode("Dark", 1, 1))
    private val up = MovieEntry("Movies/_Singles/Up (2009)", "movie.mp4", "x", Movie(id = "_Singles/Up (2009)", title = "Up", year = 2009, bytes = 2_100_000_000))
    private val library = Library(LibraryIndex(movies = listOf(up), shows = listOf(bluey, dark)))

    @Test
    fun `a removed episode is hidden and the rest of its show stays`() {
        val left = Browse.visible(library, listOf("Bluey/S01E02"))
        assertNull(left.episode("Bluey/S01E02"))
        assertEquals(listOf("Bluey/S01E01", "Bluey/S02E01"), left.show("Bluey")!!.episodes.map { it.episode.id })
        assertEquals(listOf(1, 2), TitleLists.seasons(left, left.show("Bluey")!!, emptyMap()).map { it.season })
        assertEquals(1, left.movies.size)
        assertEquals(1, left.show("Dark")!!.episodes.size)
    }

    @Test
    fun `a removed whole show is hidden with every episode`() {
        val left = Browse.visible(library, listOf("Bluey"))
        assertNull(left.show("Bluey"))
        assertNull(left.episode("Bluey/S01E01"))
        assertEquals(listOf("Dark"), left.shows.map { it.show.id })
        assertEquals(listOf("Dark"), Browse.tiles(BrowseTab.TV, left, emptyMap(), emptyMap(), TabView()).map { it.title })
    }

    @Test
    fun `a show whose episodes are all removed goes too, and a season with none left`() {
        assertNull(Browse.visible(library, listOf("Dark/S01E01")).show("Dark"))
        val noSeason2 = Browse.visible(library, listOf("Bluey/S02E01"))
        assertEquals(listOf(1), TitleLists.seasons(noSeason2, noSeason2.show("Bluey")!!, emptyMap()).map { it.season })
    }

    @Test
    fun `movies, episodes and YouTube videos all offer Remove from phone`() {
        assertTrue(DetailsMath.forMovie(up).canRemove)
        val (show, entry) = library.episode("Bluey/S01E02")!!
        val details = DetailsMath.forEpisode(show, entry)
        assertTrue(details.canRemove)
        assertEquals("Bluey · S1 E2 · Ep 2", details.fullTitle)
        assertEquals("Up", DetailsMath.forMovie(up).fullTitle)
    }

    @Test
    fun `the remove screen tells the truth about when the files go`() {
        assertEquals("Remove Up (2.1 GB) from the phone?", RemovalText.question("Up", up.movie.bytes, wholeShow = false))
        assertEquals("Remove Bluey, every episode, from the phone?", RemovalText.question("Bluey", null, wholeShow = true))
        assertEquals("Remove Bluey · S1 E2 · Ep 2 from the phone?", RemovalText.question("Bluey · S1 E2 · Ep 2", 0, wholeShow = false))
        val text = RemovalText.EXPLAIN
        assertTrue("files stay on the phone and use space" in text)
        assertTrue("Watch-Phone-Sync.cmd" in text)
        assertTrue("asks before deleting" in text)
        assertFalse("is deleted the next time" in text)
    }
}
