package com.thelightphone.reader.comics

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/**
 * Smarter views (CLAUDE.md 12, "Close-ups" and "Sections"; Marvel study gaps #13, #14): speech
 * balloons found in a panel, close-ups round them in a wide panel, and a page with no panels cut
 * into sections. A page the analysis is unsure of stays whole.
 */
class SmarterViewsTest {

    // --- balloons ---------------------------------------------------------------------------

    /** Lettering: [lines] rows of small dark "words" inside the box, as a balloon holds. */
    private fun SyntheticPage.letters(box: PixelRect, lines: Int = 3) {
        for (line in 0 until lines) {
            val y = box.top + 6 + line * 9
            var x = box.left + 6
            while (x + 5 < box.right - 6) {
                fill(rect(x, y, x + 5, y + 5), 0)
                x += 8
            }
        }
    }

    /** A wide panel of mid-gray art 600 × 220 at (20, 20) on a white page, with balloons at [balloonsAt] (centre x). */
    private fun widePanelPage(balloonsAt: List<Int>, lettering: Boolean = true): SyntheticPage {
        val page = SyntheticPage(640, 900, 255)
        page.panel(rect(20, 20, 620, 240), art = 110)
        for (cx in balloonsAt) {
            page.balloon(cx, 70, 44, 26)
            if (lettering) page.letters(rect(cx - 30, 52, cx + 30, 88))
        }
        return page
    }

    @Test
    fun aWhiteBalloonWithLetteringIsFound() {
        val page = widePanelPage(listOf(120, 480))
        val balloons = findBalloons(page.gray(), rect(20, 20, 620, 240))
        assertEquals(2, balloons.size, "$balloons")
        assertTrue(balloons[0].left in 70..80 && balloons[0].right in 160..170, "${balloons[0]}")
    }

    @Test
    fun whiteArtWithoutLetteringIsNotABalloon() {
        val page = widePanelPage(listOf(120, 480), lettering = false)
        assertEquals(emptyList(), findBalloons(page.gray(), rect(20, 20, 620, 240)))
    }

    @Test
    fun aWhitePatchAroundOneBigDarkShapeIsNotABalloon() {
        // A face drawn on a white patch: one big hole, not lettering.
        val page = SyntheticPage(400, 400, 255)
        page.panel(rect(10, 10, 390, 390), art = 110)
        page.balloon(200, 200, 80, 80)
        page.fill(rect(160, 160, 240, 240), 30)
        assertEquals(emptyList(), findBalloons(page.gray(), rect(10, 10, 390, 390)))
    }

    // --- close-ups ----------------------------------------------------------------------------

    private val wide = PixelRect(0, 0, 1000, 400)
    private val leftBalloon = PixelRect(80, 30, 260, 120)
    private val rightBalloon = PixelRect(700, 40, 900, 130)

    @Test
    fun aWidePanelGetsACloseUpRoundEachSpeaker() {
        val shape = 1080f / 1240f
        val views = closeUps(wide, listOf(leftBalloon, rightBalloon), shape)
        assertEquals(2, views.size, "$views")
        val strip = Math.round(400 * shape)
        for (v in views) {
            assertEquals(0, v.top)
            assertEquals(400, v.bottom)
            assertEquals(strip, v.width)
        }
        assertTrue(views[0].left <= leftBalloon.left && views[0].right >= leftBalloon.right)
        assertTrue(views[1].left <= rightBalloon.left && views[1].right >= rightBalloon.right)
        // Right to left reads them from the right.
        assertEquals(views.reversed(), closeUps(wide, listOf(leftBalloon, rightBalloon), shape, rightToLeft = true))
    }

    @Test
    fun closeUpsStayInsideThePanel() {
        val atEdge = PixelRect(940, 30, 1000, 100)
        val views = closeUps(wide, listOf(leftBalloon, atEdge), 1080f / 1240f)
        assertTrue(views.all { it.left >= wide.left && it.right <= wide.right }, "$views")
    }

    @Test
    fun noCloseUpsForOneSpeakerOrBalloonsSideBySide() {
        val shape = 1080f / 1240f
        assertEquals(emptyList(), closeUps(wide, listOf(leftBalloon), shape))
        val beside = PixelRect(270, 40, 400, 120)
        assertEquals(emptyList(), closeUps(wide, listOf(leftBalloon, beside), shape), "both fit in one close-up")
    }

    @Test
    fun aPanelThatIsNotWideGetsNoCloseUps() {
        val square = PixelRect(0, 0, 1000, 900)
        assertEquals(emptyList(), closeUps(square, listOf(PixelRect(50, 50, 200, 120), PixelRect(800, 50, 950, 120)), 1080f / 1240f))
    }

    // --- close-ups in the planner ----------------------------------------------------------------

    private val page = PixelRect(0, 0, 1000, 1500)

    /** A wide panel that shows at about 1.3× on the phone (under [CLOSE_UP_UNLESS_ZOOM], not long enough to divide). */
    private val widePanel = PixelRect(0, 0, 1000, 700)

