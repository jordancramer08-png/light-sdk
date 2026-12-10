# Marvel Comics app study (for the Reader's Comics section)

Study only, 2026-12-10. No app code was changed. The app studied is `com.webtoon.marvelcomics`
("Marvel Comics"), on Jordan's Light Phone III (1080 × 1240, 480 dpi, so 1 dp = 3 px and one
Light grid unit = 40 px either way). Screenshots, screen dumps and a screen recording are in
`docs/marvel-app-study/` (git-ignored; file names are given below in `[brackets]`).

**What we copy and what we don't.** We copy only the layout, the behaviour and the feel. We
don't copy Marvel's logos, icons, artwork, fonts, wording or code. Anything we build uses the
Reader's own assets, the Light SDK components and the theme colors. The Light Phone rules
still apply: a 1080 × 1240 screen, and color is never the only way something is shown.

**Limits of this study. Read these first.**
- **Animations can't be measured on this phone.** LightOS sets all three Android animation
  scales to 0 (`animator_duration_scale`, `transition_animation_scale` and
  `window_animation_scale` all read `0.0`). The screen recording shows that every panel move
  in the Marvel app is an instant jump: the picture changes within one frame (16 ms). Marvel's
  intended slide can't be timed without changing a phone setting, which this study wasn't
  allowed to do. The same setting probably affects our Reader too (see C3).
- **The app's license check.** Every 1–2 minutes the app shows "Something went wrong. Check
  that Google Play is enabled…" (its Play license check fails because LightOS has no Google
  Play) and closes when dismissed. A Play Store crash notice also appears on every launch. So
  the app can't be used for long at a stretch on this phone, and some later observations
  depended on reopening it.
- **Not tested:** pinch to zoom (adb can only send one finger), two-page spreads (the issue
  read had none), landscape reading, Previous / Next issue (they might stream or download),
  and anything that needs typing, signing in or a purchase. The issue read was *New Avengers
  (2013) #33* (34 pages), which was already downloaded.

---

## A. Screens

The app has a dark look throughout. Measured colors:

| Use | Hex | Where |
|---|---|---|
| Page background | `#000000` | every screen |
| Bars, cards, sheets | `#151515`–`#171717` | tab bar, reader bars, category cards, bottom sheets |
| Raised controls | `#3C3C3C` | search field, toast, "Coming Soon" pill, progress track |
| Main text | `#FFFFFF` | titles, selected tab |
| Secondary text | `#8C8C8C` | dates, issue numbers, "Edit", "Clear all" |
| Unselected tab / icon | `#A6A6A6` | bottom-tab labels and icons |
| Disabled icon | `#484848` | greyed "Next issue" arrow, sheet grab handle |
| Hairline | `#1A1A1A` / `#262626` | dividers, chip outlines |
| Accent (controls) | `#3755FF` (strong blue) | switches on, the current page in the page grid, the floating "Start Reading" pill |
| Accent (links / section heads) | `#5C74FF` (lighter blue) | "from AVENGERS", "Full Series", "Interior" |
| Badge | blue-to-purple gradient | "Last Week" / "New This Week" tag on covers |

Type is one plain grotesque sans throughout, in about four sizes (heights are the text's
bounding box on screen):
- **Top-bar title**, bold: about 65 px tall (~22 sp), e.g. "#33".
- **Section heading**, bold: about 58 px (~20 sp), e.g. "Continue Reading".
- **Row title**, regular, UPPER CASE series names: about 50 px (~17 sp).
- **Secondary**: about 43 px (~14 sp). **Tab labels**: about 36 px (~12 sp).

Side margins are 48 px (1.2 grid units) everywhere. Corners are rounded: about 24 px on cards
and the hero picture, about 8 px on covers, and fully round on pills and chips.

