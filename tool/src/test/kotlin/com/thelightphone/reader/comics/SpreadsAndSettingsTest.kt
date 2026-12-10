package com.thelightphone.reader.comics

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Comics part 5: two-page spreads, the viewer's settings, and reading the next panel ahead. */
class SpreadsAndSettingsTest {

    // A 3000 × 1500 spread as tall as the 1080 × 1240 screen: scale 0.8267, shown 2480 × 1240.
    private val spread = PageGeometry(3000, 1500, 1080, 1240, fitHeight = true)

    @Test
    fun onlyWidePagesInFullPageModeGetASpreadLayout() {
        assertEquals(PageLayout.WHOLE, pageLayout(1000, 1500, ComicReadingMode.FULL_PAGE, rotateSpreads = false))
        assertEquals(PageLayout.WHOLE, pageLayout(1000, 1500, ComicReadingMode.FULL_PAGE, rotateSpreads = true))
        assertEquals(PageLayout.WHOLE, pageLayout(3000, 1500, ComicReadingMode.PANELS, rotateSpreads = true))
        assertEquals(PageLayout.FIT_HEIGHT, pageLayout(3000, 1500, ComicReadingMode.FULL_PAGE, rotateSpreads = false))
        assertEquals(PageLayout.ROTATED, pageLayout(3000, 1500, ComicReadingMode.FULL_PAGE, rotateSpreads = true))
        // A square page isn't a spread.
        assertEquals(PageLayout.WHOLE, pageLayout(1500, 1500, ComicReadingMode.FULL_PAGE, rotateSpreads = false))
    }

    @Test
    fun aSpreadFillsTheScreenHeight() {
        val start = spread.startZoom(forward = true)
        assertEquals(1240f, spread.shownHeight(start), 0.5f)
        assertEquals(2480f, spread.shownWidth(start), 0.5f)
        assertEquals(2480 to 1240, fittedSize(3000, 1500, 1080, 1240, fitHeight = true))
    }

    @Test
    fun aSpreadOpensAtItsLeftEdgeGoingForwardAndItsRightEdgeGoingBack() {
        assertEquals(0f, spread.pageLeft(spread.startZoom(forward = true)), 0.5f)
        val back = spread.startZoom(forward = false)
        assertEquals(1080f, spread.pageLeft(back) + spread.shownWidth(back), 0.5f)
        // Not zoomed, so taps still turn pages.
        assertFalse(spread.startZoom(forward = true).isZoomed)
        // A page that fits whole just opens fitted.
        assertEquals(PageZoom(), PageGeometry(1000, 2000, 1080, 1240).startZoom(forward = true))
    }

    @Test
    fun aSpreadIsDraggedSidewaysOnlyUntilItsEdgeMeetsTheScreen() {
        val start = spread.startZoom(forward = true)
        val dragged = spread.panBy(start, -5000f, 300f)
        assertEquals(1080f, spread.pageLeft(dragged) + spread.shownWidth(dragged), 0.5f)
        assertEquals(0f, dragged.panY)
    }

    @Test
    fun aHeightFittedSpreadPansSidewaysSoASwipeDragsItInstead() {
        val start = spread.startZoom(forward = true)
        assertFalse(start.isZoomed)
        assertTrue(spread.pansSideways(start))
    }

    @Test
    fun aSpotOnATurnedSpreadMapsBackToThePage() {
        // The turned picture's top-left corner is the page's top-right corner, as for regions.
        assertEquals(3000f to 0f, rotatedSpotInPage(0f, 0f, pageWidth = 3000))
        assertEquals(2800f to 100f, rotatedSpotInPage(100f, 200f, pageWidth = 3000))
    }

    @Test
    fun aPartOfATurnedSpreadMapsBackToThePage() {
        // Turned, the 3000 × 1500 page is 1500 wide and 3000 tall, its top on the left.
        assertEquals(PixelRect(0, 0, 3000, 1500), rotatedRegionInPage(PixelRect(0, 0, 1500, 3000), pageWidth = 3000))
        // The turned picture's top-left corner is the page's top-right corner.
        assertEquals(PixelRect(2800, 0, 3000, 100), rotatedRegionInPage(PixelRect(0, 0, 100, 200), pageWidth = 3000))
    }

