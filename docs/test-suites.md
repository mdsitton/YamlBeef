# Test suites and corpora

This document covers everything test-related in YamlBeef:

- which third-party test suites, reference data and real-world corpora it uses;
- what each case expects;
- how other implementations run the suite and what they skip;
- the planned runner and scripts.

Facts below were checked on 2026-10-03. All counts were computed from the fetched files with small
scripts, and the rules in sections 1 and 7 are precise enough to re-derive them. Cross-checks used
eemeli/yaml 2.9.1 (npm) and PyYAML 6.0.3. `docs/spec-reference.md` has the YAML rules the
expectations come from.

Fetch everything with `bash tests/fetch-suites.sh`. It writes into the git-ignored `tests/suites/` and
takes about 49 MB on disk, including the `.git` directories of the sparse checkouts. `CORPORA=0` skips the corpora.

| Directory | What | Pin | Content |
|---|---|---|---|
| `yaml-test-suite/` | yaml/yaml-test-suite data release **data-2022-01-17** (402 cases) | commit `6e6c296a…` (2022-01-17) | 1,887 files (0.1 MB of data; 14 MB on disk because the files are tiny) |
| `yaml-test-suite-src/` | The suite's source format (`src/*.yaml`), `License`, `ReadMe.md`, `doc/` | main `da267a5c…` (2025-12-25) | 351 source files, 1.7 MB |
| `yaml-spec/` | yaml/yaml-spec `spec/1.2.2/spec.md` (132 examples, chapter 10 schemas) | `1b1a1be4…` (2023-05-23) | 0.2 MB |
| `yaml-test-schema/` | perlpunk/yaml-test-schema: 287 scalars resolved under the failsafe, JSON, Core and YAML 1.1 schemas | `0276b888…` (2024-11-23) | 0.1 MB |
| `corpora/*` | 9 real-world corpora (section 5) | per-repository commits | 5,319 YAML files, 5.8 MB of YAML |

Git checkouts are blobless, sparse and depth 1. Each directory gets a `.pinned` stamp, so a rerun is a
no-op that takes under a second. A first run takes about 15 s.

---

## 1. The official yaml-test-suite

<https://github.com/yaml/yaml-test-suite> is MIT-licensed (Ingy döt Net, 2016-2020). It is the
suite: every serious YAML 1.2 implementation runs it (section 2).

### 1.1 Source format vs data releases: which to pin

- **`main` / `src/*.yaml`** is the source. There is one YAML file per test id, holding a list of one or
  more tests. Each test has these keys:
  - `name`, `from` (provenance), `tags`;
  - `yaml` (the input), `tree` (the events);
  - `json`, `dump` (becomes `out.yaml`), `emit`;
  - `fail: true` for error cases, and `toke` (once).

  Inputs use visible stand-ins: `␣` for a trailing space, `—»`/`»` for a tab, `↵`, `∎` for no final
  newline, `←` for CR, `⇔` for BOM. `bin/YAMLTestSuite.pm` `unescape` turns them back into the real
  characters. A test can carry `skip: true`; only `src/ZYU8.yaml` does, with 7 "valid but not usefully
  valid" `%YAML` directive variants, and they are left out of the data.
- **The `data` branch** is generated from `src` by `make data-update` (`bin/suite-to-data.pl`).
  - Layout: one directory per id; a file with several tests gets numbered subdirectories.
  - The README warns that the branch "contains unreleased commits which might be wrong, and it is
    squashed and force pushed from time to time". Do not track it.
- **Data releases** are tags named `data-YYYY-MM-DD`. Each has a matching source tag `vYYYY-MM-DD`.
  - The releases are 2018-01-02, 2019-09-17, 2020-02-11, 2020-08-01, 2021-10-09 and **2022-01-17**.
  - `data-2022-01-17` is commit `6e6c296ae9c9d2d5c4134b4b64d01b29ac19ff6f`, generated from main
    `45db50ae` (= `v2022-01-17`).
  - The current `data` branch head (`6ad3d2c6`) has identical content.
  - Since 2022-01-17, `main` has only README and `bin/` commits. Its `src/` is byte-identical to
    `45db50ae`, so **data-2022-01-17 is the latest suite and nothing newer exists**.
- **Everyone pins this release**: libfyaml, rapidyaml, go-yaml, YamlDotNet, NimYAML, SnakeYAML Engine
  (a byte-identical vendored copy), YAML::PP and the test matrix (section 2). The Rust crates and
  eemeli/yaml read `src/` at `45db50ae`, which has the same content. libyaml alone still pins
  data-2020-02-11.
- **YamlBeef's choice:** the data release for the cases, plus `src/` at main for:
  - the license, because the data branch has none;
  - the `from:` provenance;
  - ZYU8.

  There is also a third form, `make testml`, which generates TestML `.tml` files. HsYAML still reads
  that old form; nobody needs it now.
- **Other branches:** `rapid`, `rust`, `inherit-tags`, `add-style-check` and others are unmerged work.
  - eemeli maintains a fork with a `fixed-data` branch (`50861920`, 2024-06-08) that rewrites the
    multi-document `in.json` files as one value per line, and adds a null document to M7A3.
  - YamlBeef does not need it: section 1.6 reads `in.json` as a JSON sequence, and the release's
    M7A3 is consistent.

### 1.2 Per-case files

A case directory is `<ID>/` (4 characters from `[0-9A-Z]`) or `<ID>/<NN>/` for subtests. Y79Y numbers
its 11 subtests with three digits (`000`–`010`), so a runner must not assume two digits. YamlDotNet's
runner assumes no subtests at all and silently runs only top-level ids. Files:

| File | Meaning | Present in |
|---|---|---|
| `===` | The test name, one line (`Spec Example 2.1. Sequence of Scalars`) | all 402 |
| `in.yaml` | The input, raw bytes, UTF-8 | all 402 |
| `test.event` | The parse events (section 1.5). For error cases: the events up to the error point | all 402 |
| `error` | Empty file. Its presence means the input must be rejected | 94 |
| `in.json` | The JSON the input loads to, one JSON text per document (section 1.6) | 279 valid + 3 error cases |
| `out.yaml` | "The most normal output a dumper would produce" (the source key is `dump`) | 242 valid + 7 error cases |
| `emit.yaml` | "Output an emitter would produce" from the events, keeping styles (section 1.7) | 53 valid + 2 error cases |
| `lex.token` | Token stream, a leftover experiment | 1 (FQ7F) |

Two index trees hold symlinks, not cases:

- `name/<slug>` points to the first test of each id.
- `tags/<tag>/<ID>[/<NN>]` lists the cases carrying each tag.

Exclude both from case discovery. Find cases as the directories that contain `in.yaml`, at depth 1
or 2, under a 4-character id.

### 1.3 Counts

| | Cases |
|---|---:|
| Test ids (directories) | 350 |
| Cases (402 = 333 single-test ids + 69 subtests of 17 ids) | **402** |
| Error cases (`error` present; 78 top-level, 16 subtests) | **94** |
| Valid cases | **308** |
| Valid with `in.json` | 279 |
| Valid with `out.yaml` | 242 |
| Valid with `emit.yaml` | 53 (22 of them also have `out.yaml`) |
| Valid with neither `out.yaml` nor `emit.yaml` | 35 (dumps were not generated for tests added in 2022) |
| Valid without `in.json` | 29 (null or collection keys, which JSON cannot hold: 2JQS 4ABK 4FJ6 6BFJ 6M2F 6PBE 9MMW CFD4 DFF7 FH7J FRK4 KK5P LX3P M2N8/00 M2N8/01 M5DY NHX8 NKF9 PW8X Q9WF RZP5 S3PD SBG9 SM9W/01 UKK6/00 UKK6/02 V9D5 X38W XW4D) |

The 17 ids with subtests are 2G84 (4), 3RLN (6), 4MUZ (3), 96NN (2), 9MQT (2), DE56 (6), DK95 (9), HM87 (2),
JEF9 (3), KH5V (3), L24T (2), M2N8 (2), MUS6 (7), SM9W (2), UKK6 (3), VJP3 (2) and Y79Y (11).

Features of the 308 valid cases, from their events:

| Feature | Cases |
|---|---:|
| flow collections | 67 |
| literal block scalars | 45 |
| folded block scalars | 26 |
| tags | 37 |
| anchors | 35 |
| aliases | 16 |
| collection keys | 15 |
| several documents | 19 |
| no document at all | 5 (AVM7 is empty; HWV9, QT73, 8G76 and 98YD have only `...` or comments) |
| explicit `---` | 98 |
| explicit `...` | 16 |

Inputs of all 402 cases:

- 56 contain a tab.
- 8 have no final newline.
- 3 contain non-ASCII text (8XYN, H3Z8, P2AD).
- 1 is empty (AVM7).
- **No case contains a CR or a BOM.** The `←` and `⇔` stand-ins are defined but unused, and the BOM
  replacement in `unescape` is broken anyway (`x{FEFF}` without a backslash).
- **Not covered at all:** CRLF line breaks, BOMs, UTF-16/32 input, and invalid UTF-8. These need
  hand-written fixtures (section 7.7).

