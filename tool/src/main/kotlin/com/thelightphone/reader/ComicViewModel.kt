package com.thelightphone.reader

import android.graphics.Bitmap
import android.graphics.BitmapRegionDecoder
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.lifecycle.viewModelScope
import com.thelightphone.reader.comics.CleanUp
import com.thelightphone.reader.comics.ComicFolderItem
import com.thelightphone.reader.comics.ComicItemKind
import com.thelightphone.reader.comics.ComicReadingMode
import com.thelightphone.reader.comics.ComicViewSettings
import com.thelightphone.reader.comics.OpenComic
import com.thelightphone.reader.comics.PageGeometry
import com.thelightphone.reader.comics.PageLevels
import com.thelightphone.reader.comics.PageOverrides
import com.thelightphone.reader.comics.ReadingDirection
import com.thelightphone.reader.comics.SpreadSetting
import com.thelightphone.reader.comics.isSpreadPage
import com.thelightphone.reader.comics.orderPanels
import com.thelightphone.reader.comics.pagesAhead
import com.thelightphone.reader.comics.PageLayout
import com.thelightphone.reader.comics.PageTap
import com.thelightphone.reader.comics.PageZoom
import com.thelightphone.reader.comics.PanelMargin
import com.thelightphone.reader.comics.PanelStep
import com.thelightphone.reader.comics.PHONE_SCREEN_HEIGHT
import com.thelightphone.reader.comics.PHONE_SCREEN_WIDTH
import com.thelightphone.reader.comics.PlannedPanel
import com.thelightphone.reader.comics.planViews
import com.thelightphone.reader.comics.PixelRect
import com.thelightphone.reader.comics.WHOLE_PAGE
import com.thelightphone.reader.comics.comicSlug
import com.thelightphone.reader.comics.cropWithinPage
import com.thelightphone.reader.comics.enteringStep
import com.thelightphone.reader.comics.firstViewStep
import com.thelightphone.reader.comics.movedBy
import com.thelightphone.reader.comics.nextPanelSpot
import com.thelightphone.reader.comics.openingPageIndex
import com.thelightphone.reader.comics.openingStep
import com.thelightphone.reader.comics.pageSteps
import com.thelightphone.reader.comics.pageLayout
import com.thelightphone.reader.comics.pageSwipe
import com.thelightphone.reader.comics.pageTap
import com.thelightphone.reader.comics.pagesToKeep
import com.thelightphone.reader.comics.panelStep
import com.thelightphone.reader.comics.panelZoom
import com.thelightphone.reader.comics.parentPath
import com.thelightphone.reader.comics.rotatedRegionInPage
import com.thelightphone.reader.comics.rotatedSpotInPage
import com.thelightphone.reader.comics.savedStepNumber
import com.thelightphone.reader.comics.sliderPage
import com.thelightphone.reader.comics.stepAt
import com.thelightphone.reader.comics.within
import com.thelightphone.reader.data.ComicCleanUpPreference
import com.thelightphone.reader.data.ComicMeta
import com.thelightphone.reader.data.ComicPageOverridePreference
import com.thelightphone.reader.data.ComicPageImages
import com.thelightphone.reader.data.ComicPositionRepository
import com.thelightphone.reader.data.ComicReadingModePreference
import com.thelightphone.reader.data.ComicStore
import com.thelightphone.reader.data.ComicViewSettingsPreference
import com.thelightphone.reader.data.DatabaseQueue
import com.thelightphone.reader.data.PagePanels
import com.thelightphone.reader.data.ReadingStatusRepository
import com.thelightphone.sdk.LightViewModel
import com.thelightphone.sdk.SimpleLightScreen
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * A page's picture fitted to the screen, ready to draw, laid out as [layout] says (already
 * turned for [PageLayout.ROTATED]). [pageWidth] × [pageHeight] is the page's full size; only
 * its [crop] (page pixels; the whole page when nothing is cropped) is in the picture, and the
 * viewer's zoom, panels and sharp pieces all work in the crop's own pixels.
 */
class ComicPagePicture(
    val pageIndex: Int,
    val image: ImageBitmap,
    val pageWidth: Int,
    val pageHeight: Int,
    val crop: PixelRect,
    val layout: PageLayout,
) {
    private val turned: Boolean get() = layout == PageLayout.ROTATED

    /** The cropped page's full size the way it's shown (a turned page is as tall as the crop is wide). */
    val shownWidth: Int get() = if (turned) crop.height else crop.width
    val shownHeight: Int get() = if (turned) crop.width else crop.height

    fun geometry(screenWidth: Int, screenHeight: Int): PageGeometry =
        PageGeometry(shownWidth, shownHeight, screenWidth, screenHeight, fitHeight = layout == PageLayout.FIT_HEIGHT)
}

/**
 * A sharp picture of the zoomed-in part of a page: [region] in the pixels of the page's [crop]
 * as shown (turned, for [PageLayout.ROTATED]).
 */
class SharpArea(val pageIndex: Int, val layout: PageLayout, val crop: PixelRect, val region: PixelRect, val sampleSize: Int, val image: ImageBitmap)

/**
 * One change of zoom, for the screen: it slides there over [durationMs] (0 = it jumps).
 * Each has a new [id], so the screen knows a new one started.
 */
data class ZoomMove(val id: Int, val durationMs: Int)

data class ComicViewState(
    /** The page shown (0-based); -1 until the saved page has been read. */
    val pageIndex: Int = -1,
    /** Null while the page is being read. */
    val picture: ComicPagePicture? = null,
    /** The page took long to read: "Preparing…". */
    val preparing: Boolean = false,
    /** The page's picture couldn't be read. */
    val failed: Boolean = false,
    val zoom: PageZoom = PageZoom(),
    val move: ZoomMove = ZoomMove(0, durationMs = 0),
    val sharp: SharpArea? = null,
    val overlayShown: Boolean = false,
    val mode: ComicReadingMode = ComicReadingMode.DEFAULT,
    val settings: ComicViewSettings = ComicViewSettings(),
    /** In Panels mode, the view shown (0-based); -1 while the page is shown whole. */
    val panel: Int = -1,
    /**
     * Hide rest of page: the view shown (in the shown page's pixels), outside which everything
     * is drawn black. Null when nothing is hidden. It changes with [zoom], so the two move together.
     */
    val viewBox: PixelRect? = null,
    /** While the slider is being dragged, the page it points at (0-based); the page itself follows once it rests. */
    val sliderPage: Int? = null,
    /** The reader went on past the last page: the end card ("Finished", Next in folder). */
    val ended: Boolean = false,
    /** What "Next in folder" and the overlay's next button open; null when there's nothing after this comic (or not looked for yet). */
    val next: NextInFolder? = null,
    /** What the overlay's previous button opens; null when there's nothing before this comic (or not looked for yet). */
    val previous: NextInFolder? = null,
    /** True once [next] and [previous] have been looked for. */
    val neighboursKnown: Boolean = false,
    /** The page shown's levels, for Clean up scans; null until it's been looked at (or if it couldn't be). */
    val levels: PageLevels? = null,
    /** Clean up scans for this comic's folder. */
    val cleanUp: CleanUp = CleanUp.DEFAULT,
    /** What the reader set by hand on this comic's pages (spread or not, shown whole). */
    val overrides: PageOverrides = PageOverrides(),
    /** The page shown counts as a spread (by its shape and the settings, or set by hand). */
    val pageIsSpread: Boolean = false,
    /** Auto-advance found the next comic: the screen hands it to the opener. */
    val advanceTo: NextInFolder? = null,
    /** The pages were cleaned up on the PC: the phone's Clean up scans has nothing to do. */
    val cleanedOnPc: Boolean = false,
) {
    val isReady: Boolean get() = pageIndex >= 0

    /** The page number the overlay shows (0-based): where the slider points while it's dragged. */
    val shownPageNumber: Int get() = sliderPage ?: pageIndex
}

