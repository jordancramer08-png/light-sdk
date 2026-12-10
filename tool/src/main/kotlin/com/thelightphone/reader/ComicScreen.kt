package com.thelightphone.reader

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculateCentroidSize
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.ClipOp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import com.thelightphone.reader.comics.ComicReadingMode
import com.thelightphone.reader.comics.PageGeometry
import com.thelightphone.reader.comics.PageLayout
import com.thelightphone.reader.comics.PageZoom
import com.thelightphone.reader.comics.PixelRect
import com.thelightphone.reader.comics.ScreenBox
import com.thelightphone.reader.comics.between
import com.thelightphone.reader.comics.cleanUpMatrix
import com.thelightphone.reader.comics.comicSlug
import com.thelightphone.reader.comics.screenBoxOf
import com.thelightphone.reader.comics.sliderFraction
import com.thelightphone.reader.data.ComicCleanUpPreference
import com.thelightphone.reader.data.ComicMeta
import com.thelightphone.reader.data.ComicPageOverridePreference
import com.thelightphone.reader.data.ComicPositionRepository
import com.thelightphone.reader.data.ComicReadingModePreference
import com.thelightphone.reader.data.ComicStore
import com.thelightphone.reader.data.ComicViewSettingsPreference
import com.thelightphone.reader.data.ReadingStatusRepository
import com.thelightphone.reader.data.readerDatabase
import com.thelightphone.sdk.LightScreen
import com.thelightphone.sdk.SealedLightActivity
import com.thelightphone.sdk.ui.LightBarButton
import com.thelightphone.sdk.ui.LightBottomBar
import com.thelightphone.sdk.ui.LightIcons
import com.thelightphone.sdk.ui.LightScrollView
import com.thelightphone.sdk.ui.LightText
import com.thelightphone.sdk.ui.LightTextVariant
import com.thelightphone.sdk.ui.LightThemeTokens
import com.thelightphone.sdk.ui.LightTopBar
import com.thelightphone.sdk.ui.LightTopBarCenter
import com.thelightphone.sdk.ui.LightTouchableProgressBar
import com.thelightphone.sdk.ui.gridUnitsAsDp
import com.thelightphone.sdk.ui.lightClickable
import kotlin.math.abs
import kotlin.math.roundToInt

/** Messages on the black page area are this gray in every theme. */
private val PAGE_MESSAGE_COLOR = Color(0xFF9E9E9E)

/**
 * The comic viewer (CLAUDE.md 12): one page at a time on a black screen, no bars. Three
 * full-height columns: tap the right quarter (or swipe left) to go on, the left quarter (or swipe
 * right) to go back, the middle for the overlay (back, title, page number, slider, FULL PAGE /
 * PANELS, the mode's settings, Crop margins, Clean up scans, ADD TO LIST, DETAILS); a long press
 * shows the overlay too. A double-tap switches Full page ↔ Panels with a short message, into the
 * view under the finger. Full page: the page fitted (a spread as tall as the screen, or turned),
 * pinch to zoom, drag to move. Panels: zoomed onto one view at a time, the rest of the page
 * black (Hide rest of page), the whole page before or after the views as a step of its own
 * (Show whole page first / last). Going on past the last page shows the
 * end card; its NEXT IN FOLDER hands the next comic or note back to the opener to open.
 */
