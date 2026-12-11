package com.thelightphone.reader.comics

/**
 * The comic viewer's settings, changed from its overlay (CLAUDE.md 12, part 5). One set for
 * every comic. Plain Kotlin, unit-tested.
 */

/**
 * Around a panel in Panels mode, this share of the screen's shorter side is left free on every
 * side. None (the default for a series with nothing saved) fits each view edge to edge.
 */
enum class PanelMargin(val label: String, val fraction: Float) {
    NONE("None", 0f),
    TIGHT("Tight", 0.01f),
    NORMAL("Normal", PANEL_MARGIN_FRACTION),
    ROOMY("Roomy", 0.06f);

    val previous: PanelMargin? get() = entries.getOrNull(ordinal - 1)
    val next: PanelMargin? get() = entries.getOrNull(ordinal + 1)

    companion object {
        val DEFAULT = NONE
        fun fromSavedName(name: String?): PanelMargin = entries.firstOrNull { it.name == name } ?: DEFAULT
    }
}

/** How the move from one panel to the next is drawn: a jump, or a slide over [moveMs]. */
enum class PanelTransition(val label: String, val moveMs: Int) {
    OFF("Off", 0),
    FAST("Fast", 150),
    SMOOTH("Smooth", PANEL_MOVE_MS);

    val previous: PanelTransition? get() = entries.getOrNull(ordinal - 1)
    val next: PanelTransition? get() = entries.getOrNull(ordinal + 1)

    companion object {
        val DEFAULT = SMOOTH
        fun fromSavedName(name: String?): PanelTransition = entries.firstOrNull { it.name == name } ?: DEFAULT
    }
}

/**
 * [rotateSpreads]: in Full page mode, a two-page spread is shown turned a quarter turn to fill
 * the screen. [cropMargins]: each page's blank border is cut off (both modes). [direction]:
 * left to right, or right to left (manga). [spreads]: whether wide pages count as spreads.
 * [autoAdvance]: at the end of a comic, the next one in the folder opens straight away.
 * [groupSmallPanels]: in Panels mode, tiny panels side by side are shown together ([planViews]).
 * [hideRestOfPage]: in Panels mode, everything outside the view shown is drawn black.
 * [wholePageFirst] / [wholePageLast]: in Panels mode, a page is shown whole before its first
 * view / after its last, as a step of its own that waits for a tap ([pageSteps]).
 * [closeUps]: in Panels mode, a wide panel with speakers far apart gets a close-up round each
 * one after it ([closeUps]). [pageSections]: in Panels mode, a page with no panels on a plain
 * background is shown a band at a time, then whole ([findSections]).
 *
 * [margin], [rotateSpreads], [direction] and [spreads] are remembered per series (the comic's
 * folder), the rest for every comic. Clean up scans isn't here: it's remembered per folder ([CleanUp]).
 */
data class ComicViewSettings(
    val margin: PanelMargin = PanelMargin.DEFAULT,
    val transition: PanelTransition = PanelTransition.DEFAULT,
    val rotateSpreads: Boolean = false,
    val cropMargins: Boolean = true,
    val direction: ReadingDirection = ReadingDirection.DEFAULT,
    val spreads: SpreadSetting = SpreadSetting.DEFAULT,
    val autoAdvance: Boolean = false,
    val groupSmallPanels: Boolean = true,
    val hideRestOfPage: Boolean = true,
    val wholePageFirst: Boolean = false,
    val wholePageLast: Boolean = true,
    val closeUps: Boolean = true,
    val pageSections: Boolean = true,
)
