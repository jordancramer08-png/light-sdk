package com.thelightphone.reader

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import com.thelightphone.reader.comics.comicSlug
import com.thelightphone.reader.data.ComicMeta
import com.thelightphone.sdk.SealedLightActivity
import com.thelightphone.sdk.SimpleLightScreen
import com.thelightphone.sdk.ui.LightBarButton
import com.thelightphone.sdk.ui.LightBottomBar
import com.thelightphone.sdk.ui.LightIcons
import com.thelightphone.sdk.ui.LightScrollView
import com.thelightphone.sdk.ui.LightText
import com.thelightphone.sdk.ui.LightTextVariant
import com.thelightphone.sdk.ui.LightTopBar
import com.thelightphone.sdk.ui.LightTopBarCenter
import com.thelightphone.sdk.ui.gridUnitsAsDp

/**
 * The comic viewer's settings (CLAUDE.md 12), opened from ⋯ in the overlay's top bar. Every
 * setting is here whatever the mode in use, in four groups: this page, this series, Panels
 * mode (for every comic), and every comic. Each change goes straight to the open comic's
 * [viewModel] (it stays open underneath), so it's saved and shows as soon as this screen
 * closes. Bottom bar: ADD TO LIST and DETAILS. Hands back true when the comic was removed from
 * the phone in Details, so the viewer closes too; back hands back nothing.
 */
