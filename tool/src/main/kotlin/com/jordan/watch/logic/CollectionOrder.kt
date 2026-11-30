package com.jordan.watch.logic

/**
 * The order a collection is shown and played in. RELEASE uses `collectionNumber`; STORY uses
 * `collectionNumberChrono` (the PC script writes it for the Marvel titles). A title without a
 * story number comes after the others, in release order, so a collection with no story
 * numbers (Harry Potter, Star Wars) looks the same either way. Saved by [name] in settings.json.
 */
enum class CollectionOrder(val label: String) {
    RELEASE("Release"),
    STORY("Story"),
    ;

    fun other(): CollectionOrder = if (this == RELEASE) STORY else RELEASE

    companion object {
        /** Anything unknown (or an old settings.json without the field) reads as release order. */
        fun fromSavedName(name: String?): CollectionOrder = entries.firstOrNull { it.name == name } ?: RELEASE
    }
}

/** One season of a show whose episodes name a collection (in their episode json). */
data class CollectionSeason(val show: ShowEntry, val season: Int, val release: Int?, val story: Int?)

/** One step of a collection: a film ([movie]) or a TV season ([season]), with both numbers. */
data class CollectionPart(
    val id: String,
    val title: String,
    val year: Int?,
    val release: Int?,
    val story: Int?,
    val movie: MovieEntry? = null,
    val season: CollectionSeason? = null,
)

/** Collections in release or story order, their numbers, and what plays next. Pure, no Android. */
object CollectionOrders {

    private const val SEASON_PREFIX = "season:"

    /** The tile id of a season in a collection: "season:2:Loki (2021)". */
    fun seasonId(showId: String, season: Int): String = "$SEASON_PREFIX$season:$showId"

    /** "season:2:Loki (2021)" -> ("Loki (2021)", 2); anything else -> null. */
    fun parseSeasonId(id: String): Pair<String, Int>? {
        if (!id.startsWith(SEASON_PREFIX)) return null
        val rest = id.removePrefix(SEASON_PREFIX)
        val season = rest.substringBefore(':').toIntOrNull() ?: return null
        val showId = rest.substringAfter(':', "")
        return if (showId.isEmpty()) null else showId to season
    }

    /** Seasons that belong to a collection, by collection name. The season's first episode with a collection decides. */
    fun seasonsByCollection(shows: List<ShowEntry>): Map<String, List<CollectionSeason>> =
        shows.flatMap { show ->
            show.episodes.groupBy { it.episode.season }.mapNotNull { (season, episodes) ->
                val e = NextUp.episodeOrder(episodes.map { it.episode }).firstOrNull { it.collection != null } ?: return@mapNotNull null
                e.collection!! to CollectionSeason(show, season, e.collectionNumber, e.collectionNumberChrono)
            }
        }.groupBy({ it.first }, { it.second })

    /** Every film and season of [c], not sorted. */
    fun parts(c: MovieCollection): List<CollectionPart> =
        c.movies.map { CollectionPart(it.movie.id, it.movie.title, it.movie.year, it.movie.collectionNumber, it.movie.collectionNumberChrono, movie = it) } +
            c.seasons.map {
                CollectionPart(seasonId(it.show.show.id, it.season), "${it.show.show.title} · ${TitleLists.seasonName(it.season)}", it.show.show.year, it.release, it.story, season = it)
            }

    /** True when any title in [c] has a story number (only then is the order button shown). */
    fun hasStory(c: MovieCollection): Boolean = parts(c).any { it.story != null }

    /** [c]'s films and seasons in [order]. Missing numbers go last; ties by year, then title. */
    fun ordered(c: MovieCollection, order: CollectionOrder): List<CollectionPart> {
        val release = compareBy<CollectionPart>({ it.release ?: Int.MAX_VALUE }, { it.year ?: Int.MAX_VALUE }, { Sorting.sortTitle(it.title) })
        val comparator = if (order == CollectionOrder.RELEASE) release else compareBy<CollectionPart> { it.story == null }.thenBy { it.story ?: 0 }.then(release)
        return parts(c).sortedWith(comparator)
    }

    /**
     * The number shown before a title ("3. Thor"). Release: its release number (or place).
     * Story: its story number; one without is shown unnumbered, at the end. A collection with
     * no story numbers keeps its release numbers.
     */
    fun number(part: CollectionPart, order: CollectionOrder, index: Int, hasStory: Boolean): Int? =
        if (order == CollectionOrder.STORY && hasStory) part.story else part.release ?: (index + 1)

    /** The collection part a movie or episode [id] belongs to ("season:..." for an episode), or null. */
    fun partId(library: Library, id: String): String? {
        library.movie(id)?.let { return if (it.movie.collection != null) id else null }
        val (show, entry) = library.episode(id) ?: return null
        return seasonId(show.show.id, entry.episode.season)
    }

    /** True when [id] (a movie or an episode) is in a collection, so next/previous follow the collection. */
    fun isInCollection(library: Library, id: String): Boolean = partId(library, id)?.let { collectionOf(library, it) } != null

    /**
     * What plays after ([delta] = +1) or before (-1) the movie or episode [id], in [order]: the
     * next episode of the same season, else the next film or season of the collection (its first
     * episode going forward, its last going back). Null at either end, or outside a collection.
     */
    fun step(library: Library, id: String, order: CollectionOrder, delta: Int): String? {
        library.episode(id)?.let { (show, entry) ->
            val season = NextUp.episodeOrder(library.episodesOf(show, entry.episode.season).map { it.episode })
            season.getOrNull(season.indexOfFirst { it.id == id } + delta)?.let { return it.id }
        }
        val part = partId(library, id) ?: return null
        val c = collectionOf(library, part) ?: return null
        val ordered = ordered(c, order)
        val index = ordered.indexOfFirst { it.id == part }
        if (index < 0) return null
        return ordered.getOrNull(index + delta)?.let { playableId(library, it, first = delta > 0) }
    }

    /** A film's id, or a season's first (or last) episode id. */
    private fun playableId(library: Library, part: CollectionPart, first: Boolean): String? {
        part.movie?.let { return it.movie.id }
        val s = part.season ?: return null
        val episodes = NextUp.episodeOrder(library.episodesOf(s.show, s.season).map { it.episode })
        return (if (first) episodes.firstOrNull() else episodes.lastOrNull())?.id
    }

    private fun collectionOf(library: Library, partId: String): MovieCollection? =
        library.collections.firstOrNull { c -> parts(c).any { it.id == partId } }
}
