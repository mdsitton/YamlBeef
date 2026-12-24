# YamlBeef status

Last reviewed: 2026-12-23.

## Verification baseline

| Check | Expected result |
|-------|-----------------|
| `beefbuild -test` (Debug checks) | 111/111 pass |
| `beefbuild -test -config=TestRelease` (Release settings) | 111/111 pass |
| `bash ./test-leaks.sh` | 111/111 under LeakSanitizer, no leaks |
| `bash ./win-test.sh` | 111/111 in Test and TestRelease (Proton-hosted Windows BeefBuild) |
| `bash ./test-codegen.sh` (vendored from FormatCore) | 22/22 `[YamlObject]` fixtures in `tests/codegen`: 8 build, 14 stop with their message |
| FormatCore's `tools/sync.sh <this repository> --check` | The vendored copies and AGENTS.md's shared block match FormatCore |
| `bash ./test-yaml-suite.sh` (Debug and `BIN=./build/Release_Linux64/YamlTester/YamlTester`) | 402/402 in `events`, `stream1`, `stream16`, `document-events`, `document-stream16`, `collect`, `stream-collect`, `document-collect` (308 valid cases' events byte for byte; error cases' events balanced) and `json` (279/279 `in.json` equal); `emit` and `canonical` 308/308 (the output reads back to the same events up to styles, and the same data and JSON), `narrow` and `narrow-canonical` the same with lines folded at 8 columns (`-width 8`), `parse-out` 306/308 (4ABK's and DK95/07's suite files write `null` for an empty scalar: `tests/expected-failures.txt`), `preserve` 308/308 byte for byte; 94 error cases rejected with their golden first line (`tests/errors/`) in every mode; empty `tests/suites-skip.txt`; 15/94 error cases print other events before the error than the reference parser (informational) |
| `bash ./test-yaml-schema.sh` (both binaries) | yaml-test-schema: core 245 valid + 42 error, json 203 + 84, failsafe 191 + 96, yaml11 272 + 15 entries; one expected mismatch (`tests/schema-expected.txt`: the data contradicts itself on json `!!float 3.3e+3`) |
| `bash ./test-yaml-corpus.sh` (both binaries) | 5,319 files: the 2 invalid ones rejected, the 6 with duplicate keys rejected by documents, Prometheus's `labelmap.bad.yml` (`!!binary` that is not base64) an InvalidValue in JSON output, stream, collect and memory reads identical, PreserveStyle writes every file back byte for byte, `-emit`, `-emit -width 20` and `-emit -canonical` read back to the same events and JSON, documents print the reader's events, 7 files not representable as JSON (`{{placeholder}}` flow-mapping keys) |
| `bash ./test-yaml-fuzz.sh` (Debug with seed 1, Release with `BIN=… bash ./test-yaml-fuzz.sh 2`) | 1,527 mutants of the suite and a corpus sample each: no crash or timeout, balanced events, memory and 1-byte streams agree, the first collected error is the plain read's |
| `bash ./test-yaml-edits.sh` (both binaries) | 4,592 runs (574 files: every valid suite case and every 20th corpus file, seeds 1–8): random edits with PreserveStyle (every scalar and collection style, tags, anchors, aliases and comments included; duplicate keys kept, or dropped with two seeds in five; merge keys read as ordinary keys) read back to the edited document, and the comment set last is found; 30 seeds (17,220 runs) also passed |
| `tests/fetch-suites.sh` | yaml-test-suite data-2022-01-17 (402 cases) and source, yaml-spec, yaml-test-schema, nine corpora (5,319 files), pinned |
| `bench/compare/run.sh` | 25 implementations across eight tracks (`docs/plan.md` §2.3); first run 2026-10-03, 47 slow-library cells `~`; glaze added by `ONLY` reruns under high load (its figures vary up to 2×); YamlBeef's events, tree and suite columns by `ONLY='YamlBeef.*'` (2026-10-04, load average 17.5–18.4, 0 cells `~`), its emit, roundtrip and preserve columns likewise (2026-10-05, load average 19.5, 0 cells `~`), its typed column (2026-10-05, load average 35, 0 cells `~`); build the harness with `bash bench/compare/build.sh beef` |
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

