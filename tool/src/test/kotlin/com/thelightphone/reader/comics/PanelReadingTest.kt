package com.thelightphone.reader.comics

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class PanelReadingTest {

    // A 1000 × 2000 page on the 1080 × 1240 screen fits at 0.62 (shown 620 × 1240, centred).
    private val geometry = PageGeometry(1000, 2000, 1080, 1240)

    /** Where a page point lands on the screen at [zoom]. */
    private fun onScreen(zoom: PageZoom, x: Float, y: Float): Pair<Float, Float> =
        (geometry.pageLeft(zoom) + x * geometry.scale(zoom)) to (geometry.pageTop(zoom) + y * geometry.scale(zoom))

    @Test
    fun theModeDefaultsToPanels() {
        assertEquals(ComicReadingMode.PANELS, ComicReadingMode.fromSavedName(null))
        assertEquals(ComicReadingMode.PANELS, ComicReadingMode.fromSavedName("SIDEWAYS"))
        assertEquals(ComicReadingMode.FULL_PAGE, ComicReadingMode.fromSavedName("FULL_PAGE"))
    }

    @Test
    fun aPagesStepsAreItsViewsWithTheWholePageBeforeOrAfterAsSet() {
        assertEquals(listOf(0, 1, 2, WHOLE_PAGE), pageSteps(3, wholeFirst = false, wholeLast = true))
        assertEquals(listOf(WHOLE_PAGE, 0, 1, 2), pageSteps(3, wholeFirst = true, wholeLast = false))
        assertEquals(listOf(WHOLE_PAGE, 0, 1, 2, WHOLE_PAGE), pageSteps(3, wholeFirst = true, wholeLast = true))
        assertEquals(listOf(0, 1, 2), pageSteps(3, wholeFirst = false, wholeLast = false))
        // A page with no views is shown whole, once.
        assertEquals(listOf(WHOLE_PAGE), pageSteps(0, wholeFirst = true, wholeLast = true))
        // A doubtful page's first view already is the whole page: no second one before it.
        assertEquals(listOf(0, 1, 2, WHOLE_PAGE), pageSteps(3, wholeFirst = true, wholeLast = true, startsWhole = true))
    }

    @Test
    fun tapsWalkThroughTheViewsThenTheWholePageWhichWaitsForATap() {
        // Views 0, 1, 2, then the whole page (step 3).
        assertEquals(PanelStep.ToStep(1), panelStep(forward = true, step = 0, stepCount = 4))
        assertEquals(PanelStep.ToStep(3), panelStep(forward = true, step = 2, stepCount = 4))
        // The whole page is a step of its own: only the next tap goes on to the next page.
        assertEquals(PanelStep.NextPage, panelStep(forward = true, step = 3, stepCount = 4))
        assertEquals(PanelStep.ToStep(2), panelStep(forward = false, step = 3, stepCount = 4))
        assertEquals(PanelStep.PreviousPage, panelStep(forward = false, step = 0, stepCount = 4))
    }

    @Test
    fun withoutTheWholePageLastTheLastViewGoesStraightToTheNextPage() {
        assertEquals(PanelStep.NextPage, panelStep(forward = true, step = 2, stepCount = 3))
    }

    @Test
    fun aPageWithNoViewsTurnsAtTheNextTap() {
        assertEquals(PanelStep.NextPage, panelStep(forward = true, step = 0, stepCount = 1))
        assertEquals(PanelStep.PreviousPage, panelStep(forward = false, step = 0, stepCount = 1))
    }

    @Test
    fun aPageOpensOnItsFirstStepGoingForwardAndItsLastGoingBack() {
        assertEquals(0, enteringStep(4, forward = true))
        assertEquals(3, enteringStep(4, forward = false))
        assertEquals(0, enteringStep(1, forward = false))
        // Back from a page's first view lands on the previous page whole, when it ends whole.
        val previous = pageSteps(3, wholeFirst = false, wholeLast = true)
        assertEquals(WHOLE_PAGE, previous[enteringStep(previous.size, forward = false)])
        // Without that step, on its last view.
        val plain = pageSteps(3, wholeFirst = false, wholeLast = false)
        assertEquals(2, plain[enteringStep(plain.size, forward = false)])
        // Going forward with Show whole page first, the page opens whole.
        val first = pageSteps(3, wholeFirst = true, wholeLast = false)
        assertEquals(WHOLE_PAGE, first[enteringStep(first.size, forward = true)])
    }

    @Test
    fun switchingToPanelsOpensOnTheFirstView() {
        assertEquals(1, firstViewStep(pageSteps(3, wholeFirst = true, wholeLast = true)))
        assertEquals(0, firstViewStep(pageSteps(3, wholeFirst = false, wholeLast = true)))
        assertEquals(0, firstViewStep(listOf(WHOLE_PAGE)))
    }

    @Test
    fun theSavedStepIsReopened() {
        val steps = pageSteps(5, wholeFirst = true, wholeLast = true) // whole, 0..4, whole
        assertEquals(0, savedStepNumber(steps, 0))
        assertEquals(3, savedStepNumber(steps, 3))
        // The whole page after the views is saved as one past the last view.
        assertEquals(6, savedStepNumber(steps, 6))
        assertEquals(0, openingStep(null, steps))
        assertEquals(0, openingStep(0, steps))
        assertEquals(3, openingStep(3, steps))
        assertEquals(6, openingStep(6, steps))
        // Without the whole page last, a number past the views opens the last view.
        val plain = pageSteps(5, wholeFirst = false, wholeLast = false)
        assertEquals(2, openingStep(3, plain))
        assertEquals(4, openingStep(9, plain))
        assertEquals(0, openingStep(3, listOf(WHOLE_PAGE)))
        assertEquals(0, savedStepNumber(listOf(WHOLE_PAGE), 0))
        assertEquals(3, savedPanelNumber(2))
        assertEquals(0, savedPanelNumber(-1))
    }

    @Test
    fun theHiddenBoxIsTheViewOnTheScreenAndSlidesBetweenViews() {
        val panel = PixelRect(0, 0, 1000, 400)
        val zoom = geometry.panelZoom(panel, marginFraction = 0f)
        val box = geometry.screenBoxOf(panel, zoom)
        assertEquals(0f, box.left, 0.5f)
        assertEquals(1080f, box.right, 0.5f)
        assertEquals(1080f * 0.4f, box.bottom - box.top, 0.5f)
        // Centred top to bottom, black above and below.
        assertEquals((1240f - 432f) / 2f, box.top, 0.5f)
        assertTrue(!box.covers(1080f, 1240f))
        assertTrue(ScreenBox.screen(1080f, 1240f).covers(1080f, 1240f))
        // Halfway between the whole screen and the view.
        val half = ScreenBox.screen(1080f, 1240f).towards(box, 0.5f)
        assertEquals(box.top / 2f, half.top, 0.5f)
        assertEquals(box, ScreenBox.screen(1080f, 1240f).towards(box, 1f))
    }

    @Test
    fun aPanelFillsTheScreenWithAMarginAndIsCentred() {
        // A wide panel across the top: 1000 × 400 page pixels.
        val panel = PixelRect(0, 0, 1000, 400)
        val zoom = geometry.panelZoom(panel)
        val (left, top) = onScreen(zoom, 0f, 0f)
        val (right, bottom) = onScreen(zoom, 1000f, 400f)
        val margin = 1080 * PANEL_MARGIN_FRACTION
        // Width is the tight side: it spans the screen less the margins.
        assertEquals(margin, left, 0.5f)
        assertEquals(1080f - margin, right, 0.5f)
        // Centred up and down, even though the panel is at the page's top edge.
        assertEquals(620f, (top + bottom) / 2f, 0.5f)
    }

    @Test
    fun aTinyPanelIsZoomedNoMoreThanFourTimes() {
        assertEquals(MAX_ZOOM, geometry.panelZoom(PixelRect(500, 500, 520, 520)).zoom)
    }

    @Test
    fun theMoveBetweenPanelsStartsAndEndsExactly() {
        val from = geometry.panelZoom(PixelRect(0, 0, 500, 500))
        val to = geometry.panelZoom(PixelRect(500, 1000, 1000, 2000))
        assertEquals(from, geometry.between(from, to, 0f))
        assertEquals(to, geometry.between(from, to, 1f))
    }

    @Test
    fun halfwayTheCentreOfTheScreenIsHalfwayBetweenThePanels() {
        val from = geometry.panelZoom(PixelRect(0, 0, 500, 500)) // centred on (250, 250)
        val to = geometry.panelZoom(PixelRect(500, 1000, 1000, 2000)) // centred on (750, 1500)
        val half = geometry.between(from, to, 0.5f)
        val centreX = (540f - geometry.pageLeft(half)) / geometry.scale(half)
        val centreY = (620f - geometry.pageTop(half)) / geometry.scale(half)
        assertEquals(500f, centreX, 0.5f)
        assertEquals(875f, centreY, 0.5f)
        // The zoom lies between the two panels' zooms.
        assertTrue(half.zoom < from.zoom && half.zoom > to.zoom || half.zoom > from.zoom && half.zoom < to.zoom)
    }

    @Test
    fun zoomingOutToTheWholePageEndsFitted() {
        val from = geometry.panelZoom(PixelRect(0, 0, 500, 500))
        assertEquals(PageZoom(), geometry.between(from, PageZoom(), 1f))
    }

    // Three views: a top strip, and two panels side by side under it, with a 20 px gutter.
    private val views = listOf(PixelRect(0, 0, 1000, 400), PixelRect(0, 420, 490, 1000), PixelRect(510, 420, 1000, 1000))

    @Test
    fun aDoubleTapOpensTheViewUnderTheFinger() {
        assertEquals(0, viewAt(views, 500f, 200f))
        assertEquals(1, viewAt(views, 100f, 700f))
        assertEquals(2, viewAt(views, 900f, 700f))
    }

    @Test
    fun aDoubleTapInAGutterOrOffThePageOpensTheNearestView() {
        assertEquals(1, viewAt(views, 495f, 700f))
        assertEquals(2, viewAt(views, 1300f, 900f))
        assertEquals(0, viewAt(views, 300f, -50f))
        assertEquals(null, viewAt(emptyList(), 300f, 300f))
    }

    @Test
    fun ofViewsHoldingTheSpotTheSmallestWins() {
        // A doubtful page: view 0 is the whole page, then its panels.
        val doubtful = listOf(PixelRect(0, 0, 1000, 1000)) + views
        assertEquals(2, viewAt(doubtful, 100f, 700f))
        assertEquals(3, viewAt(doubtful, 900f, 700f))
        assertEquals(0, viewAt(doubtful, 500f, 410f))
    }

    @Test
    fun theViewUnderTheFingerBecomesItsStep() {
        // Show whole page first: the views are steps 1, 2, 3.
        val steps = pageSteps(3, wholeFirst = true, wholeLast = true)
        assertEquals(3, stepAt(steps, views, 900f, 700f))
        // No views known: the page's first view.
        assertEquals(1, stepAt(steps, emptyList(), 900f, 700f))
        // A page shown whole: its only step.
        assertEquals(0, stepAt(listOf(WHOLE_PAGE), emptyList(), 10f, 10f))
    }
}
