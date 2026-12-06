# PROGRESS.md — Watch

## Session 0 — Recon (2026-10-12) ✅

No app code written. Findings:

**Reusable from Listen / Reader (read-only):** Media3 1.10.1 already in
`gradle/libs.versions.toml`; Listen's `scripts\` (.cmd + PowerShell, adb checks, push via
`/data/local/tmp`), MANAGE_EXTERNAL_STORAGE + `java.io.File` storage, media-volume SDK
call + on-screen volume bar, settings/theme screens, Reader's sort screen and list rows.

**(a) Show video — YES with an SDK addition.** `androidx.media3` is allow-listed
(`LightSdkPlugin.kt:38`, covers media3-ui / ui-compose). `AndroidView` and `SurfaceView`
are not blocked. BUT `ExoPlayer.Builder` needs a `Context`, which tools cannot get
(`android.content.Context` import-blocked, `LightSdkPlugin.kt:81`). Listen solves audio
the same way: the player lives in the SDK (`sdk/.../audio/LightAudioPlayer.kt`).
- Way 1 (recommended): commit "SDK: let a tool play video" — a `LightVideoPlayer` in
  `sdk/client` that builds the ExoPlayer and hands back a composable surface.
- Way 2: build ExoPlayer inside `AndroidView(factory = { ctx -> ... })`. Lint likely
  passes, but it sidesteps the Context rule — only if Jordan approves.

**(b) Full screen + screen on — YES.** `LightActivity.kt:99-103` already hides system bars
(swipe shows them briefly) and draws edge to edge. Screen-on: Compose `Modifier.keepScreenOn()`
or `keepScreenOn = true` on the video view; neither is blocked. Cutout area: not set by the
SDK; small SDK tweak if the notch area shows a bar on Phone Day.

**(c) Button-only portrait/landscape — NO from tool code.** `lighttool.toml` allows only
`orientation = "portrait"` (`LightToolMetadata.kt:174`), and switching at runtime needs
`Activity.requestedOrientation`, which tools can't reach (Activity casts are a lint ERROR).
- Way 1 (recommended, no SDK change): keep the app portrait and draw the player rotated
  90° in Compose (TextureView surface + `graphicsLayer` rotation, swapped width/height).
  Playback never restarts because nothing is recreated. Fallback behind
  `FeatureFlags.ROTATED_PLAYER`.
- Way 2: commit "SDK: let a tool set its orientation" — `SealedLightActivity.setOrientation()`
  plus `configChanges="orientation|screenSize|screenLayout"` in `ManifestGenerator.kt`.
  Phone Day must confirm LightOS honours it.

**Repo warnings:** `tool/lighttool.toml` still says `id = "com.thelightphone.bible"` /
`label = "Bible"`, and `tool/` + recent commits are the Bible app. NOTES.md is Prayer List
recon. Session 1 must swap the id/label to `com.jordan.watch` / `Watch` and clear the old
tool code BEFORE any build is installed.

**Decisions (Jordan, 2026-10-12):** (a) Way 1 — SDK video player. (c) Way 1 — rotated player in a portrait app.

## Session 1 — Clean slate and foundations (2026-10-12) ✅

- Bible code removed from `tool/` (still in git history). `tool/lighttool.toml` is now
  `com.jordan.watch` / `Watch`, portrait, permission MANAGE_EXTERNAL_STORAGE only.
  Checked in the built manifest: `package="com.jordan.watch"`, `label="Watch"`.
