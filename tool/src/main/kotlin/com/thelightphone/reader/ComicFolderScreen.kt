package com.thelightphone.reader

import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.lifecycle.viewModelScope
import com.thelightphone.reader.data.ComicForgetting
import com.thelightphone.reader.data.ComicMeta
import com.thelightphone.reader.data.ComicPositionRepository
import com.thelightphone.reader.data.ComicStore
import com.thelightphone.reader.data.ReadingStatusRepository
import com.thelightphone.reader.data.readerDatabase
import com.thelightphone.sdk.LightScreen
import com.thelightphone.sdk.LightViewModel
import com.thelightphone.sdk.SealedLightActivity
import com.thelightphone.sdk.SimpleLightScreen
import com.thelightphone.sdk.ui.LightBarButton
import com.thelightphone.sdk.ui.LightBottomBar
import com.thelightphone.sdk.ui.LightIcons
import com.thelightphone.sdk.ui.LightTopBar
import com.thelightphone.sdk.ui.LightTopBarCenter
import com.thelightphone.sdk.ui.gridUnitsAsDp

class ComicFolderViewModel(
    private val folder: String,
    store: ComicStore,
    positionRepository: ComicPositionRepository,
    statusRepository: ReadingStatusRepository,
) : LightViewModel<Unit>() {

    val loader = ComicFolderLoader(store, positionRepository, statusRepository, viewModelScope)

    /** Runs every time the folder comes to the front, so new comics and new progress show up. */
    override fun onScreenShow(screen: SimpleLightScreen<Unit>) {
        super.onScreenShow(screen)
        loader.loadFolder(folder)
    }

    /** Comics still being read wait until the folder is back in front. */
    override fun onScreenHide(screen: SimpleLightScreen<Unit>) {
        super.onScreenHide(screen)
        loader.stop()
    }
}

/**
 * One folder inside the comics folder, opened from a folder row (CLAUDE.md 12): its
 * header (the comic to continue, or the first one to start, and the folder's counts), its
 * subfolders, then its comics and notes, in file-name order. CONTINUE (or START) at the
 * bottom opens the header's comic. The ⋯ at the top right opens the folder's menu (Remove
 * from phone).
 */
class ComicFolderScreen(
    sealedActivity: SealedLightActivity,
    private val folder: String,
    private val title: String,
) : LightScreen<Unit, ComicFolderViewModel>(sealedActivity) {

    private val store = ComicStore(lightContext.filesDir)

    override val viewModelClass: Class<ComicFolderViewModel>
        get() = ComicFolderViewModel::class.java

    override fun createViewModel() = ComicFolderViewModel(
        folder,
        store,
        ComicPositionRepository.getInstance { lightContext.readerDatabase() },
        ReadingStatusRepository.getInstance { lightContext.readerDatabase() },
    )

    /** The folder's menu; its one action, Remove from phone, asks first and then closes this folder. */
    private fun openMenu() {
        navigateTo(
            screenFactory = { ComicFolderMenuScreen(it, title) },
            resultCallback = { action ->
                when (action) {
                    FolderAction.REMOVE_FROM_PHONE -> openRemove()
                }
            },
        )
    }

    private fun comicForgetting() = ComicForgetting(
        lightContext.dataStore,
        ComicPositionRepository.getInstance { lightContext.readerDatabase() },
        lightContext.filesDir,
    )

    private fun openRemove() {
        navigateTo(
            screenFactory = {
                RemoveScreen(
                    it,
                    name = title,
                    measure = { folderRemovalQuestion(store.removal(folder)) },
                    offerForget = true,
                    remove = { forget ->
                        val comics = store.comicsAt(folder)
                        val removed = store.remove(folder)
                        if (removed && forget) comicForgetting().forget(comics, folders = listOf(folder))
                        removed
                    },
                )
            },
            resultCallback = { removed -> if (removed) goBack() },
        )
    }

    @Composable
    override fun Content() {
        val state by viewModel.loader.state.collectAsState()

        ThemedScreen {
            LightTopBar(
                leftButton = LightBarButton.LightIcon(icon = LightIcons.BACK, onClick = { goBack() }),
                center = LightTopBarCenter.Text(title),
                rightButton = LightBarButton.LightIcon(icon = LightIcons.ELLIPSES, onClick = ::openMenu),
                modifier = Modifier.padding(bottom = 1f.gridUnitsAsDp()),
            )
            val loaded = state
            when {
                loaded == null -> Unit
                loaded.entries.isEmpty() -> CenteredMessage("This folder is empty.")
                else -> ComicEntryList(
                    state = loaded,
                    coverFile = store::coverFile,
                    onOpen = { openComicEntry(it, store) },
                    modifier = Modifier.weight(1f),
                )
            }
            loaded?.header?.let { ContinueBar(it) }
        }
    }

    /** CONTINUE (or START) at the bottom, always in reach while the list scrolls; opens the header's comic. */
    @Composable
    private fun ContinueBar(header: FolderHeader) {
        val comic = header.comic
        if (!comic.canOpen) return
        LightBottomBar(items = listOf(LightBarButton.Text(text = header.buttonText, onClick = { openComicEntry(comic, store) })))
    }
}

/** Opens a comics row: a folder in ComicFolderScreen, a comic in ComicScreen, a note in ComicNoteScreen. */
fun SimpleLightScreen<*>.openComicEntry(entry: ComicEntry, store: ComicStore) {
    when (entry) {
        is ComicEntry.Folder -> navigateTo(screenFactory = { ComicFolderScreen(it, entry.path, entry.title) })
        is ComicEntry.Note -> navigateTo(screenFactory = { ComicNoteScreen(it, entry.path, entry.title, store) })
        is ComicEntry.Comic -> {
            val meta = entry.meta ?: return
            openComic(meta, entry.title, store)
        }
    }
}

/**
 * Opens a comic in ComicScreen. When its end card's NEXT IN FOLDER is tapped, the comic
 * closes and hands back what comes next, which opens here in its place, so reading a run of
 * comics never piles screens up: back always returns to where the first one was opened.
 */
fun SimpleLightScreen<*>.openComic(meta: ComicMeta, title: String, store: ComicStore) {
    navigateTo(
        screenFactory = { ComicScreen(it, meta, title) },
        resultCallback = { next -> openNextInFolder(next, store) },
    )
}

private fun SimpleLightScreen<*>.openNextInFolder(next: NextInFolder, store: ComicStore) {
    when (next) {
        is NextInFolder.Comic -> openComic(next.meta, next.title, store)
        is NextInFolder.Note -> navigateTo(screenFactory = { ComicNoteScreen(it, next.path, next.title, store) })
    }
}
