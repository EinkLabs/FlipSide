# FlipSide 2.1.0 — Statistics and reliability update

This update makes it easier to see what you have learned, compare review modes and keep your progress across devices.

## New features

- **Word statistics:** show any saved meaning (AI, dictionary or manual) on a flashcard and tap the word at the top. See accuracy, correct and wrong answers, review count, streak, mastery and recent answers. Swipe to change pages; tap outside to return to your card.
- **Review Comparison:** review the same word in at least two modes to compare their results side by side. Meaning Recall, Contextual Retrieval, Sentence Card and Adaptive can each have their own results. Only modes with saved answers appear in the comparison, when there is enough screen space.
- **Learning status:** see whether a word is Learned, Learning, Needs relearning, Difficult or Not reviewed. Individual word statistics show progress by review mode; Card Status shows overall progress.
- **Longer history:** see reviews, accuracy and study time over the last 90 or 365 days, in addition to the existing 7- and 30-day periods.
- **Study time sync:** share recorded study time between devices, along with review history, without adding the same time record again.
- **What's new:** an in-app guide with simple instructions and illustrations for the new features and improvements.

## Redesigned Statistics

Open the FlipSide menu and tap **Statistics**. The new design uses larger numbers, clearer text and grouped results.

- The first page shows Today and All time. Tap the Model label to switch review modes.
- Swipe left or right to open the second page. It shows overall history for all modes. Tap the period label to switch between 7/30 and 90/365 days.
- Tap **LEARNING ANALYSIS** on the second page to open the redesigned **Card Status**. Tap a category to see its words, then tap a word for its details. Lists show correct answers out of total reviews and an accuracy bar. Words without reviews show N/A instead of 0%.
- Tap **Today's schedule** on the first page to see cards due now, overdue and due later today, including exact review times when available.
- Review Calendar has clearer numbers and labels, with Week, Month and Year views. Tap a date for its details. Closing the date details keeps the calendar open.
- Individual word statistics and their comparison panel now fit inside framed cards and center on the screen in plain mode. Page dots and circular swipe navigation make it easier to move between results.

## Bug fixes and reliability

- Fixed Statistics filters affecting overall history on other pages.
- Improved recovery of saved reviews and study dates that could be missing from Statistics or Calendar. Older records can be restored only when reliable information is available; estimated and unlinked records are shown separately from confirmed reviews.
- Improved review counting across devices, including answers recorded at the same time. New review IDs help prevent duplicate counts and match undone reviews to the correct answer.
- Added checks to confirm saved answers before moving on, reducing the risk of lost or repeated reviews. Improved Undo and recovery of incomplete statistics updates. The review scheduling rules are unchanged.
- Improved recovery of completed CRAM cards after sync, when the saved history supports it.
- Improved cloud sync checks, including Dropbox error handling for review history. A failed Statistics transfer is now reported if its history or study time cannot be checked or saved.
- Added safeguards against invisible flashcards and repeated opening attempts, including when a Bookshelf notification appears. Removed an old global screen-refresh override that could interfere with KOReader and other plugins.
- Reduced unnecessary screen-refresh requests when entering or leaving Card Status lists and their empty-category messages. Improved fixed positions for CRAM, Advance Today and Review Calendar pop-ups.

## Updating

1. Close KOReader and back up your settings and databases.
2. Download the installation ZIP and replace only `flipside.koplugin/` in your KOReader plugins folder. Do not delete your settings or databases.
3. Restart KOReader and check your cards and saved meanings. Update both devices to the same version before syncing.

To sync Statistics only, open **Setup → Sync → Sync settings → Statistics**. Choose the same cloud folder on both devices, then use **Sync now** on the first device, the second device, and the first again. Check the result on each device. Sync is not a backup.

## Validation status

Based on the Stage 4.5.97 candidate. Host simulations and static Lua checks have been performed during development. Real Kindle and Android rendering, the Bookshelf interaction and live cloud sync still need final device verification. Native LuaJIT and the full historical regression suite were not available. For this reason, this package is prepared as a release candidate; it is not a guarantee that all device-specific problems are solved.

---

# Earlier development and release history

# FlipSide 2.0.0 — release notes

A major update from 1.0.1, centered on AI-assisted vocabulary learning and a redesigned e-ink interface.

