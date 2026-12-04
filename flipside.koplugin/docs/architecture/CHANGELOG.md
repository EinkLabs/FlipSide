# Architecture migration changelog

## 2.0.0 — Release preparation
- Set plugin metadata and startup/repair log labels to 2.0.0. Refresh user documentation and record the release acceptance status. No functional, data schema, refresh or interface changes.

## Stage 8 — Distribution manifest reconciliation (candidate)
- Restore 267 previously omitted developer files (179 tests/support, 88 documentation) from the archived Adjustable Submenus Developer package in a separate developer distribution. Historical tests are restored verbatim, not assumed up to date or passing. Keep the normal distribution compact; its manifest explicitly records those omissions and their developer locations. No existing file removed in this stage.
- Correct four stale baseline mappings for previously authorized CRAM/Calendar and subscription-auth changes. Keep the immutable baselines, module registry, validators, test tools and all runtime/assets byte-identical to Stage 7. The complete historical regression and physical validation remain release gates; compact structural validation is not proof of regression coverage.

## Stage 7 — Review and individual AI timer safety (candidate)
- Protect review clock, due watcher, resume and recovery registration/cancellation; weak owner references and one-shot stale callback guards. Individual AI spinner uses discardable tickets; failed optional animation does not block close or generation. Passive sleep observer failures cannot prevent native refresh. Normal intervals, refresh modes, study logic and data formats unchanged. Host tests on extracted production functions and actual diagnostic module with simulated UI; physical acceptance pending.

## Stage 7 — AI scheduler lifecycle safety (candidate)
- Guard registration and cancellation of runner, automatic coordinator and manual handoff timers. Invalidate stale callbacks; pause the runner on scheduler failure and preserve queue state for recovery. No change to normal timing, prompts, layout or refresh. Host simulation only; physical validation pending.

## Stage 4 — CRAM and Calendar restoration safety (candidate)
- Guard CRAM against unverified missing generations or declining counters relative to the acknowledged checkpoint, allow exact card deletion evidence, recover missing local checkpoint and absent counters from intact cloud; preserve earlier pre-sync backups. Calendar records explicit day removals transactionally and keeps missing own days visible via its verified cloud cache. CRAM Undo/reset evidence not yet integrated; ambiguous legitimate reductions can block sync. Host tests only; do not use on production data.

## Individual AI result and framed progress typography
- Base Batch-Transition-Delete-Font SHA-256 c89d8508cdde37d38fc2ec0a792500ac1433f8c1bca757bda9cacfe251dd6cd8. Increase individual result footer labels using measured native glyph dimensions and row height; enlarge framed individual progress labels and controls, with fit fallback. Keep callback, palette, definition font and refresh policy unchanged. Host simulated geometry only; physical device acceptance pending.

## Setup submenu sizing
- Base Adjustable-Menu-Developer SHA-256 8050adf8a4c99191939d6a57df03eb48486713e692232a534877d18273abf05a. Extend the existing five-level sizing preference to Setup, Appearance, Meanings & AI, Library management, Sync, and the FlipSide list panels opened through the Setup factory (including scoped sync navigation). At level 5 preserve the prior measured geometry; levels 1–4 shrink width and height without changing row count, navigation, card typography, palettes or refresh policy. Native input, confirmation and external provider/cloud dialogs retain their own geometry. Host validation: 174/174 regressions, 288/288 Lua syntax, 11/11 structural gate tests, 103 registered names, module loader and declared change comparison passed. Targeted tests exercise all five Setup panels in six geometries and Setup-owned lists in four geometries, reversible sizes, original palette and reachable entries. Physical device acceptance pending.

## Main menu size
- Base user 111.zip SHA-256 70598fea4ad24467a13392d99332e7b56499e36adb1a8bbd6a7cc0feb3c8e56f. Add independent five-level size control in Setup / Appearance. Level 5 preserves original dimensions; smaller levels compact the floating main menu toward a square using existing measured fitting. Other panels, palettes and refresh unchanged. Native device acceptance pending.

## White menus — toggle-row backgrounds
- Base White-Menus-Toggle-Developer SHA-256 56f1bd8ed964c5b9455f6d8c16b3216664bdbb317eff7832271ddba4a53d256e. Apply the existing White menus preference to the decorative backgrounds of Auto add new words and Save context at paint time. Preserve active and inactive switch colors, all dimensions, callbacks and refresh policy. Native device acceptance pending.

## White menus toggle
- Base Kindle-Meaning-List-Font-Developer SHA-256 d5e372c0d895425bdd3aff31c473eabb6f50352bb7e732139e0bcb06f4ca337f. Add a persistent, default-off White menus option to Setup / Appearance. Switch only the collection/Setup/review bar fill and decorative icon bands in the main menu and Setup category panels. Preserve original toggle-row and selected-state fills, White cards, fonts, dimensions outside the new Appearance row, input, and refresh. No native device acceptance yet.

## Kindle meaning options and list typography
- Base Meaning-Card-Kindle-Font-Developer SHA-256 a6bdd11306f0ba1d2b5e421317f5be66abee17fa083c1d31d25a1ec9d26c4aa4. Increase requested local review Meaning options, Prioritize meanings and Edit meanings font by 20%, capped at 28; default 22 to 26. Reserve measured wrapped preview height at native button width and use the actual native label container; page framed lists before reducing font, preserve native callbacks, pager size and Android. No changes to stored meanings, menu geometry policy outside these lists, AI setup or refresh. Physical device acceptance pending.

## Restore framed Kindle individual AI typography
- Base Meaning-Full-Card-Tap-Developer SHA-256 60bd93bf8b4fde4a89d25801ada716a3269e5b3d9996aab5af81b2442b1cf9bc. Port only the measured row budget, localized selector widths and bounded native label font restoration from Kindle-Framed-Font-Direct. Preserve White cards palette, ordinary Default and Android behavior, and all other modules. Restore the corresponding focused layout regression assertions. Physical rendering remains unverified.

## Full meaning card tap
- Base Meaning-Header-Tap-Developer SHA-256 1a6a9abd0c045bb405c111915b36007802e1b1db08605d3ccc4ebd447c029019. Route unconsumed interior taps on saved AI meaning cards to the existing guarded disclosure action; retain gear, arrow, outside dismissal, horizontal navigation and empty-detail behavior. No geometry, colors or refresh policy changes. Host validation: 174/174 regressions (including interior taps, empty details, stale dialogs and six screen geometries), 288/288 Lua syntax, 11/11 structural tests, independent reference comparison, registry and loader passed. Native device acceptance pending.

## White Cards — conditional disclosure and semantic translation restoration
- Base White-Cards-Only-Developer SHA-256 06170bd0df77b56170f7946579fa7aae46e1f636120d463bc0439a1f147212cf. Restore only conditional AI detail disclosure and source-sensitive same-language equivalents from Semantic-Translation. Keep card background preference, native menu geometry, refresh policy, and all unrelated modules unchanged. No settings migration or provider changes. Host validation does not certify E-ink or actual model outputs.

## White cards toggle — exact Kindle AI Font Fix base
- Base: user-supplied ZIP SHA-256 f4d32ac1a0df117e6f5a6f3f3a1b813c085d4923d058742c58fd2ac0cbef6736. Add White cards: On/Off in Meaning options. Share one local preference with saved review meanings, individual and batch generation. Keep progress tracks, checkmarks, menus, refresh policy, dimensions, settings dialogs and unrelated code unchanged. Gray is default. Host validation: 174/174 existing regressions, 288/288 Lua syntax, 11 structural tests, registry and loader passed; focused mock-widget checks passed for reversible saved-meaning, individual and batch palettes and both directions of the menu callback. Physical device acceptance pending.

## Framed meaning pickers — circular swipe
- Base: Stage3-Normal-Release (SHA-256 155ef7bfdc7552daa378a4042599195ea497389f10503467b0a15398212e5f72). Remove endpoint clamping from the framed single-meaning priority picker. Both framed single-meaning pickers share the same native horizontal swipe registration and lifecycle guards; navigation wraps in both directions, with no reordering of saved definitions. One-meaning lists do not rebuild on swipe. Kindle list layout and its existing pager, Default and all other dialogs remain unchanged. Host validation: 174/174 regressions, 288/288 Lua syntax, 103 module names, 11 structural tests, static LuaJIT upvalue proxy maximum 53. Native LuaJIT and physical device validation pending.

## Hitbox audit stage 3 — normal release
- Base: Stage2-Swipe-Areas (SHA-256 81e7ffb49ad62279775aefc6f3429d629e115b356b91f51e4ef2aa0af7742053). Restore normal startup without isolation marker, remove experimental menus, retire latency and isolation modules to developer-only fixtures, remove timer instrumentation and stop installing the old opt-in stability trace at startup. Retain normal error handling, user data, settings and historical tests. Existing marker/log files are not automatically deleted; they no longer enable these startup diagnostics. No changes to gesture routing, UI rendering, templates, sync, storage formats or review algorithms. Host validation: 174/174 regression tests, 288/288 Lua syntax, 103 registry names, 11 structural tests, independent reference comparison, static LuaJIT upvalue proxy maximum 53. Native LuaJIT not available. Physical acceptance remains pending.

## Hitbox audit stage 2 — swipe routing
- Base Stage1-Full-Tap-Areas (SHA-256 8c9c4c0d79f61d6ef85771797c2b18ffecb2b510109eee1a177e6e8a03a6f648). Register swipe bounds against current screen dimensions. Completed horizontal swipes use the contact start throughout the review canvas, including header/footer margins; preserve collection switching in its existing region when multiple collections are selected. With a single collection, use ordinary browse in that region. Guard covered, suspended, busy and closing review widgets; keep native vertical, multiswipe, tap, hold, refresh and review queue semantics. Saved meanings cannot navigate while covered by a child. No native detector settings changed. Slow drags emitted as pan_release are not reclassified; device validation remains necessary.

## Hitbox audit stage 1
- Base Quantity-Hitbox-Fix (SHA-256 a7d6326199764bc688ccfb341bbb12b929fd28209f2416b8538a7f11bf469381). Expand local native tap ranges to the allocated control rows and frame interiors; retain separators, independent actions, visual geometry, callbacks and hold gestures. Extend alternate quantity cells, AI selectors/actions/language/tools lists and floating-menu toggle/collection bar margins. No swipe, sync, template or service changes. Host checks are not physical-device validation.

## Isolation Lab v2 — AI popup comparison
- Base: FlipSide-9.5.4-Isolation-Lab.zip (SHA-256 99854ff40766bbcefcbafec1fc11bba8aab1c96626430adb0b741342d5ca2c5d). User reported A/B/C fluid, D/E slow in isolated mode.
- Add a lab-only comparison submenu: current reference, normal queued selection repaint with existing alternate states, and permanent native buttons with normal queued repaint. In the permanent Batch variant the estimate and summary keep their native text widget identities. The same popup geometry and native event routing are retained; native Button feedback remains unchanged. Normal production controllers do not pass the experimental option.
- Each lab case exports its own report on close. No production data writes, generation, new background timer or global event hooks added. Host validation: 172/172 regressions, 285/285 Lua syntax, static LuaJIT proxy maximum 53 upvalues, 104 module registry names, 11 structural checks. Four experimental scenarios exercised with 100 selection changes each using test doubles; native runtime and physical response remain unverified. See ISOLATION-LAB.md for tests and limits.