class ComicScreen(
    sealedActivity: SealedLightActivity,
    private val meta: ComicMeta,
    private val title: String,
) : LightScreen<NextInFolder, ComicViewModel>(sealedActivity) {

    private val slug = comicSlug(meta.path)

    override val viewModelClass: Class<ComicViewModel>
        get() = ComicViewModel::class.java

    override fun createViewModel() = ComicViewModel(
        meta,
        ComicStore(lightContext.filesDir),
        ComicPositionRepository.getInstance { lightContext.readerDatabase() },
        ReadingStatusRepository.getInstance { lightContext.readerDatabase() },
        ComicReadingModePreference(lightContext.dataStore),
        ComicViewSettingsPreference(lightContext.dataStore),
        ComicCleanUpPreference(lightContext.dataStore),
        ComicPageOverridePreference(lightContext.dataStore),
    )

    @Composable
    override fun Content() {
        val state by viewModel.state.collectAsState()
        val theme by ReaderThemeController.theme.collectAsState()

        ThemedWith(theme) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black),
            ) {
                ComicPage(state, viewModel, Modifier.fillMaxSize())
                PageMessage(state)
                if (state.overlayShown) Overlay(state)
                if (state.ended) EndCard(state)
            }
            // Auto-advance: the next comic opens in place of this one, as NEXT IN FOLDER does.
            LaunchedEffect(state.advanceTo) { state.advanceTo?.let { goBack(it) } }
            // A "Panels on / off" message still up doesn't follow the reader out of the comic.
            DisposableEffect(Unit) { onDispose { ScreenMessage.dismissIfShown() } }
        }
    }

    /**
     * The top panel and the bottom bar. The panel is only as tall as it needs to be, but never
     * reaches the bottom bar: when it would, its settings scroll. The space between the two
     * takes nothing itself, so a tap there reaches the page (which hides the overlay).
     */
    @Composable
    private fun Overlay(state: ComicViewState) {
        val colors = LightThemeTokens.colors
        Column(
            modifier = Modifier.fillMaxSize(),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            TopPanel(state, Modifier.weight(1f, fill = false))
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.background)
                    .pointerInput(Unit) { detectTapGestures { } },
            ) {
                LightBottomBar(
                    items = listOf(
                        LightBarButton.Text(text = "ADD TO LIST", onClick = ::openAddToList),
                        LightBarButton.Text(text = "DETAILS", onClick = ::openDetails),
                    ),
                )
            }
        }
    }

    /** Back and title, page number, slider and FULL PAGE / PANELS stay put; the settings below scroll. */
    @Composable
    private fun TopPanel(state: ComicViewState, modifier: Modifier) {
        val colors = LightThemeTokens.colors
        Column(
            modifier = modifier
                .fillMaxWidth()
                .background(colors.background)
                // Taps on the overlay stay on it instead of reaching the page.
                .pointerInput(Unit) { detectTapGestures { } },
        ) {
            LightTopBar(
                leftButton = LightBarButton.LightIcon(icon = LightIcons.BACK, onClick = { goBack() }),
                center = LightTopBarCenter.Text(title),
            )
            LightText(
                text = "Page ${state.shownPageNumber + 1} of ${viewModel.pageCount}",
                variant = LightTextVariant.Detail,
                align = TextAlign.Center,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 0.5f.gridUnitsAsDp()),
            )
            if (viewModel.pageCount > 1) {
                LightTouchableProgressBar(
                    colors = colors,
                    progress = sliderFraction(state.shownPageNumber, viewModel.pageCount),
                    onValueChange = viewModel::jumpToFraction,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 1.5f.gridUnitsAsDp()),
                )
            }
            ModeBar(current = state.mode, onSelect = viewModel::setMode)
            HairlineDivider()
            SettingsScroll(state, Modifier.weight(1f, fill = false))
        }
    }

    /**
     * The mode's settings in a scroll view. A scroll view fills all the height it is given, so
     * it is held to its rows' own height (measured once they're laid out): when they all fit,
     * the overlay ends right under them.
     */
    @Composable
    private fun SettingsScroll(state: ComicViewState, modifier: Modifier) {
        val density = LocalDensity.current
        var rowsHeight by remember { mutableStateOf<Dp?>(null) }
        val heightLimit = rowsHeight?.let { Modifier.heightIn(max = it) } ?: Modifier
        LightScrollView(modifier = modifier.fillMaxWidth().then(heightLimit)) {
            Column(modifier = Modifier.fillMaxWidth().onSizeChanged { rowsHeight = with(density) { it.height.toDp() } }) {
                ModeSettings(state)
            }
        }
    }

    /**
     * "This page" first (in Panels its panels on or off; whether it's a spread), then the
     * series' own settings (the mode's: panel margin in Panels, Rotate spreads in Full page;
     * then Reading direction and Spreads), then those for every comic (Panel transition, Crop
     * margins, Auto-advance) and Clean up scans (per folder).
     */
    @Composable
    private fun ModeSettings(state: ComicViewState) {
        val settings = state.settings
        SectionLabel("This page")
        if (state.mode == ComicReadingMode.PANELS) {
            OnOffRow(
                label = "Panels on this page",
                isOn = !viewModel.pageShownWhole(state),
                onClick = viewModel::togglePageWhole,
            )
            HairlineDivider()
        }
        OnOffRow(
            label = "Two-page spread",
            isOn = state.pageIsSpread,
            onClick = viewModel::togglePageSpread,
        )
        HairlineDivider()
        SectionLabel("This series")
        if (state.mode == ComicReadingMode.PANELS) {
            StepperRow(
                label = "Panel margin",
                value = settings.margin.label,
                onPrevious = settings.margin.previous?.let { { viewModel.setPanelMargin(it) } },
                onNext = settings.margin.next?.let { { viewModel.setPanelMargin(it) } },
                previousSymbol = "‹",
                nextSymbol = "›",
            )
        } else {
            OnOffRow(
                label = "Rotate spreads",
                isOn = settings.rotateSpreads,
                onClick = { viewModel.setRotateSpreads(!settings.rotateSpreads) },
            )
        }
        HairlineDivider()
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
        SectionLabel("All comics")
        if (state.mode == ComicReadingMode.PANELS) {
            StepperRow(
                label = "Panel transition",
                value = settings.transition.label,
                onPrevious = settings.transition.previous?.let { { viewModel.setPanelTransition(it) } },
                onNext = settings.transition.next?.let { { viewModel.setPanelTransition(it) } },
                previousSymbol = "‹",
                nextSymbol = "›",
            )
            HairlineDivider()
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
        }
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
        HairlineDivider()
    }

    /**
     * Past the last page, in the theme's colors: the comic's title, "Finished", and what comes
     * next in its folder. LAST PAGE goes back to the page; NEXT IN FOLDER opens the next comic
     * or note in place of this one; back leaves the comic.
     */
    @Composable
    private fun EndCard(state: ComicViewState) {
        val colors = LightThemeTokens.colors
        val next = state.next
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.background)
                // Taps on the card stay on it instead of reaching the page.
                .pointerInput(Unit) { detectTapGestures { } },
        ) {
            LightTopBar(
                leftButton = LightBarButton.LightIcon(icon = LightIcons.BACK, onClick = { goBack() }),
                center = LightTopBarCenter.Text("Finished"),
            )
            Column(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .padding(horizontal = 1.5f.gridUnitsAsDp()),
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                LightText(text = title, variant = LightTextVariant.Subheading, align = TextAlign.Center)
                LightText(
                    text = "Finished",
                    variant = LightTextVariant.Copy,
                    align = TextAlign.Center,
                    color = LocalReaderAccent.current,
                    modifier = Modifier.padding(top = 0.5f.gridUnitsAsDp(), bottom = 2f.gridUnitsAsDp()),
                )
                NextInFolderText(state)
            }
            LightBottomBar(
                items = listOfNotNull(
                    LightBarButton.Text(text = "LAST PAGE", onClick = viewModel::leaveEnd),
                    next?.let { LightBarButton.Text(text = "NEXT IN FOLDER", onClick = { goBack(it) }) },
                ),
            )
        }
    }

    private fun openAddToList() {
        viewModel.hideOverlay()
        navigateTo(screenFactory = { AddToListScreen(it, slug) })
    }

    private fun openDetails() {
        viewModel.hideOverlay()
        navigateTo(
            screenFactory = { ComicDetailsScreen(it, meta, title) },
            resultCallback = { removed -> if (removed) goBack() }, // the comic is gone: back to where it was opened
        )
    }
}