### A1. Bottom tab bar (every top-level screen)
A 144 px tall (3.6 units) bar in `#151515` with four tabs: Home, Explore, Library, Account. Each
tab is an outline icon over a label. The tab you're on has a filled icon and a white label;
the others are `#A6A6A6`. So the current tab is shown by the icon's shape as well as its tone.

### A2. Home `[02-home, 04-home-portrait, 05-home-p1…p8]`
- The app's logo is at the top left (not scrolled away at first). Below it is a large
  **hero** card (984 × 952 px, rounded) showing a featured issue's art. The art fades to dark
  at the bottom behind an outlined "ISSUE" tag, the title and issue, and a one-line tagline in
  caps. Under that are two pill buttons side by side: **Read Now** (white fill, black text)
  and **+ Save** (outlined). The featured issue changes from launch to launch.
- Then come **horizontal carousels**, each with a bold heading: Continue Reading, Pull List
  Update, Because You Read …, themed lists, Infinity Comics, Latest Comics, Where to Start.
  Each item is a 312 px wide card (3 per screen plus a sliver of the 4th, with 24 px gaps): a
  cover (rounded, about 2:3), an optional gradient badge ("Last Week"), then the SERIES (YEAR)
  title in caps, "#11" and the date in gray.
- **Continue Reading** cards have a thin progress bar under the cover (white on `#3C3C3C`,
  about 10 px tall) showing how far into the issue you are.
- A **series** card shows its cover with the edge of a second cover peeking out above it (a
  "stack"), then the title, the years ("2024 – Present"), and "72 Issues" or "from X-MEN" in
  the link blue.
- Navigation: tapping a cover opens that issue's details (A5) or the series (A6). Read Now
  opens the reader.

### A3. Explore and search `[06-explore, 07-search-results]`
- A rounded search field (`#3C3C3C`, 108 px tall) with a magnifier icon and the placeholder
  "Search comics, characters, creators…".
- **Recent Searches**: outlined pill chips, each with an ×. "Clear all" sits at the right in
  gray.
- **Categories**: a 2 × 2 grid of `#171717` cards (480 × 258 px) titled Series, Issues,
  Characters and Creators, each with a tilted art thumbnail at the bottom-right corner.
- **Search results** (from tapping a recent search): a tab strip (All, Series, Issues,
  Characters, Creators; the current tab white and underlined, the others gray), then a
  section per kind ("Series ›") holding a carousel of cover cards.

### A4. Library `[08-library, 09-downloads*, 15-library-recent, 26-library-following, 27-library-saved]`
- **Top tabs**, scrolling sideways: Recent, Following, Saved, Downloads, Redeemed. The current
  tab is white with a 6 px white underline; the others are gray. A hairline runs under the
  strip.
- **Filter chips** under some tabs: SERIES / ISSUES / READING GUIDES (Saved) and SERIES /
  CREATORS (Following). The chosen chip is light gray with black text; the others are dark
  with gray text.
- A **sort row** ("⇅ Recently downloaded", "⇅ Recently saved") and, on Saved, a grid / list
  switch icon. Then a count ("57 Issues", "7 Series") with **Edit** at the right.
- **List rows** are big. Each holds a 288 × 432 px cover (7.2 × 10.8 grid units) and, beside
  it, the TITLE (YEAR) in caps, "#13", the date, then on Downloads "⬇ 11.1 MB" and "Available
  until Dec 30, 2026", and on Saved "1 Remaining · 12 Issues". Recent rows have a ⋮ menu at the
  right. A row is about 468 px tall (11.7 units), so 2⅓ rows fit on screen.
- Tapping a downloaded issue **opens the reader straight away** (no details page).

### A5. Issue details `[21-issue-details-carousel, 21b-issue-details, 22-issue-details-scroll1…4]`
- Top bar: back ‹, then the issue title (bold, ellipsized, which only appears once you
  scroll), then ⋮.
- A **cover carousel**: the current issue's cover is centered and large (479 × 719 px), with
  the neighbouring issues' covers cut off at each side. Swiping moves to the previous or next
  issue of the series. An issue not out yet has its cover dimmed with "In 15 days" over it.