## Batch selector responsiveness — physical diagnosis stage 1
- Base: FlipSide-9.5.4-Latency-Diagnostic.zip (SHA-256 2c975bbb43192e6eadeb71080f057569ac8545c2ee38c2d3f97d18a3ee7b6a09). Android trace showed repeated Batch construction and preference writes.
- Keep Batch quantity as a session draft; merge only that preference into fresh settings at generation, configuration navigation, close, suspend or FlushSettings. Generation is blocked on write failure. Abrupt termination before a lifecycle boundary may lose the latest unsaved quantity preference; existing saved meanings and queues are unchanged.
- Prebuild both visual states of the five selector cells and equal-size variants of request estimate and Generate/Add meaning summary. Repaint only four changed fields using native widgetRepaint, then request up to three bounded UI refreshes. If covered or coordinates are unsafe, queue an ordinary repaint; when text dimensions differ, rebuild the view in memory without disk I/O. Mixed and existing queue selectors stay locked.
- Extend the opt-in latency probe with batch.selector_patch, separate from selector.patch. Host tests exercise 100 rapid selections, two simulated view geometries, labels, lifecycle writes and write failures; native LuaJIT and device timings remain pending. Host regression: 170/170; syntax: 282/282; 103 module registry entries; 11 structural tests; static LuaJIT upvalue proxy max 53. No change to individual AI, templates, review, Sync, automatic AI or Batch worker.

## Selector responsiveness — stage 1 retry
- Base: FlipSide-9.5.4-Stage1-Navigation-Performance.zip (SHA-256 0c81c3f9c72793d0b417e5a4041fef4018e444efd0243c82907bb49e5bab857c). Discard the failed 450 ms debounce version.
- Individual card setup only: cache both native selected/unselected appearances for the five fixed cells at open; no constructors, relayout or disposal tasks during selection. Paint only the two changed cells using native widgetRepaint and queue one bounded ui refresh, with a safe normal-paint fallback for clipping, unknown geometry or covered dialogs. No direct screen paint while suspended.
- Persist only the final selected quantity on generation, configuration navigation, normal/native close, suspension or FlushSettings. Merge into fresh configuration, surface write failures and block generation until persistence succeeds. Abrupt process termination before a boundary can lose the last unsaved quantity preference, not saved meanings. No new background timers. Batch, Auto, reader, templates, sync and review unchanged.
- Host regression checks two geometries, 100 taps each, zero button constructors/layout resets/deferred tasks per tap, one region refresh for two cell paints, guards and both variants freed. Controller checks 100 taps without storage access, lifecycle commits, preservation of unrelated settings and failed-save retry. Native rendering, event latency and physical memory usage remain unverified.

## Navigation performance — stage 1
- Base: FlipSide-9.5.4-Kindle-Framed-Meaning-Dots.zip (SHA-256 bafa69e3aeac914a3194d580d36ca0c3da1ede3c1c2c60e47641735f5e533e15).
- On compatible ordinary-card swipes retain the native titlebar, root and answer controls; rebuild only card-dependent content. Rebuild the entire view when layout/controls change. Release retired swipe widgets on the next UI tick. Skip unchanged-face repaint after wrapping to the same card; still reset visible context or revealed answers and retain review clock semantics. No sync, design, native refresh or scheduling changes.
- Targeted host test covers four styles, wrap, 100 swipes per scenario, callback ownership, detached widget release and fallback. In the isolated mock-render comparison (initial view excluded), 100 ordinary card swipes reduced new titlebars from 100 to 0, new answer/delete buttons from 300 to 0, and explicitly released 100 retired centers. Single pending-card scenarios reduced 100 redraw requests to zero. Host regression: 168/168; syntax: 279/279; 102 module names and 11 structural tests passed. Native rendering, timing and memory measurement remain pending.

## Performance and contextual AI saved meanings sync
- Base: FlipSide-9.5.4-Kindle-Global-Font-Fit.zip (SHA-256 441374f073a67c01d4a9cdeb14ff40887d42cd4e5919fe3e61719740e19b9c29). Preserve all templates, native refresh, review scheduling and KOAssistant.
- Reuse bounded immutable circuit-frame geometry and rounded-button masks; retain identical paint commands. Update only changed quantity selection cells when safe, with original full-dialog fallback. Cache repeated context JSON decoding.
- Include contextual AI definitions in existing saved-meanings cloud sync, using a separate versioned JSON file in the configured folder. Track definitions, edits, tombstones and order; merge compatible legacy local data and retain local-only queue IDs. Reuse existing transfer worker, atomic writes and conditional-upload retry. Skip identical saved-meanings transfers.
- Host validation: 167 regression tests, 102 registry entries, loader checks and 11 structural tests passed. Simulated two-device transfers and equivalent paint commands validated. Physical Kindle/Android rendering, real cloud providers, large stores and end-to-end freeze diagnosis remain pending. Both devices should update before syncing; back up settings first.

## Framed Prioritize meanings layout
- Base: FlipSide-9.5.4-Framed-Settings-Fit.zip (SHA-256 b3ca699d62dff1fe367b69dbe6420721832c1dca5d833010e5ce86ddfb5c8cad). Use one selected meaning per page with complete text and a bounded native scroll widget for overflow, paired move and navigation controls, and paired Back/Done. Measure against the existing frame interior, preserving normal typography before reducing padding or font. Keep the Default and reading-side list, stored ordering operation, other menus, and outside dismissal unchanged. Physical Kindle/Android validation pending.

## Adaptive font for framed AI details
- Measure complete detail rows before pagination and reduce their shared font only when needed in decorated templates. Keep numbered example sentences together where possible, with sentence-boundary overflow before lossless text pagination. Preserve the configured font, header, gestures and Default behavior. Physical rendering validation pending.

## Restore normal font in framed Meaning options
- Prefer the existing Default menu font size (17) for the main Meaning options dialog; compact native row padding and spans only when needed to fit the frame. Keep the existing measured fallback for smaller interiors. Default, nested menus, dictionary, and other widgets remain unchanged.

## Restore provider pagination and bounded meaning settings
- Enable circular gesture-only pagination in API model and catalogue management lists and both ChatGPT authentication menus, including their model lists. Retain Back, selections and account configuration.
- Replace a subscription menu’s previous owned native notice before opening another notice, confirmation or login dialog; explicit ownership keeps Android notices tied to their originating menu. Consent text and login protocol unchanged.
- Measure compact Meaning options and nested lists against the existing template interior, fit the shared row font when needed, preserve the frame only for fitted dialogs, and keep the native menu without a frame when even the smallest layout cannot fit. Default and reading-side viewers retain native geometry.
- Host regressions: 161/161; real devices still require visual and gesture validation.

## Native system font for floating review menu
- Read the native TouchMenu smallinfofont face and nominal size on construction, including device DPI and UI font customization. Use one size for every control, wrap labels, preserve proportional icon bands and increase layout height when necessary. Retain the centered scroll viewport when the fixed font cannot fit the available height. The reading/card font is independent; system changes take effect on reopening the menu. Host regression verifies font increases/decreases and geometry. Physical validation pending.

## Circular gesture-only language selectors
- Use the existing language-specific widget for Individual and reader as well as Batch and Auto, for definition and translation languages. Keep the centered numeric counter, remove paging arrows, handle horizontal swipes within the panel with wrapping in both directions. Keep Back and outside dismissal, preserve settings and other menus. Host tests exercise six geometries and all pages; physical gesture validation pending.

## Gesture-only exclusive saved AI faces in all review styles
- Extend the separate front/details viewer to Default using the frameless card area rather than decorative frame margins. Remove expand/collapse chevrons and their tap targets from review AI faces only. Down reveals details, up returns to the definition; independent horizontal carousels, stored text and standalone dictionary viewer remain unchanged. Screen capacity remains finite; physical validation pending.

## Exclusive framed AI meaning faces
- Decorated templates show the complete front (definition, translation, meaning dots) or the details-only face (examples, metadata, circular detail dots), never both. Replace the framed AI scroll viewport with measured whole-front font fitting; preserve the configured font when it fits. Up opens details, down returns to front, existing arrow toggles remain available; the selected meaning survives. Default, reader and non-AI viewers remain unchanged. Extremely long content beyond the measured minimum remains a finite-screen limitation; saved data is not modified. Device validation pending.

## Independent circular carousels in framed saved meanings
- Preserve the restored Default layout. In decorated templates, keep the full saved definition and its true meaning count separate from the detail-page sequence, including long definitions that require a bounded native viewport. The lower carousel wraps in both directions, retains the selected meaning and viewport offset, and never navigates into the gray panel; a change of meaning starts its own details on page one. Keep disclosure gestures, fonts and lossless content. Simulated video regression covers Circuit, Classic and Angular; physical rendering and scrollbar interaction remain pending.

## Hide expanded template detail indicators
- Suppress white overflow-page dots only inside a measured decorative frame; retain gray meaning dots, disclosure control, underlying page navigation and frameless behavior. Test actual template interiors and overflow content accessibility. Device rendering pending.

## Expanded saved AI meaning upward collapse
- Handle north swipes originating inside the expanded AI popup (including its lower details and overflow-only pages) with the existing disclosure callback. Preserve current meaning, lateral navigation, arrows, regional repaint and outside-gesture behavior. Test six screen geometries, outside starts, compact-state no-op and native position fallback. Physical gesture validation pending.

## Expanded saved AI meaning navigation
- Keep expanded AI details open when a horizontal swipe starts in the painted gray definition frame; use the existing circular meaning order and regional refresh. Render meaning-position dots within that frame; retain white overflow-page dots and detail-area swipes for long content. A native/manual entry without AI details retains its existing viewer. Add coordinate-based regression coverage and update the deliberately superseded collapsed-state expectation. No changes to storage, generation, sync or native KOReader. Device gesture/rendering validation pending.

## Cloud sync completion overlay
- Retain the exact initiating floating menu behind the timed success or failure result, as during progress; keep modal input protection and native dismissal. No transfer, data, catalogue-refresh or general popup policy changes. Test result visibility, dismissal, failure, stale parent and sleep; hardware validation pending.

## Cloud sync responsiveness and live catalogue
- Run blocking provider file requests in a bounded subprocess for coordinated sync, keep native provider setup, local merge and persisted data on parent. Keep a modal status during the transaction. Refresh retained main menu counts after the result dialog closes; preserve uploaded baseline and reconcile saved meanings modified during upload. Native provider setup and local disk/SQL can still take time; device validation required.

## Review visual consistency and external update notices
- Retain the card frame and footer for its exact Delete card confirmation. Suppress identifiable external plugin upgrade announcements only while FlipSide review is shown, without touching external settings, callbacks or other notifications. Fit all nine main menu tiles at one common nominal Statistics font size, narrowing icon bands first; use a common fallback only if constrained. Device validation pending.

## Dynamic Model Discovery — stage 1
- Add explicit catalogue discovery adapters for 15 of 25 API providers, with strict route/header checks, bounded pagination, text capability evidence, local JSON cache and static fallback. Keep remaining providers, inference, current model selection, subscriptions, and UI untouched. Automatic updates and Faster Models integration deferred to stage 2. See MODEL-DISCOVERY-STAGE1.md for scope and limitations.

## Individual Quick — concise generation and shared recovery policy
- Individual Quick now targets Short 3–8, Standard 4–12, Extended 5–16 English words (shorter complete definitions allowed); reject and regenerate overlong definitions instead of truncating or displaying a long fallback. Keep one canonical definition, contextual meaning, requested fields, punctuation and manual Save. Align CEFR acceptance with General/Contextual: known above-level vocabulary triggers recovery and a marked advisory draft only after retry exhaustion; unknown vocabulary, missing lexicon and heuristic grammar signals are inconclusive, not hard blockers. Retain inflection recognition, semantic/fragment checks and prompt guidance. Individual multi-meaning Quick can recover after a stalled slot within a fixed maximum of requested quantity × configured attempts; preserve valid results and never fabricate missing entries. Prompt for precise lexical distinctions instead of generic category or scene paraphrase. Batch/Auto and non-Quick behavior unchanged. Tests update deliberately superseded acceptance/length policies and exercise the reported overlong B1, 3 examples, five-result recovery, plus bounded duplicate exhaustion. Real provider/device validation remains pending.

