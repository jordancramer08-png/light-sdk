package com.jordan.watch

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import com.jordan.watch.logic.Browse
import com.jordan.watch.logic.BrowseTab
import com.jordan.watch.logic.ChannelSpeed
import com.jordan.watch.logic.Speed
import com.jordan.watch.logic.Tile
import com.jordan.watch.storage.WatchLibrary
import com.jordan.watch.ui.BackTopBar
import com.jordan.watch.ui.ButtonStrip
import com.jordan.watch.ui.CenteredMessage
import com.jordan.watch.ui.LIST_ROW_GRID_UNITS
import com.jordan.watch.ui.ThemedScreen
import com.jordan.watch.ui.VolumeKeyScreen
import com.jordan.watch.ui.WatchLazyList
import com.jordan.watch.ui.posterList
import com.thelightphone.sdk.SealedLightActivity
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * One YouTube channel's videos (newest upload first unless he changed the sort), or every
 * video when [channelId] is null ("All videos"). Sort & Filter is the same screen as the
 * other tabs use. On a channel, the Speed button sets the speed its new videos start at
 * (1x, 1.25x, 1.5x, 1.75x, 2x); a video he has already played keeps its own speed.
 */
class ChannelScreen(sealedActivity: SealedLightActivity, private val channelId: String?) : VolumeKeyScreen<Unit>(sealedActivity) {

    @Composable
    override fun Content() {
        val state by WatchLibrary.state.collectAsState()
        val positions by WatchLibrary.repositories.playback.positions.collectAsState()
        val watched by WatchLibrary.repositories.playback.watched.collectAsState()
        val removals by WatchLibrary.repositories.removals.ids.collectAsState()
        val prefs by WatchLibrary.repositories.settings.settings.collectAsState()
        val library = Browse.visible(state.library, removals)
        val channel = channelId?.let { library.channel(it) }
        val view = prefs.tabView(BrowseTab.YT_VIDEOS)
        // On a channel only its own videos show, whatever the Channel filter says.
        val scoped = if (channel == null) view else view.copy(filter = view.filter.copy(collection = channel.channel.title))
        val tiles by produceState(emptyList<Tile>(), library, positions, watched, scoped) {
            value = withContext(Dispatchers.Default) {
                Browse.tiles(BrowseTab.YT_VIDEOS, library, positions, watched, scoped, showChannel = channelId == null)
            }
        }
        ThemedScreen {
            BackTopBar(if (channelId == null) "All videos" else channel?.channel?.title ?: "", onBack = { goBack() })
            if (channelId != null && channel == null) {
                CenteredMessage("This channel isn't on the phone any more.", Modifier.weight(1f))
                return@ThemedScreen
            }
            val sortButton: Pair<String, () -> Unit> = "Sort & Filter" to { navigateTo({ SortFilterScreen(it, BrowseTab.YT_VIDEOS) }) }
            val speedButton: Pair<String, () -> Unit>? = channel?.let { c ->
                val speed = prefs.channelSpeed(c.channel.id)
                "Speed ${Speed.label(speed)}" to { nextSpeed(c.channel.id, speed) }
            }
            ButtonStrip(listOfNotNull(sortButton, speedButton))
            if (tiles.isEmpty()) {
                CenteredMessage("Nothing matches these filters.\n\nChange them in Sort & Filter.", Modifier.weight(1f))
            } else {
                WatchLazyList(listOf(channelId, scoped), LIST_ROW_GRID_UNITS, Modifier.weight(1f)) {
                    posterList(tiles, { openTitle(it.id) })
                }
            }
        }
    }

    private fun nextSpeed(id: String, current: Float) {
        val next = ChannelSpeed.next(current)
        WatchLibrary.inBackground { WatchLibrary.repositories.settings.update { it.copy(channelSpeeds = it.channelSpeeds + (id to next)) } }
    }
}