Typed (deployments, `TRACKS=typed ONLY='YamlBeef.*'`, 2026-10-05, load average 9–13, 0 cells `~`):
YamlBeef [YamlObject] 85.6 MB/s; the others' column, from 2026-10-03 at load about 6: rapidyaml 119.7,
glaze 77.0, serde_yaml 31.6, Jackson 24.5 (the check lines are identical). The typed pass costs 106
instructions per input byte, 73 of them the tree it reads from (open item S4).

Writing (`TRACKS='emit roundtrip preserve' ONLY='YamlBeef.*' bash run.sh`, 2026-10-05 after the emitter's
tuning, load average 9–13, 0 cells `~`; the others from earlier runs):

| input | YamlBeef emit (MB/s out) | rapidyaml | libyaml | YamlBeef round trip | rapidyaml | libyaml | YamlBeef PreserveStyle | rapidyaml (no comments) | libfyaml |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| k8s | 277.6 | 1760.5 | 226.7 | 184.9 | 157.3 | 78.2 | 268.0 | 153.4 | 42.0 |
| openapi | 284.1 | 1073.1 | 139.6 | 165.3 | 115.1 | 50.5 | 192.0 | 125.9 | 25.0 |
| helm | 185.1 | 616.0 | 104.3 | 376.2 | 333.7 | 125.4 | 386.0 | 330.2 | FAIL |
| compose | 166.9 | 633.4 | 101.4 | 107.3 | 75.7 | 41.7 | 135.0 | 74.6 | 22.2 |
| ansible | 175.4 | 619.8 | 95.3 | 100.5 | 86.5 | 42.5 | 130.8 | 86.9 | FAIL |
| workflows | 194.2 | 691.4 | 98.6 | 206.1 | 268.9 | 70.3 | 236.9 | 268.6 | FAIL |
| config | 182.1 | 655.3 | 109.6 | 98.0 | 100.1 | 40.2 | 154.1 | 115.8 | FAIL |
| text | 258.3 | FAIL | FAIL | 155.9 | FAIL | FAIL | 328.4 | FAIL | FAIL |
| anchors | 152.9 | 537.9 | 94.9 | 76.5 | 116.8 | 36.6 | 104.1 | 99.6 | FAIL |

YamlBeef's PreserveStyle is the only preserving round trip whose output equals its input on every
input, and the fastest of them on 8 of 9 (rapidyaml, which keeps no comments, on workflows); its round
trip is ahead of every other but on workflows, config and anchors (rapidyaml). The emitter writes 128–284
MB/s, ahead of libyaml everywhere and far behind rapidyaml's (open item S3). The emitter's tuning
(indentation and quoted runs appended whole, a byte table for plain scalars, ASCII skipped eight bytes at
a time in the UTF-8 check) took it from 54 to 29 instructions per input byte on k8s (`MODES=emit bash
bench/instructions.sh`; 62 → 40 config, 75 → 57 flow, 50 → 36 text).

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

Phase 4 (transcoding cursors, limits, positions, collect-errors; phase 3 → now):

| input | events | stream | tree |
|---|---:|---:|---:|
| k8s | 21.56 → 21.83 | 29.30 → 29.69 | 32.50 → 32.96 |
| openapi | 28.89 → 29.25 | 37.95 → 38.44 | 43.92 → 44.55 |
| helm | 15.62 → 15.77 | 21.31 → 21.61 | 22.06 → 22.31 |
| config | 33.74 → 34.13 | 44.37 → 44.91 | 42.04 → 42.72 |
| flow | 53.96 → 54.84 | 64.50 → 65.09 | 69.35 → 70.72 |
| text | 21.36 → 21.80 | 27.45 → 27.75 | 22.22 → 22.73 |
| anchors | 47.23 → 47.83 | 61.26 → 61.97 | 64.89 → 65.91 |
| multidoc | 44.30 → 44.91 | 57.79 → 58.54 | 55.00 → 56.16 |
| deep | 31.43 → 31.93 | 39.26 → 39.82 | 42.01 → 42.81 |
| compose | 43.94 → 44.66 | 52.46 → 53.45 | 60.09 → 61.42 |
| ansible | 41.43 → 42.05 | 54.02 → 54.82 | 56.72 → 57.91 |
| deployments | 46.32 → 47.00 | 60.48 → 61.22 | 65.81 → 67.04 |
| small | 55.90 → 57.63 | 70.44 → 102.75 | 80.26 → 86.18 |
| workflows | 23.47 → 23.85 | 28.26 → 32.15 | 31.59 → 32.57 |