## Individual Quick stage 3 — final CEFR and mode isolation audit
- For individual Quick English A1–C1 only, reject unclassified vocabulary and unavailable local CEFR profile instead of admitting unverifiable drafts; use a conservative basic clause check for A1/A2. Retain the explicit A1 pronoun I exception (omitted by the headword profile). Reuse bounded recovery with accurate unclassified-word diagnostic. Apply the same canonical contract and strict gate to Add meaning inside the individual card editor, not reader or external saved-viewer flows. Preserve C2 as the highest level, Auto without ceiling, and non-English prompt guidance; local lexical and grammar heuristics do not certify full CEFR or context accuracy. General/Contextual and legacy Quick retain prior behavior. Compare 126 legacy/non-Quick configuration combinations and exercise A1–C2 through the host controller, partial results, missing resource and Save. Real provider and device tests remain pending.

## Individual Quick stage 2 — canonical semantic validation
- Move individual comparison into the existing definition validator, reuse material checks and reject equivalent simple predicates with reordered degree adverbs or a repeated source object. Reject exact generic placeholders. Compare the same canonical definition at candidate intake, recovery and Save. Strengthen model instructions to compare actual lexical information, preserve context and avoid scene retelling. Known above-level English vocabulary is rejected rather than admitted as an individual Quick fallback; unknown words and missing lexicon data remain inconclusive. Keep length-only fallback and all other modes unchanged. Conservative local rules do not certify general semantic equivalence, context accuracy or CEFR grammar; live provider/device validation is pending.

## Individual Quick stage 1 — canonical definition
- Use one complete definition string per individual result, with singleton-array compatibility; reject multi-alias arrays in this contract. Preserve internal commas and punctuation from ingress through preview and storage. Word-based manual length applies to individual Quick; retain existing CEFR checks, bounded recovery, dictionary evidence, explicit save and all layout code. Batch/Auto/reader legacy list contract unchanged. Stage 2 semantic validation remains separate.

## Individual AI Define — visible Quick semantic novelty
- Check the visible first gloss of each individual Quick result against earlier accepted pages, using existing conservative directional semantic comparison and bounded English lexical normalization. Changing hidden aliases must not allow a duplicate visible definition to fill another slot. Recheck held fallback candidates and the group before saving. Require distinct useful aspects of the same contextual sense in the prompt; preserve count limits, retry budget, complete stored records and CEFR advisory metadata. Keep shared Batch/Auto validators unchanged. Quantity fixtures now use genuinely distinct aspects rather than superficial synonym swaps; add screenshot-specific recovery and exhaustion assertions. Local comparisons are conservative, not a general semantic classifier; native/provider validation pending.

## Individual AI Define — Quick punctuation and incomplete gloss recovery
- Restore the final period on the representative Quick gloss shown in the compact result panel. Keep the exact saved definition and all optional fields unchanged. In individual Quick requests explicitly require a standalone complete first gloss, without splitting a phrase or sacrificing accuracy for brevity. Reject obvious incomplete English first glosses before counting a result or holding it as a length/CEFR fallback, using the existing bounded recovery. Conservative pattern checks are not a general grammar validator. Batch, Auto, length settings and other definition modes unchanged. Host regression covers the screenshot fragment, single/grouped recovery and five punctuated results; real provider/device testing pending.

## Individual AI Define — missing-meaning recovery
- Preserve the grouped first request. For individual multi-meaning generation, reset the bounded content-retry budget only when a valid meaning is added, then request missing meanings individually. Retain validated length/CEFR fallback candidates after exhaustion and continue only when actual progress is made. Suppress the individual length-only draft notice; preserve the selected length prompt, other advisories, partial counts, manual Save, navigation and Batch/Auto flows.

## Individual AI Define — enforce requested meaning count
- Freeze the individual quantity 1–5 per generation; each validated response object is one meaning, not each comma-separated Quick equivalent. Keep the representative first gloss in the compact preview and preserve the complete original stored definition, examples and length preferences. Scope arrows/dots and Save to the current run, including quantity one; cap excessive provider arrays before candidate validation, keep bounded recovery and report partial results honestly. Shared grouped-response callers retain the original strict behavior. Host regression checks all five selectors in three modes, over-delivery, partial recovery, regeneration, Save and native-widget callback fixtures. Physical device and live-provider tests pending.

## Individual AI Define — meaning-only preview and indicators
- Hide example sentences from the individual result card, preserving all original stored fields. Count returned examples per draft in a black square; use a soft gray card and native regular-weight dots for the active meaning page, with the existing nine-dot sliding window for long groups. Keep arrows, white Save and all other menus unchanged. Host tests cover count, navigation and full save; physical rendering pending.

## Individual AI Define — single-gloss navigation
- Paginate Quick glosses inside each validated draft, without altering storage or the requested generation quantity. Preserve prose commas in General and Contextual. Show one unnumbered example per preview; all original examples and advanced fields remain available in the saved draft. White Save meanings button and frame. Test the screenshot case, reversible navigation across grouped drafts, full Save and regular-weight preview. Physical rendering pending.

## Individual AI Define — compact regular-weight results
- Restrict Tools to the setup stage. Results use two borderless arrows and a white compact regular-weight definition/example preview; retain full draft fields on save and preserve draft warnings. Keep existing soft gray progress and controls. No controller, generation, saved viewer or Advanced options changes.

## Individual AI Define — progress and grouped results
- Show a static progress panel in the manual editor; count validated drafts at transport boundaries, not queued or saved cards. Retain selected quantity and all existing controls. Replace the panel with a scrollable numbered list of the current group, including available details, with explicit Save and existing navigation. No batch/auto changes. Physical device rendering pending.

## Manual AI Tools — remove duplicate translation language row
- Remove only the separate manual Translation language entry; the Translation label retains the existing language picker and its switch retains the toggle. Batch and Auto menus are unchanged. Update regression navigation to exercise the preserved shortcut. Device UI validation pending.

## Manual AI Tools — Definition settings and Generation management
- Add two existing-style submenus to the manual editor; retain all previous switches and translation shortcut. No Auto AI Define entry. Definition length and translation use existing manual preferences. Manual recovery preferences are independent of batch and auto; default behavior (up to three attempts) is unchanged. Reuse existing store preview, snapshot, backup and deletion eligibility checks; close the draft session after confirmed deletion. Preserve the footer exception and modal navigation. Device UI verification pending.

## Definition type distinction after stage 30
- Share explicit Quick phrase-list, General reusable definition, and Contextual usage-anchored instructions across generation and recovery. Keep tolerant parsing and nonblocking CEFR fallback; no new hard validation. Mode selection restores a matching draft or clears the editor while retaining earlier drafts via navigation; mismatched historical drafts are identified.
- Scope: prompts and draft handling only; live provider output remains unverified.

## Intelligent generation 27 — Strict CEFR lexical ceiling (development candidate)
- Shared manual and automatic/batch context guard rejects published English headwords above the chosen level in definitions, examples and usage notes. Exempt the target phrase itself; unknown words and inaccessible data are not confirmed violations. Existing linguistic recovery handles rejection. Exact headword evidence only, not a complete CEFR certification; morphological coverage and targeted recovery remain pending.
- Host regression found 20 changed outcomes; candidate is not approved for deployment.

## Intelligent generation 26 — Offline CEFR lexical index
- Reuse the existing attributed CEFR-J v1.5 and Octanove C1/C2 v1.0 derived lowercase ASCII single-word list. Independently fetched source blobs e89799a7f91a8ae5540e722874edf9158ef8685b and 3a0505e98c9a6ef92be32466e43de4b7f14683d0: all six group counts and FNV-1a signatures match QUICK-CEFR.md. No fabricated labels or supplemental estimates in the new index.
- Add a bounded read-only index using byte offsets into the unchanged source; one open file per batch (max 512 words), no full wordlist table, no persistent handle, no network or writes. Unknown and unavailable are distinct. Source attribution and Octanove CC BY-SA 4.0 remain in the existing word list and QUICK-CEFR.md. English headword-level evidence only, not a sense-specific, phrase, or grammar rating.
- Stage 26 provides the reference API for later strict validation. Existing advisory and prompt paths are unchanged; strict gating, morphological integration, hardware and live API validation remain pending.

## Intelligent generation 24 — Targeted diversity recovery
- On duplicate recovery, choose a bounded mode-aware focus from the latest parsed saved definitions, prioritizing topics with fewer surface cues and rotating by existing retry index. Cues do not certify absence; the model must check actual prior content and may choose another supported aspect. Quick stays short glosses. Preserve prompt budget and existing retry counts, settings, schema and recovery behavior.
- Shared manual and auto/batch paths use existing history, no persistent metadata, new lookups or additional validation requests. Non-English cues are not interpreted. Live linguistic gains and strict CEFR validation remain pending.

## Intelligent generation 23 — Semantic novelty
- Add directional coverage of bounded, fully parsed positive physical noun descriptions. Compare identical heads and explicit properties, preserve purpose wording/frequency, avoid cross-entry fact unions, and decline unknown conditions and scopes. Light-reflection wording is treated as redundant only with an explicit shiny property in this limited construction. Existing Quick and exact comparison paths remain unchanged.
- Use existing shared manual/auto/batch duplicate handling, no additional network validation, storage or dictionary lookup. Test real screenshot transcriptions and counterexamples. This is a conservative English heuristic, not general entailment; conditional Gemini definition and furnishing/decorative-item distinction remain inconclusive. CEFR strict validation and live/device tests pending.

## Intelligent generation 22 — Coverage hints
- Extract bounded English surface cues or exact Quick glosses from the same quoted prior definitions already included in additional requests. Preserve source indexes and original history. Advisory only: a topic match is not evidence of semantic equivalence, and negative/conditional claims must be interpreted using the full source text. No new rejection criteria.
- Grouped prompts maintain an internal coverage ledger across generated objects; no additional response fields, network calls, storage or dictionary lookup. Skip hints for other languages or when the prompt budget is exhausted. Live semantic accuracy and CEFR enforcement remain pending.

## Intelligent generation 21 — Diversity planning
- Add shared, mode-aware content goals for grouped and extra definitions; ask the model to compare information rather than wording, choose uncovered supported aspects and preserve all settings. Keep the existing JSON and request count. Grouped generation falls back to the existing individual path if the prompt budget cannot accommodate the plan. Extra definitions reserve room for the plan when possible.
- No new semantic enforcement, lexical CEFR database, storage, UI, provider or dictionary searches. Live output diversity remains unverified.

## Intelligent generation 19 — Data & Lifecycle Protection
- Treat exceptions and unrecognized outcomes from the commit hook as uncertain writes. Pause with the durable claim intact; use the existing receipt reconciliation on reopening instead of falsely acknowledging failure or retrying a possibly saved definition. Discard uncommitted grouped candidates and ignore late callbacks. Explicit known storage failures retain existing handling.
- Extend real-store host regression with exceptions before and after atomic replacement and queue restart. No schema, sync protocol, provider, UI or native KOReader changes. Physical suspend, real sync, abrupt power loss and live API behavior remain unverified.

## Intelligent generation 12 — Adaptive Prompt Engine
- Add concise ordered sense/grammar, learner-definition and schema checks; request an uncovered useful aspect rather than paraphrases. Reuse already cached dictionary evidence in first and additional prompts, with the existing two-entry/4 KiB bounds and room for retry guidance. Do not append evidence twice. Missing/ambiguous references remain advisory; no additional lookups or requests.
- Target duplicate and contextual retry instructions while preserving the original settings, response format and queue behavior. No UI, storage, provider, direct dictionary auto-save or generation batching changes. Live output quality and native performance remain unverified.

