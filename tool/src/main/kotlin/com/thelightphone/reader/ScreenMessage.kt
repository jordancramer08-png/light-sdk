package com.thelightphone.reader

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.thelightphone.sdk.ui.LightModal
import com.thelightphone.sdk.ui.LightModalManager
import com.thelightphone.sdk.ui.LightText
import com.thelightphone.sdk.ui.LightTextVariant
import com.thelightphone.sdk.ui.LightThemeTokens
import com.thelightphone.sdk.ui.gridUnitsAsDp
import kotlinx.coroutines.CompletableDeferred

/**
 * A short message near the bottom of the screen ("Panels on"), gone by itself after 2 seconds.
 * Shown through the SDK's [LightModalManager] (one message at a time, timed by the SDK); the SDK
 * leaves a message's look to the app, so this is one line of text in a box in the theme's
 * colors, outlined so it shows on a black page. It takes no touches: taps reach the page under it.
 */
class ScreenMessage(private val text: String) : LightModal {
    private val dismissed = CompletableDeferred<Unit>()

    override val onExpired: () -> Unit = {}

    override fun dismiss() {
        dismissed.complete(Unit)
    }

    override suspend fun awaitDismiss() {
        dismissed.await()
    }

    @Composable
    override fun Content() {
        val theme by ReaderThemeController.theme.collectAsState()
        ThemedWith(theme) {
            val colors = LightThemeTokens.colors
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
                LightText(
                    text = text,
                    variant = LightTextVariant.Copy,
                    align = TextAlign.Center,
                    modifier = Modifier
                        .padding(horizontal = 1.5f.gridUnitsAsDp(), vertical = 3f.gridUnitsAsDp())
                        .fillMaxWidth()
                        .background(colors.background)
                        .border(1.dp, colors.contentSecondary)
                        .padding(vertical = 1f.gridUnitsAsDp()),
                )
            }
        }
    }

    companion object {
        /** Shows [text], replacing any message already up. */
        fun show(text: String) = LightModalManager.show(ScreenMessage(text))

        /** Takes a message of this kind away at once (leaving the screen that showed it). */
        fun dismissIfShown() {
            if (LightModalManager.activeModal.value is ScreenMessage) LightModalManager.dismiss()
        }
    }
}
