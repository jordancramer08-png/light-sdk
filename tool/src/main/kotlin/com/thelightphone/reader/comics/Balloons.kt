package com.thelightphone.reader.comics

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Speech balloons and close-ups (CLAUDE.md 12, "Close-ups"; Marvel study gap #13). Plain Kotlin,
 * tested on the PC.
 *
 * A balloon is a patch of white with lettering in it: a piece of near-white pixels that, with
 * the holes inside it filled, mostly fills its box (round or square), holding at least
 * [MIN_LETTER_PIECES] small dark pieces (letters and words) that are small next to it. White art
 * (sky, a shirt) has no lettering in it, so it isn't taken.
 *
 * A wide panel with balloons far apart gets close-ups: after the whole panel, one view as tall
 * as the panel and the screen's shape, round each group of balloons (the speaker is usually
 * under or beside their balloon), in reading order.
 */

/** Balloon white: at least this light on the leveled page. */
private const val BALLOON_WHITE = 215

/** Lettering: its pieces average at most this light (letters shrunk to 800 px are gray at their edges: about 125-135 on real pages, art inside white about 200). */
private const val LETTER_DARK = 150

/** At least this many letter (or word) pieces inside. */
const val MIN_LETTER_PIECES = 5

/** A balloon's white, with its holes, fills at least this share of its box. */
private const val BALLOON_FILL = 0.45

/** Its holes (the lettering) are this share of it, at least and at most. */
private const val MIN_LETTER_SHARE = 0.1
private const val MAX_LETTER_SHARE = 0.5

/** No one hole is more than this share of it (a drawn face inside white isn't lettering). */
private const val MAX_HOLE_SHARE = 0.2

/** Letters are at most this share of the balloon's height (the middle piece's height)... */
private const val MAX_LETTER_HEIGHT = 0.45

/** ...and at most this share of the page's height. */
private const val MAX_LETTER_PAGE_SHARE = 0.03

/** A balloon is at least this many pixels, and this share of its panel... */
private const val MIN_BALLOON_PIXELS = 100
private const val MIN_BALLOON_SHARE = 0.002

/** ...and at most this share of its panel. */
private const val MAX_BALLOON_SHARE = 0.3

/**
 * The balloons inside [panel] on [gray] (the page made small and leveled, [leveledGray]), in
 * [gray]'s pixels, top to bottom.
 */
fun findBalloons(gray: GrayImage, panel: PixelRect): List<PixelRect> =
    balloonCandidates(gray, panel).filter { it.second == null }.map { it.first }.sortedBy { it.top }

/** Every white piece big enough to be a balloon inside [panel], with why it isn't one (null = it is). For [findBalloons] and the PC report. */
internal fun balloonCandidates(gray: GrayImage, panel: PixelRect): List<Pair<PixelRect, String?>> {
    val box = PixelRect(max(0, panel.left), max(0, panel.top), min(gray.width, panel.right), min(gray.height, panel.bottom))
    if (box.isEmpty) return emptyList()
    val w = box.width
    val h = box.height
    val white = BooleanArray(w * h) { gray[box.left + it % w, box.top + it / w] >= BALLOON_WHITE }
    val label = IntArray(w * h) { -1 }
    val balloons = mutableListOf<Pair<PixelRect, String?>>()
    val minArea = max(MIN_BALLOON_PIXELS, (MIN_BALLOON_SHARE * w * h).roundToInt())
    val maxArea = MAX_BALLOON_SHARE * w * h
    var next = 0
    val queue = IntArray(w * h)
    for (start in white.indices) {
        if (!white[start] || label[start] >= 0) continue
        val id = next++
        var head = 0
        var tail = 0
        queue[tail++] = start
        label[start] = id
        var left = w
        var top = h
        var right = 0
        var bottom = 0
        while (head < tail) {
            val i = queue[head++]
            val x = i % w
            val y = i / w
            left = min(left, x); right = max(right, x + 1); top = min(top, y); bottom = max(bottom, y + 1)
            fun visit(j: Int) {
                if (white[j] && label[j] < 0) { label[j] = id; queue[tail++] = j }
            }
            if (x > 0) visit(i - 1)
            if (x < w - 1) visit(i + 1)
            if (y > 0) visit(i - w)
            if (y < h - 1) visit(i + w)
        }
        val area = tail
        if (area < minArea) continue
        val piece = PixelRect(left, top, right, bottom)
        val why = if (area > maxArea) "too big" else balloonDoubt(gray, box, label, id, area, piece)
        balloons += piece.movedBy(box.left, box.top) to why
    }
    return balloons
}

/**
 * Whether white piece [id] (of [area] pixels, box [piece] in [box]'s pixels) is a balloon: the
 * pixels inside it that aren't it (not reachable from its box's edge) are its holes, and they
 * must look like lettering.
 */
