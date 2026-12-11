package com.thelightphone.reader.comics

import kotlin.math.max
import kotlin.math.min

/**
 * Panel-by-panel reading (CLAUDE.md 12, part 4): which panel a tap goes to, and how a page is
 * zoomed so one panel fills the screen. Plain Kotlin, so it runs in PC tests. A page is a list of
 * steps ([pageSteps]): its views, 0-based, and [WHOLE_PAGE] (-1) for the whole page before or after them.
 */

/** How the comic viewer shows pages: whole, or one panel at a time. */
enum class ComicReadingMode {
    FULL_PAGE,
    PANELS;

    companion object {
        val DEFAULT = PANELS

        /** Turns a saved name back into a mode; anything unknown means Panels. */
        fun fromSavedName(name: String?): ComicReadingMode = entries.firstOrNull { it.name == name } ?: DEFAULT
    }
}

/** Around a panel, this share of the screen's shorter side is left free on every side (the Normal margin). */
const val PANEL_MARGIN_FRACTION = 0.03f

/** How long the move from one panel to the next takes (the Smooth transition). */
const val PANEL_MOVE_MS = 250

/** A page step that shows the whole page (fitted) instead of one of its views. */
const val WHOLE_PAGE = -1

/**
 * The steps of one page in Panels mode, in reading order: each is a view's number (0-based) or
 * [WHOLE_PAGE]. [wholeFirst] and [wholeLast] are the Show whole page first / last settings.
 * [startsWhole]: the first view already is the whole page (a doubtful page), so no second whole
 * step goes before it. [endsWhole]: the page always ends whole, whatever [wholeLast] says (a page
 * cut into sections: its bands are put back together). A page with no views is one step: the whole page.
 */
fun pageSteps(viewCount: Int, wholeFirst: Boolean, wholeLast: Boolean, startsWhole: Boolean = false, endsWhole: Boolean = false): List<Int> {
    if (viewCount <= 0) return listOf(WHOLE_PAGE)
    val steps = mutableListOf<Int>()
    if (wholeFirst && !startsWhole) steps += WHOLE_PAGE
    steps += 0 until viewCount
    if (wholeLast || endsWhole) steps += WHOLE_PAGE
    return steps
}

/** Where a tap goes in Panels mode. */
sealed interface PanelStep {
    /** Move to this step of the same page ([pageSteps]). */
    data class ToStep(val step: Int) : PanelStep

    data object NextPage : PanelStep
    data object PreviousPage : PanelStep
}

/**
 * The step for a tap forward (right side) or back (left side) while step [step] of a page's
 * [stepCount] steps is shown. Past the page's last step comes the next page, before its first the previous one.
 */
fun panelStep(forward: Boolean, step: Int, stepCount: Int): PanelStep = when {
    forward && step + 1 < stepCount -> PanelStep.ToStep(step + 1)
    forward -> PanelStep.NextPage
    step > 0 && stepCount > 0 -> PanelStep.ToStep(min(step, stepCount) - 1)
    else -> PanelStep.PreviousPage
}

/** The step a page opens on: its first reading forward, its last going back (the whole page, when Show whole page last is on). */
fun enteringStep(stepCount: Int, forward: Boolean): Int = if (forward || stepCount <= 0) 0 else stepCount - 1

/** The first step that shows a view, else 0 (switching to Panels mode opens on a view, not the whole page). */
fun firstViewStep(steps: List<Int>): Int = steps.indexOfFirst { it != WHOLE_PAGE }.coerceAtLeast(0)

/**
 * The view under the spot ([x], [y]) (in the same pixels as [views]): of the views holding it the
 * smallest (a doubtful page's whole-page view holds every spot), else the nearest; null when
 * there are no views.
 */
fun viewAt(views: List<PixelRect>, x: Float, y: Float): Int? {
    if (views.isEmpty()) return null
    val holding = views.indices.filter { views[it].holds(x, y) }
    if (holding.isNotEmpty()) return holding.minBy { views[it].width.toLong() * views[it].height }
    return views.indices.minBy { views[it].squaredDistanceTo(x, y) }
}

/**
 * Double-tap into Panels mode: the step showing the view under the spot ([viewAt]), else the
 * page's first view ([firstViewStep]).
 */
fun stepAt(steps: List<Int>, views: List<PixelRect>, x: Float, y: Float): Int {
    val view = viewAt(views, x, y) ?: return firstViewStep(steps)
    val step = steps.indexOf(view)
    return if (step >= 0) step else firstViewStep(steps)
}

private fun PixelRect.holds(x: Float, y: Float): Boolean = x >= left && x < right && y >= top && y < bottom

private fun PixelRect.squaredDistanceTo(x: Float, y: Float): Float {
    val across = maxOf(left - x, 0f, x - right)
    val down = maxOf(top - y, 0f, y - bottom)
    return across * across + down * down
}

/**
 * What is saved for step [step] of [steps]: the view's number 1-based, 0 for the whole page
 * before the views (or a page with none), and one past the last view for the whole page after them.
 */
fun savedStepNumber(steps: List<Int>, step: Int): Int {
    val view = steps.getOrNull(step) ?: return 0
    if (view != WHOLE_PAGE) return view + 1
    val viewCount = steps.count { it != WHOLE_PAGE }
    return if (viewCount > 0 && step == steps.lastIndex && step > 0) viewCount + 1 else 0
}

/**
 * The step a comic reopens on from its saved number ([savedStepNumber]): 0 or none = the
 * page's first step; past the last view = the whole page after them if that step is on, else the last view.
 */
