# Survey of existing YAML implementations

This survey covers what the Beef YAML code and about twenty-five YAML libraries in other languages do, how
they do it, and what YamlBeef should take or avoid. It ends with how the work fits FormatCore. The
sources were read from shallow clones made on 2026-10-03 (last-commit dates are in the notes). The
clones were scratch copies under `/tmp/yaml-survey`, not pinned. The pinned copies for benchmarking live
in `bench/compare/`. File references are relative to each clone, or to `~/development/FormatCore/src/FormatCore`
for FormatCore.

The Beef candidates were built with BeefBuild 0.43.6. libyaml, libfyaml, rapidyaml and yaml-cpp were
built (Release) and run on tricky inputs. saphyr, yaml-rust2, serde_yaml, serde-saphyr, go-yaml v4,
goccy/go-yaml, eemeli/yaml, js-yaml, PyYAML and ruamel.yaml were also probed. Zig, Nim, Java, .NET and
Perl are from reading the source. "Measured here" figures come from a machine with a load average of
6–10: only the ratios mean anything. The conformance counts use yaml-test-suite `data-2022-01-17`, the
latest data release: 402 cases, of which 94 must fail (`tests/fetch-suites.sh` pins it).

## At a glance

| | architecture | default schema | duplicate keys | `<<` merge | alias expansion limit | depth limit | comments kept | suite (events, of 402) |
|---|---|---|---|---|---|---|---|---|
| **libyaml** (C) | reader → scanner (token queue + simple keys) → parser (23 states) → events; loader to an index DOM | none (all `!!str`) | accepted | no | n/a (aliases are node indices) | 1000, process-global | no | 330 |
| **libfyaml** (C) | libyaml-style scanner with a linked token list, zero-copy atoms, events + document | untyped core; generic layer picks Core/JSON/1.1 | error (document), unchecked (streaming) | in `resolve` | **none** (bomb ran to 4 GB) | 64 guaranteed, stack-estimated | opt-in, top/right/bottom per token | **402** |
| **rapidyaml** (C++) | line-oriented state machine, no token queue; in-situ flat tree of views | strings only; user converts | accepted ("deliberately") | in `resolve()` | 50× nodes in `resolve()` | none (non-recursive) | no; styles kept | 306 (2022 build); ~all at 0.16 except container keys and tabs |
| **yaml-cpp** | token queue with eager unverified KEY tokens → recursive parser → `shared_ptr` nodes | lenient 1.1 conversions | error, O(n²) | no | none (shared nodes) | 500 | no; scalar style lost | 338 |
| **saphyr** (Rust) | libyaml port (via yaml-rust2), `Cow` scalars, spans | Core, hand-written (empty → `""`) | last wins | no | **none, deep clone** (OOM) | flow 255 only | no | **402** (run here) |
| **serde-saphyr** (Rust) | granit-parser (saphyr fork with comment events) → event replay into serde | Rust types; **1.1 bools even untyped** | error (options) | yes | budgets: 250k nodes, 50k aliases, ratio 10 | 64 | `Commented<T>` | 402 claimed |
| **go.yaml.in/yaml/v4** | libyaml port, Go names; composer → Node | Go-flavored (`017` = 15, `1e3` int) | error, O(n²) text compare | building values only | ratio 0.99 → 0.10 by size | 10,000, in the scanner | Head/Line/Foot on Node | ≈327 (run here) |
| **goccy/go-yaml** | whole input as `[]rune`, context lexer, recursive AST | own (`017` = 15, `1e3` string) | error | yes | none (shared decoded value) | 10,000, after parsing | AST + CommentMap by path | JSON 355 (run here) |
| **SnakeYAML Engine** (Java) | PyYAML port, 1.2 | **JSON** | error | Core only | 50 aliases to collections | **none** | opt-in Node comment lists | 358 (own list of 44 deviations) |
| **YamlDotNet** | libyaml port; RepresentationModel; reflection or source-generated serializer | `object`: strings; `bool`: 1.1 words | model error; deserializer last wins | opt-in parser | none (shared refs) | 100 | events only; model drops them | 376 |
| **PyYAML** | libyaml design (C or pure) | **1.1** (`no` = False, `1e3` string) | **last wins** (check commented out) | yes | none | Python recursion | no | 329 |
| **ruamel.yaml** | PyYAML fork, round-trip loader | 1.2 with `_` and dates | error | yes | none | off (0) | `.ca` per collection | 345 |
| **js-yaml 5** | recursive descent → event array → values or AST | Core, no merge | error | opt-in | **none** (−1) | 100 | no (AST fields reserved) | (5.0 runs the suite) |
| **eemeli/yaml** (JS) | lexer → lossless CST → composer → Document | Core | error | opt-in (1.1: on) | 100, weighted, in `toJS` only | none (catches stack overflow) | `commentBefore`/`comment`/`spaceBefore` | **399** |
| **YAML::PP** (Perl) | line regex lexer → generated grammar table → events | Core (+1.1 opt-in) | error | opt-in | none (shared refs) | 512 | no | 390 |
| **NimYAML** | function-pointer lexer with indentation tokens, no simple keys; explicit level stack | Core DFA (macro-built) | error | no | none (shared refs) | none | no | 378 (2022 build); claims all |
| **zig-yaml** | tokenize all, backtracking recursive descent, MultiArrayList AST | strings; typed: **1.1 bools** | error | no | no aliases at all | none | no | 83 enabled of 402 |

## The existing Beef libraries

