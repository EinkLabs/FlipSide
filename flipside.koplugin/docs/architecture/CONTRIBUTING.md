# Contribution and release workflow

Use English for source identifiers and technical governance so multiple coding tools can follow the same rules. User-facing labels and translations remain unchanged. Review `AGENTS.md` first.

## Before editing
- Keep a pristine ZIP outside the plugin and a separate backup of device data. The baseline only covers shipped code, not installed user data.
- Create a change plan outside the plugin from `CHANGE-PLAN.example.json`. `edit`, `move`, `move_edit`, `add`, and `remove` are supported; exact paths only. Each action needs a reason. Explicit approval is required for deletion, root additions or changes beyond scope. Do not add broad wildcard permissions.
- Read existing module contracts. Record dynamic references and resources, especially before moves. Record known test failures and exact assertions; do not broaden an exemption to an entire suite.

## Before packaging
From the plugin root, run:

```sh
python3 tests/tools/validate_structure.py .
python3 tests/tools/validate_structure.py . --reference /path/to/previous.zip --plan /path/to/approved-plan.json
python3 tests/tools/test_structure.py
```

`validate_structure.py` checks the exact inventory, current root policy, baseline mapping and immutable baseline hash, unique production module names and literal internal imports, then runs `validate_structure.lua` with `texlua`, `luajit` or `lua` to compile all Lua files without executing them. It needs Python 3 and a Lua interpreter on the development machine only. If no interpreter is available, release validation fails rather than pretending to pass. The optional independent reference ZIP + plan comparison detects undeclared changes including changes to governance itself. Keep the reference and approved plan outside the candidate tree; review the validator independently before trusting it.

For later stages: update the manifest only for approved changes, keep `BASELINE.json` byte-identical, map every baseline file to its current location, and record a reason for any content change or authorized removal. Legacy root exemptions may shrink but not grow. Update module aliases explicitly, preserve runtime identity and verify them with load tests; a manifest entry alone does not implement an alias.

Run `python3 tests/tools/run_regression.py` from the plugin root. It uses the immutable `BASELINE-TESTS.json` and current `STRUCTURE.json` mapping to run the existing standalone tests in isolated temporary copies with independent HOME/TMPDIR/settings, excluding fixtures, and compare outcomes and the known failure. New regression scripts are discovered under `tests/regression/` and must pass. See `tests/README.md`. Stage 1 recorded one pre-existing failure (`ai/tests/floating_review_menu.lua:53`). The post-stage 11 correction resolves this test expectation; the runner now requires that test to pass, and the original baseline remains immutable. Any subsequent failure of this test, different failure or new failure is a release blocker. Do not reinterpret the baseline as complete feature coverage. Lua syntax, static checks and host simulations do not replace native LuaJIT/KOReader, Kindle and Android tests.

Required checks when affected: plugin startup and shutdown, file manager and reader, card creation/review, dictionary selection and saved meanings, AI manual/auto/batch with provider changes and recovery, sync and merge, popup navigation and template geometry, light/dark, suspend/resume, restart and upgrade/rollback with backed-up state. Never send real book text or credentials in synthetic tests. Do not use live APIs unless explicitly authorized.

Package only the plugin directory. Compare every file against the previous release and inspect any changes. Test ZIP CRC, then provide the candidate, prior backup, actual test summary and unresolved limitations. CI should run the same validator using an independently trusted baseline and approved plan; stage 2 does not install CI or change repository settings. No new dependencies at runtime.

For stage 3 and later, run `python3 tests/tools/test_module_registry.py` and `texlua tests/tools/test_module_loader.lua` (or a supported Lua interpreter). Keep canonical module names stable and never register a second independent loader for a relocated module.