class ComicSettingsScreen(
    sealedActivity: SealedLightActivity,
    private val viewModel: ComicViewModel,
    private val meta: ComicMeta,
    private val title: String,
) : SimpleLightScreen<Boolean>(sealedActivity) {

    @Composable
    override fun Content() {
        val state by viewModel.state.collectAsState()
        ThemedScreen {
            LightTopBar(
                leftButton = LightBarButton.LightIcon(icon = LightIcons.BACK, onClick = { goBack() }),
                center = LightTopBarCenter.Text("Comic Settings"),
            )
            LightScrollView(modifier = Modifier.weight(1f)) {
                Column(modifier = Modifier.fillMaxWidth()) {
                    PageSettings(state)
                    SeriesSettings(state)
                    PanelsSettings(state)
                    AllComicsSettings(state)
                }
            }
            LightBottomBar(
                items = listOf(
                    LightBarButton.Text(text = "ADD TO LIST", onClick = ::openAddToList),
                    LightBarButton.Text(text = "DETAILS", onClick = ::openDetails),
                ),
            )
        }
    }

    /** The page shown: whether Panels mode uses its panels, and whether it's a two-page spread. */
    @Composable
    private fun PageSettings(state: ComicViewState) {
        SectionLabel("This page")
        OnOffRow(
            label = "Panels on this page",
            isOn = !viewModel.pageShownWhole(state),
            onClick = viewModel::togglePageWhole,
        )
        HairlineDivider()
        OnOffRow(label = "Two-page spread", isOn = state.pageIsSpread, onClick = viewModel::togglePageSpread)
        HairlineDivider()
    }

    /** Remembered for this comic's folder: direction, spreads, Rotate spreads, Panel margin, Clean up scans. */
    @Composable
    private fun SeriesSettings(state: ComicViewState) {
        val settings = state.settings
        SectionLabel("This series")
        StepperRow(
            label = "Direction",
            value = settings.direction.label,
            onPrevious = settings.direction.previous?.let { { viewModel.setDirection(it) } },
            onNext = settings.direction.next?.let { { viewModel.setDirection(it) } },
            previousSymbol = "‹",
            nextSymbol = "›",
        )
        HairlineDivider()
        StepperRow(
            label = "Spreads",
            value = settings.spreads.label,
            onPrevious = settings.spreads.previous?.let { { viewModel.setSpreads(it) } },
            onNext = settings.spreads.next?.let { { viewModel.setSpreads(it) } },
            previousSymbol = "‹",
            nextSymbol = "›",
        )
        HairlineDivider()
        OnOffRow(
            label = "Rotate spreads (Full page)",
            isOn = settings.rotateSpreads,
            onClick = { viewModel.setRotateSpreads(!settings.rotateSpreads) },
        )
        HairlineDivider()
        StepperRow(
            label = "Panel margin",
            value = settings.margin.label,
            onPrevious = settings.margin.previous?.let { { viewModel.setPanelMargin(it) } },
            onNext = settings.margin.next?.let { { viewModel.setPanelMargin(it) } },
            previousSymbol = "‹",
            nextSymbol = "›",
        )
        HairlineDivider()
        if (state.cleanedOnPc) {
            // Cleaned up when it was sent: the stepper would change nothing, so it says so instead.
            StepperRow(label = "Clean up scans", value = "Done on PC", onPrevious = null, onNext = null, previousSymbol = "", nextSymbol = "")
        } else {
            StepperRow(
                label = "Clean up scans",
                value = state.cleanUp.label,
                onPrevious = state.cleanUp.previous?.let { { viewModel.setCleanUp(it) } },
                onNext = state.cleanUp.next?.let { { viewModel.setCleanUp(it) } },
                previousSymbol = "‹",
                nextSymbol = "›",
            )
        }
        HairlineDivider()
    }

    /** How Panels mode steps through a page, for every comic. */
    @Composable
    private fun PanelsSettings(state: ComicViewState) {
        val settings = state.settings
        SectionLabel("Panels mode, all comics")
        OnOffRow(
            label = "Group small panels",
            isOn = settings.groupSmallPanels,
            onClick = { viewModel.setGroupSmallPanels(!settings.groupSmallPanels) },
        )
        HairlineDivider()
        OnOffRow(
            label = "Hide rest of page",
            isOn = settings.hideRestOfPage,
            onClick = { viewModel.setHideRestOfPage(!settings.hideRestOfPage) },
        )
        HairlineDivider()
        OnOffRow(
            label = "Show whole page first",
            isOn = settings.wholePageFirst,
            onClick = { viewModel.setWholePageFirst(!settings.wholePageFirst) },
        )
        HairlineDivider()
        OnOffRow(
            label = "Show whole page last",
            isOn = settings.wholePageLast,
            onClick = { viewModel.setWholePageLast(!settings.wholePageLast) },
        )
        HairlineDivider()
        OnOffRow(
            label = "Speaker close-ups",
            isOn = settings.closeUps,
            onClick = { viewModel.setCloseUps(!settings.closeUps) },
        )
        HairlineDivider()
        OnOffRow(
            label = "Split pages with no panels",
            isOn = settings.pageSections,
            onClick = { viewModel.setPageSections(!settings.pageSections) },
        )
        HairlineDivider()
    }

    /** For every comic, in both modes. */
    @Composable
    private fun AllComicsSettings(state: ComicViewState) {
        val settings = state.settings
        SectionLabel("All comics")
        OnOffRow(
            label = "Crop margins",
            isOn = settings.cropMargins,
            onClick = { viewModel.setCropMargins(!settings.cropMargins) },
        )
        HairlineDivider()
        OnOffRow(
            label = "Auto-advance",
            isOn = settings.autoAdvance,
            onClick = { viewModel.setAutoAdvance(!settings.autoAdvance) },
        )
    }

    private fun openAddToList() {
        navigateTo(screenFactory = { AddToListScreen(it, comicSlug(meta.path)) })
    }

    private fun openDetails() {
        navigateTo(
            screenFactory = { ComicDetailsScreen(it, meta, title) },
            resultCallback = { removed -> if (removed) goBack(true) }, // the comic is gone: close the viewer too
        )
    }
}

/** A small, lighter heading over a group of settings ("This page", "This series", …). */
@Composable
private fun SectionLabel(text: String) {
    LightText(
        text = text,
        variant = LightTextVariant.Detail,
        lighten = true,
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 1f.gridUnitsAsDp(), top = 0.75f.gridUnitsAsDp(), bottom = 0.25f.gridUnitsAsDp()),
    )
}
