package com.thelightphone.reader

import com.thelightphone.reader.comics.ComicFolderItem
import com.thelightphone.reader.comics.ComicItemKind
import com.thelightphone.reader.comics.ComicReadingMode
import com.thelightphone.reader.comics.itemsAfter

/**
 * The comic viewer's overlay (CLAUDE.md 12): what its bars say, and which comic or note comes
 * before and after this one in its folder. Plain Kotlin, unit-tested.
 */

/** "12 / 30": the page shown ([pageIndex], 0-based) out of [pageCount], for the overlay's bottom bar. */
fun pageOfText(pageIndex: Int, pageCount: Int): String = "${pageIndex + 1} / $pageCount"

/** The PAGES button (the page grid) shows only when there's more than one page to pick from, as the slider does. */
fun showsPagesButton(pageCount: Int): Boolean = pageCount > 1

/** The top bar's mode button names the mode in use: tapping it switches to the other one. */
fun modeButtonLabel(mode: ComicReadingMode): String = when (mode) {
    ComicReadingMode.PANELS -> "PANELS"
    ComicReadingMode.FULL_PAGE -> "FULL PAGE"
}

/** The mode the mode button switches to. */
fun otherMode(mode: ComicReadingMode): ComicReadingMode = when (mode) {
    ComicReadingMode.PANELS -> ComicReadingMode.FULL_PAGE
    ComicReadingMode.FULL_PAGE -> ComicReadingMode.PANELS
}

/**
 * The comics and notes before [path] in its folder's [items] (as the folder lists them),
 * nearest first, for the overlay's previous button. Empty when [path] is first, or isn't among them.
 */
fun itemsBefore(items: List<ComicFolderItem>, path: String): List<ComicFolderItem> {
    val index = items.indexOfFirst { it.path == path }
    if (index < 0) return emptyList()
    return items.take(index).filter { it.kind != ComicItemKind.FOLDER }.asReversed()
}

/**
 * The nearest comic or note to [path] in [items], going [forward] or back, that [open] can
 * open ([open] gives null for a comic that can't be opened, so the one past it is tried).
 */
fun <T : Any> neighbourInFolder(
    items: List<ComicFolderItem>,
    path: String,
    forward: Boolean,
    open: (ComicFolderItem) -> T?,
): T? {
    val candidates = if (forward) itemsAfter(items, path) else itemsBefore(items, path)
    return candidates.firstNotNullOfOrNull(open)
}
