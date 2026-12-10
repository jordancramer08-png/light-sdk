package com.thelightphone.reader.comics

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * The comic viewer's arithmetic (CLAUDE.md 12): where a tap lands, how a page fits the
 * screen, zooming and panning, and which part of the page is on screen. Plain Kotlin, so
 * it runs in PC tests. All sizes are pixels.
 */

/** Pinching stops here: 4 times the fitted size. */
const val MAX_ZOOM = 4f

/**
 * The screen is three full-height columns (measured on the Marvel app, docs/MARVEL_APP_STUDY.md
 * B2): the left quarter goes back, the right quarter goes on, the middle half shows (or hides)
 * the overlay.
 */
const val SIDE_TAP_FRACTION = 0.25f

/** A swipe must move the finger at least this share of the screen's width sideways. */
const val SWIPE_MIN_FRACTION = 0.08f

/** ... and sideways by more than this many times as far as up or down; else it's an up / down swipe, which does nothing. */
const val SWIPE_SIDEWAYS_RATIO = 1.5f

/** Anything closer to 1 than this counts as fitted (pinching back never lands exactly on 1). */
private const val FITTED_ZOOM_SLACK = 0.01f

/** What a single tap (or a swipe) on the page does. */
enum class PageTap { TOGGLE_OVERLAY, PREVIOUS, NEXT, NOTHING }

/**
 * Three columns, whatever the height: the left quarter back, the right quarter on, the middle
 * half the overlay (even while zoomed). While [zoomed] the side columns do nothing.
 * [rightToLeft] (manga) mirrors the sides: the right quarter goes back.
 */
fun pageTap(x: Float, screenWidth: Int, zoomed: Boolean, rightToLeft: Boolean = false): PageTap {
    val fromBackSide = if (rightToLeft) screenWidth - x else x
    val side = screenWidth * SIDE_TAP_FRACTION
    return when {
        fromBackSide >= side && fromBackSide <= screenWidth - side -> PageTap.TOGGLE_OVERLAY
        zoomed -> PageTap.NOTHING
        fromBackSide < side -> PageTap.PREVIOUS
        else -> PageTap.NEXT
    }
}

/**
 * A finger that moved [dx], [dy] and lifted: a swipe to the left (the finger moving left) goes on,
 * to the right goes back; [rightToLeft] mirrors that. Too short, or more up / down than sideways:
 * nothing.
 */
fun pageSwipe(dx: Float, dy: Float, screenWidth: Int, rightToLeft: Boolean = false): PageTap {
    val sideways = abs(dx)
    if (sideways < screenWidth * SWIPE_MIN_FRACTION || sideways <= abs(dy) * SWIPE_SIDEWAYS_RATIO) return PageTap.NOTHING
    val towardsLeft = dx < 0
    return if (towardsLeft != rightToLeft) PageTap.NEXT else PageTap.PREVIOUS
}

/** How much a page is scaled so it fits whole on the screen (below 1 shrinks it). */
fun fitScale(imageWidth: Int, imageHeight: Int, screenWidth: Int, screenHeight: Int): Float =
    min(screenWidth.toFloat() / imageWidth, screenHeight.toFloat() / imageHeight)

/**
 * How a page is laid on the screen before any zoom: [WHOLE] fitted whole; [FIT_HEIGHT] a
 * spread as tall as the screen, wider than it, moved sideways by dragging; [ROTATED] a spread
 * turned a quarter turn (its top to the screen's left) and fitted whole.
 */
enum class PageLayout { WHOLE, FIT_HEIGHT, ROTATED }

/** A two-page spread: a page wider than it is tall. */
fun isSpread(imageWidth: Int, imageHeight: Int): Boolean = imageWidth > imageHeight

/** Spreads get their own layout in Full page mode only; in Panels mode every page is laid out whole. */
fun pageLayout(imageWidth: Int, imageHeight: Int, mode: ComicReadingMode, rotateSpreads: Boolean): PageLayout =
    pageLayout(isSpread(imageWidth, imageHeight), mode, rotateSpreads)

/** The same, for a page already known to be a [spread] or not (see [isSpreadPage]). */
fun pageLayout(spread: Boolean, mode: ComicReadingMode, rotateSpreads: Boolean): PageLayout = when {
    mode == ComicReadingMode.PANELS || !spread -> PageLayout.WHOLE
    rotateSpreads -> PageLayout.ROTATED
    else -> PageLayout.FIT_HEIGHT
}