Duplicate keys appear only in 2JQS (`: a` / `: b`, two empty keys). There are no `<<` merge keys:
merge is YAML 1.1 only.

Error cases by the number of events listed before the error:

| Events listed | Cases |
|---:|---:|
| 1 (only `+STR`) | 7 |
| 2 | 10 |
| 3 | 5 |
| 4 | 32 |
| 5 | 16 |
| 6 or more | 24 |

No error case lists a complete stream.

### 1.4 Tags

From `tags/`, counted per case (`doc/tag-usage.md` defines them):

| Tag | Cases |
|---|---:|
| mapping | 126 |
| spec | 114 |
| scalar | 93 |
| whitespace | 92 |
| sequence | 82 |
| flow | 79 |
| error | 74 (not every error case is tagged) |
| double | 45 |
| indent | 41 |
| tag | 40 |
| comment | 39 |
| literal | 39 |
| 1.3-err | 30 |
| folded | 29 |
| anchor | 25 |
| directive | 25 |
| header | 23 |
| explicit-key | 22 |
| 1.3-mod | 22 |
| alias | 18 |
| footer | 13 |
| empty-key | 12 |
| upto-1.2 | 12 |
| edge | 10 |
| unknown-tag | 10 |
| single | 9 |
| complex-key | 8 |
| local-tag | 8 |
| libyaml-err | 4 |
| empty | 2 |
| simple | 2 |
| document | 1 |
| duplicate-key | 1 |

**YAML versions.** The whole suite is YAML 1.2 syntax. The version tags look ahead to 1.3; none of
them marks a case that 1.2 judges differently:

- **`1.3-err` (30):** valid in 1.2, expected to become errors in 1.3. For example, 27NA has content on
  the `---` line after a directive, and 6LVF has `--- "foo"` after a reserved directive. YamlBeef
  accepts all of them.
  - 27NA 2SXE 4GC6 4UYU 6LVF 6VJK 6ZKB 7T8X 82AN 8MK2 9KAX 9WXW 9YRD BU8L DWX9 G992 K527 KSS4 LX3P
  - M5C3 M7A3 M9B4 MJS9 MYW6 Q9WF TS54 U3XV W4TN W5VH XW4D
- **`1.3-mod` (22):** copies of 1.2 cases (most of them spec examples, named `... [1.3]`), rewritten
  so that they are valid in both versions.
  - 2LFX 4Q9F 4QFQ 52DL 6WLZ 6WPF 753E 7BMT 93WF 9DXL 9TFX B3HG EX5H EXG3 Q8AD RZP5 SSW6 T26H T4YY
  - T5N4 XV9V Z67P
- **`upto-1.2` (12):** valid in 1.2 but not later. They are all about tabs used as separation:
  4ZYM 5GBF 6BCT 6HB6 7A4E A2M4 HS5T J3BT NP9H PRH3 R4YG TL85.
- **`libyaml-err` (4):** valid cases that libyaml rejects, all tabs after indicators: 4QFQ 6BCT A2M4
  R4YG.

**Directives.** `%YAML` directives appear in 20 cases:

- `%YAML 1.2`: 27NA 6ZKB 9DXL RTP8 W4TN XLQ9 DK95/07.
- `%YAML 1.3` (BEC7): valid; the spec says to process it with a warning.
- `%YAML 1.1` (MUS6/02–04): valid, with extra spaces, a tab, or a comment.
- `%YAMLL 1.1` (MUS6/06): valid; it is a reserved directive.
- Errors: `%YAML 1.1#...` (MUS6/00), `%YAML 1.2 foo` (H7TQ), a duplicate directive (SF5V, and
  MUS6/01), a directive without a document (9MMA, B63P), and a directive after a document without `...`
  (EB22, RHX7).

There are **no YAML 1.1 schema cases**. `test.event` does not resolve scalars, and `in.json` uses the
Core schema (section 1.6). For 1.1 data and schemas see section 4.

### 1.5 The event format (`test.event`)

This is the contract between the suite, every runner and the yaml-runtimes adapters (section 3). The
format is one event per line, each line ending in `\n`, with no indentation. The `src/` files indent
events by nesting depth; the generator strips that.

```
+STR                              stream start
-STR                              stream end
+DOC                              document start (implicit)
+DOC ---                          document start with an explicit "---"
-DOC                              document end (implicit)
-DOC ...                          document end with an explicit "..."
+MAP[ {}][ &anchor][ <tag>]       mapping start; " {}" for a flow mapping
-MAP
+SEQ[ []][ &anchor][ <tag>]       sequence start; " []" for a flow sequence
-SEQ
=VAL[ &anchor][ <tag>] <style><value>   scalar
=ALI *anchor                      alias
```

The order is fixed: flow marker, then anchor, then tag. A scalar's style character is followed
directly by its value:

| Style character | Scalar style |
|---|---|
| `:` | plain |
| `'` | single-quoted |
| `"` | double-quoted |
| `\|` | literal |
| `>` | folded |

Observed forms over all 402 cases include `+MAP {} &A`, `+MAP &A <T>`, `+MAP {} <T>`,
`=VAL &a <tag:yaml.org,2002:str> "...` and `=VAL <!> "...`.

Further rules:

