package com.thelightphone.reader

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import com.thelightphone.reader.data.ComicMeta
import com.thelightphone.sdk.ui.LightIcons
import com.thelightphone.sdk.ui.LightLazyScrollView
import com.thelightphone.sdk.ui.LightProgressBar
import com.thelightphone.sdk.ui.LightText
import com.thelightphone.sdk.ui.LightTextVariant
import com.thelightphone.sdk.ui.LightThemeTokens
import com.thelightphone.sdk.ui.gridUnitsAsDp
import com.thelightphone.sdk.ui.lightClickable
import java.io.File

/**
 * Each comics row is this tall (grid units), divider included: a large cover with room for
 * the progress bar under it, so about two and a half rows show at once. Every row (folder,
 * note, header) is the same height: the lazy list needs that.
 */
const val COMIC_ROW_GRID_UNITS = 10f

/** The cover at the left of a comics row: 2:3, like a comic. */
private const val COMIC_COVER_WIDTH_GRID_UNITS = 5.6f
private const val COMIC_COVER_HEIGHT_GRID_UNITS = 8.4f

/** The space under the cover: a gap, then the progress bar (the bar is 0.5 units tall). */
private const val BAR_GAP_GRID_UNITS = 0.4f
private const val BAR_SPACE_GRID_UNITS = 0.5f
private const val COVER_TEXT_GAP_GRID_UNITS = 0.75f

/**
 * A comics folder's rows (or a list's comics): subfolders (an arrow block, name, "3 folders ·
 * 12 comics"), comics (cover, title, page count, progress, and a bar under the cover when
 * partway) and notes (a pencil block, title, "Note"). Only the rows on screen are drawn.
 * The first row, when there is one, is highlighted with the accent: the top folder's
 * [ComicFolderState.continueReading], or a subfolder's [ComicFolderState.header].
 */
@Composable
fun ComicEntryList(
    state: ComicFolderState,
    coverFile: (ComicMeta) -> File,
    onOpen: (ComicEntry) -> Unit,
    modifier: Modifier = Modifier,
) {
    val entries = state.entries
    LightLazyScrollView(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 1f.gridUnitsAsDp()),
        uniformItemHeightGridUnits = COMIC_ROW_GRID_UNITS,
    ) {
        val highlighted = state.header?.comic ?: state.continueReading
        if (highlighted != null) {
            item(key = "first:" + highlighted.path) {
                HighlightedRow(highlighted, coverFile, showDivider = entries.isNotEmpty(), onOpen = onOpen) {
                    val header = state.header
                    if (header != null) HeaderText(header) else ContinueRowText(highlighted.title, highlighted.progressText)
                }
            }
        }
        itemsIndexed(entries, key = { _, entry -> entry.path }) { index, entry ->
            // A comic that can't be read (or isn't read yet) isn't tappable; the row says why.
            val canTap = entry !is ComicEntry.Comic || entry.canOpen
            UniformRow(
                heightGridUnits = COMIC_ROW_GRID_UNITS,
                showDivider = index != entries.lastIndex,
                modifier = if (canTap) Modifier.lightClickable { onOpen(entry) } else Modifier,
            ) {
                ComicCoverAndText(cover = { size -> EntryCover(entry, coverFile, size) }, progress = entry.barFraction()) {
                    EntryText(entry)
                }
            }
        }
    }
}

/** The first row, tinted with the accent (its label in the accent says what it is). Opens [comic]. */
@Composable
private fun HighlightedRow(
    comic: ComicEntry.Comic,
    coverFile: (ComicMeta) -> File,
    showDivider: Boolean,
    onOpen: (ComicEntry) -> Unit,
    text: @Composable () -> Unit,
) {
    UniformRow(
        heightGridUnits = COMIC_ROW_GRID_UNITS,
        showDivider = showDivider,
        modifier = Modifier
            .background(LocalReaderAccent.current.copy(alpha = CONTINUE_TINT_ALPHA))
            .then(if (comic.canOpen) Modifier.lightClickable { onOpen(comic) } else Modifier),
    ) {
        ComicCoverAndText(
            cover = { size -> ComicCover(comic, coverFile, size) },
            progress = comic.progressFraction,
            modifier = Modifier.padding(horizontal = 0.5f.gridUnitsAsDp()),
            text = text,
        )
    }
}