## Intelligent generation 11 — Mode-Specific Generation
- Preserve contextual sense in Quick and General, distinguish reusable General from specific Contextual explanations, and clarify complementary additional definitions. Reuse existing prompts, schema and settings.
- Apply existing high-confidence English guard checks to individual Quick glosses; full prose remains intact. Reuse linguistic recovery; no extra dictionary searches or requests solely for validation. Mixed invalid Quick lists are retried as a whole. CEFR guidance remains advisory; live and physical tests pending.

## Intelligent generation 08 — Dictionary-Assisted Recovery
- Append up to two bounded, ranked cached dictionary entries as quoted advisory evidence on existing first-meaning and linguistic-block retries in the shared Auto/Batch runner. Preserve the original request and constraints; no additional requests, searches, persistent data, UI or provider changes. Ignore unrelated fuzzy targets; degrade to existing recovery on missing cache or exception.
- No direct dictionary auto-save until independent contextual/field/CEFR validation exists; no new manual integration or general semantic validator yet. Physical and live-provider validation pending.

## Intelligent generation 06 — Dictionary Sense Selection
- Add bounded read-only candidate ranking for existing dictionary snapshots using English headword/regular inflection matching, optional explicit part-of-speech hints and lexical overlap with front sentence and hidden context. Retain full source entries; never certify a contextual sense or reject an entry on score alone. Preserve source order for unsupported or unknown languages when no scored evidence is available.
- No new dictionary search, prompt integration, automatic save, UI, cache or provider changes. Context ranking is a heuristic, not semantic validation; mixed entries, idioms, figurative language and non-English references need later validation. Native and live-API tests pending.

## Intelligent generation 05 — Dictionary Reference Engine
- Extract bounded, read-only lexical references from already-loaded native dictionary results on explicit AI action or Auto AI card addition. Preserve query, result headword, dictionary and available languages; never infer a validated contextual sense. Retain at most eight transient snapshots. No saved meanings, disk, new lookup, prompt changes or native UI calls.
- Expose ordered candidate names from the existing enabled dictionary list for future non-blocking lookup. Active background searches, full cache policy, sense ranking and AI-assisted recovery are deferred to subsequent stages. Native validation pending.

## Intelligent generation 04 — Configuration Lock
- Preserve original prompt preferences on every recovery attempt, including replay of legacy adaptive flags. Authorized extra adaptive attempt adjusts guidance, not CEFR, length, examples or field schema.
- Response retries never initiate model fallback; only explicit model unavailability with existing user opt-in may switch. Historical optional fallback flags are ignored at execution. Normal Faster models selection and explicit user route changes remain intact.
- Update existing consent text and host tests for the new contract. No native UI geometry, auth, storage schema, dictionary or timing changes. Physical/API validation pending.

## Intelligent generation 03 — First Meaning Protection
- First-slot missing definitions and explicit linguistic rejections use bounded content recovery with frozen preferences; no fabricated saves, model fallback or relaxed CEFR on that route. Malformed structured identities, parser exceptions and transport errors retain their existing treatment.
- Empty cards exhausted by first-slot content rejection qualify for the existing optional one-time final sweep. Journal marker preserves replay and distinguishes older skips. No dictionary lookup yet, no additional UI or permanent queue. Native validation pending.

## Stability 09.5.4 — Original ChatGPT menu and saved dictionary background
- Restore the exact Practice/Due Fix OAuth implementation and menu (before experimental OAuth account, registration, grant and diagnostic changes). No claim of fixing Free-account authorization.
- Match the numbered dictionary meaning scroller child background to its existing gray shell and rerender its initial native bitmap. No geometry, global widget overrides or refresh policy changes. Host test models the native child dropping bgcolor; physical rendering pending.

## Stability 09.5.4 — Practice/Due reopen persistence
- Retain the last verified local review mode in the current KOReader process and repair stale or missing preference files on reopen. Both boolean choices are preserved; failed explicit saves still leave the prior mode unchanged. No changes to review scheduling, layouts, database, or other features. Host test reproduces stale preference reads; the specific device failure remains unverified.

## Stability 09.5.4 — Delete card footer only
- Preserve the review footer for the exact current-card deletion confirmation, without changing its layout, center visibility, callbacks, or input barrier. Verify cancel and accept with both native close orders; unrelated dialogs retain the previous policy. Physical validation pending.

## Stability 09.5.4 — Delete ALL confirmation lifecycle
- Own the saved-meaning Delete ALL confirmation in the current session. Preserve review footer only for its exact live shield. Resolve Cancel, Back, outside or direct close by restoring Edit meanings after native close; confirmed deletion releases the shield, and storage failure restores navigation. No database, geometry, refresh policy or reader dictionary changes.
- Reproduce the stranded shield on 09.5.3 and test both AI and dictionary sources with native callback-before-close ordering. Physical device validation remains pending.

## Stability 09.5.3 — Saved meaning settings footer
- Preserve Delete card and review rating controls for the shared saved AI/dictionary Meaning options and its compact priority, font and edit-list dialogs. The exact live session shield identifies the dialog; unrelated overlays, fullscreen editors and confirmation dialogs retain previous behavior. Keep the center paint policy and modal input barrier unchanged.
- Preserve the card prompt-overlay callback when returning from a native dictionary lookup to Meaning options. No geometry, refresh mode, timing, storage, scheduling or reader dictionary changes.
- Reproduce the footer failure with the real gear callback in the 09.5.2 host fixture; verify both sources, settings transitions, native return, unrelated modal and orphan/reading scope. Physical device validation remains pending.

## Stability 09.5.2 — Dictionary selector scope and exact shell
- Preserve the review footer while the exact native/custom dictionary results selector is open, retaining the modal input barrier. Unrelated child menus still hide the controls.
- Only successfully fitted ornamental-frame dictionaries use custom pagination. Default/frameless cards delegate to the native KOReader selector, with no layout changes. Tag only the actual owned native results menu during/after its creation for background paint policy.
- Match the measured native dictionary frame rectangle (actual screen position, width and height), not the larger safe interior. Measure native ButtonDialog chrome and distribute remaining height to fixed row heights; retain native Geom refresh requests, swipe and dot navigation. Unsupported sizes fall back to native results. No new refresh modes, delays, storage or card scheduling changes.
- Regression tests enforce exact rectangle equality, footer paint and blocked input, native default dispatch, other menu suppression and result coverage. Host tests do not substitute for physical device validation.

## Stability 09.5.1 — Native dictionary results refresh contract
- Fix the two selector refresh requests on page change and close: construct a fresh native Geom from measured safe coordinates instead of submitting a plain Lua table. KOReader's refresh merge invokes openIntersectWith and combine. Keep the selector geometry, fixed pagination, frame visibility, selection handles and reading dictionary behavior unchanged.
- Strengthen the existing host test to enforce the native region contract with a pending refresh. The original 9.5 fails; the corrected version passes all 122 host regressions. Android log does not contain the fatal Lua traceback; this is a verified code defect, not confirmation of the actual device crash cause. Device validation remains pending.


## Stability 09.5 — Dictionary results and selection handles
- Fit the native result selector to the same measured card interior, center and pin its shell, paginate equally sized rows with clickable active/inactive dots and swipe navigation. Preserve native word/dictionary actions, bold current result, native close and parent cleanup. Plain cards use the measured card area; exceptionally small or unsupported layouts fall back to native geometry. Long-press on a result word closes the selector before its nested lookup.
- Associate the private selection-handle overlay with its exact owning dictionary and retain frame/footer while adjusting text. Treat the exact native lookup progress message of that dictionary as a transitional viewer, not a general menu. Result selector retains the frame but hides review controls. Input remains blocked through all overlays. No changes to reading dictionaries, AI, database, review timing or refresh waveforms. Host regressions and native device acceptance remain separate.

## Stability 09.4 — Native dictionary frame adaptation
- Use the exact screen-space safe interior already measured for saved/AI meanings, before native dictionary title/button construction and before the definition scroll widget is created. Limit whole-line text viewport and center the measured native shell; preserve prompt-only paint, card frame, eligible counter and review footer. Pin only framed card dictionary instances; nested card lookups inherit the owner. Reading dictionaries, wiki, and frameless geometry remain native. No new delay, refresh policy, storage or AI changes.
- Native layout sequence reviewed against upstream DictQuickLookup and WidgetContainer. Host model covers normal/large layout, scoped ownership, frame fit and fallback. Physical Kindle validation pending; unsupported/tiny geometry keeps the previous center suppression rather than overlap an ornamental frame.

## Stability 09.3 — Dictionary viewer footer exceptions
- Keep review controls painted only on the bare card and its primary meaning viewers (native card dictionary, saved meanings, AI Define), including the viewer backing during transitions. Child menus and other overlays still hide the footer. Preserve the existing center/frame policy, dimensions, refresh modes and touch feedback policy. Keep the modal input barrier separate so visible background buttons cannot rate or delete a card through a dictionary.
- Extend host regression for nested viewer menus, close order, sleep, wiki/reading exclusions and guarded input. Physical Kindle acceptance and automatic flash investigation remain pending.

## Stability 09.2 — Review overlay footer and touch feedback
- Derive footer suppression from the existing review visibility policy, including primary meaning windows and nested native modals. Preserve layout and inspection controls. Guard hidden review button taps before native feedback. Extend the existing Button/IconButton feedback bridge to untagged visible review overlays; preserve original behavior outside review.
- Regressions reproduce the old footer and native modal feedback failures. No changes to refresh queue/waveforms in this candidate; deferred refresh after review exit and device-level flash behavior remain unresolved. Native-device acceptance pending.

## Stability 07.5 — Review visibility across sleep
- Preserve the last painted review visibility while the native screensaver covers the window stack. Re-evaluate live popup state on wake even before study timers resume; reconcile affected center/footer using normal UI dirty regions at the existing wake callback. Preserve menu identity, geometry, review state and scheduling. No new masks, full refreshes or delays. Native Kindle/Android acceptance pending.

## Stability 07.4 — Main menu review controls
- Hide Delete card and review rating controls at their paint origin only while the owned main menu is the visible foreground. Retain layout geometry and guard hidden callbacks; restore controls when the menu closes or a different popup takes its place. Repaint the footer using ordinary UI mode, without a mask, added full refresh or timing change. Native device validation pending.

## Stability 07.3 — Main menu native geometry audit
- Perspective-corrected device photograph indicates approximately equal full-screen top and bottom margins; the Delete/answer controls consume part of the lower margin. This is not conclusive pixel-level evidence. Do not shift the panel or change unrelated controls without a confirmed geometry error.
- Extend existing opt-in stability trace to record actual visible widget geometry after paint, screen and layout sizes, intended position, margins and centering result, only on first paint or changed geometry per instance. No new refresh, delay, mask, layout, or gesture policy. Device trace required to distinguish actual displacement from visual spacing.

## Stability 07 — Review popup centering
- Statistics, Study Calendar and Batch AI Define use the same screen-center preference as the main/settings menus. Clamp the measured panel to the safe review area when needed; retain native centering fallback when it cannot fit. No changes to sizes, framed meaning/AI Define layout, masks, refresh policy or navigation.
- Extend the existing centering regression for asymmetric, fractional and oversized bounds. Device visual validation remains pending.

## Local AI persistence — KOReader native settings
- Compared the supplied KOAssistant implementation: GUI API keys and Codex session use LuaSettings in DataStorage/settings, saveSetting and immediate flush. FlipSide's old JSON and private OAuth paths were already outside the plugin; the exact device-specific failure is not established.
- Use KOReader's native LuaSettings for API configuration, absolute data-root paths where supported, verified reopen after flush, and migration of valid legacy JSON. No cloud sync, cross-plugin sharing or network requests added.
- Keep private OAuth storage first. If unavailable, the existing login consent explicitly offers a separate local LuaSettings fallback (USB/file accessible). Native fallback stays authoritative after restart/renewal; disconnect writes a non-secret tombstone to prevent reviving stale private records. Retain live sessions on write failure and permit Account to retry.
- Synthetic tests cover both account routes, migration, failed writes, plugin-folder replacement, model/renewal changes and disconnect; native-device acceptance and actual root cause remain unconfirmed.