private fun balloonDoubt(gray: GrayImage, box: PixelRect, label: IntArray, id: Int, area: Int, piece: PixelRect): String? {
    val pw = piece.width
    val ph = piece.height
    if (pw < 8 || ph < 6) return "too small"
    val stride = box.width
    fun inPiece(x: Int, y: Int) = label[(piece.top + y) * stride + piece.left + x] == id
    // Flood the not-white pixels from the piece box's edge: whatever isn't reached is a hole.
    val outside = BooleanArray(pw * ph)
    val queue = IntArray(pw * ph)
    var tail = 0
    for (x in 0 until pw) for (y in intArrayOf(0, ph - 1)) if (!inPiece(x, y) && !outside[y * pw + x]) { outside[y * pw + x] = true; queue[tail++] = y * pw + x }
    for (y in 0 until ph) for (x in intArrayOf(0, pw - 1)) if (!inPiece(x, y) && !outside[y * pw + x]) { outside[y * pw + x] = true; queue[tail++] = y * pw + x }
    var head = 0
    while (head < tail) {
        val i = queue[head++]
        val x = i % pw
        val y = i / pw
        for ((nx, ny) in arrayOf(x - 1 to y, x + 1 to y, x to y - 1, x to y + 1)) {
            if (nx !in 0 until pw || ny !in 0 until ph) continue
            val j = ny * pw + nx
            if (!outside[j] && !inPiece(nx, ny)) { outside[j] = true; queue[tail++] = j }
        }
    }
    // The holes, as pieces (8-connected, so a letter's strokes stay one).
    val seen = BooleanArray(pw * ph)
    val heights = mutableListOf<Int>()
    var holeArea = 0
    var biggest = 0
    var darkness = 0L
    for (start in 0 until pw * ph) {
        if (outside[start] || seen[start] || inPiece(start % pw, start / pw)) continue
        var top = ph
        var bottom = 0
        var count = 0
        head = 0
        tail = 0
        queue[tail++] = start
        seen[start] = true
        while (head < tail) {
            val i = queue[head++]
            val x = i % pw
            val y = i / pw
            count++
            top = min(top, y); bottom = max(bottom, y + 1)
            darkness += gray[box.left + piece.left + x, box.top + piece.top + y]
            for (dy in -1..1) for (dx in -1..1) {
                val nx = x + dx
                val ny = y + dy
                if (nx !in 0 until pw || ny !in 0 until ph) continue
                val j = ny * pw + nx
                if (!seen[j] && !outside[j] && !inPiece(nx, ny)) { seen[j] = true; queue[tail++] = j }
            }
        }
        heights += bottom - top
        holeArea += count
        biggest = max(biggest, count)
    }
    val filled = area + holeArea
    val middleHeight = heights.sortedDescending().getOrElse(heights.size / 2) { 0 }
    val stats = "fill ${filled * 100 / (pw * ph)}%, ${heights.size} holes, letters ${holeArea * 100 / filled}%, biggest ${biggest * 100 / filled}%, " +
        "dark ${if (holeArea == 0) 0 else darkness / holeArea}, height $middleHeight of $ph"
    return when {
        filled < BALLOON_FILL * pw * ph -> "not round: $stats"
        heights.size < MIN_LETTER_PIECES -> "no lettering: $stats"
        holeArea < MIN_LETTER_SHARE * filled || holeArea > MAX_LETTER_SHARE * filled -> "lettering share: $stats"
        biggest > MAX_HOLE_SHARE * filled -> "big hole: $stats"
        darkness > LETTER_DARK.toLong() * holeArea -> "not dark: $stats"
        middleHeight > max(3.0, MAX_LETTER_HEIGHT * ph) || middleHeight > MAX_LETTER_PAGE_SHARE * gray.height -> "tall letters: $stats"
        else -> null
    }
}

/** A panel gets close-ups only when it shows smaller than this (zoom over the fitted page): bigger, its lettering is readable already. */
const val CLOSE_UP_UNLESS_ZOOM = 2.0f

/** A close-up narrower than this share of its panel; wider, it hardly shows more than the panel. */
const val CLOSE_UP_MAX_SHARE = 0.7f

/**
 * The close-ups of [panel] (page pixels) round its [balloons] (page pixels), in reading order
 * ([rightToLeft] reads them from the right); empty when there are fewer than 2 or they wouldn't
 * show it bigger. [roomShape] is the screen's room, width over height. Each is the panel's full
 * height and as wide as that height at the screen's shape (wider when its balloons need it),
 * centred on its balloons and kept inside the panel.
 */
fun closeUps(panel: PixelRect, balloons: List<PixelRect>, roomShape: Float, rightToLeft: Boolean = false): List<PixelRect> {
    if (balloons.size < 2) return emptyList()
    val strip = (panel.height * roomShape).roundToInt()
    val maxWidth = CLOSE_UP_MAX_SHARE * panel.width
    if (strip > maxWidth) return emptyList()
    // Group balloons left to right while a group still fits in one strip.
    val groups = mutableListOf<PixelRect>()
    for (b in balloons.sortedBy { it.left + it.right }) {
        val last = groups.lastOrNull()
        val joined = last?.let { union(it, b) }
        if (joined != null && (joined.width <= strip || overlapsAcross(last, b))) groups[groups.lastIndex] = joined else groups += b
    }
    if (groups.size < 2) return emptyList()
    val views = groups.map { g ->
        val width = max(strip, g.width)
        val left = ((g.left + g.right) / 2 - width / 2).coerceIn(panel.left, max(panel.left, panel.right - width))
        PixelRect(left, panel.top, min(panel.right, left + width), panel.bottom)
    }
    if (views.any { it.width > maxWidth }) return emptyList()
    return if (rightToLeft) views.reversed() else views
}

/** True when [b] starts before [a] ends, across (balloons stacked one over the other belong together). */
private fun overlapsAcross(a: PixelRect, b: PixelRect) = b.left < a.right