/**
 * FULL PAGE and PANELS under the slider. The one in use is underlined (as the Library's
 * BOOKS / COMICS bar), so it reads without color; tapping the other switches to it.
 */
@Composable
private fun ModeBar(current: ComicReadingMode, onSelect: (ComicReadingMode) -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(MODE_BAR_GRID_UNITS.gridUnitsAsDp()),
    ) {
        for (mode in ComicReadingMode.entries) {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxSize()
                    .lightClickable { onSelect(mode) },
                contentAlignment = Alignment.Center,
            ) {
                LightText(text = modeLabel(mode), variant = LightTextVariant.Button, underline = mode == current)
            }
        }
    }
}

private fun modeLabel(mode: ComicReadingMode): String = when (mode) {
    ComicReadingMode.FULL_PAGE -> "FULL PAGE"
    ComicReadingMode.PANELS -> "PANELS"
}

private const val MODE_BAR_GRID_UNITS = 4f

/** A small, lighter heading over a group of the overlay's settings ("This page", "This series", "All comics"). */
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

/** "Next in folder" and its title, "Last in this folder.", or "Preparing…" while it's looked for. */
@Composable
private fun NextInFolderText(state: ComicViewState) {
    val next = state.next
    when {
        !state.nextKnown -> LightText(text = "Preparing…", variant = LightTextVariant.Detail, lighten = true)
        next == null -> LightText(text = "Last in this folder.", variant = LightTextVariant.Detail, lighten = true)
        else -> {
            LightText(text = "Next in folder", variant = LightTextVariant.Detail, lighten = true)
            LightText(
                text = if (next is NextInFolder.Note) next.title + " (note)" else next.title,
                variant = LightTextVariant.Copy,
                align = TextAlign.Center,
            )
        }
    }
}

