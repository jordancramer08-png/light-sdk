package com.jordan.watch

import com.jordan.watch.logic.Browse
import com.jordan.watch.logic.CollectionOrders
import com.jordan.watch.logic.YouTubeJson
import com.jordan.watch.storage.WatchLibrary
import com.thelightphone.sdk.SimpleLightScreen

/**
 * Opens the right screen for a tile's id: a collection, a season in a collection, a YouTube
 * channel, a movie, an episode, a YouTube video or a show. (Movie, episode and video ids hold a "/", show ids
 * never do, so they can't be mixed up.)
 */
fun SimpleLightScreen<*>.openTitle(id: String) {
    val library = WatchLibrary.state.value.library
    when {
        id.startsWith("collection:") -> navigateTo({ CollectionScreen(it, Browse.collectionName(id)) })
        CollectionOrders.parseSeasonId(id) != null -> {
            val (showId, season) = CollectionOrders.parseSeasonId(id)!!
            navigateTo({ SeasonScreen(it, showId, season) })
        }
        id.startsWith(YouTubeJson.CHANNEL_PREFIX) -> navigateTo({ ChannelScreen(it, id) })
        library.movie(id) != null || library.episode(id) != null || library.video(id) != null ->
            navigateTo({ DetailScreen(it, id) })
        library.show(id) != null -> navigateTo({ ShowScreen(it, id) })
    }
}