Phase 5 (each event's source range for PreserveStyle; the document's capture branch), k8s: events 21.83 →
22.70, stream 29.69 → 30.62, tree 32.96 → 34.68; small: 57.63 → 60.15 / 102.75 → 105.45 / 86.18 → 91.17;
4–5% across the inputs. The two range stores alone measured as nothing; the record's size was not it
either (back to 40 bytes since, unchanged counts): `AddNodeEvent` stopped being inlined (open item S1).

Phases 6 and 7 (merge-key flagging per key, merge values and standard collection tags checked when a
collection ends), k8s tree 34.68 → 35.37 (2%); events unchanged.

2026-12's fixes (limits, seeded and shared keys, 32-bit lengths, the value flag), against the version before
them on FormatCore 0.1.7: events within 1%, stream within 1%, tree from 8% fewer (openapi) to 2% more
(small, deployments), typed +2.5%, emit +1% at most but small (+1.5%). A check per scalar for its 32-bit
length had cost the events pass 5–14%, by what it did to inlining: it is where the input grows now.

Phase 4: 1–2% on the whole: the gated checks per step and node. The memory cursor itself costs nothing (measured with
the plain `ByteCursor` swapped back: identical counts). The `small` stream column (a batch of 1,000
small files, one stream each) pays a per-stream setup of the transcoding stream cursor (open item S2).

## Feature status