/**
 * Where a part of a [PageLayout.ROTATED] page (in the turned picture's pixels) is in the page
 * itself. The page is [pageWidth] wide before turning; its top went to the left.
 */
fun rotatedRegionInPage(region: PixelRect, pageWidth: Int): PixelRect =
    PixelRect(left = pageWidth - region.bottom, top = region.left, right = pageWidth - region.top, bottom = region.right)

/** Where a spot ([x], [y]) of a [PageLayout.ROTATED] page's turned picture is in the page itself (as [rotatedRegionInPage]). */
fun rotatedSpotInPage(x: Float, y: Float, pageWidth: Int): Pair<Float, Float> = pageWidth - y to x

/**
 * How a page is zoomed: [zoom] 1 = fitted, up to [MAX_ZOOM]. [panX] / [panY] move the page's
 * centre away from the screen's centre, in screen pixels.
 */
data class PageZoom(val zoom: Float = 1f, val panX: Float = 0f, val panY: Float = 0f) {
    val isZoomed: Boolean get() = zoom > 1f + FITTED_ZOOM_SLACK
}

/** A rectangle of a page's pixels (right and bottom not included). */
data class PixelRect(val left: Int, val top: Int, val right: Int, val bottom: Int) {
    val width: Int get() = right - left
    val height: Int get() = bottom - top
    val isEmpty: Boolean get() = width <= 0 || height <= 0
}

/**
 * One page (its full size in pixels) on one screen: everything about placing and zooming it.
 * [fitHeight]: the page's "fitted" size is as tall as the screen (a spread), not whole.
 */
class PageGeometry(
    val imageWidth: Int,
    val imageHeight: Int,
    val screenWidth: Int,
    val screenHeight: Int,
    val fitHeight: Boolean = false,
) {
    private val fit = baseScale(imageWidth, imageHeight, screenWidth, screenHeight, fitHeight)

    /** Screen pixels per page pixel at this zoom. */
    fun scale(zoom: PageZoom): Float = fit * zoom.zoom

    fun shownWidth(zoom: PageZoom): Float = imageWidth * scale(zoom)
    fun shownHeight(zoom: PageZoom): Float = imageHeight * scale(zoom)

    /** Where the page's left and top edges are on the screen. */
    fun pageLeft(zoom: PageZoom): Float = (screenWidth - shownWidth(zoom)) / 2f + zoom.panX
    fun pageTop(zoom: PageZoom): Float = (screenHeight - shownHeight(zoom)) / 2f + zoom.panY

    /**
     * Keeps the zoom between 1 and [MAX_ZOOM] and the page on the screen: a page wider than
     * the screen can move until its edge meets the screen's edge; one narrower stays centred.
     */
    fun clamp(zoom: PageZoom): PageZoom {
        val z = zoom.zoom.coerceIn(1f, MAX_ZOOM)
        val sized = zoom.copy(zoom = z)
        val spareX = max(0f, (shownWidth(sized) - screenWidth) / 2f)
        val spareY = max(0f, (shownHeight(sized) - screenHeight) / 2f)
        // "+ 0f" turns -0 into 0, so a fitted page always equals PageZoom().
        return PageZoom(z, zoom.panX.coerceIn(-spareX, spareX) + 0f, zoom.panY.coerceIn(-spareY, spareY) + 0f)
    }

    /** Zooms by [factor] keeping the page point under ([focusX], [focusY]) where it is. */
    fun zoomBy(zoom: PageZoom, factor: Float, focusX: Float, focusY: Float): PageZoom {
        val newZoom = (zoom.zoom * factor).coerceIn(1f, MAX_ZOOM)
        val change = newZoom / zoom.zoom
        val fromCentreX = focusX - screenWidth / 2f
        val fromCentreY = focusY - screenHeight / 2f
        return clamp(
            PageZoom(
                zoom = newZoom,
                panX = fromCentreX - (fromCentreX - zoom.panX) * change,
                panY = fromCentreY - (fromCentreY - zoom.panY) * change,
            ),
        )
    }

    /** Moves a zoomed page with the finger. */
    fun panBy(zoom: PageZoom, dx: Float, dy: Float): PageZoom =
        clamp(zoom.copy(panX = zoom.panX + dx, panY = zoom.panY + dy))

    /** True when part of the page is off the screen sideways at [zoom], so a drag moves it (zoomed, or a height-fitted spread). */
    fun pansSideways(zoom: PageZoom): Boolean = shownWidth(zoom) > screenWidth + 0.5f

    /** The spot ([x], [y]) on the screen in the shown picture's own pixels, at [zoom] (it may lie off the picture). */
    fun pictureSpot(zoom: PageZoom, x: Float, y: Float): Pair<Float, Float> =
        (x - pageLeft(zoom)) / scale(zoom) to (y - pageTop(zoom)) / scale(zoom)

    /**
     * How a page opens: fitted, and a spread wider than the screen at its left edge reading
     * [forward], at its right edge going back.
     */
    fun startZoom(forward: Boolean): PageZoom =
        clamp(PageZoom(panX = if (forward) Float.MAX_VALUE else -Float.MAX_VALUE))

    /** The part of the page on screen, in page pixels (empty when none of it is). */
    fun visibleRegion(zoom: PageZoom): PixelRect {
        val scale = scale(zoom)
        val left = pageLeft(zoom)
        val top = pageTop(zoom)
        return PixelRect(
            left = floor(-left / scale).toInt().coerceIn(0, imageWidth),
            top = floor(-top / scale).toInt().coerceIn(0, imageHeight),
            right = ceil((screenWidth - left) / scale).toInt().coerceIn(0, imageWidth),
            bottom = ceil((screenHeight - top) / scale).toInt().coerceIn(0, imageHeight),
        )
    }

    /**
     * How much to shrink the page's pixels when decoding the part on screen (a power of 2):
     * as much as possible while every screen pixel still gets at least one page pixel.
     */
    fun regionSampleSize(zoom: PageZoom): Int {
        val pagePixelsPerScreenPixel = 1f / scale(zoom)
        var sample = 1
        while (sample * 2 <= pagePixelsPerScreenPixel) sample *= 2
        return sample
    }
}

