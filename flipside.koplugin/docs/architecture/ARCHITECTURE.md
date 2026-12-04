# FlipSide architecture — stage 11

Status: structural migration and host validation complete (stage 11); native device acceptance pending. All legacy root modules have moved to owned directories. `STRUCTURE.json` records the installed layout, with no remaining legacy root exceptions. The final root target of 11 items is reached.

## Target directory ownership

| Directory | Responsibility |
|---|---|
| `ai/auto/` | Automatic scheduling, queue, worker, monitor and UI |
| `ai/batch/` | Batch service, queue, worker, discovery, caching, recovery and batch-specific UI |
| `ai/providers/` | Provider adapters, model catalog, transport and response integration |
| `ai/auth/` | Device login, subscription/OAuth, token storage and crypto |
| `ai/definitions/` | Definition requests, prompts, parsing, meanings and CEFR-specific AI |
| `ai/context/` | Reading context extraction and storage |
| `ai/settings/` | AI configuration, preferences, language and settings UI |
| `lib/core/` | Engine, lifecycle, compatibility, module loader and integration |
| `lib/cards/` | Flashcards, templates, presentation and card-specific controls |
| `lib/review/` | Review modes, scheduling, filters, Cram and Advance Today |
| `lib/dictionary/` | Dictionary bridge, selection, saved meanings and editor |
| `lib/database/` | Database access, migration, import and data recovery |
| `lib/statistics/` | Study statistics, calendar and activity analytics |
| `lib/sync/` | Sync, merge, cloud data reconciliation |
| `lib/ui/` | Shared widgets, menus, popups, icons and layout |
| `lib/diagnostics/` | Logging, tracing and diagnostic facilities |
| `assets/` | Icons, images and other runtime resources |
| `docs/` | Architecture, developer guides, licenses where appropriate, historical audit records |
| `tests/` | Regression tests, fixtures and developer-only validation tools |

Final allowed root: `main.lua`, `_meta.lua`, `README.md`, `COPYING`, `NOTICE.txt`, `AGENTS.md`, and the five directories `ai`, `lib`, `assets`, `docs`, `tests` (11 items). Keep the existing license/notice content even when moved. Target directory ownership is binding for future additions; each migration must explicitly map old paths to approved new paths. Do not create new root exceptions. A new domain must be approved and documented.

## Current constraints from source inspection
- `main.lua` imports `flipside_diagnostics` before the guarded startup function; it then loads migration, engine, compatibility bridge and deferred hooks. Stage 3 must resolve these modules before their first import, preserving error behavior and identities.
- Existing imports use both bare `flipside_*` and qualified `lib.cards.*`, `lib.ui.*`, `lib.sync.*` names. Keep a canonical module identity and compatibility aliases; account for direct `package.loaded` access, `pcall(require, ...)`, dynamic imports, `dofile`, `loadfile`, `debug.getinfo` and paths derived from source filenames. Static literal import validation does not resolve every dynamic dependency.
- `flipside_ai_transport.lua` resolves KOReader's CA bundle using runtime paths. Preserve TLS verification and validate lookup when relocated. Never work around certificate errors by disabling checks.
- `flipside_compat.lua` registers ordered callbacks specifically for FlipSide. Maintain callback identity, ordering, diagnostic behavior and compatibility with external patches. Direct external file-path users may require a separately approved compatibility strategy; no guarantee until tested.
- Keep persistent files and credentials in their existing DataStorage/settings locations. `assets/` paths, fonts, icons, DB schema, review scheduling, queue formats and sync compatibility must not change during reorganization.
- Current regression tests live under `tests/regression/`, grouped by domain; shared fixtures live under `tests/fixtures/`. Historical references to `ai/tests/` are retained as evidence; use the baseline mapping and current runner.

## Migration order
1. Baseline inventory and regression reference (complete).
2. Governance and validation (complete).
3. Module/resource loader and alias strategy (implemented; hardware validation pending).
4. AI organization (implemented; user reported successful manual and automatic generation on device; other integration checks pending).
5. Core/cards/review organization (implemented; device validation pending).
6. Shared UI organization (implemented; local question-diamond removal in native confirmation instances; device validation pending).
7. Dictionary/meanings organization (implemented; device validation pending).
8. Storage/sync/statistics organization (implemented; device validation pending).
9. Docs/tests organization (implemented; historical evidence preserved).
10. Redundancy audit and residual root relocation (implemented; no source deletion or merge).
11. Final integrity/regression/device validation.

Each stage must be reversible. Do not change behavior while moving files; only the necessary path/bootstrap edits are allowed. A move with content changes must be declared as such, not disguised as an identical move. External test tools are not required by the KOReader runtime and must never be called on startup.