## Review menu visibility — all foreground menus
- Use actual review-window stack for render-time suppression of word, context, counter and frame. Includes main menu, nested settings, statistics, calendar, Batch AI Define, auth and native child dialogs. Individual saved meaning and AI Define editor preserve approved frame and counter, suppressing only prompts.
- Remove legacy frame-cover and meaning-submenu white-paint layers. Keep their navigation, pinning and geometry. Ordinary UI repaint on visibility transitions; no new full refresh.
- Update prior mask-specific regression for the changed requirement; verify normal rendering restoration and nested dialogs. Device visual validation required.

## Focused dictionary fit 2 — Wider framed meaning viewer and prompt visibility
- Use measured safe frame bounds for saved meanings and the individual AI Define editor, including empty cards. Short definitions remain adaptive; framed definitions can use the entire safe width without forced multi-line wrapping.
- Suppress original word/context painting only while the owned meaning overlay is visible on a framed review card. Keep the native background, frame, counter and review controls; no added mask or full refresh. Restore the prompt on close.
- Host regression suite: 121 passed, 0 unexpected failures, including 32 framed AI editor geometry checks and scoped prompt lifecycle. Native device visual acceptance remains pending.

## Stability 06.1 — Targeted backdrops and session persistence
- Preserve card content under Calendar/Statistics and keep Statistics pinned. Mark AI Define non-opaque and repaint its exposed panel footprint. Keep all other masks and navigation.
- Retain existing storage paths/formats; repair only owned private directories, retry transient local writes and reads, retain unchanged renewal tokens on failed save. Explicit disconnect and invalid grant remain terminal. Synthetic persistence tests; actual device cause unconfirmed.

## Stability 06 — White center mask
- Remove generic review-center concealment for arbitrary visible popups and the corresponding first-cover dirty request. Keep the explicit Statistics mask, native popup lifecycle, intentional per-panel backdrops and answer concealment. Update the existing center-mask regression to assert the newly requested behavior. No full-refresh additions.

## Stability 05.1 — Device login Back recovery
- Declare explicit ownership for Kindle device-login dialogs, confirmation, QR and info; preserve native modal ordering despite unknown show wrappers. Back cancels its own active authorization if the subscription menu is exposed unexpectedly. No credential, worker, transport, rendering or scheduling changes.

## Stability 05 — Back navigation parity
- Standard lists: physical Back invokes the current dedicated Back action, with covered/stale guards; ordinary lists close one level. Outside dismissal and raw close remain separate. No AI, dictionary, layout or refresh changes.

## Stability 4.1 — Native modal priority
- Prepare native settings/authentication dialog instances before the existing show bridge registers them. Match exact loader source paths and retained modal parent; respect native toast ordering, untouched callbacks, unknown caller behavior and all protected AI files. Exercise real device-login and browser sign-in UI callbacks with a native ordering host double. No lifecycle/Back policy or full-refresh changes.

## Stability 02.12 — Auto AI diagnostic trace
- Extend opt-in parent-side tracing across coordinator, runner, transport and subprocess; fixed phase/category/policy codes and numeric queue/slot/claim correlation only. Sample repetitive gates; no raw payloads, model names or secrets. Scheduling, retry, storage and UI behavior unchanged.

## Stability 02.11 — Obsolete terminal Auto AI heads
- Revalidate the exact terminal access-wait head on startup, new reading events and resume. Deleted/replaced cards are acknowledged as skipped without another provider request, retaining journal and completed-slot count. Unchanged heads and hard quota/TLS/storage blocks remain protected; revalidate before cursor advance. No queue schema change.

## Stability 02.10 — Recovery signal and callback safety
- Bind verified manual success to the exact in-flight access failure, coalescing repeated grants; no authorization for later claims, cold interrupted claims or hard blocks. Expose callback exceptions to the runner and retain uncertain claims for receipt reconciliation on restart. Record fixed privacy-safe breadcrumbs; no request replay or storage format changes.

## Stability 02.9 — Kindle subscription transport audit
- Exercise real contextual dispatch, device authentication, transport and worker codec with simulated UI, pipe, HTTPS and session storage. Compare manual/background request parity, renewal, 401, invalid_grant and TLS rejection. No runtime changes; native execution and current device logs remain required.

## Stability 02.8 — Bounded Auto AI contention recovery
- Normalize explicit busy errors, requeue only the automatic slot, apply existing bounded cooldown, expose Waiting for AI, and permit explicit recovery of legacy journals with a safe busy code. Keep unknown worker failures hard-blocked and manual Batch policy unchanged.

## Stability 02.7 — Auto AI integrated host audit
- Add integrated regression for simulated Kindle and Android routes, fresh settings, missing credentials/model, partial receipts, cold restart, manual-success recovery and hard quota protection. No runtime source changes. Native device validation remains pending.

## Stability 02.6 — Persisted access-wait recovery
- Recover an unopened, unacknowledged FIFO head on a committed access change or validated manual success. Load only its existing journal and check identity and durable failed-slot diagnostic. Preserve partial meanings, cursor, queue format, hard blocks, ordinary startup behavior and normal runner preflight. No blind retry on restart, no historical scan or future-claim grant. Allow enabled file-manager recovery before worker initialization when the existing card bridge is present.

## Stability 02.5 — Manual-success access recovery
- A validated manual definition with matching active access may reopen the loaded waiting Auto AI head once; no hard blocks, background requests or in-flight claims are authorized. Preserve queue and drafts; no persisted credentials or format changes.

## Stability 02.2 — Precise failure classification
- Distinguish configuration, authentication/session, permission and model/endpoint failures; retain existing journal reason and retry policy. Add safe block diagnostics and actionable queue warning; no automatic recovery of terminal jobs yet.

## Stability 02.1 — Fresh-install AI readiness
- Before attaching an automatic runner, check the active route locally; keep unconfigured jobs pending, with no provider request or retry attempt. Use the same live/saved subscription session as manual generation. Local-only recheck while awake; no credential or queue format changes. Previously blocked terminal jobs are not automatically recovered in this substage.

## Stability 01 — Opt-in diagnostic trace
- Add marker-controlled, privacy-allowlisted observations of popup stack, refresh requests, Back/outside, card masking, lookup lengths and Auto AI lifecycle. No corrections to review, generation, templates or rendering in this stage.
- See `STABILITY-01-DIAGNOSTICS.md` for reproduction, limitations and disabling.

## Post-stage 11 — Kindle floating menu fit (2026-11-27)
- Kindle only: size the complete review menu (including Exit) within the centered safe band before display, accounting for frame and footer; retry with measured native height if necessary. Prefer the full safe area over clipping when exact centering is impossible. Preserve scrolling as a last resort on extremely constrained displays. Settings landing and categories use the same centered budget. Android path, callbacks, data, templates and assets unchanged.
- Extended existing host regression tests for full panel visibility without scroll, physical-screen centering in seven simulated geometries, measured widget overhead, Exit callback, and Settings categories. Native Kindle validation still required.
- Validation: 100/100 host regressions; 205/205 Lua syntax; 11/11 governance tests; 98 canonical module registry and loader checks passed. Prior ZIP plus exact scoped change-plan comparison passed.

## Post-stage 11 — Regression test correction (2026-11-27)
- Correct stale seven-row assertion: the existing floating review menu has an eighth row containing Exit. Require the formerly failing test to pass in the runner. Preserve immutable baseline evidence and all other assertions. No runtime source or assets changed.
- Validation: `python3 tests/tools/run_regression.py --jobs 8` returned 100 pass, 0 fail, 0 timeout, 0 unexpected. Governance self-tests: 11/11; module registry: 98; loader and scoped confirmation checks passed; Lua syntax: 205/205. Independent prior ZIP + exact change plan comparison passed. Host tests only; no device or live API certification.

## Stage 11 — Final integrity audit (2026-11-27)
- Verify all 340 baseline files, all assets, adjacent migration plans and host regressions. No production or test source changes; zero new regressions; one known baseline failure remains. Final 11-entry root; device validation pending.

## Stage 10 — Residual root organization and redundancy audit (2026-11-27)
- Move four root modules byte-identically; update registry and manifest, leaving 11 root items and zero legacy exemptions. Preserve all production code, including possible consolidation candidates. Add relocated-module checks and audit evidence.

## Stage 09 — Documentation and tests (2026-11-27)
- Relocate historical docs, third-party license/notice and all regression scripts/fixture to owned directories. Update four test path references and two attribution comments only; preserve historical evidence, all assertions, runtime registry and logic. Add isolated baseline-mapped regression runner.

## Stage 08 — Storage, sync and statistics organization (2026-11-27)
- Relocate eight modules byte-identically into `lib/database/`, `lib/sync/` and `lib/statistics/`. Update registry and three test source paths only; preserve all data paths, schemas, merge logic and assertions.

## Stage 07 — Dictionary and meanings organization (2026-11-27)
- Move seven dictionary/meaning modules byte-identically into `lib/dictionary/`; update registry and two test source paths, preserve assertions and data locations.

## Stage 06 — Shared UI organization (2026-11-27)
- Move eleven shared UI modules into `lib/ui/`. Ten byte-identical; one also implements scoped question-diamond removal. Preserve native confirmation buttons/callbacks and other icons.

## Stage 05 — Core/cards/review organization (2026-11-27)
- Relocated nine modules byte-identically; updated registry and manifest only for production loading. Updated source inspection paths and developer test fixtures; no assertions removed.
- User reported successful manual and automatic AI generation on stage 04. Stage 06 visual request (question-mark diamond removal) reserved, not implemented here.

## Stage 04 — AI organization (2026-11-27)
- Relocated 48 AI modules to seven domain directories without modifying their bytes. Updated the loader registry and manifest; no runtime logic changes.
- Updated one source-inspection test path and one mock CA path; extended loader test for real relocated aliases. Historical docs and tests remain until stage 9.

## Stage 03 — Module/resource resolution (2026-11-27)
- Added explicit scoped searcher and central installation-root resolver; bootstrap before private imports.
- Switched six UI resource path lookups and TLS CA path anchor to the installation root. No module moves, no changes to user data paths or TLS validation.
- Added registry and loader tests; adjusted governance immutable-file test to target an unchanged file.

## Stage 02 — Governance (2026-11-27)
- Added root `AGENTS.md`, architecture/maintenance documentation, structured manifest, change-plan example, immutable stage 1 evidence and developer-only validators/self-tests.
- No original production, test, asset, documentation or license file edited, moved or removed. No module loader change yet.
- Current layout is transitional; new loose root modules forbidden. Stage 3 will implement loader and resource-path compatibility.

## Stage 01 — Baseline (2026-11-27)
- Reference: Review Back & Centered; 340 original files, 96 root entries, 200 Lua sources.
- Recorded 99/100 existing standalone test scripts passing under texlua; one pre-existing failure at `ai/tests/floating_review_menu.lua:53`. See `BASELINE-TESTS.json` for the preserved evidence.
- No original files changed. Device data and live provider calls not tested or backed up.

## Stability 2.3 — Recoverable access wait states
- Separate access/configuration/model/permission waiting from hard worker failure. Keep failed slot history, completed meanings and FIFO cursor; no journal format change. No retry on reconnect, wake, or new card. Explicit reactivation retains the prior access/rate-limit policy; verified configuration/model and manual-success events and legacy automatic recovery are deferred to subsequent substages. Hard quota/TLS/storage/runner safeguards remain unchanged.

