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
| `bench/compare/run.sh` | 25 implementations across eight tracks (`docs/plan.md` §2.3); first run 2026-10-03, 47 slow-library cells `~`; glaze added by `ONLY` reruns under high load (its figures vary up to 2×); YamlBeef's events, tree and suite columns by `ONLY='YamlBeef.*'` (2026-10-04, load average 17.5–18.4, 0 cells `~`; build the harness with `bash bench/compare/build.sh beef`) |
| `bash bench/instructions.sh` (after `build.sh beef`) | Instructions per input byte of the harness's events, stream and tree passes (the table below); compare before and after every reader or document change |

`beefbuild -test` does not rebuild `YamlTester`: run `beefbuild` (and `beefbuild -config=Release`) before
the scripts.

A cross-check of `-json` against eemeli/yaml 2.9.1 over the corpora (not a script: informational, 2026-10-04)
agreed on 5,302 files; the 8 differences are eemeli's (`!!binary` decoded, resolved values as keys, a
63-bit integer rounded through a double), none a resolution bug here.

## Speed (phase 3)

`bench/compare/results.md`, MB/s (YamlBeef settled at load average 17.5–18.4; the others from the
2026-10-03 run):

| input | YamlBeef events | libyaml | libfyaml | YamlBeef tree | rapidyaml Tree | libyaml document | libfyaml document |
|---|---:|---:|---:|---:|---:|---:|---:|
| k8s | 473.3 | 108.3 | 85.5 | 291.5 | 187.6 | 98.4 | 76.1 |
| openapi | 317.4 | 82.0 | 85.8 | 204.0 | 143.2 | 71.3 | 52.6 |
| helm | 671.4 | 155.6 | 190.6 | 448.1 | 379.5 | 133.4 | 95.0 |
| compose | 225.9 | 67.1 | 56.2 | 161.4 | 85.2 | 47.4 | 31.9 |
| ansible | 196.5 | 65.3 | 54.6 | 95.3 | 100.4 | 45.7 | 33.7 |
| workflows | 385.5 | 98.9 | 90.8 | 177.1 | 344.9 | 80.9 | 62.2 |
| config | 185.7 | 72.8 | FAIL | 155.9 | 144.0 | 65.4 | FAIL |
| flow | 137.3 | 59.7 | 51.4 | 125.6 | 97.5 | 48.1 | 34.1 |
| text | 323.9 | 124.3 | 81.4 | 331.5 | 270.6 | 119.8 | 122.6 |
| anchors | 145.3 | 63.4 | FAIL | 112.5 | 159.4 | 45.5 | FAIL |
| multidoc | 137.5 | 60.9 | FAIL | 118.5 | 94.8 | 46.4 | FAIL |
| deep | 168.0 | 83.8 | FAIL | 208.1 | 97.6 | 68.8 | FAIL |
| small | 122.8 | 40.3 | FAIL | 92.4 | 138.6 | 37.8 | FAIL |
| deployments | 197.1 | 64.3 | 53.3 | 136.4 | 102.8 | 42.4 | 30.3 |

Against plan.md §6's targets: events at least 3× libyaml on k8s, openapi, helm, compose, ansible,
workflows, small and deployments (3.0–4.4×), 2.0–2.6× on the generated config, flow, text, anchors,
multidoc and deep; 250 MB/s or more on k8s, openapi, helm, workflows and text. The tree is at least 2×
libyaml's document on every input (2.1–4.4×) and ahead of rapidyaml's tree on 10 of 14 (behind on ansible,
workflows, anchors and small). Every YamlBeef cell keeps every check on (duplicate keys, the 1024
rule, tabs, depth).

`bash bench/instructions.sh` (instructions per input byte; before phase 3's changes → now):

| input | events | stream | tree |
|---|---:|---:|---:|
| k8s | 35.50 → 21.56 | 45.71 → 29.30 | 49.31 → 32.50 |
| openapi | 52.41 → 28.89 | 64.93 → 37.95 | 67.86 → 43.92 |
| helm | 26.99 → 15.62 | 35.26 → 21.31 | 33.08 → 22.06 |
| config | 63.72 → 33.74 | 76.82 → 44.37 | 73.31 → 42.04 |
| flow | 93.67 → 53.96 | 106.96 → 64.50 | 110.62 → 69.35 |
| text | 35.48 → 21.36 | 42.87 → 27.45 | 34.68 → 22.22 |
| anchors | 80.79 → 47.23 | 96.98 → 61.26 | 103.68 → 64.89 |
| multidoc | 83.95 → 44.30 | 100.00 → 57.79 | 116.75 → 55.00 |
| deep | 59.81 → 31.43 | 70.76 → 39.26 | 70.46 → 42.01 |
| compose | 79.85 → 43.94 | 91.61 → 52.46 | 118.02 → 60.09 |
| ansible | 72.90 → 41.43 | 88.68 → 54.02 | 110.76 → 56.72 |
| deployments | 78.63 → 46.32 | 95.85 → 60.48 | 112.49 → 65.81 |
| small | 97.17 → 55.90 | 115.55 → 70.44 | 152.42 → 80.26 |
| workflows | 41.09 → 23.47 | 48.71 → 28.26 | 54.23 → 31.59 |

(The "before" stream column also counted a copy of the input per run that the harness no longer makes.)

## Feature status

| Area | State |
|------|-------|
| Workspace on FormatCore, vendored tools | Done |
| Research: spec reference, test suites, implementation survey, benchmark | Done (`docs/`, `bench/compare/`) |
| Phase 1: `YamlReader` (events), `YamlText`, warnings, `test-yaml-suite.sh` | Done (2026-10-03) |
| Phase 2: `YamlDocument`, `YamlStream`, `YamlNode`; Core/JSON/failsafe/1.1 resolution; duplicate keys; aliases with an expansion budget; `WriteJson`; `test-yaml-schema.sh`, `test-yaml-corpus.sh` | Done (2026-10-04) |
| Phase 3: speed: the benchmark's YamlBeef columns (events, tree, suite), `bench/instructions.sh`, the reader's and document's fast paths (`docs/architecture.md` §3 Speed, §4 Building fast) | Done (2026-10-04) |
| Phases 4–7 | Planned: `docs/plan.md` §6 |

## Open items

| ID | Item | Size |
|----|------|------|
| P4 | Phase 4: encodings, positions, limits, streams, collect-errors (`plan.md` §6) | L |
| S1 | Speed left on the table: the events target (3× libyaml) is not met on the generated config, flow, text, anchors, multidoc and deep inputs (2.0–2.6×); the per-scalar and per-step overhead dominates there (`ScanPlain`'s setup, `Step` dispatch). Stream reads cost 6–15 instructions per byte more than memory (the buffered cursor's refills and line counting: phase 4). `YamlNode[key]` is a scan of the mapping (an index for large mappings is open) | M |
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
