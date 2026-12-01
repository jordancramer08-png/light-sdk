package com.jordan.watch.logic

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File

/**
 * One movie found on the phone. [folder] is relative to /sdcard/Watch
 * ("Movies/_Singles/Up (2009)"); [video] is the video file's name in it. [fingerprint]
 * changes whenever the folder, video or movie.json changes, so only those are re-read.
 */
@Serializable
data class MovieEntry(
    val folder: String,
    val video: String,
    val fingerprint: String,
    val movie: Movie,
)

/** One episode file. [folder] is its season folder ("TV/Bluey/Season 01"). */
@Serializable
data class EpisodeEntry(
    val folder: String,
    val video: String,
    val fingerprint: String,
    val episode: Episode,
)

/** One show. [fingerprint] covers the show folder and show.json; episodes have their own. */
@Serializable
data class ShowEntry(
    val folder: String,
    val fingerprint: String,
    val show: Show,
    val episodes: List<EpisodeEntry> = emptyList(),
)

/** One YouTube video. [folder] is "YouTube/<Channel>/<day - Title (ID)>"; [file] is the video in it. */
@Serializable
data class VideoEntry(
    val folder: String,
    val file: String,
    val fingerprint: String,
    val info: YouTubeVideo,
)

/** One YouTube channel with its videos, newest upload first. */
@Serializable
data class ChannelEntry(
    val folder: String,
    val fingerprint: String,
    val channel: YouTubeChannel,
    val videos: List<VideoEntry> = emptyList(),
)

/**
 * The result of the last scan, saved in the app's own files so the library shows at once
 * on launch. [stamp] is [LibraryScanner.stamp] at the time of that scan.
 */
@Serializable
data class LibraryIndex(
    val version: Int = VERSION,
    val stamp: String = "",
    val movies: List<MovieEntry> = emptyList(),
    val shows: List<ShowEntry> = emptyList(),
    val channels: List<ChannelEntry> = emptyList(),
) {
    companion object {
        /** Bump when the entries change meaning, so old saved indexes are thrown away. (4: parts, Session 23) */
        const val VERSION = 4
    }
}

/** Reads and writes [LibraryIndex] as JSON in [file]. It can always be rebuilt by a scan. */
class LibraryIndexStore(private val file: File) {

    private val json = Json { ignoreUnknownKeys = true }

    /** The saved index, or an empty one when it's missing, broken or from an older version. */
    fun load(): LibraryIndex {
        val text = AtomicFile.readTextOrNull(file) ?: return LibraryIndex()
        val index = try {
            json.decodeFromString(LibraryIndex.serializer(), text)
        } catch (e: Exception) {
            return LibraryIndex()
        }
        return if (index.version == LibraryIndex.VERSION) index else LibraryIndex()
    }

    fun save(index: LibraryIndex) {
        AtomicFile.writeText(file, json.encodeToString(LibraryIndex.serializer(), index))
    }
}

/** A collection's movies (by collection number) and the TV seasons that belong to it. */
data class MovieCollection(val name: String, val movies: List<MovieEntry>, val seasons: List<CollectionSeason> = emptyList())

/**
 * The library in memory, with quick lookups by id. Built once per scan (off the main
 * thread); the lookup tables are made the first time they're used.
 */
class Library(val index: LibraryIndex = LibraryIndex()) {

    val movies: List<MovieEntry> get() = index.movies
    val shows: List<ShowEntry> get() = index.shows
    val channels: List<ChannelEntry> get() = index.channels

    private val moviesById: Map<String, MovieEntry> by lazy { movies.associateBy { it.movie.id } }
    private val showsById: Map<String, ShowEntry> by lazy { shows.associateBy { it.show.id } }
    private val episodesById: Map<String, Pair<ShowEntry, EpisodeEntry>> by lazy {
        shows.flatMap { show -> show.episodes.map { it.episode.id to (show to it) } }.toMap()
    }

    private val channelsById: Map<String, ChannelEntry> by lazy { channels.associateBy { it.channel.id } }
    private val videosById: Map<String, Pair<ChannelEntry, VideoEntry>> by lazy {
        channels.flatMap { channel -> channel.videos.map { it.info.id to (channel to it) } }.toMap()
    }

    /**
     * Collections A–Z: films by collectionNumber (then year, then title), plus any TV seasons whose
     * episodes name the collection. [CollectionOrders.ordered] puts them in release or story order.
     */
    val collections: List<MovieCollection> by lazy {
        val films = movies.filter { it.movie.collection != null }.groupBy { it.movie.collection!! }
        val seasons = CollectionOrders.seasonsByCollection(shows)
        (films.keys + seasons.keys).distinct()
            .map { name ->
                val ordered = NextUp.collectionOrder(films[name].orEmpty().map { it.movie })
                MovieCollection(name, ordered.map { moviesById.getValue(it.id) }, seasons[name].orEmpty())
            }
            .sortedBy { Sorting.sortTitle(it.name) }
    }

    fun movie(id: String): MovieEntry? = moviesById[id]
    fun show(id: String): ShowEntry? = showsById[id]
    fun channel(id: String): ChannelEntry? = channelsById[id]

    /** The YouTube video with [id] ("yt/...") and the channel it belongs to. */
    fun video(id: String): Pair<ChannelEntry, VideoEntry>? = videosById[id]

    /** The episode with [id] and the show it belongs to. */
    fun episode(id: String): Pair<ShowEntry, EpisodeEntry>? = episodesById[id]

    /** A show's season numbers, lowest first. */
    fun seasons(show: ShowEntry): List<Int> = show.episodes.map { it.episode.season }.distinct().sorted()

    fun episodesOf(show: ShowEntry, season: Int): List<EpisodeEntry> =
        show.episodes.filter { it.episode.season == season }

    /** The video file of a movie or episode, under [root] (/sdcard/Watch). */
    fun videoFile(root: File, folder: String, video: String): File = File(File(root, folder), video)

    val isEmpty: Boolean get() = movies.isEmpty() && shows.isEmpty() && channels.isEmpty()
}