/** The zoom last drawn, and on which page cropped and laid out how: where the next animated move starts from. */
private class DrawnZoom {
    var pageIndex = -1
    var layout = PageLayout.WHOLE
    var crop: PixelRect? = null
    var zoom = PageZoom()

    /** Hide rest of page's box as last drawn (screen pixels); null when nothing was hidden. */
    var hidden: ScreenBox? = null

    private fun samePage(page: Int, picture: ComicPagePicture?) = page == pageIndex && picture?.layout == layout && picture.crop == crop

    /** The last drawn zoom, if it was of [picture]'s page cropped and laid out the same; else the page fitted. */
    fun on(page: Int, picture: ComicPagePicture?): PageZoom = if (samePage(page, picture)) zoom else PageZoom()

    /** The box last drawn with everything outside it black, on the same terms as [on]; null = nothing hidden. */
    fun hiddenOn(page: Int, picture: ComicPagePicture?): ScreenBox? = if (samePage(page, picture)) hidden else null
}

/**
 * The page, drawn at its zoom: the fitted picture, and over it the sharp picture of the
 * zoomed-in part once it's read, both through the Clean up scans color filter. A move to a
 * panel slides there (at the Panel transition speed) from where the page was last drawn. Taps, double-taps, long presses, swipes, pinches and drags go to
 * [viewModel].
 */
@Composable
private fun ComicPage(state: ComicViewState, viewModel: ComicViewModel, modifier: Modifier) {
    val drawn = remember { DrawnZoom() }
    val start = remember(state.move) { drawn.on(state.pageIndex, state.picture) }
    val startHidden = remember(state.move) { drawn.hiddenOn(state.pageIndex, state.picture) }
    val filter = remember(state.levels, state.cleanUp) {
        cleanUpMatrix(state.levels, state.cleanUp)?.let { ColorFilter.colorMatrix(ColorMatrix(it)) }
    }
    val duration = state.move.durationMs
    val progress = remember(state.move) { Animatable(if (duration > 0) 0f else 1f) }
    LaunchedEffect(state.move) {
        if (duration > 0) progress.animateTo(1f, tween(duration, easing = FastOutSlowInEasing))
    }
    Canvas(
        modifier = modifier
            .onSizeChanged { viewModel.setScreenSize(it.width, it.height) }
            .pointerInput(Unit) {
                detectDragsAndPinches(
                    onTransform = { centroid, pan, zoom -> viewModel.transform(centroid.x, centroid.y, pan.x, pan.y, zoom) },
                    onSwipe = viewModel::swipe,
                )
            }
            .pointerInput(Unit) {
                detectTapGestures(
                    onDoubleTap = { spot -> viewModel.doubleTap(spot.x, spot.y)?.let { ScreenMessage.show(modeMessage(it)) } },
                    onLongPress = { viewModel.showOverlay() },
                    onTap = { viewModel.tap(it.x, it.y) },
                )
            },
    ) {
        val picture = state.picture ?: return@Canvas
        val geometry = picture.geometry(size.width.toInt(), size.height.toInt())
        val zoom = geometry.between(start, state.zoom, progress.value)
        drawn.pageIndex = picture.pageIndex
        drawn.layout = picture.layout
        drawn.crop = picture.crop
        drawn.zoom = zoom
        drawPicture(picture, geometry, zoom, filter)
        val sharp = state.sharp?.takeIf {
            it.pageIndex == picture.pageIndex && it.layout == picture.layout && it.crop == picture.crop
        }
        if (sharp != null) drawSharpArea(sharp, geometry, zoom, filter)
        // Hide rest of page: the box slides with the page, from the one last drawn to the view's.
        val screen = ScreenBox.screen(size.width, size.height)
        val target = state.viewBox?.let { geometry.screenBoxOf(it, state.zoom) } ?: screen
        val hidden = (startHidden ?: screen).towards(target, progress.value)
        drawn.hidden = hidden.takeUnless { it.covers(size.width, size.height) }
        drawn.hidden?.let { drawOutsideBlack(it) }
    }
}

