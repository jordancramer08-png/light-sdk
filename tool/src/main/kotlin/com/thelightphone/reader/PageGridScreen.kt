package com.thelightphone.reader

import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextAlign
import com.thelightphone.reader.data.ComicMeta
import com.thelightphone.reader.data.ComicStore
import com.thelightphone.sdk.LightScreen
import com.thelightphone.sdk.SealedLightActivity
import com.thelightphone.sdk.ui.LightBarButton
import com.thelightphone.sdk.ui.LightIcons
import com.thelightphone.sdk.ui.LightLazyScrollView
import com.thelightphone.sdk.ui.LightText
import com.thelightphone.sdk.ui.LightTextVariant
import com.thelightphone.sdk.ui.LightTopBar
import com.thelightphone.sdk.ui.LightTopBarCenter
import com.thelightphone.sdk.ui.gridUnitsAsDp
import com.thelightphone.sdk.ui.lightClickable
import kotlinx.coroutines.flow.distinctUntilChanged

/**
 * The page grid (CLAUDE.md 12, "Page grid"), opened by PAGES in the viewer's overlay: every
 * page of the comic as a thumbnail, three to a row, in page order, the page number under each.
 * The page being read is outlined in the accent and labelled "12 · Now"; the grid opens with
 * its row at the top. Tapping a page hands it back to the viewer ([goBack] with its 0-based
 * index), which opens it as the slider does. A thumbnail not made yet is a plain block with
 * the page number.
 */
class PageGridScreen(
    sealedActivity: SealedLightActivity,
    private val meta: ComicMeta,
    private val currentPage: Int,
) : LightScreen<Int, PageGridViewModel>(sealedActivity) {

    override val viewModelClass: Class<PageGridViewModel>
        get() = PageGridViewModel::class.java

    override fun createViewModel() = PageGridViewModel(meta, ComicStore(lightContext.filesDir))

    @Composable
    override fun Content() {
        val thumbnails by viewModel.thumbnails.collectAsState()
        ThemedScreen {
            LightTopBar(
                leftButton = LightBarButton.LightIcon(icon = LightIcons.BACK, onClick = { goBack() }),
                center = LightTopBarCenter.Text("Pages"),
                modifier = Modifier.padding(bottom = 0.5f.gridUnitsAsDp()),
            )
            PageGrid(
                pageCount = meta.pageCount,
                currentPage = currentPage,
                thumbnails = thumbnails,
                onRowsShown = viewModel::showRows,
                onPick = { page -> goBack(page) },
                modifier = Modifier.weight(1f),
            )
        }
    }
}

/** Each grid row is this tall (grid units): the thumbnail, a gap and its label, with room above and below. */
private const val GRID_ROW_GRID_UNITS = 11f

/** The box each thumbnail is fitted into: as tall as this, as wide as its column. */
private const val THUMBNAIL_BOX_GRID_UNITS = 8f

/** Space between the columns, and between a thumbnail and its label. */
private const val GRID_GAP_GRID_UNITS = 0.5f

/** The outline round the page being read. */
private const val CURRENT_OUTLINE_GRID_UNITS = 0.2f

/** A thumbnail not made yet is drawn as a block shaped like a comic page. */
private const val PLACEHOLDER_RATIO = 2f / 3f

/**
 * The rows of thumbnails. Only the rows on screen are drawn, and [onRowsShown] hears which
 * they are whenever that changes, so their thumbnails (and a few round them) are made.
 */
@Composable
private fun PageGrid(
    pageCount: Int,
    currentPage: Int,
    thumbnails: Map<Int, ImageBitmap>,
    onRowsShown: (Int, Int) -> Unit,
    onPick: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val listState = rememberLazyListState(initialFirstVisibleItemIndex = gridOpeningRow(currentPage, pageCount))
    LaunchedEffect(listState) {
        snapshotFlow {
            val first = listState.firstVisibleItemIndex
            first to (listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: first)
        }
            .distinctUntilChanged()
            .collect { (first, last) -> onRowsShown(first, last) }
    }
    LightLazyScrollView(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 1f.gridUnitsAsDp()),
        listState = listState,
        uniformItemHeightGridUnits = GRID_ROW_GRID_UNITS,
    ) {
        items(count = gridRowCount(pageCount), key = { it }) { row ->
            UniformRow(heightGridUnits = GRID_ROW_GRID_UNITS, showDivider = false) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(GRID_GAP_GRID_UNITS.gridUnitsAsDp()),
                ) {
                    val pages = pagesInGridRow(row, pageCount)
                    for (page in pages) {
                        PageCell(page, currentPage, thumbnails[page], onPick, Modifier.weight(1f))
                    }
                    // The last row may be short: empty space keeps its pages in their columns.
                    repeat(GRID_COLUMNS - pages.count()) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
}

/**
 * One page: its thumbnail (or a plain block with its number) fitted in the box, and its
 * number under it. The page being read is outlined in the accent and its label says "Now",
 * so it's shown by a shape and a word as well as the color.
 */
@Composable
private fun PageCell(page: Int, currentPage: Int, thumbnail: ImageBitmap?, onPick: (Int) -> Unit, modifier: Modifier) {
    val current = isCurrentGridPage(page, currentPage)
    val accent = LocalReaderAccent.current
    Column(
        modifier = modifier.lightClickable { onPick(page) },
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(THUMBNAIL_BOX_GRID_UNITS.gridUnitsAsDp()),
            contentAlignment = Alignment.Center,
        ) {
            val ratio = thumbnail?.let { it.width.toFloat() / it.height } ?: PLACEHOLDER_RATIO
            val outline = CURRENT_OUTLINE_GRID_UNITS.gridUnitsAsDp()
            val frame = Modifier
                .aspectRatio(ratio)
                .then(if (current) Modifier.border(outline, accent).padding(outline) else Modifier)
            Box(modifier = frame) {
                if (thumbnail != null) {
                    Image(
                        bitmap = thumbnail,
                        contentDescription = null, // the page number is written under it
                        contentScale = ContentScale.Fit,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    CoverPlaceholder(letter = (page + 1).toString(), modifier = Modifier.fillMaxSize())
                }
            }
        }
        LightText(
            text = gridPageLabel(page, currentPage),
            variant = LightTextVariant.Detail,
            align = TextAlign.Center,
            maxLines = 1,
            lighten = !current,
            color = if (current) accent else null,
            modifier = Modifier.padding(top = GRID_GAP_GRID_UNITS.gridUnitsAsDp()),
        )
    }
}
