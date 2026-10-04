# YamlBeef status

Last reviewed: 2026-10-04.

## Verification baseline

| Check | Expected result |
|-------|-----------------|
| `beefbuild -test` (Debug checks) | 38/38 pass |
| `beefbuild -test -config=TestRelease` (Release settings) | 38/38 pass |
| `bash ./test-leaks.sh` | 38/38 under LeakSanitizer, no leaks |
| `bash ./win-test.sh` | 38/38 in Test and TestRelease (Proton-hosted Windows BeefBuild) |
| FormatCore's `tools/sync.sh <this repository> --check` | The vendored copies and AGENTS.md's shared block match FormatCore |
| `bash ./test-yaml-suite.sh` (Debug and `BIN=./build/Release_Linux64/YamlTester/YamlTester`) | 402/402 in `events`, `stream1`, `stream16`, `document-events`, `document-stream16` (308 valid cases' events byte for byte) and `json` (279/279 `in.json` equal); 94 error cases rejected with their golden first line (`tests/errors/`) in every mode; empty `tests/expected-failures.txt` and `tests/suites-skip.txt`; 15/94 error cases print other events before the error than the reference parser (informational) |
| `bash ./test-yaml-schema.sh` (both binaries) | yaml-test-schema: core 245 valid + 42 error, json 203 + 84, failsafe 191 + 96, yaml11 272 + 15 entries; one expected mismatch (`tests/schema-expected.txt`: the data contradicts itself on json `!!float 3.3e+3`) |
| `bash ./test-yaml-corpus.sh` (both binaries) | 5,319 files: the 2 invalid ones rejected, the 6 with duplicate keys rejected by documents, stream and memory reads identical, documents print the reader's events, 7 files not representable as JSON (`{{placeholder}}` flow-mapping keys) |
| `tests/fetch-suites.sh` | yaml-test-suite data-2022-01-17 (402 cases) and source, yaml-spec, yaml-test-schema, nine corpora (5,319 files), pinned |
| `bench/compare/run.sh` | 25 implementations across eight tracks (`docs/plan.md` §2.3); first run 2026-10-03, 47 slow-library cells `~`; glaze added by `ONLY` reruns under high load (its figures vary up to 2×) |

`beefbuild -test` does not rebuild `YamlTester`: run `beefbuild` (and `beefbuild -config=Release`) before
the scripts.

A cross-check of `-json` against eemeli/yaml 2.9.1 over the corpora (not a script: informational, 2026-10-04)
agreed on 5,302 files; the 8 differences are eemeli's (`!!binary` decoded, resolved values as keys, a
63-bit integer rounded through a double), none a resolution bug here.

## Feature status

| Area | State |
|------|-------|
| Workspace on FormatCore, vendored tools | Done |
| Research: spec reference, test suites, implementation survey, benchmark | Done (`docs/`, `bench/compare/`) |
| Phase 1: `YamlReader` (events), `YamlText`, warnings, `test-yaml-suite.sh` | Done (2026-10-03) |
| Phase 2: `YamlDocument`, `YamlStream`, `YamlNode`; Core/JSON/failsafe/1.1 resolution; duplicate keys; aliases with an expansion budget; `WriteJson`; `test-yaml-schema.sh`, `test-yaml-corpus.sh` | Done (2026-10-04) |
| Phases 3–7 | Planned: `docs/plan.md` §6 |

## Open items

| ID | Item | Size |
|----|------|------|
| P3 | Phase 3: speed (benchmark columns, `bench/instructions.sh`, profiling); the reader and document were written for correctness first: values are copied into the event text and the document arena, every implicit key is read twice, key lookup is a scan | L |
| F1 | FormatCore: first-character encoding detection (`plan.md` §5); phase 4 | S |
| R1 | Stream memory: the window keeps each reader step whole, so a long multi-line scalar or block scalar is held in the stream buffer until it ends (bounded by MaxTokenBytes when set); phase 4 | S |
| D1 | Document positions: a document keeps byte offsets only, so errors found after reading (JSON output: a cyclic alias, a collection key, an invalid value) report line 0. Positions are phase 4 (`YamlNode.Offset` is there) | S |
| D2 | `DuplicateKeys = LastWins/FirstWins` remove the dropped entry; an anchor inside it stays defined for later aliases, which then refer to a removed node (invalid handle) | S |
| D3 | Collection keys are equal only to themselves (the same node through an alias); structural comparison of collection keys (`? [a]` twice) is not done (spec-reference §9: "only when enabled, cost") | S |
| M1 | Merge keys `<<` (`plan.md` §9 Q1): not applied anywhere yet; the document keeps them as written (phase 7 unless wanted earlier) | M |
| Q | Open questions for the author (`plan.md` §9); the choices made are below | — |

### Choices made, for the author to confirm

| Choice | What was done | Where |
|---|---|---|
| `MaxDepth` default (§9 Q5) | 512 (`YamlReadConfig.MaxDepth`; 0 = unlimited) | Confirmed by the author 2026-10-03 |
| Warnings | `YamlReader.Warnings` for `%YAML 1.1`, `%YAML 1.x` with x > 2, reserved directives, a top-level indentation indicator | Agreed by the author 2026-10-03 |
| Top-level block scalar indentation indicator (`--- |1`) | The grammar's reading (column −1), with a warning; libyaml and PyYAML count from 0 | The author left it to judgment |
| `\u` surrogate escapes | A pair is one code point; a lone or inverted one is an `InvalidEscape` | Agreed by the author 2026-10-03 |
| Where characters are validated | While scanning (`YamlText.ValidatesUpFront` false): errors in document order, identical from memory and streams | The author left it to judgment |
| A last line without a line break | Ends with a line break all the same (`|\n  text∎` is `"text\n"`): the suite's reading | Required by the suite |
| `%` escapes in tags | Decoded (`!e!tag%21` is `...tag!`): the suite's reading | Required by the suite |
| `%YAML 1.1` documents (§9 Q2) | `YamlReadConfig.Yaml11Directive` (default on): such a document resolves with the 1.1 schema when Schema is Core (ruamel.yaml, eemeli/yaml); off, the directive only warns | Phase 2 default, to confirm |
| Duplicate keys (§9 Q3) | `YamlReadConfig.DuplicateKeys = Error` by default (LastWins, FirstWins, KeepAll as options); keys compared as resolved values under the document's schema (`1` = `0x1`, `a` = `"a"`, `~` = empty), collections by identity; the error is at the second key. The reader reports every key; the suite's document modes run with `-dup keep` (2JQS has two empty keys) | Phase 2 default, to confirm |
| Alias expansion budget (§9 Q5) | `YamlReadConfig.MaxAliasExpansion`: nodes produced through aliases wherever they are copied (JSON output now; typed mapping and merges later); 0 = automatic, max(10,000, 10 × the document's nodes), -1 = unlimited. Cycles are legal in documents and a `CyclicAlias` error when copied | Phase 2 default, to confirm |
| The JSON schema and empty or unmatched plain scalars | Strings (`True`, the empty scalar), as yaml-test-schema has it; spec-reference §10.2 said "error" | Required by the schema data |
| JSON output | One compact JSON text per document; keys are the key's text (`0x1F: a` is `"0x1F"`, `~:` is `"~"`), as test-suites.md §7.4 leaves to us; `!!binary` and other unresolved tags as their text; ±∞ and NaN as the strings `.inf`, `-.inf`, `.nan`; integers of any size exactly | Phase 2 |
| Undefined aliases | A document rejects them (`UndefinedAlias`, at the alias); the reader reports them as events (the suite has no such case) | Phase 2 (closes phase 1's A1) |
