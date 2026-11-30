package com.jordan.watch

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import com.jordan.watch.logic.Browse
import com.jordan.watch.logic.CollectionOrder
import com.jordan.watch.logic.CollectionOrders
import com.jordan.watch.logic.TitleLists
import com.jordan.watch.storage.WatchLibrary
import com.jordan.watch.ui.BackTopBar
import com.jordan.watch.ui.ButtonStrip
import com.jordan.watch.ui.CenteredMessage
import com.jordan.watch.ui.LIST_ROW_GRID_UNITS
import com.jordan.watch.ui.ThemedScreen
import com.jordan.watch.ui.WatchLazyList
import com.jordan.watch.ui.posterList
import com.thelightphone.sdk.SealedLightActivity
import com.jordan.watch.ui.VolumeKeyScreen

/**
 * A collection's films (and TV seasons, for Marvel), numbered, in the chosen order. When the
 * collection has story numbers, a button under the top bar switches Release / Story order;
 * the choice is saved in settings.json and Next up in the player follows it too.
 */
class CollectionScreen(sealedActivity: SealedLightActivity, private val name: String) : VolumeKeyScreen<Unit>(sealedActivity) {

    @Composable
    override fun Content() {
        val state by WatchLibrary.state.collectAsState()
        val positions by WatchLibrary.repositories.playback.positions.collectAsState()
        val watched by WatchLibrary.repositories.playback.watched.collectAsState()
        val removals by WatchLibrary.repositories.removals.ids.collectAsState()
        val prefs by WatchLibrary.repositories.settings.settings.collectAsState()
        val order = prefs.chosenCollectionOrder
        ThemedScreen {
            BackTopBar(name, onBack = { goBack() })
            val library = Browse.visible(state.library, removals)
            val collection = library.collections.firstOrNull { it.name == name }
            if (collection != null && CollectionOrders.hasStory(collection)) {
                ButtonStrip(listOf("Order: ${order.label}" to { switchOrder(order) }))
            }
            val tiles = TitleLists.collection(library, name, positions, watched, order)
            if (tiles.isEmpty()) {
                CenteredMessage("This collection is empty.", Modifier.weight(1f))
            } else {
                WatchLazyList(name to order, LIST_ROW_GRID_UNITS, Modifier.weight(1f)) {
                    posterList(tiles, { openTitle(it.id) })
                }
            }
        }
    }

    /** Release -> Story -> Release; saved off the main thread (it writes settings.json). */
    private fun switchOrder(current: CollectionOrder) {
        val next = current.other()
        WatchLibrary.inBackground { WatchLibrary.repositories.settings.update { it.copy(collectionOrder = next.name) } }
    }
}
