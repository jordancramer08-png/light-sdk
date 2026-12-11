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
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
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
import androidx.compose.ui.text.style.TextOverflow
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
import com.thelightphone.sdk.ui.LightIcon
import com.thelightphone.sdk.ui.LightIcons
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
 * right) to go back, the middle for the overlay (a top bar with back, the title, the mode button
 * and ⋯ for the settings screen; a bottom panel with PAGES for the page grid, the slider,
 * previous comic, "12 / 30" and next comic); a long press shows the overlay too. A double-tap switches Full page ↔ Panels with a short message, into the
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
     * The overlay floats over the page: a slim top bar (back, the title, the mode button, ⋯ for
     * the settings) and a bottom panel (PAGES and the page slider; previous comic, "12 / 30", next comic).
     * The space between the two takes nothing itself, so a tap there reaches the page (which
     * hides the overlay).
     */
    @Composable
    private fun Overlay(state: ComicViewState) {
        Column(
            modifier = Modifier.fillMaxSize(),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            OverlayTopBar(state)
            OverlayBottomPanel(state)
        }
    }

    /**
     * Back, the comic's title, the mode button and ⋯. The SDK's top bar has room for one button
     * on the right, so this one is built from the same pieces: its height, padding and icon size.
     * The mode button names the mode in use (PANELS or FULL PAGE) in words; tapping it switches.
     */
    @Composable
    private fun OverlayTopBar(state: ComicViewState) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(TOP_BAR_GRID_UNITS.gridUnitsAsDp())
                .background(LightThemeTokens.colors.background)
                // Taps on the bar stay on it instead of reaching the page.
                .pointerInput(Unit) { detectTapGestures { } }
                .padding(horizontal = 1f.gridUnitsAsDp()),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            LightIcon(
                icon = LightIcons.BACK,
                size = BAR_ICON_GRID_UNITS,
                modifier = Modifier.lightClickable { goBack() },
            )
            LightText(
                text = title,
                variant = LightTextVariant.Fine,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .weight(1f)
                    .padding(horizontal = 1f.gridUnitsAsDp()),
            )
            LightText(
                text = modeButtonLabel(state.mode),
                variant = LightTextVariant.Fine,
                maxLines = 1,
                modifier = Modifier
                    .lightClickable(onClick = viewModel::switchMode)
                    .padding(horizontal = 0.75f.gridUnitsAsDp(), vertical = 0.75f.gridUnitsAsDp()),
            )
            LightIcon(
                icon = LightIcons.ELLIPSES,
                size = BAR_ICON_GRID_UNITS,
                modifier = Modifier
                    .padding(start = 0.5f.gridUnitsAsDp())
                    .lightClickable(onClick = ::openSettings),
            )
        }
    }

    /**
     * PAGES (opens the page grid) and the page slider beside it (neither drawn for a one-page
     * comic), then the previous comic button, "12 / 30" and the next comic button. A button is left out while there's nothing that way (or it's
     * still being looked for), so its absence says so, never a lighter tone alone. They open the
     * comic or note before or after this one in its folder, in this one's place.
     */
    @Composable
    private fun OverlayBottomPanel(state: ComicViewState) {
        val colors = LightThemeTokens.colors
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.background)
                // Taps on the panel stay on it instead of reaching the page.
                .pointerInput(Unit) { detectTapGestures { } },
        ) {
            if (showsPagesButton(viewModel.pageCount)) {
                // PAGES (the page grid) at the left, the slider beside it: the bottom bar has no room left.
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 0.5f.gridUnitsAsDp(), end = 1.5f.gridUnitsAsDp())
                        .padding(top = 0.5f.gridUnitsAsDp()),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    LightText(
                        text = "PAGES",
                        variant = LightTextVariant.Fine,
                        maxLines = 1,
                        modifier = Modifier
                            .lightClickable { openPageGrid(state) }
                            .padding(horizontal = 0.75f.gridUnitsAsDp(), vertical = 0.75f.gridUnitsAsDp()),
                    )
                    LightTouchableProgressBar(
                        colors = colors,
                        progress = sliderFraction(state.shownPageNumber, viewModel.pageCount),
                        onValueChange = viewModel::jumpToFraction,
                        modifier = Modifier
                            .weight(1f)
                            .padding(start = 0.5f.gridUnitsAsDp()),
                    )
                }
            }
            LightBottomBar(
                items = listOf(
                    state.previous?.let { LightBarButton.LightIcon(icon = LightIcons.REWIND, onClick = { goBack(it) }) },
                    LightBarButton.Text(text = pageOfText(state.shownPageNumber, viewModel.pageCount), onClick = null),
                    state.next?.let { LightBarButton.LightIcon(icon = LightIcons.FAST_FORWARD, onClick = { goBack(it) }) },
                ),
                topPadding = 0.5f.gridUnitsAsDp(),
            )
        }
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

    /**
     * PAGES: the page grid, marking the page shown now. The page picked there opens as a slider
     * jump does (and the place is saved); back from the grid leaves the comic where it was.
     */
    private fun openPageGrid(state: ComicViewState) {
        viewModel.hideOverlay()
        navigateTo(
            screenFactory = { PageGridScreen(it, meta, state.pageIndex) },
            resultCallback = { page -> viewModel.jumpToPage(page) },
        )
    }

    /** ⋯: the comic's settings, with ADD TO LIST and DETAILS. Removed from there, the comic closes too. */
    private fun openSettings() {
        viewModel.hideOverlay()
        navigateTo(
            screenFactory = { ComicSettingsScreen(it, viewModel, meta, title) },
            resultCallback = { removed -> if (removed) goBack() }, // the comic is gone: back to where it was opened
        )
    }
}

/** The overlay's top bar is as tall as the SDK's, its icons the size of the SDK's bar icons. */
private const val TOP_BAR_GRID_UNITS = 3f
private const val BAR_ICON_GRID_UNITS = 2f

/** "Next in folder" and its title, "Last in this folder.", or "Preparing…" while it's looked for. */
@Composable
private fun NextInFolderText(state: ComicViewState) {
    val next = state.next
    when {
        !state.neighboursKnown -> LightText(text = "Preparing…", variant = LightTextVariant.Detail, lighten = true)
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