## Stability 2.4 — Access-change events
- A committed active provider, effective model or credential change, explicit successful subscription login, or changed subscription model authorizes one retry of the current access-wait head. Ignore unchanged saves and inactive subscription routes. Preserve hard errors, FIFO, completed slots and normal preflight/sleep gates. Scope in-flight authorization to its claim token. Manual success and legacy migration remain deferred.

## Stability 2.13 — Full subscription pipeline host test
- Added full-chain regression for Kindle device-code and Android SIWC: real coordinator, queue, configuration, contextual generation, authentication, transport, background worker codec, parser, commit and manual proof recovery with synthetic OS and HTTPS boundaries. No production changes. Native acceptance pending.

## Stability 3 — Dictionary add
- Native popup manual add uses the original query, not the changing result headword; removal uses the exact added key. Legacy adapter fallback retained. Selection handles dispatch an explicit enabled FlipSide tap after dismissing the overlay. No AI module, AI test, storage schema, or scheduling change. Native acceptance pending.

## Stability 4 — Retained popup lifecycle
- Shared stack rule for private list, review and Settings panels. Repaint underlying canvas when a native child first covers a retained parent, including delayed dialogs. Preserve navigation and native dialog callbacks. No AI file, queue, authentication or provider changes. Native acceptance pending.

## Stability 3.1 — First-open dictionary trace
- Passive opt-in probes for registration, native lifecycle, deferred result restoration, selection fallback and Add callback outcome. No action, UI timing, storage or AI behavior changes. Kindle reproduction required.

## Stability 3.2 — First-open Add tap routing
- Kindle reading dictionary instance prioritizes enabled Add button taps before child dispatch using the live native button. Preserve all other events, removal, Android, storage and AI. Physical acceptance pending.

## Stability 3.3 — Kindle Add input trace
- Extend the existing opt-in diagnostic to observe native input and dispatch boundaries, actual Add geometry, router state and upper window flags. No touch routing or functional behavior change; no AI changes. Latest failed 3.2 device trace not yet supplied; physical diagnosis pending.


## Stability 3.5 — Dictionary cleanup

Withdraw Stage 3.2 special Add routing and Stage 3.3 global input tracing after user isolated the first-open failure to KOAssistant 0.25.0. Restore the two modules from Stage 3.1, preserve original-word capture and all AI files, archive both retired tests unchanged, and add a cleanup regression. Native-device validation pending.

## Stability 4.2 — Owned popup lifecycle

Track retained FlipSide panels and explicitly promoted private dialogs by instance. Close their linked descendants in native top-down order when a parent closes, prevent duplicate linked shows and synchronous reopens during closing. Preserve native callbacks, unrelated windows, all AI source/tests, existing refresh policy and Back behavior. Physical acceptance pending.

## Dictionary frame fit V3 — Interior utilization

- Restore pre-adaptive frameless popup sizing. Calculate frame-safe rectangles from individual rails, corners and counter geometry. Circuit offers taller alternatives only when needed to fit the entire expanded meaning. Use actual shell/body overhead; keep pagination for genuine overflow. Preserve prompt rendering rules, font settings, frame shape and navigation. Native Kindle/Android validation pending.


### Stability 7.2 — Main menu absolute center
- Center the measured visible main panel on the full screen with an absolute paint origin. Device verification pending.


### Intelligent Generation — Stage 07: Adaptive Dictionary Cache
- Replace insertion-order eviction with access-order LRU, retain at most eight words and 32 KiB of string payload (excluding Lua object overhead), expire references 30 minutes after capture and invalidate on backward clock changes. Keep lexical data only, rerank per context, preserve copy isolation, no IO or search. Add explicit clear API for future lifecycle/configuration integration and a host regression. No dictionary fallback or AI prompt integration yet. Native performance pending.

### Intelligent Generation — Stage 09: Semantic Diversity Engine
- Add a conservative local English paraphrase guard to the shared automatic/batch atomic commit, preserving exact deduplication and the existing bounded non-failure retry. Recognize selected lexical/syntactic variants and Quick gloss coverage; retain uncertain cases and meaningful new details. No additional network calls, dictionary searches or data format changes. Remove the contradictory instruction to repeat an existing definition. Manual semantic blocking remains deferred to unified integration; this heuristic is not a general semantic validator. Native and live API tests pending.

### Intelligent Generation — Stage 10: Context & Accuracy Guard
- Shared automatic/batch runner checks generated English definitions before commit: clear modal-verb/POS contradictions, exact conflicting labelled dictionary glosses when a verb sense also exists in the cached references, exact target repetition and selected non-answer messages. Existing bounded linguistic recovery handles these rejections without technical failure, model/CEFR changes, extra validation requests or native lookups. Unknown or ambiguous evidence does not block. CEFR remains advisory in the existing response parser; this is not general semantic or factual verification, and manual integration is deferred. No direct dictionary save. Host tests cover guard and queue behavior; physical devices and live APIs pending.

### Intelligent Generation — Stage 13: Single Request Generation
- Automatic and batch generation request up to five distinct meanings in one bounded JSON array on the first fresh slot, preserving the full initial schema and definition-only additional schema. Each result goes through the existing parser, guard, store, durable claim and receipt; local buffered results are drained only in the same callback and are discarded on rejection, pause or interruption. A provider returning a normal object falls back to normal sequential slots; grouped format/transport failures use existing bounded recovery without re-grouping the retried slot. No authentication, settings, native dictionary or UI change. Manual generation remains unchanged; selective recovery of later buffered candidates is deferred. Live API and device performance not verified.

### Intelligent Generation — Stage 14: Selective Recovery
- Consume unused candidates from a bounded grouped reply before requesting missing meanings again. Each accepted slot retains a separate prepare, validation and atomic receipt; rejected candidates do not consume network retry budget while unused candidates remain. If the first full response has a recognized linguistic rejection, preserve the additional candidates in memory until the existing bounded full-schema retry succeeds; discard them on pause, suspension, stop, route mismatch, technical error or exhaustion. No raw output persisted, no direct dictionary save, no new provider calls beyond existing missing-slot recovery. Structurally invalid arrays still use the previous safe fallback; manual generation unchanged. Host tests cover duplicate and mixed invalid candidates, first-schema recovery and pause invalidation. Live API and native device testing pending.

### Intelligent Generation — Stage 15: Smart Recovery Queue
- Extend the existing opt-in final sweep to all recognized linguistic blocks, including partially filled cards; resume only missing slots, retain the original rejection diagnostic for the first recovery prompt, preserve previous journal replay semantics via an explicit event flag. One final round per job, respecting configured retry limits. Obsolete tasks are excluded; no technical failure is fabricated. Automatic jobs remain one-card jobs, so their final round is per card, not across the entire auto backlog. No new dictionary search, direct fallback, UI or API dependency. Host validation only.

### Intelligent Generation — Stage 16: Lightweight Validation
- Reuse a single lazy dictionary-cache snapshot per response for modal-context checks, including each Quick gloss; preserve wrong-POS, ambiguous and missing-evidence decisions. Skip semantic parsing when language, empty prior list or unsupported signature makes comparison inapplicable. Hoist immutable descriptor rules. No extra native lookup, API calls, persistent cache, UI or settings changes. Host operation-count regression; native CPU, battery and latency remain unmeasured.

### Intelligent Generation — Stage 17: Background Optimization
- Back off automatic runner local transport contention checks from 250 ms to 500 ms then 1 s maximum; reset immediately once available or paused. Manual batch polling interval unchanged. Cancel pending automatic runner timers on pause and stop; preserve cancellation on suspension for both modes. Preserve network subprocess polling, transport exclusion, provider cooldowns, durable receipts and grouped generation; no extra API requests, lookups or persistent data. Bounded extra detection latency up to 1 s under contention. Host tests only; device CPU and battery not measured.

### Intelligent Generation — Stage 18: Unified Generation Integration
- Foreground Generate/Regenerate/Add and reader AI use the existing context guard and conservative semantic duplicate checks before exposing a draft, with up to two bounded prompt retries under the existing recovery settings. Cached dictionary evidence and the frozen request preferences are preserved; no direct dictionary save, provider fallback, UI geometry, automatic save or storage schema changes. Recheck semantic additions at Save against current data; identical saved responses retain existing idempotent behavior. Retry on the next UI tick with cancellation and per-attempt stale-callback guards. Exhausted content blocks are neutral and retain earlier drafts; actual technical errors still log as failures. Manual requests stay single-definition and explicitly initiated. Update the Quick regression to verify retry of reordered redundant lists; host-only tests, native and live API validation pending.

### Intelligent Generation — Stage 25: Linguistic field validation
- Tighten the requested field semantics (synonyms are equivalents, not associated materials or categories; antonyms are actual opposites; translation, IPA, collocations and forms must match the target). The shared English response guard rejects explicit synonym/antonym overlap, lexical repetition of the headword, recognized conflicting dictionary evidence for synonyms, and exact translation/IPA refusal messages. Classify these as bounded linguistic blocks, preserving configuration, prior meanings and the existing retry budget. No additional searches, calls exclusively for validation, UI or data changes. This is not universal lexical verification: incorrect associations such as silk/satin may still pass absent reliable evidence; translation and IPA accuracy, collocations, derived forms and CEFR remain dependent on prompt adherence. Host tests only.


### Intelligent stage 28 — CEFR Adaptive Recovery
- In-memory rejected word hints guide manual and batch retry prompts; journal retains only classified diagnostic. No change to level or retry budget.
- Adapted synthetic acceptance fixtures to vocabulary compatible with their configured level; semantic-only fixture uses C2. Added specific strict CEFR retry assertions in manual and batch integration.
- Known headword ceiling is not sense/POS-aware; unknown words are not automatically rejected. Native devices and live APIs not tested.

### Intelligent stage 29 — CEFR integration
- Shared live lexical gate checks English synonyms, antonyms and collocations in addition to definitions, examples and usage notes. Preserve IPA, translation and actual target word forms. Prompt requests genuine simpler lexical relations or no entries, not invented alternatives.
- Prefer exact published headwords; for unlisted forms use bounded regular/irregular candidate lookup, withholding inferred ranks if candidate levels conflict. Exempt an unlisted inflection mapping uniquely to the target. Deduplicate surface forms and stems in bounded lookup batches. Unknown/unavailable remains nonblocking; this is not a full morphological or grammatical parser.
- Adjust seven lifecycle fixture vocabularies to their existing CEFR, preserving assertions; add live guard checks for field coverage, inflection, target exemption and grouped lookup. No design, authentication, database or retry budget changes. Device and real API tests pending.

### Manual AI definition length
- Preserve the existing Short (5–12), Standard (5–25) and Extended (15–45) prose targets for manual Generate, Regenerate and Add. Quick receives distinct gloss-count targets (1–2, 2–5, 4–8) while preserving its short-equivalent format. The foreground request and each recovery attempt receive the size instruction; batch/auto retain their existing prompt contract.
- Check English definition-only length locally, excluding metadata and extra fields. Retry oversized definitions or undersized Extended results within existing manual attempt limits; keep the best usable candidate if the requested size cannot be achieved. Shorter accurate Short/Standard prose and fewer valid Quick equivalents may be preferable to padding. Other languages use prompt guidance without unreliable word-count rejection. CEFR and contextual checks remain active.
- Remove the duplicate Translation language row from manual Definition settings, retaining its original Advanced options entry. No settings/schema, authentication, batch/auto, or widget geometry changes. Host tests only; real API and device acceptance pending.


