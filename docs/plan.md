# YamlBeef: implementation plan and handoff

YamlBeef is a YAML 1.2 parser and emitter for the Beef programming language, for reading and writing
configuration and data files — Kubernetes manifests, GitHub Actions, docker-compose, OpenAPI, Helm values,
app configs — fully checked, fast, with located errors, and with a style-preserving mode, since YAML
configs are hand-edited. It is the fifth format library by the same author (TomlBeef, KdlBeef, XmlBeef,
JsonBeef, https://github.com/mdsitton) and the first **built on FormatCore from the start**
(https://github.com/mdsitton/FormatCore): cursors, UTF-8 and scanning, encodings, errors, arenas and node tables,
numbers, the typed-mapping framework, test and benchmark tooling come from there, and what YAML needs
that FormatCore lacks is added to FormatCore, not built here (§5).

This document is the handoff for the session that starts the implementation. Read with it:

- `docs/spec-reference.md` — YAML 1.2.2 production by production (`[1]`–`[211]`), the 1.1 differences,
  schemas, security, emitting and round trips, and 195 edge cases (most with a yaml-test-suite ID).
- `docs/test-suites.md` — yaml-test-suite data-2022-01-17 (402 cases), the event format, other
  implementations' skips, yaml-test-schema, the corpora (5,319 files), and the runner design (§7).
- `docs/implementation-survey.md` — the Beef landscape (no YAML parser exists), ~20 implementations,
  speed references, the FormatCore fit and its gaps, conclusions.
- `bench/compare/results.md` — the eight-track benchmark (§2.3, §8).
- `AGENTS.md`; FormatCore's `docs/architecture.md` and `docs/migration.md`; the siblings' architecture
  docs (JsonBeef's and XmlBeef's are the closest: a reader core generic over FormatCore's cursor, an
  ID-based document, PreserveStyle from source slices, collect-errors, the Mapping driver).

## 1. State of the repository (2026-10-03)

| Path | What it is |
|---|---|
| `BeefSpace.toml`, `BeefProj.toml` | The `YamlBeef` library and the `YamlTester` CLI; the library depends on FormatCore by Git (`Version = "0.1"`, pinned in the git-ignored `BeefSpace_Lock.toml`), as the siblings do: no workspace path override |
| `src/YamlBeef/` | Phase 1 (done): the event reader `YamlReader` over `YamlReaderCore<TCursor>`, `YamlText`, errors, warnings, the suite's event notation (`YamlTestEvents`); `[Test]`s in `src/YamlBeef/tests/`. `docs/architecture.md` describes it |
| `YamlTester/`, `test-yaml-suite.sh`, `tests/errors/` | The suite runner (`-events`, `-document-events`, `-json`, `-stream N`) and the 94 golden error lines |
| `YamlDocument`, `YamlStream`, `YamlNode`, `YamlSchema`; `test-yaml-schema.sh`, `test-yaml-corpus.sh` | Phase 2 (done): documents, resolution, JSON output, the schema and corpus checks |
| `test-leaks.sh`, `win-test.sh`, `tools/test-lib.sh`, AGENTS.md's shared block | Vendored from FormatCore by `tools/sync.sh` (`--check` passes) |
| `tests/fetch-suites.sh` | yaml-test-suite (data release and source, pinned), yaml-spec 1.2.2, yaml-test-schema, nine corpora; ~49 MB into `tests/suites/` |
| `bench/compare/` | The comparison benchmark (§2.3) |
| `docs/` | This plan, the references, `status.md` |

## 2. What the research says

### 2.1 Beef and the field

- **No YAML parser exists in Beef.** The only hit is a binding to C libyaml with wrong struct layouts
  (C `int` declared as 64-bit), shipping Windows/Android libraries only. YamlBeef is the first.
- **Full conformance is achievable**: libfyaml and saphyr-parser pass all 402 suite cases (run during the
  survey); eemeli/yaml 399. libyaml-derived parsers skip dozens (go-yaml 91 parse failures).
- **Even the conformant ones get value-level defaults wrong**: saphyr loads `a:` as `""` and copies aliases
  without a limit (out of memory); libfyaml's resolution has no expansion limit; eemeli has no depth limit;
  the Norway problem (`no` → false) appears in typed paths of go-yaml, YamlDotNet, yaml-cpp and zig-yaml.
- **Speed is low except rapidyaml** (survey, travis.yml): ryml 287–359 MB/s, libyaml 87, libfyaml 62,
  saphyr 34–46, yaml-cpp 12, go-yaml 9–12, eemeli/yaml 1.3. ryml's lead comes from views into the source,
  a flat tree, no token queue and line-at-a-time scanning — techniques the siblings already use.

### 2.2 FormatCore fit

Nearly everything fits as it is (`implementation-survey.md` "FormatCore fit"): an `ITextPolicy`
(YAML 1.2's line breaks are LF, CR, CRLF only), the cursors (the keep/retain window supports the
rewind implicit keys need; `MaxTokenBytes` bounds the 1024-character lookahead), the transcoding
cursors (YAML requires UTF-16/32 input), `Scan`, `ParseError`/`Diagnostic`, `ErrorPolicy`, `LineIndex`,
arenas, `InternTable` (anchors, tags), `OrderedMap`, `Tree` (single-parent: aliases are a node kind
pointing at the anchored node), `DecimalParse`/`TryParseRadix` for Core numbers,
`ShortestDouble` for writing floats, the Mapping framework, `FormatCore.Testing`, bench-kit.

Gaps (§5): BOM/encoding detection that works from YAML's first-character rule (FormatCore's
`Bom.Detect` needs four bytes); everything else YAML-specific (indentation and column tracking,
implicit keys, the block/flow context stack, Core/JSON/1.1 classifiers, comment records, emitter style
analysis) belongs in YamlBeef.

### 2.3 The benchmark

`bench/compare/` measures 25 libraries in 11 languages (pins in `fetch.sh` and the harness manifests)
on 14 inputs (13 MB: six real-world files pinned by hash or commit — Argo CD's install.yaml, Twilio's
OpenAPI, kube-prometheus-stack values, compose, Ansible and GitHub Actions batches — and eight
generated ones: block config, flow, block scalars, anchors, multi-document, depth 64, a batch of small
files, and the typed `deployments` input). Every cell is checked against `reference.py` (a YAML 1.2
Core value line, and a 1.1 line where they differ: only `ansible`), so a wrong answer is FAIL, not a
figure. Charts: `docs/benchmark-*.svg`; library bugs found on the way: `bench/compare/notes.md`.

The first full run (2026-10-03, load average 7–16) left 47 cells `~`, all slow interpreted parsers
(ruamel.yaml, YAML::PP, pure PyYAML at 0.2–0.85 MB/s) plus SnakeYAML parse on k8s and YamlDotNet round
trip on openapi; reruns did not settle them either. Their order of magnitude is all that matters here.

Glaze (C++, v9.0.0) was added afterwards with `ONLY='glaze.*'` in three runs at load averages 6, 17
and 30 (another session's build): its settled figures moved by up to 2× with the load, so below it is
given as the range (the low-load run, comparable with the full run, is the higher figure).
`results.md` keeps the last run's cells.

The leaders, MB/s on k8s (typed: on deployments; emit: of output):

| Track | Fastest | Then |
|---|---|---|
| Events | libyaml 108 | yaml-rust2 92, libfyaml 86, saphyr-parser 73, SnakeYAML 65, js-yaml 62 |
| Tree | rapidyaml 188 | libyaml document 98, yaml-rust2 79, libfyaml 76, saphyr 73 |
| Native values | glaze generic 107–144 | YAML::XS 73, js-yaml 54, Jackson 53, serde_yaml 53, SnakeYAML 32 |
| Typed | glaze 77–164, rapidyaml 120 | serde_yaml 32, Jackson 25, SnakeYAML 16, serde-saphyr 15 |
| Emit | rapidyaml 1761 | glaze 275–662, libyaml 227, libfyaml 145, saphyr 130 |
| Round trip | rapidyaml 157 | glaze 53–102, libyaml 78, libfyaml 60 |
| Preserving round trip | rapidyaml 153 (styles, no comments) | libfyaml 42 (experimental comments), goccy 13; none byte-identical on any input |

Memory: libyaml's event pass peaks at 3.9 MiB on k8s, the C and Rust parsers stay under ~20 MiB, JVM
cells are 585–860 MiB.

Correctness (yaml-test-suite, valid accepted / 308, invalid rejected / 94): libfyaml, js-yaml, saphyr,
yaml-rust2 and glaze accept and reject everything (libfyaml and js-yaml also match all 308 event
streams; glaze has no event API, so only acceptance is checked);
eemeli/yaml 307/92; then YamlDotNet 303/86, YAML::PP 300/90, yaml-cpp 292/60, rapidyaml 290/90,
libyaml (and PyYAML C, lyaml) 257/78, go-yaml v4 256/80, serde_yaml 255/78, Jackson 244/85,
zig-yaml 78/65. No crashes.

On the benchmark inputs themselves, nearly everything fails somewhere: libfyaml rejects a valid empty
sequence item before a multi-level dedent (`a:\n  b:\n  -\nd: 1`, 5 inputs) and stops at depth 64;
yaml-cpp drops a `>+` line break and stops `LoadAll` at a `--- null` document; saphyr reads `a:` as
`""`; Jackson inherits a surrogate-pair bug at a buffer boundary and fails 9 of 14 inputs; the go-yaml
family mixes 1.2 booleans with 1.1 octals; glaze, for all its suite score, rejects a plain scalar
starting `~/` (`path: ~/.cabal`, which its own writer emits) and a comment line between a bare `-` and
its mapping, failing 5 of 14 inputs, and reads one document at a time (the harness resumes it); and six emitters (libyaml, PyYAML C, rapidyaml, go-yaml v3/v4,
eemeli) write block or folded scalars that read back as different values.

What it means for YamlBeef: **no library is both fast and correct**. rapidyaml leads the tree, emit
and round-trip tracks by 2× or more but fails 18 valid and 4 invalid suite cases and its emitter breaks
folded scalars; glaze is as fast or faster into native values and structs and passes the suite, yet
fails a third of the real-world-shaped inputs (the suite does not cover everything); the conformant
event parsers run at 60–90 MB/s. Phase 3's targets (§6) aim past libyaml's event
pass and toward rapidyaml's tree while passing all 402 cases; the preserving round trip has no correct
competitor at all, so byte-exact preservation (phase 5) is the distinguishing feature.

### 2.4 The test suite

yaml-test-suite **data-2022-01-17** (the newest release; every major implementation pins it): 402 cases
(350 ids, 69 subtests), 94 error cases, 308 valid; 279 with `in.json`, 242 `out.yaml`, 53 `emit.yaml`.
No implementation that passes everything keeps an event-level skip list, so the target is **all 402
with an empty expected-failure list** (the one planned deviation: 4ABK's `out.yaml` writes `null` for
an empty value). The suite has no CR, BOM, UTF-16/32 or invalid-UTF-8 cases: hand-written fixtures
cover them. yaml-test-schema: 287 scalars resolved under failsafe, JSON, Core and 1.1. Corpora: 5,319
real files (Kubernetes, GitHub Actions, docker-compose, SchemaStore, DigitalOcean OpenAPI, Prometheus,
mkdocs, Jekyll); 2 are invalid and 6 more fail only with duplicate keys rejected (listed).

## 3. Requirements

"Must" is the phase 1–5 scope.

| Feature | Priority | Notes |
|---|---|---|
| YAML 1.2.2 parsing, checked: all 402 suite cases, events byte for byte, errors with golden messages | Must | Strict by default |
| Event (pull) reader `YamlReader` | Must | libyaml-shaped events (stream, document, mapping, sequence, scalar with style, alias; anchors and tags as properties), views valid until the next call; zero allocations per event on the fast path |
| Document `YamlDocument` | Must | FormatCore `Tree` node IDs; kinds: mapping, sequence, scalar, alias (→ anchored node); multi-document streams; tags and anchors interned; aliases kept as references |
| Schemas: Core (default), JSON, failsafe; YAML 1.1 as an option | Must | yaml-test-schema as the oracle |
| Encodings: UTF-8, UTF-16 LE/BE, UTF-32 LE/BE per YAML's detection rule | Must | FormatCore transcoding cursors + the detection gap (§5) |
| Emitter: canonical/normalized output with correct quoting (including strings a 1.1 reader would retype) | Must | Re-parse equality on every suite case and corpus file |
| PreserveStyle: unchanged documents byte for byte; edits regenerate only what changed; comments owned by nodes | Must | KdlBeef/XmlBeef source slices; eemeli-style ownership API (`CommentBefore`, `Comment`, `SpaceBefore`) — not ruamel's token attachment, which misplaces comments on edits |
| Located errors, Positions, collect-errors | Must | FormatCore `ParseError`, `ErrorPolicy` |
| Limits and safe defaults: depth (iterative), alias expansion budget, 1024-character implicit keys, input size; tags never instantiate types | Must | An `Untrusted` preset |
| Streams | Must | FormatCore's buffered cursor |
| Mutation API | Must | Siblings' handle API |
| `[YamlObject]` typed mapping on FormatCore.Mapping | Must (phase 6) | Plain scalars into `String` fields as raw text; 1.1 booleans only in 1.1 mode; aliases in typed reads per §9 |
| Merge keys `<<` | Should | Kept as written in the document; applied in lookups, typed mapping and export per §9 |
| Lenient mode (PyYAML-style under-indented flow closers, reserved directives) | Later | Warnings, opt-in |
| YAML 1.1 type extras (`!!timestamp`, `!!binary`, `!!set`, `!!omap`) | Later | Explicit tags only |

## 4. Design

### 4.1 Layers

```
bytes ─► FormatCore encoding detection/transcoding ─► UTF-8 validation (YamlText policy)
      ─► FormatCore cursor (memory, or bounded stream window)
      ─► YamlReaderCore<TCursor>: line-at-a-time scanner, indentation stack, block/flow contexts,
         implicit keys with a one-line lookahead and window rewind for flow keys
      ─► YamlReader events
             ├─► composer ─► YamlDocument (+ Positions / PreserveStyle sidecar)
             ├─► [YamlObject] generated readers (straight from events)
             └─► user code
YamlDocument ─► emitter (normalized) | preserving emitter
```

### 4.2 Scanner

Line-at-a-time, as ryml: an implicit key is single-line and at most 1024 characters, so reading ahead
one line decides key or value; a scalar or alias waits in a one-event slot; only flow-collection keys
need a rewind, which FormatCore's window keep supports. libyaml's token queue with simple keys is the
fallback design (saphyr proves it passes all 402). Indentation is spaces only; tabs are separation
where the grammar allows, an error as indentation. Plain-scalar scanning uses FormatCore's `Scan`
with YAML's stop sets (`: `, ` #`, flow indicators in flow context).

### 4.3 Document and values

FormatCore `Tree` over a YAML node record (kind, style, tag id, anchor id, value span or arena text,
alias target). Mappings keep key order and allow collection keys (15 suite cases) via a node-key
representation; scalar keys get an `OrderedMap` index past a threshold. Value resolution under the
selected schema is lazy and cached (`TryGetInt64`, `TryGetDouble`, `TryGetBool`, `IsNull`), using
FormatCore numbers; integers beyond int64/uint64 keep their exact text.

### 4.4 Emitter

Normalized: block style, 2-space indentation (sequences indented under their key or not, §9),
plain where safe under both Core and 1.1, double quotes otherwise, block literals for multi-line
strings, configurable width. Preserving: §3's PreserveStyle with KdlBeef's slices and the siblings'
dirty tracking.

### 4.5 Limits

`MaxDepth` (iterative, so depth costs records, not stack), `MaxAliasExpansion` (a budget charged
wherever aliases are copied: typed reads, export, merge keys), `MaxImplicitKeyChars` 1024 (spec),
`MaxInputBytes`, `MaxDocuments`, `MaxNodes`; tags are text, never a type selector.

## 5. FormatCore work first

1. **First-character encoding detection** (`implementation-survey.md` "Gaps" 1): YAML's detection table
   needs only the first character to be ASCII, so a one-character UTF-16 document (or `a中`) is
   misdetected by FormatCore's four-byte `Bom.Detect`. Add a first-character variant in FormatCore
   (with its tests), used by YamlBeef's detector.
2. `PlainRules.BareFractions` (`.5`, `1.`) only if measurement shows a need.

Done in FormatCore by its own rules (its AGENTS.md, verification, a tag), coordinated with the sessions
migrating the siblings.

## 6. Phases

Each ends with Debug and Release tests, the leak check, `sync.sh --check`, the suite and corpus scripts
on both binaries and the Windows tests, committed.

1. **Reader and suite runner.** `YamlText` policy, scanner, events, `YamlTester` printing the suite's
   event format, `test-yaml-suite.sh`. Done at 402/402 (events byte for byte, errors rejected with golden
   first lines), from memory and through a 16-byte stream. **Done 2026-10-03** (the line-at-a-time
   design of §4.2; the token-queue fallback was not needed).
2. **Document, schemas, JSON output.** Composer, node table, aliases, multi-document; Core/JSON/failsafe/1.1
   resolution against yaml-test-schema; `in.json` comparisons (279 cases); corpus well-formedness.
   **Done 2026-10-04** (status.md lists the defaults chosen for §9 Q2, Q3 and the alias budget).
3. **Speed.** Join the benchmark tracks (`YamlBeef …` columns), `bench/instructions.sh`, profile.
   Targets: events ≥ 3× libyaml (≥ 250 MB/s), document ≥ 2× libyaml's/libfyaml's document modes and
   approaching ryml's tree, while passing everything. **Done 2026-10-04**: the document target is met
   everywhere (ahead of ryml's tree on 10 of 14 inputs), events reach 3.0–4.4× libyaml on the
   real-world inputs and 2.0–2.6× on six generated ones (status.md, "Speed").
4. **Encodings, positions, limits, streams, collect-errors.** Including the FormatCore detection change.
   **Done 2026-10-04**: UTF-16/32 through FormatCore 0.1.3's first-character detection; positions from
   the kept text (or recorded from streams with `Positions`); `MaxDocuments`, `MaxNodes`,
   `MaxScalarBytes` and the `Untrusted` preset; collect-errors in the reader and documents, run on every
   suite case in three modes and on mutated inputs (`test-yaml-fuzz.sh`). Stream memory for long scalars
   (status.md R1) stays open.
5. **Emitter, PreserveStyle, mutation.** Normalized emitter checked by re-parse on all suite cases and the
   corpora; byte-exact preserving round trips of every valid case and corpus file; edits keep neighbors.
   **Done 2026-10-04**: `YamlWriter` and the documents' normalized `Write` (suite: emit, canonical and
   parse-out modes, 308/308 and 306/308 with the two listed suite-data quirks; the corpora read back to
   the same events and JSON); PreserveStyle (suite and corpora byte for byte) with edits spliced in,
   checked by random edits (`test-yaml-edits.sh`); the mutation API and comments (eemeli's model).
   The emitter defaults chosen for §9 Q4 and comments for Q8 are in status.md.
6. **`[YamlObject]`** on FormatCore.Mapping; typed benchmark track. **Done 2026-10-05**: on FormatCore's
   `Planner` (the first production `IMappingFormat`), reading through documents (aliases copied within
   the budget, §9 Q6), the codegen fixtures, and the typed column (status.md).
7. **Extras.** Merge keys if not earlier, lenient mode, 1.1 type extras. **Done 2026-10-05**: merge
   keys on by default (§9 Q1's proposal), applied in lookups, JSON and typed reads; lenient mode for
   under-indented flow closers (§9 Q7); `!!timestamp`, `!!binary` and the shapes of `!!set`, `!!omap`,
   `!!pairs` (status.md lists the choices).

## 7. Testing

`test-suites.md` §7: the suite in every mode (events, document→events, 1- and 16-byte streams, JSON,
emit + re-parse, preserve echo, collect-errors), yaml-test-schema, hand-written fixtures for CR, BOM,
UTF-16/32 and invalid UTF-8, the corpora (well-formedness, data round trip, byte-exact preserve round
trip), `[Test]`s from `spec-reference.md`'s edge cases, security tests (alias bombs, deep nesting,
cycles), LeakSanitizer, Windows.

## 8. Rerunning the benchmark

```bash
tests/fetch-suites.sh
cd bench/compare
bash fetch.sh && bash build.sh && python/.venv/bin/python gen-inputs.py
bash run.sh > results.md && python3 plot.py   # ~5 h, under load as it is (measure.sh settles cells, `~` if not)
ONLY='YamlBeef.*' bash run.sh            # later: remeasure only YamlBeef, merged into results.md
TRACKS=native ONLY='YAML::PP' bash run.sh 5 k8s   # one track, some columns, some inputs
```

## 9. Decisions and open questions

Decided in this plan (override any):

1. Strict YAML 1.2.2 by default; Core schema; JSON, failsafe and 1.1 selectable.
2. Aliases kept as references in the document; cycles legal in the document, an error when exporting to
   a tree of values or in typed mapping; alias expansion budgeted.
3. Tags are kept as text and never select a type to construct; only failsafe/JSON/Core tags resolve
   implicitly; 1.1 extras only on explicit tags.
4. UTF-16/32 in the first version (the spec requires them; FormatCore already transcodes).
5. Comments: a lossless source-slice layer with node ownership (eemeli's model), not ruamel's.
6. Error columns count code points; collect-errors required (as for the siblings).
7. Typed-mapping names as declared (as the siblings), with policies.

Open:

1. **Merge keys `<<` default**: YAML 1.2 dropped them, but docker-compose and GitLab CI files depend on
   them. Proposed: applied by default in lookups, typed mapping and export (the document keeps `<<` as
   written), off in a strict mode. The spec reference recommends on, the survey off. *Implemented
   (phase 7), to confirm*: as proposed, `YamlReadConfig.MergeKeys` (on).
2. **`%YAML 1.1` documents**: switch to 1.1 resolution automatically (an `Auto` default), or only when
   configured? *Implemented (phase 2), to confirm*: automatic, `YamlReadConfig.Yaml11Directive` (on).
3. **Duplicate keys**: an error by default, keys compared by resolved value (`1` = `0x1`) or by text?
   Options `LastWins`/`FirstWins`/`KeepAll`. *Implemented (phase 2), to confirm*: an error by default,
   compared by resolved value, all four options.
4. **Emitter defaults**: sequences indented under their key or flush (both common), line width and
   folding, quote preference. *Implemented (phase 5), to confirm*: flush (`IndentSequences` off), no
   folding by default (`Width` 0; a width folds plain, quoted and folded scalars), single quotes then
   double (`Quotes`); status.md has the full list.
5. **Limits**: `MaxDepth` 512 (decided 2026-10-03, phase 1); the alias budget model (go-yaml's ratio
   curve or eemeli's weighted count). *Implemented (phase 2), to confirm*: a count of nodes produced
   through aliases, automatic limit max(10,000, 10 × the document's nodes).
6. **Typed reads of aliases**: copies (budgeted) or shared references for class types? *Implemented
   (phase 6), to confirm*: copies, charged to MaxAliasExpansion; cycles an error.
7. **Lenient mode**: accept PyYAML-style flow closers at the parent's column and tabs where libyaml
   allows them, with warnings? (Hand-written configs do the former.) *Implemented (phase 7), to
   confirm*: `YamlReadConfig.Lenient` (off) accepts, with warnings, lines of flow collections and
   quoted scalars indented too little or with tabs (closers included); other tabs stay errors.
8. **Comment events in plain reads**: only in PreserveStyle (proposed) or always available?
   *Implemented (phase 5), to confirm*: only in PreserveStyle documents, as proposed.