/**
 * The size to decode a page at so it fits the screen, never bigger than the page itself
 * (a small page is drawn scaled up instead).
 */
fun fittedSize(
    imageWidth: Int,
    imageHeight: Int,
    screenWidth: Int,
    screenHeight: Int,
    fitHeight: Boolean = false,
): Pair<Int, Int> {
    val scale = min(1f, baseScale(imageWidth, imageHeight, screenWidth, screenHeight, fitHeight))
    return max(1, (imageWidth * scale).roundToInt()) to max(1, (imageHeight * scale).roundToInt())
}

/** The scale of a page before any zoom: whole on the screen, or as tall as it ([fitHeight]). */
private fun baseScale(imageWidth: Int, imageHeight: Int, screenWidth: Int, screenHeight: Int, fitHeight: Boolean): Float =
    if (fitHeight) screenHeight.toFloat() / imageHeight else fitScale(imageWidth, imageHeight, screenWidth, screenHeight)

/** The page (0-based) a comic opens on: its saved page (1-based), or the first; never past the end. */
fun openingPageIndex(savedPage: Int?, pageCount: Int): Int =
    ((savedPage ?: 1) - 1).coerceIn(0, max(0, pageCount - 1))

/**
 * The pages whose pictures stay in memory: the one shown and the next [ahead] in the direction
 * of reading ([direction] +1 forward, -1 back), as far as there are pages.
 */
fun pagesToKeep(current: Int, direction: Int, pageCount: Int, ahead: Int = 1): Set<Int> =
    (0..ahead).map { current + it * direction }.filter { it in 0 until pageCount }.toSet()

/** Pictures read ahead when memory is plentiful: two pages. */
const val MAX_PAGES_AHEAD = 2

/**
 * How many pages to read ahead: two while at least [roomNeeded] bytes are free for this app
 * after the pictures already kept, else one. Memory is checked at each turn.
 */
fun pagesAhead(freeBytes: Long, roomNeeded: Long): Int = if (freeBytes >= roomNeeded) MAX_PAGES_AHEAD else 1

/** The page the slider points at: [fraction] 0 is the first page, 1 the last. */
fun sliderPage(fraction: Float, pageCount: Int): Int =
    (fraction.coerceIn(0f, 1f) * (pageCount - 1)).roundToInt().coerceIn(0, max(0, pageCount - 1))

/** Where the slider sits for [pageIndex]. */
fun sliderFraction(pageIndex: Int, pageCount: Int): Float =
    if (pageCount <= 1) 0f else pageIndex.toFloat() / (pageCount - 1)
