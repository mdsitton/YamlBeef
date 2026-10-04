# YamlBeef status

Last reviewed: 2026-10-03.

## Verification baseline

| Check | Expected result |
|-------|-----------------|
| `beefbuild -test` (Debug checks) | 29/29 pass |
| `beefbuild -test -config=TestRelease` (Release settings) | 29/29 pass |
| `bash ./test-leaks.sh` | 29/29 under LeakSanitizer, no leaks |
| `bash ./win-test.sh` | 29/29 in Test and TestRelease (Proton-hosted Windows BeefBuild) |
| FormatCore's `tools/sync.sh <this repository> --check` | The vendored copies and AGENTS.md's shared block match FormatCore |
| `bash ./test-yaml-suite.sh` (Debug and `BIN=./build/Release_Linux64/YamlTester/YamlTester`) | 402/402 in `events`, `stream1`, `stream16`: 308 valid cases' events byte for byte, 94 error cases rejected with their golden first line (`tests/errors/`); empty `tests/expected-failures.txt` and `tests/suites-skip.txt`; 15/94 error cases print other events before the error than the reference parser (informational) |
| Corpus well-formedness (no script yet: phase 2) | Of 5,319 files, exactly the 2 expected invalid ones are rejected (`test-suites.md` §5); memory and 16-byte stream reads print the same events for every file |
| `tests/fetch-suites.sh` | yaml-test-suite data-2022-01-17 (402 cases) and source, yaml-spec, yaml-test-schema, nine corpora (5,319 files), pinned |
| `bench/compare/run.sh` | 25 implementations across eight tracks (`docs/plan.md` §2.3); first run 2026-10-03, 47 slow-library cells `~`; glaze added by `ONLY` reruns under high load (its figures vary up to 2×) |

`beefbuild -test` does not rebuild `YamlTester`: run `beefbuild` (and `beefbuild -config=Release`) before
the suite scripts.

## Feature status

| Area | State |
|------|-------|
| Workspace on FormatCore, vendored tools | Done |
| Research: spec reference, test suites, implementation survey, benchmark | Done (`docs/`, `bench/compare/`) |
| Phase 1: `YamlReader` (events), `YamlText`, warnings, `YamlTester -events/-stream N`, `test-yaml-suite.sh` | Done: 402/402 from memory and through 1- and 16-byte streams (`docs/architecture.md`) |
| Phases 2–7 | Planned: `docs/plan.md` §6 |

## Open items

| ID | Item | Size |
|----|------|------|
| F1 | FormatCore: first-character encoding detection (`plan.md` §5); phase 4 | S |
| P2 | Phase 2: document, schemas, JSON output, corpus script (`plan.md` §6) | L |
| A1 | Undefined aliases (`*x` without `&x` before it) are not rejected by the reader: the suite has no such case, and the composer (phase 2) keeps the anchor table; decide then whether the reader checks them too (a per-document name set) | S |
| R1 | Stream memory: the window keeps each reader step whole, so a long multi-line scalar or block scalar is held in the stream buffer until it ends (bounded by MaxTokenBytes when set). Releasing lines already copied into the event text needs error positions that do not point back into them; phase 4 (streams, limits) | S |
| Q | Open questions for the author (`plan.md` §9); the choices phase 1 made are below | — |

### Choices made in phase 1, for the author to confirm

| Choice | What was done | Where |
|---|---|---|
| `MaxDepth` default (§9 Q5) | 512 (`YamlReadConfig.MaxDepth`; 0 = unlimited) | Confirmed by the author 2026-10-03 |
| Warnings | `YamlReader.Warnings` (a list of `YamlWarning`: kind, message, position) for `%YAML 1.1`, `%YAML 1.x` with x > 2, reserved directives and a top-level indentation indicator; `YamlTester -warnings` prints them | Agreed by the author 2026-10-03 |
| Top-level block scalar indentation indicator (`--- |1`) | The grammar's reading (column −1: `|1` takes content from column 0), with a warning; libyaml and PyYAML count from 0. The suite has no case | The author left it to judgment; revisit if users report it |
| `\u` surrogate escapes | A high-low pair is one code point; a lone or inverted one is an `InvalidEscape` | Agreed by the author 2026-10-03 |
| Where characters are validated | While scanning (`YamlText.ValidatesUpFront` is false), as JsonBeef: errors come in document order, the same from memory and streams; quoted scalars take any non-C0 character, everything else only printable ones | The author left it to judgment |
| A last line without a line break | Ends with a line break all the same (`|\n  text∎` is `"text\n"`), as the suite (L24T/01, JEF9/02) and eemeli/yaml read it; PyYAML gives `"text"` | Required by the suite |
| `%` escapes in tags | Decoded (`!e!tag%21` is `...tag!`), as libyaml and the suite (6CK3) do, though §5.6 says to keep them | Required by the suite |