    @Test
    fun settingsDefaultToNoMarginAndSmoothWithSpreadsUnturned() {
        val settings = ComicViewSettings()
        assertEquals(PanelMargin.NONE, settings.margin)
        assertEquals(0f, settings.margin.fraction)
        assertEquals(PANEL_MARGIN_FRACTION, PanelMargin.NORMAL.fraction)
        assertEquals(PanelTransition.SMOOTH, settings.transition)
        assertEquals(PANEL_MOVE_MS, settings.transition.moveMs)
        assertFalse(settings.rotateSpreads)
        assertTrue(settings.cropMargins)
        // Like the Marvel app: the rest of the page hidden, the whole page after the views, not before.
        assertTrue(settings.hideRestOfPage)
        assertFalse(settings.wholePageFirst)
        assertTrue(settings.wholePageLast)
        assertEquals(PanelMargin.NONE, PanelMargin.fromSavedName("HUGE"))
        assertEquals(PanelMargin.NONE, PanelMargin.fromSavedName(null))
        // A margin already saved on the phone keeps its name and meaning.
        assertEquals(PanelMargin.NORMAL, PanelMargin.fromSavedName("NORMAL"))
        assertEquals(PanelMargin.TIGHT, PanelMargin.fromSavedName("TIGHT"))
        assertEquals(PanelMargin.ROOMY, PanelMargin.fromSavedName("ROOMY"))
        assertEquals(PanelTransition.SMOOTH, PanelTransition.fromSavedName(null))
        assertEquals(PanelTransition.OFF, PanelTransition.fromSavedName("OFF"))
    }

    @Test
    fun settingsStepWithinTheirRange() {
        assertNull(PanelMargin.NONE.previous)
        assertEquals(PanelMargin.TIGHT, PanelMargin.NONE.next)
        assertEquals(PanelMargin.NONE, PanelMargin.TIGHT.previous)
        assertEquals(PanelMargin.ROOMY, PanelMargin.NORMAL.next)
        assertNull(PanelMargin.ROOMY.next)
        assertNull(PanelTransition.OFF.previous)
        assertEquals(PanelTransition.FAST, PanelTransition.OFF.next)
        assertEquals(0, PanelTransition.OFF.moveMs)
    }

    @Test
    fun aRoomierMarginLeavesMoreSpaceAroundThePanel() {
        val page = PageGeometry(1000, 2000, 1080, 1240)
        val panel = PixelRect(0, 0, 1000, 400)
        val normal = page.panelZoom(panel, PanelMargin.NORMAL.fraction)
        val roomy = page.panelZoom(panel, PanelMargin.ROOMY.fraction)
        assertTrue(roomy.zoom < normal.zoom)
        // The panel's left edge sits at the margin: 6% of the screen's 1080 px width.
        assertEquals(1080 * 0.06f, page.pageLeft(roomy), 0.5f)
    }

    @Test
    fun noMarginFitsTheViewEdgeToEdge() {
        val page = PageGeometry(1000, 2000, 1080, 1240)
        // A wide panel fills the screen's width exactly.
        val wide = page.panelZoom(PixelRect(0, 0, 1000, 400), PanelMargin.NONE.fraction)
        assertEquals(0f, page.pageLeft(wide), 0.5f)
        assertEquals(1080f, page.shownWidth(wide), 0.5f)
        // A tall one fills the height exactly.
        val tall = page.panelZoom(PixelRect(0, 0, 500, 1000), PanelMargin.NONE.fraction)
        val box = page.screenBoxOf(PixelRect(0, 0, 500, 1000), tall)
        assertEquals(0f, box.top, 0.5f)
        assertEquals(1240f, box.bottom, 0.5f)
    }

    @Test
    fun theNextViewIsReadAheadThenTheNextPagesFirst() {
        val steps = pageSteps(5, wholeFirst = false, wholeLast = false)
        val next = pageSteps(3, wholeFirst = false, wholeLast = false)
        assertEquals(PanelSpot(4, 2), nextPanelSpot(page = 4, step = 1, steps = steps, nextPageSteps = next))
        // On the last view, the next tap ends on the next page's first view.
        assertEquals(PanelSpot(5, 0), nextPanelSpot(page = 4, step = 4, steps = steps, nextPageSteps = next))
        // A page shown whole (no views) goes to the next page's first view too.
        assertEquals(PanelSpot(5, 0), nextPanelSpot(page = 4, step = 0, steps = listOf(WHOLE_PAGE), nextPageSteps = next))
        // Nothing to read ahead: the next page has no views, isn't known yet, or there is none.
        assertNull(nextPanelSpot(page = 4, step = 4, steps = steps, nextPageSteps = listOf(WHOLE_PAGE)))
        assertNull(nextPanelSpot(page = 4, step = 4, steps = steps, nextPageSteps = null))
    }

    @Test
    fun theWholePageStepsNeedNoSharpPieceAhead() {
        // On the last view with Show whole page last on, the next tap shows the page fitted.
        val steps = pageSteps(3, wholeFirst = false, wholeLast = true)
        assertNull(nextPanelSpot(page = 0, step = 2, steps = steps, nextPageSteps = pageSteps(2, false, true)))
        // From that whole page, the next page's first view; unless it starts whole itself.
        assertEquals(PanelSpot(1, 0), nextPanelSpot(page = 0, step = 3, steps = steps, nextPageSteps = pageSteps(2, false, true)))
        assertNull(nextPanelSpot(page = 0, step = 3, steps = steps, nextPageSteps = pageSteps(2, true, true)))
    }
}