/** The bar's fraction for a row: only comics partway have one. */
private fun ComicEntry.barFraction(): Float? = (this as? ComicEntry.Comic)?.progressFraction

/**
 * A comics row's cover (drawn by [cover] into the box it's given) at the left with the
 * progress bar under it when [progress] isn't null (the space stays empty otherwise, so every
 * cover sits at the same height), and the text beside it.
 */
@Composable
private fun ComicCoverAndText(
    cover: @Composable (Modifier) -> Unit,
    progress: Float?,
    modifier: Modifier = Modifier,
    text: @Composable () -> Unit,
) {
    Row(modifier = modifier.fillMaxWidth().fillMaxHeight(), verticalAlignment = Alignment.CenterVertically) {
        Column(modifier = Modifier.width(COMIC_COVER_WIDTH_GRID_UNITS.gridUnitsAsDp())) {
            cover(Modifier.size(COMIC_COVER_WIDTH_GRID_UNITS.gridUnitsAsDp(), COMIC_COVER_HEIGHT_GRID_UNITS.gridUnitsAsDp()))
            Spacer(modifier = Modifier.height(BAR_GAP_GRID_UNITS.gridUnitsAsDp()))
            Box(modifier = Modifier.fillMaxWidth().height(BAR_SPACE_GRID_UNITS.gridUnitsAsDp()), contentAlignment = Alignment.CenterStart) {
                if (progress != null) LightProgressBar(colors = LightThemeTokens.colors, progress = progress)
            }
        }
        Spacer(modifier = Modifier.width(COVER_TEXT_GAP_GRID_UNITS.gridUnitsAsDp()))
        Column(modifier = Modifier.weight(1f)) { text() }
    }
}

@Composable
private fun EntryCover(entry: ComicEntry, coverFile: (ComicMeta) -> File, modifier: Modifier) {
    when (entry) {
        is ComicEntry.Comic -> ComicCover(entry, coverFile, modifier)
        is ComicEntry.Folder -> IconPlaceholder(icon = LightIcons.ARROW_RIGHT, modifier = modifier)
        is ComicEntry.Note -> IconPlaceholder(icon = LightIcons.PENCIL, modifier = modifier)
    }
}

/** The comic's first page; a blank block until the comic has been read the first time. */
@Composable
private fun ComicCover(comic: ComicEntry.Comic, coverFile: (ComicMeta) -> File, modifier: Modifier) {
    val meta = comic.meta
    if (meta == null) {
        CoverPlaceholder(letter = "", modifier = modifier)
        return
    }
    CachedCover(
        key = "comic/${meta.path}/${meta.source.size}/${meta.source.modified}/${meta.source.version}",
        file = coverFile(meta),
        letter = coverLetter(comic.title),
        modifier = modifier,
    )
}

/** "Continue reading" or "Start reading" (accent), the comic's title, its progress, then the folder's counts (lighter). */
@Composable
private fun HeaderText(header: FolderHeader) {
    Column(modifier = Modifier.fillMaxWidth()) {
        LightText(text = header.label, variant = LightTextVariant.Detail, color = LocalReaderAccent.current, maxLines = 1)
        OneLine(text = header.comic.title, variant = LightTextVariant.Copy)
        OneLine(text = header.comic.progressText.ifEmpty { header.comic.pagesText }, variant = LightTextVariant.Detail, lighten = true)
        OneLine(text = header.countText, variant = LightTextVariant.Detail, lighten = true)
    }
}

@Composable
private fun EntryText(entry: ComicEntry) {
    Column(modifier = Modifier.fillMaxWidth()) {
        OneLine(text = entry.title, variant = LightTextVariant.Copy)
        when (entry) {
            is ComicEntry.Folder -> OneLine(text = entry.summary, variant = LightTextVariant.Detail, lighten = true)
            is ComicEntry.Note -> OneLine(text = "Note", variant = LightTextVariant.Detail, lighten = true)
            is ComicEntry.Comic -> {
                OneLine(text = entry.pagesText, variant = LightTextVariant.Detail, lighten = true)
                // "Page 12 of 30" and "Finished" in the accent color; "Not started" stays lighter.
                LightText(
                    text = entry.progressText,
                    variant = LightTextVariant.Detail,
                    lighten = !entry.isStarted,
                    color = if (entry.isStarted) LocalReaderAccent.current else null,
                    maxLines = 1,
                )
            }
        }
    }
}