- Centered under it: the title in bold caps (2 lines), the date, then the synopsis in gray (3
  lines) with a white "more".
- A full-width **primary pill** button (`#3C3C3C`; "Coming Soon" for a future issue,
  otherwise Read). Under it, three **icon actions** each with a label: Mark Read, Download,
  Save. Unavailable actions are dimmed.
- **Tabs**: Details / Readers Also Like. Details lists: "Full Series" (link blue), a card with
  the series cover, name, years and a ›; "Interior" credits (a gray label such as "Writer"
  above a white value in caps such as "TOM WALTZ": Writer, Penciler, Colorist, Letterer,
  Editor); "Cover" credits; then "Info": Series (tappable), Pages ("31 Pages"), Published,
  Format ("Print").

### A6. Series page `[23-series, 23-series-scroll1, 23-series-scroll2, 24-issue-row-menu]`
- Top bar: back, then the series title once you scroll, then ⋮. A large stacked cover
  (469 × 700 px) is centered. Under it: the SERIES NAME (bold caps, about 80 px tall), "2026 –
  Present · 4 Issues", and the synopsis with "more".
- A **Start Reading** pill button, then Follow and Save as icon actions.
- Tabs: All Issues / Readers Also Like. Then a sort row ("⇅ Newest") and **issue rows**: a
  219 × 329 px cover, "#4", "Available Jan 8, 2027" or the date, and a ⋮ that opens a bottom
  sheet with Save to Library, Mark as read and View Issue Details.
- Once the main button has scrolled away, a **floating blue "Start Reading" pill** stays near
  the bottom of the screen.

### A7. Account `[25-account*]`
The profile at the top, then grouped `#171717` cards with section titles in gray: account
management, Notifications (switches), Data & Storage ("Always Ask Before Downloading" switch,
"Clear Temporary Data 159.4 MB"), Customer Care, Legal, App Version, Sign Out, Delete Account.
**There are no reading settings here.** All reading settings live in the reader (B6).

### A8. Bottom sheets and toasts `[12-reader-moreoptions, 19-page-grid, 24-issue-row-menu, 33-smartpanel-help, taps/d01-doubletap]`
- **Sheets** slide up from the bottom in `#171717`, with about 60 px rounded top corners and a
  gray grab handle (186 × 12 px, `#484848`). The screen behind is dimmed to about 35%. Rows are
  138 px tall: an optional icon, a label, and a control at the right. Tapping the dimmed area
  closes the sheet.
- **Switches** are pill tracks with a white knob: `#3755FF` when on, `#3A3A3A` when off. The
  knob's side (right = on, left = off) shows the state as well as the color.
- **Toast**: a `#3C3C3C` rounded box (984 × 144 px) just above the bottom of the screen with
  one line of white text ("Smart panel off"). It disappears by itself after about 2 seconds.

---

## B. Panel-by-panel reading: the full spec

The app calls it **Smart Panel** ("Read panel by panel, zoomed in for easier text."). The
reader's accessibility label reads "Panel Mode active" / "Enable Panel Mode". Its opposite is
the plain full-page view.

### B1. Opening an issue
- It opens on the cover, fitted whole to the screen: a 807 × 1240 page centered with black at
  both sides `[10-reader-opens-on-cover]`. No bars are shown: the reader is full screen and
  black.
- In this study it reopened on page 1 each time. That may be because the app was closed by the
  license check every time (progress may not have synced), so "where it reopens" is
  unconfirmed.

