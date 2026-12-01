package com.jordan.watch

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import com.jordan.watch.logic.RemovalText
import com.jordan.watch.storage.WatchLibrary
import com.jordan.watch.ui.BackTopBar
import com.jordan.watch.ui.ThemedScreen
import com.thelightphone.sdk.SealedLightActivity
import com.jordan.watch.ui.VolumeKeyScreen
import com.thelightphone.sdk.ui.LightBarButton
import com.thelightphone.sdk.ui.LightBottomBar
import com.thelightphone.sdk.ui.LightScrollView
import com.thelightphone.sdk.ui.LightText
import com.thelightphone.sdk.ui.LightTextVariant
import com.thelightphone.sdk.ui.gridUnitsAsDp

/**
 * "Remove from phone" confirmation for a movie, an episode, a whole show or a YouTube video (the
 * Reader's RemoveScreen style). Watch never deletes video files itself (CLAUDE.md 4): REMOVE hides
 * the title at once and lists it for Watch-Phone-Sync.cmd, which deletes it on the PC's say-so.
 * Hands back true once asked; back changes nothing. The text scrolls if it doesn't fit.
 */
class RemoveScreen(
    sealedActivity: SealedLightActivity,
    private val id: String,
    private val title: String,
    private val wholeShow: Boolean = false,
) : VolumeKeyScreen<Boolean>(sealedActivity) {

    @Composable
    override fun Content() {
        val state by WatchLibrary.state.collectAsState()
        val bytes = state.library.movie(id)?.movie?.bytes ?: state.library.video(id)?.second?.info?.bytes
        ThemedScreen {
            BackTopBar("Remove", onBack = { goBack() })
            LightScrollView(modifier = Modifier.weight(1f).fillMaxWidth().padding(horizontal = 2f.gridUnitsAsDp())) {
                Spacer(Modifier.height(1f.gridUnitsAsDp()))
                LightText(
                    text = RemovalText.question(title, bytes, wholeShow) + "\n\n" + RemovalText.EXPLAIN,
                    variant = LightTextVariant.Copy,
                    align = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth(),
                )
                Spacer(Modifier.height(1f.gridUnitsAsDp()))
            }
            LightBottomBar(items = listOf(LightBarButton.Text(text = "REMOVE", onClick = ::remove)))
        }
    }

    private fun remove() {
        WatchLibrary.inBackground { WatchLibrary.repositories.removals.request(id) }
        goBack(true)
    }
}
