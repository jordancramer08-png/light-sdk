# CLAUDE.md — Reader (EPUB) for Light Phone III

Read this at the start of every session. If anything here conflicts with what you remember
about Android development, **this file wins** — this is not a standard Android environment.
`NOTES.md` is the verified SDK reference (components, lint rules, storage options, with file
and line pointers). Read it before writing UI or storage code.

Jordan is not an Android developer. He reads this code himself: keep functions short, names
plain, and explain what you changed in plain words at the end of each phase.

---

## 1. Platform constraints (non-negotiable)

- **Target:** Light Phone III on LightOS. **1080 × 1240, 3.92".** API 34. **No Google Play
  Services.** Jordan's phone has grayscale turned off and shows full color, so this app may
  use color (the reading themes and their accent, §9). Keep it quiet, and never let color be
  the only way something is shown — a label, icon or position must say it too.
- **All app code in the `tool` module**, package `com.thelightphone.reader`, using primitives
  from `sdk/client` and `sdk/ui`.
- **Kotlin, Compose, Coroutines, MVVM.** Screens extend `LightScreen` (or `SimpleLightScreen`);
  view models extend **`LightViewModel`** (there is no `LightScreenViewModel`).
- **Navigate with `navigateTo` only.** Back stack is automatic — do NOT override
  `onBackPressed()`.
- **The SDK does not render a back bar.** Every non-root screen places its own:
  ```kotlin
  LightTopBar(leftButton = LightBarButton.LightIcon(icon = LightIcons.BACK, onClick = { goBack() }))
  ```
  The root (`@InitialScreen`) screen omits it.
- **Libraries and imports are restricted and enforced at build time** (NOTES.md §3). No
  `android.content.Context`, no `LocalContext`, no reflection, no new dependencies outside
  the allow-list. `java.io.File` and `java.util.zip` are fine.
- **Offline only.** No network. `permissions = []` stays empty.
- **No emulator.** Jordan's laptop has ~8 GB RAM; the emulator + Android Studio + Gradle
  crashes it. Verification = unit tests + building + installing on the real phone.

## 2. Package identity ⚠️

Other tools on this phone: `com.thelightphone.app` (Prayer), `com.thelightphone.smallgroup`,
`com.thelightphone.bible`. **This tool is `com.thelightphone.reader`** — the same id as the
September reader, on purpose, so this build *replaces* it. Never change the id in
`tool/lighttool.toml`.

## 3. Build, install, verify

```powershell
.\gradlew.bat :tool:testDebugUnitTest      # unit tests (phase 1 onward)
.\gradlew.bat :tool:assembleDebug          # must pass to finish any phase
```

Jordan installs with `scripts\Build and Install Reader.cmd` (builds, `adb install -r`,
offers to reboot). **After installing, the phone must reboot** — the LightOS launcher caches
its menu. Books go onto the phone with `scripts\Send Books to Phone.cmd` and come off it
with `scripts\Remove Books from Phone.cmd` (§5).

`local.properties` may contain private keys. **Never read, print, or commit it.**

## 4. Branches

This app lives on the **`reader`** branch of `jordancramer08-png/light-sdk`. The `main`
branch holds the Bible tool. **Never merge, rebase onto, or push to `main` from here.**
Commit at the end of each phase with a plain message and `git push origin reader`.

## 5. How books get onto (and off) the phone

`scripts\Send Books to Phone.cmd` copies `.epub` files into the app's private storage:

```
<app filesDir>/shared/books/<file name>.epub
```

(`adb push` to `/data/local/tmp`, then `run-as com.thelightphone.reader cp …` — works because
debug builds are debuggable.) The app reads that folder with
`File(lightContext.filesDir, "shared/books")`.

**Do not use `lightContext.fileShare.read` for EPUBs** — it only hands back a text
`InputStreamReader`, which corrupts binary zip data. Use `java.io.File` + `java.util.zip.ZipFile`.

The September app left converted-text folders in `shared/books/<slug>/`. **Ignore
subdirectories there** — only `*.epub` files are books.

**Removing books (and comics).** `scripts\Remove Books from Phone.cmd` (→ `remove-books.ps1`)
lists the `*.epub` files in `shared/books/` and every `*.cbz` and `*.txt` under
`shared/comics/` (§12) in a searchable, multi-select picker with columns Type (Book, Comic,
Note), Folder, Name; shows the chosen ones, asks "Remove these 3 books, 12 comics and 1
note? (Y/N)", deletes them with `run-as … rm`, removes comics folders left empty
(`rmdir`, deepest first), then lists the books left and counts the comics. It deletes only
those files: the app drops the book's `library/<slug>/` cache on its next scan (§6) and a
comic's `comic-library/<id>/` (its page grid thumbnails included) on the next launch (§12), and saved places, reading lists and
reading status (keyed by slug) are kept, so anything sent again opens where Jordan stopped
and is back in its lists.

**Removing from inside the app.** Book Details, Comic Details and a comics folder's menu
have "Remove from phone" (§9, §12). It opens `RemoveScreen`, which names what goes and the
space freed ("Remove “Dune” (1.2 MB)?", "Remove 12 comics and 1 note (1.4 GB)?"; the bytes
count the files and their cache folders) with a REMOVE button, then deletes the file(s) and
their cache folders at once (`LibraryStore.remove`, `ComicStore.remove`). Saved places,
status and list memberships are kept exactly as with the script. The Library, a series and
the lists skip what's gone.

## 6. Architecture

```
reader/
  epub/        pure Kotlin, NO Android imports — unit-testable on the PC
    EpubParser.kt       zip → Book(title, author, chapters[title, text, styles, parents])
    HtmlText.kt         XHTML → plain text (paragraphs split by one blank line) + StyleRanges
                        (italic, bold, quote, scene break) + note markers (NoteRef)
    Footnotes.kt        NoteFinder: a note marker's link → the note's text, in any file of the book
    ContentFilter.kt    drops covers, title pages, ads, embedded TOCs, praise pages
    Series.kt           series + number: OPF metadata (calibre, then EPUB 3), else file name
    Cover.kt            findCover: the cover image's bytes (no decoding here)
    WordCount.kt        countWords (runs of non-space holding a letter or digit)
  comics/      pure Kotlin, NO Android imports — unit-testable on the PC (§12)
    ComicNames.kt       cleanComicTitle, NaturalOrder / naturalCompare, comicSlug / comicPathOf
    ComicFolderListing.kt  ComicFolderItem, folderItems (folders first, then comics + notes),
                        folderSummaryText, parentPath, itemsAfter (for Next in folder)
    ComicPages.kt       comicPages (pictures in natural order, no __MACOSX / hidden), readComicPages,
                        readComicEntry, readComicInfo, OpenComic (a CBZ kept open while it's read),
                        decodeNoteText
    ComicDetails.kt     ComicDetails (+ DetailsSource / ComicField: where each value came from),
                        parseComicFileName, parseComicInfo, DetailsSidecar / parseDetailsSidecar,
                        combineDetails / comicDetails (the priority order), comicInfoEntry
    ComicSettings.kt    the viewer's settings (§12 part 5): PanelMargin, PanelTransition, ComicViewSettings
    SeriesReading.kt    per series (§12 "Series reading"): ReadingDirection, SpreadSetting, isSpreadPage,
                        orderPanels (right to left, a spread's pages one after the other), PageOverrides
    ComicView.kt        the viewer's arithmetic: pageTap (the three tap columns), pageSwipe, fitScale,
                        PageLayout / pageLayout (spreads), PageZoom, PageGeometry (zoom at a spot, pan
                        limits, pansSideways, pictureSpot, startZoom, visibleRegion, regionSampleSize),
                        rotatedRegionInPage / rotatedSpotInPage, fittedSize,
                        openingPageIndex, pagesToKeep, sliderPage / sliderFraction
    PanelDetector.kt    panel detection (§12 part 3): GrayImage, grayFromArgb, shrinkToLongSide,
                        gutterLevel, searchPanels / detectPanels / cutPanels (XY-cut), PanelTuning
                        (thresholds for both detectors), PANEL_DETECTOR_VERSION
    PageAnalysis.kt     analysePage (§12 part 6): crop, levels, then region detector, XY-cut, drawn
                        borders, or none; furniture check, confidence, second look; tilesItsArea;
                        then sections (a page with no panels) and each panel's balloons; viewBoxes
    Balloons.kt         findBalloons (white patches holding lettering) / balloonCandidates (with why
                        not, for the report), closeUps (§12 "Close-ups": views round far-apart balloons)
    PageSections.kt     findSections (§12 "Sections": a page with no panels cut along blank bands)
    PanelChecks.kt      PaperMask, frameEdges (drift-following), PanelDoubt / panelDoubts / isDoubtful,
                        looksLikeFurnitureLayout (ported from PanelsPlus), isMostlyTextOutside
    PageCrop.kt         findCrop (auto-crop), cropWithinPage, PixelRect.within / movedBy
    ScanCleanUp.kt      ColorImage, shrinkColorToLongSide, PageLevels / measureLevels, CleanUp
                        (Off/Auto/Strong), channelStretches, cleanUpMatrix, leveledGray (detector's gray)
    RegionPanelDetector.kt  findRegionPanels (flood the gutter, connected regions), readingOrder
    PanelReading.kt     Panels mode (§12 part 4): ComicReadingMode, pageSteps (a page's views plus
                        its whole-page steps), panelStep (where a tap goes), enteringStep,
                        firstViewStep, viewAt / stepAt (the view under a double-tap),
                        openingStep / savedStepNumber, panelZoom (a panel
                        filling the screen), between (the animated move between two zooms),
                        nextPanelSpot (where the next tap lands, to read it sharply ahead),
                        screenBoxOf / ScreenBox (Hide rest of page's box on the screen)
    ViewPlanner.kt      planViews (§12 "Views": small panels grouped, long ones divided, close-ups
                        after wide panels, sections as they are, a doubtful page whole first),
                        cutAt (the emptiest line, never through a balloon), panelInk
  data/
    LibraryStore.kt     scans shared/books/*.epub, caches parsed books (and their covers);
                        removalBytes / remove (Remove from phone), isOnPhone
    ComicStore.kt       lists shared/comics/ folders, caches each comic's page list + row cover,
                        and each page's panels once looked for (panels); details (Comic Details);
                        firstPageBytes (Comic Details' large cover); the page grid's thumbnails
                        (thumbnailFile, saveThumbnail, dropOldThumbnails); removal / remove (a comic,
                        note or whole folder)
    ComicThumbnails.kt  a page's bytes → its grid thumbnail (inSampleSize, then scaled down, RGB_565),
                        saved / read back as JPEG (phone only)
    FileSizes.kt        bytesUnder: a file's or a folder's bytes
    ComicMeta.kt        cached comic meta.json model (kotlinx-serialization)
    ComicPanels.kt      cached panels.json model: ComicPanels, PagePanels (panels, crop, levels,
                        doubtful, sections), PanelBox (with ink and balloons), BalloonBox, LevelsBox
    ComicPageImages.kt  a page's bytes → a screen-fitted Bitmap of its crop for its PageLayout
                        (inSampleSize, then cut and scaled, then turned for a rotated spread),
                        BitmapRegionDecoder pieces for sharp zoom, turnLeft, and findPanels (a small
                        color copy → analysePage) (phone only)
    CoverImages.kt      CoverSize, CoverImages.save: cover bytes → cover-small.png + cover-large.png
                        (or only the sizes asked for: saveComicRow writes a comic's cover-row.jpg),
                        decodeLarge (Comic Details' cover, not saved)
                        (BitmapFactory with inSampleSize; phone only), sampleSize (unit-tested)
    BookMeta.kt         cached meta.json model (kotlinx-serialization)
    ReaderDatabase.kt   the one Room database (version 4) + readerDatabase() shared instance,
                        and MigrationToVersion3 (the 2 -> 3 backfill)
    ComicPosition*.kt   Room entity / dao / repository for saved places in comics
    LibrarySectionPreference.kt  remembered Library section, Books or Comics (DataStore)
    ComicReadingModePreference.kt  remembered comic reading mode, Full page or Panels (DataStore)
    ComicViewSettingsPreference.kt remembered panel margin, panel transition, Rotate spreads,
                        Crop margins (DataStore)
    ComicCleanUpPreference.kt  remembered Clean up scans, per comics folder (DataStore)
    ReadingPosition*.kt Room entity / dao / repository for saved places
    ReadingList*.kt     Room entities / dao / repository for reading lists
    BookStatus*.kt, ReadingStatusRepository.kt  Room entity / dao / repository for reading status
    DatabaseQueue.kt    runs list and status reads + writes one at a time, in order
    LibrarySortPreference.kt  remembered library sort (DataStore)
    LibraryFilterPreference.kt  remembered library Show filter (DataStore)
    LibraryGroupSeriesPreference.kt  remembered Group series On/Off (DataStore)
    LibraryShowCoversPreference.kt   remembered Show covers On/Off (DataStore)
    ReaderSettingsPreference.kt  remembered size, typeface, line spacing, margins, alignment,
                                 progress line On/Off (DataStore)
    ReadingSpeedPreference.kt    remembered reading speed, characters a minute (DataStore)
    ReaderThemePreference.kt     remembered reading theme (DataStore)
  ReaderTextSize.kt     the five text sizes (pure Kotlin, unit-tested)
  ReaderSettings.kt     ReaderSettings (size + typeface + line spacing + margins + alignment + progress
                        line) and the ReaderTypeface / ReaderLineSpacing / ReaderMargins /
                        ReaderAlignment choices (pure Kotlin, unit-tested)
  ReadingProgress.kt    the progress line: ReadingProgress, reading-speed estimate (pageSpeed,
                        updatedSpeed), time left and its wording (pure Kotlin, unit-tested)
  ReaderTypography.kt   reader body + heading TextStyles for a ReaderSettings (shared with ReadingSettingsScreen),
                        styledChapterText (chapter text + StyleRanges → AnnotatedString), withNoteColor
  NoteMarkers.kt        PageNote, pageNotes, nearestNote: which note marker a tap hit (unit-tested)
  ChapterLoader.kt      the reader's place (chapter + character, set before a jump's load starts)
                        and its chapter loads; an equal PageLayout does nothing (unit-tested)
  ReaderTheme.kt        the four themes: LightColors + accent each
  ReaderThemeController.kt  the app-wide current theme; ThemedScreen frame every screen uses
  ReadingLists.kt       list logic: LibraryView, listRows, neighbourSlug (pure Kotlin, unit-tested)
  ReadingStatus.kt      ReadingStatus, LibraryFilter, statusAfterOpening (pure Kotlin, unit-tested)
  SeriesGroups.kt       LibraryEntry (a book or a series row), libraryEntries (pure Kotlin, unit-tested)
  BookDetails.kt        the Book Details rows: reading time, time left, sizes, dates (pure Kotlin, unit-tested)
  ChapterTree.kt        contentsRows (Contents with headings), readerBarTitle (pure Kotlin, unit-tested)
  LibraryScreen.kt, SortFilterScreen.kt, ContentsScreen.kt, ReaderScreen.kt, ReadingSettingsScreen.kt,
  ThemeScreen.kt, ListsScreen.kt, ListNameScreen.kt, DeleteListScreen.kt, ListBooksScreen.kt,
  AddToListScreen.kt, BookDetailsScreen.kt (also DetailsCover, shared with Comic Details), SeriesScreen.kt,
  NoteScreen.kt, Divider.kt, RowIconButton.kt
  Removal.kt            RemovalSummary, itemRemovalQuestion / folderRemovalQuestion (pure Kotlin, unit-tested)
  RemoveScreen.kt       the "Remove from phone" confirm screen (measures, asks, removes)
  ComicFolderMenuScreen.kt  a comics folder's menu (FolderAction: Remove from phone)
  SettingRows.kt        StepperRow and OnOffRow, shared by ReadingSettingsScreen and ComicSettingsScreen
  LibraryEntryList.kt   the book / series rows list (covers, Continue reading row), shared by
                        LibraryScreen and SeriesScreen
  BookCover.kt          CoverCache (covers read off the main thread, kept in memory; loadBitmap for a
                        picture made on the spot) and BookCover
                        (a row's cover, or the placeholder block with the title's first letter);
                        CachedCover (any cached cover by key), IconPlaceholder (folder / note blocks)
  UniformRow.kt         a fixed-height row (divider included) for LightLazyScrollView lists
  ComicRows.kt          LibrarySection, ComicEntry (folder / comic / note row), comicEntries,
                        comicPagesText, comicProgressText, comicProgressFraction (the bar under a
                        cover), lastOpenedComicPath, FolderHeader / folderTarget /
                        folderHeaderCountText (a folder's Continue header), comicDetailRows,
                        NextInFolder, and Comic Details' top: comicHeading, comicStoryTitle,
                        comicDateText, comicCreditRows, comicDetailsSourceText (pure Kotlin, unit-tested)
  ComicFolderLoader.kt  loads a comics folder (or a list's comics, or a subfolder's header) and reads
                        new comics one by one
  ComicEntryList.kt     the comics rows list (10-unit rows, large covers with a progress bar under
                        them, the Continue reading row or a subfolder's header)
  ComicViewModel.kt     the viewer: which page and panel, pictures kept, panels looked for, zoom,
                        sharp piece (and the next one read ahead), settings, the end card, saving the place
  ComicFolderScreen.kt  the folder screen (with CONTINUE / START at the bottom), and openComicEntry / openComic (opening a comic, and what
                        its Next in folder hands back)
  ComicScreen.kt (the page viewer, its gestures, overlay, end card), ComicNoteScreen.kt, ComicDetailsScreen.kt
  ComicSettingsScreen.kt  the viewer's settings, opened from ⋯ in the overlay (changes go straight to the
                        open comic's ComicViewModel), with ADD TO LIST and DETAILS
  ComicOverlay.kt       the overlay's words and neighbours: pageOfText ("12 / 30"), modeButtonLabel,
                        otherMode, showsPagesButton, itemsBefore, neighbourInFolder (pure Kotlin, unit-tested)
  PageGrid.kt           the page grid's logic: rows of 3 (gridRowCount, pagesInGridRow, gridOpeningRow),
                        the page marked "Now" (gridPageLabel), what to make next (thumbnailOrder,
                        nextThumbnail), what to drop from memory (thumbnailsToDrop), file names
                        (pure Kotlin, unit-tested; kept out of comics/ so the PC tool doesn't compile it)
  PageGridScreen.kt     the page grid screen, opened by PAGES in the viewer's overlay
  PageGridViewModel.kt  the grid's thumbnails: read or made one at a time for the rows on screen,
                        a few kept in memory, the queue stopped when the grid closes
  ScreenMessage.kt      the short message near the bottom ("Panels on"), shown through the SDK's LightModalManager
tool/schemas/           Room's saved schema for each database version (checked in)
```