### Individual AI — three-stage compact review editor
- Reference: FlipSide-9.5.4-Individual-AI-Progress.zip (SHA-256 73b6ac7c4181baa11a89b2418f63ca85d05d7e51ac30fb134da1c273c506a70b).
- Review-card full-definition entry point uses a dedicated compact setup (four quick selectors, quantity and Generate/Add), progress (validated drafts, no queue or setup fields), and single-meaning result view (borderless arrows, complete structured meaning and explicit Save meanings). Generate again returns to setup to retain access to quantity, quick settings and Add. Existing Tools menu is unchanged and reachable from each stage. Review footer flags and regional repaint retained. Reader and definition-only entry points preserve their prior layout.
- Pause defers delivery/recovery at the existing logical request boundary; an already submitted request may finish. Opening Tools pauses and keeps the request preferences frozen; Resume continues without duplicating a request. Stop invalidates the request ticket and cancels the original borrowed transport. Progress counts drafts; no implicit Save. Existing grouped atomic save and per-meaning provenance retained. No provider, queue, DB, credentials or native KOReader file changes.
- Host regressions use synthetic widgets and responses; real device layout, e-ink refresh and native transport behavior still require testing.
- Validation: `validate_structure.py --reference ... --plan ...`: 256/256 Lua files, 444 files, 101 module names; independent comparison passed. `run_regression.py --jobs 12`: 146 passed, zero failures/timeouts. The one initial regression reflected the intentional change to permit Tools after pausing; the original assertion that quick settings cannot open during active generation was retained and extended to assert paused Tools/Resume. Module loader/registry and 11 structure gate tests passed. Both Advanced options factory and controller menu definitions compared byte-identical against the reference. Physical Kindle/Android and live provider not exercised.

### Individual AI — synchronized numbering and circular swipe navigation
- Reference ZIP: FlipSide-9.5.4-Individual-Quantity-Fix.zip, SHA-256 c21cb51452b67151e00f4f5f899a0cf374c6a153f7e1b0eb2f6583f9b4a0b5fc.
- The black badge now displays the current meaning index, not example count; examples and full saved responses remain unchanged. The active dot, badge and arrow destinations derive from actual drafts within the current generation, including partial groups. Both arrows wrap when at least two results exist. A single result remains stationary.
- Horizontal swipes starting inside the result panel use the same callbacks; vertical and outside gestures remain unhandled by the new handler. No changes to generation limits, recovery, settings, database, Batch/Auto or native files.
- Updated two existing regressions for the requested behavior: all 15 mode/count combinations, circular boundaries, partial groups, badge/dots, swipe direction and bounds, setup/progress exclusion and saved content. Both targeted host tests passed. Physical devices and real AI providers have not been tested.

### Individual Quick — CEFR inflection false rejection fix

- Reuse existing curated irregular verb forms in the individual-only published headword gate, preserving exact lookup priority and rejecting genuinely unknown or above-ceiling words. Resolve ambiguous regular stems conservatively.
- Add scoped CEFR retry instructions for plain examples and privacy-safe rejection counts. No changes to legacy Quick, General, Contextual, visual layout, or storage.
- Add real packaged-lexicon regressions and a three-example B1 editor controller test. Local validation cannot certify linguistic quality or provider/device behavior.

### Mixed — stage 3 final audit
- Shared strict response contract prevents silently dropping requested fields in Mixed only; history informs the next mode without requiring an unrelated sense. Apply the existing Quick fragment check to Batch/Auto Mixed and validate mode on durable receipt replay. No design, provider, storage-format or independent-mode changes. See MIXED-STAGE-3.md for scope and limitations.

### Dynamic Model Discovery — stage 2
- API model management menu, refresh, 1/7/30 day interval, scoped atomic cache and guarded periodic scheduling. Preserve selected ID and static fallback. Avoid a mapped fast model absent from a valid listing; no automatic new fast-tier guesses. OAuth session catalogue cache for fast inference; Kindle Device Auth remains static. See MODEL-DISCOVERY-STAGE2.md.

- Model Discovery Stage 3: low-priority catalogue transport, passive OAuth refresh, Vercel adapter, stale-response and credential filtering; see MODEL-DISCOVERY-STAGE3.md.

### Empty collection footer — retained main menu
- Reference: FlipSide-9.5.4-Kindle-Menu-Visual-Fix.zip, SHA-256 08f883d68ad0793f8e26ac5ecf0902bb12f64e7c8c432f99c8e160a9c632a512.
- Hide and block empty/complete deck controls while their exact retained main menu is present, including Practice, Due, child dialogs and in-place state changes. Preserve existing card/dictionary rules and restore footer on close. Use existing regional UI invalidation, with wake reconciliation. No native files or data changes. Host regression simulates widget stack and paint callbacks; physical e-ink verification pending.

### Cloud sync progress overlay
- Reference: Cloud-Sync-Responsiveness-Fix.zip, SHA-256 e17326679ebe3ad730e9f704fb0d875ebf57c1373ee96b1b017758f8d80a0e30.
- Keep only the exact floating main menu immediately below its own modal sync progress visible. Preserve the native input barrier, transfer sequencing, result message, and normal child concealment. No transport or persisted data changes. Host stack and callback regression; physical rendering pending.

### Delete card confirmation — measured template fit
- Reference: Expanded-Meaning-Collapse-Swipe.zip, SHA-256 77aac340c81984adfc0560de448b155536d8c3d6ea96f5bf4ab7fa02b3f95659. Use the saved-meaning interior geometry and alternate measured Circuit rectangles, wrap and measure the full warning, reduce only the local font if needed, retain native modal callbacks and outside cancellation. Scroll unusually long warnings rather than clipping. Default and physically unusable interiors retain the native confirmation. No template, data, refresh or other popup changes. Host geometry tests do not establish physical device rendering.

### Expanded meaning — fixed detail footer in all styles
- Reference: Template-Meaning-Dots-Fix.zip, SHA-256 f202df9c2ee980241a07b8e6323190b2667519c535e7e6a07034d0090cf4c9df. Keep the selected gray definition on each measured detail page, reserve a stable body height and use a separate bottom disclosure row for detail-page dots in Default and decorated templates. Preserve gray meaning swipes and lower detail swipes. Exceptionally tall definitions that cannot coexist with a detail glyph retain lossless overflow and omit white dots on definition-only pages. No storage, template, provider or refresh policy changes. Host tests only; device rendering pending.

### Default — restore previous expanded pagination
- Reference: FlipSide-9.5.4-Fixed-Detail-Footer.zip, SHA-256 5611abc1f04b2989030f56a264c170936fe866b889329d9477be571adbc85e17. Restrict fixed definition and detail footer pagination to measured decorated templates. Restore Default full-content pagination exactly as in Template-Meaning-Dots-Fix; preserve existing compact and gesture behavior. Restore Default regression expectations and retain decorated fixed-footer assertions. Host testing only.

### AI provider selector — circular swipe
- Reference: Circular-Language-Swipe.zip (SHA-256 7cc7aaee370f117aa205fb4ddd95ef54f502afe5ce7511a26ea85f3d35960ddd). Opt in only for the AI provider menu: counter-only footer, horizontal gestures within panel bounds wrap both ways, preserve Back and selection callbacks. Other standard menus and language selectors unchanged. Host tests only; physical gesture/rendering verification pending.

### Floating main menu — fit shared native font without scrolling
- Reference: FlipSide-9.5.4-System-Menu-Font.zip, SHA-256 2c18cb9ba73da9b2d6a15f7469b039f668941fd25d1570b48b1d6c458e83ba03. Cap native menu font uniformly by measured word widths and full panel height; remove scrolling viewport; preserve geometry and actions. Test screen geometries, asymmetric safe areas, extra native widget height, live font sizes and existing actions. Physical device testing pending.

### Floating main menu — responsive screen fit
- Reference: FlipSide-9.5.4-Menu-Font-No-Scroll.zip, SHA-256 abd988d69d270cfdcca89a453a4300463b3e50b4d8bcbb6b8e2dd79a7e963373. Responsive floating menu: constrain both dimensions, adapt chrome and padding to DPI and available area, bounded measured retries, screen-fit fallback, 180 geometry and paint-bound checks; no scrolling. The extremely constrained safe-region fallback may use more of the physical screen; below the physical minimum of text and controls, no single-page layout can guarantee readability. Host widget simulations are not physical device tests.
- Validation: 160/160 host regression scripts passed (zero failures/timeouts), including the 180-case responsive matrix; structural/reference comparison and Lua syntax 271/271 passed. Physical testing pending.

### Saved AI meaning — first translation only
- Reference: Adaptive-Meaning-Popup-Height.zip (SHA-256 18bb49ca441403e818de841b55d41ea8aadf9adfa0401b0f6755df0314d9275e). Show translation only on the first AI meaning in the saved card order; retain all stored sections, examples, General and non-AI viewers. Preserve adaptive detail height from reference.
- Validation: 161/161 host regression scripts passed; 272/272 Lua syntax checks; structure/reference comparison, registry, loader and 11 structure tests passed. Old fixed-height assertions replaced with no-filler geometry and circular navigation checks for the separately requested adaptive height. Native devices not tested.

### Final quality stage 3 — backup I/O safety
- Reference SHA-256: 41f2cd5a2cac5fa4bf98468f77c52617cd5ee4c33a842a35fe3d4a4e890a2418. Shared verified temporary copies for card sync and CRAM backup; reject read/write/flush/close errors and incomplete copies before rename. Preserve old destinations on failure. No format, UI, storage path or merge-policy changes. Host fault injection only; physical storage/power-loss validation pending.

### Final quality stage 4 — framed priority fit
- Reference SHA-256: 15cd64d0f051aa66f70d561ee748f3857997cda57e79d7ea2125b0be163d1366. Retain existing normal layout and swipe endpoints. Compact oversized dot indicators; use a window with ellipses only when all dots cannot fit. Bound exceptionally long definition previews with an ellipsis at minimum font size; preserve original data. Updated stale arrow/scroll expectations to the approved swipe/dot interface and test up to 300 meanings. Native-device validation pending.

### Final quality stage 5 — device authorization lifecycle
- Reference SHA-256: d0bff12f907f717f4027cf466b16299884c851da6fd8a4b3e732a879e0695875. Protect visibility/deadline checks and timer registration; allocate the pipe buffer before spawning; make cancellation cleanup independent of unschedule errors. Preserve authentication flow, intervals and success semantics. Host fault injection; native device verification pending.

### Final quality stage 6 — saved meaning count performance
- Reference SHA-256: 2c5bb4eb6b9794027ffab7c2d244f7a85ddef7fa617b1b26ecb6759c05373363. Count live valid records without building or sorting display lists; combine the two Setup totals in one traversal. Preserve legacy migration, order, tombstones, storage, existing public counters and exact menu text. No new cache or runtime dependency. Synthetic tests only; physical device measurements pending.

### Final quality stage 7 — AI worker lifecycle
- Reference SHA-256: 9559796db63454535bb192f923b2c9af35588683bfe422088a900b59673d9b72. Never signal an already reaped PID; finish bounded response drain after process exit; handle buffer allocation and terminal unschedule failures; reject late callbacks from failed starts and clear cancel flags. No model, prompt, queue policy or UI changes. Host fault injection only; device verification pending.

### Final quality stage 8 — architecture and test contract
- Reference SHA-256: 471bbb86cf09c3a1816284189bf7d54ff5397d11667aeb0b3170e00723e74903. Register the previously added corner-composition regression and document the approved smooth-frame edits against the unchanged historical baseline. Update three host blitbuffer doubles to implement Color8 from initialization; assert exact #404040 translation contrast while retaining typography and geometry checks. No production code, runtime configuration or validator changes. Native devices not tested.


### Final quality stages 9–10 — release candidate and documentation
- Stage 9 reference ZIP: SHA-256 `8ff56ebdbb2cb36ae91e5b18a983584e3c62c065310baa2d0dc86890beefd958`. Recorded results: 165/165 regression scripts, 276/276 Lua syntax checks, 102 registered module names and 11/11 structural validator self-tests. No runtime change in stage 9.
- Documentation review: correct Setup navigation, supply the dictionary guide, clarify backup and sync precautions, and add the native device acceptance checklist. The previous runtime, tests, licenses and historical evidence remain unchanged. See ../DICTIONARY.md and ../RELEASE-VALIDATION.md. Kindle and Android acceptance remains pending.