- **Values** are the scalar's content after all folding and escape processing. Exactly six characters
  are escaped (libyaml `tests/run-parser-test-suite.c`; yaml-runtimes uses the same rule):

  | Character | Written as |
  |---|---|
  | `\` | `\\` |
  | NUL | `\0` |
  | backspace | `\b` |
  | LF | `\n` |
  | CR | `\r` |
  | TAB | `\t` |

  Every other character is written raw as UTF-8, including other controls, U+0085, U+2028 and U+2029.
  The suite uses `\\` 17 times, `\n` 177, `\t` 31, `\r` 2 and `\b` 1.
- **An empty scalar** (a missing key or value, or an empty document) is `=VAL :`, a plain empty
  value. It occurs 61 times.
- **Tags** print in fully resolved form, without the shorthand:

  | Source | Printed |
  |---|---|
  | `!!str` | `<tag:yaml.org,2002:str>` |
  | `!foo` | `<!foo>` |
  | `!e!tag` under `%TAG !e! tag:example.com,2000:app/` | `<tag:example.com,2000:app/tag>` |
  | `!<x>` | `<x>` (verbatim) |
  | a lone `!` | `<!>` (non-specific) |

  Percent escapes in tags **are** decoded, as libyaml does: 6CK3's `!e!tag%21` prints
  `<tag:example.com,2000:app/tag!>` (an earlier version of this document said otherwise; §5.6 of the
  spec says to keep them, the suite does not). A node without a tag prints no tag: the event format
  never shows resolution.
- **Anchors** are printed with the name as written. Some adapters renumber them; the suite does not.
- **Not shown:** directives, comments, scalar positions and the `%YAML` version. Directives and the
  explicit markers are visible only through `+DOC ---` and `-DOC ...`.
- **Error cases** list the events a reference parser produced before failing. They depend on the
  parser: one that detects the error earlier or later emits a different prefix. Comparing them can
  only be informational (section 7.3).

### 1.6 `in.json`: what "loads to the same JSON" means

The rules, checked against all 279 valid files:

- **One JSON text per document**, concatenated: pretty-printed with 2-space indentation and
  separated by newlines.
  - 18 valid cases have 2–8 values: 35KP 5TYM 6WLZ 6XDY 6ZKB 7Z25 9DXL 9KAX 9WXW JHB9 KSS4 L383 M7A3
    PUW8 RZT7 U9NS UT92 W4TN.
  - 5 cases have an empty file, meaning zero documents: 8G76 98YD AVM7 HWV9 QT73.
  - **For every valid case the number of JSON values equals the number of `+DOC` events.**

  rapidyaml calls the multi-value files "malformed" and eemeli's fork rewrites them. Reading
  `in.json` as a JSON *sequence* (Python `raw_decode` in a loop) makes both workarounds unnecessary.
- **Values use the Core schema** (YAML 1.2 §10.3) for untagged plain scalars:
  - `0xFFEEBB` → `16772795` (C4HZ);
  - `2392.00` → `2392`, so floats are compared by numeric value, not text;
  - `~`, `null` and the empty scalar → `null`.

  Explicit core tags apply: `!!int`, `!!str` and `!!float` (33X3, 6JWB). Quoted scalars are strings.
- **Other tags do not change the JSON**:
  - The JSON follows the node kind: application tags like `!circle` and `!shape` are ignored.
  - `!!binary` gives its text, newlines included (565N).
  - `!!set` gives an object with null values (2XXW).
  - `!!omap` gives an array of one-pair objects (J7PZ).

  The comparison should therefore load with "unknown tags keep the node's kind" (section 7.4).
  libfyaml expects to fail C4HZ ("requires schema support") because its JSON path handles tags
  differently.
- **Keys** are strings in document order. A scalar key that resolves to a number becomes its JSON
  text. Objects compare as unordered maps (Python `dict` equality, as `jq --sort-keys` does for
  libfyaml).
- **Aliases** are expanded: the value is repeated.
- **Infinities and NaN do not occur** in any `in.json`.
- **`in.json` on error cases** (9MQT/01, DK95/01, DK95/06) is stale and must be ignored, along with
  `out.yaml` (Y79Y/003–009) and `emit.yaml` (DK95/01, DK95/06) on error cases. The runner looks at
  `error` first.
- **Cross-check:** eemeli/yaml 2.9.1 reproduces 273 of the 279 values. The 6 misses are its own
  behavior:
  - 2XXW and J7PZ: Set/Map objects;
  - 565N: it decodes the binary;
  - HWV9 and QT73: it reports one empty document for a stream that has none;
  - M7A3.

  None of them shows a problem in the suite.

### 1.7 `out.yaml` and `emit.yaml`

- **`out.yaml`** comes from the source key `dump`. It is a normalized dump, written by hand or with
  YAML::PP over the years:
  - flow collections usually become block collections;
  - explicit keys become implicit ones (7W2P `? a` → `a:`);
  - indentation is normalized (6JWB: `- !!str a` moves to column 0);
  - quoting styles are mostly kept; tags and anchors are kept.
- **`emit.yaml`** comes from `emit`. It is what an emitter writes from `test.event`, keeping scalar
  styles and flow/block structure. Since 2022 it is regenerated with YAML::PP's `yamlpp-parse-emit`.
  Examples:
  - 4MUZ/00 (`{"foo"\n: "bar"}`) becomes `"foo": "bar"`;
  - 6ZKB drops the comment;
  - KSS4 omits the final `...` that its `out.yaml` has.
- **Both files are one emitter's choices, not a specification.**
  - The same events can be written many ways.
  - Several files omit a `---` that the events record (`+DOC ---`): 4WA9 652Z 6CA3 6FWR 6WPF 9TFX
    B3HG DK95/* EX5H EXG3 L24T M6YH Q8AD T26H T4YY T5N4 VJP3/01 (rapidyaml's list).
  - 4ABK's `out.yaml` writes `null` where the input has an empty scalar.
  - **Byte equality with them is not a correctness criterion.** What every serious runner checks
    instead (rapidyaml, eemeli/yaml, go-yaml) is semantic: parse `out.yaml`/`emit.yaml` and compare
    the events or the JSON with the case's (section 7.5).
- eemeli/yaml 2.9.1 checks the data level: all 242 `out.yaml` and 53 `emit.yaml` files load to the
  same data as their `in.yaml`. The only exceptions are its HWV9/QT73/M7A3 document-count behavior.

### 1.8 The spec examples in the suite

The 1.2.2 spec (`yaml-spec/spec/1.2.2/spec.md`, same numbering as 1.2.0/1.2.1) has 132 examples:

| Chapter | Examples |
|---|---:|
| 2 | 28 |
| 5 | 14 |
| 6 | 29 |
| 7 | 24 |
| 8 | 22 |
| 9 | 6 |
| 10 | 9 |

Of these, 100 are in the suite under their own name, as 115 cases. The 15 doubled ones have a
`[1.3]` variant. Three more appear under other names:

- 7T8X covers 8.10–8.13 together.
- 4ABK is a modified 7.17.
- 9MMW is a modified 7.21.

| Example | Case(s) |
|---|---|
| 2.1–2.18 | FQ7F SYW4 PBJ2 229Q YD5X ZF4X JHB9 U9NS J9HZ 7BUB M5DY 9U5K 6JQW 96L6 6VJK HMK4 G4RS 4CQQ |
| 2.24–2.28 | C4HZ 2XXW J7PZ UGM3 RZT7 |
| 5.3–5.9, 5.12 | S9E8 UDR7 98YD CUP7 5BVJ 9SHH 27NA, J3BT |
| 6.1–6.14 | 6HB6 A2M4 6BCT 4ZYM 5GBF/XV9V 93WF/K527 MJS9 6WPF/TL85 5NYZ 8G76 P94K Q9WF 2LFX/6LVF BEC7 |
| 6.16, 6.18–6.24, 6.26, 6.28, 6.29 | U3C3, 6WLZ/9WXW P76L CC74 5TYM Z9M4 HMQ5 7FWL, 6CK3, S4JQ, JS2J |
| 7.1–7.16 | 3GZX WZ62 FRK4 LQZ7 NP9H/Q8AD 7A4E/9TFX 4GC6/SSW6 87E4 PRH3/T4YY DBG4 L9U5 HS5T 5KJE 8UDB 5C5M DFF7 |
| 7.17, 7.21 | 4ABK, 9MMW (modified) |
| 7.18–7.20, 7.23, 7.24 | C2DT QF4Y CT4Q, Q88A LE5A |
| 8.1, 8.2, 8.4–8.10 | P2AD 4QFQ/R4YG, A6F9 F8F9 K858 M9B4/T5N4 DWX9/T26H B3HG/G992 7T8X |
| 8.11–8.13 | 7T8X |
| 8.14–8.22 | JQ4R W42U TE2A 5WE3 S3PD V9D5 735Y M5C3/Z67P 57H4 |
| 9.2–9.6 | RTP8 M7A3 UT92 W4TN 6ZKB/9DXL |

**Missing (29), to port by hand from `spec.md` (section 7.7):**

- **2.19–2.23** (integers, floats, miscellaneous, timestamps, explicit tags): schema-dependent; 2.22
  needs the 1.1 timestamp type.
- **5.1, 5.2**: BOM.
- **5.10**: reserved indicators `@` and `` ` ``; an error.
- **5.11**: line break characters.
- **5.13, 5.14**: escapes, and invalid escapes.
- **6.15, 6.17**: repeated directives; errors. SF5V covers 6.15's idea.
- **6.25, 6.27**: invalid verbatim and shorthand tags; errors.
- **7.22**: invalid implicit keys; an error.
- **8.3**: invalid block scalar indentation indicators; errors.
- **9.1**: BOM document prefix.
- **10.1–10.9**: failsafe, JSON and Core examples, including the JSON and Core tag resolution
  tables. yaml-test-schema covers these better (section 4.1).

Several of the missing ones are exactly the uncovered areas of section 1.3: BOM, line breaks, escapes.

### 1.9 Quirks a runner must know

1. Enumerate subtests at depth 2 with any number of digits (Y79Y/000–010), and skip `name/`,
   `tags/` and `.git/`.
2. On error cases, ignore `in.json`, `out.yaml` and `emit.yaml` (12 stale files).
3. Read `in.json` as a JSON sequence (section 1.6). An empty file means zero documents.
4. `out.yaml`/`emit.yaml` are compared semantically, never byte for byte (section 1.7).
5. 2JQS (`: a` then `: b`) is valid YAML with duplicate (null) keys and has no `in.json`.
   - A loader that rejects duplicate keys must still produce its events.
   - Four implementations skip it: eemeli/yaml, SnakeYAML Engine, go-yaml, libyaml.