**Parse once, then cache.** The first time a book is seen (or its file size / modified time
changes, or `PARSER_VERSION` is bumped), parse it and write
`<filesDir>/library/<slug>/meta.json` + `001.txt`, `002.txt`, … Every later open reads the
cache. meta.json also holds the series (`series`, `seriesNumber`, when there is one) and each
chapter's word count (`words`), counted once at this step (`PARSER_VERSION` 2), and each
chapter's place in the contents: `depth` and `parents` (the titles of the NCX / nav entries
above it, outermost first) (`PARSER_VERSION` 3). Delete cache folders whose EPUB is gone.
Parsing runs on `Dispatchers.IO`, one book at a time; the library shows "Preparing N books…"
meanwhile.

**Covers (`PARSER_VERSION` 5).** While a book is prepared, `findCover` (epub/, pure Kotlin)
returns the cover's bytes, trying in order: the OPF `<meta name="cover" content="id">` item (or
a path there instead of an id), an EPUB 3 item with `properties="cover-image"`, an image item
whose id or file name holds "cover", then the first `<img src>` / SVG `<image xlink:href>` in
the first spine file (even `linear="no"`). A candidate whose file is missing, empty or over
20 MB is skipped. `LibraryStore` hands the bytes to `CoverImages.save` (data/, Android), which
decodes them with `BitmapFactory` at a power-of-2 `inSampleSize` that keeps them at least
480 × 720, and writes `cover-small.png` (fills 150 × 225, for Library rows) and
`cover-large.png` (fits 480 × 720, for Book Details) into `library/<slug>/`, never scaled up.
A cover Android can't read (e.g. SVG) or a failed save leaves no cover files and the book
readable. `saveCover` is a `LibraryStore` parameter so its PC tests use a stand-in. meta.json
doesn't change: a missing `cover-small.png` means no cover. (Checked on the PC library: every
readable book names its cover by `meta name="cover"` or `cover-image`.)

**Formatting (`PARSER_VERSION` 3).** `NNN.txt` stays plain text, and saved places are still
character offsets into it (a scene break adds a "⁂" paragraph, so a place saved before
version 3 can land a page early in a book that has them). A chapter with any formatting also gets
`NNN.styles.json`: a list of `{style, start, end}` ranges by character offset in `NNN.txt`
(`StyleRange`; no file = no formatting). Kept: italic (`i`, `em`, `cite`), bold (`b`,
`strong`), block quotes (`blockquote`, one QUOTE range over its paragraphs, drawn indented
1.5 em on every line) and scene breaks (`hr`, and paragraphs that are only asterisks or
ornaments: "* * *", "***", "⁂", "#", "~" …). A scene break becomes its own "⁂" paragraph,
drawn centered; repeated ones merge, and none opens or ends a chapter. Italic or bold set by
CSS classes (`<span class="italic">`) is not detected.

**Notes (`PARSER_VERSION` 4).** A note marker is an `<a>` with `epub:type="noteref"` or
`role="doc-noteref"`, or a link of at most 6 characters (`MAX_MARKER_CHARS`) inside `<sup>` or
`<small>` (or holding one) that points at an id (`#id`, `file.xhtml#id`; not `doc-backlink`). Its
text is kept in `NNN.txt` as the number alone ("[12]" → "12"), and `NNN.styles.json` gets a
`NOTE` range over it whose `note` field is the note's plain text (paragraphs split by a blank
line). The note is the element with that id in any file of the zip — also an endnotes file
dropped as non-content, or one outside the spine (`NoteFinder`, each file read once). When the
id is on an inline element (the backlink number, an empty anchor), the note is its enclosing
paragraph / block; the backlink number and the punctuation after it are dropped; a block that
held only the number (`<dt>12</dt><dd>…</dd>`) takes the next block. A note over 10,000 chars
(`MAX_NOTE_CHARS`) or empty is skipped. A `<sup>`/`<small>` marker must point forward (later
file, or later in the same file); pointing back means it's a note's link back to the text.
A marker whose note isn't found stays plain text. Footnotes printed beside the text — an
`<aside>` typed as a footnote / endnote / note, or any element typed `footnote(s)` /
`doc-footnote` — are left out of the chapter; endnote lists (e.g. `<section
epub:type="endnotes">` in a Notes chapter) are kept. Not detected: markers raised only by a
CSS class (`<span class="sup">`), and notes keyed to page numbers with no link from the text.

**Nested contents.** The NCX `navPoint`s (or nav `<ol>`s) are read as a tree; the first
entry pointing at a file gives it its title and its `parents`. A heading page too short to be
a chapter ("Book One: Pale") is dropped as before, but still shows in Contents, rebuilt from
the chapters' `parents` (`contentsRows`). A file the contents doesn't list sits under the
entry before it if that entry has children, else beside it; if that entry was a dropped leaf
divider page (e.g. a one-word "Prologue" page, and not a front-matter title) and this is the
very next file, it takes the divider's title instead of "Chapter N". Chapter anchors inside
one file (`ch.html#ch05`) don't split it: one spine file is one chapter.

**Parse with plain Kotlin string handling, not `XmlPullParser` / `android.util.Xml`.** EPUB
XHTML in the wild is often not valid XML (HTML entities like `&nbsp;`, stray tags), and the
parser must run in JVM unit tests where Android classes are stubs. A small tolerant tag
tokenizer + an entity table (named entities incl. `&nbsp;` `&mdash;` `&rsquo;`, plus
`&#NNN;` / `&#xHH;`) is enough.

## 7. Reuse the September app — don't reinvent it

The September reader was verified on the phone. Its code is in this repo's history:

```
git show f59672f:tools/converter/convert.py
git show f59672f:tool/src/main/kotlin/com/thelightphone/reader/ReaderScreen.kt
git ls-tree -r --name-only f59672f -- tool      # the full list
```

- **`convert.py` is the spec for the EPUB parser.** Port it to Kotlin faithfully: container.xml
  → OPF → metadata (dc:title, dc:creator; "Untitled" / "Unknown" fallbacks) → manifest →
  spine (skip `linear="no"`, skip the `nav` item, only xhtml/html media types) → titles from
  NCX first (first occurrence per file wins), nav.xhtml fallback → `_repair_title` → HTML to
  text (block tags and `<br>` break paragraphs, skip script/style, collapse whitespace) →
  non-content filter (all of it: `MIN_CONTENT_CHARS = 300`, the title list, "also by", ad-slug
  domains, listing pages, praise pages) → untitled chapters become "Chapter N" → DRM check
  (`META-INF/encryption.xml` = skip the book, show it as "Can't open (DRM)") → encoding
  (declared, then UTF-8, then cp1252).
- **Keep the slug rule identical** (`slugify(title)`: lowercase, non-alphanumerics → `-`) and
  keep chapter numbering 1-based after filtering. With the `reading_position` table below
  unchanged, a phone that still has the September app's database keeps its saved places.
  Two books with the same slug: append `-2`, `-3` in file-name order.
- **Saved places table unchanged:** database `reading_position.db`, table
  `reading_position(bookSlug PK, chapterIndex, charOffset, updatedAt)`, exactly as the
  September app made it. Opened once with `lightContext.readerDatabase()` (wraps
  `buildDatabase`) and shared by every repository.