## Highlights
- Optional AI Define while reading, individual card generation, Auto AI Define and Batch AI Define; Quick, General, Contextual and Mixed modes.
- CEFR controls, definition and translation languages, examples, word details, configurable provider profiles, model discovery and optional ChatGPT Subscription integration (Kindle device login is experimental).
- Redesigned floating menu and Setup; independent interface/card font sizes, adjustable menu dimensions, white/gray backgrounds, improved framed layouts, pagination and gesture navigation.
- More precise dictionary selection handles, saved-meaning management and dictionary references for AI.

## Reliability
- Explicit flashcard deletion records, safer restoration, database validation and retained pre-sync backups.
- CRAM and calendar recovery safeguards, Undo/reset handling, conflict protection and coherent review data during merge.
- Improved handling of failed authentication renewal, AI subprocesses, cancelled timers, popup lifecycles and suspend/resume callbacks.
- Android `.nomedia` support, updated confirmation dialog typography and review counter visibility.

## Updating
Back up your settings and databases. Replace only `flipside.koplugin/`, use the same release on both devices and verify local data before syncing. Older clients may not recognize explicit deletion records; ambiguous conflicts can be blocked. Sync does not replace a backup.

## Validation status
The Stage 9 development host run reported 174/174 historical regression scripts and 173/173 targeted checks passing. The user subsequently reported passing the short Kindle/Android physical checklist, including Koofr synchronization. The later Delete ALL dialog change passed 48 simulated scenarios, and the maintainer subsequently confirmed its visual correction on the device. GitHub Actions and native LuaJIT validation are not part of the recorded acceptance. These results are not a guarantee of compatibility with every device or AI provider.

## Stage 4.5.26 — Schedule Grid Fix (development)
Today's review times now uses the requested two rows of three metrics (Review overview / By time of day). The previous grid estimated glyph heights from point sizes and could silently fall back to the old list with DPI-scaled fonts. Measure actual glyphs before allocating fixed rows; both schedule entry points use the grid. The Statistics parent envelope and dismissal callback are retained; exact future review times remain accessible on detail pages. An exceptionally small envelope that cannot fit even the minimum font still uses the complete list rather than clipping. Host widget-double tests reproduce the previous DPI fallback and cover the corrected grid, both entry points, detail pages, and dismissal. Native rendering still requires physical verification.

## Stage 4.5.27 — Schedule Grid Proportions (development)
Correct elongated tiles, nearly absent section gaps, native text padding and weak numeric emphasis against the approved reference. Fixed Statistics dimensions, actual values, schedule details and dismissal retained. Host geometry checks reject Stage 4.5.26 and pass the updated renderer; physical confirmation pending.

## Stage 4.5.28 — Statistics Typography (development)
Increase schedule text and number sizes where measured glyph widths and heights permit. Fit numeric, primary label, secondary label and header widths independently. Keep heading-to-tile gaps at about 1.6% of the inner width, without stretching gaps to fill the parent. Statistics and its audit text use the shared live FlipSide typography resolver, retaining explicit metric sizes and bold values. Fixed envelope, exact schedule details and return navigation are unchanged. Host layout and live-setting doubles pass; native device rendering remains unverified. The standalone historical review integration test fails at line 25 on both the previous package and this package.

## Stage 4.5.29 — Compact Schedule Typography (development)
Remove the artificial title and footer whitespace in Today's review times. Use the Statistics nominal UI font size and its +30% bold numeric role, with measured fitting for smaller screens and long labels. Keep the Statistics width and vertical center; the schedule now uses the measured compact height, shared with its exact-time detail pages. Ordinary fixed submenus retain their existing dimensions. The updated host regression rejects Stage 4.5.28's oversized title and passes the seven screen/font configurations, detail pagination, and close return. Physical rendering remains pending. The standalone historical review integration test remains failing.

## Stage 4.5.30 — Learning Status Grid (development)
Replace the Learning analysis list with the compact schedule-style grid. Remove the redundant Review accuracy and Review calendar rows from this menu only; both existing features remain available through their existing independent entry points. Use CARD STATUS as the heading, LEARNING PROGRESS for Learned and Learning, and REVIEW STATUS for Needs relearning, Difficult and Not reviewed. Preserve category drill-down, live counter updates, shared typography, compact geometry and explicit dismissal back to Statistics. No data or scheduling changes. Native rendering and touch delivery require physical verification.

