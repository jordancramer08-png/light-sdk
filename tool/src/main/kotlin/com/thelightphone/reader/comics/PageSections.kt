package com.thelightphone.reader.comics

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Page sections (CLAUDE.md 12, "Sections"; Marvel study gap #14): a page with no panels, such as
 * a recap and credits page or a character roster, cut into a few bands of content shown one at
 * a time, then the whole page. Plain Kotlin, tested on the PC.
 *
 * Only a page on plain paper (or a plain dark background) all round is cut, and only along
 * bands of that background running right across the page. The bands' pieces are joined until
 * 2 to [MAX_SECTIONS] are left, none thinner than [MIN_SECTION_SHARE] of the page; each must
 * show at least [MIN_SECTION_ZOOM] times bigger than the whole page, else the page stays whole.
 */

/** At most this many sections on a page. */
const val MAX_SECTIONS = 4

/** A section must show at least this much bigger than the whole page fitted, else it isn't worth a tap. */
const val MIN_SECTION_ZOOM = 1.25f

/** A band of background at least this share of the page's height splits it. */
private const val MIN_BAND_SHARE = 0.015

/** A line counts as background when at most this share of it isn't (specks, scan dust). */
private const val BAND_INK_SHARE = 0.004

/** Background here is within this of the background's gray (tighter than a panel gutter: pale art isn't paper). */
private const val SECTION_TOLERANCE = 40

/** A section thinner than this share of the page's height is joined to a neighbour (a line of credits alone isn't a view). */
private const val MIN_SECTION_SHARE = 0.08

/** A piece at the page's top or bottom with less ink than this share of the page is a page number or running head: left out. */
private const val SPECK_INK_SHARE = 0.002

/**
 * The sections of [content] (the page's crop, leveled gray), top to bottom, in its own pixels;
 * empty when the page shouldn't be cut. [background] is the gray read off the page's border
 * ([gutterLevel]), null when it has none (art running off the page: never cut). [screenWidth] ×
 * [screenHeight] is the screen the sections are for.
 */
fun findSections(
    content: GrayImage,
    background: Int?,
    screenWidth: Int = PHONE_SCREEN_WIDTH,
    screenHeight: Int = PHONE_SCREEN_HEIGHT,
): List<PixelRect> {
    if (background == null) return emptyList()
    val ink = BooleanArray(content.width * content.height) { i ->
        val level = content.pixels[i].toInt() and 0xFF
        if (background >= 128) level < background - SECTION_TOLERANCE else level > background + SECTION_TOLERANCE
    }
    var pieces = contentPieces(ink, content.width, content.height)
    val pageInk = SPECK_INK_SHARE * content.width * content.height
    pieces = pieces.filterIndexed { i, piece -> !(piece.ink < pageInk && (i == 0 || i == pieces.lastIndex)) }
    if (pieces.size < 2) return emptyList()
    val fit = min(screenWidth.toFloat() / content.width, screenHeight.toFloat() / content.height)
    fun zoomOf(box: PixelRect) = min(screenWidth / (box.width * fit), screenHeight / (box.height * fit))
    val minHeight = MIN_SECTION_SHARE * content.height
    val boxes = pieces.map { it.box }.toMutableList()
    while (boxes.size > 1) {
        val tooMany = boxes.size > MAX_SECTIONS
        val thin = boxes.indexOfFirst { it.height < minHeight }
        if (!tooMany && thin < 0) break
        // Join the neighbours that lose least: those whose joined box still shows biggest.
        val pairs = if (!tooMany) listOf(thin - 1, thin).filter { it >= 0 && it + 1 < boxes.size } else boxes.indices.toList().dropLast(1)
        val best = pairs.maxBy { zoomOf(union(boxes[it], boxes[it + 1])) }
        boxes[best] = union(boxes[best], boxes[best + 1])
        boxes.removeAt(best + 1)
    }
    if (boxes.size < 2 || boxes.any { zoomOf(it) < MIN_SECTION_ZOOM }) return emptyList()
    return boxes
}

/** A run of lines with content between two bands of background: its box (blank columns trimmed) and how many ink pixels it holds. */
private class Piece(val box: PixelRect, val ink: Int)

/** The runs of content lines between bands of background at least [MIN_BAND_SHARE] of the height thick, top to bottom. */
private fun contentPieces(ink: BooleanArray, width: Int, height: Int): List<Piece> {
    val rowInk = IntArray(height) { y -> (0 until width).count { ink[y * width + it] } }
    val blankRow = BooleanArray(height) { rowInk[it] <= BAND_INK_SHARE * width }
    val minBand = max(2, (MIN_BAND_SHARE * height).roundToInt())
    val pieces = mutableListOf<Piece>()
    var y = 0
    while (y < height) {
        if (blankRow[y]) { y++; continue }
        // A piece runs on until a band of at least minBand blank lines.
        val top = y
        var bottom = y
        var blanks = 0
        while (y < height && blanks < minBand) {
            if (blankRow[y]) blanks++ else { blanks = 0; bottom = y + 1 }
            y++
        }
        pieces += piece(ink, width, top, bottom)
    }
    return pieces
}

private fun piece(ink: BooleanArray, width: Int, top: Int, bottom: Int): Piece {
    val colInk = IntArray(width)
    var total = 0
    for (y in top until bottom) for (x in 0 until width) if (ink[y * width + x]) { colInk[x]++; total++ }
    val left = colInk.indexOfFirst { it > 0 }.coerceAtLeast(0)
    val right = (colInk.indexOfLast { it > 0 } + 1).coerceAtLeast(left + 1)
    return Piece(PixelRect(left, top, right, bottom), total)
}