6. 15 valid cases have collection keys: 4FJ6 6BFJ 6PBE 9MMW KK5P LX3P M2N8/00 M2N8/01 M5DY Q9WF
   RZP5 SBG9 V9D5 X38W XW4D. Their events must work; a document model that cannot store such keys
   fails them (rapidyaml's tree, go-yaml, YAML::PP).
7. Tabs are the hardest area: DK95/*, Y79Y/*, the 12 `upto-1.2` cases, 6CA3, Q5MG, DC7X, K54U, UV7Q
   and NB6Z. DK95/01 and JEF9/02 are the cases most often failed by other parsers (section 2.3).
8. Inputs with no final newline (8 cases) and the single-character streams SM9W/00 (`-`) and
   SM9W/01 (`:`) exercise end-of-input handling.

---

## 2. How other implementations run it, and their skip lists

Checked 2026-10-03 at each repository's default branch. The normalized lists are in the research
notes, not committed.

### 2.1 Per implementation

| Implementation (commit, date) | Suite pin | What it compares | Skips / expected failures |
|---|---|---|---|
| **libfyaml** (`6ccf9b47`, 2026-09-29), `test/testsuite*.test` | `6e6c296a` | `fy-tool --testsuite` events vs `test.event` for all 402; errors must fail; `-mjson` through `jq --sort-keys` vs `in.json`; its own emitter examples | **Events: none.** JSON: UGM3 skipped (jq rewrites `12.00` as `12`), C4HZ xfail ("requires schema support"). Document modes: 2JQS (duplicate keys), X38W (duplicate keys after resolution) |
| **rapidyaml** (`f9d46ec8`, 2026-09-06), `test/testsuite/testsuite_parts.cpp` | `data-2022-01-17` | `in.yaml`, `out.yaml`, `emit.yaml` each parsed to tree and events vs `test.event`; `in.json` parsed; errors checked | "Valid YAML that fails: empty. Missing errors: empty." With tab tokens off (the default build): 6BCT A2M4 DC7X J3BT K54U Y79Y/004,006–010. Suite data workarounds: the 18 multi-document `in.json`, 4ABK `out.yaml`, about 25 `out.yaml`/`emit.yaml` files missing `---`. The 15 collection-key cases go through events instead of the tree |
| **eemeli/yaml** (`528ef30d`, 2026-09-23), `tests/yaml-test-suite.ts` | its fork `50861920` (src form) | events, errors, `in.json`, stringify + reparse, `out.yaml` as data | 2JQS ("duplicate empty keys are invalid"), 9MMA errors ("allow stream with directive & no docs"), SF5V errors ("allow duplicate %YAML directives") |
| **YamlDotNet** (`4f7e6e34`, 2026-09-15), `YamlDotNet.Test/Spec/` | `6e6c296a` | events with `{}`/`[]` removed; serializer round trip vs `out.yaml` | Parser: none, **but subtests are never run** (top-level `in.yaml` only). Serializer: 159 ids ignored, 154 of them "TODO: research" |
| **SnakeYAML Engine** (`08833ea4`, 2026-10-03), `SuiteUtils.java` | vendored copy, identical to `6e6c296a` | events (compared only up to the shorter list), compose, emit + reload | Should fail but parse (7): 9JBA CVW2 9C9N SU5Z QB6E Y79Y/003 6CA3. Valid but error (38): HWV9 NB6Z VJP3/01 5MUD 9SA2 QT73 CFD4 NJ66 NKF9 K3WX 5T43 SM9W/01 4MUZ/00–02 UKK6/00 2JQS 6M2F S3PD FRK4 NHX8 M2N8/00 Q5MG DBG4 M7A3 DK3J W5VH 58MP UV7Q HM87/00 HS5T UT92 W4TN FP8R WZ62 7Z25 DK95/01 (DK95/01 is an error case, so it may be listed by mistake). Also JEF9/02 ("not according to the spec") |
| **NimYAML** (`dbeeafe0`, 2026-05-30), `test/tparser.nim` | submodule `6e6c296a` | events for all cases; errors must raise | none listed (the 2024 matrix shows 0.16.0 failing 18 error cases and 6 valid ones) |
| **saphyr** (`a9c9154b`, 2026-10-03) and **yaml-rust2** (`e1206944`, 2026-09-10), `tests/yaml-test-suite.rs` | `src/` at `45db50ae` | events only, normalized: anchors renumbered, `---`/`...`/`{}`/`[]` dropped | none (only the upstream ZYU8 skip) |
| **go-yaml v4** (`823c494d`, 2026-09-30), `yts/known-failing-tests` | `data-2022-01-17` | Load (error iff `error`), events, Marshal vs `out.yaml`, JSON | 222 lines, no reasons. Parse: 91 cases. JSON: 57. Marshal: 10 (DFF7 JEF9/02 UGM3 Y79Y/003–009). `make test` requires the failure count to equal the list length |
| **libyaml** (`90a56d45`, 2026-08-21; `run-test-suite` branch `cc9cb7b5`, 2020-05-25) | **data-2020-02-11** | events (valid only), errors, emitter output vs `out.yaml` text | Parser 34: 2JQS 2LFX 2SXE 4ABK 4MUZ 5MUD 6BCT 6LVF 6M2F 7Z25 8XYN 9MMW 9SA2 A2M4 BEC7 DBG4 DK3J FP8R FRK4 HWV9 K3WX KZN9 M7A3 NHX8 NJ66 Q5MG QT73 R4YG S3PD UT92 W4TN W5VH WZ62 Y2GN. Missed errors 10: 9C9N 9HCY 9JBA CVW2 EB22 QB6E RHX7 S98Z SU5Z X4QW. Emitter: 72 |
| **YAML::PP** (`00d0e95a`, 2026-06-17), `t/1*.t`, `t/21.emit.t` | subrepo, identical to the release | events, errors, JSON, emit | Events: 4FJ6 9MMW LX3P Q9WF 6BFJ CT4Q M2N8/01 UKK6/01. Errors: CXX2 9KBC S98Z T833 5LLU. Plus 27 "events might not match" on error cases, 8 JSON, about 33 emit |
| **HsYAML** (`e0e9dae5`, 2026-08-13) | an unpinned clone, `.tml` form | events | none ("passed: 316 … failed: 2") |
| **yaml-reference-parser** (`d58347b9`, 2026-06-14) | main, testml | events and errors | none; it is the oracle of play.yaml.com |

### 2.2 There is no "everyone skips this" set

The parsers built directly from the 1.2 grammar or with full suite discipline list nothing for parser
events: libfyaml, rapidyaml (with tab tokens), NimYAML, saphyr, yaml-rust2, HsYAML and the reference
parser.

The long lists come from the libyaml lineage: libyaml itself, go-yaml (a libyaml port), PyYAML,
ruamel, and SnakeYAML Engine, which says that "all 4 similar parsers fail (go-yaml, libyaml, PyYAML,
Ruamel)" its listed cases. No case is skipped by more than 4 of the 13 implementations in parser
mode.

**YamlBeef's target is therefore every case, with an empty expected-failure list for events and
errors.**

Cases that recur in skip lists, by theme:

| Theme | Cases | Who skips |
|---|---|---|
| Duplicate or empty keys | 2JQS (4 of 13 in parser mode, 6 in any mode); CFD4 NKF9 6M2F S3PD FRK4 | eemeli, SnakeYAML, go-yaml, libyaml |
| Flow-key colon / adjacent value | 4MUZ 5MUD K3WX 9SA2 NJ66 5T43 58MP UKK6 HM87 652Z DBG4 W5VH | the libyaml lineage |
| Documents and markers | 7Z25 M7A3 UT92 W4TN HWV9 QT73 NHX8 | the libyaml lineage |
| Lenient directives | 9MMA SF5V MUS6 9HCY EB22 RHX7 | eemeli, libyaml |
| 1.3-reserved directives | 2LFX 6LVF BEC7 | libyaml |
| Missed errors | 9C9N 9JBA CVW2 SU5Z QB6E X4QW S98Z G5U8 YJV2 (comments without preceding space, under-indented flow or quoted continuation lines, block scalar leading-space rules) | lenient parsers |
| Tabs | DK95/* Y79Y/* 6BCT A2M4 DC7X J3BT K54U Q5MG 6CA3 HS5T UV7Q NB6Z | rapidyaml's default build, go-yaml, libyaml, SnakeYAML |
| Collection keys in native trees | 4FJ6 6BFJ 6PBE 9MMW KK5P KZN9 LX3P M2N8 M5DY Q9WF RZP5 SBG9 V9D5 X38W XW4D | document/loader modes only |
| Suite data | multi-document `in.json` (18 ids), `out.yaml` missing `---`, UGM3 (jq number formatting), C4HZ/565N (tags in JSON) | rapidyaml, libfyaml, eemeli |

### 2.3 The YAML test matrix and play.yaml.io

<https://matrix.yaml.info/> is generated by perlpunk/yaml-test-matrix (MIT, `d09a8ce0`, 2022-02-26).

- It is served from yaml-test-suite's `gh-pages`, last regenerated on 2024-06-10 against
  data-2022-01-17.
- It runs the yaml-runtimes Docker images (section 3).
- Rows are cases (only the 308 valid ones get full detail). Columns are `<lib>.<view>`, 37 views,
  covering event, json and native output.
- Each cell is ok, diff, error, n/a, or n/i (not implemented, from `ni.yaml`).
- Library-specific normalizations live in `lib/perl5/YAML/Matrix.pm`: anchors renumbered, doc markers
  or quoting styles dropped for parsers that lose them.

Event results as of the 2024 run (old versions; rapidyaml's current code claims zero failures):

| Processor | Valid ok / 308 | Errors detected / 94 |
|---|---:|---:|
| libfyaml 0.7.12 | 308 | 94 |
| Perl reference parser 0.0.5 | 308 | 94 |
| eemeli/yaml 2.4.5 | 307 | 92 |
| NimYAML 0.16.0 | 302 | 76 |
| YAML::PP 0.38 | 300 | 90 |
| HsYAML 0.2.1 | 298 | 94 |
| YamlDotNet 11.2.1 | 293 | 83 |
| yaml-cpp 0.8.0 | 278 | 60 |
| rapidyaml 0.4.0 | 274 | 32 |
| ruamel 0.18.6 | 265 | 80 |
| libyaml 0.2.5 | 252 | 78 |
| yaml-rust 0.4.4 | 251 | 66 |
| PyYAML 5.3.1 | 249 | 80 |

JSON (`json_ok` of 279; libfyaml 278, YAML::PP 277, eemeli 276, HsYAML 269):

| Processor | json_ok |
|---|---:|
| ruamel | 234 |
| psych | 226 |
| go-yaml v2 | 224 |
| js-yaml | 224 |
| PyYAML | 222 |
| YamlDotNet | 173 |

The hardest cases across the 13 event processors:

- 8 failures each: DK95/01 and JEF9/02.
- 7 failures each: 9JBA CVW2 DK95/04 G5U8 L24T/01 MUS6/01 QB6E SU5Z YJV2.

In JSON the worst are M7A3 (13 of 16 processors), and HWV9, JEF9/02, QT73, UT92 and VJP3/01 (12
each). These are mostly document-count questions.

**play.yaml.io** now redirects to <https://play.yaml.com> (yaml/yaml-play, `bc6c3cdc`, 2026-06-22).

- It runs about 17 parsers side by side on any input and shows their events.
- The in-browser yaml-reference-parser, generated from the 1.2 grammar, is the oracle: disagreeing
  parsers get a red border.
- It can browse the suite and submit new cases as pull requests.
- It is the quickest way to settle "what should this input produce" during development.

---

## 3. yaml-runtimes and reusing its adapters

<https://github.com/yaml/yaml-runtimes> is MIT (Tina Müller, Ingy döt Net). Pin `e21316f0`,
2024-06-10.

- **What it is.** Alpine Docker images (`yamlio/alpine-runtime-<env>` for static, perl, python, node,
  dotnet, haskell, lua, ruby, java and others). Each library installs programs named
  `/yaml/bin/<lib-id>-<format>`.
- **`list.yaml`** is the registry: id, name, homepage, language, source URL, version, build script and
  `tests: [formats]`.
- **The contract** is minimal: YAML on stdin, output on stdout. A non-zero exit or any stderr output
  means an error. The matrix wraps each call in `timeout 3`. The formats:

  | Format | Output |
  |---|---|
  | `event` | exactly the `test.event` format of section 1.5 |
  | `json` | the loaded data, one JSON per document; layout varies, so the matrix normalizes with `jq --sort-keys` |
  | `yaml` | the stream re-emitted |
  | `perl` / `py` / `raw` | native dumps |
  | `yeast` | the reference parser's events |
- **Adapters.** 23 active libraries, of which 21 have an event or json adapter:

  | Library id | Version | Adapters |
  |---|---|---|
  | c-libyaml | 0.2.5 | event, yaml (libyaml's own `run-parser-test-suite`/`run-emitter-test-suite`) |
  | c-libfyaml | 0.7.12 | event, json, yaml (`fy-tool --testsuite`/`-mjson --resolve`/`--dump`) |
  | cpp-rapidyaml | 0.4.0 | event (`ryml-yaml-events`) |
  | cpp-yamlcpp | 0.8.0 | event |
  | dotnet-yamldotnet | 11.2.1 | event, json |
  | go-yaml | v2 | json |
  | hs-hsyaml | – | event, json |
  | js-jsyaml | – | json |
  | js-yaml | eemeli 2.4.5 | event via `yaml/dist/test-events.js`, json, yaml |
  | lua-lyaml | – | json |
  | nim-nimyaml | 0.16.0 | event |
  | perl-pp | – | event, json, yaml |
  | perl-pplibyaml | – | event, json, yaml |
  | perl-refparser | – | event |
  | perl-syck, perl-tiny, perl-xs, perl-yaml | – | json |
  | py-pyyaml | 5.3.1 | event, json, yaml |
  | py-ruamel | 0.18.6 | event, json, yaml |
  | ruby-psych | – | json |
  | rust-yamlrust | 0.4.4 | event |

  The SnakeYAML adapters exist but are disabled.
- **Adapter size.** Each is 10–60 lines (`docker/*/testers/`, `utils/`; 100 files, 78 KB in all).

**Can the benchmark's correctness track reuse it? Yes: the conventions and the adapter sources, not
the Docker layer.**

- The `<lib>-event` / `<lib>-json` / `<lib>-yaml` stdin→stdout contract is the right shape for
  `bench/`. YamlTester itself should honor it too (section 7.1), so that YamlBeef is one more column.
- Every library can be installed natively: pip, npm, gem, go, cargo, dotnet, or cmake for libyaml,
  libfyaml, rapidyaml and yaml-cpp. Several adapters are tools inside the library itself:
  - libyaml `tests/run-parser-test-suite`;
  - libfyaml `fy-tool --testsuite`;
  - rapidyaml `ryml-yaml-events`;
  - eemeli `yaml/dist/test-events.js`.
- Copy the MIT adapters with attribution, re-pinned to current versions. The pins in `list.yaml` are
  stale: PyYAML 5.3.1, go-yaml v2, the unmaintained yaml-rust instead of saphyr/yaml-rust2, and
  rapidyaml 0.4.0.
- Port two things from yaml-test-matrix (MIT):
  - the normalizations in `Matrix.pm`;
  - the `ni.yaml` not-implemented map.

  Without them, libraries that drop styles or renumber anchors show spurious diffs.
- The track reports per library: events ok/diff/error over the 308 valid cases, errors detected over
  the 94, and JSON ok over the 279. That is the same table as section 2.3, so the numbers can be checked
  against the matrix.
- `bench/` owns this work; this document only fixes the format.

---

## 4. Other suites and reference data

### 4.1 Fetched: perlpunk/yaml-test-schema

<https://github.com/perlpunk/yaml-test-schema> is MIT (Tina Müller, 2024). Pin `0276b888`,
2024-11-23. HTML view: <https://perlpunk.github.io/yaml-test-schema/>.

There is no schema test data in yaml-test-suite or yaml-spec; this is it.

**The master file `yaml-schema.yaml`** (25.8 KB, 890 lines) maps an input to a schema list:

```yaml
'True':
  core, yaml11: ['bool', 'true()', 'true']
  failsafe, json: ['str', 'True', 'True']
'08':
  failsafe, json: ['str', '08', '08']
  yaml11: ['str', '08', '08']
  core: ['int', '8', '8']
'!!int 0o7':
  core: ['int', '7', '7']
```

- **Keys** of the inner map are schema lists; split them on `, `.
- **Values** are `[type, loaded, dumped]`:
  - type is one of str, bool, int, float, null, inf, nan;
  - loaded is a literal, or one of `true()`, `false()`, `null()`, `inf()`, `inf-neg()`, `nan()`;
  - dumped is how an emitter must write the value back, without `---`. For example, `'+23'` must be
    quoted under Core because it would read back as an int.
- **Input conventions:** the input `#empty` means the empty scalar. Inputs starting with `!!tag ` are
  explicitly tagged.
- **A schema missing from an entry means an error** under that schema: an invalid value for an
  explicit tag.

**Generated files.** `data/schema-<s>.yaml` (with `input: error` entries) and `data/schema-<s>.json`
(without them) flatten the master file per schema.

- The JSON is the source of truth: loading the `.yaml` versions of failsafe and JSON with PyYAML loses
  13 keys.
- Counts from the JSON files (287 inputs: 102 plain, 185 tagged):

| Schema | Valid | Errors | Types of the valid entries |
|---|---:|---:|---|
| failsafe | 191 | 96 | str 191 |
| json | 203 | 84 | str 176, float 13, int 8, bool 4, null 2 |
| core | 245 | 42 | str 132, int 35, float 32, inf 18, bool 12, null 10, nan 6 |
| yaml11 | 272 | 15 | str 107, int 54, bool 44, float 33, inf 18, null 10, nan 6 |

Notable rules the data encodes:

- **JSON schema:** plain scalars that match none of its forms are strings (`True` → str), as in the
  spec's examples.
- **Core:** leading zeros are decimal (`0011` → 11, `08` → 8), following the regex `[-+]?[0-9]+`.
  `0o`/`0x` are octal and hex. `.inf`/`.Inf`/`.INF` and the NaN forms are recognized.
- **YAML 1.1:** `y`/`n`/`yes`/`on`/`off` booleans, `0`-prefixed octal, `0b` binary, sexagesimal
  `190:20:30`, `_` separators.

**Use** (section 7.6): this drives YamlBeef's resolver tests for each supported schema (Core by
default, JSON and failsafe as options, 1.1 if offered), from the loaded column. It also drives the
emitter's quoting tests from the dumped column: dumping the loaded value must give the dumped text,
and reading that text back must give the same type and value. PyYAML vendors the yaml11 file as
`tests/legacy_tests/data/yaml11.schema`.

