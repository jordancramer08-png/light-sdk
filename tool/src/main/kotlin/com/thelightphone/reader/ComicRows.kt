package com.thelightphone.reader

import com.thelightphone.reader.comics.ComicDetails
import com.thelightphone.reader.comics.ComicField
import com.thelightphone.reader.comics.ComicFolderItem
import com.thelightphone.reader.comics.ComicItemKind
import com.thelightphone.reader.comics.cleanComicTitle
import com.thelightphone.reader.comics.comicPathOf
import com.thelightphone.reader.comics.comicSlug
import com.thelightphone.reader.comics.parentPath
import com.thelightphone.reader.data.ComicMeta
import com.thelightphone.reader.data.ComicPosition
import java.text.NumberFormat
import java.time.Month
import java.time.ZoneId
import java.time.format.TextStyle
import java.util.Locale

/**
 * What the Comics section shows, worked out in plain Kotlin so it can be unit-tested on the
 * PC (CLAUDE.md 12). No Android or Compose here.
 */

/** The two halves of the Library, switched with the bar at the bottom. */
enum class LibrarySection {
    BOOKS,
    COMICS;

    companion object {
        val DEFAULT = BOOKS

        /** Turns a saved name back into a section; anything unknown means Books. */
        fun fromSavedName(name: String?): LibrarySection = entries.firstOrNull { it.name == name } ?: DEFAULT
    }
}

/** One row in a comics folder (or a list's comics). */
sealed interface ComicEntry {
    val path: String
    val title: String

    /** A subfolder; [summary] is "3 folders · 12 comics". */
    data class Folder(override val path: String, override val title: String, val summary: String) : ComicEntry

    /** A comic. [meta] is null until the CBZ has been read the first time. */
    data class Comic(
        override val path: String,
        override val title: String,
        val meta: ComicMeta?,
        val position: ComicPosition?,
        val status: ReadingStatus,
    ) : ComicEntry {
        val slug: String get() = comicSlug(path)
        val canOpen: Boolean get() = meta?.canOpen == true
        val pagesText: String get() = comicPagesText(meta)
        val progressText: String get() = comicProgressText(meta, position, status)

        /** True when the row shows "Page N of M" or "Finished" (drawn in the theme's accent). */
        val isStarted: Boolean get() = canOpen && (position != null || status == ReadingStatus.FINISHED)

        /** How far in, for the bar under the cover; null when there's no bar (see [comicProgressFraction]). */
        val progressFraction: Float? get() = comicProgressFraction(meta, position, status)
    }

    /** A note file (.txt) sitting beside the comics. */
    data class Note(override val path: String, override val title: String) : ComicEntry
}

/** What "Next in folder" opens at the end of a comic: the next comic or note in its folder. */
sealed interface NextInFolder {
    val title: String

    data class Comic(val meta: ComicMeta, override val title: String) : NextInFolder

    data class Note(val path: String, override val title: String) : NextInFolder
}

/** A comic's row from what's known about it now. */
fun comicEntry(
    path: String,
    meta: ComicMeta?,
    positions: Map<String, ComicPosition>,
    statuses: Map<String, ReadingStatus>,
): ComicEntry.Comic {
    val slug = comicSlug(path)
    return ComicEntry.Comic(
        path = path,
        title = cleanComicTitle(path.substringAfterLast('/')),
        meta = meta,
        position = positions[slug],
        status = statuses[slug] ?: ReadingStatus.DEFAULT,
    )
}

/** The comic's page count line: "30 pages"; "Preparing…" until it's been read; "Can't open" for a bad file. */
fun comicPagesText(meta: ComicMeta?): String = when {
    meta == null -> "Preparing…"
    meta.problem -> "Can't open"
    meta.pageCount == 1 -> "1 page"
    else -> "${meta.pageCount} pages"
}

/** "Not started", "Page 12 of 30" or "Finished". */
fun comicProgressText(meta: ComicMeta?, position: ComicPosition?, status: ReadingStatus): String = when {
    meta?.problem == true -> ""
    status == ReadingStatus.FINISHED -> ReadingStatus.FINISHED.label
    position == null -> "Not started"
    meta == null -> "Page ${position.page}"
    else -> "Page ${position.page.coerceIn(1, meta.pageCount.coerceAtLeast(1))} of ${meta.pageCount}"
}

/**
 * How far into the comic its saved page is, 0 to 1 ("Page 12 of 30" = 0.4), for the bar under
 * a row's cover. Null (no bar) unless the comic is partway: not started, Finished, not read
 * yet or a bad file have none. The row's text always says the same in words.
 */
fun comicProgressFraction(meta: ComicMeta?, position: ComicPosition?, status: ReadingStatus): Float? {
    if (meta == null || meta.problem || position == null || status == ReadingStatus.FINISHED) return null
    val pages = meta.pageCount.coerceAtLeast(1)
    return position.page.coerceIn(1, pages).toFloat() / pages
}

/**
 * The header at the top of a comics folder (CLAUDE.md 12, "Folder header"): the comic that
 * CONTINUE (or START, when nothing in the folder was opened yet) opens, and "12 comics · 3
 * finished".
 */
data class FolderHeader(val comic: ComicEntry.Comic, val starting: Boolean, val countText: String) {
    /** The accent label above the comic's title. */
    val label: String get() = if (starting) "Start reading" else "Continue reading"

    /** The bottom bar's button. */
    val buttonText: String get() = if (starting) "START" else "CONTINUE"
}

/** Which comic a folder's header opens, and whether that is a start (nothing opened yet). */
data class FolderTarget(val path: String, val starting: Boolean)

