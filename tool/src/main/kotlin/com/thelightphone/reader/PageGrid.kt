package com.thelightphone.reader

/**
 * The comic viewer's page grid (CLAUDE.md 12, "Page grid"): which page sits in which row,
 * which thumbnails to make next, which page is marked as the one being read, and the names of
 * the thumbnail files. Plain Kotlin, unit-tested. Pages are counted from 0 here, as in the
 * viewer; the words shown count from 1.
 */

/** Thumbnails in each row of the grid. */
const val GRID_COLUMNS = 3

/** Rows below the ones on screen whose thumbnails are made ahead, so scrolling down finds them ready. */
const val GRID_ROWS_AHEAD = 2

/** Rows above the ones on screen made too (after those below), for a short scroll back up. */
const val GRID_ROWS_BEHIND = 1

/** At most this many thumbnails are kept in memory; others are read again from their file. */
const val MAX_THUMBNAILS_IN_MEMORY = 36

/** A thumbnail fits inside this box (pixels): about the size it's drawn at in the grid. */
const val THUMBNAIL_WIDTH_PX = 280
const val THUMBNAIL_HEIGHT_PX = 320

/**
 * Bump when the thumbnails change (their size, say): each comic's old thumbnail folder is then
 * deleted the next time its grid opens, and the thumbnails are made again as they're shown.
 */
const val THUMBNAIL_VERSION = 1

/** How many rows a comic of [pageCount] pages fills. */
fun gridRowCount(pageCount: Int): Int = (pageCount.coerceAtLeast(0) + GRID_COLUMNS - 1) / GRID_COLUMNS

/** The row page [pageIndex] sits in. */
fun gridRowOf(pageIndex: Int): Int = pageIndex.coerceAtLeast(0) / GRID_COLUMNS

/** The pages in [row], left to right (the last row may hold fewer than [GRID_COLUMNS]). */
fun pagesInGridRow(row: Int, pageCount: Int): IntRange {
    val first = row * GRID_COLUMNS
    val last = minOf(first + GRID_COLUMNS, pageCount) - 1
    return if (row < 0 || first >= pageCount) IntRange.EMPTY else first..last
}

/** The row the grid opens on (at the top of the screen): the one holding the page being read. */
fun gridOpeningRow(currentPage: Int, pageCount: Int): Int =
    if (pageCount <= 0) 0 else gridRowOf(currentPage.coerceIn(0, pageCount - 1))

/** True for the page being read, the one the grid marks. */
fun isCurrentGridPage(pageIndex: Int, currentPage: Int): Boolean = pageIndex == currentPage

/** The words under a thumbnail: its page number, and "Now" for the page being read ("12 · Now"). */
fun gridPageLabel(pageIndex: Int, currentPage: Int): String {
    val number = (pageIndex + 1).toString()
    return if (isCurrentGridPage(pageIndex, currentPage)) "$number · Now" else number
}

/**
 * The pages whose thumbnails are wanted, the most wanted first: the rows on screen
 * ([firstVisibleRow] to [lastVisibleRow]) top to bottom, then [ahead] rows below them, then
 * [behind] rows above them (nearest first). Nothing outside the comic.
 */
fun thumbnailOrder(
    firstVisibleRow: Int,
    lastVisibleRow: Int,
    pageCount: Int,
    ahead: Int = GRID_ROWS_AHEAD,
    behind: Int = GRID_ROWS_BEHIND,
): List<Int> {
    val lastRow = gridRowCount(pageCount) - 1
    if (lastRow < 0) return emptyList()
    val first = firstVisibleRow.coerceIn(0, lastRow)
    val last = lastVisibleRow.coerceIn(first, lastRow)
    val rows = (first..last) + (last + 1..minOf(last + ahead, lastRow)) + (first - 1 downTo maxOf(first - behind, 0))
    return rows.flatMap { pagesInGridRow(it, pageCount) }
}

/** The next thumbnail to make or read: the first page in [order] not [done] yet (made, or found unreadable). Null when all are done. */
fun nextThumbnail(order: List<Int>, done: Set<Int>): Int? = order.firstOrNull { it !in done }

/**
 * Which thumbnails to drop from memory: with [keptOldestFirst] over [max], the oldest that
 * aren't [wanted] now go first, until [max] are left (wanted ones go last, oldest first).
 */
fun thumbnailsToDrop(keptOldestFirst: List<Int>, wanted: Collection<Int>, max: Int = MAX_THUMBNAILS_IN_MEMORY): List<Int> {
    val extra = keptOldestFirst.size - max
    if (extra <= 0) return emptyList()
    val wantedSet = wanted.toSet()
    val (notWanted, stillWanted) = keptOldestFirst.partition { it !in wantedSet }
    return (notWanted + stillWanted).take(extra)
}

/** The folder in a comic's cache folder that holds its thumbnails, for [version]. */
fun thumbnailFolderName(version: Int = THUMBNAIL_VERSION): String = "thumbnails-$version"

/** True for a thumbnail folder of an older (or newer) version than this one: it can go. */
fun isOtherThumbnailFolder(name: String): Boolean =
    name.startsWith("thumbnails-") && name != thumbnailFolderName()

/** Page [pageIndex]'s thumbnail file: "0001.jpg" for the first page. */
fun thumbnailFileName(pageIndex: Int): String = (pageIndex + 1).toString().padStart(4, '0') + ".jpg"