| Area | State |
|------|-------|
| Workspace on FormatCore, vendored tools | Done |
| Research: spec reference, test suites, implementation survey, benchmark | Done (`docs/`, `bench/compare/`) |
| Phase 1: `YamlReader` (events), `YamlText`, warnings, `test-yaml-suite.sh` | Done (2026-10-03) |
| Phase 2: `YamlDocument`, `YamlStream`, `YamlNode`; Core/JSON/failsafe/1.1 resolution; duplicate keys; aliases with an expansion budget; `WriteJson`; `test-yaml-schema.sh`, `test-yaml-corpus.sh` | Done (2026-10-04) |
| Phase 3: speed: the benchmark's YamlBeef columns (events, tree, suite), `bench/instructions.sh`, the reader's and document's fast paths (`docs/architecture.md` §3 Speed, §4 Building fast) | Done (2026-10-04) |
| Phase 4: UTF-16/32 (FormatCore 0.1.3's first-character detection), positions (`YamlNode.TryGetPosition`, `YamlReadConfig.Positions` for streams), limits (`MaxDocuments`, `MaxNodes`, `MaxScalarBytes`, `YamlReadConfig.Untrusted`), collect-errors (`CollectErrors`, `MaxErrors`, `YamlDocument.Errors`, `YamlStream.Errors`), `test-yaml-fuzz.sh` (`docs/architecture.md` §3 Encodings, Limits, Collect-errors; §4 Positions) | Done (2026-10-04) |
| Phase 5: `YamlWriter` and normalized `Write`, PreserveStyle (byte for byte, edits spliced in), the mutation API, comments; suite modes emit, canonical, parse-out, preserve; `test-yaml-edits.sh`; the benchmark's emit, roundtrip and preserve columns (`docs/architecture.md` §5) | Done (2026-10-04) |
| Phase 6: `[YamlObject]` on FormatCore's Planner (`YamlSerializer`, `YamlBind`, converters, naming, Strict, OmitNulls, aliases copied within the budget), the codegen fixtures, the benchmark's typed column (`docs/architecture.md` §6) | Done (2026-10-05) |
| Phase 7: merge keys (`MergeKeys`, applied in lookups, JSON and typed reads), lenient mode (`Lenient`), YAML 1.1's `!!timestamp`, `!!binary`, `!!set`, `!!omap`, `!!pairs` (`docs/architecture.md` §7) | Done (2026-10-05) |

## Open items

| ID | Item | Size |
|----|------|------|
| T1 | Typed mapping: no `JsonWrite(node)`-style update of a document from an object (YamlWrite writes events), no fixed arrays | M |
| T2 | Errors of typed reads do not name their source: `YamlSerializer.ReadFile` gives `3:14: /db/pool_size: ...` without the path, and `YamlReadConfig.SourceName` is only in syntax errors | S |
| L1 | Lenient mode covers indentation inside flow collections and quoted scalars (what libyaml and PyYAML accept of the suite's error cases, but comments without a space before them: SU5Z, 9JBA, CVW2, X4QW; a trailing directive without `...`: EB22, RHX7, 9HCY, MUS6; `[-]`: YJV2, G5U8; an empty folded scalar's over-indented line: S98Z), which stay errors | S |
| S4 | Typed reads: 106 instructions per byte on deployments (was 116: `YamlBind` reads records directly, tells nulls without resolving strings, and keys switch on their length first), over the tree's 73 it is built from: the rest is creating and deleting the objects and Strings. Reading straight from events would skip the tree | S |
| S3 | Emitter speed: 128–284 MB/s of output (30–58 instructions per input byte; `Width`'s check added 0.2–1%) against rapidyaml's 478–1760; what is left is per token: single-character appends, IsRetyped through the resolver for every Auto string, a scope String per quoted scalar | M |
| E1 | Emitter: no `%TAG` handles for output; the yaml-test-schema "dumped" column is not checked (the writer keeps a value's text, `0x1F` stays `0x1F`) | S |
| E2 | PreserveStyle: UTF-16/32 input is written back as UTF-8. A root in flow style with a byte order mark after it does not read back when it becomes a block collection. The comment set on a collection whose last entry is new goes with the entry it ended in; a comment set on the first key of an item (`- a: 1`) has no place (`SetCommentBefore` returns false) | S |
| P1 | `TryGetPosition` for every node of a document that is one long line is quadratic (40,000 nodes: 0.2 s): FormatCore's `LineIndex` counts the characters from the line's start each time | S |
| A1 | Typed reads with an allocator: types with `~ delete _` fields crash when the allocator frees by itself (documented; what to do about it is open in FormatCore, its B6) | S |
| S1 | Speed left on the table: the events target (3× libyaml) is not met on the generated config, flow, text, anchors, multidoc and deep inputs (2.0–2.6×); the per-scalar and per-step overhead dominates there (`ScanPlain`'s setup, `Step` dispatch). Stream reads cost 6–10 instructions per byte more than memory (the cursor's refills and line counting). `YamlNode[key]` is a scan of the mapping (an index for large mappings is open). Phase 5's 4–5% on events is `AddNodeEvent` no longer inlined (8.6% of the events pass on k8s; forcing `[Inline]` costs more): the event record's size was not it (shrunk from 48 to 40 bytes since, positions relative to the step's start, with no change in instructions) | M |
| S2 | A stream read's setup: the `small` batch's stream column went from 70 to 103 instructions per byte with the transcoding stream cursor (its per-stream start: detection and the decode state), where memory reads did not move; worth finding for many small streams | S |
| R1 | Stream memory: the window keeps each reader step whole, so a long multi-line scalar or block scalar is held in the stream buffer until it ends (bounded by MaxTokenBytes when set) | S |
| C1 | Collect-errors' recovery is by line: a second error on an error's line is not reported, and a sequence entry that failed is left out rather than given an empty node. Recovery in long flow collections spread over lines closes them at the first error (later lines then report indentation errors) | S |
| D3 | Collection keys are equal only to themselves (the same node through an alias); structural comparison of collection keys (`? [a]` twice) is not done (spec-reference §9: "only when enabled, cost") | S |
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
| Duplicate keys (§9 Q3) | `YamlReadConfig.DuplicateKeys = Error` by default (LastWins, FirstWins, KeepAll as options); keys compared as resolved values under the document's schema (`1` = `0x1`, `a` = `"a"`, `~` = empty), collections by identity; the error is at the second key. An alias to a node of a dropped entry (LastWins, FirstWins), as one to a node an edit removes, keeps its value: the first such alias becomes a copy carrying the anchor, later ones refer to it. The reader reports every key; the suite's document modes run with `-dup keep` (2JQS has two empty keys) | Phase 2 default, to confirm |
| Alias expansion budget (§9 Q5) | `YamlReadConfig.MaxAliasExpansion`: nodes produced through aliases wherever they are copied (JSON output now; typed mapping and merges later); 0 = automatic, max(10,000, 10 × the document's nodes), -1 = unlimited. Cycles are legal in documents and a `CyclicAlias` error when copied | Phase 2 default, to confirm |
| The JSON schema and empty or unmatched plain scalars | Strings (`True`, the empty scalar), as yaml-test-schema has it; spec-reference §10.2 said "error" | Required by the schema data |
| JSON output | One compact JSON text per document; keys are the key's text (`0x1F: a` is `"0x1F"`, `~:` is `"~"`), as test-suites.md §7.4 leaves to us; `!!binary` and other unresolved tags as their text; ±∞ and NaN as the strings `.inf`, `-.inf`, `.nan`; integers of any size exactly | Phase 2 |
| Undefined aliases | A document rejects them (`UndefinedAlias`, at the alias); the reader reports them as events (the suite has no such case) | Phase 2 (closes phase 1's A1) |
| `YamlReadConfig.Untrusted` | 64 MiB input, 1 MiB per construct (`MaxTokenBytes`) and per scalar, depth 128, 1,000 documents, 1,000,000 nodes per document, 100,000 nodes through aliases; Core schema, duplicate keys rejected. The defaults keep only `MaxDepth` 512 and the automatic alias budget | Phase 4 default, to confirm |
| Collect-errors | `CollectErrors` off by default; `MaxErrors` 100. Recovery resumes on the line after the error, closes open flow collections, gives a key waiting for its value and a document without a root an empty scalar; encoding, I/O and limit errors still stop the read. In documents, an undefined alias becomes an empty scalar and duplicate keys are kept (both reported); the read returns the first error, the document keeps what could be read | Phase 4 default, to confirm |
| Positions | Nodes keep byte offsets; a document read from text finds line and column on demand (no read cost). A stream keeps no text: `YamlReadConfig.Positions` (off by default) records each node's position as it is read | Phase 4 default, to confirm |
| Emitter defaults (§9 Q4) | Block style, empty collections `[]`/`{}`; 2-space indentation (`Indent`), sequences under a key flush (`key:\n- a`, the Kubernetes style; `IndentSequences` indents them); compact `- k: v` and `- - a`; plain when it reads back as the same string and neither Core nor YAML 1.1 retypes it (`yes`, `0123`, `1_000`, `1:20`, dates, `<<`, `=` are quoted), else a literal block for several lines without trailing blanks, else single quotes for one printable line without tabs (`Quotes = .Double` for double), else double quotes with escapes; no line folding by default (`Width` 0, as yaml.v3; libyaml and PyYAML fold at 80), `Width` breaks plain, quoted and folded scalars that are not keys, outside flow collections, at single spaces (not before an indicator in plain text); `---` for the second and later documents and an empty root; floats set by `SetDouble` as `1.0`, `1.0e+21` | Phase 5 default, to confirm |
| Comments (§9 Q8) | Only in documents read with PreserveStyle (eemeli's ownership: the own-line comments right above an entry, the comment at the end of the line where it ends); no Comment events from the reader | Phase 5 default, to confirm |
| Typed reads of aliases (§9 Q6) | Copies, each charged to MaxAliasExpansion (the same budget as JSON output); an alias inside its own target is CyclicAlias. Shared references would need an ownership mode FormatCore lacks | Phase 6 default, to confirm |
| Merge keys (§9 Q1) | `YamlReadConfig.MergeKeys` on by default: a plain `<<` (untagged or `!!merge`) merges its mapping or sequence of mappings in lookups, JSON output and typed reads (explicit keys win, earlier sources win, nested merges apply, merged pairs count against the alias budget); the document, writing and PreserveStyle keep `<<` as written; a `<<` whose value is not mergeable is an InvalidValue error; a quoted `"<<"` is an ordinary key; off, `<<` is an ordinary key | Phase 7 default, to confirm |
| Lenient mode (§9 Q7) | `YamlReadConfig.Lenient` off by default; on, a line of a flow collection or of a quoted scalar inside a block collection that is indented less than it must be, or with a tab, is read with an `UnderIndentedFlow` or `UnderIndentedQuoted` warning (the suite's 9C9N, Y79Y/003, QB6E, DK95/01 read as libyaml and PyYAML read them; VJP3/00 too, as its valid variant VJP3/01) | Phase 7 default, to confirm |
| YAML 1.1 types | `!!timestamp` and `!!binary` resolve (and are checked) by their tags in every schema, timestamps also implicitly under Yaml11; `!!set`, `!!omap`, `!!pairs`, `!!map`, `!!seq` are checked for their shape; JSON writes timestamps and binary as their text; `YamlNode.TryGetTimestamp`, `TryGetBinary` | Phase 7 |
| Typed scalars | A String field takes the scalar's text as written (`NO`, `1.10`, `yes`, `0x1F` stay text; quoted or plain alike), a null (empty, `~`, `null`) leaves it null; bool, integer and float fields take what the document's schema resolves (`yes` is a bool only under YAML 1.1, `0x1F` is 31); field names as declared by default (`Naming`); unknown keys skipped unless Strict; nulls written as `null` unless OmitNulls | Phase 6 default, to confirm |
| Typed polymorphism | JsonBeef's `Discriminator` and `TypeName` (a key, anywhere in the mapping, written first), plus `Discriminator = "!"` for the mapping's local tag (`!circle {r: 2}`, YAML's own way to name a type); a name no subclass has is InvalidValue, none with an abstract base MissingValue; a class read directly checks the name it is given | T1 |
| PreserveStyle edits | A changed node keeps its quotes or block style when it can, else the writer's choice; added entries take the column of the entry before them (or after); a removed entry takes its lines and the comments right above it; a single-pair flow mapping (`[a: b]`) that gets entries is written `{...}`; an emptied block collection becomes `[]`/`{}`; a changed node's separator is rewritten after a tab or a line break, unless comments are in it; a changed anchor or tag leaves the node's text alone; the comment of an entry that ends in a block scalar is on the scalar's first line; entries that LastWins or FirstWins dropped go once their mapping's entries or keys change | Phase 5; the last three 2026-12 |
| Anchors, aliases and merges in edits | `SetAnchor` renames the node's aliases with it, and without a name the first alias becomes a copy; `SetAlias` takes only a target that comes before the node or is around it; both refuse (an invalid handle) what would leave an alias at another node. `Set` and `RemoveKey` see the mapping's own entries: what it merges is changed where it is written | 2026-12 |
| Limits of 2026-12 | `MaxRadixDigits` 4,096 (digits of a hexadecimal, octal or binary integer beyond 64 bits, whose conversion is quadratic), `MaxTypedDepth` 512 (JsonBeef's), merges and long aliased texts counted against `MaxAliasExpansion` | Defaults, to confirm |
| UTF-16/32 errors in memory and streams | Memory decodes the whole input before the first event, so an encoding error (an odd last byte) comes first; a stream decodes as it reads and reports it where it is found. The errors are the same | Phase 4 |
