# FlipSide 2.0.0 — release notes (upcoming)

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

Version 2.0.0 has not yet been published.