### B2. Tap and swipe zones (both modes, measured)
| Where | Does |
|---|---|
| Left edge, x < about 230–270 px (**left ~22–25%**) | back: previous view (Smart Panel) or previous page (full page) |
| Middle, from about 25% to about 65–80% of the width | **shows or hides the overlay** |
| Right edge, x ≥ 880 px (**right ~20–25%**; the exact edge is somewhere between 700 and 880) | forward: next view or next page |
| Swipe left / right | next / previous view (same as the taps) |
| Swipe up / down | nothing |
| Double-tap (anywhere) | **switches Smart Panel off/on** (B5) |
| Long press | shows the overlay (like a middle tap) |
| Pinch | not testable with adb |

The tap zones don't depend on height: a tap anywhere down the left edge goes back. When the
overlay is showing, a left or right tap still turns and also hides it.

### B3. How each view is framed (measured on 5 pages)
- **Each view is fitted to the whole screen, with no margin.** Wide views fill the width
  exactly (1080 px; heights seen: 392, 472, 546, 650, 960 px). Tall views fill the height
  (1238–1240 px; widths seen: 884, 675 px). Each is centered.
- **Everything outside the view is pure black** (`#000000`). The neighbouring panels are
  hidden, not dimmed: you only ever see the one view `[rec1-sheet, sheet-q, sheet-r*]`.
- Zoom: the full page is drawn 747 px wide. A full-width panel view is about **1.45×** that,
  and the close-up views about **2.5–3×**.