/**
 * The comic a folder's CONTINUE opens: the one opened last among the comics in [folder] or
 * the folders under it (by the saved place's time). If that one is Finished, the comic after
 * it in [comicsInOrder] (the folder's own comics, as shown) instead; it stays when there is
 * none after it. Nothing opened yet: the folder's first comic, as a start. Null when there is
 * neither.
 */
fun folderTarget(
    folder: String,
    comicsInOrder: List<String>,
    positions: Collection<ComicPosition>,
    statuses: Map<String, ReadingStatus>,
    exists: (String) -> Boolean,
): FolderTarget? {
    val inFolder = positions.filter { comicPathOf(it.slug)?.startsWith("$folder/") == true }
    val last = lastOpenedComicPath(inFolder, exists)
        ?: return comicsInOrder.firstOrNull()?.let { FolderTarget(it, starting = true) }
    if (statuses[comicSlug(last)] != ReadingStatus.FINISHED) return FolderTarget(last, starting = false)
    val next = comicsInOrder.dropWhile { it != last }.drop(1).firstOrNull()
    return FolderTarget(next ?: last, starting = false)
}

/** "12 comics · 3 finished" for a folder's own comics; a folder holding only folders gets [otherwise]. */
fun folderHeaderCountText(comics: Int, finished: Int, otherwise: String): String = when (comics) {
    0 -> otherwise
    1 -> "1 comic · $finished finished"
    else -> "$comics comics · $finished finished"
}

/** The comic that was opened last: the latest saved place among [positions] whose comic [exists]. */
fun lastOpenedComicPath(positions: Collection<ComicPosition>, exists: (String) -> Boolean): String? =
    positions
        .sortedByDescending { it.updatedAt }
        .firstNotNullOfOrNull { position -> comicPathOf(position.slug)?.takeIf(exists) }

/** A folder's items as rows, with whatever comic details are already cached. */
fun comicEntries(
    items: List<ComicFolderItem>,
    metas: Map<String, ComicMeta>,
    positions: Map<String, ComicPosition>,
    statuses: Map<String, ReadingStatus>,
    folderSummary: (String) -> String,
): List<ComicEntry> = items.map { item ->
    when (item.kind) {
        ComicItemKind.FOLDER -> ComicEntry.Folder(item.path, item.title, folderSummary(item.path))
        ComicItemKind.COMIC -> comicEntry(item.path, metas[item.path], positions, statuses)
        ComicItemKind.NOTE -> ComicEntry.Note(item.path, item.title)
    }
}

/** The details rows for a comic, top to bottom (the title and folder are drawn above them). */
fun comicDetailRows(
    meta: ComicMeta,
    position: ComicPosition?,
    status: ReadingStatus,
    locale: Locale = Locale.getDefault(),
    zone: ZoneId = ZoneId.systemDefault(),
): List<DetailRow> = listOf(
    DetailRow("Pages", NumberFormat.getIntegerInstance(locale).format(meta.pageCount)),
    DetailRow("Progress", comicProgressText(meta, position, status)),
    DetailRow("Folder", parentPath(meta.path).ifEmpty { "Comics" }),
    DetailRow("File", meta.path.substringAfterLast('/')),
    DetailRow("File size", fileSizeText(meta.source.size)),
    DetailRow("Added", dateText(meta.source.modified, locale, zone)),
    DetailRow("Last read", position?.let { dateText(it.updatedAt, locale, zone) } ?: "Not yet"),
)

// --- Comic Details' top part (CLAUDE.md 12, "Comic details") ---------------------------------

/**
 * The comic's heading: "Action Comics #1", "Batman Vol. 2 #1"; the story title when there's
 * no series; else [fallback] (the title from the file name).
 */
fun comicHeading(details: ComicDetails, fallback: String): String {
    val series = details.series ?: return details.title ?: fallback
    val volume = details.volume?.let { " Vol. $it" }.orEmpty()
    val issue = details.issue?.let { " #$it" }.orEmpty()
    return series + volume + issue
}

/** The story title under the heading, when the heading doesn't already show it. */
fun comicStoryTitle(details: ComicDetails): String? = details.title?.takeIf { details.series != null }

/** "June 1938" or "1938"; null when the year isn't known. */
fun comicDateText(details: ComicDetails, locale: Locale = Locale.getDefault()): String? {
    val year = details.year ?: return null
    val month = details.month ?: return year.toString()
    return "${Month.of(month).getDisplayName(TextStyle.FULL, locale)} $year"
}

/** Writer, Artist(s) and Publisher rows; each left out when it isn't known. */
fun comicCreditRows(details: ComicDetails): List<DetailRow> = listOfNotNull(
    details.writer?.let { DetailRow("Writer", it) },
    details.artists.takeIf { it.isNotEmpty() }?.let { DetailRow(if (it.size == 1) "Artist" else "Artists", it.joinToString(", ")) },
    details.publisher?.let { DetailRow("Publisher", it) },
)

/**
 * "From ComicInfo.xml and the file name.": where the details at the top came from, best
 * first. The page count isn't one of them (the Pages row counts the pages in the CBZ).
 */
fun comicDetailsSourceText(details: ComicDetails): String {
    val labels = (details.source - ComicField.PAGE_COUNT).values.distinct().sorted().map { it.label }
    val joined = when (labels.size) {
        0 -> return ""
        1 -> labels[0]
        else -> labels.dropLast(1).joinToString(", ") + " and " + labels.last()
    }
    return "From $joined."
}