- **Database versions.** 1 = saved places. 2 = adds `reading_list(id PK auto, name,
  createdAt)` and `reading_list_book(listId, bookSlug, sortOrder, addedAt; PK listId+bookSlug)`.
  3 = adds `reading_status(bookSlug PK, status, updatedAt)` (`status` = the `ReadingStatus`
  enum name as text; no row = Want to Read), and fills it: every book with a saved place
  starts as `READING`. Books are keyed by slug, like saved places. 4 = adds
  `comic_position(slug PK, page, panel, updatedAt)` (§12); the 3 -> 4 step only creates it.
  Comics use `reading_status` and `reading_list_book` too, keyed "comic:<path>". **Never use a destructive
  migration**: every version bump needs a migration that keeps saved places and reading
  lists, plus a test. The SDK's `buildDatabase` can't take hand-written `Migration`s (it is
  a bare `Room.databaseBuilder(...).build()`, and `Context` is blocked), so migrations are
  Room `@AutoMigration`s declared on `ReaderDatabase`, generated from the schema files in
  `tool/schemas/` (`ksp` arg `room.schemaLocation`). **Commit the new `N.json` with each
  bump.** Hand-written SQL (a data step like the 2 -> 3 backfill, or a change auto-migration
  can't infer, like renaming or dropping a column) goes in an `AutoMigrationSpec`:
  `onPostMigrate(connection)` runs right after Room's generated statements, inside the same
  migration. `ReaderDatabaseMigrationTest` runs each generated migration against a
  recording stand-in (no SQLite engine is allowed in PC tests) and checks the exact
  statements, that every version step has a migration, and that `reading_position` and the
  list tables are unchanged and never written.
- **ReaderScreen:** keep its approach — `TextMeasurer` pagination per chapter, position as
  (chapter, char offset of the page's first character) never a page number, left 30% tap =
  back, rest = forward, crossing chapter boundaries, the chapter heading on a chapter's first
  page, `withExtraParagraphSpacing` (`"\n\n"` → `"\n\n\n"`), autosave on every turn + a
  blocking flush in `onScreenHide` / `onAppPause`, re-paginate on size change anchored at the
  current offset.
- **Fix one known flaw:** the September screen measured pages with a custom style (1.45 line
  height) but drew them with `LightText(variant = Paragraph)`, a different style — pages could
  under- or over-fill. **Draw with exactly the `TextStyle` you measure with** (the Bible
  tool's `ChapterScreen` on `main` does this with `Text(text, style = bodyStyle)`). Same for
  the chapter heading. With formatting (§6) the chapter is one `AnnotatedString`
  (`styledChapterText`, its ranges shifted for the extra paragraph spacing). The whole
  chapter is laid out once with it (`layOutChapter`, a `TextLayoutResult`), pages are cut
  from that layout's lines, and **each page is drawn from that same layout** (`drawText`,
  moved up to the page's first line and clipped below its last), never re-laid-out as a
  piece of text. That is what keeps measured = drawn with justified text: whole-paragraph
  line breaking and hyphens would wrap a page-sized piece differently, and a page ending
  mid-paragraph would lose the justification of its last line. The last 3 chapters' layouts
  are kept; a theme change lays the current one out again in the new colors, same pages.

## 8. Library order and display

Jordan's PC library is `D:\Reading\Digital Books`: ~660 EPUBs in author folders, named
like `Cemetery of Forgotten Books 01. The Shadow of the Wind - Carlos Ruiz Zafón.epub`
(`Series NN. Title - Author.epub`, or `Title - Author.epub` for standalones). He sends a
handful at a time, not the whole library. On the phone the files sit flat in
`shared/books/`, with names flattened to plain ASCII by the send script.

- **Six sort orders and a Show filter**, chosen from a sort icon (`LightIcons.REVERSE_ORDER`
  — the SDK has no dedicated sort icon) in the right slot of the Library top bar. It opens
  `SortFilterScreen`, titled "Sort & Filter": "Sort by" Author A–Z, Author Z–A, Title A–Z,
  Title Z–A, Recently read, Recently added, then "Show" All, Want to Read, Reading, Finished
  (reading status, §9), then "Group series" On, Off, then "Show covers" On, Off. The current
  choice in each section is marked with a filled circle (`SELECT_ON`, others `SELECT_OFF`).
  Tapping any row returns all four choices (`SortAndFilter`) and redraws the list; back
  leaves them unchanged. The filter and grouping apply to all books only, not to a list;
  Show covers applies to every Library list and to SeriesScreen.
- **Recently read**: last opened first — by the saved place's `updatedAt`, which the reader
  writes when a book opens, on every turn and on leaving it — then books never opened, by
  title (as Title A–Z). **Recently added**: newest EPUB first, by its modified time on the
  phone (the day the send script copied it; Book Details' "Added" date).
- All comparisons are case- and accent-insensitive ("le Carré" and "Le Carre" group
  together). Author comes from the EPUB metadata; title from the EPUB metadata with a
  leading "The", "A" or "An" ignored ("The Shadow of the Wind" sorts under S).
- Ties always fall back to **file name, A to Z** — even in Author Z–A — so an author's
  series stays in order (01, 02, …).
- **Group series** (default On): books of one series (`series` in meta.json, §6; names
  matched case- and accent-insensitively) show as one row — series name, the first book's
  author, "N books · M finished" (lighter) — which opens SeriesScreen. The filter runs
  first, so a series row counts only the books the filter shows, and a series with only one
  book shown is a normal book row. A series row sorts by its name (title orders), its
  first book's author, or its most recent book (Recently read: the latest `updatedAt` of its
  books, a never-opened series by name; Recently added: its newest EPUB), ties by its first
  book's file name. Off: every book is its own row. One comparator orders book and series
  rows alike (`libraryOrder`).
- All four are remembered in `lightContext.dataStore`: key `library_sort` (the enum name;
  missing or unknown = Author A–Z), key `library_filter` (the `LibraryFilter` name;
  missing or unknown = All), key `library_group_series` (a boolean; missing = On) and key
  `library_show_covers` (a boolean; missing = On).
  Logic: `LibraryList.kt` (`LibrarySort`, `libraryRows`, `libraryOrder`,
  `continueReadingRow`, `coverLetter`), `ReadingStatus.kt` (`LibraryFilter`) and
  `SeriesGroups.kt` (`libraryEntries`); storage: `data/LibrarySortPreference.kt`,
  `data/LibraryFilterPreference.kt`, `data/LibraryGroupSeriesPreference.kt`,
  `data/LibraryShowCoversPreference.kt`.
- Row: title (from the EPUB metadata, one line), author (lighter), progress ("Not started" or
  "NN% read", computed from chapter char counts as in the September `LibraryScreen`; a
  Finished book shows "Finished" instead, in the accent like "NN% read"). With Show covers
  On, the book's small cover sits at the left (3.6 × 5.4 grid units, cropped to fill; a
  series row shows its first book's cover). A book with no cover gets a plain block tinted
  with the text color, holding the title's first letter or digit (lighter); the block is
  blank while the picture loads. Covers are read on `Dispatchers.IO` and kept in
  `CoverCache` (in memory, oldest dropped past 16 MB, keyed by slug + size + the book's
  source stamp, so a re-prepared book never shows an old picture).
- **Continue reading** (all books only, never in a list): the first row, tinted with the
  accent (12%) and labelled "Continue reading" in the accent, then the title and its progress
  (lighter), with its cover when covers are on. It is the book with the latest saved place
  among the books on the phone that can open (`continueReadingRow`); tapping it opens the
  book at that place. Hidden when no book has been opened, or when the Show filter hides
  that book (the next most recent isn't used instead). The book keeps its normal row too.
- Empty library: "No books on this device yet." centered, lighter text. When a Show filter
  leaves nothing: "No books marked Finished." (the filter's name).
- The list is a `LightLazyScrollView` (only rows on screen are drawn). That view needs every
  row the same height, so each row (the Continue reading row too) is a `UniformRow` of 7
  grid units: title, author and progress (or series name, author, count) one line each,
  ellipsized, beside the cover.

**Long lists and huge books.** Some books have hundreds of chapters (C.S. Lewis Complete
Works: 746). Any list that can grow long uses `LightLazyScrollView` + `UniformRow` with
one-line, ellipsized text — never a plain `LightScrollView` with a row per item. Nothing
slow (parsing, reading chapter files, paging) runs on the main thread; if it takes longer
than a blink the screen says "Preparing…" instead of freezing or showing a stale page.

## 9. Screens

**LibraryScreen** (`@InitialScreen`) — two sections, BOOKS and COMICS, switched by a bar at
the bottom (two text buttons; the one showing is underlined; the last one is remembered in
`lightContext.dataStore`, key `library_section`, missing/unknown = Books). Switching goes back
to all books / all comics. The Comics section is described in §12; the rest of this entry is
the Books section. Top bar: the lists icon (`LightIcons.LARGE_LIST`) on
the left (→ ListsScreen), "Books" or the shown list's name, and on the right the sort icon
(→ Sort & Filter, §8) for all books, or a pencil (→ ListBooksScreen) when a list is shown. Tap a
book → ReaderScreen. All books opens with the Continue reading row (§8) when there is one. A list shows only its books, in the list's own order (sorting doesn't
apply); a book no longer on the phone is skipped but stays in the list. A list always shows
individual books, never series rows. The Library opens on all books each launch (the chosen
list isn't remembered). Empty list: "No books in this list yet." centered, lighter.

**SeriesScreen** — top bar: back, the series name. The series' books (those in the Library's
series row) in number order (1, 2, 2.5, 10; no number last; ties by file name), drawn with
the Library's own book rows; tapping one opens it in ReaderScreen. Progress and status are
re-read each time it comes to the front, and a book removed from the phone drops out.

**ListsScreen** — top bar: back, "Lists", + (→ ListNameScreen, new list). "All books", then
the lists A–Z; the one shown now is marked `SELECT_ON`. Tapping a row hands it back to the
Library (`goBack(LibraryView)`). Each list has a pencil (rename, via ListNameScreen) and a
bin (→ DeleteListScreen: "Delete this list? The books stay on your phone." + DELETE).

**ListNameScreen** — `LightTextInputEditor`, one line, SAVE. Hands back the tidied name; an
empty name or back hands back nothing.

**ListBooksScreen** — rearranges one list: each book has up / down arrows (none at the top /
bottom) and × to take it out of the list (the book stays on the phone). Saved at once.

**AddToListScreen** — from Contents' "ADD TO LIST" bar button: every list with an on/off
switch (`TOGGLE_STATE_ON/OFF`); tapping a row puts the book at the end of that list or takes
it out. Any number of lists.

**ReaderScreen** — top bar: back, the current chapter title, and a `LightIcons.LIST` button
that opens Contents. When the chapter sits under a heading, the title reads
"<top-level heading> · <chapter title>" ("BOOK 1: GARDENS OF THE MOON · Chapter One";
`readerBarTitle`, one line, ellipsized by the SDK). The heading on a chapter's first page is
always just the chapter title. Paged text below (§7), with italic, bold, indented block
quotes, centered "⁂" scene breaks and note markers (§6): small (0.7 em), raised, in the
theme's accent (added by `withNoteColor` when the chapter is laid out, not measured, so a
theme change never re-pages). A tap on or within 1.5 grid units of a marker
(`NOTE_REACH_GRID_UNITS`; measured on the chapter layout's character boxes, shifted to the
page, nearest marker wins) opens NoteScreen instead of turning
the page, even in the left 30%; every other tap turns pages as before. Opening a book makes a Want to Read book
Reading (Reading and Finished stay as they are). A page turn or Contents jump that lands on
the last page of the last chapter makes it Finished; reopening the book on that page, or
re-paging, does not (so a hand-set status isn't undone just by opening the book).
**Progress line** (Reading Settings, default On): one line under the page, Detail size,
lighter: "Ch 5 of 63 · 34% · 12 min left in chapter" (chapter's place in the list, the
library's percent, `percentRead`). Tapping it switches the time to "3 hr 20 min left in
book" and back (not remembered: each book opens on the chapter). It sits below the page
area, so its height is taken out of every page; while a page loads it stays, blank, so the
page's height never changes. Time left = characters from the page's first character to the
chapter's (or book's) end ÷ reading speed, rounded, at least 1 min. Reading speed: each
forward turn times the page just left (characters ÷ minutes it was up); turns under 2 s or
over 5 min are ignored, and the timer stops while the screen is hidden or the app paused.
Each timed page moves a rolling average a tenth of the way (`updatedSpeed`), kept in
`lightContext.dataStore` (key `reading_chars_per_minute`, a float; missing = 1,400).
If a chapter takes more than 300 ms to read and page (a huge chapter, or the library still
busy), the page area shows "Preparing…" (lighter, centered) and taps are ignored until the
page is ready. Tapping the chapter title opens ReadingSettingsScreen.

**ReadingSettingsScreen** — top bar: back, "Reading Settings". Opened by tapping the
chapter title in the reader. Stepper rows, each "Label   −  <value>  +" (drawn as text:
the SDK has no minus icon; Typeface uses "‹ ›" since fonts aren't a quantity), then a
"Theme  <name>" row that opens ThemeScreen, then a sample paragraph drawn with exactly the
reader's body style and margins, so every change shows live. Between them, after Margins:
an "Alignment" stepper (‹ ›) and a "Progress line  On/Off" row (the word plus the
`TOGGLE_STATE_ON/OFF` icon; tap the row to switch). At either end of a range the
button is lighter and does nothing (the value's name, not the tone, says where you are).

- **Text size** (`ReaderTextSize`): Small 0.85×, **Medium 1.0× (default)**, Large 1.15×,
  Larger 1.3×, Extra large 1.5× the SDK Paragraph size; the chapter heading scales too.
- **Typeface** (`ReaderTypeface`): **Light (the SDK font, default)**, Serif
  (`FontFamily.Serif`), Sans (`FontFamily.SansSerif`). Built-in families only, no font
  files. Body and chapter heading both use it.
- **Line spacing** (`ReaderLineSpacing`): Compact 1.25, **Normal 1.45 (default)**, Relaxed
  1.7 × the text size.
- **Margins** (`ReaderMargins`): left and right margin of the page, Narrow 0.75, **Normal
  1.5 (default)**, Wide 2.5 grid units.
- **Alignment** (`ReaderAlignment`): **Left (default)** — `TextAlign.Start`,
  `LineBreak.Simple`, `Hyphens.None`, the page the reader always had — or Justified —
  `TextAlign.Justify`, `LineBreak.Paragraph`, `Hyphens.Auto`. Only the body text: headings
  keep their own style, scene breaks stay centered, block quotes keep their indent.
- **Progress line**: On (default) / Off (above, under ReaderScreen).

Back returns all six as one `ReaderSettings` via `goBack(settings)`; ReaderScreen saves
them and re-paginates. One set for all books, remembered in `lightContext.dataStore` by
`ReaderSettingsPreference` (keys `reader_text_size`, `reader_typeface`,
`reader_line_spacing`, `reader_margins`, `reader_alignment`, each the enum name, and
`reader_progress_line`, a boolean; missing/unknown = that setting's default). Any change of
style, page width or page height (the progress line on or off) re-paginates anchored at the reader's
place — the first character of the page last turned or jumped to (`anchorOffset`), which
re-paging does not move — so switching back and forth never drifts off the passage.

**NoteScreen** — top bar: back, "Note 12" (the marker). The note's text drawn with exactly the
reader's body style and margins (paragraphs spaced as on a page), in a `LightScrollView` so a
long note scrolls. Back returns to the same page.

**ThemeScreen** — top bar: back, "Theme". Four rows, each drawn in its own colors as a
preview, the current one marked `SELECT_ON`: **Dark** (default, the SDK dark look), Light,
Sepia, Night (dark gray, warm text). Each is a `LightColors` plus an accent color
(`ReaderTheme`); the accent colors the chapter heading on a chapter's first page and the
"NN% read" text in the library. Tapping a row applies it to every screen at once
(`ReaderThemeController`), remembers it in `lightContext.dataStore` (key `reader_theme`,
the enum name; missing/unknown = Dark), and goes back. A theme change never re-pages the
book. Every screen draws inside `ThemedScreen { }`.

**ContentsScreen** — the book's chapters, with their headings (`contentsRows`, §6); tapping
one returns it to ReaderScreen via `goBack(ContentsChoice.Chapter(index))`, which jumps to that chapter's
start in place. Tapping a heading jumps to the first readable chapter under it. Headings (and
chapters with others nested under them) are drawn in the theme's accent; every row is
indented 1.25 grid units per level (up to 4 levels), so the nesting shows by position too.
A `LightLazyScrollView` of 4-grid-unit `UniformRow`s (titles one line, ellipsized); it opens
with the chapter being read as the top row. Bottom bar: "ADD TO LIST" (→ AddToListScreen), "DETAILS"
(→ BookDetailsScreen).

**Reading status** — each book is Want to Read (default, no row saved), Reading or Finished
(`ReadingStatus`, stored in the `reading_status` table, §7). Set automatically by the
reader (above) or by hand on Book Details. Status reads and writes go through
`DatabaseQueue`, so a change made just before leaving a screen is always saved.

**BookDetailsScreen** — top bar: back, "Details". The large cover (`cover-large.png`, 14
grid units tall, fitted and centered; read before the page shows, so nothing jumps; left
out when the book has none, whatever Show covers says), then the title (Subheading) and
author (lighter) at the top, then "Status" with three rows (Want to Read, Reading,
Finished), the current one `SELECT_ON`; tapping one saves it at once. That is the only
thing that can be changed here. Then "Label   value" rows (label lighter, value right-aligned,
long values wrap) in a `LightScrollView`: Series ("Name, book N"; the row is left out when
there's none), Chapters, Words, Reading time and Time left (at 250 words a minute: "About
6 h 20 min"; time left counts later chapters' words plus the unread share of the current
chapter, by characters; no saved place = the whole book), Progress (the library's "NN% read"),
File (name), File size, Added (the EPUB's modified time on the phone — the send script's `cp`
sets it to the day it was sent), Last read (the saved place's `updatedAt`, or "Not yet").
Dates use the phone's medium date format. Logic: `BookDetails.kt` (`bookDetailRows`).
Bottom bar: REMOVE FROM PHONE (→ `RemoveScreen`, §5). Once removed, Book Details hands back
true, Contents hands `ContentsChoice.BookRemoved` to the reader, and the reader closes, so
Jordan lands on the Library (or the series) without the book.
Series: calibre `calibre:series` / `calibre:series_index`, then EPUB 3
`belongs-to-collection` + `group-position`, then the file name `Series NN. Title - Author.epub`.

Quiet, fast, readable. No streaks, no stats, no notifications.

## 10. Build order

One phase per session. Don't start the next until the current one builds, its tests pass,
and Jordan has confirmed it on the phone (phases 3–5).

0. **Setup (done)** — branch, placeholder screen, scripts, this file.
1. **EPUB engine** — `epub/` package ported from `convert.py`, pure Kotlin. Unit tests build
   small EPUBs in memory (never commit real books). Also a test that, when the env var
   `READER_TEST_EPUBS` points to a folder, parses every EPUB under it (recursively) and writes
   a report to `build/epub-report.txt`: one line per book (file, title, author, chapter
   count, or the error / DRM), then full chapter titles + char counts for each book. It is
   skipped when the var is unset. Run it on a few author folders first, then the whole
   library, and summarize the failures and anything suspicious for Jordan.
2. **Data layer** — `LibraryStore` (scan, parse-once cache, stale/orphan handling) and the
   Room position model. No UI.
3. **Library + Contents screens.**
4. **Reader screen** — pagination, tap zones, chapter crossing, saved position.
5. **Polish** — typography and spacing for sustained reading, checked on the phone.

## 11. Working agreement

- If an SDK component doesn't exist, say so and propose building it from primitives.
- If a build rule blocks an approach, name what it blocked and give two alternatives.
- Don't add features that aren't in this spec. Suggest, don't build.
- Never commit `.epub`, `.cbz` or `.cbr` files, converted text, or `local.properties`.

## 12. Comics (CBZ)

Built in parts (plus Comic details and Remove from phone, after part 6): 1 = PC send script, phone storage, the Comics section that lists comics
(done); 2 = the full-page viewer (done); 3 = the panel detection engine (done, below);
4 = panel-by-panel reading in the viewer (done); 5 = polish: spreads, reading ahead, huge
comics, viewer settings, Next in folder (done); 6 = auto-crop, scan clean-up and the
connected-region panel detector (done; "Page analysis" below). All six parts are built.
Then the Marvel study's phases 1–6 (`docs/MARVEL_APP_STUDY.md` §E); phase 6, "Smarter views",
added speaker close-ups and page sections ("Close-ups" and "Sections" below).

**PC side.** `scripts\Send Comics to Phone.cmd` (→ `send-comics.ps1`). Jordan's comics are in
`D:\Comics` (~7,700 files, reading-order folders up to 5 deep, e.g. `DC Comics\01. Book I -
Earth-One (1938-1985)\00001. Action Comics #1 (1938).cbz`). Double-click: an Out-GridView
picker of every `.cbz` / `.cbr` (columns Folder, Name, Size MB; filter on a folder name, then
Ctrl+A picks it all). Drop files or folders (subfolders included) to send those; anything
under `D:\Comics` keeps its path from there, a folder from elsewhere keeps its own name, a
loose file from elsewhere goes at the top. Every `.txt` note in the same folders as the
picked comics goes too. Then:
- Questions (Enter takes the capital): "Shrink pages to phone size? (Y/n)", then with the PC
  comic tool (below) "Crop blank margins off scanned pages? (y/N)", "Clean up scans
  (straighten, whiten yellowed paper, deeper blacks)? (y/N)", and when either is on "Save
  before/after pictures of a few pages to look at on the PC? (Y/n)". When some picked comics
  were looked at before with the same choices: "Find their panels again? (y/N)".
- **Pipeline, one comic at a time**: convert (`.cbr` repacked to `.cbz` with its pictures
  unchanged: 7-Zip (`C:\Program Files\7-Zip\7z.exe` or `7z` on PATH), else Windows `tar.exe`;
  if neither opens it, that comic is skipped and the reason printed), then the PC comic tool:
  crop, clean up, shrink, find panels. A progress bar shows the page being done. Repacked CBZs
  store entries uncompressed.
- Without Java or the tool's jar (the script says so), it works as before: shrinking with
  System.Drawing (each page over 2000 px resized, JPEG 85; WebP left), no panels file, no
  crop or clean-up, and the phone finds panels itself.
- All work is on copies in `%TEMP%\reader-comics-*`, deleted at the end. **Nothing in
  `D:\Comics` is ever changed.**
- Before sending: "Picked N comic(s) and M note(s): X MB. After preparing: Y MB.", "Panels
  found on the PC for N of M comic(s).", then "Send these? (Y/N)". The before/after pictures
  (when asked for) open in the browser first: `Documents\Reader comic samples\<date
  time>\index.html`. At the end, the before / after sizes again.
- Each comic goes with its panels file (`<name>.panels.json`, same folder); a comic sent
  without one has any old one deleted on the phone (it would no longer fit).
- Test mode (no phone): `READER_COMICS_DRY_RUN=<folder>` keeps the prepared comics and panels
  files there and sends nothing; `READER_COMICS_ANSWERS=y,y,n,n` answers the questions.
- Phone path: `files/shared/comics/<relative folders>/<name>.cbz`, every folder and file name
  flattened to plain ASCII as the book script does (same `adb push` + `run-as cp` approach).

**PC comic tool** (comics upgrade, phases 3–4). `comic-tools/` is a plain Kotlin JVM module
(`include(":comic-tools")`) built into one jar, `scripts/comic-tools/comic-tools.jar`
(**checked in**, so the send script needs only Java; rebuild with `.\gradlew.bat
:comic-tools:installComicTools` after changing it or the shared code, and commit the jar). It
compiles the app's own `tool/.../comics/*.kt` (all but ComicDetails.kt; `ComicInfoName.kt`
stands in for the one function ComicPages.kt needs from it), so the page analysis is the same
code as on the phone. Run with Java (`JAVA_HOME`, Android Studio's `jbr`, or PATH) with
`-Xmx1200m -XX:+UseSerialGC`, one comic per run:
`java -jar comic-tools.jar process <in.cbz> <out.cbz|-> <out.panels.json> [--crop] [--clean]
[--shrink 2000] [--quality 85] [--samples <folder>] [--known-panels <json>]` (`Main.kt`).
- Pages in the CBZ's order (`comicPages`), each read with ImageIO (JPEG, PNG, GIF, BMP; a
  picture it can't read, e.g. WebP or CMYK JPEG, is kept byte for byte and gets no entry, so
  the phone shows it whole), then: **crop** (`cropped`: `findCrop` on the page shrunk to 800
  px, exactly the phone's Crop margins rule: only paper or scanner edges, never more than 15% a
  side, 1% given back; a spread is one picture, so its halves stay aligned), **clean up**
  (`cleanedUp`, `ScanFixes`: straighten when the ink lines up clearly better at a tilt of
  0.2°–2° (5% better, else none), corners filled with the paper's color; even out the paper:
  25-px patches of the small page whose brightest tenth is ≥ 140 and not strongly colored (≤ 80
  apart) are paper, at least 20% of patches must be, the rest take the page's median paper;
  smoothed; each pixel brightened toward paper 245 (×1 to ×1.5, never darkened) and each
  channel scaled so the paper is neutral (×0.85 to ×1.3); then a gray black (darkest 0.5%
  lighter than 16) is moved toward black by at most 40 levels), **shrink** (`PageImages.shrink`:
  longer side to 2000, halved bilinear then bicubic), a changed page saved as JPEG 85 under its
  own name; everything else in the CBZ copied as it was; entries stored. Then **panels** on the
  final page (`PanelFinder`, below).
- `--samples`: for 3 pages spread through the comic (`samplePageNumbers`: 2nd, middle, 80%),
  `<folder>/<comic>/<page>-1-before.jpg`, `-2-after.jpg`, `-3-panels.jpg` (boxes numbered).
- Output `<name>.panels.json` (`PanelsFile`): `version` 1, `tool` (`TOOL_VERSION`, now 4: bump
  when what the tool does changes), `fileSize` (of the CBZ sent), `cropped`, `cleaned`, `pages`
  keyed by entry name → `pageWidth`, `pageHeight`, `panels` (left to right, as found), `crop`
  (null = none), `levels` (null when cleaned on the PC, so the phone's Clean up does nothing);
  each panel box may carry `ink` (its ink along its longer side, `panelInk`) and `balloons` (a
  list of `{left, top, right, bottom}`, Close-ups below), a doubtful page `"doubtful": true` with
  the panels it found (Views, below), and a page with no panels `"sections": true` with its
  sections as `panels` (Sections, below). TOOL_VERSION 4 (Smarter views) added balloons and
  sections. The phone still reads a version-3 file (no balloons, no sections: those comics get
  neither until sent again).
- **Cache**: the script keeps each comic's panels file in `%LOCALAPPDATA%\LightReader\
  comic-panels\<sha1>.panels.json`, the key being the comic's full path, size, modified time,
  the choices and `TOOL_VERSION`; a cached comic is run with `--known-panels` (pages are still
  cropped / cleaned / shrunk, panels aren't looked for; only `fileSize` changes) unless asked
  to find them again.
- **PanelFinder**: the phone's `analysePage` first. When it finds nothing, and only on a page
  with a light (≥ 160) gutter that isn't the comic's first page: three looser settings
  (`gutterShare` 0.9; `gutterTolerance` 80; `gutterShare` 0.9 + `minPanelFill` 0.7), then a
  spread (wider than 1.15 × tall) half by half (a half with none is one panel). What these find
  must have ≥ 3 panels with a light gutter, and every panel's edge (2 px inside its box) must
  be at least half non-gutter (`isFramed`, `MIN_FRAMED_SHARE` 0.5, `-Dpanels.framed=` to try
  others). Checked by eye on real pages: without these limits the looser settings split covers,
  title lettering, text pages and borderless modern art badly. Last check (Earth-One, 45 comics
  × 6 pages): 201 pages with panels against 200 for the phone's analysis; Earth-One 15 × 10: 116
  → 118; New 52 8 × 10: 36 → 36; Phoenix Rising 8 × 10: 62 → 62. The gain is small; the rule is
  that a page never gets a bad split. Clean up (straightening, whiter paper) runs before it.
- `report <folder> <out> [comics] [pages]`: the phone's analysis against `PanelFinder` on pages
  spread through each CBZ; `summary.txt` and the gained pages drawn in `gained/`.
- Tests: `.\gradlew.bat :comic-tools:test` (`ComicToolTest`: tilt found and undone, paper
  evened without darkening ink, a page without paper left alone, crop limits, shrink, the
  panels file, a whole comic processed and processed again with known panels).
- **On the phone**: `ComicStore.pcPanels` reads `<name>.panels.json` beside the comic
  (`ComicPanelsSidecar`, kept in memory) when its `version` is 1 and `fileSize` matches the CBZ;
  then `panels` answers from it and never looks itself (a page left out = shown whole). A file
  that doesn't fit is ignored and the phone looks as before. Panels are ordered for the
  series' direction when shown (`orderPanels`). Cleaned on the PC: Comic Settings' Clean up
  scans row reads "Done on PC". Remove from phone deletes the panels file too.

**Phone storage.** `ComicStore` reads `File(filesDir, "shared/comics")`. A comic's path is
relative to it with "/" between parts, and its key everywhere (status, lists, saved place) is
`"comic:" + path` (`comicSlug`), which can never clash with a book slug. Each comic is read
once — its page list and its first page as a row cover (`CoverImages.saveComicRow`, 240 × 360,
cropped to fill, JPEG 85, about 20–40 KB) — into `<filesDir>/comic-library/<id>/` (`meta.json` =
`ComicMeta`: path, size + modified time + `COMIC_CACHE_VERSION`, pages; `cover-row.jpg`). `<id>`
= the first 16 hex digits of the path's SHA-1. It's read again when the size or modified time
changes or `COMIC_CACHE_VERSION` is bumped (now 2: the larger row cover replaced the old
150 × 225 `cover-small.png`). When only the version moved on (same file), the comic's
`panels.json` and its page grid thumbnails (`thumbnails-<N>/`, "Page grid" below) are kept, so its
pages aren't looked at or made small again; a changed file loses them (the whole folder goes). A CBZ that isn't a readable zip, or has no pictures, is cached
as a problem ("Can't open", not tappable). Cache folders whose comic is gone are deleted once
per launch (`removeOrphans`). Preparing and the orphan sweep share one lock across every
`ComicStore`. Pages (`comicPages`): entries ending .jpg .jpeg .png .gif .webp .bmp, not in
`__MACOSX`, not hidden (`._x.jpg`, `.DS_Store`), in natural order ("2.jpg" before "10.jpg",
folders included). Zips whose names aren't UTF-8 are opened as code page 437.

**Comics section** (the Library's COMICS). A folder browser mirroring `shared/comics/`:
subfolders first, then comics and note files mixed, all by file name in natural order, so
numbered names keep reading order (`folderItems`; other files, hidden files and `__MACOSX`
are left out). Rows are 10-unit `UniformRow`s (`COMIC_ROW_GRID_UNITS`, about two and a half
on screen; the book rows stay 7) in a `LightLazyScrollView`, each with a 5.6 × 8.4 grid-unit
block or cover at the left (the Marvel study's gap #17) and, under the cover, a 0.4-unit gap
and a 0.5-unit space for the progress bar:
- **Progress bar** (gap #18): a comic partway (a saved place, not Finished, not a bad file;
  `comicProgressFraction` = saved page ÷ pages) gets the SDK's `LightProgressBar` (theme text
  color) under its cover, in comic rows, the Continue reading row and the folder header. Not
  started, Finished, or not read yet: no bar, the space stays empty. The bar never stands
  alone: the row's text always says "Page 12 of 30", "Not started" or "Finished".
- Folder: a tinted block with an arrow, the cleaned name, "3 folders · 12 comics" (lighter)
  → ComicFolderScreen (back, the folder's name, ⋯ (`ELLIPSES`) for the folder's menu, the
  folder header, the same list, and CONTINUE or START at the bottom). The menu (`ComicFolderMenuScreen`) has one row, "Remove from
  phone": `RemoveScreen` asks "Remove 12 comics and 1 note (1.4 GB)?", then deletes every
  comic and note in the folder and its subfolders, each comic's details file and cache
  folder, then the folders left empty (deepest first, then its parents while empty; never
  `shared/comics` itself). Other files stay, and so do the folders holding them. Then the
  folder closes. The top of the Comics section has no menu.
- Comic: its cover, the cleaned title, "30 pages" (lighter), then "Not started" (lighter),
  "Page 12 of 30" or "Finished" (accent). A comic not read yet shows a blank cover and
  "Preparing…" at once; comics are read one by one in the order shown and each row fills in
  (nothing else waits). → ComicScreen.
- Note: a tinted block with a pencil, the cleaned title, "Note" → ComicNoteScreen (back, the
  title, the text in Paragraph size in a `LightScrollView`; UTF-8, else Windows-1252).
- Title cleaning (`cleanComicTitle`): drop `.cbz` / `.cbr` / `.zip` / `.txt` and a leading
  reading-order number with its separator ("00001. ", "00102a. ", "01 - ", "7) ", "12_");
  a number with no separator ("2000 AD", "1984") stays; so does a name that is only a number.
- The top of the section starts with the Continue reading row (accent tint, "Continue
  reading", title, progress, its cover and bar): the comic with the latest
  `comic_position.updatedAt` still on the phone (`lastOpenedComicPath`). Empty: "No comics on
  this device yet."; an empty subfolder: "This folder is empty."
- **Folder header** (gap #19; ComicFolderScreen only, not the top of the section, which has
  the Continue reading row): the first row, tinted like Continue reading, opens the folder's
  comic to read (`folderTarget`): the comic opened last (latest saved place) among the comics
  in this folder or the folders under it, still on the phone; if that one is Finished, the
  comic after it in this folder's own list (it stays when there's none after it); nothing
  opened yet: the folder's first comic. It shows that comic's cover and bar, "Continue
  reading" or "Start reading" (accent), its title, its progress, and "12 comics · 3 finished"
  (the folder's own comics; a folder holding only folders says "3 folders"), lighter.
  The bottom bar holds one button, CONTINUE (or START when nothing was opened), always in
  reach while the list scrolls; it opens the same comic (left out while it can't open). No
  header (and no button) when there's no comic to open. Worked out with the rows on every
  load, so it follows the reading.
- Top bar: lists icon (ListsScreen, first row "All comics"), "Comics" or the list's name,
  and a pencil when a list is shown (→ ListBooksScreen, each comic with its folder). A list
  in the Comics section shows only its comics, in list order; in the Books section only its
  books. No Sort & Filter for comics.
- Reloaded every time it comes to the front; reading comics in the background stops while
  it's hidden.

**ComicScreen** — the viewer. Black background, no bars. Two reading modes, **Panels
(default)** and **Full page** (`ComicReadingMode`), switched by the mode button in the
overlay's top bar (it reads PANELS or FULL PAGE, the mode in use) or by a double-tap
(below); remembered per series (Series reading, below), the last one used also in
`lightContext.dataStore` key `comic_reading_mode` (the enum name; missing/unknown = Panels).
**Gestures** (Marvel study gaps #6–#8,
`docs/MARVEL_APP_STUDY.md` B2, B5), the same in both modes:
- **Taps** (`pageTap`): three full-height columns, whatever the height: the left quarter
  (`SIDE_TAP_FRACTION` 0.25; x < 270 on the phone) goes back, the right quarter (x > 810) goes
  on, the middle half shows the overlay (nothing before the first page, and past the last the
  end card, below). There is no top strip any more. With the overlay up, a middle tap hides it
  and a side tap hides it and still turns. A single tap waits a moment to be sure it isn't a
  double-tap.
- **Swipes** (`pageSwipe`): a finger moving sideways at least 8% of the screen's width
  (`SWIPE_MIN_FRACTION`) and more than 1.5× as far as up or down (`SWIPE_SIDEWAYS_RATIO`), then
  lifting: to the left goes on, to the right goes back, as the side taps (a view in Panels mode,
  a page in Full page mode). Up or down, too short, or any gesture that used two fingers: nothing.
  In Full page mode a zoomed page, or a spread wider than the screen (`pansSideways`), is dragged
  instead and doesn't turn.
- **Double-tap**: switches Full page ↔ Panels and shows "Panels on" or "Panels off" near the
  bottom for 2 seconds (`ScreenMessage`, through the SDK's `LightModalManager`; the words say
  it, the theme's colors, outlined; it takes no touches and goes when the comic closes). Into
  Panels it opens the view under the finger (`stepAt` / `viewAt`: the smallest view holding the
  spot, else the nearest; a turned spread's spot is turned back, `rotatedSpotInPage`), even
  while the page's panels are still being looked for. Into Full page, the page fitted.
- **Long press**: shows the overlay, nothing else.
- **Pinch** (Full page mode): zooms (below). Double-tap no longer zooms.
- **Full page mode**: the page fitted whole to the screen (`fitScale`, centered); taps and swipes turn pages.
- **Spreads** (Full page mode only; `isSpread`: a page wider than tall; `pageLayout`): fitted to
  the screen's height, wider than the screen (`PageLayout.FIT_HEIGHT`, `PageGeometry(fitHeight
  = true)`), opening at its left edge going forward and its right edge going back
  (`startZoom`). Drag moves it sideways until its edge meets the screen's (so a swipe doesn't
  turn it); taps still turn pages (it counts as fitted), pinch zooms as on any page. With **Rotate
  spreads** On (Comic Settings; key `comic_rotate_spreads`, a boolean; missing = Off) a spread is
  instead shown turned a quarter turn, its top to the screen's left (`PageLayout.ROTATED`:
  the picture is turned when decoded, `ComicPageImages.turnLeft`), fitted whole — turn the
  phone clockwise to read it. Sharp pieces of a turned page are read from the page
  (`rotatedRegionInPage`) and turned too. In Panels mode a spread is laid out like any page.
  Switching mode or Rotate spreads reads a spread's picture again for its new layout.
- **Panels mode** (framed like the Marvel app, `docs/MARVEL_APP_STUDY.md` §B): the page zoomed
  so the current panel fills the screen less a margin (**Panel margin**: **None 0% (default
  for a series with nothing saved: each view edge to edge)**, Tight 1%, Normal 3%, Roomy 6% of
  the screen's shorter side; `PanelMargin`, `panelZoom`), centered even at the page's edge (the page may sit past its
  edge here, unlike pinching), at most 4×. A tap on the right (or a swipe left) moves to the
  next panel in reading order, on the left (or a swipe right) to the previous one, sliding there (**Panel transition**: Off =
  a jump, Fast 150 ms, **Smooth 250 ms (default)**; `PanelTransition`; `between` moves the
  part on screen evenly; drawn in ComicScreen with an `Animatable` for `ZoomMove.durationMs`,
  from wherever the page was last drawn, so a tap mid-move carries on smoothly). Every move
  the viewer makes itself (to a panel, out to the whole page, switching mode) uses that speed.
  **Panel transition is no longer offered** (Marvel study phase 3, Jordan's call): on the phone
  LightOS turns system animations off, so every move is an instant jump anyway (study C3). The
  setting has no row; the saved value (`comic_panel_transition`) and the movement code are
  unchanged.
  - **Hide rest of page** (Comic Settings, "Panels mode, all comics"; key `comic_hide_rest_of_page`, a
    boolean; missing = On): everything on the screen outside the view shown is drawn black
    (`ComicViewState.viewBox`, `screenBoxOf`; a clip drawn over the page in ComicScreen), so only
    the one view shows; neighbouring panels are hidden, not dimmed. The black box slides with the
    page during a move (`ScreenBox.towards`) and opens out to the whole screen on a whole-page step.
    Off: the rest of the page shows round the view, as before.
  - **Steps** (`pageSteps`): a page is its views, plus the whole page fitted as a step of its own
    before them (**Show whole page first**, key `comic_whole_page_first`; missing = Off) and after
    them (**Show whole page last**, key `comic_whole_page_last`; missing = On); both in
    Comic Settings, "Panels mode, all comics", booleans. A whole-page step **waits for a tap**: nothing
    moves on by itself. A tap on the right goes to the next step, past the last step to the next
    page's first step (with Show whole page last Off, the last view goes straight to the next
    page); on the comic's last page, to the end card. A tap on the left goes to the previous step,
    before the first to the previous page's **last** step: with Show whole page last On, back from
    a page's first view shows the previous page whole, and back again steps through its views in
    reverse. A doubtful page's first view already is its whole page, so Show whole page first adds
    no second one. Switching either setting keeps the view shown (on a whole page that's gone,
    the nearest view). The slider opens a page on its first step.
  A page with no panels (or one that can't be read) is one step, shown whole; the next tap
  turns the page. Pinch and drag do nothing in Panels mode (a sideways swipe steps, above).
  Switching to Full page zooms out to the whole page; switching to Panels by the overlay's mode button
  goes to the page's first view (never a whole-page step), by a double-tap to the view under
  the finger.
  Everything here that says "panel" steps through the page's **views** (below), and the saved
  `panel` is the view's number (`savedStepNumber`).
- **Views** (`comics/ViewPlanner.kt`, `planViews`; the merge-and-divide idea is from chika,
  github.com/batunii/chika, MPL: idea only, no code). Between the detector and the viewer
  (`ComicViewModel.panelsOf`), each page's panels, in reading order, become views, worked out
  for the screen (1080 × 1240 until the page area is measured) and the Panel margin:
  - **Group small panels** (Comic Settings, "Panels mode, all comics"; key `comic_group_panels`, a
    boolean; missing = On): neighbours in reading order that would each be shown at over 2.5×
    (`SMALL_PANEL_ZOOM`), in one row (heights overlapping by half the smaller), become one view
    while the group still shows at 2× or more (`GROUP_READABLE_ZOOM`) and covers no other panel
    (10% of it). Turning it on or off goes back to the page's first view.
  - **Divide**: a panel that fits whole at under 2× (`DIVIDE_UNLESS_ZOOM`) and is at least 1.8×
    taller or wider than the screen's shape (`DIVIDE_SHAPE`) becomes 2 views along its long side,
    3 from 2.8× (`THREE_VIEWS_SHAPE`). Each cut is at the emptiest of 48 slices (`INK_SLICES`)
    within 12% (`CUT_REACH`) of the even split, each slice counted with its two neighbours so a
    balloon's gap between lines of lettering never looks empty; ties go nearest the even split.
    The ink (`panelInk`: the share of pixels darker than 100 in each slice, per thousand, on the
    800 px page) is measured when the page is looked at and cached with each panel (`PanelBox.ink`);
    without it the cut is even.
  - **Doubtful pages** (Page analysis step 6): instead of no panels, the page keeps what was found
    with `doubtful` set; its first view is the whole page (its crop), then its panels. A doubtful
    page is never cut into sections.
  - **Close-ups** (Marvel study gap #13; `comics/Balloons.kt`; Comic Settings, "Panels mode, all
    comics", **Speaker close-ups**, key `comic_close_ups`, a boolean; missing = On): a panel that
    isn't grouped or divided, shows at under 2× (`CLOSE_UP_UNLESS_ZOOM`), and holds balloons in at
    least 2 places gets, after the whole panel, one view per group of balloons, in reading order
    (right to left in a right-to-left series): the panel's full height, as wide as that height at
    the screen's shape (wider if its balloons need it), centred on them and kept inside the panel
    (`closeUps`). Balloons are grouped left to right while a group still fits in one such view (or
    the next starts before the group ends). None when that width is over 70% of the panel
    (`CLOSE_UP_MAX_SHARE`: hardly bigger), or for one group. A balloon whose middle lies in
    another panel's box belongs to that panel (`ownBalloons`; boxes can overlap). The speaker is
    usually beside or under their balloon; no figures are detected. A divided panel's cut (above)
    is never put through a balloon while a slice clear of balloons lies within reach (`cutAt(...,
    balloons)`). Switching it goes back to the page's first view.
  - **Balloons** (`findBalloons`, run on every panel to step through, on the leveled gray the
    panels were found on, 800 px, or 1600 px after a second look; cached per panel as
    `PanelBox.balloons`, page pixels): a 4-connected piece of pixels ≥ 215 (at most
    30% of its panel, at least 100 px and 0.2% of it) whose holes (pixels inside its box not
    reachable from the box's edge without crossing it) look like lettering: with the holes it
    fills ≥ 45% of its box; ≥ 5 hole pieces (8-connected); holes 10–50% of it, none over 20%;
    averaging ≤ 150 gray (letters shrunk to 800 px are gray at their edges, about 125–135 on real
    pages; white art's holes are about 200); their middle height ≤ 45% of the piece and ≤ 3% of the
    page. White art (sky, shirts) has no lettering, so it isn't taken; joined balloons are one box;
    colored captions (Marvel's yellow boxes) are pulled to middle gray, so aren't found.
  - **Sections** (Marvel study gap #14; `comics/PageSections.kt`, `findSections`; Comic Settings,
    "Panels mode, all comics", **Split pages with no panels**, key `comic_page_sections`, a
    boolean; missing = On): a page left with no panels (Page analysis step 7) whose border gives
    a background gray (`gutterLevel`: light paper or a plain dark page) is cut along bands of that
    background (pixels within 40) at least 1.5% of the page tall, right across it (a line counts
    with ≤ 0.4% ink). Each piece's box has its blank columns trimmed; a first or last piece with
    under 0.2% of the page's ink (a page number, a running head) is left out. Neighbours are
    joined (the pair whose joined box shows biggest) until there are at most 4 (`MAX_SECTIONS`)
    and none is under 8% of the page tall. Kept only with 2–4 sections, each showing at least
    1.25× bigger than the whole page fitted (`MIN_SECTION_ZOOM`, on the phone's 1080 × 1240),
    else the page stays whole. Cached as `PagePanels.sections` with the sections as its
    `panels`. In Panels mode they're shown top to bottom as they are (no ordering, grouping,
    dividing or close-ups), and the page always ends on the whole page, whatever Show whole page
    last says (`pageSteps(endsWhole = true)`). Never on a comic's first page (its cover). Only
    full-width bands are used: a page with art running down its whole height (Marvel's recap /
    credits page, the hero beside the credits) stays whole.
- **Panels off the main thread**: `ComicStore.panels` (panels.json, else detected) runs on its
  own one-at-a-time dispatcher, beside the picture decoding: the page shown first, then the
  next page in the reading direction, then the one before, so turning either way doesn't wait.
  Page changes cancel what's queued (pages beyond the one shown and its two neighbours). In
  Panels mode, or whenever Crop margins or Clean up scans needs it. If the page shown is still waiting
  for its panels, it shows whole, taps on it are ignored, and it slides into its panel as soon
  as they're known. The pages are read through the viewer's open CBZ (`OpenComic`), and
  `ComicStore` keeps the comic's panels.json in memory once read (a 600-page comic's file isn't
  parsed again per page; each page found is still written to disk at once).
- **Reading ahead** (so turns are instant): the next page's picture (above, Memory) and its
  panels are read while the current page is up. In Panels mode, once the spot on screen is
  sharp, the sharp piece for where the next tap forward lands is read too (`nextPanelSpot`:
  the next panel, or the next page's first) and used the moment the move starts. Work for
  pages left behind is dropped: a page change cancels queued pictures, panels and pieces
  (a decode already running finishes and is thrown away), and pages open for pieces are
  closed except the one shown and the next.
- **Zoom** (Full page mode): pinch zooms around the fingers, 1× (fitted) to 4× (`MAX_ZOOM`);
  pinching back to 1× fits it again. A zoomed
  page is dragged to move it, only until its edge meets the screen's (`PageGeometry.clamp`;
  a side narrower than the screen stays centered). While zoomed, side taps and swipes don't
  turn pages (the middle column still shows the overlay; a double-tap still switches to Panels,
  at the view under the finger); pinch and drag work. Turning a page
  always shows the next one fitted. The sharp piece (below) works in Panels mode too.
- **Overlay** (Marvel study phase 3, gaps #9–#11 and #15; a middle-column tap or a long press;
  a tap on the page hides it, a side tap turning too). It floats over the page, in the theme's
  colors, and the page doesn't move:
  - **Top bar** (3 grid units, built from SDK pieces because `LightTopBar` has one right slot):
    back, the title (one line, ellipsized), the **mode button** — the word PANELS or FULL PAGE,
    the mode in use; tapping it switches to the other (`switchMode`, the same as the old bar:
    into Panels, the page's first view) and the word changes — and ⋯ (`ELLIPSES`), which hides
    the overlay and opens **ComicSettingsScreen**.
  - **Bottom panel**: a row with **PAGES** (a word button at the left, opens the page grid,
    "Page grid" below) and the page slider beside it (`LightTouchableProgressBar`; neither is
    drawn for a one-page comic, `showsPagesButton`), then a `LightBottomBar`: the rewind icon (`REWIND`, previous comic) at the left, "12 / 30"
    (`pageOfText`; the slider's page while it's dragged) in the middle, the fast-forward icon
    (`FAST_FORWARD`, next comic) at the right. They open the nearest
    comic that can open, or note, before / after this one in its folder (`neighbourInFolder`:
    `itemsBefore` nearest first, `itemsAfter`), handed back to the opener as NEXT IN FOLDER is
    (`goBack(NextInFolder)`), so this comic closes and back returns to the folder. Both are
    looked for once (`findNeighbours`, off the main thread; a comic not read yet is read then)
    the first time the overlay opens or the last page shows. A button is left out while there's
    nothing that way or it isn't known yet: its absence says so, not a lighter tone.
- **Page grid** (Marvel study phase 5, gap #12; `PageGridScreen`, `PageGridViewModel`,
  `PageGrid.kt`): PAGES in the overlay hides the overlay and opens it. Top bar back, "Pages".
  Every page as a thumbnail, three to a row (`GRID_COLUMNS`), in page order left to right
  (the study says nothing about the grid and reading direction, so a right-to-left series is
  in page order too), the page number under each (Detail, lighter). The page being read is
  outlined in the accent (0.2 grid units) and labelled "12 · Now" in the accent
  (`gridPageLabel`): a shape and a word, not only the color. It opens with that page's row at
  the top (`gridOpeningRow`). Tapping a page closes the grid and hands its index back
  (`goBack(Int)`); the viewer opens it on its first step and saves the place, exactly as a
  slider jump (`ComicViewModel.jumpToPage`); the page shown already just stays. Back leaves
  the comic as it was.
  - **Rows**: a `LightLazyScrollView` of 11-unit `UniformRow`s (no divider), each holding 3
    cells (a short last row keeps its columns); the thumbnail is fitted in an 8-unit-tall box
    the width of its column, keeping its shape. A thumbnail not ready (or a page that can't be
    read) is the plain placeholder block, page-shaped (2:3), with the page number.
  - **Making thumbnails**: only when the grid is open, and only what's on screen: whenever the
    rows on screen change (`snapshotFlow` on the list), the wanted pages are those rows top to
    bottom, then 2 rows below (`GRID_ROWS_AHEAD`), then 1 above (`GRID_ROWS_BEHIND`)
    (`thumbnailOrder`). One worker takes the first not done (`nextThumbnail`), one at a time on
    its own one-thread dispatcher: the saved file if there is one, else the page read through
    the grid's own `OpenComic`, decoded with a power-of-2 `inSampleSize` that keeps it at least
    the thumbnail's size (never the full page) in RGB_565, scaled down to fit 280 × 320 px
    (`THUMBNAIL_WIDTH_PX` / `THUMBNAIL_HEIGHT_PX`; `ComicThumbnails.make`), and saved as JPEG
    80 (about 10–20 KB). A page that fails isn't tried again while the grid is open. At most 36
    thumbnails are kept in memory (`MAX_THUMBNAILS_IN_MEMORY`, about 5 MB); past that the oldest
    not wanted now go first (`thumbnailsToDrop`). Leaving the grid (or the app pausing it)
    cancels the queue (a thumbnail being made finishes and is saved); the grid's CBZ is closed
    when it goes. The viewer turns no pages while the grid is up, so page turns never wait on it.
  - **On disk**: `comic-library/<id>/thumbnails-<THUMBNAIL_VERSION>/0001.jpg`, `0002.jpg`, …
    (`thumbnailFolderName`, `thumbnailFileName`: page number, 1-based, 4 digits), written to a
    temp file then moved, and only while the comic is still the one the grid opened
    (`ComicStore.saveThumbnail`). `THUMBNAIL_VERSION` (now 1) is separate from
    `COMIC_CACHE_VERSION` (still 2: nothing in meta.json or the row cover changed, and
    thumbnails are made only when the grid opens): bump it when thumbnails change; a comic's
    folders of other versions are deleted when its grid next opens (`dropOldThumbnails`). A
    `COMIC_CACHE_VERSION` bump keeps them (like panels.json); a changed comic file, Remove from
    phone (`ComicStore.remove`, also counted in its size) and the orphan sweep delete them with
    the cache folder.
- **ComicSettingsScreen** (top bar back, "Comic Settings"): every setting, whatever the mode in
  use, in a `LightScrollView` of `OnOffRow` / `StepperRow` rows under lighter headings:
  "This page" (Panels on this page, Two-page spread), "This series" (Direction ‹ ›, Spreads ‹ ›,
  "Rotate spreads (Full page)", Panel margin ‹ None ›, Clean up scans ‹ Auto ›: Off, Auto,
  Strong, or "Done on PC"), "Panels mode, all comics" (Group small panels, Hide rest of page,
  Show whole page first, Show whole page last, Speaker close-ups, Split pages with no panels),
  "All comics" (Crop margins, Auto-advance).
  Bottom bar: ADD TO LIST (→ AddToListScreen) and DETAILS (→ ComicDetailsScreen, "Comic
  details" below). It's handed the open comic's `ComicViewModel` (the viewer stays open
  underneath), so each change applies at once and is saved as it was from the old overlay (a new
  margin re-zooms the panel shown; Crop margins reads the page again). Settings are remembered
  for every comic (`ComicViewSettingsPreference`: `comic_rotate_spreads`, `comic_crop_margins`,
  `comic_hide_rest_of_page`, `comic_whole_page_first`, `comic_whole_page_last`,
  `comic_close_ups` and `comic_page_sections`, booleans;
  missing/unknown = the default; the margin, mode, direction, spreads and Rotate spreads per
  series, below), except Clean up scans, remembered per folder (`ComicCleanUpPreference`: key
  `comic_clean_up:<folder path>`, "" for the top folder, the `CleanUp` name; missing/unknown =
  Auto). A comic removed in DETAILS closes the settings screen and the viewer.
- **Crop margins** (default On): the page shown is its crop box (Page analysis, below), in
  both modes. The picture decoded is only the crop (`decodeFitted` cuts it while scaling), and
  zoom, pan, panels (`PixelRect.within(crop)`), sharp pieces (moved back by the crop's corner)
  and the spread test all work in the crop's own pixels. Off: the whole page, as before.
- **Clean up scans** (default Auto, per folder): drawn with a Compose `ColorFilter.colorMatrix`
  from the page's cached levels (`cleanUpMatrix`), on the fitted picture and on the sharp
  piece, so no second bitmap is kept. Each channel is stretched from its black point to its
  white point, then a little contrast is added: Auto (black shared by the channels, at most
  48; gain at most 1.8×; contrast 1.08), Strong (each channel its own black, at most 80; gain
  at most 2.5×; contrast 1.2). The gain cap keeps a page with no white (a red sky) from
  shifting color. Off, or a page not yet looked at: drawn as it is.
- **Looking at pages first**: whenever Crop margins, Clean up scans or Panels mode needs it
  (with the defaults, always), a page is looked at (`ComicStore.panels`, below) before its
  picture is read, and the next page and the one before are looked at ahead, as panels were. While the slider is dragged the page
  number follows the finger; the page itself opens once the finger rests 200 ms
  (`SLIDER_REST_MS`), so pages dragged past are never read or saved.
- **End card** (a tap forward on the last page, fitted or after its last step): the theme's
  colors; top bar back (leaves the comic) and "Finished"; the title, "Finished" (accent), then
  "Next in folder" (lighter) and its title — the next comic that can open, or note file
  ("… (note)"), after this one in its folder's order (`itemsAfter`; a comic not read yet is
  read then), looked for once as soon as the last page shows or the overlay opens (with the
  previous one) — or "Last in this folder.".
  Bottom bar: LAST PAGE (back to the page) and NEXT IN FOLDER (when there is one). Showing
  the card makes the comic Finished (even when it was opened on its last page).
  NEXT IN FOLDER closes this comic and hands the next one back (`goBack(NextInFolder)`) to the
  screen that opened it, which opens it (`openComic` in ComicFolderScreen.kt), so a run of
  comics never piles screens up and back returns to the folder.
- **Memory**: a page's bytes are read from the CBZ (`ComicPageImages`) and decoded with a
  power-of-2 `inSampleSize` that keeps it at least the fitted size, then scaled to exactly
  that (a spread at its height-fitted size, or turned). Kept: the page shown and the next one
  in the reading direction (`pagesToKeep`, read ahead), nothing else. While zoomed, once the
  fingers rest 150 ms, the part on screen is decoded by `BitmapRegionDecoder` at the detail the
  zoom needs (`visibleRegion`, `regionSampleSize`) and drawn over the enlarged fitted picture;
  one piece shown, plus one read ahead in Panels mode; at most two pages (shown and next) open
  for pieces. Decoding runs one picture at a time off the main thread; a
  picture no longer wanted is skipped or thrown away. GIF / BMP pages zoom without the sharp
  piece. A page slower than 300 ms shows "Preparing…"; one that can't be read shows
  "Can't show this page." (gray on black, any theme). The CBZ is opened once when the viewer
  opens and closed when it goes (`OpenComic`), so a page read doesn't reread the zip's list.
- **Huge comics** (omnibuses, 500+ pages): nothing is done per page up front. The page list
  comes from the zip's own list of files (read once, when the comic is first prepared, with
  its cover: no page picture but the first is opened) and is cached in meta.json; the viewer
  reads only the pages shown and next. Saving the place is one small row
  (`comic_position`); the slider waits for the finger to rest (above).
- **Place and status**: it opens on the saved page (`openingPageIndex`, page 1 the first
  time), and in Panels mode on the saved step (`openingStep`; 0 or none = the page's first step).
  Opening counts as opening the comic: Want to Read → Reading, and its
  `comic_position` is stamped now. Every page turn, panel move or slider jump saves the page
  and panel (0 in Full page mode or for a page shown whole; through
  `DatabaseQueue`); leaving the screen or pausing the app saves it and waits
  (`DatabaseQueue.writeNow`). Reaching the last page by a turn or the slider makes it
  Finished; reopening it there does not (as books), but going on to the end card does.

**Series reading** (the comics upgrade, phase 1). A comic's series is its folder.
- **Kept per series** (DataStore keys `comic_series:<folder>:<setting>`): the mode (`mode`), the
  Panel margin (`margin`, the "zoom level" of Panels mode), Rotate spreads (`rotate_spreads`),
  Direction (`direction`, `ReadingDirection`: Left to right / Right to left) and Spreads
  (`spreads`, `SpreadSetting`: Auto / Off), plus Clean up scans as before. A series with nothing
  saved starts with the mode and Rotate spreads used last (the old global keys, still written on
  every change), the margin last picked by hand in Comic Settings (`comic_panel_margin_picked`,
  written only when the margin itself changes), else **None**; left to right and spreads Auto.
  (The old `comic_panel_margin` key was written with any setting's change, so it held Normal for
  anyone who never picked a margin; it is no longer read. A margin already saved for a series
  is kept.) Panel transition, Crop margins, Auto-advance (`comic_auto_advance`), Group small
  panels (`comic_group_panels`), Hide rest of page and Show whole page first / last stay one
  setting for every comic.
- **Right to left** (manga): `pageTap(rightToLeft = true)` mirrors the side columns (the right
  quarter goes back, the left quarter on; the middle is still the overlay) and
  `pageSwipe(rightToLeft = true)` the swipes (a swipe right goes on, left goes back); panels are read from the right in each row (`orderPanels` mirrors the page, runs
  `readingOrder`, mirrors back; panels are stored left to right and ordered when shown, so a
  change of direction needs no new detection); a height-fitted spread opens at its right edge.
- **Spreads**: `isSpreadPage` = the page set by hand, else (Spreads Auto) wider than tall. In
  Panels mode a spread's panels are read one page at a time (`orderPanels(spread = true)`: the
  left half first, or the right half right to left), unless a panel runs across the middle, when
  the spread is read as one page.
- **This page** (Comic Settings, top): "Panels on this page On/Off" (Off = in Panels mode this
  page is always shown whole) and "Two-page spread On/Off" (flips the page from what its shape says;
  set back, the choice is dropped). Kept per comic in `comic_pages:<path>` (a string set:
  `spread:<page>`, `single:<page>`, `whole:<page>`; `PageOverrides`).
- Comic Settings groups its rows: "This page", "This series", "Panels mode, all comics", "All comics".
- **Reading ahead**: two pages ahead (pictures and page analysis) while the app has room for
  three more screen-sized pictures plus 64 MB (`pagesAhead`, checked at each turn), else one.
- **Auto-advance** (Comic Settings, "All comics", default Off): at the end card, as soon as the next
  comic in the folder is known it opens by itself (`advanceTo`, handed back like NEXT IN
  FOLDER). A note next, or nothing after this comic ("Last in this folder."), leaves the card up.
- **Forget my place and settings** (phase 2): `RemoveScreen(offerForget = true)` for comics and
  comics folders shows an "Also forget my place and settings" row (off at first). On, the
  removed comics' `comic_position` rows and `comic_pages:<path>` go, and for a folder its series
  settings and those of every folder under it (`isSeriesKeyOf`; `ComicForgetting`). Status and
  lists are kept. The PC's remove script asks the same (Y/N, Enter = No) and, on Yes, appends
  "comic<TAB><path>" / "folder<TAB><path>" lines (folders it removed because they were left empty)
  to `files/shared/comics-forget.txt`, which the Library forgets and deletes on its next launch
  (`forgetPending`). The script also deletes a comic's `.details.json` and `.panels.json`.

**Page analysis** (part 6; `comics/PageAnalysis.kt`, `analysePage`, plain Kotlin, run on the
phone by `ComicPageImages.findPanels` and on the PC by the report). A page is decoded small
(`inSampleSize` keeping at least 800 px on the long side), shrunk by averaging each channel to
800 px (`shrinkColorToLongSide`), then:
1. **Crop** (`findCrop`, `PageCrop.kt`): from each side, lines are cut while blank — at least
   97% of the line within 24 of its middle gray, and that gray is paper (≥ 170) or scanner
   bed / shadow (≤ 120), or within 24 of the last blank line's (a shadow fading into paper).
   Flat mid-gray art at the edge is never cut. Three rounds, so a shadow down one side doesn't
   stop the rows. Never more than 15% of a side (`MAX_CROP_SHARE`); 1% of the shorter side is
   given back round the content. Found on the small picture, rounded outward to page pixels.
2. **Levels** (`measureLevels`, `ScanCleanUp.kt`): each channel's darkest and brightest level
   inside the crop, ignoring 0.5% of the pixels at each end.
3. **The detector's gray** (`leveledGray`): the Strong stretch without contrast, then light,
   strongly colored pixels (more than 40 between brightest and dullest channel) pulled down
   toward middle gray, so yellow art is never paper. Dark colors are left (navy gutters). The
   gutter gray is read off the whole leveled page's border (`gutterLevel`), else white then black.
4. **Panels**, inside the crop: the region detector first, then the XY-cut (straight, then
   slanted gutters), each with every gutter gray, then (light gutters only) the XY-cut along
   drawn border lines; the first result passing `isReliableSplit` wins (a border split must also
   tile its area: panels ≥ 85% of the box round them, `tilesItsArea`), else the page has no
   panels. (`PageLook.method`: REGIONS, XY_CUT, BORDERS, NONE.)
5. **Page furniture** (`PanelChecks.kt`): the winning split is dropped and the page kept whole
   (`PageLook.note` "page furniture" / "text page") when it's a contents / credits layout
   (`looksLikeFurnitureLayout`, ported from PanelsPlus, MIT, see `THIRD_PARTY_NOTICES.md`: ≥ 6
   pieces, one strip ≥ 90% of the height and 20–50% of the width holding ≥ 75% of the ink and
   ≥ 60% ink itself, every other piece beside it and together < 30% ink) or a text page (over
   35% of the ink outside every panel, `isMostlyTextOutside`).
6. **Confidence and second look**: each panel is scored (`panelDoubts`, factors multiplied):
   BLANK_INSIDE ≥ 95% paper (0.45), INNER_GUTTER a band of gutter lines with solid lines both
   sides crossing it (0.4), WEAK_BORDER < 50% ink on the line 2 px inside its box, sides on the
   picture's edge left out (0.75), OVERSIZED > half the page with other panels (0.75). Any panel
   under 0.5 (`DOUBT_LIMIT`) makes the page doubtful: it's looked at again from scratch at 1600 px
   (`SECOND_LOOK_LONG_SIDE`; `analysePage(larger = …)`, decoded only then — on the phone a
   second `BitmapFactory` decode in `ComicPageImages.findPanels`, on the PC and in the report
   from the page itself). A second look with panels and no doubt wins ("second look");
   otherwise the page is kept whole ("doubtful"; also with no `larger`). A doubtful page's panels
   are kept as its `candidates` (`PageLook.doubtful`, `panelsToStep`): the phone and the PC
   tool save them with `doubtful`, and Panels mode shows the whole page first (Views).
7. **Sections and balloons** (Smarter views): a page left with no panels and not doubtful (also
   "page furniture" and "text page") gets its `sections` (`findSections` on the cropped leveled
   gray, the background from the whole page's border); then every panel to step through gets its
   `balloons` (`findBalloons`). `PageLook.viewBoxes` = the panels to step through, else the
   sections. Neither changes which pages have panels.

**Region detector** (`RegionPanelDetector.kt`, `findRegionPanels`): gutter-colored pixels
(`isGutterLevel`, same tolerance as the XY-cut) are flooded from the crop's border; everything
the flood doesn't reach is content, and each 4-connected piece of it a candidate. Needs no
straight gutter across the page, so tilted scans and uneven rows split. Then:
- interiors are already filled (the flood can't get inside a frame). A region over 2% of the
  page is eroded by 2 px (a square, scaled at 1600 px): when that breaks it into two or more
  parts of ≥ 0.5% of the page, each also ≥ 80% the region's own pixels, each part (grown back
  2 px) is a candidate (panels touching through a thin tail or corner) (`erodedParts`);
- a region that is two panels joined by a balloon is cut across the gutter: ≥ 2 lines where
  the region fills ≤ 50% (`bridgeShare`), with lines ≥ 70% (`edgeShare`) within 3 lines plus
  1° of drift across the box (a skewed scan's frame edge) on both sides (the panels' edges);
  rows first, then columns, 4 deep. The balloon isn't cut in the gutter (`balloonSideCut`):
  when the run's first line is > 10% fuller than its last (the balloon bulges toward its middle),
  the whole run goes to that side, and the other way round; else the cut is in the middle;
- **bleeding panels**: frame edges (`frameEdges`: ink with 3 px of paper outside, followed
  as they drift up to ~1.2°, gaps ≤ 3 px bridged, ≥ 15% of the side) give spans: a horizontal
  and a vertical edge meeting at a corner (within 1.5% of the long side), or two opposite edges
  overlapping by 80%, reaching the picture's edge on an open side, and holding no other long
  frame edge (over half the span) inside. Two or more pieces ≥ 80% inside a span, together
  filling ≤ 60% of it (the rest flooded paper; real panels would tile it), become one panel
  (span ∪ pieces), exempt from the fill check below (`mergeBleedingPanels`);
- if any region big enough for a panel fills < 80% of its box (`minPanelFill`), nothing is
  kept: figures on a dark cover the flood ran round;
- specks (< 0.05% of the page, `speckShare`) are dropped; balloons, captions and strips (under
  1% of the page, or thinner than 6% either way) join the nearest panel within 2.5% of the
  long side (`joinGapShare`) unless that would stretch it over another panel (a page title);
  the rest are dropped;
- boxes overlapping by 30% of the smaller (`overlapShare`) merge;
- a box that is really several panels the flood couldn't get between (gutters closed off from
  the page's edge) is cut the same way as a balloon's bridge, but on lines ≥ 95% gutter color
  with solid edges both sides (a row of white balloons has no solid edges), only if every
  piece is panel-sized;
- **stray ink** (`attachStrayInk`): content pieces of ≥ 12 px (at 800) outside every panel and
  not touching the picture's edge (scan shadow) are grouped into blocks (gaps ≤ 1.2% of the
  width across, ≤ 0.6% of the height down: letters into words, lines into paragraphs). Each
  panel's cell is its box grown to the middle of the gap to its nearest neighbour each way (one
  overlapping it across), else to the edge; a block joins the panel whose cell holds its middle,
  unless that adds overlap with another panel. Running heads and page numbers (≤ 3% tall, in
  the top or bottom 5%) are left out;
- `readingOrder`: panels grouped into rows (heights overlapping by half the smaller, the band
  growing as panels join), top to bottom; each row into columns the same way, left to right;
  each column into rows again (6 deep). A tilted row still reads left to right; a tall panel
  beside two stacked ones reads left, then down.

**Panel detection** (part 3, the XY-cut; now the fallback). `comics/PanelDetector.kt`,
plain Kotlin. Since part 6 it runs on the page analysis's leveled gray inside the crop
(above); before, the page was made gray (`grayFromArgb`: 0.299 R + 0.587 G + 0.114 B) and
shrunk by averaging to 800 px on its long side (`shrinkToLongSide`, `PANEL_GRID_LONG_SIDE`).
- **Gutter color** (`gutterLevel`): the outer 2% of the page all round. Pixels ≥ 160 are
  light, ≤ 80 dark; whichever group is bigger, if it fills at least half the border
  (`minBorderShare`), gives the gutter gray (its median). Otherwise (panels running off the
  page) white is tried, then black, and the first reliable split is kept (`searchPanels`).
- **Gutter pixel**: within 64 (`gutterTolerance`) of the gutter gray toward the ink (a light
  gutter takes anything lighter too). 64, not 48, because old scans have white page edges but
  yellowed gutters (~185).
- **XY-cut**: trim gutter rows / columns off the edges, then cut into rows at every run of
  gutter rows (a row is gutter when ≥ 95% of its pixels are, `gutterShare`: skewed scans clip a
  panel corner) at least 2 px thick (0.25% of 800, `minGutterShare`: old scans' gutters are
  that thin); if no rows, into columns; each piece again (8 levels at most). Rows top to
  bottom, left to right inside a row = Western reading order.
- **Slanted gutters** (from PanelsPlus's shear ladder): a piece with no straight gutter either
  way tries lines at 2, 3, … 8° each way, rows then columns at each slope; a line counts when
  ≥ 80% of it lies in the piece and ≥ 95% of that is gutter; a run ≥ 2 px thick, both sides at
  least 6% of the page thick, cuts it in two, each side getting the whole slanted band (a thin
  wedge of its neighbour, never a lost corner).
- **Drawn borders** (`cutPanels(borders = true)`, tried last, light gutters only): a piece with
  no gutter is cut at the thinnest run of lines ≥ 97% dark (≤ 60) that is ≤ 1.2% of the long
  side thick (thicker = a dark panel) and ≥ 6% of the page from the piece's edges.
- **Slivers**: a piece thinner than 6% of the page across the cut (`minPanelShare`) is dropped
  when under 2% of it is ink (`speckInkShare`: page numbers, specks), else joined to the
  neighbour across the narrower gutter (caption strips).
- **No panels** (the viewer will show the page whole) unless: 2–16 pieces (`maxPanels`),
  none under 1% of the page (`minPanelArea`), none over 70% (`maxPanelArea`: a splash with a
  strip), together covering ≥ 60% (`minCoverage`).
- Panels come back in the page's own pixels (`PixelRect`, rounded outward).
- **Cache**: `ComicStore.panels(meta, page)` reads `comic-library/<id>/panels.json`
  (`ComicPanels`: `version` = `PANEL_DETECTOR_VERSION`, now 5 (4: views: ink and doubtful pages;
  5: balloons and sections), `pages` keyed by the page's name
  in the CBZ → `PagePanels(pageWidth, pageHeight, panels, crop, levels, doubtful, sections)`: panels in page pixels,
  an empty list = whole page; `crop` a `PanelBox`, null = nothing cropped; `levels` a
  `LevelsBox(black [r, g, b], white [r, g, b])`), else looks and adds the page (written to a
  temp file, then moved over). A page that can't be read isn't cached. Bump
  `PANEL_DETECTOR_VERSION` when any step of the page analysis changes; the file goes with the
  comic's folder when the comic changes. A bump only makes panels.json stale: meta.json, the row
  cover and the page grid's thumbnails stay.
- **Known misses** (XY-cut): panels whose rows overlap by a few pixels or aren't straight (no
  clean gutter across), slanted panels, and side-by-side panels with no full-height gutter
  (kept as one box). Rarely, caption boxes on a splash or bright art are taken for panels.
  The region detector covers the first and last of these; still missed by both: slanted
  panel borders (boxes overlap), pages where dark art runs into black gutters, and pages whose
  balloons or round insets join every panel. Those show whole. The crop can take off up to
  15% of a flat, nearly white sky running off the top of a borderless page.
- **Report test** `PanelReportTest` (skipped unless `READER_TEST_COMICS` is set;
  `READER_TEST_COMICS_LIMIT` = first N comics; `READER_TEST_PANELS` = other thresholds, e.g.
  `gutterShare=0.97,gutterTolerance=48,minPanelFill=0.75`; `READER_TEST_PAGES_PER_COMIC` = other
  than 10 pages a comic): 10 pages spread through each CBZ /
  CBR under the folder, run through `analysePage` exactly as on the phone, and through the old
  XY-cut alone (no crop or levels) for comparison. Overlays in
  `tool/build/panel-report/<folder>/` (the page drawn with Clean up scans Auto, the crop as a
  dashed yellow line, numbered panel boxes; a fallback page gets red bands, a "0" and the region
  detector's pieces in thin gray; sections as thick green numbered boxes, balloons as thin cyan
  boxes, close-ups as dashed magenta boxes, planned as the phone plans them at margin None; image
  names `<comic>-<page>-<name>.png`) with `index.html` and `summary.txt` (new and old hit rates,
  regions / XY-cut counts, crop, fallbacks and why, sections, balloons and close-ups; per page the
  method and the old count). Run it with `--rerun` (the env vars aren't Gradle inputs, so an
  unchanged test is otherwise skipped as up to date). The
  Android test classpath has no `javax.imageio`, so pages are decoded by the PC helper
  `scripts/panel-report/PagePictures.java` (run with the JDK's `java`; outside `tool/src`,
  where `.java` files are banned), which shrinks each page by a power of 2 as the phone does and
  hands over its colors (at 800 px, then again at 1600 px for the second look); CBRs are
  unpacked with 7-Zip. Run one Gradle command at a time (8 GB laptop). Part 6 run: Earth-One,
  first 15 comics, panels on 114 of 150 pages (76%; 105 by regions, 9 by XY-cut); Rebirth,
  first 10, 44 of 100. Last run (the PanelChecks upgrade, PANEL_DETECTOR_VERSION 3): Earth-One
  114 of 150 (76%; 106 regions, 8 XY-cut) — same pages, but 5 split better (687 panels against
  680: panels a balloon joined are now apart, e.g. 4 → 6, 3 → 5); Rebirth 44 of 100 (32
  regions, 11 XY-cut, 1 drawn borders) — gained a 4-row page split along black lines and a
  partial split of a slanted page, one spread 6 → 8 correct panels, lost a bad split (slivers,
  now whole) and a partial one. No page was doubtful, furniture or a second look in either set:
  the confidence check hasn't fired on real pages yet. The "old" column now includes the
  slanted gutters (Earth-One 99, Rebirth 42). Fallbacks are mostly covers, splashes, slanted
  layouts and (Rebirth) borderless art bleeding into black gutters. The part 6 run's summaries
  and overlays are kept in `tool/build/panel-report-before/` for comparison.
  **Smarter views run** (Marvel phase 6, PANEL_DETECTOR_VERSION 5), before → after, panels
  unchanged on every page: Earth-One 15 × 10: 114 of 150 (687 panels) → 114 of 150 (687); Rebirth
  10 × 10: 44 of 100 (223) → 44 (223); Marvel Armageddon (2025–26, digital) 10 × 10: 48 of 100
  (221) → 48 (221); Marvel Phoenix Rising (1972–81 scans) 8 × 10: 60 of 80 (320) → 60 (320). New:
  balloons found Earth-One 889, Rebirth 156, Armageddon 297, Phoenix Rising 515 (checked by eye on
  about 15 pages of each kind: no white art taken for a balloon; some balloons missed, mostly ones
  joined to others or to a panel's edge); close-ups on Earth-One 10 panels (9 pages), Rebirth 2,
  Armageddon 1, Phoenix Rising 4 (most wide panels are already divided in two, now between their
  balloons); sections on Earth-One 0 pages, Rebirth 1, Armageddon 4 (pages of panel rows on black
  or dark gutters the panel detectors missed; the recap / credits pages have art down their
  height and stay whole), Phoenix Rising 0. All three Armageddon comics page by page (86 pages):
  close-ups on 3 panels, sections on 1 page. The before run's summaries are kept in
  `tool/build/phase6-before/`.

**Comic details** (`comics/ComicDetails.kt`, plain Kotlin). `ComicDetails`: series, issue,
volume, title (the story's), year + month, writer, artists, publisher, summary, page count,
notes, and `source` (a `DetailsSource` per `ComicField`: SIDECAR, COMIC_INFO, FILE_NAME,
PAGES; year and month are one field, DATE, so they always come from the same place). Each
value comes from the first of these that has it (`comicDetails` / `combineDetails`):
1. **The details file** beside the comic (`<comic name>.details.json`, below).
2. **ComicInfo.xml** in the CBZ (at the top, else in any folder; ≤ 1 MB): `Series`, `Number`,
   `Volume`, `Title`, `Year`, `Month`, `Writer`, `Penciller` + `Inker` + `Colorist` (the
   artists, each name once, split at commas), `Publisher`, `Summary`, `PageCount`. -1, a 0
   volume, blanks, a year outside 1800–2099 and a month with no year count as missing.
3. **The file name** (`parseComicFileName`): the reading-order number and extension go
   (`cleanComicTitle`); brackets at the end are peeled off (nested ones kept whole): the first
   date — "(1938)", "(June 1938)", "(1938-06)", "(1940-41)" = 1940, "(Spring 1940)" = year
   only — is the date; "(Vol. 2)" a volume; "(of 12)" the note "Issue 1 of 12"; "(digital)",
   "(c2c)" and the like are dropped; square brackets (scanners' tags) are dropped; every other
   bracket is a note, in order. What's left: "Series #12", "#1.5", "#0", "Series #1 - Story
   title", or "Series 01" (1–3 digits, no #); "Series v2" / "Vol. 2" / "Volume 2" at its end is
   the volume. Issue numbers lose leading zeros ("001" → "1"). "2000 AD" and "Spider-Man 2099"
   keep their numbers.
4. **The pages counted** in the CBZ: the page count only.

Read when Comic Details opens (`ComicStore.details`, off the main thread; not cached, so a
new details file shows at once). **Comic Details** (top bar back, "Details"): the large cover
(gap #20; the comic's first page decoded when the screen opens, `ComicStore.firstPageBytes` →
`CoverImages.decodeLarge`, fitted in 480 × 720, kept in `CoverCache` but never saved; read
before the page shows, so nothing jumps; drawn by `DetailsCover` exactly as Book Details', 14
grid units tall, left out when the page can't be read), then the heading
(Subheading) "Action Comics #1" (series, " Vol. N", " #issue"; the story title if there's no
series; else the cleaned file name), the story title, "June 1938" (lighter), then Writer,
Artist / Artists and Publisher rows, the summary, "Notes" (lighter) with each note, and "From
ComicInfo.xml and the file name." (Detail size, lighter; the page count's source isn't
named). Anything unknown is left out. Then Status, then Pages (counted in the CBZ, so it
matches "Page 12 of 30"), Progress, Folder, File, File size, Added, Last read. Bottom bar:
REMOVE FROM PHONE (→ `RemoveScreen`, §5): deletes the comic, its details file and its cache
folder (and its folder, if that leaves it empty); Comic Details hands back true and the
viewer closes, back to the folder or list it was opened from.

**The details file** (`<comic name>.details.json`, beside the CBZ in `shared/comics/`: for
`00001. Action Comics #1 (1938).cbz`, `00001. Action Comics #1 (1938).details.json`). For a
future PC-side lookup to write and the send script to copy; the app only reads it (and
deletes it with its comic). UTF-8 JSON, one object; every key optional; unknown keys are
ignored (the PC tool may add its own, e.g. where it looked); blank strings count as missing;
a file that isn't valid JSON is ignored as a whole:
```json
{
  "version": 1,
  "series": "Action Comics",
  "issue": "1",
  "volume": "1938",
  "title": "Superman, Champion of the Oppressed",
  "year": 1938,
  "month": 6,
  "writer": "Jerry Siegel",
  "artists": ["Joe Shuster"],
  "publisher": "DC Comics",
  "summary": "The first appearance of Superman.",
  "pageCount": 68,
  "notes": ["First appearance of Superman, Lois Lane"]
}
```
`issue` and `volume` are strings ("1.5", "½" allowed); `year` (1800–2099), `month` (1–12,
kept only with a year) and `pageCount` are numbers; `artists` and `notes` are lists of
strings. `version` is 1 (for later changes; not checked yet). The folder list doesn't show
it (only `.cbz` and `.txt` are shown).

**`comic_position`** (database version 4): `slug` (PK, "comic:<path>"), `page` (1-based),
`panel` (0 = whole page, or the whole page before the views; else the view, 1-based, in Panels
mode; one past the last view = the whole page after them, Show whole page last), `updatedAt`. Reads and writes go
through `DatabaseQueue`.