**No YAML parser written in Beef exists.** Searches (GitHub repository API without authentication; code
search needs a token and `gh` is not installed):
- `yaml language:beef` 0, `yaml beef` 1 (a Python tool), `beef-yaml` 0, `beeflang yaml` 0, `language:beef yml` 0.
- `language:beef parser` 7 and `language:beef serialization` 7: the siblings, BJSON, bon, RogueMacro's serializers, BeefParser, ParseIY. None is YAML.
- `libyaml beef` 2 (one hit is libyaml-beef below), `libfyaml beef`/`rapidyaml beef`/`ryml beef` 0.
- `topic:beeflang` 21, `topic:beef-lang` 6, `beeflang` 73: none are YAML.
- awesome-beef's Serialization section has no YAML entry.
- WebSearch: "beef language yaml parser library beeflang", "site:github.com beef yaml .bf" and "beeflang.org forum YAML" found nothing.
- `grep -ri yaml` over `~/development/Beef` (BeefLibs, IDE, Beefy2D's StructuredData) found nothing.

The one hit is **beef-wrap/libyaml-beef** (2025-03-28, 4 commits, no license). It is a hand-translated
`yaml.h` (1,806 lines of `[CLink]` externs and `[CRepr]` structs) over a libyaml submodule, with
prebuilt libraries for Windows x64 and Android only.
- Its Beef sources compile with 0.43.6. On Linux it links once libyaml is built by hand with cmake (`-DCMAKE_POLICY_VERSION_MINIMUM=3.5`).
- **ABI bug: C `int` is declared as Beef `int` (64-bit).**
  - The structs are larger than C's: `yaml_event_t` 112 vs 104 bytes, `yaml_parser_t` 496 vs 480.
  - Every field after the first `int` is at the wrong offset: the scalar style reads garbage (it is at C offset 40).
  - `yaml_node_pair_t` is 16 bytes instead of 8, so a DOM walk over mapping pairs counted 2 nodes instead of 11.
  - Most fields are private (`[Friend]` needed).
- With those worked around, it behaves like libyaml: every tricky input parsed correctly at the event level (block scalars with every chomping indicator, `|2`, flow-in-block, aliases, `%TAG`, multi-document, `key: value # comment`, escapes). The tab indent and the bad indentation were rejected with located errors; `[`×100k stopped at the nesting limit of 1000.
- It has no schema (the Norway problem, numbers and nulls are left to the caller), accepts `a: 1\na: 2`, and does not expand aliases (114 events for a 9×9 bomb).
- **Verdict: not a Beef implementation, and not usable as is.** YamlBeef would be the first Beef YAML library. Benchmark libyaml from C, not through this binding.

For a benchmark agent who still wants it (scratch harness in `/tmp/yaml-survey/beef/harness/`, verified
in Debug and Release):

```bf
// libyaml-beef (namespace libyaml; using static libyaml.libyaml;), events: count nodes
yaml_parser_t parser = .(); yaml_event_t ev = .();
yaml_parser_initialize(&parser); defer yaml_parser_delete(&parser);
yaml_parser_set_input_string(&parser, data.Ptr, (uint)data.Count);
int n = 0;
loop: while (true)
{
	if (yaml_parser_parse(&parser, &ev) == 0) { n = -1; break; } // parser.[Friend]problem is valid
	switch (ev.type)
	{
	case .YAML_SCALAR_EVENT, .YAML_ALIAS_EVENT, .YAML_SEQUENCE_START_EVENT, .YAML_MAPPING_START_EVENT: n++;
	default:
	}
	bool done = ev.type == .YAML_STREAM_END_EVENT;
	yaml_event_delete(&ev);
	if (done) break loop;
}
// Scalar text: ev.data.scalar.value with length ev.data.scalar.[Friend]length (both before the first
// int, so correct); the style must be read as *(int32*)((uint8*)&ev.data + 40). In the DOM
// (yaml_parser_load) read mapping pairs as int32 pairs, and never expand aliases on untrusted input.
```

## Notes per implementation

### C and C++

**libyaml** (0.2.5 + master, 2026-08-21) is the design almost everyone ported: PyYAML, SnakeYAML, YamlDotNet, go-yaml, yaml-rust, and saphyr through it.
- **Layers.** Reader (BOM sniffing for UTF-8/16, a 16 KiB raw buffer and a 3× decoded buffer, `yaml_private.h:45,53`) → scanner (`src/scanner.c`, 3,616 lines) → parser (`parser.c:244-314`, 23 states) → events → loader (`loader.c`, integer-indexed nodes). Every token and event scalar is a malloc'd copy.
- **The token queue.** It is an array with head and tail. `QUEUE_INSERT` (`yaml_private.h:483-494`) memmoves to insert at an index. A token's number is `tokens_parsed + (tail - head)`.
- **Simple keys.**
  - `yaml_simple_key_t {possible, required, token_number, mark}` (`yaml.h:995-1007`), one per flow level (pushed by `increase_flow_level`, `scanner.c:1168`).
  - `save_simple_key` (`:1104-1135`) runs before every scalar, anchor, alias, tag and flow-collection start. The key is `required` when in block context at the current indentation.
  - `stale_simple_keys` (`:1063-1095`) drops a key once the line changes or 1024 characters pass; a required one is then an error.
  - `fetch_more_tokens` (`:807-860`) keeps scanning while any possible key could still need a KEY in front of the queue's head.
  - `fetch_value` (`:1702-1760`) inserts `KEY` at the saved token number and, through `roll_indent`, `BLOCK-MAPPING-START` before it.
- **Indentation.** `roll_indent`/`unroll_indent` (`:1218-1300`) keep an indent stack and emit one `BLOCK-END` per popped level at every token fetch. Flow context ignores indentation.
- **Limits.** `MAX_NESTING_LEVEL` 1000 is **process-global** (`parser.c:67`; `yaml_set_max_nest_level`, the latest commit), enforced in the scanner on both stacks.
- **Semantics.**
  - Accepts `%YAML 1.1` and `1.2`.
  - No schema: everything is `!!str`/`!!seq`/`!!map` (`loader.c:386,431`). No duplicate check, no merge.
  - A duplicate anchor is an error in the loader. Aliases are node indices, so no expansion.
  - Comments are discarded (`scanner.c:1934-1980`).
  - Errors are `problem`, `context` and 0-based marks.
- **Emitter.**
  - It buffers 1/2/3 events of lookahead after document/sequence/mapping starts (`emitter.c:300-356`), to decide empty collections and simple keys.
  - `check_simple_key` (`:1147-1193`): a key is simple when it is a one-line scalar or an empty collection, with anchor + tag + text ≤ 128.
  - `analyze_scalar` (`:1501-1695`) scans once for indicators, leading or trailing space and breaks, special characters and line breaks, and derives `flow_plain_allowed`, `block_plain_allowed`, `single_quoted_allowed` and `block_allowed`.
  - `select_scalar_style` (`:1198-1255`) falls back plain → single → double. Whether plain would re-resolve to another type is the caller's flag (`plain_implicit`).
  - Line width 80.
- matrix 330/402: 51 valid cases are errors, 16 invalid ones accepted (unchanged since 2022).

**libfyaml** (1.0-beta2, 2026-09-29) is the only C library that passes the whole suite (308/308 valid, 94/94 invalid; empty skip and xfail lists, `test/testsuite.test:17-18`).
- **Zero copy.** `struct fy_atom` (`fy-atom.h:121-161`) is a token's source range plus precomputed analysis bits (`direct_output`, `has_lb`, `has_ws`, `ends_with_lb`, `high_ascii`, `is_merge_key`, …).
  - `fy_token_get_text` (`fy-token.c:988-1014`) returns the input pointer when no processing is needed; otherwise it builds the unescaped or folded text on first request and caches it.
  - Files are mmapped. UTF-8 only.
- **Simple keys** are libyaml's idea on lists: queued tokens are a doubly linked list, and `fy_simple_key {mark, end_mark, token*, flow_level, required, implicit_complex}` points at the token it precedes.
  - KEY and BLOCK-MAPPING-START are spliced before it in O(1) (`fy-parse.c:3304`). libyaml memmoves instead.
  - There is **no 1024 limit**: stale keys are purged by line and flow level only (`:1624-1678`).
- **Document.**
  - `fy_node` uses intrusive lists, with an optional hash accelerator for mapping lookup (`fy-accel.c`).
  - YPath (5.8k lines), a builder, a composer API, and a 1.0 "generic" runtime with schemas (`yaml1.2-core/json/failsafe`, `yaml1.1`, `yaml1.1-pyyaml`).
  - Versions 1.1 and 1.2 (default), 1.3 experimental.
- **Duplicates** are an error in document mode (`fy-doc.c:1437, 1712-1721`) but not in streaming mode (`CHANGELOG.md:896`).
- **Aliases.** `fy_document_resolve` (`:3169-3210`) checks for reference loops, then copies alias targets and applies merges with **no size limit**: the 10×10 bomb ran for 10 s to 4 GB.
- **Limits and errors.**
  - The guaranteed depth limit is 64; when disabled, the cap is estimated from the stack at 2 KB per level (`fy-doc.c:29-54`).
  - Errors are `file:line:col: error:` plus the source line and a caret; collectable (`FYPCF_COLLECT_DIAG`).
- **Comments** are opt-in and experimental (`FYPCF_KEEP_COMMENTS`, `doc/COMMENT-HANDLING.md`): attached to a token as top, right or bottom, designed to survive sorting. With `-c` it round-tripped header, trailing and in-between comments exactly. `FYPCF_KEEP_STYLE` keeps styles.
- **Speed.**
  - Streaming 44.5 MB/s and document 10.9 MB/s (measured here, 11.3 MB block YAML).
  - ryml's runs: 62.5 MB/s on travis.yml, and 0.78 MB/s on 1000×1000 block maps (its duplicate checks).

**rapidyaml / ryml** (0.16.0, 2026-09-06) is the speed reference.
- **Tree.** One flat array of `NodeData` (`tree.hpp:172-302`): type bits, key and value `{tag, scalar, anchor}` views, and five index links.
  - That is 144 bytes per node with the default `size_t` ids.
  - Nodes point into the source. Filtered (unescaped or folded) scalars are rewritten **in place** when they shrink (`filter_processor.hpp:48,166,301`); otherwise they go to the tree's arena.
  - `estimate_tree_capacity` preallocates.
- **Parse engine** (`parse_engine.def.hpp`, 8,922 lines, since 0.7).
  - A template over an event handler: `EventHandlerTree` builds the tree; `EventHandlerInts` gives integer events for bindings.
  - It scans a line at a time with one handler per context (`_handle_map_block`, `_seq_flow`, …), keeping a state stack with bit flags. There is **no token queue**.
  - A scalar is scanned, then the following `:` is peeked (`_maybe_scan_following_colon`). Implicit keys in flow (`[a: b]`) and container keys are handled by emitting the value eagerly and converting it afterwards (`actually_val_is_first_key_of_new_map_*`, `parse_engine.hpp:100-200`), so the cost is paid only when an implicit map occurs.
  - Tags and anchors wait in a two-entry `Annotation` buffer.
- **Speed tricks.**
  - Filtering can be skipped (`scalar_filtering(false)`).
  - Locations are lazy and optional.
  - Tabs after `-`/`:` are rejected unless `RYML_WITH_TAB_TOKENS`, because checking costs "up to 10%".
- **Style flags** per key and value (`KEY/VAL_{PLAIN,SQUO,DQUO,LITERAL,FOLDED}`, `FLOW_SL/ML`, `BLOCK`, explicit null). **No comments.**
- **Documented gaps** (`doc/sphinx_yaml_standard.rst`):
  - The tree rejects container keys (17 suite cases).
  - `%YAML` is ignored; at most 4 `%TAG`s.
  - No UTF-16/32.
  - Duplicate keys allowed deliberately.
  - Observed here: no 1024-character key limit.
- **Aliases** stay as anchor and ref strings until `Tree::resolve()`, which copies and merges (`<<` only when unquoted), capped at `max_size_multiplier` 50× the nodes (`reference_resolver.cpp:211-218`).
- **Errors** go through callbacks that must not return (exceptions, longjmp or abort).
- **Speed** (rapidyaml-data, 0.16.0-pre, linux-release):

  | input | ryml | libyaml | libfyaml | yaml-cpp |
  |---|---|---|---|---|
  | travis.yml, MB/s | 287–359 | 87 | 62 | 12 |
  | block, 81.7 MB | 279 | 71 | 56 | 10 |
  | flow, 34.6 MB | 228 | 37 | 28 | 5.8 |

  - README: "~200 MB/s parse, ~600 MB/s emit". Emit on travis.yml: ryml 1,608 MB/s, libfyaml 67, yaml-cpp 11.
  - Measured here: 103 MB/s to a tree (whole process, 11.3 MB).
  - Its libyaml figure is events converted into a ryml tree (`bm/bm_parse.cpp:117-140`).

**yaml-cpp** (0.9.0, 2026-09-17)
- **Pipeline.** `Stream` (UTF-8/16/32 BOMs) → `Scanner` (`std::queue<Token>`, stacks of simple keys, indents and flows; `scanner.h:173-183`) → recursive `SingleDocParser` (`DepthGuard<500>`) → `NodeBuilder` → `Node`.
- **Simple keys** are pushed eagerly as `UNVERIFIED` KEY and BLOCK_MAPPING_START tokens. The queue blocks while its head is unverified; `VerifySimpleKey` enforces the same line and 1024 characters (`simplekey.cpp:100-125`).
- **Scanning** uses regex combinators (`regex_yaml.h`).
- **Nodes** are `make_shared` and kept in a `std::set` (`memory.cpp:20-24`). Maps are pair vectors with a linear `find_if`, so the duplicate check (`NonUniqueMapKey`, `node_data.cpp:282-291`) is O(n²) per map.
- Aliases share nodes. No merge keys. Conversions are 1.1-lenient (`y`, `on`, `off`, any case; `convert.cpp:40-70`). The node keeps only the collection style: `|+` re-emits as `"a\n\n"`.
- 8.6–12 MB/s; matrix 338.

### Rust

**saphyr / saphyr-parser** (2026-10-03; a fork of yaml-rust via yaml-rust2, by Ethiraric). **402/402 at the event level, run here.**
- **Scanner.** A libyaml port: `VecDeque<Token>`, a simple-key stack, `fetch_more_tokens` (`parser/src/scanner.rs:420, 812-861`).
  - The 1024 limit applies in **block context only**; flow keys are unbounded.
  - `flow_level: u8` caps flow nesting at 255. Block nesting has no limit.
- **Input.** An `Input` trait with `peek_nth`, `skip_n` and specialized `next_is_*`/`fetch_while_*` helpers (`input.rs:26`).
  - `StrInput` borrows `&str`, giving zero-copy `Cow` scalars.
  - `BufferedInput` uses a fixed 16-char `ArrayDeque` (≈15% faster than a `VecDeque` per yaml-rust2's notes).
- **Events.** Pull (`next_event`) and push (`load`). Events carry `Span`s with `{index, line, col}` and anchor **ids** (anchor names interned per document, `parser.rs:164, 828-836`).
- **DOM.** `Yaml` with `Representation(Cow, style, tag)` for lazy resolution (`early_parse(false)`), `MarkedYaml` with spans.
  - Core schema by hand (`scalar.rs:177-221`).
  - **`a:` loads as `""`**, integers beyond i64 become floats, duplicates are last-wins silently, no merge.
  - **Every alias is a deep clone with no limit** (`loader.rs:321,337`): a 9-level bomb aborted out of memory at 4 GB. A cycle gives `BadValue`.
- Measured here on a 16 MB file: events 46 MB/s, `Yaml` 34.5, `MarkedYaml` 32.8.

**yaml-rust2** (0.13, 2026-09-10, "basic maintenance") shares the scanner and parser over `Iterator<char>`.
- Duplicates are an **error**. `Null`/`NULL` stay strings. Aliases are deep clones (OOM).
- 37 MB/s measured here. It claims to pass the suite.

**serde_yaml** (archived 2024-03) is built on unsafe-libyaml (libyaml through c2rust, 11.9k lines, no nesting limit).
- It buffers each document's events and replays aliases by index, bounded by `jumpcount > events × 100` (`de.rs:474-481`), with a recursion limit of 128.
- Core-ish typing, but `017` is a string and `0b` is accepted. Duplicates are an error. Merges only through an explicit `apply_merge()`.
- 27 MB/s. Successors:
  - **serde_yml** is deprecated: RUSTSEC-2025-0068 (unsound emitter, an archived libyml fork with undefined behavior). It is now a shim to **noyalib**, by the same author.
  - **noyalib** (0.0.51): libyaml-style scanner, a SWAR structural pass, a byte-exact CST for edits, budgets (depth 128, 1024 alias expansions, ratio 10). Its default duplicate policy is last-wins, "per YAML 1.2", which is wrong. Self-published claims (406/406, faster than serde-saphyr) are unverified, and its comparison document has errors.
  - **yaml_serde**: the YAML org's maintained fork. serde_yaml_ng, serde_norway and serde_yaml_bw are other forks.

**serde-saphyr** (1.4, 2026-10-01) is the most hardened.
- **Parser.** granit-parser is a saphyr-parser fork with:
  - `Event::Comment(text, Placement {Above, Right, Free, Last})`;
  - collection styles in events;
  - options `simple_key_max_lookahead` 1024, flow and block nesting 255, `max_buffered_comment_events` 96.
  - It deliberately accepts PyYAML-style under-indented flow.
- **Deserializer.** No value tree: one-event lookahead, and anchors are recorded event buffers replayed into the stream (`de/live_events.rs`).
- **Budgets** (`de/budget.rs:269-295`): 256 MiB input, 1M events, 50k aliases and anchors, depth **64**, 1,024 documents, 250k nodes, 64 MiB of scalars, 10k merge keys, an alias:anchor ratio of 10, 1M replayed events. The bomb fails with a "defined at" snippet chain.
- **Semantics.**
  - Duplicates are an error (FirstWins/LastWins options); `0xB` equals `11` as a key. Merges by default.
  - **YAML 1.1 bools (`no` → false) even into an untyped `serde_json::Value`**, the Norway problem by default.
  - `017` → 17.0.
- Errors with snippets (optional miette). 16 MB/s into a JSON value.

### Go

**go.yaml.in/yaml/v4** (rc.6, 2026-09-30). The YAML org took go-yaml over in 2025.
- **Lineage.** v2/v3 are a libyaml port with C names. v4 renames it into `internal/libyaml` with spec-named stages and adds `Load`/`Dump`/`NewLoader(io.Reader)`, option presets and `LoadError{Stage, Mark}`.
- **Scanner.**
  - v4 **dropped the 1024-character limit**: it checks the same line only (`scanner.go:1434`; v3 `scannerc.go:896`).
  - Input is decoded per character through a 512-byte buffer. `Mark.Index` counts characters.
  - Errors travel by panic and recover.
- **Resolver.** A first-character table plus an exact-match map, one float regex. Ints go through `strconv.ParseInt(s, 0, 64)` after removing `_`, so **`017` = 15, `09` = 9, `1e3` = 1000** (open issue #144).
  - Untyped `yes` stays a string, but `yes` decodes into a Go `bool` as true.
  - Dates become `time.Time`.
- **Duplicates** are an error by default: an O(n²) compare of kind and text, so `1` and `01` differ while `a` and `"a"` are equal. Decoding into a `Node` skips the check.
- **Alias limit** (`DefaultAliasCheck`, `options.go:88-110`):
  - None at ≤ 100 aliases or ≤ 1,000 nodes.
  - Otherwise decoded nodes / total must stay under a ratio of 0.99 below 400k nodes, falling linearly to 0.10 at 4M.
  - The bomb fails in 1 ms; a cycle gives "anchor 'a' value contains itself".
- **Depth** limit 10,000, in the scanner.
- **Comments.** `Node.HeadComment`/`LineComment`/`FootComment`, stored with the `#`.
  - The scanner queues comment records with the token mark they belong to; the parser attaches them (`UnfoldComments`, `parser.go:1504`, plus `stem_comment`/`tail_comment` special cases).
  - The composer then moves foot comments between key, value and mapping (`composer.go:283-310`).
  - Round trips lose blank lines, `---`/`...` and spacing before `#`, and move some comments.
  - The issue list of comment-placement bugs is long (go-yaml/yaml #709, #695, #610, #587, #580, #904; yaml/go-yaml #416, #384, #406).
- **Results.** 9–12 MB/s measured here. 222 known-failing subtests; events 327/402 run here.

**goccy/go-yaml** (1.19.2, 2026-04-07) is written from scratch.
- The whole input becomes `[]rune`, and a context lexer decides keys with no queue. Tokens form a linked list keeping their original text and position (offsets in runes, wrong with comments: #856). A recursive parser builds an `ast.File`; a reflection decoder follows.
- No events, no streaming (`io.ReadAll`).
- Comments are kept on request (`parser.ParseComments`): AST comment fields, and a `CommentMap` keyed by YAMLPath for decode and encode. `ast.File.String()` keeps `---`/`...` and most spacing but drops some blank lines and comments in flow sequences (#903, #608).
- **Semantics.**
  - `017` = 15; `09` and `1e3` stay strings.
  - Duplicates are an error; merges supported.
  - **No alias limit** (the decoded value is shared; re-encoding would expand it).
  - The depth limit is checked only while decoding, after parsing: 100k `[` takes 6.5 s to fail.
- Best errors in Go (`FormatError` with an excerpt and caret). 5–7 MB/s; JSON 355/402.

### Java and .NET

- **SnakeYAML Engine** (3.3-SNAPSHOT, 2026-10-03) is a PyYAML port for 1.2 with immutable `LoadSettings`/`DumpSettings` and low-level `Parse`/`Compose`/`Present`.
  - **The default schema is JSON, not Core** (`LoadSettingsBuilder:82`). `CoreScalarResolver`: no `_`, no `0b`, merge only under Core.
  - Duplicates are an error. `maxAliasesForCollections` 50 counts only aliases to collections (`Composer:202-208`). `codePointLimit` 3 MB per document. Non-scalar and recursive keys are off. **No depth limit.**
  - Comments are opt-in (`setParseComments`): `CommentEvent`s gathered into `blockComments`, `inLineComments` and `endComments` on `Node`. Comments on aliases are dropped.
  - `Mark` with a code-point snippet and caret; `useMarks=false` for speed.
  - Its suite runner lists 44 deviations (`SuiteUtils:35-82`).
- **SnakeYAML 2.x** is YAML 1.1.
  - Its resolver has yes/no/on/off, base 60, `0` octal, `_` and timestamps, each regex with a length cap (`Resolver:29-81`).
  - **Duplicates last-wins with a warning.** `nestingDepthLimit` 50 counts every node; 50 aliases; 3 MB.
  - **CVE-2022-1471**: global tags instantiated any class. Since 2.0, `UnTrustedTagInspector` refuses global tags by default.
  - JMH: 100k entries parse in 95 ms, load in 258 ms (README).
- **Jackson 3 dataformat-yaml** moved to snakeyaml-engine 3.0.1 (release 3.0.0, 2025-10-03).
  - It drives only the engine's events, so the engine's duplicate, alias and merge settings do not apply. Its own `StreamReadConstraints` do, and `YAMLAnchorReplayingParser` replays anchors up to 9,999 events and refs.
  - Schema JSON by default (FAILSAFE/JSON/CORE since 3.2). Comments are written (3.2), never read.
- **YamlDotNet** (2026-09-15)
  - **Core** is a libyaml port (`InsertionQueue<Token>`, `Stack<SimpleKey>`) with a **configurable key-size limit** (`Scanner(reader, skipComments, maxKeySize)`). With `skipComments=false`, comment tokens carry `isInline` and become `Comment` events the emitter writes.
  - **RepresentationModel** drops comments, rejects duplicate keys, has `MaxDepth` 100, and allows 1,000 levels of recursion for cyclic graphs.
  - **Deserializer.** Unknown tags throw (safe by default), unknown properties throw (`IgnoreUnmatchedProperties`), duplicates last-wins (`WithDuplicateKeyChecking`), recursion 100.
    - Typing mixes versions: a `bool` field accepts `y|yes|on` in any case; int fields treat a leading `0` as octal and accept base 60.
    - `object` fields stay strings unless opted in (where the `0o` branch looks broken, `ScalarNodeDeserializer:396-402`).
    - Merges through an opt-in `MergingParser` (100k events). Aliases share references with no count limit.
  - **Naming conventions:** Null (as declared), Camel, Pascal, Hyphenated, Underscored, Lower.
  - **Static generator:** `[YamlSerializable]` + `[YamlStaticContext]` source-generate type inspectors and factories (AOT).
  - Parser suite: 0 cases ignored; matrix 376.

### Python, JavaScript, Perl, Zig, Nim

- **PyYAML** (C via libyaml, or pure) is YAML 1.1.
  - `no` → False, `1e3` is a string, `017` → 15, `1:30` → 90, dates; `=` fails under SafeLoader (no `!!value` constructor).
  - **The duplicate-key check is commented out** (`composer.py:132`): last wins silently.
  - No alias or depth limits: a bomb loads, then a walk explodes.
  - `yaml.load` unsafe by default was CVE-2017-18342, with FullLoader bypasses CVE-2020-1747 and CVE-2020-14343. 6.0 requires `Loader=`.
  - CSafeLoader 4.1 MB/s, pure 0.52 MB/s (measured here); matrix 329.
- **ruamel.yaml** (0.19.1) is a PyYAML fork whose default `YAML()` is round-trip, all in Python (0.24 MB/s measured here).
  - **Resolver.** Its 1.2 tables are not pure Core: `_` in ints, `0b`, dates and merge are shared with 1.1.
  - Duplicates and duplicate merge keys are errors. No alias limit. `max_depth` exists since 0.19 but is off.
  - **Comment model.**
    - The scanner hangs comments on **tokens** (`Token._comment = [post, pre]`). An end-of-line comment absorbs the following blank lines and full-line comments into one `CommentToken` (`scanner.py:~1800-1830`).
    - The constructor moves them onto `CommentedMap`/`CommentedSeq.ca`: `ca.comment` (start of the collection), `ca.items[key]` (a 4-slot list: key end-of-line, key pre, value end-of-line/post, value pre) and `ca.end`.
    - So **a comment before a key is stored as the post comment of the deepest last value before it.** Deleting a key loses the next key's leading comment, and an appended key lands after comments that belong to the next sibling (all reproduced here).
    - Fidelity lives in subclasses: `ScalarString`, `ScalarInt` (width, underscores, base), `ScalarFloat`, and `.fa` for flow style.
    - Indentation is one global `indent(mapping, sequence, offset)`, not per node.
    - With `preserve_quotes=True` and the right indent, a commented config came back byte-identical.
    - A per-line "split comments" rewrite (`typ='rtsc'`, `ScannedComments`) is in tree but experimental.
- **js-yaml 5** (TypeScript rewrite, 2026-06-20)
  - Recursive descent per character, emitting an **event array**, then values or an AST. The AST has comment fields "reserved, not populated".
  - Core without merge on load. Duplicates are an error (`json:true` last-wins). `maxDepth` 100. **`maxAliases` −1 (unlimited)**: `docs/safety.md` tells users to write their own node-count walk. The 1024 key rule is enforced only when dumping.
  - 32.8 MB/s measured here, faster than node's `JSON.parse` on the same data.
- **eemeli/yaml** (2.9.1; master 3.0.0-2). Its three layers (docs/07) are the round-trip reference.
  1. **Lexer**: tokens are source strings, with control characters as markers; it never throws.
  2. **Parser**: a **lossless CST** where every token keeps `source` and `offset`, and `end` arrays hold space and comments. `CST.stringify` is concatenation; `CST.visit` and `CST.setScalarValue` edit in place. Byte-identical except the edited line, verified here.
  3. **Composer**: `Document` nodes with `commentBefore`, `comment` (end of line, or end of collection) and `spaceBefore` (a blank line before).
  - **Comment ownership.** Comments attach to the following node; `Pair` holds none. The docs admit it "is not completely stable, in particular for trailing comments". The Document route keeps quotes and indentation but normalizes comment padding and some blank lines; edits land correctly.
  - **Semantics.** Core by default; `version:'1.1'` gives the 1.1 schema (where `n` → false). Merge off for 1.2. Duplicates are an error (2.x O(n²) `mapIncludes`, 3.0 a `Map`). `KEY_OVER_1024_CHARS`. **No depth limit**: a caught stack overflow is reported.
  - **`maxAliasCount` 100**, enforced only in `toJS`. Each anchor gets `aliasCount` (1 for alias-free nodes, else the max over children of `count × aliasCount`); it fails when `count × aliasCount` > 100, an approximation of the expansion size (`toJS.ts:42-71`).
  - Errors carry a `code` enum, `pos` and `linePos`. `parseDocument` collects errors and still builds a tree.
  - **Speed is the cost of the layers**: 1.3 MB/s (CST alone 3.7), 25× slower than js-yaml (measured here; discussion #358 shows the same).
  - matrix **399/402** (skips 2JQS, 9MMA, SF5V).
- **YAML::PP** (Perl, 0.41)
  - A line regex lexer with no 1024 rule; a grammar table generated from `etc/grammar.yaml`; libyaml-compatible events.
  - Schemas Core (default), JSON, Failsafe, YAML1_1, plus opt-in Merge, Include, Binary and Perl.
  - Duplicates are an error (since 0.027), cyclic refs fatal (since 0.037), **`max_depth` 512 (0.40, 2026, a security fix)**, no alias limit.
  - `preserve` keeps order and styles, not comments. It calls itself the slowest Perl YAML module. matrix 390.
- **YAML::XS** bundles libyaml 0.2.4 without the nest limit, allows duplicates, and types by Perl's `looks_like_number`.
- **NimYAML** (2.2.1)
  - The lexer's states are function pointers. It emits **indentation tokens and fully evaluated scalars**, with **no simple-key queue**; `lastScalarWasMultiline` rejects multi-line implicit keys.
  - The pull parser keeps an explicit level stack (non-recursive), plus a `keyCache` of events for flow implicit keys.
  - The Core resolver is a DFA generated by a macro (`hints.nim:82-219`): the comptime-table idea in Nim.
  - The DOM models the representation **graph** (aliases share nodes, cycles allowed). Comments discarded. Claims the whole suite; matrix 378 for an old build.
- **zig-yaml** (codeberg, 0.3.0) is "work in progress": no anchors, tags, flow mappings, block scalars or multi-line plain scalars, and 1.1 booleans in typed parsing. Its data-oriented AST (MultiArrayList, u32 `extra`) is the only idea to take.

## Defaults and limits in the wild

| | `no`/`yes` | `017` | `0o17` | `1e3` | `a:` | duplicates | merge | alias limit | depth | 1024-char keys |
|---|---|---|---|---|---|---|---|---|---|---|
| YAML 1.2 Core | strings | int 17 | 15 | float | null | **error** (spec: keys unique) | not in 1.2 | — | — | required |
| libyaml / libfyaml / ryml | n/a | n/a | n/a | n/a | n/a | accepted / error (doc) / accepted | no / resolve / resolve | n/a / **none** / 50× | 1000 / 64 / none | yes / **no** / **no** |
| yaml-cpp | **bool** (typed) | — | — | — | null | error | no | none | 500 | yes |
| saphyr / yaml-rust2 / serde-saphyr | str / str / **bool** | 17 / 17 / **17.0** | 15 | float | **""** / null / null | last / error / error | no / no / yes | **none (OOM)** / none / budgets | 255 flow / same / 64 | block only |
| go-yaml v4 / goccy | str (bool if typed) / str | **15 / 15** | 15 | **int** / **str** | null | error | values only / yes | ratio / **none** | 10,000 / after parse | **no** / — |
| SnakeYAML Engine / SnakeYAML | str / **bool** | 17 / **15** | 15 / str | float / **str** | null | error / **last** | Core / yes | 50 collections | **none** / 50 | yes |
| YamlDotNet (typed) | **bool** | **15** | broken | — | null | **last** | opt-in | none | 100 | configurable |
| PyYAML / ruamel | **bool** / str | **15** / 17 | str / 15 | **str** / float | null | **last** / error | yes / yes | none | recursion / off | yes |
| js-yaml 5 / eemeli | str | 17 | 15 | float | null | error | opt-in | **none** / 100 weighted | 100 / none | dump only / yes |
| YAML::PP / NimYAML | str | 17 | 15 | float | null | error | opt-in / no | none (shared) | 512 / none | **no** / no |

Only libfyaml, saphyr-parser, eemeli (399) and NimYAML (claimed) reach the whole suite. Every one of
them gets a value-level default wrong somewhere (empty as `""`, unlimited alias copies, no depth limit).

## Speed references for the benchmark

| source (machine) | library | throughput |
|---|---|---|
| rapidyaml-data 0.16.0-pre linux-release, travis.yml | ryml / libyaml (to tree) / libfyaml / yaml-cpp | 287–359 / 87 / 62 / 12 MB/s parse; emit 1,608 / — / 67 / 11 |
| same, block 81.7 MB · flow 34.6 MB | ryml / libfyaml / yaml-cpp / libyaml | 279 · 228 / 56 · 28 / 10 · 5.8 / 71 · 37 |
| same, `style_maps_blck_outer1000_inner1000` | ryml / libfyaml / yaml-cpp / libyaml | 139 / **0.78** / 4.4 / 40 |
| rapidyaml README, compile_commands.json (JSON-shaped) | ryml / libyaml arena / libfyaml arena / yaml-cpp; rapidjson in situ | 881 / 135 / 149 / 22.5; 1,742 MB/s |
| measured here, 11.3 MB block YAML, whole process | ryml tree / libyaml events / libyaml loader / libfyaml stream / libfyaml doc / yaml-cpp | 103 / 57 / 30 / 44.5 / 10.9 / 8.6 MB/s |
| measured here, 16 MB records | saphyr events / saphyr DOM / yaml-rust2 / serde_yaml / serde-saphyr | 46 / 34.5 / 37 / 27 / 16 MB/s |
| measured here, 5.2 MB | go-yaml v4 Node / into `any`; goccy AST / `any` | 12.3 / 9; 6.5 / 5.3 MB/s |
| measured here, 1.7 MB config | js-yaml / eemeli / eemeli CST / PyYAML C / pure / ruamel rt | 32.8 / 1.3 / 3.7 / 4.1 / 0.52 / 0.24 MB/s |
| SnakeYAML README, JMH | parse 100k entries / load | 95 ms / 258 ms |
| the siblings (FormatCore era) | KdlBeef events / document | ≈300 / 230–300 MB/s |

YAML is far behind JSON everywhere. Every library except ryml parses at 5–90 MB/s, and ryml gets its
lead from in-situ views, a flat tree, no token queue and line-at-a-time scanning, not SIMD. Credible
targets:
- **Events:** at least 3× libyaml (above 250 MB/s on block YAML), in ryml's class.
- **Document:** at least 2× libfyaml's document mode and libyaml's loader, approaching ryml's tree (≈150–280 MB/s).
- **Emit:** several hundred MB/s.

Every table cell, Beef included, must keep full checking: duplicates, the 1024 rule, tabs, depth and
alias limits. Put ryml, libyaml, libfyaml and yaml-cpp in `bench/compare` (C/C++ harnesses), with
saphyr as the Rust reference, and use libyaml from C, not through the Beef binding.

## Typed mapping in other ecosystems

| role | serde (serde_yaml / serde-saphyr) | go-yaml v4 | YamlDotNet | SnakeYAML / Jackson | proposed YamlBeef |
|---|---|---|---|---|---|
| member names | as written; `rename_all` | lowercased field name; tags | `NamingConvention` (Null = as declared) | bean names | FormatCore `NamingPolicy`, default as declared; `[YamlName]`, aliases |
| unknown keys | ignored; `deny_unknown_fields` | ignored; `KnownFields` | **error**; `IgnoreUnmatchedProperties` | Jackson 3: ignored | ignored; strict option; `[YamlExtensionData]` |
| duplicates | error (serde-saphyr: options) | error | last wins; opt-in check | Engine error, SnakeYAML last | error (the spec) |
| bools into `bool` | true/false (serde-saphyr: **yes/no too**) | **y/yes/on accepted** | **y/yes/on accepted** | Core/JSON forms | Core only; the 1.1 words only under a 1.1 schema |
| anchors/aliases | replayed events, bounded | node graph, ratio limit | shared references | SnakeYAML: 50 aliases | alias read as a copy of the anchored value, counted against the expansion budget; shared identity opt-in |
| polymorphism | externally tagged / `!Tag` | — | tag mappings (`WithTagMapping`) | global tags (CVE history) | local tags (`!Circle`) as the discriminator, from a registered set only; a key discriminator as an option |
| merge keys | serde-saphyr default; serde_yaml manual | when decoding | `MergingParser` | Core | an option (Core has none); applied before binding |
| comments | `Commented<T>` (serde-saphyr) | via Node | `Description` written as a comment | Jackson writes only | written through a PreserveStyle document; `[YamlComment]` for new keys a later option |

## FormatCore fit

The verdict first: **the input, diagnostics, storage, numbers, mapping and tooling layers fit YAML
almost as they are.** YAML needs nothing that changes their contracts. Its gaps are a detector rule,
one PlainRules question and a YAML text policy, plus YAML-only machinery (indentation, simple keys,
schemas, anchors, comment capture) that belongs in YamlBeef.

### Usable as they are
- **`ITextPolicy`** (`Text/TextPolicy.bf:11`). YAML 1.2 line breaks are exactly LF, CR and CRLF; NEL, LS and PS stopped being breaks in 1.2. So `NewlineLength`, `MayHoldNewline` and `OnlyAsciiNewlines` are `PlainUtf8Text`'s (`:55`).
  - YamlBeef declares `YamlText` with `ValidatesUpFront` true. It bans what no context allows: C0 controls other than TAB, LF and CR.
  - It leaves DEL, the C1 controls, U+FEFF and U+FFFE/FFFF to the scanners. Quoted scalars may hold them (`nb-json` is x09 | x20–x10FFFF), while plain text and indicators may not (`nb-char` excludes the BOM; `c-printable` excludes DEL and C1 except NEL).
  - A BOM is legal at the start of **any** document in a stream, so the reader, not the policy, accepts `EF BB BF` there.
- **Cursors.** `IInputCursor` (`Input/InputCursor.bf:12`), `ByteCursor` (`:65`), `BufferedStreamCursor` (`BufferedStreamCursor.bf:122` Fill) and `LineCounter` (`LineCounter.bf:11`) work unchanged.
  - **The keep/retain model supports the lookahead YAML needs.** A reader passes `keep` = the start of a candidate implicit key (or of a scalar it may have to reread). Fill keeps `[min(keep, pos), end)` (`:126`), so rolling `pos` back to any offset ≥ keep is safe after any number of refills.
  - `MaxTokenBytes` bounds `pos + count − from` (`:129-134`). So the spec's 1024-character simple-key window plus a long scalar fits in the default limit, and a hostile one-line key fails as a token-limit error, not as memory growth.
  - The indicator lookahead (`- `, `: `, `? `, and `---`/`...` plus a blank at a line start) is `Fill(…, count = 2 or 4)`.
- **Encodings** (`Encoding/`). YAML 1.2 *requires* UTF-16 and, for JSON compatibility, UTF-32 input. `TranscodingByteCursor`/`TranscodingStreamCursor` (`TranscodingCursor.bf:11,145`) with UTF-8 offsets do exactly that; YAML does not use `mIgnoreWideEncodings`/UnsupportedEncoding.
- **Scan and SWAR.** `Scan.Until<TStops>` (`Scan.bf:37`) with comptime 256-entry stop sets covers:
  - plain scalars: block `:` `#` LF CR; flow adds `, [ ] { }`; each stop is then confirmed by the byte after, or before for ` #`;
  - double quotes: `"` `\` LF CR; single quotes: `'` LF CR; comments: LF CR;
  - block scalar lines: LF CR (each line's indentation is counted from the next line's start).
  - Swar's `BytesEqual` and `NonSpaceBytes` cover space runs. Indentation is spaces only, so the indent of a line is one space-run scan.
- **Diagnostics.** `ParseError<TKind>` (`Diagnostics/ParseError.bf:13`) via a `YamlParseError` typealias, `Diagnostic`, `ErrorPolicy` (`ErrorPolicy.bf:9`) and `LineIndex` (`LineIndex.bf:10`). `PrependPath` gives typed-binding paths (`servers[2].port`).
- **Storage.**
  - `GrowList` (`GrowList.bf:11`) for the indent and flow-context stacks and the node table.
  - `TextArena` (`TextArena.bf:12`) for folded or unescaped scalars, and `KeptSource` for views of the document's input copy.
  - `DecodeBuffer` (`GrowList.bf:271`) for the reader's line folding and escapes.
  - `InternTable` (`InternTable.bf:11`) for anchor names, tag handles and resolved tags (few distinct strings).
  - `OrderedMap` (`OrderedMap.bf:19`) and `OpenIdIndex` for mapping lookup and the duplicate check.
  - `SideTable`/`RangeTable` (`SideTable.bf:10,221`) and `Marks` (`Marks.bf:19`) for PreserveStyle records and dirty bits.
- **`Tree<TRecord, TZeroIsNode>`** (`Document/Tree.bf:31`) is single-parent with sibling links, which is right for YAML's *serialization tree*. An alias is its own node kind carrying the anchored node's ID, not a second parent (libyaml's index aliases, NimYAML's shared refs, saphyr's `Alias`).
  - Sharing and cycles (`&a [*a]` is legal) then live only in alias resolution, never in the links. `NextPreorder`, `RemoveSubtree` and `PreorderWalk` stay correct.
  - What the tree cannot know is that removing an anchored node orphans its aliases: the document's mutation API checks that (error, or convert the aliases to copies).
- **Numbers** (`Numbers/`).
  - `DecimalParse.TryParsePlainInteger` (`DecimalParse.bf:148`) and `TryParsePlain` (`:182`) with `PlainRules.LeadingZerosAndPlus` (`:7`) are the Core fast path: Core ints are `[-+]?[0-9]+`, leading zeros allowed (`017` = 17).
  - `TryParseRadix` (`:537`) handles `0o` and `0x` after the resolver strips the prefix, and 1.1's `0b` and `_`.
  - `ParseDouble` (`:337`, culture-independent, underscores optional) handles validated Core floats, including `.5` and `1.` (its corlib backend accepts both).
  - `ClassifyInteger` keeps Core's unbounded ints that exceed uint64 as lexemes (JsonBeef's BigInteger rule).
  - `ShortestDouble` with `FloatLayout.JsonPlain` (`ShortestDouble.bf:47`) writes `1.0`, `1e21` and `5e-324`, all Core floats on re-read. `.inf`, `-.inf` and `.nan` are YAML's to write.
- **Mapping** (`Mapping/`). `MappingDriver` (`Emit.bf:364`), `Planner<TFormat>` over `IMappingFormat` (`Plan.bf:156, :414`), `Registry` (`:354`, bug-1-safe converter and subtype lookup), `NamingPolicy`, `EnumEmit` and `IntegerBounds`.
  - YAML has one member place (mapping keys), like JSON and TOML, so JsonBeef's plan is the template. YAML-specific roles: a tag discriminator, `[YamlExtensionData]`, anchors in the read context.
- **Testing and tooling.** `FormatCore.Testing` (Bench.Measure, ChunkStream for stream-versus-memory, TextMutator, AgreementCheck), `bench-kit` (`instructions.sh`, `measure.sh`), `tools/test-lib.sh` for the suite runner, `sync.sh`.

### Gaps, and where each belongs
1. **Encoding detection by a single character (FormatCore, small).** YAML's detection table (spec §5.2) needs only the first character to be ASCII: `00 00 00 x` UTF-32BE, `x 00 00 00` UTF-32LE, `00 x` UTF-16BE, `x 00` UTF-16LE.
   - `Bom.Detect` (`Encoding/Detection.bf:66-104`) needs four bytes with the RFC 4627 pattern `00 x 00 x`. A UTF-16 file whose second character is above U+00FF (`a中`), or a one-character document, falls through to "undeclared" and then fails as invalid UTF-8.
   - Sketch: a `Bom.DetectFirstCharacter(prefix)` variant (or a `requireTwoAscii: false` flag) used by a `YamlDetector : IEncodingDetector` in YamlBeef. JSON (RFC 8259 drops detection) and TOML/KDL need nothing new.
2. **Plain-number rules for Core floats (FormatCore, optional).** `TryParsePlain` rejects `.5`, `1.` and `+.5`, so the Core resolver sends them to `ParseDouble`. That is correct, just the slow path.
   - Sketch: `PlainRules.BareFractions = 4` (a missing integer or fraction part). Add it only if measurement shows such floats are common, which in configs they are not.
3. **A YAML text policy (YamlBeef).** It needs nothing new from FormatCore. Note that `FindInvalid`'s bans are position-independent, which is why DEL, C1 and U+FEFF stay with the scanners (above).
4. **Indentation and column-sensitive scanning (YamlBeef).**
   - The reader keeps `mLineStart` (an absolute offset, so window moves do not matter) and computes a block column as `pos - mLineStart` in bytes. Only spaces and the ASCII indicators `-` `?` `:` can precede a block node's start on its line, so byte columns are character columns.
   - The indent stack is a `GrowList<int32>`, and tabs are rejected where indentation is measured.
   - `LineCounter` stays for error locations only.
   - Nothing here generalizes: Python-like formats would need it, but FormatCore serves the four (now five) data formats.
5. **Simple-key lookahead and rollback (YamlBeef, on FormatCore's window).** Two designs fit the cursor (Conclusions below).
   - The libyaml token queue: the tokens would hold offsets, not views, so window moves need no rebasing.
   - Read-ahead-then-rewind: keep at the key's start, scan the scalar or flow collection, check for `:`, rewind if needed.
   - Neither needs a FormatCore change. `Window.Rebase` serves views kept across Fill.
6. **Flow vs block context (YamlBeef).** A context stack of `{block mapping | block sequence | flow mapping | flow sequence | flow pair}` with indents. `BitStack` (`GrowList.bf:167`) is not enough: the frames hold the indent and the "key seen" state.
7. **Anchors, aliases and tags (YamlBeef, on `InternTable`).**
   - Per document: anchor name ID → the latest node ID or event index (anchors may be redefined: an alias names the most recent one). Tag handles from `%TAG`, reset per document.
   - Resolved tags are interned (`tag:yaml.org,2002:str` …) as predefined IDs that survive `Clear`.
   - Expansion budgets apply wherever an alias is *copied* (typed binding, `ToJson`, deep copy, merge): go-yaml's ratio or eemeli's weighted count, counted in nodes produced.
8. **Comments attached to nodes (YamlBeef, on `SideTable`).** KdlBeef's per-event slices are the mechanism (below). Nothing for FormatCore beyond what `SideTable` and `Marks` already give.
9. **Multi-document streams (YamlBeef).** Events `StreamStart`, `DocumentStart(explicit, version, tags)`, `DocumentEnd(explicit)`, `StreamEnd`. A `YamlStream` of documents, or `ReadAll` returning a list; the window simply continues. JsonBeef's NDJSON `ReadMany` is the nearest sibling.
10. **Schema resolution (YamlBeef).** The Core/JSON/Failsafe/1.1 regexes become hand-written classifiers dispatched on the first byte through a comptime 256-entry table (go-yaml's first-character table, NimYAML's generated DFA), with FormatCore's numbers behind them.
11. **Scalar style analysis for the emitter (YamlBeef).** libyaml's `analyze_scalar` plus the schema check that plain text would not re-resolve (`"true"`, `"017"`, `"null"`, `""` must be quoted).

## Conclusions for YamlBeef

### Layering
Follow the siblings' four layers, with a YAML scanner inside the first:
1. **Input**: FormatCore's transcoding cursors (memory and stream), the `YamlText` policy, a `YamlDetector`, and the core on an empty failure token with a field (TomlBeef's lesson).
2. **Reader** `YamlReader`: a pull reader of events: `StreamStart`, `DocumentStart`, `DocumentEnd`, `MappingStart`, `MappingEnd`, `SequenceStart`, `SequenceEnd`, `Scalar`, `Alias`, `Comment` (PreserveStyle and on request), `StreamEnd`.
   - Each event carries its anchor ID, tag ID, style, and offset and length.
   - A scalar is a view when no folding or escape applies (libfyaml's `direct_output`), else decoded into the reusable buffer.
3. **Document** `YamlDocument`: built from events, mutable, with PreserveStyle.
4. **Typed binding** `[YamlObject]`: from the reader and from a document node.

**Scanner design.** Do not copy libyaml's token queue literally (a malloc per token and a memmove insert). Use the reader-state-machine shape the siblings already have, with **one-line read-ahead for implicit keys**, which the spec makes sufficient:
- Implicit keys are single-line and at most 1024 characters, so whether a node is a key is decided before the line ends.
- In block context the reader scans a node's head (properties, then a scalar, alias or flow collection). If the next non-space character on the line is `:` followed by a blank (or a flow indicator in flow context), it emits `MappingStart` first when the column opens a new mapping.
- A scalar or alias needs no rewind: it waits in a one-event slot, ryml's eager value plus fix-up, only cheaper.
- A flow collection used as a key (`[a, b]: c`, rare) is the one case for rewinding: keep at its start, scan to the matching bracket on that line, then rewind and read it for real. That costs at most 1024 bytes twice.
- This is ryml's and NimYAML's lesson (no queue, line-oriented), and saphyr and libfyaml prove the queue design passes too. The plan should prototype the read-ahead design on the suite before committing; the queue design is the fallback with a known 402/402 path.
- Enforce the 1024 rule in both contexts. saphyr skips it in flow, libfyaml, ryml and go-yaml v4 nowhere.
- Tabs are rejected wherever indentation is measured. Unlike ryml, tabs after indicators are accepted (the spec allows them as separation).

### Document representation
- KdlBeef/XmlBeef node IDs with links through `Tree`. Kinds: Scalar, Sequence, Mapping, Alias, plus a document node. Each record holds tag ID, anchor ID, style and flags, and the scalar's value as (offset, length) in `KeptSource` or the arena.
- A mapping's entries are child nodes in pairs (key, value), so keys may be any node, which complex keys need (ryml's tree cannot hold them). The duplicate check runs at build time on resolved keys: scalars by (tag, canonical value), so `1`, `01` and `0x1` collide as ints under Core (serde-saphyr does this, go-yaml does not); collections by structure, rare.
- Lookup is by string key with `OrderedMap`-style scan-then-index, last-wins never needed since duplicates are errors.
- **Aliases are nodes** pointing at the anchored node. Accessors resolve them on read (`node.Resolved`). Cycles are allowed in the document and detected on any expansion. Anchor names survive for writing; `RenameAnchor` and `RemoveAnchor` check for dangling aliases.
- Multi-document: `YamlStream` holds `YamlDocument`s with their directives. `YamlDocument.Read` reads exactly one document and errors on a second, unless `ReadAll`.

### Schemas
- **Core by default** for both the reader's resolution and the document; JSON and Failsafe as options. **YAML 1.1** as an explicit option (`Schema = .Yaml11`), also chosen by `%YAML 1.1` when `HonorVersionDirective` is set (eemeli and ruamel do this; YAML::PP needs a flag).
  - 1.1 adds y/n/yes/no/on/off, `0`-octal, `0b`, `_`, base 60, `.inf` variants, timestamps, `=`, and merge.
- Never resolve 1.1 words in Core mode, typed or untyped. go-yaml, YamlDotNet, yaml-cpp, zig-yaml and serde-saphyr all do in some path, and that is the Norway problem.
- **Empty plain scalars are null** (saphyr's `""` is the counterexample). Quoted scalars are always strings. Explicit tags win; an unknown tag is kept with the raw text (a document) or is an error (typed binding, unless a converter claims it).
- Numbers keep their lexeme and a kind, as in JsonBeef. Integers beyond 64 bits stay lexemes; `.inf`/`.nan` are doubles; `-0` is an int 0 in Core's int regex (`[-+]?[0-9]+`), and `-0.0` a float.
- **Merge keys `<<`** are an opt-in option on reading, applied while building or binding (Core does not define them, eemeli and js-yaml default off). Merged entries count against the alias budget, and duplicates after merging follow the merge rule (explicit keys win).

### Typed mapping (`[YamlObject]`)
- FormatCore's `MappingDriver`/`Planner` with JsonBeef's single-place plan. Scalars, `List<T>`, sized arrays, `Dictionary<String|int|enum, T>`, nested objects, enums by name, `T?` (null ↔ null, `~`, empty), converters.
- **Naming:** default as declared, with `NamingPolicy` on the attribute. YAML configs are mostly snake_case or camelCase, so the plan decides whether to default to as declared like JsonBeef.
- Unknown keys are ignored, with a strict option and `[YamlExtensionData]` (a `YamlNode` map or a `Dictionary<String, String>`). Duplicates are an error. A missing member keeps its default, unless `[YamlRequired]`.
- **Anchors and aliases in typed reads:** an alias is read as a copy of its anchored value, counted against the alias budget (serde_yaml's replay, serde-saphyr's budgets). Reading from the reader requires buffering anchored events: record each anchored subtree's events (serde-saphyr's `LiveEvents`) or read through a document. Identity sharing for class fields (`List<Node>` with shared nodes) is an opt-in later.
- **Polymorphism by local tag** (`!Circle {r: 1}`): registered subtypes by name (FormatCore's `Registry.SubTypes`), never by global tag (SnakeYAML's CVE-2022-1471). A discriminator key is an option.
- Bools accept only the schema's words. Numbers are range-checked. Strings are never auto-typed.

### Emitter
- **Canonical writer:**
  - block style;
  - 2-space indent, with block sequences not indented inside mappings (go-yaml v4's default, the common config style);
  - plain scalars when `analyze_scalar` allows and the text would not re-resolve, else single quotes when possible, else double;
  - literal block (`|`, with chomping and an explicit indent when the first line starts with a space) for multi-line text;
  - keys as simple keys up to 128 bytes, else `? `;
  - LF line endings; `---` only for the second and later documents; anchors written as read; aliases kept.
- **Event writer** `YamlWriter` (the libyaml emitter API: begin/end mapping and sequence, scalar with a style request, alias), used by the canonical writer and the typed binding. Flow style for empty collections and on request.
- **Floats:** `ShortestDouble` `JsonPlain`; `.inf`, `-.inf`, `.nan`.

### Style-preserving mode and comments
- Keep KdlBeef's mechanism: per-event source slices copied into sidecar records only in this mode, so an unchanged document writes back **byte for byte**. That is eemeli's CST guarantee without its cost: plain reads pay one branch per event.
- On top of the slices, give comments an **ownership model** for edits, eemeli's rather than ruamel's:
  - full-line comments (and blank lines) before an entry belong to the entry after them (`LeadingText`);
  - an end-of-line comment belongs to the node on that line (`TrailingComment`);
  - comments after the last entry of a block collection, indented at least as deep as its entries, belong to the collection (`EndText`);
  - the rest belongs to the document (`DocumentEnd`).
  - granit's Above/Right/Last placement is the same classification at the event level.
- So deleting `port` takes its own leading comment but leaves the next key's, and an appended key goes after the last entry's trailing comments but before the parent's end comments: the cases ruamel gets wrong.
- **Expose comments in the API** (`node.CommentBefore`, `node.Comment`, `EndComment`, `SpaceBefore`): eemeli's names, which users of hand-edited configs expect. Also a `Comment` reader event on request (YamlDotNet, granit).
- **Edits:**
  - a changed scalar is regenerated in its original style (plain, quotes, block with the same chomping) when the new text allows it, else by the canonical rules;
  - a new entry copies its sibling's indentation and style (block or flow, single or multi-line flow), dprint/jsonc's inference from the JsonBeef survey;
  - new top-level entries follow the document's indent unit (the first nested indentation, 2 otherwise);
  - flow collections keep their padding (unlike eemeli's `[ a ]` default).
- Anchors, tags, `---`/`...`, directives, BOMs and CRLF are all inside slices.

### Limits and security defaults
One `YamlReadConfig` for every entry point:
- `MaxInputBytes`, `MaxTokenBytes` (streams), and `MaxDepth` 256 to 1000. The reader is iterative, so depth costs a frame: 512 like YAML::PP, or 1000 like libyaml. serde-saphyr's 64 is too low for generated data.
- `MaxImplicitKeyLength` 1024, fixed by the spec (not configurable, unlike YamlDotNet).
- `MaxAliasExpansion`: nodes produced by expanding aliases, as a ratio with a floor. go-yaml's curve (no check below 1,000 nodes, then ≤ 0.99× rising to 0.1× of the document) or eemeli's weighted count. It applies in typed binding, deep copy, merge and conversions, never at parse time, because the document stores aliases unexpanded.
- `MaxAnchors`, `MaxDocuments` (0 = unlimited, for log-like streams), `MaxNodes`, `MaxScalarBytes`.
- Tags never instantiate types, except registered subtypes. External `!include` is not a feature.
- Errors are sticky; collect-errors as in the siblings, resynchronizing at the next line whose indentation is at or below the current block (libfyaml collects diagnostics; eemeli never throws).

### What to avoid (merged)
- 1.1 resolution by default or in typed paths (PyYAML, SnakeYAML, YamlDotNet, yaml-cpp, go-yaml, zig-yaml, serde-saphyr), and Go-style numbers (`017` = 15).
- Last-wins duplicates (PyYAML, SnakeYAML, YamlDotNet's deserializer, saphyr, noyalib "per YAML 1.2"), and O(n²) duplicate checks (yaml-cpp, go-yaml, eemeli 2.x; libfyaml's document mode collapsed to 0.78 MB/s on wide maps).
- Unbounded alias expansion (saphyr, yaml-rust2, libfyaml's resolve, js-yaml, goccy), and a depth check only after parsing (goccy) or none (SnakeYAML Engine, eemeli, PyYAML).
- Dropping the 1024 rule (go-yaml v4, ryml, libfyaml) or a process-global limit (libyaml).
- Empty → `""` (saphyr), and silent `BadValue`/nil for cycles.
- Comments as token post-comments (ruamel), and heuristic comment moving after the fact (go-yaml).
- Per-character readers and `[]rune` conversion (go-yaml, goccy), a malloc per token (libyaml), `shared_ptr` nodes (yaml-cpp), regex scanners (yaml-cpp, YAML::PP).
- A JSON schema default presented as YAML (SnakeYAML Engine, Jackson). Defaults that differ by entry point.

## Decisions the plan must make

1. **Scanner design:** one-line read-ahead with a one-event slot and rewind for flow-collection keys (recommended, ryml/NimYAML style), or libyaml's token queue with simple keys (saphyr, libfyaml: a proven 402/402)?
2. **Version and schema handling:** Core by default (recommended), with 1.1 by option only, or also by `%YAML 1.1` automatically? Is JSON schema also a dialect for JSON-compatible YAML (strict flow)?
3. **Merge keys:** off by default (recommended, as in Core, eemeli and js-yaml) or on (most 1.1 libraries, serde-saphyr, configs written for PyYAML)?
4. **Duplicate-key equality:** compare resolved values (`1` == `0x1`, recommended) or text (go-yaml)? And are complex (collection) keys supported in the document and rejected in typed binding?
5. **Alias expansion budget:** go-yaml's ratio curve, eemeli's weighted count, or serde-saphyr's absolute budgets; and the defaults.
6. **Typed reads of aliases:** copies (recommended) or shared references for class types; buffered anchored events vs reading through a document.
7. **Comment API:** eemeli-style `CommentBefore`/`Comment`/`SpaceBefore` properties on nodes (recommended) over the byte-exact slices, or slices only (KdlBeef)? Are `Comment` events reported in plain reads?
8. **Default limits:** `MaxDepth` (512 or 1000), alias budget, `MaxDocuments`.
9. **Emitter defaults:** sequence indentation inside mappings (`- ` flush vs indented), line width and folding of long plain scalars (libyaml's 80, or never fold), quote preference (single vs double).
10. **FormatCore changes:** the single-character UTF-16/32 detection (recommended, small) and `PlainRules.BareFractions` (only if measured).
11. **Tabs and leniency:** strict spec only, or a documented lenient read for PyYAML-style under-indented flow (granit) and tabs? Recommended strict, with collect-errors for tooling.
12. **Typed-mapping naming default:** as declared (JsonBeef) or snake_case (the most common style in YAML configs)?