## Global interface font — responsive follow-up

- Floating menu keeps its native smallinfofont family but uses the saved FlipSide UI size instead of the native nominal size. Its existing measured fit caps the effective size per device.
- Framed card font/context selectors paginate at the requested UI size before shrinking. Card size values and callbacks remain independent.
- Standard list row heights account for measured glyph height; popup headers and framed confirmations measure the requested typography.
- Added host regressions for actual painted font sizes and complete paged selection coverage. Native-device validation remains pending.

## Kindle interface typography — measured fit follow-up
- The Kindle floating review menu resolves the configured UI family rather than a native role, and uses the available centered drawable area when its review footer is hidden. Keep the top toolbar clear; compact decorative spacing before reducing the requested font. Android geometry is unchanged.
- Kindle Setup grows its header and rows according to measured glyph height within the existing bounds, with wrapped text before reducing size. Framed Kindle Meaning options uses the existing paged layout if the requested size cannot fit all entries, with fixed 12-point dots and circular horizontal gestures.
- Host regressions cover actual painted sizes, high-density Kindle-like geometries, full menu action reachability, and the existing card/AI typography separation. Physical device and full-suite validation are pending; no performance/cache or refresh changes.

## Experimental isolation lab (not a production release)
- Default startup bypasses the production engine, migrations, compatibility hooks and workers. The scoped loader remains available for isolated visual component experiments. Full startup is explicitly enabled through a separate lab marker and restart.
- Native button, synthetic card, original Circuit decorator, individual and Batch view comparisons; no real reviews, generation or sync from lab controls. Full mode uses the existing production startup and adds the same lab menu. No changes to production view, review, worker, storage or sync modules.

## Saved flashcard meanings — adaptive body fit without scrollbars
- Reference ZIP SHA-256: `e94325fa62961c4acbac313e9ecb14fbab4852aeb1a1a1887ea4440bee19e0c8` (Quantity Highlight Fit).
- All four flashcard styles share the same saved-meaning viewer. Dictionary and manual bodies keep the configured font when they fit, otherwise use a measured smaller font, with a floor of 12 (or the configured size if lower). Overflow at that floor uses UTF-8-safe horizontal pages instead of a scroll widget. The existing fixed-size pager tracks internal pages during overflow; crossing the end proceeds to the next meaning, or wraps on a single meaning. Measured page strings are cached within the viewer, not persisted.
- AI front faces keep their existing fit-first behavior and paginate exceptionally long content instead of failing to open at the minimum. Existing details behavior, standalone dictionary scrolling, original stored text/settings, Sync and templates are unchanged.
- Host regression exercises actual shared viewer constructors with widget doubles, all three framed geometries, Default, dictionary/manual/AI overflow, Unicode and navigation. Native LuaJIT and physical rendering are still pending.

### 9.5.4 — Kindle individual AI setup font fit
- Review-card individual AI setup only: enlarge Kindle control font and row height by up to 30% relative to the configured menu size; retry within measured frame height before the existing overflow fallback. No Android, result, progress, batch, provider, persistence or template changes.
- The Developer Edition retains all original tests and governance. The AI Ready distribution retains its previous inventory. Device typography and physical frame acceptance remain pending.

### 9.5.4 — Saved meaning header tap
- Base: White Cards Arrow Translation; toggle saved AI details with a tap on the word/header, excluding the gear. Vertical disclosure swipes no longer toggle; arrows, horizontal navigation, outside dismissal, detail availability, colors and semantic translation remain.
- Host regressions: 174 passed, zero unexpected failures; native device gesture dispatch still requires confirmation.

### 9.5.4 — Balanced fonts and review gear clearance
- Base: Individual AI Font Fix. Card deletion target 23 on Kindle / 20 elsewhere (preferred floor 20 / 17); individual result and framed progress targets use 118% of menu typography instead of 135%. Batch numeric quantity labels use 80% of their previous requested size.
- Shared gear settings bounds intersect measured card band and every template alternative with a 24 scaled-unit clearance before the start of the footer (Delete card). Default AI settings use the fitted/paged settings builder; the plain individual result retains its prior body layout and uses the measured safe band. Native reading dictionary and refresh policy unchanged.
- Host simulations: 12 individual views, 4 delete confirmations, 51 settings-page layouts and Batch quantity labels; native hardware validation pending.

## Android gallery exclusion
- Base: Review-Button-Font-Fix (SHA-256 6bbdf59a5f85fa9508f2467500731de21526ed570c462353a106269c8094ce07). Ship an empty assets/icons/.nomedia and recreate it on Android startup if omitted by extraction. Protect existing settings/flipside/cache/icons at startup and newly created icon cache on first use. No parent directory markers, media deletion or global media scanner changes. Best effort on unwritable storage; existing gallery entries may need rescanning.

## 9.5.4 — Publication preparation, stage 2: explicit card deletions
- Base: Android NoMedia / Stage1 Baseline. Add an idempotent SQLite table for explicit deletions (word and existing creation timestamp). Individual deletion and clean-all record evidence in the same transaction as card removal; verified clean backup and existing meaning cleanup retained. Sync merges evidence and removes only matching card incarnations; no missing-row deletion inference from old cache. An explicitly re-added word with a locally known timestamp collision receives a distinct creation timestamp.
- Merge divergent local/remote snapshots even if remote equals the cache. Existing identical-snapshot fast path, provider configuration, remote filename, review scheduling rules and UI retained.
- Compatibility: use the updated plugin on both devices before syncing. Legacy deletions without evidence may reappear instead of silently losing cards; same-second collisions unknown to the local device cannot be disambiguated by existing timestamps. Deletion evidence is retained (no automatic compaction); card deletion markers travel with the deck, including across destinations. Not a change to CRAM, Calendar, Statistics, Dictionary or Saved meanings sync.
- Host validation: 13 production database function tests with SQLite FFI adapter and 7 simulated provider flow tests; baseline reproduces the unchanged-remote bug. Full legacy regression suite unavailable; physical devices, actual KOReader SQLite wrapper, concurrent transfers and other sync components remain pending.

## Publication preparation — Stage 3: safe card restoration
- Base Stage2 Safe Card Deletion. Preserve the previous pre-sync backup byte for byte in `settings/flipside/sync-backups/` before replacing it; abort before merge if archive fails. Verify local, incoming and merged card DB integrity and required columns, including before cached equality fast path; do not create a missing local DB during sync. If a known destination loses the remote DB while local bytes differ from its last bound baseline, stop and preserve the baseline rather than upload an ambiguous replacement. Intentional cloud-folder selection still invalidates the binding; a genuine first upload remains supported. No automatic import of stale backups, no pruning, no UI, review, AI or other sync-component changes. Host SQLite and simulated provider tests only. Full historical suite and device validation pending.

## Publication preparation — Stage 4 continuation: explicit CRAM Undo and reset evidence
- Base: Stage4 CRAM Calendar Safety. Persist per-slot explicit Undo evidence with the CRAM checkpoint; ordinary missing words never create evidence. Re-adding a word invalidates its previous operation ID. Cloud imports preserve evidence and reject replay of an acknowledged invalidated Undo.
- Existing verified-empty-deck reset archives progress and records reset lineage, previous snapshots and previous counters. A pending counter reset cannot sync until the settings flush and checkpoint confirmation complete. The new reset epoch replaces an unchanged peer only; conflicting peer progress stops the transfer. An acknowledged reset cannot authorize subsequent counter decreases.
- Same cloud filename and v1 envelope with optional evidence; use this candidate on both devices, never mix with legacy sync writers. No interface, review scheduling, Calendar, AI or refresh redesign. Host regression: 21 new cases plus 47 previous focused cases. Real KOReader storage/network and physical hardware not verified. Conservative conflict blocks remain for ambiguous/stale baselines, interrupted reset, or multiple unacknowledged reset epochs; no automatic deletion of backups or evidence.

## Publication preparation — Stage 5: coherent review merge and interrupted card sync
- Base: Stage4 CRAM Undo Reset Safety. For matching word/creation-time incarnations, merge the review timestamp, due date, streak and score as one tuple from the most recent review; equal timestamps prefer earlier due, then lower streak and score, independent of sync direction. A known timestamp outranks legacy NULL. Existing local SRS scheduling, book/context merge, explicit card deletion and distinct-incarnation duplicate policy retained.
- Retain destination-bound recovery baseline after unsuccessful remote recreation, including lost responses; replace it only on successful upload or verified equality. Recheck/checkpoint the live DB after each network download before comparing or merging. Existing ETag retry limit and successful-transfer cache semantics remain.
- Host regression: 11 review tuple and 7 simulated transport cases, plus 68 prior focused cases. No production UI, AI, CRAM, Calendar or refresh changes. Distinct-incarnation conflicts, rollback of review timestamps (Undo), clock skew, legacy peers, actual provider conditional-write semantics, physical interruption and full regression remain unverified; not a release candidate for real data yet.

## Publication preparation — Stage 6: OAuth renewal and terminal callback safety
- Base: Stage5 Sync Conflict Safety. Preserve saved SIWC session on malformed renewal responses; only definitive HTTP 400/401 invalid_grant or explicit permission loss clears it. Apply same invalid_grant status distinction to device login. Reject invalid/non-finite session times and mismatched SIWC renewal identities before accepting worker results. Keep existing endpoints, login flows, credential formats and provider catalogue.
- Foreground transport delivers the terminal callback even if native widget visibility/cleanup raises an exception; no replay of completed requests. Tests use synthetic credentials and mocked UI/network, never real accounts. Retain existing private-first/consented local settings fallback; local settings are not encrypted and USB/shared storage remains a risk. Physical tests, real provider availability, credential durability and complete regression pending. Kindle device login remains experimental.

## Publication preparation — Stage 7: bounded AI worker lifecycle
- Base: Stage6 AI Auth Safety. Protect initial and subsequent polling registration for the shared subprocess worker; close its result pipe, release buffered data, invalidate stale callbacks and return a rejected start or one terminal error. Stop normal polling after three consecutive child-collection exceptions. Do not signal an already reaped PID. Normal polling cadence, result cap, per-tick read budget, deadline, cancellation, prompts and UI unchanged.
- Emergency cleanup attempts native termination and collection; unlike normal polling it can wait for a killed child. Native failures of termination/collection are still a limitation; physical devices and native subprocess tests pending. Host tests reproduce initial timer registration exception and exercise 12 focused lifecycle scenarios plus 103 earlier cases. No proof of improvements to swipe latency, E-ink refresh or native RAM usage.

## Publication preparation — Stage 7: Batch popup lifecycle
- Base: Stage7 Timer Stability. Own and cancel all Batch popup timers; detachable one-shot tickets release references even if native cancellation fails. Native closure ends the popup session while internal panel replacement preserves it. Clear discovery/opening state on scheduler failure, keep independent generation queue intact, and release the busy deletion dialog on scheduling failure. No changes to ordinary timer delays, queue persistence, selection, layout, or refresh methods.
- Host tests: 15 targeted UI/scheduler-double scenarios, including weak-reference collection after failed cancellation; baseline 2/15, candidate 15/15. Physical RAM, UI, suspension, other popup families and full historical regression remain pending.

## Stage 10 physical feedback: Delete ALL saved meanings
- Reuse Delete card warning typography and native confirmation buttons in the bounded review Delete ALL dialog. Preserve the counter in Default via the existing owned prompt policy; framed behavior and normal menus retain their established rules. No changes to saved data, deletion callbacks, sync, scheduling or refresh policy. Host checks cover 48 device/layout/source/action combinations; physical confirmation pending.