/**
 * The step a page opens on once its panels are known: [pick] turns the page's steps
 * ([pageSteps]) into the step. Until then [saved] (1-based, 0 = whole page) is what's saved as the place.
 */
private class PanelEntry(val saved: Int, val pick: (List<Int>) -> Int)

/** Which sharp picture is being (or was) read ahead: this part of this page's crop, at this detail. */
private data class AheadKey(val pageIndex: Int, val crop: PixelRect, val region: PixelRect, val sampleSize: Int)

/**
 * The comic viewer (CLAUDE.md 12). Pages are read from the CBZ, kept open while the comic is,
 * one at a time off the main thread. In memory: the page shown and the next one in the
 * reading direction, each fitted to the screen, and while zoomed one sharp picture of the
 * part on screen. In Panels mode a page's panels are looked for off the main thread too, the
 * next page's ahead of time, and each tap moves the zoom to the next panel; the sharp picture
 * of where the next tap lands is read ahead as well. Each page is looked at once (its blank
 * border to crop, its levels for clean-up, its panels) before its picture is read, whenever
 * Crop margins, Clean up scans or Panels mode needs it. Work for a page the reader has left
 * (or skipped past with the slider) is dropped. The place (page and panel) is saved on every
 * move and saved before leaving (waiting for it). Going on past the last page shows the end
 * card, which offers the next comic or note in the folder; back hands that to the opener.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class ComicViewModel(
    private val meta: ComicMeta,
    private val comicStore: ComicStore,
    private val positionRepository: ComicPositionRepository,
    private val statusRepository: ReadingStatusRepository,
    private val modePreference: ComicReadingModePreference,
    private val settingsPreference: ComicViewSettingsPreference,
    private val cleanUpPreference: ComicCleanUpPreference,
    private val pageOverridePreference: ComicPageOverridePreference,
) : LightViewModel<NextInFolder>() {

    private val slug = comicSlug(meta.path)
    private val folder = parentPath(meta.path)
    private val comic = OpenComic(comicStore.comicFile(meta.path))
    private val pages = meta.pages
    val pageCount: Int = pages.size

    private val _state = MutableStateFlow(ComicViewState())
    val state: StateFlow<ComicViewState> = _state.asStateFlow()

    /** Pages are read one at a time, so two big pictures are never being decoded at once. */
    private val decodeDispatcher = Dispatchers.IO.limitedParallelism(1)

    /** Pages are looked at (crop, levels, panels) one at a time, beside the picture being read. */
    private val panelDispatcher = Dispatchers.IO.limitedParallelism(1)

    /** Fitted pictures kept: the page shown and its neighbour (main thread only). */
    private val pictures = mutableMapOf<Int, ComicPagePicture>()

    /** Each page once looked at (panels, crop, levels); null when the page couldn't be read (main thread only). */
    private val analyses = mutableMapOf<Int, PagePanels?>()

    /** Pages being looked at now or queued, so two waits for one page share the work (main thread only). */
    private val analysisJobs = mutableMapOf<Int, Deferred<PagePanels?>>()

    /** Set while the page shown waits for its panels, to open on the right one. */
    private var pendingEntry: PanelEntry? = null

    /** In Panels mode, which of the page's steps ([stepsOf]) is shown. */
    private var step = 0

    /** +1 after going forward, -1 after going back: which neighbour to read ahead. */
    private var direction = 1
    private var screenWidth = 0
    private var screenHeight = 0
    private var moveCount = 0
    private var loadJob: Job? = null
    private var sharpJob: Job? = null
    private var panelJob: Job? = null
    private var sliderJob: Job? = null
    private var neighboursJob: Job? = null

    /** Panels mode: the sharp picture of where the next tap lands, read ahead (main thread only). */
    private var aheadSharp: SharpArea? = null
    private var aheadKey: AheadKey? = null
    private var aheadJob: Job? = null

    // Only touched on decodeDispatcher: the pages open for sharp pieces (the one shown and the next).
    private val regionDecoders = mutableMapOf<Int, BitmapRegionDecoder?>()

    init {
        // Opening a comic makes it Reading (unless it's already Reading or Finished).
        DatabaseQueue.write { statusRepository.markOpened(slug) }
        viewModelScope.launch {
            val mode = modePreference.load(folder)
            val settings = settingsPreference.load(folder)
            val cleanUp = cleanUpPreference.load(folder)
            val overrides = pageOverridePreference.load(meta.path)
            val cleanedOnPc = withContext(Dispatchers.IO) { comicStore.pcPanels(meta)?.cleaned == true }
            val saved = DatabaseQueue.read { positionRepository.get(slug) }
            _state.update { it.copy(mode = mode, settings = settings, cleanUp = cleanUp, overrides = overrides, cleanedOnPc = cleanedOnPc) }
            val entry = PanelEntry(saved?.panel ?: 0) { steps -> openingStep(saved?.panel, steps) }
            showPage(openingPageIndex(saved?.page, pageCount), movedByReader = false, entry)
        }
    }

    // --- from the screen -------------------------------------------------------------

    /** The page area's size in pixels; pictures are read to fit it. */
    fun setScreenSize(width: Int, height: Int) {
        if (width <= 0 || height <= 0 || (width == screenWidth && height == screenHeight)) return
        screenWidth = width
        screenHeight = height
        pictures.clear()
        forgetAhead()
        val current = _state.value
        if (current.pageIndex < 0) return
        _state.update { it.copy(picture = null, zoom = PageZoom(), move = nextMove(animated = false), sharp = null, viewBox = null) }
        if (current.panel >= 0) showStep(step, animated = false)
        loadPictures(current.pageIndex)
    }

    /**
     * A single tap: the left column back, the right column on, the middle column the overlay
     * ([pageTap]). With the overlay up, a side tap hides it and still turns; a middle tap hides it.
     */
    fun tap(x: Float, y: Float) {
        val current = _state.value
        if (!current.isReady || screenWidth == 0 || current.ended) return
        val panels = current.mode == ComicReadingMode.PANELS
        // In Panels mode the page is always zoomed onto a view; taps still move on.
        val zoomed = !panels && current.zoom.isZoomed
        val action = pageTap(x, screenWidth, zoomed, rightToLeft = current.settings.direction.isRightToLeft)
        if (current.overlayShown) {
            hideOverlay()
            if (action == PageTap.TOGGLE_OVERLAY) return
        }
        if (action == PageTap.TOGGLE_OVERLAY) showOverlay() else turn(action)
    }

    /**
     * A finger moved ([dx], [dy]) and lifted, without a pinch: sideways it steps like a side tap
     * ([pageSwipe]). In Full page mode a zoomed page (or a spread wider than the screen) was
     * being dragged instead, so it doesn't turn.
     */
    fun swipe(dx: Float, dy: Float) {
        val current = _state.value
        if (!current.isReady || screenWidth == 0 || current.ended) return
        if (current.mode == ComicReadingMode.FULL_PAGE) {
            val geometry = geometry() ?: return
            if (current.zoom.isZoomed || geometry.pansSideways(current.zoom)) return
        }
        val action = pageSwipe(dx, dy, screenWidth, rightToLeft = current.settings.direction.isRightToLeft)
        if (action == PageTap.NOTHING) return
        hideOverlay()
        turn(action)
    }

    /** Back or on one step: a view in Panels mode, a page in Full page mode. */
    private fun turn(action: PageTap) {
        val panels = _state.value.mode == ComicReadingMode.PANELS
        when (action) {
            PageTap.PREVIOUS -> if (panels) panelTap(forward = false) else goToPage(_state.value.pageIndex - 1)
            PageTap.NEXT -> if (panels) panelTap(forward = true) else goOn()
            else -> Unit
        }
    }

    /** A long press, or a middle tap: the overlay. Its previous / next comic buttons are looked for the first time. */
    fun showOverlay() {
        val current = _state.value
        if (!current.isReady || current.ended) return
        _state.update { it.copy(overlayShown = true) }
        findNeighbours()
    }

    fun hideOverlay() {
        _state.update { it.copy(overlayShown = false) }
    }

    /**
     * A double-tap: Full page ↔ Panels. Into Panels it opens the view under the finger
     * ([stepAt]). Returns the mode now in use when it changed (for the screen's message), else null.
     */
    fun doubleTap(x: Float, y: Float): ComicReadingMode? {
        val current = _state.value
        if (!current.isReady || current.ended) return null
        hideOverlay()
        if (current.mode == ComicReadingMode.PANELS) {
            changeMode(ComicReadingMode.FULL_PAGE)
        } else {
            val spot = spotInCrop(x, y)
            val index = current.pageIndex
            val pick: (List<Int>) -> Int = { steps ->
                if (spot == null) firstViewStep(steps) else stepAt(steps, viewsInCrop(index), spot.first, spot.second)
            }
            changeMode(ComicReadingMode.PANELS, pick)
        }
        return _state.value.mode.takeIf { it != current.mode }
    }

    /** Where the screen spot ([x], [y]) is on the page shown, in its crop's pixels; null while the page is being read. */
    private fun spotInCrop(x: Float, y: Float): Pair<Float, Float>? {
        val picture = _state.value.picture ?: return null
        val geometry = geometry() ?: return null
        val (shownX, shownY) = geometry.pictureSpot(_state.value.zoom, x, y)
        return if (picture.layout == PageLayout.ROTATED) rotatedSpotInPage(shownX, shownY, picture.crop.width) else shownX to shownY
    }

    /** Page [index]'s views in its crop's pixels (as [showPanel] frames them); empty until its panels are known. */
    private fun viewsInCrop(index: Int): List<PixelRect> {
        val found = analyses[index] ?: return emptyList()
        val crop = cropFor(index, found.pageWidth, found.pageHeight)
        return panelsOf(index).map { it.within(crop) }
    }

    /** A pinch or drag: zoom by [factor] around ([focusX], [focusY]) and move by ([dx], [dy]). Full page mode only. */
    fun transform(focusX: Float, focusY: Float, dx: Float, dy: Float, factor: Float) {
        if (_state.value.mode == ComicReadingMode.PANELS || _state.value.ended) return
        val geometry = geometry() ?: return
        val zoomed = geometry.zoomBy(_state.value.zoom, factor, focusX, focusY)
        setZoom(geometry.panBy(zoomed, dx, dy))
    }

    /** From the overlay's mode button: Full page ↔ Panels (into Panels, the page's first view). Remembered for the series. */
    fun switchMode() = changeMode(otherMode(_state.value.mode))

    /**
     * Switches mode. Into Panels it opens on the step [pick] chooses from the page's steps once
     * its panels are known: by default the page's first view (never a whole-page step).
     */
    private fun changeMode(mode: ComicReadingMode, pick: (List<Int>) -> Int = ::firstViewStep) {
        val current = _state.value
        if (mode == current.mode || !current.isReady || current.ended) return
        _state.update { it.copy(mode = mode) }
        viewModelScope.launch { modePreference.save(folder, mode) }
        // A spread is laid out differently in each mode: its picture is read again.
        relayoutPictures()
        if (mode == ComicReadingMode.FULL_PAGE) {
            pendingEntry = null
            if (!needsAnalysis()) panelJob?.cancel()
            forgetAhead()
            _state.update { it.copy(panel = -1) }
            moveZoom(startZoom() ?: PageZoom(), animated = true)
            savePosition()
        } else {
            pendingEntry = PanelEntry(saved = 0, pick)
            savePosition()
            if (current.pageIndex in analyses) enterPanels(animated = true) else lookForPanels(current.pageIndex)
        }
    }

    /**
     * From the overlay's slider: [fraction] 0 is the first page, 1 the last. The page number
     * follows the finger at once; the page itself opens (on its first panel) once the finger
     * rests, so pages dragged past are never read.
     */
    fun jumpToFraction(fraction: Float) {
        val target = sliderPage(fraction, pageCount)
        _state.update { it.copy(sliderPage = target) }
        sliderJob?.cancel()
        sliderJob = viewModelScope.launch {
            delay(SLIDER_REST_MS)
            _state.update { it.copy(sliderPage = null) }
            goToPage(target) { steps -> enteringStep(steps.size, forward = true) }
        }
    }

    /**
     * From the page grid: opens page [index] (0-based) on its first step, as the slider does once
     * the finger rests, and saves the place. The page shown already just stays.
     */
    fun jumpToPage(index: Int) {
        sliderJob?.cancel()
        _state.update { it.copy(sliderPage = null) }
        goToPage(index) { steps -> enteringStep(steps.size, forward = true) }
    }

    fun setPanelMargin(margin: PanelMargin) = changeSettings(_state.value.settings.copy(margin = margin), marginPicked = true)

    fun setRotateSpreads(rotate: Boolean) = changeSettings(_state.value.settings.copy(rotateSpreads = rotate))

    fun setCropMargins(crop: Boolean) = changeSettings(_state.value.settings.copy(cropMargins = crop))

    fun setDirection(direction: ReadingDirection) = changeSettings(_state.value.settings.copy(direction = direction))

    fun setSpreads(spreads: SpreadSetting) = changeSettings(_state.value.settings.copy(spreads = spreads))

    fun setAutoAdvance(on: Boolean) = changeSettings(_state.value.settings.copy(autoAdvance = on))

    fun setGroupSmallPanels(on: Boolean) = changeSettings(_state.value.settings.copy(groupSmallPanels = on))

    fun setHideRestOfPage(on: Boolean) = changeSettings(_state.value.settings.copy(hideRestOfPage = on))

    fun setWholePageFirst(on: Boolean) = changeSettings(_state.value.settings.copy(wholePageFirst = on))

    fun setWholePageLast(on: Boolean) = changeSettings(_state.value.settings.copy(wholePageLast = on))

    fun setCloseUps(on: Boolean) = changeSettings(_state.value.settings.copy(closeUps = on))

    fun setPageSections(on: Boolean) = changeSettings(_state.value.settings.copy(pageSections = on))

    /**
     * "This page: spread / single page": the page shown is set by hand to the other way it
     * counts now. Set back to what its shape says, the hand-set choice is dropped.
     */
    fun togglePageSpread() {
        val current = _state.value
        val crop = shownCrop(current.pageIndex) ?: return
        val page = pages[current.pageIndex]
        val wanted = !current.pageIsSpread
        val byShape = isSpreadPage(crop.width, crop.height, current.settings.spreads, pageSaysSpread = null)
        changeOverrides(current.overrides.withSpread(page, if (wanted == byShape) null else wanted))
    }

    /** Panels mode: show the page shown whole from now on (its panels were wrong), or use its panels again. */
    fun togglePageWhole() {
        val current = _state.value
        if (current.pageIndex !in pages.indices) return
        val page = pages[current.pageIndex]
        changeOverrides(current.overrides.withWhole(page, page !in current.overrides.whole))
    }

    /** True when the page shown is set to be shown whole in Panels mode. */
    fun pageShownWhole(state: ComicViewState): Boolean =
        state.pageIndex in pages.indices && pages[state.pageIndex] in state.overrides.whole

    /** Saves the hand-set pages and shows the page shown again with them. */
    private fun changeOverrides(overrides: PageOverrides) {
        _state.update { it.copy(overrides = overrides) }
        viewModelScope.launch { pageOverridePreference.save(meta.path, overrides) }
        relayoutPictures()
        restartPanels()
        updateSpreadFlag()
    }

    /** Panels mode: the panels changed order or count, so the page starts again on its first view. */
    private fun restartPanels() {
        if (_state.value.mode != ComicReadingMode.PANELS) return
        forgetAhead()
        val index = _state.value.pageIndex
        if (index !in analyses) return
        showStep(firstViewStep(stepsOf(index)), animated = true)
    }

    /** Clean up scans, remembered for this comic's folder. Drawn with a color filter, so nothing is read again. */
    fun setCleanUp(cleanUp: CleanUp) {
        if (cleanUp == _state.value.cleanUp) return
        _state.update { it.copy(cleanUp = cleanUp) }
        viewModelScope.launch { cleanUpPreference.save(folder, cleanUp) }
        // A page shown before it was looked at gets its levels now.
        if (_state.value.pageIndex !in analyses) lookForPanels(_state.value.pageIndex)
    }

    /** From the end card: back to the last page. */
    fun leaveEnd() {
        _state.update { it.copy(ended = false) }
    }

    // --- settings --------------------------------------------------------------------

    /** Saves the settings for every comic and shows their effect at once. */
    private fun changeSettings(settings: ComicViewSettings, marginPicked: Boolean = false) {
        val old = _state.value.settings
        if (settings == old) return
        _state.update { it.copy(settings = settings) }
        viewModelScope.launch { settingsPreference.save(folder, settings, marginPicked) }
        if (settings.direction != old.direction || settings.spreads != old.spreads) {
            relayoutPictures()
            restartPanels()
            updateSpreadFlag()
        }
        if (settings.cropMargins != old.cropMargins) {
            lookForPanels(_state.value.pageIndex)
            forgetAhead()
            relayoutPictures()
            // The panel shown is zoomed again in the new crop's pixels.
            if (onView()) showStep(step, animated = false) else keepPlaceInSteps()
        }
        if (settings.rotateSpreads != old.rotateSpreads) relayoutPictures()
        if (settings.groupSmallPanels != old.groupSmallPanels || settings.closeUps != old.closeUps || settings.pageSections != old.pageSections) {
            restartPanels()
        }
        if (settings.autoAdvance && !old.autoAdvance && _state.value.ended) advanceIfAsked()
        if (settings.margin != old.margin) {
            forgetAhead()
            // The view shown is zoomed again with the new margin (the views can change with it: never past the last).
            if (onView()) {
                val steps = stepsOf(_state.value.pageIndex)
                val lastView = steps.maxOrNull() ?: WHOLE_PAGE
                if (lastView >= 0) showStep(steps.indexOf(_state.value.panel.coerceAtMost(lastView)), animated = true)
            } else {
                keepPlaceInSteps()
            }
        }
        if (settings.hideRestOfPage != old.hideRestOfPage && onView()) showStep(step, animated = false)
        if (settings.wholePageFirst != old.wholePageFirst || settings.wholePageLast != old.wholePageLast) keepPlaceInSteps()
    }

    /** Panels mode, a view shown (not the whole page, not waiting for panels). */
    private fun onView(): Boolean {
        val current = _state.value
        return current.mode == ComicReadingMode.PANELS && current.panel >= 0 && current.pageIndex in analyses
    }

    /**
     * The page's steps changed (Show whole page first or last switched, or the views changed on a
     * whole page). The view shown stays; on a whole page, the first one stays first and the last
     * one last, and one that no longer exists gives way to the nearest view.
     */
    private fun keepPlaceInSteps() {
        val current = _state.value
        if (current.mode != ComicReadingMode.PANELS || current.pageIndex !in analyses) return
        val steps = stepsOf(current.pageIndex)
        if (current.panel >= 0) {
            step = steps.indexOf(current.panel).coerceAtLeast(0)
            savePosition()
        } else {
            // On a whole page: the first one stays first, the last one last.
            showStep(if (step == 0) 0 else steps.lastIndex, animated = true)
        }
    }

    /** Pictures laid out or cropped for the old mode or setting are read again. */
    private fun relayoutPictures() {
        val index = _state.value.pageIndex
        val stale = pictures.values.filter(::isStale).map { it.pageIndex }
        if (stale.isEmpty() && _state.value.picture != null) return
        pictures.keys.removeAll(stale.toSet())
        if (index in stale) {
            _state.update { it.copy(picture = null, zoom = PageZoom(), move = nextMove(animated = false), sharp = null, viewBox = null) }
        }
        loadPictures(index)
    }

    /** A spread is laid out by its cropped size (or as set by hand). */
    private fun layoutFor(index: Int, cropWidth: Int, cropHeight: Int): PageLayout =
        pageLayout(spreadFor(index, cropWidth, cropHeight), _state.value.mode, _state.value.settings.rotateSpreads)

    /** Page [index], [cropWidth] × [cropHeight] as shown, is a spread: set by hand, else by its shape and the series' Spreads. */
    private fun spreadFor(index: Int, cropWidth: Int, cropHeight: Int): Boolean {
        val current = _state.value
        return isSpreadPage(cropWidth, cropHeight, current.settings.spreads, current.overrides.spreads[pages[index]])
    }

    /** The part of page [index] shown (page pixels), once its size is known; else null. */
    private fun shownCrop(index: Int): PixelRect? {
        if (index !in pages.indices) return null
        val found = analyses[index]
        if (found != null) return cropFor(index, found.pageWidth, found.pageHeight)
        return pictures[index]?.crop
    }

    /** Keeps [ComicViewState.pageIsSpread] up to date for the overlay's "This page" row. */
    private fun updateSpreadFlag() {
        val index = _state.value.pageIndex
        val crop = shownCrop(index) ?: return
        val spread = spreadFor(index, crop.width, crop.height)
        if (spread != _state.value.pageIsSpread) _state.update { it.copy(pageIsSpread = spread) }
    }

    /**
     * Page [index]'s views (CLAUDE.md 12, "Views"): its panels in reading order for the series'
     * direction (a spread's two pages one after the other), then small neighbours grouped, long
     * panels divided, close-ups after wide panels, and a doubtful page's whole page first
     * ([planViews]); or a page's sections, top to bottom (never on the comic's first page, its
     * cover). None when it was set to be shown whole or wasn't looked at. Panels mode steps
     * through these, and the saved "panel" is the view's number.
     */
    private fun panelsOf(index: Int): List<PixelRect> {
        val found = analyses[index] ?: return emptyList()
        if (pages[index] in _state.value.overrides.whole) return emptyList()
        val settings = _state.value.settings
        if (found.sections && (index == 0 || !settings.pageSections)) return emptyList()
        val crop = cropFor(index, found.pageWidth, found.pageHeight)
        val spread = spreadFor(index, crop.width, crop.height)
        val ordered = if (found.sections) found.rects else orderPanels(found.rects, found.pageWidth, settings.direction, spread)
        val boxOf = found.panels.associateBy { it.rect }
        val planned = ordered.map { rect -> PlannedPanel(rect, boxOf[rect]?.ink, boxOf[rect]?.balloons.orEmpty().map { it.rect }) }
        // Before the page area is measured, the phone's screen stands in.
        val width = if (screenWidth > 0) screenWidth else PHONE_SCREEN_WIDTH
        val height = if (screenHeight > 0) screenHeight else PHONE_SCREEN_HEIGHT
        return planViews(
            planned, crop, width, height, settings.margin.fraction, settings.groupSmallPanels, found.doubtful,
            closeUps = settings.closeUps, rightToLeft = settings.direction.isRightToLeft, sections = found.sections,
        )
    }

    /**
     * Page [index]'s steps in Panels mode ([pageSteps]): its views, with the whole page before
     * them (Show whole page first; a doubtful page's first view already is the whole page) and
     * after them (Show whole page last; a page cut into sections always ends whole). A page with
     * no views is one step, the whole page.
     */
    private fun stepsOf(index: Int): List<Int> {
        val settings = _state.value.settings
        val found = analyses[index]
        val doubtful = found?.doubtful == true
        val sections = found?.sections == true
        return pageSteps(panelsOf(index).size, settings.wholePageFirst, settings.wholePageLast, startsWhole = doubtful, endsWhole = sections)
    }

    /** A spread opens at the edge reading starts from: the left edge going forward left to right. */
    private fun startsForward(): Boolean = (direction > 0) != _state.value.settings.direction.isRightToLeft

    /** Read before the page was looked at (and now it must be), or for another crop or layout. */
    private fun isStale(picture: ComicPagePicture): Boolean {
        if (needsAnalysis() && picture.pageIndex !in analyses) return true
        val crop = cropFor(picture.pageIndex, picture.pageWidth, picture.pageHeight)
        return picture.crop != crop || picture.layout != layoutFor(picture.pageIndex, crop.width, crop.height)
    }

    // --- looking at pages (crop, levels, panels) -----------------------------------------

    /** Pages must be looked at before they're shown: to crop them, to clean them up, or for their panels. */
    private fun needsAnalysis(): Boolean {
        val current = _state.value
        return current.mode == ComicReadingMode.PANELS || current.settings.cropMargins || current.cleanUp != CleanUp.OFF
    }

    /** The part of page [index] to show, in page pixels: its crop when Crop margins is on and it's known, else all of it. */
    private fun cropFor(index: Int, pageWidth: Int, pageHeight: Int): PixelRect {
        val crop = if (_state.value.settings.cropMargins) analyses[index]?.crop?.rect else null
        return cropWithinPage(crop, pageWidth, pageHeight)
    }

    /** Page [page] looked at: from memory, else from the cache or found now (off the main thread). Shared by everyone waiting. */
    private suspend fun analysisOf(page: Int): PagePanels? {
        if (page in analyses) return analyses[page]
        val job = analysisJobs.getOrPut(page) {
            val name = pages[page]
            viewModelScope.async { withContext(panelDispatcher) { comicStore.panels(meta, name) { comic.read(name) } } }
        }
        val found = job.await()
        if (page !in analyses) {
            analyses[page] = found
            analysisJobs.remove(page)
            if (page == _state.value.pageIndex) {
                _state.update { it.copy(levels = found?.levels?.levels) }
                updateSpreadFlag()
            }
        }
        return found
    }

    /** Stops looking at pages the reader has left behind (one already being looked at finishes). */
    private fun dropAnalysesExcept(keep: Set<Int>) {
        val dropped = analysisJobs.keys - keep
        for (page in dropped) analysisJobs.remove(page)?.cancel()
    }

    // --- panels ----------------------------------------------------------------------

    /** Panels mode: a tap on the right ([forward]) or left side. */
    private fun panelTap(forward: Boolean) {
        val current = _state.value
        // The page's panels are still being looked for: wait for them rather than skip the page.
        if (pendingEntry != null && current.pageIndex !in analyses) return
        when (val next = panelStep(forward, step, stepsOf(current.pageIndex).size)) {
            is PanelStep.ToStep -> showStep(next.step, animated = true)
            PanelStep.NextPage -> goOn()
            PanelStep.PreviousPage -> goToPage(current.pageIndex - 1)
        }
    }

    /** Shows step [target] of the page shown ([stepsOf]): a view, or the whole page, which waits for the next tap. Saves the place. */
    private fun showStep(target: Int, animated: Boolean) {
        val steps = stepsOf(_state.value.pageIndex)
        step = target.coerceIn(0, steps.lastIndex)
        val view = steps[step]
        if (view != WHOLE_PAGE) {
            showPanel(view, animated)
            return
        }
        _state.update { it.copy(panel = -1) }
        moveZoom(PageZoom(), animated)
        savePosition()
    }

    /** Zooms onto [panel] of the page shown, and saves the place. */
    private fun showPanel(panel: Int, animated: Boolean) {
        val current = _state.value
        val found = analyses[current.pageIndex] ?: return
        val rect = panelsOf(current.pageIndex).getOrNull(panel) ?: return
        _state.update { it.copy(panel = panel) }
        if (screenWidth > 0) {
            val crop = cropFor(current.pageIndex, found.pageWidth, found.pageHeight)
            val geometry = PageGeometry(crop.width, crop.height, screenWidth, screenHeight)
            val box = rect.within(crop)
            val hidden = if (current.settings.hideRestOfPage) box else null
            moveZoom(geometry.panelZoom(box, current.settings.margin.fraction), animated, hidden)
        }
        savePosition()
    }

    /** The page's panels are known: open it on the step it was waiting for (the whole page if it has no views). */
    private fun enterPanels(animated: Boolean) {
        val entry = pendingEntry ?: return
        pendingEntry = null
        val steps = stepsOf(_state.value.pageIndex)
        showStep(entry.pick(steps), animated)
    }

    /**
     * Looks at page [index] (panels, crop, levels), then at the next page in the reading
     * direction and the one before, so turning either way doesn't wait. Stops when the page changes.
     */
    private fun lookForPanels(index: Int) {
        panelJob?.cancel()
        if (!needsAnalysis() || index < 0) return
        val order = listOf(index, index + direction, index - direction, index + 2 * direction).filter { it in 0 until pageCount }
        panelJob = viewModelScope.launch {
            for (page in order) {
                analysisOf(page)
                if (page == _state.value.pageIndex) enterPanels(animated = true)
                prepareAhead()
            }
        }
    }

    // --- pages -----------------------------------------------------------------------

    /**
     * Turns to page [index]. In Panels mode it opens on the panel [pick] chooses from the
     * panel count: by default the first going forward, the last going back.
     */
    private fun goToPage(index: Int, pick: ((List<Int>) -> Int)? = null) {
        val current = _state.value.pageIndex
        if (index !in 0 until pageCount || index == current) return
        direction = if (index > current) 1 else -1
        val forward = direction > 0
        showPage(index, movedByReader = true, PanelEntry(saved = 0, pick ?: { steps -> enteringStep(steps.size, forward) }))
    }

    /** A tap forward: the next page, or after the last one the end card. */
    private fun goOn() {
        val index = _state.value.pageIndex
        if (index >= pageCount - 1) showEnd() else goToPage(index + 1)
    }

    /**
     * Shows page [index] — fitted (a spread at its edge), or in Panels mode on the panel
     * [entry] picks (as soon as its panels are known) — and saves the place. Reaching the last
     * page by turning or the slider makes the comic Finished; opening it there doesn't.
     */
    private fun showPage(index: Int, movedByReader: Boolean, entry: PanelEntry) {
        sharpJob?.cancel()
        step = 0
        if (aheadKey?.pageIndex != index) forgetAhead()
        val panels = _state.value.mode == ComicReadingMode.PANELS
        pendingEntry = if (panels) entry else null
        val kept = pictures[index]
        val start = kept?.geometry(screenWidth, screenHeight)?.startZoom(forward = startsForward()) ?: PageZoom()
        _state.update {
            it.copy(
                pageIndex = index, picture = kept, preparing = false, failed = false,
                zoom = start, move = nextMove(animated = false), sharp = null, panel = -1, viewBox = null, ended = false,
                levels = analyses[index]?.levels?.levels,
            )
        }
        if (panels && index in analyses) enterPanels(animated = false) else savePosition()
        if (movedByReader && index == pageCount - 1) DatabaseQueue.write { statusRepository.markFinished(slug) }
        if (index == pageCount - 1) findNeighbours()
        viewModelScope.launch(decodeDispatcher) { closeRegionsExcept(setOf(index, index + 1)) }
        dropAnalysesExcept(setOf(index - 1, index, index + 1, index + 2 * direction))
        loadPictures(index)
        lookForPanels(index)
        updateSpreadFlag()
    }

    /**
     * Reads the page shown (if not kept already), then its neighbour; drops every other
     * picture. Each page is looked at first when that's needed (for its crop and levels).
     */
    private fun loadPictures(index: Int) {
        loadJob?.cancel()
        if (screenWidth == 0) return
        val keep = pagesToKeep(index, direction, pageCount, ahead = pagesAheadNow())
        pictures.keys.retainAll(keep)
        loadJob = viewModelScope.launch {
            if (pictures[index] == null) {
                val slow = launch {
                    delay(PREPARING_DELAY_MS)
                    _state.update { it.copy(preparing = true) }
                }
                if (needsAnalysis()) analysisOf(index)
                val picture = decodePicture(index)
                slow.cancel()
                if (picture != null) pictures[index] = picture
                showPicture(picture)
                requestSharp()
            }
            for (neighbour in keep - index) {
                if (neighbour in pictures) continue
                if (needsAnalysis()) analysisOf(neighbour)
                decodePicture(neighbour)?.let { pictures[neighbour] = it }
            }
        }
    }

    /** The page shown got its picture (or couldn't be read). A spread still unmoved opens at its edge. */
    private fun showPicture(picture: ComicPagePicture?) {
        val current = _state.value
        val start = picture?.takeIf { current.zoom == PageZoom() }
            ?.geometry(screenWidth, screenHeight)
            ?.startZoom(forward = startsForward())
            ?.takeIf { it != current.zoom }
        _state.update {
            it.copy(
                picture = picture, preparing = false, failed = picture == null,
                zoom = start ?: it.zoom,
                move = if (start != null) nextMove(animated = false) else it.move,
            )
        }
    }

    /** Where the page shown opens (a spread at its edge); null while its picture isn't read. */
    private fun startZoom(): PageZoom? =
        _state.value.picture?.geometry(screenWidth, screenHeight)?.startZoom(forward = startsForward())

    /**
     * Reads one page fitted to the screen, cropped and laid out for the mode and settings. If
     * the page changes meanwhile, a picture not yet started is skipped, and one already read is
     * thrown away at once.
     */
    private suspend fun decodePicture(index: Int): ComicPagePicture? {
        val job = currentCoroutineContext().job
        val width = screenWidth
        val height = screenHeight
        val mode = _state.value.mode
        val rotate = _state.value.settings.rotateSpreads
        val spreads = _state.value.settings.spreads
        val pageSaysSpread = _state.value.overrides.spreads[pages[index]]
        // Null: nothing to crop (Crop margins off, or the page wasn't looked at).
        val crop = analyses[index]?.let { cropFor(index, it.pageWidth, it.pageHeight) }
        val fitted = withContext(decodeDispatcher + NonCancellable) {
            if (!job.isActive) return@withContext null
            decodeQuietly {
                comic.read(pages[index])?.let { bytes ->
                    ComicPageImages.decodeFitted(
                        bytes, width, height,
                        cropFor = { w, h -> crop ?: PixelRect(0, 0, w, h) },
                        layoutFor = { w, h -> pageLayout(isSpreadPage(w, h, spreads, pageSaysSpread), mode, rotate) },
                    )
                }
            }
        }
        if (!job.isActive) {
            fitted?.bitmap?.recycle()
            throw CancellationException()
        }
        return fitted?.let { ComicPagePicture(index, it.bitmap.asImageBitmap(), it.pageWidth, it.pageHeight, it.crop, it.layout) }
    }

    // --- the end ---------------------------------------------------------------------

    /**
     * Past the last page: the comic is Finished, and the end card offers the next thing in the
     * folder. With Auto-advance on, a next comic opens by itself as soon as it's found (the card
     * shows meanwhile); a note, or nothing after this one, leaves the card up.
     */
    private fun showEnd() {
        DatabaseQueue.write { statusRepository.markFinished(slug) }
        _state.update { it.copy(ended = true, overlayShown = false) }
        findNeighbours()
        if (_state.value.settings.autoAdvance) advanceIfAsked()
    }

    /** Auto-advance: once the next thing in the folder is known, a comic is handed to the screen to open. */
    private fun advanceIfAsked() {
        viewModelScope.launch {
            neighboursJob?.join()
            val next = _state.value.next
            if (_state.value.ended && next is NextInFolder.Comic) _state.update { it.copy(advanceTo = next) }
        }
    }

    /** Looks (once) for the comic or note before and after this one in its folder, in the order the folder shows. */
    private fun findNeighbours() {
        if (neighboursJob != null) return
        neighboursJob = viewModelScope.launch {
            val (previous, next) = withContext(Dispatchers.IO) { neighbours() }
            _state.update { it.copy(previous = previous, next = next, neighboursKnown = true) }
        }
    }

    /** On Dispatchers.IO: the nearest note, or comic that can be opened, before and after this one. A comic not read yet is read now. */
    private fun neighbours(): Pair<NextInFolder?, NextInFolder?> {
        val items = comicStore.list(parentPath(meta.path))
        val open = { item: ComicFolderItem ->
            when (item.kind) {
                ComicItemKind.NOTE -> NextInFolder.Note(item.path, item.title)
                ComicItemKind.COMIC -> comicStore.prepared(item.path)?.takeIf { it.canOpen }?.let { NextInFolder.Comic(it, item.title) }
                ComicItemKind.FOLDER -> null
            }
        }
        val next = neighbourInFolder(items, meta.path, forward = true, open)
        val previous = neighbourInFolder(items, meta.path, forward = false, open)
        return previous to next
    }

    // --- zoom ------------------------------------------------------------------------

    private fun geometry(): PageGeometry? {
        val picture = _state.value.picture ?: return null
        if (screenWidth == 0) return null
        return picture.geometry(screenWidth, screenHeight)
    }

    /** A new move: [animated] ones slide at the Panel transition setting's speed (Off jumps). */
    private fun nextMove(animated: Boolean): ZoomMove =
        ZoomMove(++moveCount, if (animated) _state.value.settings.transition.moveMs else 0)

    /** Pinch, drag or Full page double-tap: the page follows at once. */
    private fun setZoom(zoom: PageZoom) {
        if (zoom == _state.value.zoom) return
        _state.update { it.copy(zoom = zoom, move = nextMove(animated = false), sharp = if (zoom.isZoomed) it.sharp else null, viewBox = null) }
        requestSharp()
    }

    /**
     * A move the viewer makes itself (to a panel, or out to the whole page). The sharp piece
     * already read stays, drawn where it belongs, until a sharper one for the new spot is read.
     * [viewBox]: Hide rest of page's box at the new zoom (null = nothing hidden).
     */
    private fun moveZoom(zoom: PageZoom, animated: Boolean, viewBox: PixelRect? = null) {
        _state.update { it.copy(zoom = zoom, move = nextMove(animated), viewBox = viewBox) }
        requestSharp()
    }

    /**
     * Once the fingers rest a moment, reads the part of the page on screen at full detail
     * (BitmapRegionDecoder). Until then the fitted picture is drawn enlarged. A piece read
     * ahead for this spot is used at once. Then the next spot is read ahead.
     */
    private fun requestSharp() {
        sharpJob?.cancel()
        val current = _state.value
        val picture = current.picture
        if (picture == null || screenWidth == 0 || !current.zoom.isZoomed) {
            prepareAhead()
            return
        }
        val geometry = picture.geometry(screenWidth, screenHeight)
        val region = geometry.visibleRegion(current.zoom)
        if (region.isEmpty) return
        val sample = geometry.regionSampleSize(current.zoom)
        if (current.sharp?.fits(picture, region, sample) == true) {
            prepareAhead()
            return
        }
        val ahead = aheadSharp
        if (ahead != null && ahead.fits(picture, region, sample)) {
            aheadSharp = null
            aheadKey = null
            _state.update { it.copy(sharp = ahead) }
            prepareAhead()
            return
        }
        sharpJob = viewModelScope.launch {
            delay(SHARP_DELAY_MS)
            val piece = readSharp(picture.pageIndex, picture.layout, picture.crop, region, sample)
            if (piece != null) _state.update { it.copy(sharp = piece) }
            // This spot is done, so the next one can be read ahead.
            sharpJob = null
            prepareAhead()
        }
    }

    /**
     * Panels mode: reads the sharp picture of where the next tap forward lands (the next
     * panel, or the next page's first), so the move ends sharp. Waits for the spot shown to
     * be sharp first; one piece ahead at a time.
     */
    private fun prepareAhead() {
        val current = _state.value
        if (current.mode != ComicReadingMode.PANELS || screenWidth == 0 || sharpJob?.isActive == true) return
        val index = current.pageIndex
        if (index !in analyses) return
        val nextSteps = if (index + 1 < pageCount && index + 1 in analyses) stepsOf(index + 1) else null
        val spot = nextPanelSpot(index, step, stepsOf(index), nextSteps) ?: return
        val found = analyses[spot.page] ?: return
        val rect = panelsOf(spot.page).getOrNull(spot.panel) ?: return
        val crop = cropFor(spot.page, found.pageWidth, found.pageHeight)
        val geometry = PageGeometry(crop.width, crop.height, screenWidth, screenHeight)
        val zoom = geometry.panelZoom(rect.within(crop), current.settings.margin.fraction)
        if (!zoom.isZoomed) return
        val region = geometry.visibleRegion(zoom)
        if (region.isEmpty) return
        val key = AheadKey(spot.page, crop, region, geometry.regionSampleSize(zoom))
        if (key == aheadKey) return
        forgetAhead()
        aheadKey = key
        aheadJob = viewModelScope.launch {
            aheadSharp = readSharp(key.pageIndex, PageLayout.WHOLE, key.crop, key.region, key.sampleSize)
        }
    }

    private fun forgetAhead() {
        aheadJob?.cancel()
        aheadJob = null
        aheadSharp = null
        aheadKey = null
    }

    /** Reads one sharp piece on decodeDispatcher; a piece no longer wanted when it's read is thrown away. */
    private suspend fun readSharp(index: Int, layout: PageLayout, crop: PixelRect, region: PixelRect, sample: Int): SharpArea? {
        val job = currentCoroutineContext().job
        val bitmap = withContext(decodeDispatcher + NonCancellable) {
            if (job.isActive) decodeQuietly { decodeRegion(index, layout, crop, region, sample) } else null
        }
        if (!job.isActive) {
            bitmap?.recycle()
            throw CancellationException()
        }
        return bitmap?.let { SharpArea(index, layout, crop, region, sample, it.asImageBitmap()) }
    }

    /**
     * On decodeDispatcher: each page is opened for pieces once, then reused while it's kept.
     * [region] is in the [crop]'s pixels as shown; a turned page's piece is turned too.
     */
    private fun decodeRegion(index: Int, layout: PageLayout, crop: PixelRect, region: PixelRect, sample: Int): Bitmap? {
        if (index !in regionDecoders) regionDecoders[index] = comic.read(pages[index])?.let(ComicPageImages::openRegions)
        val decoder = regionDecoders[index] ?: return null
        val turned = layout == PageLayout.ROTATED
        val inCrop = if (turned) rotatedRegionInPage(region, crop.width) else region
        val bitmap = ComicPageImages.decodeRegion(decoder, inCrop.movedBy(crop.left, crop.top), sample) ?: return null
        return if (turned) ComicPageImages.turnLeft(bitmap) else bitmap
    }

    /** On decodeDispatcher: closes the pages opened for pieces, except [keep]. */
    private fun closeRegionsExcept(keep: Set<Int>) {
        for (page in regionDecoders.keys - keep) regionDecoders.remove(page)?.recycle()
    }

    // --- saving ----------------------------------------------------------------------

    /** The view saved with the page ([savedStepNumber]): 0 in Full page mode or for a page shown whole before its views. */
    private fun panelToSave(): Int {
        val current = _state.value
        return when {
            current.mode != ComicReadingMode.PANELS -> 0
            else -> pendingEntry?.saved ?: savedStepNumber(stepsOf(current.pageIndex), step)
        }
    }

    private fun savePosition() {
        val page = _state.value.pageIndex + 1
        val panel = panelToSave()
        DatabaseQueue.write { positionRepository.save(slug, page, panel) }
    }

    /** Waits for the place to be saved, so it's never lost even if the app is closed right away. */
    private fun flushPosition() {
        val index = _state.value.pageIndex
        if (index < 0) return
        val panel = panelToSave()
        DatabaseQueue.writeNow { positionRepository.save(slug, index + 1, panel) }
    }

    override fun onScreenHide(screen: SimpleLightScreen<NextInFolder>) {
        super.onScreenHide(screen)
        flushPosition()
    }

    override fun onAppPause() {
        super.onAppPause()
        flushPosition()
    }

    /** The screen is gone: the CBZ and the pages opened for pieces are closed, after any read in progress. */
    override fun onCleared() {
        super.onCleared()
        CoroutineScope(decodeDispatcher).launch {
            closeRegionsExcept(emptySet())
            comic.close()
        }
    }

    /**
     * Two pages are read ahead while the app has room for three more screen-sized pictures
     * and a good margin besides; else one. Checked at each turn.
     */
    private fun pagesAheadNow(): Int {
        val runtime = Runtime.getRuntime()
        val free = runtime.maxMemory() - (runtime.totalMemory() - runtime.freeMemory())
        val picture = screenWidth.toLong() * screenHeight * BYTES_PER_PIXEL
        return pagesAhead(free, roomNeeded = 3 * picture + MEMORY_MARGIN_BYTES)
    }

    companion object {
        private const val BYTES_PER_PIXEL = 4L

        /** Room kept free beyond the pictures before a second page is read ahead. */
        private const val MEMORY_MARGIN_BYTES = 64L * 1024 * 1024

        /** A page not ready after this long shows "Preparing…" (quicker ones just appear). */
        private const val PREPARING_DELAY_MS = 300L

        /** How long the fingers rest before the zoomed part is read sharply. */
        private const val SHARP_DELAY_MS = 150L

        /** How long the finger rests on the slider before the page it points at is opened. */
        private const val SLIDER_REST_MS = 200L
    }
}

/** True when this piece is of [picture]'s page as cropped and laid out now, holds all of [region], and is at least as sharp as [sample] needs. */
private fun SharpArea.fits(picture: ComicPagePicture, region: PixelRect, sample: Int): Boolean =
    pageIndex == picture.pageIndex && layout == picture.layout && crop == picture.crop &&
        sampleSize <= sample && this.region.covers(region)

/** True when this rectangle holds all of [other]. */
private fun PixelRect.covers(other: PixelRect): Boolean =
    left <= other.left && top <= other.top && right >= other.right && bottom >= other.bottom

/** A picture that can't be read, or is too big for the memory, is just not shown. */
private inline fun <T> decodeQuietly(read: () -> T?): T? =
    try {
        read()
    } catch (e: Exception) {
        null
    } catch (e: OutOfMemoryError) {
        null
    }
