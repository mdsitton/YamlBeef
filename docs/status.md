# YamlBeef status

Last reviewed: 2026-10-03.

## Verification baseline

| Check | Expected result |
|-------|-----------------|
| `beefbuild -test` (Debug checks) | 1/1 pass (smoke test, reaching FormatCore) |
| `beefbuild -test -config=TestRelease` (Release settings) | 1/1 pass |
| FormatCore's `tools/sync.sh <this repository> --check` | The vendored copies and AGENTS.md's shared block match FormatCore |
| `tests/fetch-suites.sh` | yaml-test-suite data-2022-01-17 (402 cases) and source, yaml-spec, yaml-test-schema, nine corpora (5,319 files), pinned |
| `bench/compare/run.sh` | 25 implementations across eight tracks (`docs/plan.md` §2.3); first run 2026-10-03, 47 slow-library cells `~`; glaze added by `ONLY` reruns under high load (its figures vary up to 2×) |

## Feature status

| Area | State |
|------|-------|
| Workspace on FormatCore, `YamlTester` stub, vendored tools | Done |
| Research: spec reference, test suites, implementation survey, benchmark | Done (`docs/`, `bench/compare/`) |
| Everything else | Planned: `docs/plan.md` §3 and §6 |

## Open items

| ID | Item | Size |
|----|------|------|
| F1 | FormatCore: first-character encoding detection (`plan.md` §5) | S |
| P1 | Phase 1: reader and suite runner (`plan.md` §6) | L |
| Q | Open questions for the author (`plan.md` §9) | — |