- SDK commit "SDK: allow MANAGE_EXTERNAL_STORAGE in lighttool.toml" (same as Listen's f91a373).
- `com.jordan.watch`: `HomeScreen` (placeholder + "run Watch-Phone-Sync.cmd" screen when
  there's no file access, re-checked on every return), `FeatureFlags.ROTATED_PLAYER = false`,
  `storage/WatchPaths.kt` + `StorageAccess`.
- `logic/`: `AtomicFile` (tmp + rename), `StateStore` (positions, watched, watchlist,
  settings in `.state/`), `MediaJson` (Movie / Show / Episode + folder-name fallback).
- Tests: 12 passing (StateStoreTest 5, MediaJsonTest 7). Build log: `logs/session1-build.log`.
- **Moved to Session 2:** the "SDK: let a tool play video" player (decision a) wasn't in
  this session's prompt.

## Session 2 — SDK video player + library logic (2026-10-12) ✅

- SDK commit "SDK: let a tool play video": `sdk/client/.../video/LightVideoPlayer.kt`.
  Tools get one with `DefaultLightVideo(sealedActivity).newPlayer()` (same shape as
  `DefaultLightAudio`). It owns the ExoPlayer (audio focus on, pauses on headphone unplug)
  and draws on a **TextureView**: `player.Surface(modifier, quarterTurns = 1)` turns it 90°
  and swaps width/height, so rotating never restarts playback. Play, pause, seekTo,
  positionMs/durationMs, setSpeed (0.25–3.0, pitch kept natural), audioTracks /
  subtitleTracks + select (null = subtitles off), sidecar .srt/.vtt, `subtitleText` (the
  app draws the lines), videoSize/videoFormat (for the Details overlay), keepScreenOn, release.
- Lint: the only thing it flagged was Media3's "unstable API" marker on reading the video
  bitrate; fixed with `@OptIn(UnstableApi::class)` exactly as Listen does. A throwaway tool
  file using `DefaultLightVideo` + `Surface` passed the Light import/code rules (deleted).
- `logic/`: `LibraryItem` (+ `WatchState`), `Sorting` (11 keys, A–Z/Z–A, missing values
  last, ties by title, The/A/An ignored), `Filters` (+ `Quality`, choice lists), `Search`,
  `Resume`, `Speed`, `NextUp`, `StorageMath` (50 GB cap, estimates, "1080p H.264 AAC · 2.1 GB").
- Tests: 49 passing (37 new). Build log: `logs/session2-build.log`.
- Not yet on the phone: the rotated TextureView and subtitle rendering are Phone Day checks.

## Session 3 — App core: scanner, index, posters, repositories (2026-10-12) ✅

- `logic/LibraryScanner`: finds `Movies/<Collection>/<Title (Year)>/` and
  `TV/<Show>/<Season>/S01E01.<ext>` (mp4, mkv, m4v, mov, webm). Skips hidden folders/files
  (`.state`, `.part` sends) and folders with no video. `stamp()` = last-sync.txt + every
  folder's change time; same stamp = no scan. A rescan re-reads only titles whose folder,
  video size/time or json changed; removed titles drop out. Same design as Listen's music.
- `logic/LibraryIndex`: the scan result (saved to the app's own `files/cache/library_index.json`
  so the library shows instantly on launch; always rebuildable) and `Library`: lookups by id,
  collections in story order, seasons, episodes.
- `storage/WatchLibrary`: app-wide `StateFlow<LibraryState>`. `refresh(filesDir)` queues a
  background check (one at a time); shows the saved index first, sets `updating` while
  rescanning. Called from `HomeScreen.willShow()` (launch + every return), which now shows
  "Updating library..." or the movie/show count. No new screens.
- `storage/PosterCache` (+ pure `logic/PosterMath`): posters decoded downscaled (GRID 240 px,
  DETAIL 800 px wide), saved as small JPEGs in `files/cache/posters` keyed by path+size+time,
  16 MB memory LRU, 2 decodes at a time off the main thread, one job per picture. Same as
  Listen's ArtworkCache. Missing poster = `Poster.Missing` (placeholder letter, Session 4).
- `logic/Repositories`: `PlaybackRepository` (positions, watched; reaching the end marks
  watched; Continue Watching ids newest first), `WatchlistRepository`, `SettingsRepository`,
  each a StateFlow over the `.state` files. Re-read on every refresh (PC Restore is noticed).
  A failed write keeps the change in memory.
- Tests: 66 passing (17 new: LibraryScannerTest 8 on a made-up Watch folder,
  RepositoriesTest 6, PosterMathTest 3). Lint clean. Build log: `logs/session3-build.log`.
- Phone Day checks: scan time for 325 titles, poster decode speed.

## Session 4 — Library UI (2026-10-12) ✅

- `HomeScreen` is now the library. Tabs at the bottom: **Home, Movies, TV, Collections**
  (Home added as a 4th tab so Continue Watching has its own place; the chosen tab is
  underlined and brighter, not color only). Home = Continue Watching (progress bar +
  "1h 10m left", episodes as "S1 E3") then Recently Added (newest 20 sends).
- Top bar: left icon switches poster grid / list; right "3 across" / "2 across" switches
  grid columns. Both saved in settings.json (`libraryView` added to `WatchSettings`).
- `ui/`: `WatchTheme` (Dark default, Light; accent color), `PosterImage` (via PosterCache;
  no poster = block in the title's own color + first letter), `LibraryLists` (grid rows of
  2/3 posters at 19 / 13.5 grid units, list rows 5 units, all in `LightLazyScrollView` with
  one fixed row height; watched tick on posters, "· Watched" in lists).
- `logic/Shelves`: turns the library into tiles (continue watching, recently added, movies
  A–Z, shows, collections, grid rows, runtime text, placeholder letter/hue). Tile lists are
  worked out off the main thread.
- **Fake library (debug only):** `tool/src/debug/.../dev/DevLibrary.kt` makes 300 movies +
  25 shows + 7 in-progress titles in memory; `src/release` has an empty twin, so release
  builds contain none of it. Switch: `FeatureFlags.FAKE_LIBRARY` (default OFF). While on,
  positions/watched are never read from or written to `.state`. Nothing fake ever reaches
  the phone's storage or git.
- Taps on a poster do nothing yet (detail / show / collection screens are Session 5).
- Tests: 73 passing (7 new in ShelvesTest, incl. the fake library). Lint: no new warnings.
  Build log: `logs/session4-build.log`.
- Phone Day checks: grid scroll smoothness with 300+ posters, row heights look right.

## Session 5 — Detail, TV, Collections, Watchlist, Sort & Filter, Search, Settings (2026-10-12) ✅

- **Home** top bar: left switches posters/list, right (gear) opens **Settings**. Under it a
  strip: **Watchlist** (Home) or **Sort & Filter** (tabs, shows "(2)" when filters are on),
  **Search**, **Surprise me**. Every poster now opens its screen (`Navigation.openTitle`).
- **DetailScreen** (movies and episodes): poster, title, "2016 · 2h 19m · ★ 8.1 · R",
  genres, quality line, overview, director, cast, progress bar, Mark watched / unwatched,
  Add to / remove from Watchlist, Remove from phone; bottom button PLAY or
  "RESUME FROM 1:10:05". Accent color is taken from the poster (`logic/AccentColor`,
  decoration only: a rule under the header and the progress bar). PLAY shows "Playback
  arrives in the next update" until Session 6.
- **Remove from phone** (`RemoveScreen`, confirmation with size). CLAUDE.md §4 says the app
  never deletes video files, so REMOVE writes the id to **`.state/remove-requests.json`**,
  hides the movie at once, and the detail page offers "Keep" to undo. **Session 8/9: the PC
  script must delete those folders on the next sync and clear the file** (keeping
  positions/watched).
- **TV:** `ShowScreen` (poster, facts, overview, Watchlist, seasons with "10 episodes · 4
  watched" / "All watched") → `SeasonScreen` (episodes in order, runtime, air date,
  "· Watched", progress bar) → episode detail. Specials (season 0) last.
- **CollectionScreen**: story order, numbered "1. …". **WatchlistScreen**: movies + shows in
  the order added.
- **Sort & Filter** (`SortFilterScreen`, Reader style: headings, filled/empty circles,
  hairlines): all 11 sorts, Order with words per sort (A–Z / Z–A, Newest first, Longest
  first…), filters Show (watched state), Genre, Decade, Content rating, Collection (Movies),
  Quality (not TV), "Clear all filters". Each tap is saved at once **per tab** in
  settings.json (`tabViews`); the screen stays open. Logic: `logic/Browse` (`TabView`,
  shows/collections summed into one item each).
- **Search**: title, cast, director across movies and shows (every word, any order, accents
  ignored). Uses the SDK's full-screen `LightTextInputEditor`; SEARCH shows results, tap the
  box to type again. (Listen's live-search keyboard needs an SDK addition that only exists on
  the listen branch; not copied.)
- **Surprise me**: random movie never started, Genre ‹ › and Length ‹ › (any, 1h 30m, 1h 45m,
  2h, 2h 30m); ANOTHER never repeats the last pick. Movies only.
- **Settings**: Theme, Library view, Poster columns 2/3, Skip 10/15/30 s (15 default), Start
  the player in Portrait/Landscape/Last used, Subtitle size S/M/L/XL, and the TMDB line.
- Tests: 83 passing (10 new in BrowseTest). Lint: only the 4 old warnings. Build log:
  `logs/session5-build.log`.
- Phone Day checks: accent colors look good, detail page layout, search keyboard.

## Session 6 — Player core (2026-10-12) ✅

- SDK commit "SDK: let a tool change the media volume" (Listen's `536682a`, cherry-picked
  unchanged): `lightContext.mediaVolume`.
- **Every screen** now extends `ui/VolumeKeyScreen` (Listen's code): volume keys change the
  MEDIA volume and show a "Volume 7 of 15" bar for 2 s; scroll-wheel press (319) and camera
  button (27, 80) do nothing; turning the wheel stays LightOS brightness.
- **`PlayerScreen`** (PLAY / RESUME on the detail page opens it), on the SDK's
  `LightVideoPlayer`. Black, full screen (LightActivity already hides the system bars),
  screen kept on by the video view. Controls (fade after 3 s while playing, tap to show/hide):
  back, title, play/pause (replays at the end), skip back/forward by the setting (15 s
  default, label under the button), hold a skip button to scan (5 s jumps, 15 s after 2 s,
  60 s after 6 s), double-tap left/right half to skip, seek bar with elapsed / remaining and
  a big time label while dragging (seeks when the finger rests 0.3 s), Speed button → panel
  with − / + (0.25 steps, 0.25x–3.0x) and quick 0.5 0.75 1 1.25 1.5 2 (chosen one underlined).
- **Resume:** position + speed saved every 10 s while playing and at once on pause, skip,
  seek, scan, speed change, leaving, app pause. Reopen = 5 s back; a watched title starts at
  0. Speed is remembered per title. Watched at the last 3% / 2 min (`savePosition`) and at
  the end of the file. Can't play / file missing → "Can't play this file." with a back button.
- **Rotate (behind `FeatureFlags.ROTATED_PLAYER`, still OFF):** `ui/quarterTurned` turns the
  whole player box 90° (picture, controls AND touches, width/height swapped). Nothing is
  rebuilt, so playback continues at the same second. Rotate button only shows with the flag
  on; "Start the player in" Portrait / Landscape / Last used is applied then, and every
  rotate saves `lastOrientation`. Flag off = portrait only (the fallback).
- `logic/PlayerMath` (time labels, skip clamping, scan steps, seek fraction, double-tap side,
  start orientation, volume text). Tests: 89 passing (6 new). Lint: only the 4 old warnings.
  Build log: `logs/session6-build.log`.
- **Phone Day checks:** turn ROTATED_PLAYER on and test rotate mid-movie (no restart, no lost
  second, touches match the turned picture); immersive full screen and whether the camera
  cutout shows a bar; skip/scan feel; volume bar (it stays portrait in landscape — fine?);
  wheel press / camera do nothing in the player.
- Session 7 still to do: aspect Fit/Fill/Zoom + pinch, audio/subtitle pickers and drawing
  subtitles, lock button, 90 s skip-ahead, previous/next, sleep timer, next-up countdown,
  Details overlay, sync nudges.

## Session 7 — Player extras (2026-10-12) ✅

- **Layout:** top row back · title · **Details** · rotate; middle play/pause with skip
  buttons, then **‹ Previous · +90s · Next ›** (previous/next film in the collection or
  episode in the show, lighter when there is none); seek bar; **Speed · Audio · Subtitles**;
  **Fit/Fill/Zoom · Sleep · Lock**. A panel opens in the middle area (scrolls if tall);
  its button is underlined. Code: `PlayerScreen.kt` (state + actions) and `PlayerPanels.kt`.
- **Aspect:** button cycles Fit → Fill → Zoom (Zoom = Fill × 1.33); pinch zooms 1–4× on top.
  Both saved per orientation (`aspects`, `pinches` in settings.json). Changing the mode
  resets the pinch. `logic/Aspect`.
- **Subtitles:** Off / tracks inside the file ("(in file)") / `movie*.srt` next to the video
  ("English (.srt)"). The app reads .srt itself (`logic/Subtitles`), so their **sync nudge**
  (100 ms steps, ±10 s) moves lines earlier or later. Tracks inside the file come from
  ExoPlayer as they play, so they can only be held **later** (`DelayedText`); the panel says
  so. Size (S/M/L/XL) and Position (Bottom / Raised / Top) in the panel and in Settings.
  Drawn white on a dark box. Subtitles start Off for every title.
- **Audio track picker** (name or language + codec).
- **Audio/video sync nudge: skipped.** The SDK player has no audio-offset control and
  ExoPlayer has no simple public one; it would need an SDK change. Say if wanted.
- **Lock:** hides the controls; a tap shows "Controls are locked" + Unlock for 3 s. Volume
  keys and headset buttons still work.
- **Sleep timer:** Off / 15 / 30 / 45 / 60 min / End of this one. The button shows "Sleep
  12m". When it runs out: save + pause. "End of this one" also stops next-up.
- **Next up:** at the end of a collection film or episode: "Up next · title · Starts in 10 s"
  with Play now / Cancel. It plays in the same player (no new screen), saving the old one
  first and marking it watched.
- **Details panel:** video codec, picture size (1080p), frame rate, video bitrate when the
  file says, file average bitrate, audio codec, file size. `logic/TechDetails`.
- **Headphones/Bluetooth:** pause on disconnect is the SDK player's
  `setHandleAudioBecomingNoisy(true)` (already on). Headset/Bluetooth buttons: play/pause,
  hook, next/previous (= skip forward/back), fast-forward/rewind handled in
  `PlayerScreen.onKeyDown`. **Phone Day check:** without a MediaSession Android may not
  deliver these keys to the app; if not, propose an SDK change (media session in the SDK player).
- **Can't play:** missing file, player error, or an exception while opening → "Can't play
  this file." with a back button. A broken .srt is skipped.
- **Settings:** new "Subtitle position" and **Storage**: "Watch uses 23.4 GB of its 50.0 GB
  (47%) · 12.1 GB free on the phone" (adds up every file under /sdcard/Watch, off the main
  thread; `storage/StorageUsage`).
- Polish: player text buttons are 48 dp+ tall, panels use the Reader rows, spacing evenned
  out in the player. Library screens were not re-spaced (no phone to judge on).
- Tests: 98 passing (9 new in PlayerExtrasTest). Lint: 0 errors, 5 warnings (4 old +
  `UsableSpace` hint, harmless). Build log: `logs/session7-build.log`.
- **Phone Day checks:** pinch feel; Zoom amount; subtitle sizes readable; headset/BT buttons
  reach the app; pause on unplugging headphones and on Bluetooth off; next-up countdown;
  Details numbers; storage line speed with 50 GB of files.

## Session 8 — PC side part 1: Watch-Phone-Sync.cmd (2026-10-12) ✅

- **Files:** `scripts/Watch-Phone-Sync.cmd` (double-click) runs `scripts/Watch-Phone-Sync.ps1`
  (Windows PowerShell 5.1, ASCII only). Log of every run: `logs/sync-<time>.log`.
- **ffmpeg** was already installed (winget Gyan.FFmpeg, 9.0), so nothing was installed. The
  script finds ffmpeg/ffprobe on PATH or in WinGet\Links; if missing it prints the winget line.
- **D:\TV** did not exist: the script made it with `README.txt` (naming from CLAUDE.md §8).
- **Scan (read only):** every video under D:\Movies. Collection = the folder the file is in
  (top-level files = `_Singles`); `NN - ` prefix = collectionNumber; `Title (Year)` from the
  name; ` - ` in a name becomes `: ` in the title ("2001: A Space Odyssey"). Phone folder keeps
  the file's spelling. **Note:** loose films in a category folder (Christmas/, Family/) get that
  folder as their collection, e.g. Coco -> "Family"; Family/Harry Potter -> "Harry Potter".
  TV: one menu row per season, `SxxEyy` from the file name, episode title after it.
- **Menu:** numbered list with sizes, `[x]` picked, "(on phone)" tag. Numbers/ranges toggle,
  words search (every word, any order, accent/case-insensitive), A/N/S/C/D/Q. Running total =
  already on phone + picked, against the 50 GB cap; a pick that would go over is refused.
  Free space on the phone shown (`df`).
- **Quality:** Original / 1080p (3850k+160k) / 720p (1850k+128k). Shrinks only files taller
  or >20% bigger than the target. Estimate before sending, real size measured after each file
  (warning if >15% over, title skipped if it would break the cap).
- **Library check (ffprobe):** non-MP4/MKV container (AVI), non-H.264/HEVC/VP9 picture
  (Xvid/mpeg4), 10-bit picture, AC3/E-AC3/DTS/TrueHD/PCM sound, cover picture stored as a
  video track, picture subtitles (dropped, noted). **Fixes**, on copies in `%TEMP%\watch-*`:
  `-c copy` remux, sound-only to AAC stereo, x264 re-encode only when the picture needs it or
  when shrinking, cover -> `poster.jpg` and stripped (`-map 0:v:<main> -map 0:a?`). Text
  subtitles kept. Every write goes through `Assert-SafeTarget`, which refuses D:\Movies/D:\TV.
- **Send:** exactly one device required; phone route = `adb push` to `/data/local/tmp/watch-xfer`,
  `cp` to `name.part`, `mv` (poster, video, then json last). Already-there titles are replaced
  only after a yes (positions/watched stay in .state). Writes `.state/last-sync.txt`.
  No phone: explains the 5 steps and stops. `-Check <files...>` = check only, nothing written.
- **Dry run:** `WATCH_DRY_RUN=<folder>` writes `<folder>\Watch\...`. Tested on a small
  synthetic library (AVI+mpeg4+AC3, MP4 with cover+AC3 at 1080p, 10-bit H.264 MKV, good MP4,
  2 TV episodes): layout matches §4, fixed files are H.264 8-bit + AAC with one video track,
  sources byte-identical afterwards, temp folder removed. All 325 real names parse.
- **Check of 10 real files:** 3 AVIs (Pokemon 1, Project X, Beethoven's 2nd) = Xvid picture,
  need a re-encode (Beethoven's 2nd also AC3). A Quiet Place, Hacksaw Ridge, Watchmen,
  Inception = AC3 sound + cover track. Casino, 12 Strong, Harry Potter 1 = cover track only.
  Nearly every MP4/MKV has an embedded cover, so almost all titles get a quick remux.
- Tests: 99 passing (1 new: the app reads the script's PowerShell-style movie.json).
  Build log: `logs/session8-build.log`.
- Session 9: TMDB lookup + cache, Remove menu, Backup/Restore, permission grant.

## Session 9 — PC side part 2: TMDB, Remove, Backup/Restore, grant (2026-10-12) ✅

- **Main menu** in `Watch-Phone-Sync.cmd`: 1 Send, 2 Remove, 3 Backup, 4 Restore, 5 Grant
  file access, Q. No phone = explains all five and stops. ffmpeg is only needed for Send.
- **TMDB** (PC only): key read from `private/tmdb-key.txt`, never printed; error text is
  scrubbed of it (checked: the key appears in no log). v3 key -> `api_key`, long v4 token ->
  Bearer header. Every API answer and picture is cached in `private/tmdb-cache/` (looked up
  online once). Match = search by title + year (then without year), year within 1, exact name
  preferred; a title with no year needs an exact name. No internet / bad key: says so once
  and carries on without TMDB.
- **Saved into movie.json:** overview, genres, runtime (file length wins; TMDB when the file
  can't say), rating (vote average, 1 decimal), US content rating, director(s), top 10 cast,
  collection, poster (w780) + backdrop (w1280). **Collection rule:** a numbered folder
  (`01 - ...`) keeps its folder name (story order); otherwise TMDB's collection beats a
  category folder (Coco -> "Coco Collection"), else the folder stays. Title stays Jordan's
  spelling ("Sorcerer's Stone", not TMDB's "Philosopher's").
- **show.json:** overview, genres, rating, content rating, cast, poster, backdrop.
  **Episode json:** TMDB overview, air date, runtime, still (`S01E02.jpg`, w300); the file's
  episode title wins unless it's just "Episode N".
- **Posters:** TMDB poster when matched; the cover stored in the video only when TMDB has
  no match/no poster (the cover is still stripped from the video either way).
- **adb handoff / last-sync.txt:** already in Session 8 (push to /data/local/tmp, cp as
  `.part`, mv). last-sync.txt is now also written after Remove.
- **Remove:** lists what's on the phone with sizes (one `du` call), pick/search like the send
  menu, confirm, `rm -rf` the title/season; empty collection folders and shows with no seasons
  left go too. `.state` is never touched, so a title sent again resumes.
- **Backup:** pulls `.state` (not .tmp/.part) to `Documents\Watch-Backups\state-<time>`.
  **Restore:** pick a backup, it backs up the current state first (`-before-restore`), stops
  Watch (`am force-stop`), then sends each file with the `.part` -> rename route.
- **Grant:** checks Watch is installed (`pm path`), runs `appops set com.jordan.watch
  MANAGE_EXTERNAL_STORAGE allow`, reads it back to confirm.
- **Dry run** (5 synthetic 4-second movies named after real films + made-up show "The Gravel
  Pit Gang"): Coco, Hacksaw Ridge, Harry Potter 1, Inception matched with poster, backdrop and
  details; "Zzyzx Moonbeam (2031)" no match -> embedded cover as poster; the show had no match
  -> plain show.json, episode titles from file names. Remove/Backup/Restore tested on a copy
  (positions.json kept after removing a title; restore brought the old file back). Extra check:
  "The Office (2005)" S01E02 matched with title, overview, air date and still.
- Tests: 99 passing (no app code changed; Settings already shows the TMDB line).
  Build log: `logs/session9-build.log`.
- **Phone Day checks:** run the real send of a few titles over adb; Remove/Backup/Restore/Grant
  against the real phone; `du`/`find` output format on LightOS.

## Session plan

| # | Session | Done when |
|---|---|---|
| 0 | Recon, PROGRESS.md, .gitignore | ✅ this file committed |
| 1 | Clean slate: id/label, empty Watch tool, FeatureFlags, SDK video player (decision a) | builds; tool id is com.jordan.watch |
| 2 | Logic: json models, folder-name parsing, sort/filter/search, resume + watched math (tests) | unit tests pass |
| 3 | Storage: file access screen, scanner, rescan cache, atomic `.state` files | scanner tests pass |
| 4 | Library UI: tabs, poster grid/list, poster cache, Continue Watching | builds |
| 5 | Detail, TV show/season/episode, Collections, Remove confirm, sort/filter/search screens | builds |
| 6 | Player core: ExoPlayer, full screen, controls, seek, speed, resume, rotate (decision c) | builds |
| 7 | Player extras: tracks, subtitles + nudges, aspect/zoom, sleep timer, next up, volume keys, details overlay | builds |
| 8 | PC script: Watch-Phone-Sync.cmd, menus, 50 GB cap, ffmpeg checks/fixes, dry run | dry run writes correct layout |
| 9 | PC script: TMDB lookup + cache, Remove menu, Backup/Restore, permission grant; Settings + TMDB line | dry run with TMDB data |
| 10 | Phone Day: install, reboot, test everything, flip confirmed FeatureFlags | ✅ checklist passed on phone |

## Session 10 — Phone Day (2026-10-12) ✅

- Built (99 tests passing), `adb install -r` as `com.jordan.watch` (Jordan's other apps all
  still installed), rebooted. Watch appeared in the menu; no-access screen shown first.
- `Watch-Phone-Sync.cmd` on the real phone: Grant (appops reads back `allow`), Send of Ted
  (2012, 702 MB) and Harry Potter 1 (2.3 GB), both with library-check remux, posters,
  backdrops, json. `.state` files written atomically (no `.tmp` left behind).
- **Passed on phone:** library + posters, Collections tab, detail page + quality line, sort
  A–Z/Z–A/Year, smooth scroll, dark theme; full screen; rotate button both ways without
  restart; no auto-rotate when tilting; "Start in: Landscape"; seek + time label; 15 s skip;
  double-tap skip; hold-to-scan; +90 s; speed 0.25x–3.0x pitch-corrected; resume (back and
  Home) with 5 s rewind and per-title speed; Continue Watching bar; volume keys + bar in
  player and library; both files play.
- **FeatureFlags:** `ROTATED_PLAYER` -> **ON** (proved on phone). Before it was on, the "Start
  in: Landscape" setting did nothing; that was the flag, not a bug. `FAKE_LIBRARY` stays off
  (debug-only test data, not a phone ability).
- **Still broken:** nothing found.
- **Not yet tested on the phone** (worked in builds/dry runs; check when convenient):
  TV show/season/episode (no episode sent yet); next-up countdown (needs a second film in a
  collection); subtitles + sync nudge; audio track picker; aspect Fit/Fill/Zoom + pinch;
  lock controls; sleep timer; Details overlay; pause on headphone/Bluetooth disconnect and
  headset buttons; watchlist / mark watched / Remove-from-phone screen; filters + search;
  PC Remove, Backup and Restore against the real phone.
- Build log: `logs/session10-build.log`. Tagged **v1.0**.

## Session 11 part A — Every video Watch-safe (2026-10-12) ✅

- **Decoders:** `adb shell dumpsys media.codec` doesn't exist on LightOS ("Can't find service");
  the same list comes from `dumpsys media.player`, saved to `phone_day/decoders.txt`.
  Hardware: H.264 Baseline/Main/High up to level 5, 1920x1088 max; HEVC **Main only (8-bit)**
  up to 1080p; VP9 1080p. Software only: AV1, VP8, MPEG-4, H.263. Sound: AAC (hardware, up
  to 6 channels = 5.1), MP3, Opus, Vorbis, FLAC, ALAC, APE, WMA, AMR. **No AC3/E-AC3/DTS/TrueHD.**
  Nothing above 1080p, no 10-bit.
- **Phone Day failures:** none (Ted and HP1 played after the old library check). The
  Watch-safe rule is preventive, built from the decoder list.
- **Watch-safe** (CLAUDE.md §8): faststart MP4, one H.264 8-bit 4:2:0 track ≤1920x1080 (level
  ≤5.1), AAC LC/HE stereo or 5.1 (7.1 → stereo), no cover/subtitle/data tracks, text subs as
  sidecar `.srt`. Rules live in `scripts/WatchSafe.ps1` (dot-sourced; pure, no ffmpeg calls).
- **Watch-Phone-Sync:** every file goes through the rules. Already safe → sent untouched
  (checked: same MD5). Otherwise converted in `%TEMP%`: remux only / sound only / picture
  re-encode, all with `-movflags +faststart -sn -dn -map_chapters -1`. Output is always
  `movie.mp4` / `SxxEyy.mp4` (no more MKV on the phone). Original / 1080p / 720p and the 50 GB
  cap unchanged; Original now also caps the picture at 1080p.
- **ffprobe gate before sending:** Watch-safe, exactly one picture track, length within 1 s of
  the original; otherwise "NOT SENT - <reason>." and the title is skipped. movie.json codec /
  width / height now come from the probed file.
- **Tests:** `scripts/tests/Test-WatchSafe.ps1` — 53 rule tests (safe files, every conversion
  reason, channels, the send gate incl. the 1 s limit, .srt names, real MP4 box order).
  Kotlin: unchanged, all passing. Dry run on synthetic files (faststart H.264 = untouched;
  1440p 10-bit HEVC MKV + AC3 5.1 + srt + cover; AVI MPEG-4 + MP3; 7.1 AAC with index at end;
  E-AC3 episode) → all five Watch-safe, srt sidecar made. Build log `logs/session11-build.log`.
- **Not done here:** the new source folders (`D:\Marvel Entertainment`, duplicates) Jordan
  added to CLAUDE.md §8 — that's part B. Real send of a converted title to the phone.

## Session 10b — More source folders (2026-10-12) ✅

- **Sources:** `Watch-Phone-Sync.ps1` scans `$SourceRoots` (top of the script):
  `D:\Movies`, `D:\Marvel Entertainment`, `D:\TV`; missing ones are skipped.
  `WATCH_SOURCES=a;b` replaces the list for tests (old `WATCH_MOVIES_ROOT` / `WATCH_TV_ROOT` removed).
- **Rules:** `SxxExx` in the name = TV episode, grouped by show + season. Show = the
  `Show (Year) - Season N` folder, else the folder above `Season N`, else the show folder
  (Agents of S.H.I.E.L.D. Slingshot has no season folder), else the file name. The year keeps
  Fantastic Four (1978) and (1994) apart; Loki S1 (Phase Four) and S2 (Phase Five) join one show.
  Everything else = movie. A per-title folder (`01 - Iron Man (2008)\Iron Man (2008).mp4`)
  gives the story number. Collection = nearest folder that isn't a plain sorter (Films,
  Series & Specials, Duology...), with its parent added below the top level
  ("Spider-Man (Sony) - Tobey").
- **Looked inside first:** Marvel Studios Assembled = `NN - Assembled - The Making of X.mp4`
  (numbered, no year); Marvel Studios Legends = `Thor.mp4` etc. (no number, no year). Both
  become movies in their own collection. Titles with no year skip TMDB (a test matched
  Legends "Apocalypse" to an unrelated 2026 film).
- **Duplicates:** same title + year (or show + season) in two places is listed at start
  ("also elsewhere" in the menu); the menu refuses to pick the second copy. 7 found today
  (6 Spider-Man films, The Incredible Hulk).
- **Speed:** 478 movies + 109 seasons from ~1,880 files. First scan 7 s; after that the
  saved scan (`private\scan-cache`, reused until any folder's time changes) loads in 2 s;
  menu draw 1.5 s.
- **Fix found in the dry run:** an MKV with picture subtitles was refused ("1,314.8 s vs
  1,319.4 s") because its subtitle tracks run past the picture. The length check now falls
  back to the original's picture/sound end (last packets, read with ffprobe).
- **Dry run** (copies of Marvel Studios Legends\Apocalypse.mp4 and Iron Man (1994) S01E01.mkv
  in their Marvel folder layout): both sent, Watch-safe, json + TMDB show/still. Source files
  checked unchanged (MD5 and size/time of all 1,555 Marvel files).
- Tests: Test-WatchSafe 53/53; Gradle build + unit tests pass (`logs/session10b-build.log`).

## Session 11 part B — Library report, pre-convert, smoke test, why-won't-it-play (2026-10-12) ✅

- **Shared code:** everything the PC scripts share (sources, scan, check, fix, TMDB, json,
  send, menus) moved from `Watch-Phone-Sync.ps1` into `scripts/WatchCommon.ps1`; all four
  scripts dot-source it, so `$SourceRoots` / `WATCH_SOURCES` is in one place. New pure rules
  in `scripts/LibraryRules.ps1` (report verdicts, size/time estimates, staging match, smoke
  picks, plain-word reasons).
- **Probe cache:** `private/probe-cache.tsv`, one line per file (key = path|size|time), written
  as each file is read, so Ctrl+C loses nothing; 4 ffprobes at once. Sync, staging, smoke and
  why all use it. Encode speed measured once (20 s of a real 1080p file) in
  `private/encode-speed.json` and refined by real conversions: this PC (Ryzen 3 2200U) takes
  about 3 h per hour of 1080p.
- **Watch-Library-Report.cmd:** OK / Needs a quick fix / Needs a full convert / Can't play,
  with reason, fix, size after (Original and 720p), convert time, totals per folder and in
  all; `phone_day/library-report.csv` + `.html` (filter box, status chips, sortable columns,
  dark mode). Real run: 1,880 files, 2,130.6 GB, first run 4.5 min, second run 1 min.
  Result: 319 OK, 1,200 quick fix, 361 full convert, 0 can't play; about 373 h of converting
  in all (Marvel 356 h, Movies 17 h). Most common: MKV (742), subtitles inside (579), AC3 (476),
  cover track (316), index at end (293), HEVC (149), AVI (112).
- **Pre-convert (Sync option 6, also offered with no phone):** picks + quality → checks free
  space (needs estimate +10% + 5 GB), asks before creating `D:\Watch-Staging`
  (`WATCH_STAGING` overrides), one file at a time in `<name>.part\`, moved in and
  `<name>.stage.json` written last; unchanged staged files are skipped; already-safe files are
  not copied. Keeps Windows awake with `SetThreadExecutionState` (no power setting changed;
  released at the end, on Ctrl+C, or when the window closes). Send uses a staged copy when the
  source size/time and quality match; the 50 GB cap applies at send only.
- **Watch-Smoke-Test.cmd:** picks real examples (rarest kind first): MP4+AAC, MKV, AVI, AC3,
  720p, 1080p, Marvel TV episode; cuts 20 s (`-c copy`, 5 min in), sends it through the normal
  Watch-safe path as collection "Smoke Test" (numbered, so next-up is testable) and show
  "Smoke Test TV"; asks before replacing an earlier run; checklist printed and saved to
  `phone_day/smoke-test.txt`.
- **Watch-Why-Wont-It-Play.cmd:** search + pick; checks the original (readable, Watch-safe,
  length by picture and sound only — the 10b fix, first/last 30 s decode errors) and the phone
  copy (installed, file access, video + json there, size matches json `bytes`, no `.part`,
  old non-H.264 copy); plain words for every reason; with a yes fixes and re-sends (old copy
  doesn't count against the cap). Damaged originals are explained, not sent.
- **Tests:** `scripts/tests/Test-LibraryTools.ps1` — 67 rule tests + 51 end-to-end on synthetic
  files with WATCH_DRY_RUN (report, Ctrl+C resume, staging + restart after a stop, send from
  staging, smoke, why incl. a cut-off phone copy, source folders unchanged by MD5): 118/118.
  Test-WatchSafe 53/53. Gradle build + unit tests pass (`logs/session11b-build.log`).
- **Not done here (needs the phone):** real smoke test send and the on-phone checklist; Why
  against the real phone (`ls -l` format on LightOS); an overnight staging run on real titles.

## Session 11c — Fix: Remove from phone stopped on "DupKey" (2026-10-12) ✅

- Bug: in Watch-Phone-Sync option 2 (Remove), picking a second title stopped the script with
  "The property 'DupKey' cannot be found on this object" (Select-Titles in WatchCommon.ps1).
  Phone-list items have no DupKey, and strict mode refuses a missing property.
- Fix: the duplicate check now runs only when sending (`$useCap`), and reads DupKey with
  `Get-Prop`, so a missing property can never stop the script.
- Checked every caller of Select-Titles: Send, Pre-convert, Remove, Why-Wont-It-Play. Only Remove
  lacked DupKey. Backup, Restore and the Smoke Test don't use Select-Titles.
- Tests (Test-LibraryTools.ps1, WATCH_DRY_RUN): a one-title pick in Send, Pre-convert, Remove
  (picking 2 titles, then un-picking all, then removing one), Remove then No, Backup, Restore (cancel)
  and Why-Wont-It-Play. Backups in the tests now go to a temp folder (WATCH_BACKUP_DIR).
  Without the fix the Remove test fails. Results: 129 + 53 passed; the build passed.

## Session 12 — Faster conversions: libx264 veryfast by default (2026-10-13) ✅

- **This PC:** Ryzen 3 2200U (2 cores / 4 threads, 2.5 GHz), 7.6 GB, plugged in, Balanced plan.
  Radeon Vega 3, driver 31.0.21925.1001 — **switched off by Windows (Device Manager error 43)**,
  so every hardware path failed (h264_amf, d3d11va, dxva2, d3d12va, vulkan). ffmpeg 9.0
  (gyan.dev) lists h264_amf / h264_mf / h264_qsv / h264_nvenc; qsv and nvenc are Intel/NVIDIA only.
- **Benchmark:** 60 s of Doctor Strange (1080p HEVC Main 10), temp copy only. Speed = x real
  time; hours = the report's 373 h total scaled by speed; SSIM/PSNR vs the source at 1080p.

  | Option | Speed | Est. hours | Size (60 s) | SSIM / PSNR | Watch-safe |
  |---|---|---|---|---|---|
  | x264 medium CRF 20 (old default) | 0.51x | ~373 h | 15.7 MB | 0.9893 / 36.70 | pass |
  | x264 fast | 0.66x | ~288 h | 16.6 MB | 0.9894 / 36.70 | pass |
  | x264 faster | 0.82x | ~232 h | 16.3 MB | 0.9894 / 36.69 | pass |
  | **x264 veryfast CRF 20 (new default)** | **1.42x** | **~134 h** | **13.0 MB** | **0.9889 / 36.65** | **pass** |
  | x264 veryfast CRF 21 | 1.44x | ~132 h | 11.2 MB | 0.9885 / 36.62 | pass |
  | x264 superfast | 1.67x | ~114 h | 29.1 MB | 0.9898 / 36.73 | pass |
  | h264_mf (Windows, processor) | 1.59x | ~120 h | 22.3 MB | 0.9874 / 36.63 | pass |
  | veryfast 720p | 1.70x | ~112 h | 14.8 MB | 0.9872 / 36.30 | pass |
  | veryfast -threads 4 | 1.26x | — | same | same | pass |
  | veryfast, 2 jobs at once | 1.36x overall (1 job 1.27x) | ~7% better | — | — | pass |
  | AMF / hardware decode | — | — | — | — | failed: GPU off |

  AVI (DivX 656x352): medium 2.25x, veryfast 5.49x. 60 fps clip: 5.55x; capping at 30 fps
  5.65x (only 14 small H.264 files are above 30 fps — no cap added). Sound-only fixes already
  copy the picture (`-c:v copy`). HEVC 10-bit decoding costs ~12.6 s per 60 s regardless.
  Medium vs veryfast: 0.0004 SSIM, 0.05 dB — not visible on a 3.9" screen (numbers only, no
  still-frame comparison).
- **Changes:** `WatchCommon.ps1` — `$Encoder` (`WATCH_ENCODER=fast|medium`, default fast);
  `Invoke-Fix` takes the preset; new `Invoke-FixWithFallback` tries veryfast, and if ffmpeg fails
  or the result fails the send gate (`Get-WatchSafeRefusal`, split out of `Confirm-WatchSafe`)
  it tries medium. Send and pre-convert both use it. `Save-Subtitles` saves all text tracks in
  one ffmpeg pass (30 tracks: 35.7 s → 1.7 s), retrying any missed track on its own.
  `encode-speed.json` records the preset; a speed measured with another preset is measured
  again, and a fallback to medium is not mixed into the fast speed. Rules in `LibraryRules.ps1`
  (`Get-EncoderChoice`, `Get-EncoderPlan`, `Get-FallbackStep`, `Get-SpeedPreset`).
- **Re-measured:** 1 h of 1080p now ~1 h 19 min (was ~3 h). Library Report: 373 h → **172 h**
  (Marvel 161 h, Movies 12 h).
- **Tests:** Test-LibraryTools 149/149 (+12 rule tests; end to end with WATCH_DRY_RUN: default
  sends with veryfast, WATCH_ENCODER=medium forces medium, a broken fast encoder falls back to
  medium and still sends Watch-safe, one-pass subtitles for 3 tracks). Test-WatchSafe 53/53.
  Gradle build + unit tests pass (`logs/session12-build.log`).
- **Open:** fix the AMD driver (error 43) and then benchmark h264_amf.

## Session 13 part A — YouTube metadata step, PC side (2026-11-30)

- **Why:** Jordan removed Watch from the phone on Oct 26 and wants a YouTube tab. Plan: (1) YouTube
  section, (2) improvements, (3) Phone Day last. JDownloader is set up and tested with one real
  download (`D:\Youtube\Ordinary Sausage\...`: mp4, `.txt` description, `.jpg`, `.English.srt` and
  `.en_ASR.srt`, which are identical). Findings: the mp4's index is at the end (needs the faststart
  copy the Watch-safe step already does), captions are auto-made with overlapping times,
  descriptions may have no timestamps.
- **New:** `scripts\WatchYouTube.ps1` (dot-sourced by `WatchCommon.ps1`): file-name parser (video ID,
  channel, date, title, subtitle suffix), sidecar finder, description chapters, SRT/VTT reader and
  tidier (overlaps cut, rolling repeats and same-words duplicates removed, hand-made beats auto),
  yt-dlp lookup by video ID with cache in `private\youtube-cache\` (asks before `winget install
  yt-dlp.yt-dlp`; `WATCH_YT_FAKE`, `WATCH_YT_LOOKUP=off`, `WATCH_YTDLP`, `WATCH_YT_CACHE`,
  `WATCH_YOUTUBE` for testing), `Get-YouTubeInfo` (everything about one video + what is missing),
  `New-YouTubeVideoJson` / `New-YouTubeChannelJson`, `Get-YouTubePhoneDir`.
  `Assert-SafeTarget` now also protects `D:\Youtube`.
- **New double-click files:** `scripts\Watch-YouTube-Check.cmd` (read-only report by channel; offers the
  lookup) and `scripts\Watch-Run-Tests.cmd` (runs Test-YouTube, Test-WatchSafe, Test-LibraryTools -RulesOnly).
- **Tests:** `scripts\tests\Test-YouTube.ps1` (81 checks: names, chapters, captions, lookup, cache,
  json). The workspace could not run PowerShell, so Jordan ran `Watch-Run-Tests.cmd` on his PC:
  first run found one bug (`Get-YtProp` used `.Contains` on a .NET dictionary), fixed; second run
  **all passed** (YouTube + Watch-safe 53 + Library tools 79). Gradle build not run (no Kotlin changed).
- **Step 1c (same session): Watch-Phone-Sync option 7, "Send YouTube videos".** Reads `D:\Youtube`
  (`Get-YouTubeItems` in `WatchYouTube.ps1`), offers the yt-dlp lookup for missing details, lists every
  video still missing a title, channel, upload date or picture and leaves it out of the menu, then
  shows the rest grouped under channel headings (`Select-Titles` prints a heading when an item has a
  `Group`; search, A, numbers work as before). Sending (`Send-YouTubeVideo` in `WatchCommon.ps1`):
  Watch-safe check and fix through the same `Prepare-File` (JDownloader's mp4 only needs its index
  moved to the front), then `thumb.jpg`, cleaned `video.en.srt`, `video.mp4`, and `video.json` last;
  `channel.json` once per channel. Chapters are re-checked against the real length. Same 50 GB cap,
  duplicate warning, and Remove list (`YouTube/...` folders; an empty channel folder is removed).
  Tests: `Test-YouTube.ps1` (+5 chapter-length checks) and new `Test-YouTubeSync.ps1` (fake channels,
  dry run: menu, send, resend, remove, source unchanged); both are in `Watch-Run-Tests.cmd`.
  **Not run yet** (no PowerShell in the workspace): Jordan runs `Watch-Run-Tests.cmd`.
- **Step 1d: phone side (code written, build + tests NOT yet run).**
  - Model: `logic/YouTubeJson.kt` (`YouTubeVideo`, `YouTubeChannel`, `Chapter`, `YouTubeJson` reader with
    folder-name fallback, `Chapters` sums, `ChannelSpeed`). `LibraryIndex` has `channels`
    (`ChannelEntry` / `VideoEntry`) and **VERSION 2** (old saved indexes are thrown away and rebuilt).
    `LibraryScanner` scans `YouTube/<Channel>/<day - Title (ID)>/` with the same fingerprint reuse;
    the stamp covers `YouTube/`. `Library.channel(id)` / `Library.video(id)`.
  - Browse: `BrowseTab.YOUTUBE` (channel list) and `BrowseTab.YT_VIDEOS` (all videos, or one channel's).
    Videos use the same `LibraryItem`, `Filters`, `Sorting`, `Search` as movies: the channel is the
    "collection" (Channel filter) and is searchable; new sort **Upload date** (`SortKey.forTab`);
    videos start newest upload first. Tiles are `wide` (16:9 thumbnails, list rows only).
  - Screens: YouTube tab (appears once a channel is on the phone; Sort & Filter, Search, All videos),
    `ChannelScreen` (a channel's videos, Sort & Filter, **Speed** button = default speed for that
    channel's unplayed videos, saved in `.state/settings.json` as `channelSpeeds`), video detail page
    (`DetailScreen`: wide thumbnail, channel, date, length, description, quality, chapter list, Mark
    watched, Watchlist, Remove from phone), search includes a YouTube group, Continue Watching and the
    Watchlist include videos, removal hides videos.
  - Player: videos open like movies (resume, speed, watched at the end, sidecar `video.en.srt`),
    **chapter tick marks under the seek bar**, the chapter name under it, and ‹ Chapter / Chapter ›
    buttons. No Next up for videos (that is Step 2: up-next queue).
  - Tests: `YouTubeTest.kt` (json, scan, rescan, index version, browse, sort, filter, search, watched,
    removals, details, chapters, channel speed). Run with `scripts\Watch-Build-And-Test.cmd`
    (writes `logs\session13-build.log`).
  - Things only Phone Day can check: the "YouTube" label fits the tab bar next to "Collections";
    chapter ticks line up with the seek bar; wide thumbnails look right in list rows.
    → Results: see "Session 21 - Phone Day (2026-11-30)".
- **Build and tests for 1d: PASSED** (BUILD SUCCESSFUL, 20 YouTube tests, 0 failures; log in logs\session13-build.log).
- **Still to do:** Step 2 improvements, then Phone Day.

## Session 14, Step 2, improvement 1 — "Remove what I've watched" (2026-11-30)

- **New: Watch-Phone-Sync option 8.** Reads `.state/watched.json` from the phone (`Read-StateText`,
  `Get-WatchedIds`), lists the episode files in every phone season (`Get-PhoneEpisodes`), and picks
  what is completely watched (`Find-WatchedItems`, all in `WatchCommon.ps1`): a movie when its id
  (`Collection/Title (Year)`) is watched, a YouTube video when `yt/<videoId>` is watched, a TV season
  only when EVERY episode in it (`Show/S01E01`) is watched. A season holding a video not named
  `SxxExx` counts as unclear and is never offered. The list opens with everything ticked; un-tick
  what to keep, D, then the same confirmation screen as option 2 (`Remove-Picked`, shared with
  `Invoke-Remove`): nothing is deleted without a Y. Only `Movies/`, `TV/`, `YouTube/` folders are
  removed (plus an empty collection/show/channel folder); `.state` (watched marks, positions,
  watchlist, settings) is never touched, so a title sent again still shows watched.
- **Safety:** the dry-run delete (`Remove-Target`, `Remove-EmptyParent`) now also goes through
  `Assert-SafeTarget`, so it can never delete inside `D:\Movies`, `D:\Marvel Entertainment`, `D:\TV`
  or `D:\Youtube`.
- **Docs:** `HOW TO USE.txt` lists options 7 and 8, with plain steps for 8. `Show-WhatItDoes` and the
  main menu list option 8.
- **Tests:** new `scripts\tests\Test-RemoveWatched.ps1` (23 checks, dry run: no watched marks; films,
  saga film, full season, YouTube video removed; half-watched season, season with an unclear video,
  unwatched film and video kept; empty saga folder removed; watched.json and positions.json unchanged;
  second run finds nothing; answering N keeps everything). Added to `Watch-Run-Tests.cmd`.
  The code had never been run: first run passed 21/21; then the unclear-video rule and 2 checks were added.
  All five PC test scripts pass: Remove-watched 23, YouTube 92, YouTube send 25, Watch-safe 53,
  Library tools (rules) 79.
- Phone not touched this session. Option 8 against the real phone is checked on Phone Day.
  → Results: see "Session 21 - Phone Day (2026-11-30)".
- **Gradle build + unit tests: PASSED** (BUILD SUCCESSFUL; no Kotlin changed; `logs\session14-build.log`).

## Session 15, Step 2, improvement 8 — Marvel in release and story order (2026-11-30)

- **What:** the MCU films, One-Shots, specials and series seasons (the `Phase *` folders) plus the
  Netflix Defenders shows are now ONE collection, "Marvel Cinematic Universe", shown and played in
  **Release** or **Story** (chronological) order. Every other collection is unchanged.
- **Data file:** `scripts\marvel-orders.txt` (plain text: `[Collection]`, `folders:`, `release:`,
  `story:`, one `Title (Year)` or `Show (Year) - Season N` per line; matching ignores case, accents,
  punctuation, `&`/`and`, a leading "The"). Sources, checked 2026-11-30: release = Disney+ release-order
  article (revised 2026-11-25) + the numbered Phase folders + Netflix premiere dates; story = the Disney+
  "MCU Complete Timeline" as listed by whatsondisneyplus.com (2026-10-24; marvel.com's own page refused
  automated reads), plus Iron Fist, The Defenders and Spider-Man: No Way Home placed from ComicBook.com's
  copy of the same timeline (2024-11-18). The timeline names each series once, so all its seasons sit
  together at that place.
- **PC side:** new `scripts\CollectionOrder.ps1` (dot-sourced by `WatchCommon.ps1`): `Read-OrderFile`,
  `Set-CollectionOrders` (run at the end of `Get-Library`), `Format-OrderReport`. A title joins the
  collection when it is in its folders, or is on a list and not already numbered in another folder
  collection (so `D:\Movies\Spider-Man\04 - Homecoming` stays in "Spider-Man"). Json: `collection` =
  "Marvel Cinematic Universe", `collectionNumber` = release place, new `collectionNumberChrono` = story
  place (null when not on the story list); episode json of those seasons gets the same three fields.
  Phone folders and ids are unchanged (watched marks and positions stay valid). Titles in the folders but
  on no list are numbered after the release list and reported. The send menu shows
  `[Marvel Cinematic Universe #1, story #5]`. `WATCH_ORDERS` (another order file) and `WATCH_TMDB=off`
  are for tests.
- **New double-click file:** `scripts\Watch-Collection-Order-Check.cmd` (read only; saves
  `logs\collection-order-report.txt`). Real run on D:\: **80 placed in both orders, 4 not placed** — on
  no timeline list: X-Men '97 S1 and S2, Marvel Zombies S1, Your Friendly Neighborhood Spider-Man S1
  (release order kept, last in story order). Every title in the file was found on D:\.
- **Phone side:** `logic/CollectionOrder.kt` (`CollectionOrder` RELEASE/STORY, `CollectionOrders`:
  seasons in collections from episode json, release/story sort with missing story numbers last in release
  order, displayed numbers, `step` = next/previous across films and seasons). `Movie` +
  `collectionNumberChrono`; `Episode` + `collection`, `collectionNumber`, `collectionNumberChrono` (old
  json loads with nulls). `WatchSettings.collectionOrder` ("RELEASE" default; old settings.json reads as
  release). `MovieCollection` gains `seasons`; collection tiles say "N films · N seasons". Collection
  screen: "Order: Release / Story" button (only when the collection has story numbers); season rows
  ("Loki · Season 1", id `season:1:Loki (2021)`) open the season. Settings: "Collection order". Player:
  Previous/Next and Up next follow the chosen order inside a collection (a film can lead to a season's
  first episode; a season's last episode leads to the next part); titles outside collections as before.
  `LibraryIndex.VERSION` 3 (one full rescan after the update).
- **Tests:** new `scripts\tests\Test-CollectionOrder.ps1` (53: line keys, order file, numbering,
  json, the real marvel-orders.txt, dry-run send of a fake Marvel folder with no TMDB, the check script,
  source unchanged), added to `Watch-Run-Tests.cmd`. All PC tests pass: Collection order 53, YouTube 92,
  YouTube send 25, Remove-watched 23, Watch-safe 53, Library tools 79 (rules) and 149 (full end to end).
  New `CollectionOrderTest.kt` (10). **Gradle build + unit tests: PASSED** (129 tests, 0 failures;
  `logs\session15-build.log`).
- **Phone Day checks:** the Order button and season rows on the Collections page; Up next from a film into
  a season; a Marvel title sent before this session needs re-sending to get its story number.
  → Results: see "Session 21 - Phone Day (2026-11-30)".

## Session 16, Step 2, improvement 10 — Faster conversions: hardware encoder with safe fallback (2026-11-30)

- **This PC (read-only checks):** Dell Inspiron 5575, BIOS 1.6.0, Ryzen 3 2200U (2 cores / 4 threads).
  Graphics: AMD Radeon Vega 3, driver **31.0.21924.61** (oem0.inf, dated 2025-12-11; installed 2026-10-22,
  so not the 31.0.21925.1001 Session 12 saw). Device Manager: **error 43, CM_PROB_FAILED_POST_START —
  "Windows has stopped this device because it has reported problems."** It means the driver loaded but the
  chip failed its start-up check, so Windows switched it off; nothing on the PC can use it (no video
  encoding, decoding, Vulkan or Direct3D on it). ffmpeg 9.0 (gyan.dev).
- **Hardware encoders tried** (5 s 1080p clip made by ffmpeg in %TEMP%\watch-hwtest), all failed:
  | Encoder | Error | Meaning |
  |---|---|---|
  | h264_amf (AMD) | `AMFQueryVersion failed with error 1` / `Failed to create hardware device context (AMF)` | AMD runtime can't reach the chip (error 43) |
  | h264_mf (Windows, hardware) | picks `AMDh264Encoder`, then `Function not implemented` | the same AMD chip, switched off |
  | h264_d3d12va | `Device creation failed: -22` | no working Direct3D 12 GPU |
  | h264_vulkan | `VK_ERROR_INCOMPATIBLE_DRIVER` | no working Vulkan GPU |
  | h264_nvenc | `Cannot load nvcuda.dll` | no NVIDIA card |
  | h264_qsv | `Error creating a MFX session: -9` | no Intel graphics |
  | h264_vaapi | `Failed to initialise VAAPI connection` | Linux only |
- **Software speed (re-measured, 60 s clips in %TEMP%):** the software path is already as fast as it safely
  gets: libx264 veryfast CRF 20 (Session 12), all threads (x264's own choice; `-threads 4` was slower in
  Session 12), sound and picture in one ffmpeg pass, sound-only fixes copy the picture.
  | Clip | veryfast CRF 20 (today) | medium CRF 20 (old) |
  |---|---|---|
  | Doctor Strange (2016), 1080p H.264, 60 s cut | 76.0 s = 0.79x real time, 52.1 MB, SSIM 0.9257 | 191.6 s = 0.31x, 52.3 MB, 0.9252 |
  | ffmpeg test picture 1080p, 60 s | 40.3 s = 1.49x, 46.1 MB, SSIM 0.9810 | 88.5 s = 0.68x, 50.7 MB, 0.9812 |
  veryfast is 2.2–2.5x faster than medium with the same size and quality. This grainy film is harder than
  Session 12's clip (1.42x), so expect 0.8x–1.4x real time for real films.
- **Added (works the day the chip works, nothing changes until then):** `WatchCommon.ps1` — before the
  first picture convert of a run, `Test-HwEncoder` tries h264_amf for 1 second; when it works the plan is
  h264_amf → libx264 veryfast → medium (`Get-EncoderPlan 'fast' $true`). The hardware file must pass the
  same Watch-safe gate (`Get-WatchSafeRefusal`) plus a size check (`Get-HwSizeRefusal`: picture over 2x the
  libx264 estimate = refused); ffmpeg errors, gate or size failures fall back to the processor by themselves.
  Hardware settings (`Get-HwVideoArgs`): High profile, level 4.1, nv12 (8-bit 4:2:0); Original = constant
  quality QP 20/22, 1080p/720p = the same bitrates with a 1.5x peak. `WATCH_HW_ENCODER=off` turns it off;
  `WATCH_ENCODER=medium` never uses it. The window says which converter is used and why the chip isn't
  ("Windows has switched the graphics chip off (Device Manager shows "error 43")..."). Speed estimates stay
  libx264-based (a hardware-made file is not folded into `encode-speed.json`).
- **New double-click file:** `scripts\Watch-Encoder-Test.cmd` (read only, ~2 min): the graphics chip +
  driver + status in plain words, the 1-second hardware test, then a 20 s test picture with the processor
  and (if it works) the chip: time, times faster, size, SSIM, Watch-safe; warns if the hardware file is
  over 1.5x bigger or SSIM is over 0.01 lower. Saves `logs\encoder-test.txt`. Today: chip off (error 43);
  processor 1.50x real time on the test picture.
- **Hardware speed vs libx264: not measurable** — no hardware encoder runs on this PC. Run
  Watch-Encoder-Test.cmd after the driver fix (steps in HOW TO USE.txt) to get the numbers.
- **Tests:** new `scripts\tests\Test-Encoder.ps1` (15, end to end with WATCH_DRY_RUN; test hook
  `WATCH_TEST_HW=ok|fail|unsafe|big|missing` stands in for the chip): hardware file used; ffmpeg error,
  4:4:4 file and far-too-big file each fall back to veryfast and still send Watch-safe; missing chip = no
  failed try; `WATCH_HW_ENCODER=off` and `WATCH_ENCODER=medium` never try it; the real 1-second test; the
  encoder test script; source unchanged. Added to `Watch-Run-Tests.cmd`. Test-LibraryTools: +23 rule tests
  (setting, plan, fallback with 3 steps, hardware args, size check, plain reasons); its end-to-end part sets
  `WATCH_HW_ENCODER=off` so it gives the same result on a PC whose chip works.
  All PC tests pass: YouTube 92, YouTube send 25, Collection order 53, Remove-watched 23, Watch-safe 53,
  Encoder 15, Library tools 102 (rules) and 172 (full end to end).
- **Gradle build + unit tests: PASSED** (BUILD SUCCESSFUL; no phone-app code changed; `logs\session16-build.log`).
- Phone not touched. Source folders not changed (the benchmark read a 60 s copy into %TEMP%, since deleted).
- **Open (Jordan):** try the error 43 fix steps in HOW TO USE.txt, then run Watch-Encoder-Test.cmd to
  measure the graphics chip against libx264.

## Session 17, Step 2, improvement 12 — "Audio only" mode (2026-11-30)

### Part A — feasibility (first answer: not possible without an SDK change)

**Answer: playing with the screen off is possible on the phone, but not the way the spec asks without
an SDK change.** Following the session rule, nothing was built and the SDK was not changed. No app code
changed; the phone was not touched.

**What a tool can and cannot do (read only: this repo's SDK + plugin + lint, and Listen's code):**
- **(a) Keep playing with the screen off / in the background: YES, but only for the SDK's AUDIO player.**
  `capabilities = ["detached-audio"]` in `lighttool.toml` is allowed (`plugin/.../LightToolMetadata.kt:193-208`);
  it adds `LightAudioService`, a Media3 `MediaSessionService` running as a `mediaPlayback` foreground
  service (`plugin/.../ManifestGenerator.kt:52-63`, `sdk/client/.../audio/LightAudioService.kt`). A tool
  reaches it with `DefaultLightAudio(sealedActivity).newPlayer(usage, LightAudioPlayback.Detached)`
  (`sdk/client/.../audio/LightAudio.kt:36-60`). Listen uses exactly this (`listen/tool/lighttool.toml`,
  `listen/.../playback/PlaybackHub.kt:809`) and its NOTES confirm on the phone that playback keeps going
  with the screen off. Watch's `LightVideoPlayer` cannot: it is an ExoPlayer owned by the screen
  (`sdk/client/.../video/LightVideoPlayer.kt:79-81`), with no service, and `PlayerScreen.onAppPause()`
  pauses it (`PlayerScreen.kt:143`). A tool can't start its own service: `android.app.*` imports and
  `startService(` are blocked (`plugin/.../LightSdkPlugin.kt:82`, `:108`).
- **(b) Media notification / lock-screen control: YES, automatically** with detached audio (Media3 posts
  its standard media notification while playing). Tools can't shape it. Whether LightOS shows it at all:
  unknown.
- **(c) Wake lock / foreground service: only through the SDK.** `WAKE_LOCK` is an allowed permission
  (`LightToolMetadata.kt:179`), but tool code can't take a lock itself (`getSystemService(` blocked,
  `LightSdkPlugin.kt:111`). The foreground service comes only with `detached-audio`. **On this branch the
  service sets no wake mode** (`LightAudioService.kt:35-36`); Listen's SDK copy adds
  `setWakeMode(WAKE_MODE_LOCAL)` when the tool declares WAKE_LOCK.
- **(d) Turning the screen off: NO** (no power-manager access). **Letting it time out: YES** — only the
  video view keeps it on (`LightVideoPlayer.kt:232`), so a page without the video lets LightOS's normal
  screen timeout (or the power button) turn it off.

**What blocks the spec with today's Watch SDK (each needs an SDK change):**
1. **"Video track switched off (cheap to play)":** the detached audio player has no track control, and with
   no picture surface Media3 still DECODES the video into a hidden "placeholder surface"
   (checked in media3-exoplayer 1.10.1: `MediaCodecVideoRenderer.hasSurfaceForCodec` →
   `shouldUsePlaceholderSurface`). So a movie would decode its full 1080p picture with the screen off.
2. **"Headphone disconnect pause keeps working":** the detached service on this branch never calls
   `setHandleAudioBecomingNoisy(true)` (`LightAudioService.kt:35-36`; the video player does, `LightVideoPlayer.kt:89`).
   A tool can't add it (no `BroadcastReceiver`).
3. **Reliable playback with the CPU asleep:** no wake mode (point c).

**Proposed SDK change (NOT made; needs Jordan's OK, then its own commit "SDK: let detached audio play the
sound of a video file"):** in `sdk/client/.../audio/`: (1) the service's ExoPlayer gets
`setHandleAudioBecomingNoisy(true)` and `WAKE_MODE_LOCAL` when the tool declares WAKE_LOCK (both copied
from Listen's SDK); (2) the service disables the video track type (`setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, true)`),
so only sound is decoded. App side then: `capabilities = ["detached-audio"]` + `WAKE_LOCK` in
`lighttool.toml`, an "Audio only" button that hands the position + speed from the video player to the
detached player (and back), behind `FeatureFlags.AUDIO_ONLY` (OFF until Phone Day).

**Alternatives offered to Jordan:**
- A. **Approve the SDK change above** and build Audio only next session (true screen-off playback).
- B. **"Dark screen" mode, no SDK change:** the player keeps the screen on but shows a black page with
  only small dim text (title, time, play/pause, skip, speed). Audio, saving, volume keys, headphone pause
  and the sleep timer all keep working because it is still the normal player. The picture is still
  decoded, just not shown (`LightVideoPlayer` can switch off only audio/subtitle tracks,
  `LightVideoPlayer.kt:189-200`; switching the picture off would be a one-line SDK addition). The screen
  stays on (battery), so it stops if the screen turns off or the power button is pressed.

- **Gradle build + unit tests: PASSED** (Part A, no code changed; `logs\session17-build.log`).

### Part B — Jordan chose A: SDK change + Audio only built (switch OFF until Phone Day)

- **SDK commit "SDK: let detached audio play the sound of a video file"** (`sdk/client/.../audio/`):
  `LightAudioService` switches off video and image tracks (`soundOnly()`, so the picture is never decoded),
  `setHandleAudioBecomingNoisy(true)`, `WAKE_MODE_LOCAL` when the tool declares WAKE_LOCK, and tapping the
  media notification opens the tool; the detached `LightAudioPlayer` uses the application context and releases
  its handle if the service disconnects. Service/wake/notification parts are the same as Listen's SDK.
  New SDK test `soundOnlySwitchesOffPicturesAndKeepsSound`.
- **`lighttool.toml`:** `capabilities = ["detached-audio"]` and `android.permission.WAKE_LOCK` (both on the
  plugin's allow-list). Checked in the built manifest: WAKE_LOCK, FOREGROUND_SERVICE(+_MEDIA_PLAYBACK),
  `LightAudioService`. Id/label unchanged (`com.jordan.watch` / Watch).
- **`FeatureFlags.AUDIO_ONLY = false`.** Off = no button, no setting, the normal player (the fallback).
- **App:** `AudioOnlyMode.kt` — `AudioOnlySound` wraps the one detached player: opens the file, waits for its
  length, then seeks to the same second (an earlier seek would land at 0), same speed; if it can't open in
  10 s, errors, or the service goes away, the player returns to the picture, paused. `AudioOnlyPage`: dark page
  with title, "1:10:05 of 2:19:00", seek bar, skip back / play-pause / skip forward (the Skip setting), Speed
  − / +, Sleep (tap steps Off → 15/30/45/60 → end), "Show picture", and a line saying the sound keeps playing
  with the screen off. Nothing on it keeps the screen on.
  `PlayerScreen`: "Audio only" in the bottom row; play/pause, skips, seek, speed, headset keys and the sleep
  timer act on whichever player is in charge; in Audio only saving + sleep run once a second in a coroutine
  scope not tied to the page (every 10 s while playing, at once on pause/seek/skip/speed, on leaving);
  `onAppPause` (screen off) only saves; leaving the player stops the sound; at the end of the file it is marked
  watched ("Sleep: end" finishes there; Play starts it again; no Next up in Audio only). "Show picture"
  hands back position, speed and play state. Setting "Audio only": only when I press it / YouTube videos
  start in it / everything does (`WatchSettings.audioOnlyStart`, old settings.json reads as "only when pressed").
- **Logic + tests:** `logic/AudioOnly.kt` (start rule, handoff position, end check, time line, sleep steps,
  setting words) with `AudioOnlyTest` (5 tests).
- **Build:** `.\gradlew.bat :tool:testDebugUnitTest :tool:assembleDebug` **PASSED** (134 tests, 0 failures;
  `logs\session17-build.log`). Lint: 0 errors, the same 5 old warnings. No PC script changed.
- **`HOW TO USE.txt`:** new "AUDIO ONLY IN THE PLAYER" section (what it is, off until Phone Day, steps).
- Phone not touched.

**Phone Day check (Audio only):**
1. In `tool\src\main\kotlin\com\jordan\watch\FeatureFlags.kt` set `AUDIO_ONLY = true`, rebuild, install.
2. Start a movie at, say, 10:00. Tap "Audio only": the sound goes on from the same second, the dark page shows.
3. Press the power button. Wait 2 minutes: the sound still plays. Volume buttons change it.
4. Unplug the headphones (or turn Bluetooth off): it pauses. Plug in, wake the screen, press play.
5. Set Sleep to 15 min, screen off: it stops after 15 min. Wake: the time is saved (Continue Watching).
6. Tap "Show picture": video at the same second and speed. Back out, reopen: resumes there (5 s back).
7. Check whether a media notification appears and whether tapping it opens Watch.
8. Battery/heat: 30 min of Audio only with the screen off should be about as light as Listen.
If all pass, leave `AUDIO_ONLY = true` and note it here; if the sound stops with the screen off, set it back to false.
→ Results: see "Session 21 - Phone Day (2026-11-30)".

## Session 18 — Audio only check-up (2026-11-30)

Checked the Audio only work (committed as "Session 17", commits 6c323f0, c9d6c13, 728f8fe)
against Jordan's list. Nothing in the app changed this session.

- **SDK change is its own commit:** c9d6c13 "SDK: let detached audio play the sound of a
  video file" touches only `sdk/client` (LightAudioService.kt, LightAudioPlayer.kt and their
  test). Only the `watch` branch was pushed; local `main` is still the cloned commit 2162bf4.
- **Switch:** `FeatureFlags.AUDIO_ONLY = false`. With it off, the Audio only button and the
  setting are hidden, the player never opens in Audio only, and the normal player is used.
- **Added to `tool/lighttool.toml`** (nothing else changed; id, label and orientation are the same):
  - `"android.permission.WAKE_LOCK"` added to `permissions`, next to MANAGE_EXTERNAL_STORAGE.
  - `capabilities = ["detached-audio"]` (was `[]`): adds the SDK's background media service.
  - Two comment lines explaining both.
- **Build:** `.\gradlew.bat :tool:testDebugUnitTest :tool:assembleDebug` passed, tests forced
  to rerun: 134 tests, 0 failures. Log: `logs\session18-build.log`.

### Phone Day check (Audio only)

1. In `tool\src\main\kotlin\com\jordan\watch\FeatureFlags.kt` set `AUDIO_ONLY = true`, rebuild, install.
2. Start a movie and let it play for a minute.
3. Press **Audio only**. The sound should carry on from the same second.
4. Press the **power button** (screen off). The sound should keep playing (wait 2 minutes;
   the volume buttons should still work).
5. **Unplug the headphones** (or turn Bluetooth headphones off). It should pause.
6. Turn the screen on, press play, then **Show picture** (switch back to video). The video
   should be at the same second.

If all pass, leave `AUDIO_ONLY = true` and write it here. If the sound stops when the screen
goes off, set it back to `false` (the normal player is unchanged).
→ Results: see "Session 21 - Phone Day (2026-11-30)".

## Session 19 — YouTube videos saved by hand (2026-11-30)

- **Why:** JDownloader could not get `cR1lEhVnTL8` ("Video unavailable"), so Jordan saved it with
  the YTDown.com website: one file in Downloads, no sidecar files, nothing in the name but the ID.
- **Scripts (PC only; no phone-app code changed, so no Gradle build was needed):**
  - `WatchYouTube.ps1`: `$YouTubeSavedPlaces` (one spot; today `%USERPROFILE%\Downloads` with the
    rule `YTDown.com_YouTube_Media_<11-char ID>_*.mp4`, top level only), `Get-SavedYouTubeId`,
    `Get-SavedYouTubeFiles`, `Get-AllYouTubeVideoFiles` (D:\Youtube + saved places),
    `Read-YtDetails` (`private\youtube-details\<id>.json`: details found by hand, with
    `notConfirmed` and `sources`), `New-YouTubeFrameThumbnail` (a frame a tenth of the way in;
    ffmpeg only reads the video, the picture is made in %TEMP% and moved to
    `private\youtube-cache\<id>.frame.jpg`). `Get-YouTubeInfo` now knows saved videos: details
    from the lookup cache / yt-dlp first, then the details file; the Downloads folder is never
    taken as the channel; picture = YouTube's (cache or download) else a frame. New fields
    `Saved`, `DetailsFrom`, `NotConfirmed`; chapter source `details file`.
  - `Get-YouTubeItems` (Watch-Phone-Sync option 7) and `Watch-YouTube-Check` read both places;
    saved videos sit under their real channel. The Check report has a "Videos saved by hand"
    section: ID, channel, title, date, chapters, picture source, details source, "Not confirmed".
  - `Assert-SafeTarget` now also refuses to write inside the saved places. Sending is unchanged:
    same `Prepare-File` Watch-safe check and fix on copies in %TEMP%, same 50 GB cap.
  - Switches for tests: `WATCH_YT_SAVED` (folders, or `off`), `WATCH_YT_DETAILS`.
- **The real video (`private\youtube-details\cR1lEhVnTL8.json`, git-ignored):**
  - Title "DESTINY FOREVER | A Complete Retrospective - 5" and channel "Prime's Theater"
    (@ThePrimeTheater): YouTube's own embed details (oEmbed) for the ID. Confirmed.
  - Upload date 2026-11-28: **not confirmed** (a web search listed it as posted about two days
    before 2026-11-30; the video page answers "Video unavailable").
  - Description: **only the opening lines** were found (web search snippet).
  - Chapters: **none found** (page unavailable; no chapters inside the file).
  - Picture: YouTube's own thumbnail (1280x720) saved to `private\youtube-cache\cR1lEhVnTL8.jpg`.
  - yt-dlp is not installed (CLAUDE.md: ask before installing), so the lookup could not run;
    a later yt-dlp answer would win over the details file automatically.
  - The file: 3 h 14 min, H.264 High 1080p yuv420p + AAC stereo, index already at the front,
    so it should go to the phone untouched (the send still checks it).
- **Watch-YouTube-Check on the real folders (read only):** 4 videos; the saved one shows under
  "Prime's Theater", "Ready to send", with the three "Not confirmed" lines. Names, sizes and
  times in D:\Youtube and Downloads were the same before and after.
- **Tests:** new `scripts\tests\Test-YouTubeSaved.ps1` (34 checks: name rule, details file,
  frame picture, lookup first, Check report, dry-run send through option 7 with the cap shown,
  fake Downloads and D:\Youtube unchanged), added to `Watch-Run-Tests.cmd`. Test-YouTube and
  Test-YouTubeSync now switch the saved places off so they never see the real Downloads.
  All PC tests pass: YouTube 92, YouTubeSync 25, YouTubeSaved 34, CollectionOrder 53,
  RemoveWatched 23, WatchSafe 53, Encoder 15, LibraryTools (rules) 102.
- **HOW TO USE.txt:** "YouTube videos saved by hand" under Watch-Phone-Sync.

## Session 20 — Show which library each title comes from (2026-11-30)

- **Why:** the send list mixed D:\Movies, D:\Marvel Entertainment and D:\TV with no way to tell
  them apart (a search for "Iron Man" could show both copies).
- **Scripts (PC only; no phone-app code changed, so no Gradle build was needed):**
  - `WatchCommon.ps1`: `Get-Library` gives every title `Library` (the source folder's name),
    `LibraryTag` (`[Marvel]`, `[Movies]`, `[TV]`; any other folder = the first word of its name,
    at most 10 letters) and `Group` (the heading, e.g. `Marvel Entertainment > Phase One
    (2008-2012)`, `Movies > Single movies`, `TV > <Show>`), and adds the library words to
    `Search`, so typing "marvel" or "movies" narrows the list (same search rules).
  - `Select-Titles`: a tag column on every row (all tags padded to the same width), headings
    with the library, rows cut with "..." instead of wrapping (window width, 120 if unknown).
    Library titles are listed by library, then heading (each heading once), then scan order
    (`Get-MenuOrder`); picked titles still come back in scan order. Lists without a library
    (Remove, Remove watched, YouTube) look and work as before.
  - `Select-Library`: "Which library? 1 = All, 2 = Marvel Entertainment only, 3 = Movies only,
    4 = TV only (Enter = All)", built from the libraries that have titles, asked only when there
    are two or more. Used by Send (option 1) and Pre-convert (option 6), not by Remove (2, 8).
  - Duplicates: the warning before the list names every library holding the title; each row ends
    with `(also in <other library>)` (its own tag names its library); "Not picked: ... from
    Marvel Entertainment - the same title is already picked from Movies (<path>)".
    The ending is kept in `DupNote`; `Watch-Library-Report.ps1` now reads that (Note column:
    "same title is also in Movies") instead of looking for the old "(also elsewhere)".
  - Nothing about sending changed: same checks, conversion, 50 GB cap and phone layout.
- **Proof the phone layout is unchanged:** the scripts from the last commit and the new ones sent
  the same fake folders (dry run, Original quality): the same 20 files, same video bytes, same json
  apart from `sentAt`.
- **Tests:** new `scripts\tests\Test-LibraryTags.ps1` (59 checks: tags, headings, search words,
  each answer to the library question incl. Enter and a wrong answer, duplicate messages, Remove
  list unchanged, dry-run send layout, option 6 Movies only, option 2 not asked, Library Report
  note, fake folders unchanged), added to `Watch-Run-Tests.cmd`. `Test-LibraryTools.ps1` (full
  mode) now presses Enter at the library question. All PC tests pass: YouTube 92, YouTubeSync 25,
  YouTubeSaved 34, CollectionOrder 53, RemoveWatched 23, WatchSafe 53, Encoder 15, LibraryTags 59,
  LibraryTools (rules) 102, LibraryTools (full) 172.
- **Note for running tests:** started from PowerShell 7, the Windows PowerShell test windows can
  fail to find `Get-FileHash` (PowerShell 7's module path is inherited). Double-clicking
  `Watch-Run-Tests.cmd` in File Explorer is not affected.
- **HOW TO USE.txt:** "Which folder a title comes from" under Watch-Phone-Sync.

## Session 21 - Phone Day (2026-11-30)

Jordan did Phone Day; this session only records the results (phone not touched by Claude). The
only code change is the comment above `AUDIO_ONLY` in `FeatureFlags.kt`.

**Installed:**
- `releases\Watch-0.1.0-2026-11-30.apk`, built with Rebuild App.cmd, same signing key as before,
  installed with Install on Phone.cmd, phone restarted, file access granted with Watch-Phone-Sync
  option 5.
- Built with `FeatureFlags.AUDIO_ONLY = true` (now committed as true).
- After the install and the grant Jordan opened Watch: "everything looks great".

**Sent with Watch-Phone-Sync:**
- 3 Marvel films: Iron Man (2008), The Incredible Hulk (2008), Iron Man 2 (2010). Sent untouched
  (already Watch-safe), with TMDB posters/details and story numbers.
- 3 YouTube videos (A bit of Everything, Nerdstalgic, DESTINY FOREVER from Prime's Theater) were
  already on the phone; nothing re-sent.
- Agatha All Along S1, WandaVision and one normal movie: not confirmed whether they were sent.

**Checks:**
- Collections > Marvel Cinematic Universe: the Order button swaps the films (release vs story
  order) - confirmed on phone.
- Audio only: pressing it in Iron Man keeps the sound going from the same second - confirmed on phone.
- Audio only: screen off (power button), sound kept playing for about 30 seconds - confirmed on phone.
- Audio only: Show picture returns to the video at the same second - confirmed on phone.
- Sound stops when headphones are unplugged - not checked on the phone.
- Sleep timer in Audio only - not checked on the phone.
- Media notification - not checked on the phone.
- Battery/heat - not checked on the phone.
- 2 minutes with the screen off - not checked on the phone.
- Chapter ticks line up with the seek bar - not checked on the phone.
- YouTube tab label fits - not checked on the phone.
- Wide thumbnails - not checked on the phone.
- Channel speed - not checked on the phone.
- Season rows - not checked on the phone.
- Up next into the next film - not checked on the phone.
- Option 8 (Remove watched) on the real phone - not checked on the phone.
- Rotating the player - not checked on the phone.
- Resume after leaving - not checked on the phone.

**Decision:** `AUDIO_ONLY` stays true. Headphone-unplug pause and the other checks are to be seen
in normal use (HOW TO USE.txt tells Jordan what to watch for).

**Open notes:**
- 4 MCU titles are not placed in `scripts\marvel-orders.txt` (on no timeline list): X-Men '97 S1
  and S2, Marvel Zombies S1, Your Friendly Neighborhood Spider-Man S1.
- DESTINY FOREVER (`cR1lEhVnTL8`): upload date, description and chapters are still not confirmed.
- The YouTube login cookies in JDownloader have expired.

**Build:** `.\gradlew.bat :tool:testDebugUnitTest :tool:assembleDebug` PASSED (134 tests, 0 failures;
`logs\session21-build.log`). No APK copied into `releases\`.

## Session 22 — Watch-Shrink-Video: shrink any video before sending (2026-11-30)

- **Why:** a 23.9 GB YouTube video (1080p 60 fps H.264, several hours). Sync option 7 has no
  quality choice, and options 1 / 6 only shrink Movies and TV.
- **New tool `scripts\Watch-Shrink-Video.cmd` -> `Watch-Shrink-Video.ps1`** (PC only, no phone):
  - Double-click: every video from D:\Movies, D:\Marvel Entertainment, D:\TV, D:\Youtube and the
    YouTube videos saved by hand in Downloads, one row per file, BIGGEST FIRST, with size, library
    tag (`[YouTube]` for both YouTube places) and length (ffprobe, saved in the probe cache). Same
    "Which library?" question and the same picker (numbers, ranges, words) as the send list
    (`Select-Titles` got a `$keepOrder` switch so it keeps biggest-first). Rows already shrunk say
    "(shrunk already: <size>, <choice>)".
  - Drag and drop: files dropped on the .cmd are shrunk with no list. A file outside the libraries,
    or a YouTube video Sync can't send yet (details missing), is left out with the reason.
  - One size question: 1 = 1080p and 2 = 720p (bitrates from `$Qualities`), 3 = 480p (900 kbit/s
    picture, 96 kbit/s sound), 4 = a size typed per video ("5", "5 GB", "800 MB"): picture =
    size x 0.95 / length - sound (128 kbit/s; 5.1 = 384). A size that leaves under 300 kbit/s for
    any picked video is refused, naming the video and the smallest size that works, and asked again.
    Picture height for a typed size follows the bitrate (>= 2500 = 1080p, >= 1200 = 720p, else 480p).
  - "Reduce 60 frames per second to 30? (Y recommended; Enter = Y)", asked only when a picked video
    is over 30 fps. 60 -> 30, 59.94 -> 29.97, 50 -> 25 (ffmpeg `fps=` filter). **Design decision:**
    the 1080p / 720p / 480p bitrates are for 30 fps; a video KEPT at 60 fps gets twice the picture
    bitrate (same sharpness per frame), which is what makes "Y roughly halves the size" true. For a
    typed size the size is fixed, so Y gives a sharper picture instead.
  - Plan before starting: each video's size now -> estimate, the total and % saved, a rough
    converting time, free space on the staging drive; refuses when estimate + 10% + 5 GB doesn't
    fit (`Test-FitsOnDisk`). A video that would not get at least 10% smaller, or whose length can't
    be read (damaged / still downloading), is "left alone" with the reason. Same choice already done
    and the original unchanged = "Already shrunk this way". Final Y/N before converting.
  - Converting: the existing `Invoke-FixWithFallback` path (graphics chip first when it works, then
    libx264 veryfast, then medium), Windows kept awake (`Set-KeepAwake`), checked with
    `Confirm-WatchSafe` (Watch-safe, one picture track, length within 1 s). Per video: original size,
    new size, % saved, time taken; at the end the total saved and "Now double-click
    Watch-Phone-Sync.cmd and send it as usual." A failure says why and the rest carry on.
- **Staging (same layout as option 6):** `<StageRoot>\Movies|TV|YouTube\...`, work in `<name>.part\`,
  moved in at the end, `<name>.stage.json` written last (`Complete-StageFile`, now shared with
  option 6). YouTube goes under `YouTube\<channel folder the phone uses>\<YYYY-MM-DD - Title (ID)>`
  with `video.mp4`, the cleaned captions (`video.en.srt`, same rule as sending), `thumb.jpg` and
  `video.description.txt`. The stage.json adds `madeBy: "shrink"`, `shrinkChoice` ("480p",
  "size 5 GB"), `frameRate`, `videoKbps`, `audioKbps`, `height`. An older copy stays usable until
  the new one is finished. Only this tool's own half-made `.part` folder is removed on a failure.
- **Sync uses the shrunk copies:** `Test-StagedCurrent` accepts a `madeBy: "shrink"` copy at ANY
  quality (still only while the original's size and time match). Options 1 and 7 call
  `Set-ShrunkSizes`: the send list shows the smaller size (so the 50 GB cap counts it) and
  "(shrunk copy)" / "(shrunk copies)". Sending is a plain copy ("Using the copy pre-converted...").
  Fixed on the way: `Get-Estimate` looked for `movie.stage.json` for YouTube videos; it now uses
  `Get-LibraryFiles`, which knows YouTube (`video`).
- **Shared-code changes:** `ShrinkRules.ps1` (pure maths, dot-sourced by WatchCommon);
  `Invoke-Fix` takes `TargetVideoK` / `TargetAudioK` / `FpsFilter` from the shrink tool
  (`Get-FixKbps`), otherwise unchanged for Sync.
- **Tests:** new `scripts\tests\Test-ShrinkVideo.ps1` (88 checks: target-size maths and refusal,
  typed sizes, 60 -> 30 rule, estimates incl. the 23.9 GB case, `Test-StagedCurrent` at every
  quality; with ffmpeg: 60 fps clips in %TEMP%, a double-click run (biggest first, lengths, damaged
  file skipped, 480p 30 fps Watch-safe output, YouTube sidecars), a second run (nothing to do), a
  drag-and-drop run with a typed size (too small first), Sync dry-run sends at Original and 720p
  sending the exact shrunk files, a changed original no longer counting, originals byte-for-byte
  unchanged). Added to `Watch-Run-Tests.cmd`. No real videos used.
- **Open note:** a 1080p video kept at 60 fps (answer N) is encoded with the usual
  `-level:v 4.1`, which is formally a 1080p30 level (x264 warns; the phone's decoder plays up to
  5.1). Answer Y avoids it.
- **HOW TO USE.txt:** new "Watch-Shrink-Video.cmd" section.
- **Results:** `Watch-Run-Tests.cmd`: ALL TESTS PASSED (YouTube 92, YouTubeSync 25, YouTubeSaved 34,
  CollectionOrder 53, RemoveWatched 23, WatchSafe 53, Encoder 15, LibraryTags 59, ShrinkVideo 88,
  LibraryTools rules 102); LibraryTools full mode (option 6 end to end) 172 passed.
  `.\gradlew.bat :tool:testDebugUnitTest :tool:assembleDebug` PASSED (134 tests, 0 failures;
  `logs\session22-build.log`). No phone-app code changed.

## Session 23 — Long videos in parts, player error reasons, YouTube in every PC tool (2026-12-01)

Two problems from Jordan. Phone not touched (he asked: no phone steps until he says the code is finished).

**Problem 1: tools that could not see YouTube.**
- `Get-LibraryAndYouTube` (WatchCommon): `Get-Library` + `Get-YouTubeItems` (the same scan as Sync option 7),
  YouTube rows get library "YouTube", tag `[YouTube]`, heading `YouTube > <Channel>`, search words
  "youtube <channel>". `$askLookup = $false` turns off the look-up question (reports).
- **Changed:** `Watch-Why-Wont-It-Play` (lists YouTube; checks the copy in D:\Watch-Staging when there is one
  - shrunk copy first, else a pre-converted one - and says so; `Set-ShrunkSizes` marks "(shrunk copy)" rows;
  YouTube fix-and-resend asks no quality), `Watch-Library-Report` (YouTube rows, group = channel, Note column
  "sent in N parts: ..." and "shrunk copy in ..."), `Watch-Smoke-Test` (YouTube files in the pool, new kinds
  "YouTube video" and "Video in parts"), Sync option 6 Pre-convert (YouTube in the list, "YouTube only" in the
  library question, YouTube chapters passed for splitting).
- **Checked, no change needed:** Watch-Shrink-Video (had YouTube since Session 22), Sync option 1 (movies/TV by
  design; option 7 is YouTube), Remove / Remove watched (list what is on the phone, YouTube included),
  Watch-YouTube-Check (YouTube only), Watch-Collection-Order-Check (Marvel orders; YouTube has none),
  Watch-Encoder-Test (one synthetic file).
- Tests that run these tools now point WATCH_YOUTUBE / WATCH_YT_SAVED / WATCH_YT_LOOKUP away from the real
  D:\Youtube and Downloads (LibraryTools full, Encoder, RemoveWatched, CollectionOrder).

**Problem 2: "Can't play this file." for the 16-hour Kingdom Hearts video.**
- *What the player got:* the SDK kept only the error code name (`LightVideoError(code, message)`), and
  `PlayerScreen` showed the fixed text and dropped even that, so the real error was never seen. Measured on
  the PC (read only): 854x480 H.264 + AAC, 57,509 s, 1,725,282 picture + 2,476,727 sound samples, index (moov)
  at the front, 75.6 MB. Videos that play: "A bit of Everything" 4.8 h with a 16.5 MB index, DESTINY 3.2 h /
  5.7 MB, Iron Man 3.4 MB. Media3's MP4 reader loads the whole index and builds its sample tables in memory
  (~75 MB + ~100 MB of tables), so an OutOfMemoryError while opening is the likely cause. NOT confirmed on the
  phone yet: the new log will show it.
- **SDK commit** ("SDK: ..."): `LightVideoError.detail` = "error: <code name> (<code>)", every cause
  ("cause: <class>: <message>"), and where the deepest one was thrown. `setSource` sets the new file's position
  at once (no stale position after a switch). `LightAudioPlayer.onMediaItemTransition` now also updates the
  new item's length and position before its index. 2 new SDK tests.
- **App:** under "Can't play this file." a short reason (`logic/PlayErrors.kt`: Out of memory, Bad index,
  File missing, Cut off, No permission to read it, Not a video Watch knows, The phone can't decode the
  picture/sound, Sound output failed, Unknown error (...)) and a one-line hint. Each failure is appended to
  `/sdcard/Watch/.logs/player-errors.txt` (`storage/PlayerErrorLog.kt`; title, file and size, Watch's memory
  limit and use, the whole error; kept under 200 KB, oldest entries go). Each entry starts
  "<date> <time>  <id>  <reason>". Watch-Why-Wont-It-Play shows the last entry for the picked title and copies
  the whole log to `logs\phone-player-errors-<time>.txt`.
- **Limits** (`WatchSafe.ps1`): longer than 5 h or MP4 index over 20 MB (decimal MB, as Jordan's tools show it)
  = "too big for the phone's player in one piece". In the final send check (`Get-SendRefusal`, new
  `$indexBytes`), in Test-Media (note + action), the Library Report and Why. `Get-Mp4Boxes` / `Get-Mp4IndexBytes`.
  On the real file: "16.0 hours long (the limit is 5.0 hours) and its index is 75.6 MB (the limit is 20 MB)".
- **Splitting** (WatchCommon region PARTS): parts of about 2 h (`Get-PartCount`: also enough parts for each
  index to be at most 10 MB), each cut moved to the nearest chapter start within 15 min (YouTube chapters, else
  the file's own), then to the last keyframe at or before it (ffprobe packet flags), then ffmpeg's segment
  muxer with `-c copy` and `movflags=+faststart` (no re-encoding, every part has its own index first).
  `Confirm-Parts`: every part Watch-safe and within the limits, together within 1 s of the ORIGINAL's length.
  Names `<base>.part01.mp4` ...; json `file` = part 1, `parts` = [{file, startSec, durationSec, bytes}],
  `bytes` = total. `Complete-WatchSafe` decides after converting (Prepare-File, option 6 staging, Shrink).
  A staged one-file copy that is too long is split at send time into %TEMP%. Staging: `.stage.json` gets
  `parts`; `Get-StagedFile` returns them; `Complete-StageFile` removes the older single file or older parts.
- Watch-Shrink-Video: splits new copies; a copy shrunk before this, picked again with the same size, is only
  split ("already shrunk; split into about N parts ..., no re-encoding").
- Tried on the real staged file (copy to scratch, original unchanged): 8 parts, 2 of 7 cuts at chapter starts,
  indexes 7.1 - 8.4 MB, lengths add up, 206 s.
- Other PC fixes on the way: `Get-PhoneEpisodes` reads `S01E01.part02.mp4` as S01E01 (Remove watched);
  Why understands parts on the phone (every part present at its sent size) and says when a one-piece copy on
  the phone is too long ("That is why the phone says "Can't play this file""). The convert step's own
  Watch-safe check skips the length limit (splitting comes after it).
- **App, parts as one video** (`logic/Parts.kt`, `PlayerScreen`, `AudioOnlyMode`): `VideoPart` in Movie /
  Episode / YouTubeVideo json; the scanner skips `.part02` and later for episodes (part 1's json is
  `S01E01.json`); `LibraryIndex.VERSION` 4 (one rescan). Player: one library entry; seek bar, remaining time,
  chapter ticks and jumps on the whole video; "Part 2 of 8" under the seek bar; at the end of a part the next
  one opens and plays (only the last part ends the title: watched mark, Next up); the saved place is on the
  whole video's time, plus `part` (1-based) in positions.json, so reopening finds the part and the second;
  .srt captions are timed on the whole video. Audio only plays all parts as one queue (goes on into the next
  part with the screen off); a seek into another part restarts the sound there (screen on).
  No feature switch: parts only exist when the PC sends them, and without this the phone can't play them at all.
- **Smoke Test:** "Video in parts" = a 60 s clip sent as 3 parts of 20 s, with checklist lines for Phone Day.

**Tests:** new `scripts\tests\Test-LongVideos.ps1` (83 checks: limits, part count, cuts, send/parts
checks, the real file when present; end to end: shrink, send, Why by "kingdom" with the shrunk copy and phone
log, shrink-again only splits, Sync 7 sends staged parts, Sync 1 movie + episode in parts, Remove-watched
codes, Library Report, option 6, Smoke Test), added to `Watch-Run-Tests.cmd`. `Test-LibraryTools` smoke
picks updated (9 kinds). App: `PartsTest` (10), `PartsScanTest` (3), `PlayErrorsTest` (10); SDK
`LightVideoPlayerTest` +2.
PC results: YouTube 92, YouTubeSync 25, YouTubeSaved 34, CollectionOrder 53, RemoveWatched 23, WatchSafe 53, Encoder 15, LibraryTags 59, ShrinkVideo 88, LongVideos 83, LibraryTools rules 104, LibraryTools full 174 - all passed.
`.\gradlew.bat :tool:testDebugUnitTest :tool:assembleDebug` **PASSED** (157 tests, 0 failures; SDK client 68;
`logs\session23-build.log`). Lint: 0 errors, the same 5 old warnings.
Note: run from a PowerShell 7 / Git Bash shell, the Windows PowerShell tests can't find `Get-FileHash`
(Session 20 note); with a clean module path, as when double-clicking Watch-Run-Tests.cmd, they pass.

**Phone Day to-do (when Jordan says the code is finished):** install the new APK BEFORE sending anything in
parts (the old app would play only part 1, and list episode parts as extra episodes); send the Kingdom Hearts
video again (Sync 7); check: one entry, "Part 1 of 8", the move to part 2 (how long the pause is), seek across
parts, resume in a later part, chapters, Audio only across a part with the screen off, and that a broken file
shows a reason and writes `.logs/player-errors.txt` (Why-Wont-It-Play shows it). Smoke Test's "Video in parts"
clip covers the same in one minute.

## Session 24 — Long videos in parts in EVERY case, and a last safety check (2026-12-01)

Jordan: prove (and fix) that a too-long video goes in parts whatever its source, quality, file type, staging
state or sending tool; add a last check before sending; parts must work for the cap, Remove, Remove watched, the
report and the phone library for movies and TV too. Phone not touched.

**What was already working (proved now, no change needed):** every tool sends through the same code
(`Send-Items` -> `Prepare-File` -> `Complete-WatchSafe` -> `Split-Video`), so D:\Movies, Marvel movies, TV
episodes from D:\TV and D:\Marvel Entertainment and YouTube videos; Original, 1080p and 720p; already Watch-safe
files; MKV (copied into MP4) and AVI (converted); one-piece copies in the staging folder (pre-converted and
shrunk); Sync options 1, 6 and 7, Watch-Shrink-Video and Why-Wont-It-Play's fix-and-resend all split. The 50 GB
cap, Remove, Remove watched and the Library Report already counted every part for movies and episodes. The app
already read movies, episodes and YouTube videos in parts as one title.

**New: the last safety check** (`WatchCommon.ps1`, region DELIVERY):
- `Get-VideoSendRefusal` in `Send-File`, the one place anything goes to the phone: a video file (any video
  extension) over the length limit, with an MP4 index over the index limit, or whose length can't be read, is
  refused: "NOT SENT - movie.mp4 (<file on the PC>) is too big for the phone's player in one piece: 75 s long
  (the limit is 60 s). It would not play on the phone, so it was not sent."
- `Assert-VideoSendable` runs right after `Prepare-File` in Send-Movie / Send-YouTubeVideo / Send-Season, so all
  of a title's video files (every part) are checked before its FIRST file goes: no half-sent titles.
- Replacing a title: the old copy on the phone is now removed only when the first new file goes into its folder
  (`$script:ReplaceDir`, `Clear-ReplacedCopy`), after every check passed. A refused title keeps the old copy
  ("The copy already on the phone was left as it was."). Before, it was removed first.

**Tests:** new `scripts\tests\Test-PartsEveryCase.ps1` (110 checks, ffmpeg, about 4 minutes; added to
`Watch-Run-Tests.cmd`). Small fake videos (75 s), WATCH_SPLIT_LIMITS = 60 s / parts of 30 s (and a tiny index
limit for the index case), WATCH_DRY_RUN. For each case: in parts, no one-piece file, every part within the limits
with its index first, lengths add up, json lists every part with its size; "no re-encoding" = the picture packets
in the parts are byte-for-byte those of the file that was split (ffmpeg framemd5). Also: the gate (length, index,
non-video ignored, a simulated skipped split refused with the copy on the phone kept), cap/sizes (Remove list,
space used, `Get-PrepBytes`, `Test-RealSize`, staged parts, shrunk parts), Remove, Remove watched, Library Report
notes, sources byte-for-byte unchanged. Smoke Test's clip in parts stays covered by `Test-LongVideos.ps1`.
App: `PartsScanTest` +4 (a collection movie in parts with its whole size, a movie in parts with no json, a YouTube
video in parts, an episode in 11 parts).
Note: episode json has never had a total `bytes` (one piece or parts; CLAUDE.md 5 doesn't list it); each part's
size is in `parts`.

**Found, not changed (Jordan to decide):** the app's "Remove from phone" writes `.state/remove-requests.json` and
says "The file is deleted the next time you run Watch-Phone-Sync.cmd", but no PC script reads that file yet
(promised for Session 8/9 in Session 5's notes). Titles removed in the app are hidden but stay on the phone.

**Results:** `Watch-Run-Tests.cmd`: ALL TESTS PASSED (YouTube 92, YouTubeSync 25, YouTubeSaved 34,
CollectionOrder 53, RemoveWatched 23, WatchSafe 53, Encoder 15, LibraryTags 59, ShrinkVideo 88, LongVideos 83,
PartsEveryCase 110, LibraryTools rules 104; `logs\session24-pc-tests.log`). LibraryTools full mode (sends end to end): 174 passed.
`.\gradlew.bat :tool:testDebugUnitTest :tool:assembleDebug` **PASSED** (161 tests, 0 failures;
`logs\session24-build.log`). No app code changed (tests only), so no new APK is needed for this session.

## Session 25 — Titles removed in the app are really deleted (2026-12-01)

Jordan: "Remove from phone" said the file is deleted at the next Watch-Phone-Sync, but no PC script did it
(found in Session 24). Make the PC delete every title removed in the app (movies, episodes, whole shows,
YouTube videos, also in parts), ask first, keep watched marks and positions, clear the record, and make the
app's message true. Phone not touched.

**How it worked before:** REMOVE (movies and YouTube videos only) added the id to
`.state/remove-requests.json` and hid the title everywhere in the app. Nothing read that file, so the files
stayed on the phone, counted against the 50 GB, and could not be un-hidden (every list hides them).

**PC (`WatchCommon.ps1`, after "watched titles"; `Watch-Phone-Sync.ps1`):**
- `Invoke-AppRemovals` runs right after the phone connects (before the menu) and again at the start of
  option 2. No list or an empty one = nothing shown. It copies the list over with `adb pull` (accents arrive
  exactly), lists every title still on the phone with its size ("(in 3 parts)" for a video in parts), says
  "Deleting these N frees X on the phone." and asks Y/N. N changes nothing (asked again next time).
- `Get-RemovalPlan` turns ids into phone paths, using only paths found on the phone (one `find ... du -k`
  listing, with an end marker so a failed listing stops instead of looking empty): movie
  `Movies/<id>` folder; YouTube `yt/<id>` = the folder ending "(<id>)"; whole show `TV/<id>`; episode
  `Show/S01E01` = every file in that show's season folder starting "S01E01." (video, parts, json, still,
  subtitles; S01E10 and "Show A2" are not touched). A season left with no video goes whole, a show left with
  no season goes, an emptied collection or channel goes. An episode of a show removed whole is part of the
  show. Ids with `..`, backslashes or empty pieces are never used.
- After Y: closes Watch on the phone (`am force-stop`, it may be playing one), deletes, lists the phone again
  and takes off the list only what is really gone (plus ids already gone); anything still there stays for
  next time. The list is read again before writing, so a title removed on the phone meanwhile stays on it.
  Written atomically (`.part`, then rename). `last-sync.txt` updated so the app rescans. `.state` otherwise
  untouched (watched marks, positions kept).

**App (needs a new install):**
- Remove screen: new text (`logic/RemovalText.kt`): "It disappears from Watch now, but its files stay on the
  phone and use space until you plug the phone into the PC and run Watch-Phone-Sync.cmd. It lists them and
  asks before deleting." The text now scrolls if it does not fit.
- "Remove from phone" also on episodes (named "Show · S1 E2 · Title" on the confirm screen) and on a show's
  page ("Remove show from phone", every episode). `Browse.visible` hides removed episodes and shows (a show
  with nothing left goes); the show and season pages and Next up now use it too.

**Tests:** new `scripts\tests\Test-AppRemovals.ps1` (85 checks, PowerShell only, in `Watch-Run-Tests.cmd`):
dry run with every case (movie, movie in parts, last film of a collection, accented title, episode, episode in
parts, last episode of a season, last of a show, whole show with parts, YouTube video, YouTube in parts with its
channel), look-alike names that must stay, N, Y, run twice, only-gone ids, a broken list, option 2; and the
phone-only code against a pretend phone (file list, quoted `rm -f`, pull, clearing, no answer = stop). App:
`RemovalTest` (5).

**Results:** `Watch-Run-Tests.cmd`: ALL TESTS PASSED (YouTube 92, YouTubeSync 25, YouTubeSaved 34,
CollectionOrder 53, RemoveWatched 23, AppRemovals 85, WatchSafe 53, Encoder 15, LibraryTags 59, ShrinkVideo 88,
LongVideos 83, PartsEveryCase 110, LibraryTools rules 104; `logs\session25-pc-tests.log`). LibraryTools full
mode: 174 passed. `.\gradlew.bat :tool:testDebugUnitTest :tool:assembleDebug` **PASSED** (166 tests, 0 failures;
`logs\session25-build.log`). **App code changed: a new APK is needed** (Rebuild App.cmd, then Install on
Phone.cmd). Install it before relying on the new message; the PC side works with the app already on the phone
(its removal list has the same format).

## Session 26 — Why the YouTube lookup found nothing for two saved videos (2026-12-06)

Jordan: two videos saved by hand in Downloads (fQ9Dv6xuCmY, quE_DnR5oZU) still showed channel, title and
upload date as (missing) in Watch-YouTube-Check after installing yt-dlp and answering Y to the lookup.

**What was wrong:**
- yt-dlp 2026.12.06 is installed (winget, `...\WinGet\Packages\yt-dlp.yt-dlp_...\yt-dlp.exe`) and the script
  finds it (`Find-YtDlp` searches the WinGet packages folder; this window's PATH sees it too).
- **YouTube refused both lookups**: fQ9Dv6xuCmY "Sign in to confirm you're not a bot..." (bot check);
  quE_DnR5oZU "Video unavailable. This video is restricted. Please check the Google Workspace administrator
  and/or the network administrator restrictions."
- **Bug in our script:** `Invoke-YtDlp` threw yt-dlp's error away (exit code not 0 = `$null`), so the check just
  showed (missing) with no reason.

**Fix (`WatchYouTube.ps1`, `Watch-YouTube-Check.ps1`):** `Invoke-YtDlp` keeps the error text (UTF-8);
`Get-YtDlpReason` turns it into a plain-English reason (bot check, restricted, private, age check, no internet,
removed, no answer in 90 s, otherwise the exit code) followed by YouTube's own words (yt-dlp's cookie advice and
links cut off; Watch never uses browser cookies). The reason is printed as the lookup fails, under each saved
video ("Lookup failed: ...") and under each line of "Videos that cannot be sent yet". `Get-YouTubeLookupError`
gives it to callers. Test stand-in: `WATCH_YT_FAKE\<id>.error.txt` = what yt-dlp printed.

**Details found by hand** (`private\youtube-details\`, git-ignored): title and channel for both from YouTube's own
embed details (oEmbed): "Jonathan Hickman's Avenger's/Secret Wars: Full Story | Comics Explained" by Comics
Explained, and "Entire MCU Recapped in Chronological Order | Watch Before AVENGERS: DOOMSDAY" by OneTake.
**Upload date not confirmed** for either (no date in the embed details, a web search did not find the videos, no
date inside the files), so it is left blank, not guessed, and listed in `notConfirmed` with description and
chapters. Both videos still cannot be sent until a real upload date is known: add `"uploadDate": "YYYY-MM-DD"`
to the details file (e.g. read from the video page in a browser), or run the lookup again from another network.

**Tests:** `Test-YouTubeSaved.ps1` +17 checks (34 → 51): reasons for YouTube's two real errors, cookie advice
cut, private/removed/no internet/timeout/unknown, a stand-in yt-dlp that fails (error kept, not hidden), a yt-dlp
that cannot start, a failed lookup keeps the reason and saves nothing, and the Check report shows the reason.

**Results:** `Watch-Run-Tests.cmd`: ALL TESTS PASSED (YouTube 92, YouTubeSync 25, YouTubeSaved 51,
CollectionOrder 53, RemoveWatched 23, AppRemovals 85, WatchSafe 53, Encoder 15, LibraryTags 59, ShrinkVideo 88,
LongVideos 83, PartsEveryCase 110, LibraryTools rules 104; `logs\session26-pc-tests.log`). The first run found
that the lookup warning used `Write-Warn2`, which `Test-YouTube.ps1` (WatchYouTube.ps1 alone) does not have: now
plain `Write-Host`. (Started from PowerShell 7, the .cmd gets "Get-FileHash not recognized" in Windows PowerShell
because of the inherited module path; double-clicking it is not affected.)
`.\gradlew.bat :tool:testDebugUnitTest :tool:assembleDebug` **PASSED** (`logs\session26-build.log`). No app code
changed, so no new APK is needed. Nothing in Downloads was changed and nothing was sent to the phone.
