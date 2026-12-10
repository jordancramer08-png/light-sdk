# Phone test checklist

Things to check on the phone after installing. One section per phase of the Marvel study build
(`docs/MARVEL_APP_STUDY.md`, section E).

## Phase 2 - Gestures

1. In Panels mode, tap the right edge and the left edge, including at the very top of the screen. They should step forward and back.
2. Tap the middle: the overlay opens. Tap the middle again: it closes. With it open, tap an edge: it closes and turns.
3. Long press anywhere: the overlay opens and nothing else happens.
4. Swipe left and swipe right in Panels mode, then in Full page mode. Swiping up or down should do nothing.
5. In Full page mode, double-tap a panel in the middle of a page. You should get "Panels on" and land on that panel, not the first one. Double-tap again: you should get "Panels off" and the whole page.
6. In Full page mode, pinch to zoom in. Dragging should move the page, not turn it, and the edge taps should do nothing. Pinch back to normal size and swipes should turn pages again.
7. On a wide two-page spread in Full page mode, dragging should slide it and tapping the edges should turn the page.
8. In a right-to-left series, the right edge should go back, the left edge forward, and swiping right should go forward.
9. Double-tap, then press back straight away: the message should not stay over the folder list.

## Phase 3 - Overlay redesign

1. Open a comic in the middle of a folder and tap the middle of the page. The overlay should be a thin bar at the top (back arrow, the comic's name, the word PANELS or FULL PAGE, and the ⋯ button) and a bar at the bottom (the page slider, then a rewind button, "12 / 30" style page text, and a fast-forward button). The page between the bars should not move.
2. The comic's name should fit on one line; a long name should end in "…" and not push the buttons off the screen.
3. Tap the word PANELS: it should change to FULL PAGE and the page behind should show whole. Tap FULL PAGE: it should change back to PANELS and zoom to the page's first panel.
4. Drag the slider: the page text should follow your finger ("5 / 30", "6 / 30" …), and the page should open once you stop.
5. Tap the fast-forward button: the next comic in the folder should open. Press back: you should be in the folder, not in the comic you left.
6. Open a comic again and tap the rewind button: the comic before it should open.
7. On the first comic of a folder there should be no rewind button, and on the last comic no fast-forward button. A comic that is the only one in its folder should show neither.
8. If a folder has a note (.txt) next to a comic, the rewind or fast-forward button should open the note.
9. Tap ⋯: the "Comic Settings" screen should open with a back arrow at the top, and ADD TO LIST and DETAILS at the bottom.
10. Check that every setting is there, in both reading modes: Panels on this page, Two-page spread, Direction, Spreads, Rotate spreads (Full page), Panel margin, Clean up scans, Group small panels, Hide rest of page, Show whole page first, Show whole page last, Crop margins, Auto-advance. There should be no Panel transition row.
11. Change Panel margin and Hide rest of page, then press back. The comic should show the change straight away, on the same page and panel you were on.
12. Close the comic, open it again, and open ⋯: the settings you changed should still be set.
13. In Comic Settings, tap ADD TO LIST, switch a list on, and go back twice: you should be on the comic. The comic should be in that list in the Library.
14. In Comic Settings, tap DETAILS, then go back twice: you should be on the comic.
15. Try Remove from phone on a comic you can send again: from Comic Settings, DETAILS, REMOVE FROM PHONE, REMOVE. You should land on the folder (or list) without that comic, not on the comic.
16. Moving from panel to panel should still be an instant jump.
17. Try a Light, Sepia and Night theme: both overlay bars and the settings screen should use the theme's colors and be easy to read.