    private fun plan(panels: List<PlannedPanel>, closeUps: Boolean = true, rightToLeft: Boolean = false, doubtful: Boolean = false) =
        planViews(panels, page, 1080, 1240, 0f, groupSmall = true, doubtful = doubtful, closeUps = closeUps, rightToLeft = rightToLeft)

    @Test
    fun thePlannerShowsTheWholePanelThenItsCloseUps() {
        val balloons = listOf(PixelRect(60, 40, 240, 140), PixelRect(760, 40, 940, 140))
        val views = plan(listOf(PlannedPanel(widePanel, balloons = balloons)))
        assertEquals(3, views.size, "$views")
        assertEquals(widePanel, views[0])
        assertTrue(views[1].left < views[2].left, "left speaker first")
        assertTrue(plan(listOf(PlannedPanel(widePanel, balloons = balloons)), rightToLeft = true)[1].right == 1000, "right to left: right speaker first")
        assertEquals(listOf(widePanel), plan(listOf(PlannedPanel(widePanel, balloons = balloons)), closeUps = false), "setting off")
    }

    @Test
    fun aPanelBigEnoughToReadGetsNoCloseUps() {
        val readable = PixelRect(0, 0, 500, 300)
        val balloons = listOf(PixelRect(20, 20, 120, 80), PixelRect(380, 20, 480, 80))
        assertEquals(listOf(readable), plan(listOf(PlannedPanel(readable, balloons = balloons))))
    }

    @Test
    fun aBalloonInsideAnotherPanelIsLeftToThatPanel() {
        // The wide panel's box reaches into the panel below; the balloon there isn't its own.
        val below = PixelRect(0, 660, 1000, 1500)
        val balloons = listOf(PixelRect(60, 40, 240, 140), PixelRect(760, 670, 940, 690))
        val views = plan(listOf(PlannedPanel(widePanel, balloons = balloons), PlannedPanel(below)))
        assertEquals(listOf(widePanel, below), views, "one speaker of its own: no close-ups")
    }

    @Test
    fun aDividedPanelIsNeverCutThroughABalloon() {
        // A tall splash cut in two: the even split (750) falls inside a balloon, so the cut moves out of it.
        val balloon = 700 until 820
        val cut = cutAt(null, 1500, 0.5f, listOf(balloon))
        assertTrue(cut !in balloon && kotlin.math.abs(cut - 750) <= 0.12 * 1500 + 1, "$cut")
        assertEquals(750, cutAt(null, 1500, 0.5f), "no balloons: the even split")
    }

    // --- sections -------------------------------------------------------------------------------

    /** A plain white page 600 × 900 with dark blocks of "text" at these rows (top until bottom). */
    private fun textPage(vararg rows: IntRange, background: Int = 255, ink: Int = 0): SyntheticPage {
        val page = SyntheticPage(600, 900, background)
        for (r in rows) {
            var y = r.first
            while (y + 6 <= r.last) {
                page.fill(rect(40, y, 560, y + 6), ink)
                y += 10
            }
        }
        return page
    }

    @Test
    fun aPageWithBandsOfContentIsCutIntoSections() {
        val page = textPage(30..250, 330..600, 680..870)
        val sections = findSections(page.gray(), 255)
        assertEquals(3, sections.size, "$sections")
        assertTrue(sections.zipWithNext().all { (a, b) -> a.bottom <= b.top }, "top to bottom")
        assertTrue(sections.all { it.left == 40 && it.right == 560 }, "blank columns trimmed: $sections")
    }

    @Test
    fun aDarkRosterPageIsCutToo() {
        val page = textPage(30..250, 330..600, 680..870, background = 0, ink = 230)
        assertEquals(3, findSections(page.gray(), 0).size)
    }

    @Test
    fun thinBandsAreJoinedAndNoMoreThanFourSectionsAreMade() {
        // Nine short lines of credits, each alone too thin to be a view.
        val rows = (0 until 9).map { 30 + it * 95 until 30 + it * 95 + 40 }.toTypedArray()
        val sections = findSections(textPage(*rows).gray(), 255)
        assertTrue(sections.size in 2..MAX_SECTIONS, "$sections")
        assertTrue(sections.all { it.height >= 0.08 * 900 }, "$sections")
    }

    @Test
    fun aPageNumberAtTheBottomIsNotASection() {
        val page = textPage(30..400, 480..820)
        page.fill(rect(290, 880, 310, 890), 0)
        val sections = findSections(page.gray(), 255)
        assertEquals(2, sections.size, "$sections")
        assertTrue(sections.last().bottom <= 830)
    }

    @Test
    fun aPageWithoutAPlainBorderOrBandsIsNotCut() {
        val page = textPage(30..250, 330..600, 680..870)
        assertEquals(emptyList(), findSections(page.gray(), null), "no background found on its border")
        // A figure running down the whole page: no band crosses it.
        page.fill(rect(500, 0, 560, 900), 40)
        assertEquals(emptyList(), findSections(page.gray(), 255))
    }