### 4.2 Not fetched: reference or port by hand

| Source | License, pin | What it holds | Use for YamlBeef |
|---|---|---|---|
| yaml/yaml-spec `spec/1.2.2/spec.md` | No license file; the text says "may be freely copied, provided it is not modified". `1b1a1be4` (2023-05-23) | **Fetched** (0.2 MB) for the 29 missing examples (section 1.8) and the chapter 10 schema rules | Port the missing examples as fixtures, with our own expectations |
| yaml/yaml-grammar | no license; `75083c2a` (2024-11-26) | The 211 productions of 1.2 as `yaml-spec-1.2.yaml`/`.json` | Reference for the parser, not tests |
| yaml/yaml-reference-parser | no license; `d58347b9` (2026-06-14) | Grammar-generated parsers. `test/*.tml` has 68 small cases (parse-block 21, -flow 17, -stream 12, -props 9, -scalar 9) in the event format | Oracle via play.yaml.com; port a few cases |
| yaml/libyaml `tests/` | MIT; `90a56d45` (2026-08-21) | C programs only: `run-parser-test-suite.c` is the event-format reference, plus `run-emitter-test-suite.c` and `test-reader.c` (UTF-8/16 decoding cases inline). `examples/` holds 9 tiny files | The event printer is the format's definition (section 1.5); port the reader's encoding cases |
| yaml/pyyaml `tests/legacy_tests/data` | MIT; `34a9bf82` (2026-06-17) | 574 files, 147 KB, **YAML 1.1**. Extensions: `.data` 197, `.canonical` 91, `.loader-error` 82, `.code` 50 (Python expressions), `.tokens` 28, `.structure` 28, `.emitter-error` 16, `.error` 13, `.detect` 9 (1.1 implicit tags), `.events` 6, `.unicode` 3, `.stream-error` 3, and others. Includes 133 `spec-*.data` files from the **1.1** spec | Do not run; 1.1 resolution and Python specifics. Hand-port the `.stream-error` and `.loader-error` encoding cases (invalid UTF-8, odd UTF-16) and the `.unicode` samples |
| SnakeYAML (bitbucket.org/snakeyaml/snakeyaml) | Apache-2.0; `7b8b171c` (2026-08-30) | `src/test/resources`: 633 files. 394 are a PyYAML copy; the rest are issues (83), spec (49), recursive (22) | Issue inputs as regression ideas only |
| SnakeYAML Engine | Apache-2.0; `08833ea4` (2026-10-03) | A copy of this suite plus PyYAML data. Schema tests are Java assertions (`schema/*Test.java`) | The deviation list (section 2.1); yaml-test-schema supersedes the schema tests |
| ruamel.yaml | MIT; Mercurial on SourceForge (<https://sourceforge.net/p/ruamel-yaml/code/>), `18535afd` = 0.19.1 (2026-01-02) | `_test/`: about 38 pytest files (comments, indentation, anchors, spec examples, floats, ints) and 570 data files (mostly the PyYAML copy) | Port comment and indentation round-trip cases by hand; needs `hg` |
| ruamel-yaml-data | Mercurial, `44ffb07e` (2025-05-19); no license file seen | 64 multi-document test files in 18 directories. A metadata document (`type: rt`, `yaml_version`) is followed by `!YAML` documents that must round-trip unchanged; `<SPC>`/`<TAB>`/`<NL>` stand in for invisible characters | The best round-trip (comments, styles) expectations available. Port the anchor, comment, literal and string ones by hand |
| eemeli/yaml `tests/` | ISC; `528ef30d` (2026-09-23) | Not data-driven: 36 Jest files. `tests/doc/YAML-1.2.spec.ts` has 117 spec examples with the expected JS value, errors and warnings (42 KB). `pr104/billion-laughs.yml` and `quadratic.yml` | Expected values of spec examples, especially the missing ones of section 1.8, to cross-check our ports. Use the billion-laughs and quadratic inputs for the limits fixtures |

---

## 5. Real-world corpora

These are used for well-formedness and round-trip checks, not for conformance. All were fetched with
the patterns in `fetch-suites.sh`.

- "Invalid" was counted with eemeli/yaml 2.9.1 (YAML 1.2, duplicate keys allowed). "Dup keys" are the
  extra files it rejects with unique keys on.
- A survey with PyYAML 6.0.3 and ruamel.yaml 0.19.1 agreed, except for PyYAML construction failures
  on valid 1.2 input such as `{{x}}` (a flow map as a key).
- None of the 5,319 files has a BOM. 4 use CRLF.

| Corpus (`corpora/…`) | Source, commit (date) | License | YAML files | Bytes | Invalid | Dup keys | Character |
|---|---|---|---:|---:|---:|---:|---|
| `k8s-examples` | kubernetes/examples `d6b8cd27` (2026-03-03) | Apache-2.0 | 250 | 195,146 | 0 | 5 | Kubernetes manifests (208 under `_archived/`). Multi-document, comments, block scalars, 3 CRLF files, `{{replicas}}` placeholders that are valid flow maps |
| `k8s-website-examples` | kubernetes/website `77db41e9` (2026-10-03), `content/en/examples/` | **CC BY 4.0** (the repository's only license; no separate code license) | 404 | 229,174 | 1 | 0 | Manifests from the docs; multi-document, `...`. One file is valid 1.2 that PyYAML rejects: a bare document after `...` (`validatingadmissionpolicy/failure-policy-ignore.yaml`). One is invalid: `\'` in a double-quoted string (`pods/inject/envars-file-container.yaml`) |
| `starter-workflows` | actions/starter-workflows `e3c451d6` (2026-08-03) | MIT | 187 | 398,756 | 0 | 0 | GitHub Actions workflows: comments, `${{ }}` plain scalars, block scalars |
| `awesome-compose` | docker/awesome-compose `30f4b7f6` (2026-06-15) | CC0-1.0 | 53 | 25,993 | 0 | 0 | Compose files; small smoke test |
| `schemastore-tests` | SchemaStore/schemastore `de76181a` (2026-10-03), `src/test/`, `src/negative_test/` | Apache-2.0 | 913 | 1,427,418 | 0 | 0 | The most diverse: dozens of config formats (CI systems, Dependabot, sublime-syntax, …), `%YAML 1.2`, `?` complex keys, `!!` and custom tags, `<<`. Negative tests break the JSON schema but are valid YAML |
| `digitalocean-openapi` | digitalocean/openapi `4a87b3bd` (2026-10-03) | Apache-2.0 | 3,203 | 3,193,517 | 0 | 0 | Hand-written multi-file OpenAPI: block scalars in most files, anchors, varied styles. Best for style-preserving round trips |
| `prometheus-config` | prometheus/prometheus `961c9ba4` (2026-10-03), `config/testdata/`, `documentation/examples/` | Apache-2.0 | 238 | 82,287 | 0 | 1 | Config test data: `!!binary`, `*.bad.yml` that are semantically bad but parse (`section_key_dup.bad.yml` has a duplicate key) |
| `mkdocs-material` | squidfunk/mkdocs-material `6d3dc570` (2026-10-02) | MIT | 25 | 115,417 | 0 | 0 | `mkdocs.yml` with `!!python/name:` tags, anchors |
| `jekyll` | jekyll/jekyll `541d8b2e` (2026-09-17) | MIT | 46 | 90,802 | 1 | 0 | `_config.yml`, data files, workflows. One deliberate bad fixture: `test/source/_posts/2008-02-03-wrong-extension.yml` (a backtick starts a plain scalar) |
| **total** | | | **5,319** | **5,758,510** | **2** | **6** | |

The expected-invalid list is two files:

- `k8s-website-examples/content/en/examples/pods/inject/envars-file-container.yaml`: an invalid escape;
- `jekyll/test/source/_posts/2008-02-03-wrong-extension.yml`.

The 6 duplicate-key files are valid syntax that a duplicate-key policy may reject:

- 5 under `k8s-examples/_archived/`;
- `prometheus-config/config/testdata/section_key_dup.bad.yml`.

Both lists go into `tests/corpus-expected.txt` (section 7.8).

**Surveyed and not included:**

| Candidate | Why not |
|---|---|
| ansible/ansible-examples | No license file |
| ansible/ansible test data and ansible-lint | GPL-3.0 |
| bitnami/charts | Apache-2.0, but `values.yaml`/`Chart.yaml` are 228 files and 8.3 MB of uniform commented YAML; templates are not YAML. A 7-chart subset (redis, postgresql, nginx, kafka, mongodb, wordpress, keycloak; about 0.6 MB) is possible later |
| APIs-guru/openapi-directory | The repository is CC0, but definitions "acquired from public sources" are used under fair use, and the files were reformatted by its tooling, so the style is uniform. For a throughput input, a sparse subset (kubernetes.io v1.10.0 3.3 MB, digitalocean.com 1.6 MB, box.com 1.2 MB, slack.com 0.7 MB, docker.com engine 1.33 0.4 MB, spotify.com 0.3 MB) at `f04b8d0b` (2026-04-20) is what `bench/` might fetch |
| GitLab CI templates (`gitlab-org/gitlab` `lib/gitlab/ci/templates`, MIT, 133 files) | Good content: `!reference`, `<<` merges (2 files repeat `<<` in one mapping, a duplicate key under 1.2), anchors. But a sparse clone pulls 23 MB of `.git`, and the path archive (`/-/archive/<sha>/…?path=…`) is generated on demand, so its SHA-256 is not guaranteed stable. Add it if the archive proves stable |
| home-assistant/core (`services.yaml`, tests; Apache-2.0, 500 files, 0.5 MB) | `!include`, `!input` custom tags; 5 deliberate bad fixtures. File names contain spaces and the repository is huge; a candidate for later |
| conda-forge `meta.yaml` recipes | Jinja templates, not YAML |
| github-linguist samples | 3 files with unclear provenance |
| OAI/OpenAPI-Specification | Only 13 archived examples are left |
| yaml/yaml-spec | Only 3 trivial YAML files |

---

## 6. Licensing: why everything is fetched, not vendored

YamlBeef is MIT. The terms of what it uses:

- **MIT:** yaml-test-suite (Ingy döt Net), yaml-test-schema (Tina Müller), yaml-runtimes,
  yaml-test-matrix, libyaml, PyYAML, ruamel.yaml, starter-workflows, mkdocs-material, jekyll.
- **ISC:** eemeli/yaml.
- **Apache-2.0:** SnakeYAML and SnakeYAML Engine, kubernetes/examples, SchemaStore, digitalocean/openapi,
  prometheus.
- **CC0:** awesome-compose.
- **CC BY 4.0** (attribution required): kubernetes/website.
- **No license file:** yaml-spec (its text: "may be freely copied, provided it is not modified"),
  yaml-grammar, yaml-reference-parser, ruamel-yaml-data.

The suite alone could be vendored with its notice. The spec text cannot be modified, the corpora need
per-source attribution, and the uniform rule of the siblings (pinned fetch into git-ignored
`tests/suites/`) keeps the repository small and the provenance exact. So everything is fetched, and
nothing derived from those files is committed:

- no copied inputs;
- no expected outputs generated from them.

What the repository commits is YamlBeef's own work:

- expectation and expected-deviation lists;
- golden error messages;
- hand-written fixtures, including the missing spec examples ported with our own expectations, with
  a citation;
- the comparison tools.

---

## 7. Runner design

The design follows JsonBeef's `test-json-suite.sh` and XmlBeef's `test-xml-conformance.sh` on
FormatCore's `tools/test-lib.sh`: binary check, `tl_run` with timeouts, `UPDATE_GOLDEN`, expected
failures with the unexpected-pass rule, and the PASS/FAIL footer.

### 7.1 The YamlTester interface

`YamlTester [mode] [options] FILE` (or `-` for stdin):

| Exit status | Meaning |
|---|---|
| 0 | accepted; output on stdout |
| 1 | rejected; `line:column: Kind: message` on stderr (1-based, column in code points, as in the siblings) |
| 2 | usage error |
| 3 | the emitter's own output was rejected on reread |
| 4 | cannot be represented in the requested output, e.g. a collection key in `-json` |

Anything else (a crash, an assertion, a leak report in the leak build) is a failure.

**Modes.** Every reading mode prints the same thing for the same input, so one expectation serves all:

| Mode | What it prints |
|---|---|
| `-events` (default) | The pull parser's events in the section 1.5 format, straight from the reader. No document is built; anchors and tags are printed as parsed, with tag shorthands resolved through `%TAG` |
| `-document-events` | Builds the document (nodes with styles, anchors and tags kept, aliases as alias nodes, not expanded), then prints the events by walking it. Must equal `-events` exactly |
| `-stream N` | Events read from a `Stream` through an N-byte buffer, so refills land inside indicators, multibyte UTF-8, escapes, block scalar headers, `---`/`...` and implicit-key lookahead. The runner uses N = 1 and 16. `-stream-document N` builds the document the same way |
| `-json` | Loads with the Core schema and writes one compact JSON text per document, each on its own line (section 7.4) |
| `-emit` | Parses, then writes the stream back with YamlBeef's emitter from the events, keeping styles where the emitter supports them. `-emit -canonical` is the normalized dump: block style and default quoting, the `out.yaml` analogue |
| `-preserve -echo` | Reads with style and comment preservation and writes the document back unchanged. Must equal the input bytes (corpora) |
| `-collect` | Collect-errors mode: prints every error (same format, one per line) and recovers. The first error must equal the golden one, and recovery must terminate |

**yaml-runtimes compatibility.** The `-events`, `-json` and `-emit` forms read stdin when FILE is `-`.
Thin wrappers (`yamlbeef-event`, `yamlbeef-json`, `yamlbeef-yaml`) make YamlBeef a column in the
benchmark's correctness track (section 3).

**Options:**

- `-schema core|json|failsafe|yaml11`;
- `-dup=error|keep|last` (duplicate keys; section 8);
- `-max-depth N`;
- `-max-alias-expansion N`;
- `-version 1.2|1.1` (the default when there is no directive).

### 7.2 `test-yaml-suite.sh`

1. Check `$BIN` (default `./build/Debug_Linux64/YamlTester/YamlTester`; set `BIN=` for Release) and
   `tests/suites/yaml-test-suite` (else print "run `bash tests/fetch-suites.sh`").
2. Discover the cases (section 1.9 rule 1) and apply `tests/suites-skip.txt` (`id<TAB>reason`,
   expected to stay empty).
3. For each case and each mode in `MODES` (`events stream1 stream16 document-events document-stream16
   json collect stream-collect document-collect emit canonical parse-out preserve`), run
   `timeout 10 $BIN …` and judge
   the outcome (section 7.3). The document modes run with `-dup keep`: duplicate keys are a composition
   rule, and 2JQS's two empty keys are valid syntax.
4. Compare the failures with `tests/expected-failures.txt` (`ID:mode<TAB>reason`, the key format of
   FormatCore's `tools/test-lib.sh`). An unlisted failure fails the run, and so does a listed case that
   passes. `UPDATE_EXPECTED=1` rewrites the list for review.
5. Log to `test-yaml-suite.log` and print a summary per mode:
   - valid events x/308;
   - errors x/94;
   - JSON x/279;
   - emit round trips x/308;
   - out/emit parses x/295;
   - golden error matches;
   - informational prefix matches;
   - crashes, timeouts, skips.

### 7.3 Expected outcome per case

| Case | Mode | Pass condition |
|---|---|---|
| valid (no `error`) | `events`, `document-events`, `stream*` | exit 0, and stdout **equals `test.event` byte for byte** |
| valid | `collect`, `stream-collect`, `document-collect` | exit 0, no errors, stdout equals `test.event` byte for byte |
| valid | `emit`, `canonical`, `parse-out` | section 7.5 (`tests/tools/yaml-events-normalize.py style` or `full`) |
| valid | `preserve` | `-emit -preserve` (read with PreserveStyle, written back) prints `in.yaml` byte for byte |
| error (`error` present) | every reading mode | exit 1, and the first stderr line equals `tests/errors/<id>.err` (golden `line:column: Kind: message`; for subtests the file is `<ID>-<NN>.err`). The golden line must be the same in every mode, so streamed and in-memory reading fail identically. `UPDATE_GOLDEN=1 MODES=events` writes the golden files for review |
| error | `events` (informational) | the events printed before the error, compared with `test.event`'s prefix. Logged as "prefix differs", never a failure (section 1.5) |
| error | `collect`, `stream-collect`, `document-collect` | exit 1; first error = golden; the run terminates, and the events stay balanced (YamlTester exits 5 when an end lacks its start, a mapping ends after a key, or a document or the stream ends with collections open) |

`test-yaml-fuzz.sh [seed] [mutants per input]` takes the collect modes further: it mutates every suite
input and every 50th corpus file (`tests/tools/yaml-mutate.py`: deletions, YAML's special characters,
swapped and duplicated lines, tabs; 1,527 mutants per seed), and each mutant must exit 0 or 1 with
balanced events. Its events and errors must match between memory and 1-byte streams; the one
exception is a UTF-16/32 encoding error, which memory finds before any event. And its first collected
error must be the error a plain read stops at.

Any other exit status, a timeout or a leak report is always a failure. A valid case must never exit 4
in event modes.

### 7.4 Comparing `in.json`

For the 279 valid cases with `in.json`, run `-json` and compare with `tests/tools/yaml-json-compare.py`
(about 40 lines):

1. Read both files as JSON sequences (`json.JSONDecoder.raw_decode` in a loop, skipping whitespace).
   An empty file is the empty sequence.
2. The sequences must have the same length and be pairwise equal under Python equality. That means:
   - objects are unordered (dict equality);
   - numbers compare by value (`2392` == `2392.0`, int vs float equal when numerically equal);
   - strings compare exactly.

   Use `parse_float=decimal.Decimal`, with int converted to Decimal, so that a 64-bit integer is not
   rounded through a double.
3. YamlTester's `-json` follows section 1.6:
   - Core schema for untagged plain scalars;
   - explicit `!!str`/`!!int`/`!!float`/`!!bool`/`!!null` applied;
   - any other tag keeps the node's kind and text (`!!binary` text, `!!set` as an object of nulls,
     `!!omap` as an array);
   - aliases expanded;
   - scalar keys printed as their text (`1` → `"1"`);
   - collection keys → exit 4.

   No `in.json` has a null, boolean or float key, so their spelling is YamlBeef's choice; the
   comparison never sees one. ±Infinity and NaN print as `.inf`/`-.inf`/`.nan` strings so the case
   shows up as a diff; none occurs in the suite.

There is no expected deviation for JSON: libfyaml's UGM3 problem is a jq artifact that Python
equality does not have, and its C4HZ problem is the tag rule above.

### 7.5 Emitter checks (`out.yaml`, `emit.yaml`)

The emitter is judged semantically. These checks are independent of each other. As implemented
(phase 5), normalization (a) drops every document marker (the writer starts every document after the
first with `---`), (c) puts plain, single- and double-quoted scalars in one class, and the canonical
check also compares `-json` of the input and of the output (`check_written` in test-yaml-suite.sh).
Two suite files are listed as expected deviations of `parse-out`: 4ABK's `out.yaml` and DK95/07's
`emit.yaml` write `null` for an empty scalar.

1. **Round trip** (`emit` mode, all 308 valid cases):
   - `$BIN -emit in.yaml` gives Y;
   - `$BIN -events Y` must exit 0;
   - its events must equal `test.event` after **style normalization**:

   | Normalization | Effect |
   |---|---|
   | (a) | `+DOC ---` → `+DOC`, and `-DOC ...` → `-DOC`; except that a document whose `+DOC` carries `---` in the original must keep it when it is not the first document, or when directives precede it |
   | (b) | flow markers ` {}`/` []` are kept: the emitter must keep flow vs block |
   | (c) | scalar styles are kept, except plain ↔ quoted changes the emitter makes deliberately: a plain scalar that cannot be written plain in its new context may become quoted, and the style character is then compared as "plain or quoted" |
   | (d) | anchors are compared after renumbering in order of appearance |

   The strict variant, `emit-strict`, applies only (a) and is the goal for the style-preserving
   emitter.
2. **`-emit -canonical`:** the same round trip with full normalization: all styles dropped and only
   the data and tags compared. This is the dumper's correctness check.
3. **Parsing the expected outputs** (`parse-out` mode): parse each `out.yaml` (242) and `emit.yaml`
   (53) of the valid cases, and compare its events with `test.event` under the same normalization as
   check 2. This tests the *parser* on 295 more inputs with known meaning, as rapidyaml does.
   - Expected deviation: 4ABK `out.yaml` (`null` written for an empty scalar, rapidyaml's list).
   - Any other failure of this check would be a parser bug or a new suite quirk, to be confirmed
     against play.yaml.com before listing it.
4. **Byte comparison with `emit.yaml`/`out.yaml`** is informational only: a count in the log, with
   no expectation list. It becomes a test only if YamlBeef's emitter deliberately adopts YAML::PP's
   layout (section 8).

### 7.6 Schema tests (`test-yaml-schema.sh` or a `[Test]` reading the files)

For each schema YamlBeef offers and each entry of `data/schema-<s>.json`:

- the scalar (plain, or with its `!!tag`) must resolve to the type and value given;
- dumping that value must give the `dumped` text;
- the error entries (in `schema-<s>.yaml`) must be rejected when loading with that schema;
- the `yaml11` file is used only if YAML 1.1 resolution is implemented.

All four counts of section 4.1 must pass. `test-yaml-schema.sh` (through `YamlTester -schema-test`)
does it, reading the `.yaml` data files with YamlBeef itself (they hold the error entries the `.json`
files drop). One entry is an expected mismatch (`tests/schema-expected.txt`): the master file gives
`!!float 3.3e+3` no json entry (an error) while it resolves the plain `3.3e+3` to a float under json,
and §10.2's float expression matches it. The data also settles that the JSON schema resolves unmatched
plain scalars, the empty one included, to strings.

### 7.7 Hand-written fixtures the suite lacks

These go in `tests/fixtures/…` with their own events and JSON files in the suite's layout, so the same
runner handles them (`SUITES=tests/fixtures`):

- **Encodings:**
  - BOM at the start;
  - a BOM before a later document (allowed only there);
  - a BOM inside a document (an error);
  - UTF-16LE/BE and UTF-32LE/BE with and without a BOM (YAML 1.2 §5.2 requires detecting them);
  - invalid UTF-8;
  - NUL;
  - C0 controls and DEL in content;
  - U+FEFF inside a scalar.
- **Line breaks:**
  - CRLF everywhere: in block scalars (folded to `\n`), in quoted line folding, and after `---`;
  - lone CR;
  - U+0085/2028/2029 treated as content, not line breaks (1.2 change).
- **The missing spec examples** of section 1.8, with expectations checked on play.yaml.com.
- **Escapes:** every `\` escape, with `\x`, `\u` and `\U` boundaries and invalid ones (5.13/5.14).
- **Limits:**
  - nesting depth;
  - billion laughs (eemeli's `pr104/billion-laughs.yml` pattern), with an alias expansion budget;
  - 1024-character implicit keys (the spec limit);
  - long scalars;
  - many documents;
  - quadratic inputs.
- **Duplicate keys** under each `-dup` policy, including `<<` repeated in one mapping (the GitLab
  pattern).

### 7.8 `test-yaml-corpus.sh` (corpus round trip)

Phases 2, 4 and 5 implement steps 1 to 3: well-formedness (`-events`, `-stream 16`, `-collect`,
`-document-events` with `-dup keep` equal to the reader's events and with the default `-dup error`;
`-json` exits 0 or 4), the data round trip (`-emit`, `-emit -canonical` with `-json` compared) and the
byte-exact one (`-emit -preserve`). `test-yaml-edits.sh` goes further with PreserveStyle: random edits
(`YamlTester -mutate SEED FILE`) on every valid suite case and every 20th corpus file, the output read
back and compared with the edited document.

For every `*.yaml`/`*.yml` under `tests/suites/corpora/` (and any directory given as arguments;
quote paths, since some sources have spaces in file names):

1. **Well-formedness:**
   - `-events` must exit 0, except the files listed in `tests/corpus-expected.txt`: `path<TAB>reject`
     for the 2 invalid ones, and `path<TAB>dup` for the 6 that fail only under `-dup=error`.
   - `-document-events`, `-stream 16` and `-collect` give identical output.
2. **Data round trip:**
   - `-json` of the file equals `-json` of `-emit -canonical`'s output (files with collection keys
     exit 4 in both; compare `-events` with full normalization instead);
   - `-events` of the `-emit` output equals the original under the section 7.5 normalization.
3. **Style-preserving round trip:** `-preserve -echo` must reproduce the file byte for byte, including
   comments, CRLF and blank lines. This is the main reason for the corpora.
4. **Cross-check:** where available, compare `-json` against a reference implementation's JSON
   (eemeli/yaml or libfyaml from `bench/`). Disagreements are reported, not failed: other
   implementations differ on tags and duplicate keys.

The summary gives files checked per corpus, the failures of each step, and the `preserve` byte-equality
rate.

### 7.9 Files the repository should carry

- `test-yaml-suite.sh`, `test-yaml-schema.sh` (or `[Test]`s), `test-yaml-corpus.sh`.
- `tests/tools/yaml-json-compare.py` and `tests/tools/events-normalize.py` (the section 7.5
  normalizations).
- `tests/errors/<id>.err`: golden first-error lines for the 94 error cases, plus the fixtures' cases.
- `tests/expected-failures.txt`: at release it should hold only
  `4ABK:parse-out	out.yaml writes null for an empty scalar`.
- `tests/suites-skip.txt`: empty.
- `tests/corpus-expected.txt`: the lists of section 5.
- `tests/fixtures/`: section 7.7, in the suite's layout.
- Unit tests (`beefbuild -test`): scanner and parser edge cases, plus a fixture-count floor so that a
  missing `tests/suites` or fixture directory cannot pass silently. The suite scripts themselves need
  the fetch.

---

## 8. Decisions the plan must make

1. **Duplicate keys.** YAML 1.2 says mapping keys are unique, yet 2JQS (two empty keys) is a valid
   *syntax* case. The policy has to choose:
   - a default of `error` at document load, with events unaffected;
   - or `keep`/`last` like libyaml.

   It must also define how "equal" keys are compared (by resolved value: `1` vs `0x1`? by tag?). This
   decides 2JQS in document modes, 6 corpus files, and the GitLab `<<` pattern.
2. **Collection keys in the document model.** Do nodes allow sequence or mapping keys? The 15 suite
   cases and SchemaStore need it in document modes. Typed mapping and JSON output cannot use them
   (exit 4).
3. **Tabs.** Follow 1.2 exactly: accept the 12 `upto-1.2` cases and tabs as separation after
   indicators, which libyaml and rapidyaml's default build do not. That is the recommendation. A
   1.3-leaning strict mode is a separate option, if ever.
4. **Directives.** Decide:
   - `%YAML 1.1` (accept; does it switch to 1.1 resolution? libyaml-lineage loaders do, 1.2 parsers
     only warn);
   - `%YAML 1.3`/`2.0` (accept with a warning per spec, BEC7);
   - reserved directives (ignore with a warning, 6LVF);
   - how warnings are surfaced when the error API has no warning channel.
5. **Schemas.** Core by default. Decide whether JSON, failsafe and YAML 1.1 (booleans `yes`/`on`,
   octal `0`, sexagesimal, merge keys, timestamps) are offered, and whether 1.1 is chosen per file by
   `%YAML 1.1`.
6. **Emitter target.** Choose between:
   - style-preserving round trip (comments and layout, the `-preserve -echo` byte check over the
     corpora);
   - a normalized dumper (the `out.yaml` analogue);
   - both.

   Also decide whether to adopt YAML::PP's `emit.yaml` layout so that byte comparison becomes a test
   (not recommended: it is one emitter's taste).
7. **Error-case event prefixes.** Keep the comparison informational (recommended), or make the
   streaming reader match the reference parser's error points.
8. **Limits and their defaults:** nesting depth (the siblings use 256; JsonBeef considered 1024), alias
   expansion budget (billion laughs), document count, implicit key length (1024 per spec). These need
   fixtures, since the suite has none.
9. **Encodings.** Decide whether UTF-16/32 detection and transcoding are in the first version: the
   spec requires them, but the suite never tests them.
10. **Corpora.** Keep `k8s-website-examples` (CC BY 4.0, fetched only), or drop it. Add GitLab
    templates and Home Assistant later. Decide which corpora `bench/` shares with these tests.
11. **Correctness track.** Confirm that `bench/` reuses the yaml-runtimes contract and adapters
    (section 3), and whether YamlTester ships the `-event`/`-json`/`-yaml` wrappers itself.