## Module loader contract (stage 03)
- `lib/core/flipside_loader.lua` installs one name-scoped Lua searcher before the first private startup import. The registry maps each existing canonical require key to the shipped relative path. Existing `package.loaded` bridges stay untouched; native `require` remains responsible for caching, preloads and errors. No global `package.path` change. A relocated module's qualified path delegates to the canonical key rather than executing it twice. Use canonical names only in production; do not clear individual alias caches or hot-reload modules. Restart KOReader for updates.
- Update the registry and STRUCTURE.json together for every move or approved new module. Run `python3 tests/tools/test_module_registry.py` and `texlua tests/tools/test_module_loader.lua` from the plugin root. The registry is explicit, not a recursive filesystem search. No fallback to an obsolete flat file for a registered canonical key.
- Use `require("lib.core.flipside_loader").resource("assets/...")` or `.root()` for shipped resources. Do not use the caller module directory. CA lookup uses the installation root plus the same existing relative path and retains the original trust verification. User data paths must continue using DataStorage.
- The loader is initialized by main.lua. External tools/patches that directly load a moved file by filesystem path or require it before main.lua initialization need separate compatibility verification before that file moves. Stage 04 moved 48 AI modules with byte-identical content. Canonical require names are unchanged. For tests, install the loader before executing original standalone scripts; direct source inspections must use the updated path. For deployment, replace the entire plugin directory, not user settings; restart KOReader. External direct-file patches or pre-bootstrap imports are not certified.

## Stage 05 scope
- `lib/core/`: engine and compatibility bridge; `lib/cards/`: flashcards, full-sentence context and card meanings adapter; `lib/review/`: intensive mode, Cram checkpoint store, review mode and virtual filters. All nine source files are byte-identical to stage 04. Existing templates already in `lib/cards/` are untouched. Shared UI (including frame cover), dictionary, statistics/Undo and cloud sync remain for their respective stages. The two legacy quick CEFR modules remain root exceptions pending explicit relocation to their AI domain during the residual structural audit (stage 10). No new root exemptions.
- Main startup, callback ordering, public require names and settings paths are unchanged. External patches opening old file paths or requiring before bootstrap remain unverified.

## Stage 06 scope
- Eleven shared UI modules moved to `lib/ui/`, preserving canonical require names. Ten are byte-identical to stage 05; `flipside_dialog_design.lua` adds the local question-icon adapter. The shared typography constructor calls it only for native ConfirmBox instances owned by FlipSide. Native buttons, callbacks, focus, security messages, and other icons remain intact. The existing custom Auto AI confirmation is already icon-free. Unknown native layout shapes retain the original dialog as a compatibility safeguard. No KOReader files or global widget classes changed.

## Stage 07 scope
- Seven dictionary modules moved into `lib/dictionary/` byte-identically: character selection, touch offset, selection handles, dictionary locks, meaning editor, meanings popup, saved meanings. The registry retains canonical require keys and new qualified aliases. No user data paths, snapshot formats, dictionary integration, selection geometry or native callbacks changed. Two source-inspection tests now open the new path, with assertions untouched. External direct-file or pre-bootstrap patches remain unverified.

## Stage 08 scope
- `lib/database/`: database access, import, migration, Undo recovery. `lib/sync/`: main sync, Cram cloud and calendar cloud. `lib/statistics/`: learning audit and statistics/calendar UI. Eight modules moved byte-identically. Existing merge helpers remain unchanged. All persisted data paths, schemas, migration logic, cloud reconciliation and callbacks are unchanged. Three source-inspection tests update only literal paths. Diagnostics/tracing and legacy quick CEFR modules remain explicit temporary root exceptions for stage 10 residual audit; no new exceptions. External direct-file and pre-bootstrap consumers remain unverified.

## Stage 09 scope
- `tests/regression/` owns domain-grouped executable regression scripts; `tests/fixtures/` owns shared fixtures; `tests/tools/` owns developer-only validation and isolated runners. `docs/history/` retains original historical documents without rewriting historical commands. `docs/licenses/koassistant/` preserves the upstream notice and license verbatim; two source comments point to that notice. Root README and license notices stay in place. Run the baseline-mapped regression runner described in `tests/README.md`. No runtime registry or logic changes.

## Stage 10 scope
- `lib/diagnostics/`: diagnostics and sleep trace; `ai/definitions/`: quick CEFR and its wordlist. All four files moved byte-identically. Registry paths changed, canonical require names remain stable. No root exceptions remain. The trace filename matching continues to use basenames. Existing historical attribution references remain unchanged; consult `docs/history/` for archived documents.
- Redundancy audit found no identical files, one unreferenced-by-name pagination helper and overlapping authentication stores with distinct session files and validators. Keep all; static analysis is not proof of dead code or semantic equivalence. No production code consolidation, deletion, performance claim or user data changes. See `STAGE-10-VALIDATION.md`. External direct-file and pre-bootstrap callers remain unverified.

## Stage 11 scope
- Final baseline comparison and host regression audit completed; no production or test source changes. All original files accounted for. See `STAGE-11-VALIDATION.md` for evidence and remaining native acceptance checks. This is the permanent 11-entry layout; subsequent development follows the same governance rules.