    @Test
    fun sectionsThatWouldHardlyShowBiggerAreNotMade() {
        // A page of the screen's shape in two halves right across it: each shows no bigger than the page.
        val page = SyntheticPage(600, 690, 255)
        page.fill(rect(0, 0, 600, 330), 0)
        page.fill(rect(0, 360, 600, 690), 0)
        assertEquals(emptyList(), findSections(page.gray(), 255))
    }

    /** A plain white page of small words (too small for panels) in blocks at these rows. */
    private fun wordsPage(vararg rows: IntRange): SyntheticPage {
        val page = SyntheticPage(600, 900, 255)
        for (r in rows) {
            for (y in r step 10) for (x in 40 until 550 step 18) page.fill(rect(x, y, x + 12, y + 5), 0)
        }
        return page
    }

    @Test
    fun blocksOfWordsAreFoundAsPanelsNotSections() {
        // The panel detectors come first: blocks they can split are panels.
        val look = analysePage(wordsPage(30..250, 330..600, 680..870).color())
        assertEquals(3, look.panels.size)
        assertEquals(emptyList(), look.sections)
    }

    @Test
    fun theAnalysisCutsAPageWithNoPanelsAndThePlannerShowsItAsItIs() {
        // A title line over one big block of text: too big for a panel (a splash), so no panels; two sections.
        val look = analysePage(wordsPage(30..110, 180..820).color())
        assertEquals(emptyList(), look.panels, look.note)
        assertEquals(2, look.sections.size, "${look.note} ${look.candidates}")
        assertEquals(look.sections, look.viewBoxes)
        val views = planViews(look.sections.map { PlannedPanel(it) }, look.crop, 1080, 1240, sections = true)
        assertEquals(look.sections, views)
    }

    @Test
    fun aSectionedPageAlwaysEndsWhole() {
        assertEquals(listOf(0, 1, 2, WHOLE_PAGE), pageSteps(3, wholeFirst = false, wholeLast = false, endsWhole = true))
        assertEquals(listOf(0, 1, 2, WHOLE_PAGE), pageSteps(3, wholeFirst = false, wholeLast = true, endsWhole = true))
        assertEquals(listOf(WHOLE_PAGE, 0, 1, WHOLE_PAGE), pageSteps(2, wholeFirst = true, wholeLast = false, endsWhole = true))
        // Saved place on the closing whole page, and back to it.
        val steps = pageSteps(3, wholeFirst = false, wholeLast = false, endsWhole = true)
        assertEquals(4, savedStepNumber(steps, 3))
        assertEquals(3, openingStep(4, steps))
    }

    // --- unsure pages stay whole ------------------------------------------------------------------

    @Test
    fun aDoubtfulPageStaysWholeWithNoSections() {
        // Three framed panels, the middle one an empty frame: the analysis doubts it.
        val page = SyntheticPage(400, 600, 255)
        page.panel(rect(20, 20, 380, 190), art = 90)
        page.fill(rect(20, 210, 380, 380), 0)
        page.fill(rect(22, 212, 378, 378), 255)
        page.panel(rect(20, 400, 380, 580), art = 90)
        val look = analysePage(page.color())
        assertTrue(look.doubtful, "note: ${look.note}, panels ${look.panels}")
        assertEquals(emptyList(), look.panels)
        assertEquals(emptyList(), look.sections, "a doubtful page is never cut into sections")
        // Panels mode: the whole page first, then what was found.
        val views = planViews(look.panelsToStep.map { PlannedPanel(it) }, look.crop, 1080, 1240, doubtful = true)
        assertEquals(look.crop, views.first())
        assertTrue(views.size > 1)
        val steps = pageSteps(views.size, wholeFirst = true, wholeLast = true, startsWhole = true)
        assertEquals(views.indices.toList() + WHOLE_PAGE, steps, "no second whole page before the first view")
    }

    @Test
    fun aCreditsPageWithArtDownItsSideIsNotCut() {
        // As PanelUpgradeTest's credits page: a tall picture beside a stack of credit boxes. Kept whole.
        val page = SyntheticPage(500, 760, 255)
        page.panel(rect(20, 20, 200, 740), art = 60)
        for (i in 0 until 6) {
            val box = rect(220, 20 + i * 120, 480, 120 + i * 120)
            page.fill(box, 0)
            page.fill(rect(box.left + 2, box.top + 2, box.right - 2, box.bottom - 2), 255)
        }
        val look = analysePage(page.color())
        assertEquals(emptyList(), look.panels)
        assertEquals(emptyList(), look.sections)
    }

    @Test
    fun aPageWithPanelsHasNoSections() {
        val page = SyntheticPage(400, 600, 255)
        page.panel(rect(20, 20, 380, 280), art = 90)
        page.panel(rect(20, 310, 380, 580), art = 90)
        val look = analysePage(page.color())
        assertEquals(2, look.panels.size)
        assertEquals(emptyList(), look.sections)
        assertEquals(look.panels, look.viewBoxes)
    }
}
