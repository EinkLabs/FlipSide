# FlipSide developer tests

Never loaded by KOReader. Run from the plugin root with Python 3.9+ and TeX Live's `texlua` and `lualibs.lua`.

- `regression/ai/{auto,batch,auth,providers,definitions,context}`: AI subsystems.
- `regression/{cards,dictionary,review,ui}`: card, dictionary and UI integration.
- `fixtures/`: shared fixtures, not standalone tests.
- `tools/`: validation, loader, native dialog checks and host regression runner.

```sh
python3 tests/tools/run_regression.py --jobs 2 --report /tmp/flipside-regression.json
python3 tests/tools/test_module_registry.py
texlua tests/tools/test_module_loader.lua
texlua tests/tools/test_questionless_confirm.lua
python3 tests/tools/test_structure.py
python3 tests/tools/validate_structure.py .
```

For one test: `texlua tests/tools/regression_bootstrap.lua tests/regression/ai/providers/phase1.lua` (in an isolated copy). The full runner automatically creates separate copies with independent temporary locations, maps all 100 original test IDs through the manifest, includes new regression scripts, and checks unresolved baseline failures by exact message and exit code after path normalization. The historical floating review menu failure was resolved after stage 11: that test must now pass; the original baseline evidence remains unchanged. Missing tests and unexpected failures block release. Fixtures are not executed independently. Do not run against real user data. Passing the runner does not mean every test passed or certify hardware behavior.

Place future regressions in their domain; helpers belong in fixtures or tools. Update the manifest and approved plan. Historical commands reflect their original version; see `docs/history/README.md`.