/** What the double-tap's message says: the mode now in use, in plain words. */
private fun modeMessage(mode: ComicReadingMode): String = when (mode) {
    ComicReadingMode.PANELS -> "Panels on"
    ComicReadingMode.FULL_PAGE -> "Panels off"
}

/**
 * One finger or two. Two (a pinch) zoom and move the page as they go ([onTransform]); one that
 * moves drags the page as it goes too (only a zoomed page or a wide spread moves), and when it
 * lifts, its whole move goes to [onSwipe] ([ComicViewModel.swipe] decides whether that turns).
 * A gesture that was ever a pinch is never a swipe. A finger that hasn't moved past the touch
 * slop is left to the tap detector.
 */
private suspend fun PointerInputScope.detectDragsAndPinches(
    onTransform: (centroid: Offset, pan: Offset, zoom: Float) -> Unit,
    onSwipe: (dx: Float, dy: Float) -> Unit,
) {
    awaitEachGesture {
        awaitFirstDown(requireUnconsumed = false)
        var pinched = false
        var moving = false
        var totalPan = Offset.Zero
        var totalZoom = 1f
        while (true) {
            val event = awaitPointerEvent()
            if (event.changes.any { it.isConsumed }) return@awaitEachGesture
            if (event.changes.none { it.pressed }) break
            if (event.changes.count { it.pressed } > 1) pinched = true
            val zoom = event.calculateZoom()
            val pan = event.calculatePan()
            totalPan += pan
            totalZoom *= zoom
            if (!moving) {
                val spread = abs(1 - totalZoom) * event.calculateCentroidSize(useCurrent = false)
                moving = spread > viewConfiguration.touchSlop || totalPan.getDistance() > viewConfiguration.touchSlop
            }
            if (moving) {
                if (zoom != 1f || pan != Offset.Zero) onTransform(event.calculateCentroid(useCurrent = false), pan, zoom)
                event.changes.forEach { if (it.positionChanged()) it.consume() }
            }
        }
        if (moving && !pinched) onSwipe(totalPan.x, totalPan.y)
    }
}

/** Everything outside [box] black, so only the view shows (the viewer's background is black too). */
private fun DrawScope.drawOutsideBlack(box: ScreenBox) {
    clipRect(box.left, box.top, box.right, box.bottom, clipOp = ClipOp.Difference) {
        drawRect(Color.Black)
    }
}

private fun DrawScope.drawPicture(picture: ComicPagePicture, geometry: PageGeometry, zoom: PageZoom, filter: ColorFilter?) {
    drawImage(
        image = picture.image,
        dstOffset = IntOffset(geometry.pageLeft(zoom).roundToInt(), geometry.pageTop(zoom).roundToInt()),
        dstSize = IntSize(geometry.shownWidth(zoom).roundToInt(), geometry.shownHeight(zoom).roundToInt()),
        colorFilter = filter,
        filterQuality = FilterQuality.Medium,
    )
}

private fun DrawScope.drawSharpArea(sharp: SharpArea, geometry: PageGeometry, zoom: PageZoom, filter: ColorFilter?) {
    val scale = geometry.scale(zoom)
    val left = geometry.pageLeft(zoom) + sharp.region.left * scale
    val top = geometry.pageTop(zoom) + sharp.region.top * scale
    drawImage(
        image = sharp.image,
        dstOffset = IntOffset(left.roundToInt(), top.roundToInt()),
        dstSize = IntSize((sharp.region.width * scale).roundToInt(), (sharp.region.height * scale).roundToInt()),
        colorFilter = filter,
        filterQuality = FilterQuality.Medium,
    )
}

/** "Preparing…" when a page is slow to read, or a note when it can't be read. */
@Composable
private fun BoxScope.PageMessage(state: ComicViewState) {
    val message = when {
        state.picture != null -> return
        state.failed -> "Can't show this page."
        state.preparing -> "Preparing…"
        else -> return
    }
    LightText(
        text = message,
        variant = LightTextVariant.Copy,
        align = TextAlign.Center,
        color = PAGE_MESSAGE_COLOR,
        modifier = Modifier.align(Alignment.Center),
    )
}