- **Views are not just panels.** They look hand-made (Marvel's guided view), not detected:
  - A big panel can get a **close-up after the whole panel**, e.g. the whole 3-figure panel,
    then a tall view of one figure and their balloon `[sheet-q]`. Another panel got a
    close-up of a speaker and balloon **before** its whole view `[sheet-r: r06 → r07]`.
  - A **tall panel** is read as two views, top then bottom, each filling the height `[sheet-r3:
    r18, r19]`.
  - A **page with no panels** (a character roster on black) is split into its **content
    groups**, each fitted to the screen: group 1, group 2, the bottom row `[sheet-r2]`.
  - A **title and credits page** gets two views: the title art, then the credits block, then
    the whole page `[sheet-r3]`.
  - The **cover** is one view: the whole page.
- Page 2 had 9 views for 6 panels; page 3 (no panels) had 3 views plus the whole page.

### B4. Ends and starts of pages
- **"Show full page last" (On by default):** after a page's last view, the next tap shows the
  **whole page**, fitted (747 × 1211 here). It **stays until you tap**: there's no timed pause
  and nothing advances by itself. The tap after that opens the next page's first view `[r10]`.
- **"Show full page first" (Off by default):** when on, each page is shown whole before its
  first view (described by the setting; not switched on in this study).
- **Going back** from a page's first view shows the **previous page whole** (its "full page
  last" step), not its last panel `[p06-back]`. Going back again steps through its views in
  reverse.
- Between pages nothing else appears: no page number, no ad, no interstitial.

### B5. Switching modes
- **Double-tap** switches Smart Panel off: the same page appears whole, with the toast "Smart
  panel off". Double-tap again switches it on with "Smart panel on", and it goes to **the view
  under your finger** (double-tapping the middle panel of page 2 opened panel 3, not panel 1)
  `[taps/d01-doubletap, taps/d02-doubletap-again]`.
- The overlay's mode button (a framed-rectangle icon in the top bar) does the same, and so
  does the Smart Panel switch in the ⋮ sheet.
- The mode is remembered: reopening the issue started in the mode used last (seen with the same
  issue only).

### B6. The overlay (shown by a middle tap) `[11-reader-overlay, 18-fullpage-overlay, 31-fullpage-overlay-page1]`
- It **floats over the page**; the page doesn't move or resize. There's no fade on this phone
  (animations are off).
- **Top bar** (138 px, `#171717`): back ‹ on the left; the issue number "#33" bold in the
  middle; at the right, the **mode button** and **⋮** (settings).
- **Bottom bar in Smart Panel mode** (144 px): only ◀ Previous issue and ▶ Next issue at the
  right (Next is `#484848` when unavailable). **There's no page slider and no page number in
  Smart Panel mode.**
- **Bottom bar in full-page mode** (210 px): a **page slider** across the whole width (a
  `#222222` track, white played part, 48 px white knob); under it a **grid button** and "2 /
  34" at the left, and ◀ ▶ issue buttons at the right.
- **⋮ sheet** (A8): **Smart Panel** (switch, with a ⓘ that shows a tooltip), **Show full page
  first** (switch, Off) and **Show full page last** (switch, On). **That's all.** There's no
  brightness, reading direction, rotation lock, margin or transition setting.
- **Grid button → "All Pages" sheet** `[19-page-grid, 19b-page-grid-end]`: a bold centered
  title and a 3-column grid of page thumbnails (312 × 468 px, rounded). Each has a strip along
  its bottom with the page number: dark for other pages, `#3755FF` for the current page. (The
  current page is shown only by color there; ours must add a label or a mark.) Tapping one
  jumps to that page.

### B7. End of the issue `[32-end-card, taps/e09-fwd]`
- After the last page's last view and its full page, a tap forward shows an **end card**: the
  overlay's bars (back, "#33", ◀ ▶ issue buttons) around a plain black area that holds the
  SERIES (YEAR) title, "#33" and the date (gray), with a hairline under them. Nothing else
  loaded offline.
- A tap back returns to the last page, shown whole.

### B8. Full-page mode
- The page is fitted whole and centered on black (747 × 1211 or 807 × 1240 here). Left and
  right taps turn pages and the middle shows the overlay, as in B2. Swipes turn pages too.
  Double-tap switches to Smart Panel (B5). Pinch zoom wasn't testable.

### B9. Animation
On this phone every move is **instant**: the screen recording shows each change completed
within one frame (16 ms), because the system's animation scales are 0. Whatever slide or fade
Marvel designed, Jordan never sees it.

---

## C. Everything else the app does

1. **Continue Reading everywhere**: a Home carousel with a progress bar under each cover.
   The Library's Recent tab lists series by when you last read them.
2. **Big covers everywhere**: list covers are 7.2 × 10.8 grid units (ours are 3.6 × 5.4).
3. **Series as the main unit**: series cards show stacked covers, "N Issues" and
   "1 Remaining"; the series page has one big Start Reading button that knows where you are.
4. **Issue details** before reading (when not downloaded): a cover carousel to move between
   neighbouring issues, credits by role, page count, and Mark Read / Save.
5. **Download info**: file size and an expiry date (licensing; not relevant to us).
6. **Prev / Next issue** right inside the reader's overlay.
7. **Sorting** lists by recency and an Edit mode to remove items.
8. Recent searches as chips. (Search needs typing, so it isn't on our list.)
9. **The reader keeps settings to a minimum**: three switches. It's quiet: no stats, ads or
   streaks inside the reader.

**C3. A related finding about our Reader.** Because LightOS sets `animator_duration_scale` to
0, Compose's `Animatable` (which ComicScreen uses for Panel transition) very probably finishes
instantly on Jordan's phone. Compose scales animation time by that setting. If so, "Panel
transition: Smooth 250 ms" has been a jump all along, just like Marvel's. This should be
checked on the phone before building anything that relies on motion. If the slide is wanted
anyway, it could be timed directly from frame times (`withFrameNanos`), which that setting
doesn't scale. That's a choice to make on purpose, because LightOS turned animations off for
a reason.

---

## D. Gap table

"Reader today" comes from CLAUDE.md §9 / §12 and the code (`comics/ComicView.kt`: overlay =
top 15%, back = left 30%; `ComicScreen.kt`: double-tap = whole page / zoom, long press =
switch mode).

| # | Marvel app does | Reader does today | What to change | Possible with the Light SDK? | Size |
|---|---|---|---|---|---|
| 1 | Each view fills the screen with **no margin** | Panel margin Tight 1% / **Normal 3%** / Roomy 6% | Add a "None" (0%) margin and make it the default for new series | yes | small |
| 2 | Everything outside the view is **black** | The rest of the page shows around the panel | Add "Hide rest of page" (On by default): draw black over everything outside the view's box, in Panels mode only | yes (Compose drawing) | small |
| 3 | **Whole page last waits for a tap** (a setting, On by default) | After the last panel, the whole page shows for 0.7 s, then the next page opens by itself | Make the whole page a real step that waits for a tap; add a "Show whole page last" On/Off setting (Off = go straight to the next page's first panel) | yes | small |
| 4 | "Show full page first" setting (Off by default) | Only doubtful pages start whole | Add a "Show whole page first" On/Off setting | yes | small |
| 5 | **Back from a first panel shows the previous page whole** | Opens the previous page on its last panel | Follow setting #3: when it's On, back lands on the previous page whole | yes | small |
| 6 | **Middle tap = overlay**; left ~25% back, right ~25% forward | Top 15% = overlay; left 30% back; the rest forward | Three columns: left 25% back, middle 50% overlay, right 25% forward (mirrored for right to left). Keep the top 15% for the overlay too? Jordan's call | yes | small |
| 7 | **Swipe left/right = next/previous view or page** | Drag does nothing in Panels mode; in Full page it only pans a zoomed page | Horizontal swipes step views (Panels) and turn pages (Full page, when not zoomed) | yes (Compose gestures) | small |
| 8 | **Double-tap switches mode**, with a toast; switching on opens the view under the finger | Long press switches mode (no message); double-tap = whole page (Panels) or 2.5× zoom (Full page) | Double-tap switches mode, shows "Panels on" / "Full page" through `LightModalManager` (the SDK's 2-second message), and opens the panel under the finger. Long press = overlay. Full-page zoom stays on pinch | yes (`LightModalManager` exists) | small |
| 9 | Overlay: **top bar** back · issue · mode button · ⋮ | Overlay: back, title, "Page 12 of 30", slider, FULL PAGE / PANELS bar, then every setting listed | Slim top bar: back, title, a mode button (a built-in icon) and ⋮ (`LightIcons.ELLIPSES`); settings move behind ⋮ | yes (`LightTopBar`, `LightIcons`) | medium |
| 10 | Overlay bottom bar (Full page): **slider + "2 / 34" + All Pages + ◀ ▶ issue** | Slider and "Page 12 of 30" at the top; ADD TO LIST / DETAILS at the bottom | Bottom bar: slider, "12 / 30", a grid button, previous / next comic in the folder. ADD TO LIST and DETAILS move into the ⋮ screen | yes (`LightTouchableProgressBar`; `LightBottomBar` allows 5 icons, or 3 if any is text) | medium |
| 11 | **Settings are a bottom sheet** with three switches | All settings inline in the overlay, grouped This page / This series / All comics | A "Comic settings" screen (or sheet) opened by ⋮, keeping our extra settings but grouped and quieter. Switches = `TOGGLE_STATE_ON/OFF` with the word On/Off | sheet: needs a custom build (the SDK has no sheet; a full screen is the SDK way) | medium |
| 12 | **All Pages grid** (3 columns, page numbers, current one marked) | No page grid; the slider only | An "All pages" screen: 3 thumbnails per row, the page number under each, the current page marked with the accent **and** a label ("Now") or an outline | yes (`LightLazyScrollView` with uniform rows of 3) + needs small cached page thumbnails | large |
| 13 | **Close-up views of speakers and balloons** inside big panels | Divide only splits long panels; Group small panels joins small ones | A "close-ups" step in `planViews`: a wide panel with balloons far apart becomes whole-panel + one view per balloon cluster. Needs balloon finding (white rounded blobs with lettering) | yes (pure Kotlin) | large |
| 14 | **No-panel pages split into content groups** (rosters, text pages, credits) | Such pages are shown whole | Use the region detector's pieces / stray-ink blocks to make 2–4 group views on pages with no panels, then the whole page | yes (pure Kotlin) | large |
| 15 | **Prev / Next issue in the overlay** | Next in folder only on the end card | ◀ ▶ previous / next comic in the folder in the overlay's bottom bar | yes | small |
| 16 | End card: title, issue, date | End card: title, Finished, Next in folder, Auto-advance | Keep ours (it's already richer). Optionally add the date and issue from Comic Details | yes | small |
| 17 | Big covers: list rows 7.2 × 10.8 units, Home carousels | Comic rows 7 units tall with a 3.6 × 5.4 cover | A "Large covers" choice for the comics lists (a taller uniform row, about 11.5 units, with a 7 × 10.5 cover), at least for folders of comics | yes (`UniformRow` with a different height) | medium |
| 18 | Continue Reading shows a **progress bar** under the cover | "Page 12 of 30" text | Add a thin bar under the cover in the Continue reading row and comic rows, keeping the text too | yes (`LightProgressBar`) | small |
| 19 | Series page: big cover, "N issues", **Start Reading / Continue** button | Folder screen: back, name, ⋯ menu, the list | Folder header: first comic's cover, "12 comics · 3 read", and a CONTINUE (or START) bottom-bar button opening the right comic | yes (`LightBottomBar` text button) | medium |
| 20 | Issue details: large cover, credits by role, page count | Comic Details: heading, credit rows, status, file rows | Large cover at the top (as Book Details has), credits as label-over-value | yes | small |
| 21 | Issue row ⋮: Save, Mark as read, Details | Long lists, no row menu | Optional: a row action for Mark as read / Add to list | yes (`RowIconButton`) | small |
| 22 | Panel moves: instant on this phone (system animations off) | Panel transition 150 / 250 ms through `Animatable`, probably also instant on this phone (C3) | First check on the phone. Then decide: leave it instant (matches Marvel and LightOS), or time it by frame clock so the slide really shows | yes | small (check) |
| 23 | Overlay floats over the page; the page never moves | The same | — | — | — |
| 24 | Toast on mode change | None | Covered by #8 | yes | — |

Not worth copying: Explore and search (needs typing and a catalog), recommendations,
following, downloads and expiry, account. None of these apply to an offline reader.

---

## E. Proposed build phases (one per session, easiest and biggest impact first)

1. **Panel framing like Marvel**: gaps #1, #2, #3, #4, #5 (and check #22 on the phone). A
   "None" margin, black around the view, the whole page as a step that waits for a tap,
   Show whole page first / last switches. This is where most of the "feel" comes from: one
   view at a time, edge to edge, nothing else on screen. *Small to medium, all in
   `ViewPlanner` / `PanelReading` / `ComicScreen`, unit-testable.*
2. **Gestures**: gaps #6, #7, #8. Three tap columns with the middle for the overlay, swipes to
   step, double-tap to switch mode with a short message that opens the panel under the
   finger, long press for the overlay. *Small; `pageTap` tests change.*
3. **Overlay redesign**: gaps #9, #10, #11, #15. A slim top bar with a mode button and ⋮; a
   bottom bar with slider, "12 / 30", previous / next comic; settings move to their own
   screen behind ⋮. *Medium.*
4. **Library look**: gaps #17, #18, #19, #20. Large covers for comics, progress bars, a
   folder header with Continue, a larger cover on Comic Details. *Medium.*
5. **All Pages grid**: gap #12. Page thumbnails cached once per comic, a 3-column grid that
   jumps to a page. *Large (thumbnail cache, memory care on huge comics).*
6. **Smarter views**: gaps #13, #14. Close-ups for balloons in wide panels, and content
   groups for pages with no panels. Detection research with the report test, like part 6.
   *Large, and the result is less certain, because Marvel's views are made by hand.*

Each phase keeps the Reader's rules: theme colors only (the accent stands in for Marvel's
blue), SDK components, and a word, icon or position always backing up any color.
