package com.thelightphone.reader

import android.graphics.Bitmap
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.lifecycle.viewModelScope
import com.thelightphone.reader.comics.OpenComic
import com.thelightphone.reader.data.ComicMeta
import com.thelightphone.reader.data.ComicStore
import com.thelightphone.reader.data.ComicThumbnails
import com.thelightphone.sdk.LightViewModel
import com.thelightphone.sdk.SimpleLightScreen
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The page grid's thumbnails (CLAUDE.md 12, "Page grid"). Only the rows on screen and a few
 * round them are wanted ([showRows]); their thumbnails are read from the comic's cache folder,
 * or made from the page and saved there, one at a time off the main thread, the rows on screen
 * first. At most [MAX_THUMBNAILS_IN_MEMORY] are kept in memory. When the grid goes, the work
 * still queued stops, and the comic is closed.
 */
class PageGridViewModel(
    private val meta: ComicMeta,
    private val comicStore: ComicStore,
) : LightViewModel<Int>() {

    private val comic = OpenComic(comicStore.comicFile(meta.path))

    /** Thumbnails are made one at a time, so the grid never decodes two pages at once. */
    private val thumbnailDispatcher = Dispatchers.IO.limitedParallelism(1)

    private val _thumbnails = MutableStateFlow<Map<Int, ImageBitmap>>(emptyMap())

    /** The thumbnails ready to draw, by page (0-based). A page missing here shows its plain block. */
    val thumbnails: StateFlow<Map<Int, ImageBitmap>> = _thumbnails.asStateFlow()

    /** The pages wanted now, the most wanted first ([thumbnailOrder]). Main thread only. */
    private var wanted: List<Int> = emptyList()

    /** Pages whose thumbnail couldn't be made: not tried again while the grid is open. Main thread only. */
    private val failed = mutableSetOf<Int>()

    /** The thumbnails in memory, oldest first (for [thumbnailsToDrop]). Main thread only. */
    private val keptOrder = ArrayList<Int>()

    private var work: Job? = null
    private var oldFolderDropped = false

    /** The rows on screen now ([firstRow] to [lastRow]); their thumbnails, and a few rows round them, are made next. */
    fun showRows(firstRow: Int, lastRow: Int) {
        wanted = thumbnailOrder(firstRow, lastRow, meta.pageCount)
        startWork()
    }

    /** On screen again (after the app was away): carry on with the rows wanted. */
    override fun onScreenShow(screen: SimpleLightScreen<Int>) {
        super.onScreenShow(screen)
        startWork()
    }

    /** The grid is closing (or the app went away): nothing more is made. */
    override fun onScreenHide(screen: SimpleLightScreen<Int>) {
        super.onScreenHide(screen)
        work?.cancel()
    }

    override fun onCleared() {
        super.onCleared()
        // After any thumbnail being made right now.
        CoroutineScope(thumbnailDispatcher).launch { comic.close() }
    }

    /** One worker: takes the most wanted thumbnail not done yet, until every wanted one is. */
    private fun startWork() {
        if (work?.isActive == true || wanted.isEmpty()) return
        work = viewModelScope.launch {
            if (!oldFolderDropped) {
                withContext(thumbnailDispatcher) { comicStore.dropOldThumbnails(meta) }
                oldFolderDropped = true
            }
            while (true) {
                val page = nextThumbnail(wanted, _thumbnails.value.keys + failed) ?: break
                val bitmap = withContext(thumbnailDispatcher) { thumbnailOf(page) }
                if (bitmap == null) failed += page else keep(page, bitmap)
            }
        }
    }

    /** Adds a thumbnail, dropping the oldest unwanted ones past [MAX_THUMBNAILS_IN_MEMORY]. */
    private fun keep(page: Int, bitmap: Bitmap) {
        keptOrder.remove(page)
        keptOrder.add(page)
        val dropped = thumbnailsToDrop(keptOrder, wanted).toSet()
        keptOrder.removeAll(dropped)
        _thumbnails.value = (_thumbnails.value + (page to bitmap.asImageBitmap())) - dropped
    }

    /** On [thumbnailDispatcher]: the saved thumbnail, else one made now from the page and saved. Null if the page can't be read. */
    private fun thumbnailOf(page: Int): Bitmap? = quietly {
        val file = comicStore.thumbnailFile(meta, page)
        ComicThumbnails.read(file) ?: run {
            val bytes = meta.pages.getOrNull(page)?.let { comic.read(it) } ?: return@run null
            val made = ComicThumbnails.make(bytes) ?: return@run null
            comicStore.saveThumbnail(meta, page) { ComicThumbnails.save(made, it) }
            made
        }
    }?.also { it.prepareToDraw() }
}

/** A page that can't be read, or is too big for the memory, just keeps its plain block. */
private inline fun <T> quietly(read: () -> T?): T? =
    try {
        read()
    } catch (e: Exception) {
        null
    } catch (e: OutOfMemoryError) {
        null
    }