fun openingStep(savedPanel: Int?, steps: List<Int>): Int {
    if (savedPanel == null || savedPanel <= 0) return 0
    val viewCount = steps.count { it != WHOLE_PAGE }
    if (viewCount == 0) return 0
    val view = savedPanel - 1
    if (view >= viewCount && steps.size > 1 && steps.last() == WHOLE_PAGE) return steps.lastIndex
    return steps.indexOf(view.coerceAtMost(viewCount - 1))
}

/** What is saved for a panel: 1-based, 0 for the whole page. */
fun savedPanelNumber(panel: Int): Int = if (panel < 0) 0 else panel + 1

/** One view of one page (both 0-based). */
data class PanelSpot(val page: Int, val panel: Int)

/**
 * Where the next forward tap will land on a view, so its sharp picture can be read ahead: the
 * next step of this page if it is a view, else (past the page's last step) the next page's
 * first step if that is a view. [nextPageSteps] is null when the next page's steps aren't
 * known (or there is no next page). Null when the next tap won't land on a view.
 */
fun nextPanelSpot(page: Int, step: Int, steps: List<Int>, nextPageSteps: List<Int>?): PanelSpot? {
    val next = if (step + 1 < steps.size) steps[step + 1] else nextPageSteps?.firstOrNull() ?: WHOLE_PAGE
    if (next == WHOLE_PAGE) return null
    return PanelSpot(if (step + 1 < steps.size) page else page + 1, next)
}

/**
 * Where box [box] (in the shown page's pixels) is on the screen at [zoom]: for Hide rest of
 * page, everything outside it is drawn black.
 */
fun PageGeometry.screenBoxOf(box: PixelRect, zoom: PageZoom): ScreenBox {
    val scale = scale(zoom)
    val left = pageLeft(zoom)
    val top = pageTop(zoom)
    return ScreenBox(left + box.left * scale, top + box.top * scale, left + box.right * scale, top + box.bottom * scale)
}

/** A box in screen pixels. */
data class ScreenBox(val left: Float, val top: Float, val right: Float, val bottom: Float) {
    /** The box a fraction [t] (0 to 1) of the way to [to], for the move between two views. */
    fun towards(to: ScreenBox, t: Float): ScreenBox = when {
        t >= 1f -> to
        t <= 0f -> this
        else -> ScreenBox(left + (to.left - left) * t, top + (to.top - top) * t, right + (to.right - right) * t, bottom + (to.bottom - bottom) * t)
    }

    /** True when the box covers the whole screen ([width] × [height]): nothing to hide. */
    fun covers(width: Float, height: Float): Boolean = left <= 0f && top <= 0f && right >= width && bottom >= height

    companion object {
        /** The whole screen: nothing hidden. */
        fun screen(width: Float, height: Float) = ScreenBox(0f, 0f, width, height)
    }
}

/**
 * The zoom that shows [panel] (in page pixels) as big as it fits on the screen with a margin
 * of [marginFraction] of the screen's shorter side, centred. Never below fitted or above
 * [MAX_ZOOM]. Unlike pinching, the page may sit off-centre past its edge here, so a panel at
 * the page's edge is centred too.
 */
fun PageGeometry.panelZoom(panel: PixelRect, marginFraction: Float = PANEL_MARGIN_FRACTION): PageZoom {
    if (panel.isEmpty) return PageZoom()
    val fit = scale(PageZoom())
    val margin = min(screenWidth, screenHeight) * marginFraction
    val roomX = screenWidth - 2 * margin
    val roomY = screenHeight - 2 * margin
    val zoom = min(roomX / (panel.width * fit), roomY / (panel.height * fit)).coerceIn(1f, MAX_ZOOM)
    return zoomCentredOn(zoom, (panel.left + panel.right) / 2f, (panel.top + panel.bottom) / 2f)
}

/**
 * The zoom a fraction [t] (0 to 1) of the way from [from] to [to], for the move between
 * panels. The part of the page on screen slides and grows or shrinks evenly, so the move
 * looks like one smooth camera move.
 */
fun PageGeometry.between(from: PageZoom, to: PageZoom, t: Float): PageZoom {
    if (t >= 1f) return to
    if (t <= 0f) return from
    val fit = scale(PageZoom())
    // Page pixels per screen pixel: the width of what's on screen, which changes evenly.
    val spanFrom = 1f / scale(from)
    val spanTo = 1f / scale(to)
    val span = spanFrom + (spanTo - spanFrom) * t
    val (fromX, fromY) = centreOf(from)
    val (toX, toY) = centreOf(to)
    return zoomCentredOn(
        zoom = max(1f / (span * fit), 0.0001f),
        centreX = fromX + (toX - fromX) * t,
        centreY = fromY + (toY - fromY) * t,
    )
}

/** The page point (in page pixels) at the middle of the screen. */
private fun PageGeometry.centreOf(zoom: PageZoom): Pair<Float, Float> {
    val scale = scale(zoom)
    return (imageWidth / 2f - zoom.panX / scale) to (imageHeight / 2f - zoom.panY / scale)
}

/** The zoom at [zoom] with the page point ([centreX], [centreY]) in the middle of the screen. */
private fun PageGeometry.zoomCentredOn(zoom: Float, centreX: Float, centreY: Float): PageZoom {
    val scale = scale(PageZoom(zoom))
    // "+ 0f" turns -0 into 0, as in PageGeometry.clamp.
    return PageZoom(zoom, scale * (imageWidth / 2f - centreX) + 0f, scale * (imageHeight / 2f - centreY) + 0f)
}
