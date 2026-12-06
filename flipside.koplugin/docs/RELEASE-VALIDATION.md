# FlipSide 2.1.0 candidate validation

Based on Stage 4.5.97. Only version labels and release documentation have been changed. Final hardware acceptance is pending, native LuaJIT is unavailable, and the historical runner is blocked by the missing mapped test `ai/tests/advanced_contract.lua`. See the architecture changelog for host results.

---

# Release acceptance — FlipSide 2.0.0

See [release notes](RELEASE-NOTES.md) for the recorded development and physical test results. The maintainer subsequently confirmed the final visual correction of Delete ALL and the review counter.

Before updating, close KOReader, back up settings and databases, and keep the previous plugin. Use isolated cloud destinations and disposable cards for destructive tests. After updating, verify startup, review, meanings and preferences, then check sync before using real data across devices.

For developers: [test instructions](../tests/README.md) and [architecture](architecture/ARCHITECTURE.md). Host tests cannot certify native rendering, live provider access or battery use.

### Stage 4.5.44 host validation
The targeted production renderer/bridge test exercises six screen/font configurations, all three labeled review models, mixed model histories, excluded hidden/undone/archived events, empty and long histories, learning statuses, ring ink bounds and gap, enlarged ring and fonts against Stage 4.5.43, exact parent geometry, scoped dismissal and the actual Flashcards adapter's Adaptive phase/provider. Seventeen of eighteen standalone Lua tests passed with TexLua; `test_review_integration.lua:25` fails identically on the unmodified base. Seven Python tests passed. Syntax and structural checks passed (126 Lua files / 249 files). Full historical regression remains unavailable in the compact distribution; native LuaJIT and physical rendering are not certified. Test records are synthetic; no user databases were edited.
