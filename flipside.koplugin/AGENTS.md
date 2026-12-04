# FlipSide — mandatory instructions for coding agents

Applies to the entire `flipside.koplugin/` tree. Read this file before any change, then read `docs/architecture/ARCHITECTURE.md`, `CONTRIBUTING.md`, `STRUCTURE.json`, and `CHANGELOG.md` in that directory. These instructions apply to human contributors and all AI tools. Do not treat a previous assistant's claims as test evidence.

## Non-negotiable invariants
- Preserve every existing feature, approved visual design, interaction, scheduling algorithm, template, AI provider/authentication flow, queue, retry policy, dictionary integration, statistics, sync and persisted data unless the user explicitly authorizes the specific change. No opportunistic refactors, deletions, or feature substitutions.
- No modifications to KOReader native files, global patches, data schema, credential storage or settings locations during structural migration. Never include actual credentials, personal reading data or logs containing them in a release.
- Keep `main.lua` and `_meta.lua` at the root. No new loose production modules or temporary files at root. Use the directory ownership defined in ARCHITECTURE.md; existing legacy root modules are temporary, explicitly listed exceptions, not precedents.
- Search for existing functionality before adding modules. Keep a single source of truth. Do not merge modules only to reduce file count. Maintain public APIs, old `require` names, `package.loaded` identity, callbacks, event ordering and external patch contracts; do not load a module twice under different aliases.
- Preserve all source, assets, tests, fixtures and license notices; do not remove or rewrite tests to hide failures. Keep resource lookup independent of working directory and file moves. Maintain TLS validation and secret redaction.
- During stages 2–11, follow the migration stage; never jump ahead or silently alter the structure policy to bypass a failing validator.

## Required workflow for every future change
1. Audit the exact input ZIP or revision; identify affected modules, dynamic imports, assets, state and external contracts. Record the starting version/hash and known failures.
2. Make an explicit scoped change plan (use `docs/architecture/CHANGE-PLAN.example.json`). List files to add/edit/move/remove and rationale. Preserve an independent copy of the prior release. Deletion and new root entries require explicit user approval; a plan is not itself approval.
3. Implement the minimum necessary change in the proper directory. Keep unrelated files byte-identical. Record any necessary architecture or manifest updates as part of the plan.
4. Validate using `python3 tests/tools/validate_structure.py . --reference /path/to/prior.zip --plan /path/to/approved-plan.json` (from the plugin root). Also run syntax checks and independent regression tests on copies, not installed user data. Do not modify the validator or baseline to make an unauthorized change pass.
5. Record commands, actual output, known failures and limitations. Any new or changed failure blocks release. No fabricated test counts, hardware claims, or guaranteed losslessness without evidence. Require real Kindle/Android checks for rendering, timing and integration when relevant.
6. Update the changelog and manifest for approved changes. Verify against the previous package again, check ZIP integrity, and package only `flipside.koplugin/`. Never include temporary artifacts. Keep the previous release available for rollback.

If a change cannot be made safely within scope, stop and explain the blocker. Do not bypass a gate. Instructions guide agents; the validator and independent review enforce measurable rules. Never claim that a passing static check proves runtime correctness.