## Stage 4.5.31 — Learning Grid Route Fix (development)
Forward the existing learning_grid option through minimalMenu to the standard menu. Previously the option was mistakenly passed in the schedule entry point, and the dashboard regression double bypassed the real adapter. Retain the approved two-row five-category layout and all category actions. No changes to scheduling, statistics aggregation, sync, or stored data.

## Stage 4.5.32 — Learning Progress Lists (development)
Restyle the five Card Status word lists with a centered category name, gray count band, rounded word rows, bold correct/total, proportional monochrome accuracy bars and circular swipe pagination with a bounded dot window. Retain all original word actions and selection, and close only the current list to reveal its existing Card Status parent. Quick deletion and data remain unchanged. Host tests cover all five categories at four screen/font configurations and a 400-word list; native rendering remains pending.

## Stage 4.5.33 — Learning Page Navigation (development)
Replace every Card Status word-list dot footer with four navigation arrows and a single-line gray page counter. The counter opens a native numeric input dialog to jump to an integer page within the current list. First/previous and next/last arrows stop at their respective boundaries, while existing circular swipes continue to wrap. Cancel leaves the list and its page intact; closing the list still returns to Card Status. Other menus and data are unchanged. Host widget-double tests cover 10,000 cards / 1,250 pages, all five categories, invalid input, direct jumps, cancellation and refresh clamping; native keyboard and touch behavior still require device confirmation.

## Stage 4.5.34 — Word Details Navigation Fix (development)
A tap on any word in a Card Status category now presents the existing word-detail ButtonDialog as a modal child explicitly owned by the current list. Previously the native nonmodal dialog could be inserted below the retained modal category/dashboard, causing the overlap and delayed reveal seen on Android. Closing the detail (Close or outside) returns to the same category page; the nested word Review accuracy dialog is explicitly owned by the detail. Existing text, actions, data and other popups are unchanged. A stack-order model exercising the actual category tap, dialog factory and ownership policy rejects Stage 4.5.33 and passes the fix for all five categories. Real-device validation pending.

## Stage 4.5.43 — Compact Word Statistics (development)
Tap only the headword in the saved AI meaning popup during flashcard review to inspect its existing learning record in a same-size, pinned overlay. The three-column dashboard contains Accuracy, Correct/Wrong/Reviews, Streak/Mastery, last review and recent answers, and Review accuracy. It has no Reset reviews or Delete word actions. Tapping outside returns to the same meaning, and tapping other header/body controls retains their former behavior. In unusually short cards a measured textual presentation retains the data without escaping the rectangle. The original Learning Analysis details and all review, sync and database behavior are unchanged. Host simulated geometry/gesture tests pass; physical and native runtime validation pending.

## Stage 4.5.44 — Expanded Compact Word Statistics (development)
Only the AI flashcard headword's compact statistics overlay changes. Remove the repeated word title and Review accuracy button (including the short-card text fallback). Use a single gray split header with the actual current review presentation and learning status. Reallocate the released height to the larger circular gauge, three count rows, Streak/Mastery and recent results. Preserve the measured parent rectangle, configured font family, safe circular text spacing, word-only touch target and scoped outside dismissal. Known models replay their visible merged events only, using the existing record rules without mutating the aggregate record or SRS; old unidentified events are not attributed to a known model. Original/Off retains an explicitly labeled All models aggregate. The full Learning Analysis dashboard and its actions remain unchanged. In very short cards the existing measured textual fallback remains; if no safe fit is possible, the overlay is not shown. Device rendering is pending.

## Stage 4.5.45 — Compact Statistics Readable Labels (development)
Increase Correct, Wrong, Reviews, Streak, Mastery and Last review in the flashcard-only compact dashboard, with a 45% higher nominal label role and independent painted-ink fitting in each existing cell. Reclaim unused space before the recent-answer chips without moving their center. Accuracy uses its own larger caption limit, preserving the existing 13%-diameter ink gap, normal font weight, percentage dominance and circular safety margin. No change to the ring diameter policy, parent rectangle, data, model filters, controls or full Learning Analysis dashboard. In the 727x1536 host double with a 640x302 card and two correct answers, ordinary captions and date grow from 15 to 22, Accuracy from 15 to 18, while the percentage remains at 20 and the ring at 166 pixels. Physical typography depends on the device/font and requires validation.
