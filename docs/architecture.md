# YamlBeef architecture

How YamlBeef works today and why. It is not a task list: open work is in [status.md](status.md), the
phases still to come in [plan.md](plan.md), the YAML rules in [spec-reference.md](spec-reference.md), the
suites in [test-suites.md](test-suites.md). Code conventions and Beef gotchas are in `AGENTS.md`.

## 1. Overview

- A YAML 1.2.2 library for Beef. Today it has the **pull reader** (`YamlReader`): libyaml's events
  (stream, document, mapping, sequence, scalar with its style, alias; anchors and tags as properties)
  over UTF-8, UTF-16 or UTF-32 in memory or a `Stream`; **documents** (`YamlDocument`, `YamlStream`, `YamlNode`) with
  aliases kept as references, duplicate keys checked as values, scalars resolved under the Core, JSON,
  failsafe or YAML 1.1 schema; **JSON output**; the **emitter** (`YamlWriter`, documents written
  normalized); **PreserveStyle** (an unchanged document written back byte for byte, edits spliced in);
  the **mutation** API; **typed mapping** (`[YamlObject]` on FormatCore's mapping framework); and the
  extras: merge keys, a lenient mode, YAML 1.1's timestamps, binary data and ordered collections.
- **Strict and complete.** Everything is checked as it is read: UTF-8, which characters are allowed
  where, indentation and tabs, implicit keys (one line, at most 1024 characters), escapes, block scalar
  headers and indentation, directives and tag handles. The first error stops the read with a located
  `YamlParseError` (kind, message, line, column in code points, byte offset, length, source name), or,
  with `CollectErrors`, every error is reported and the read recovers. Resource limits cover depth,
  documents, nodes, scalar and input size, and alias expansion. The whole yaml-test-suite passes
  (402/402) with no expected-failure list.
- **Built on FormatCore** from the start: its cursors (`TranscodingByteCursor`,
  `TranscodingStreamCursor` over the `YamlText` policy, with YAML's encoding detection), line counting, UTF-8 and hex helpers, the error carrier (`YamlParseError` is a
  typealias of `ParseError<YamlErrorKind>`), `GrowList`. What is here is YAML.

## 2. Source layout

| File (`src/YamlBeef/`) | Responsibility |
|---|---|
| `YamlReader.bf` | The public reader: Reset (text or Stream, with a `YamlReadConfig`), Next, the current event's properties, Warnings; one core per cursor type |
| `YamlReaderCore.bf` | `YamlFailure`; `YamlReaderCore<TCursor>`: states and frames, the event queue and its text, Next and the step dispatch, the window helpers, character checks, line handling, errors and warnings |
| `YamlReaderCore.Document.bf` | The stream: directives (`%YAML`, `%TAG`, reserved), `---`, `...`, BOMs at document starts, tag handle lookup |
| `YamlReaderCore.Block.bf` | Block nodes and their properties, block sequences and mappings, explicit keys, the implicit-key lookahead, indentation and tabs |
| `YamlReaderCore.Flow.bf` | Flow sequences and mappings, single-pair mappings in sequences, flow nodes and flow separation |
| `YamlReaderCore.Scalars.bf` | Plain, single- and double-quoted (escapes, folding) and block scalars (headers, indentation detection, chomping, folding) |
| `YamlReaderCore.Properties.bf` | Anchors, aliases, tags (verbatim, shorthand through `%TAG`, non-specific) |
| `YamlText.bf` | YAML's `ITextPolicy`: nothing validated up front, LF/CR/CRLF newlines |
| `YamlCursor.bf` | The memory and stream cursors (FormatCore's transcoding cursors with YAML's detection); `YamlInput`: the cursors' settings from a config, their input errors as `YamlParseError`s |
| `YamlEvent.bf` | `YamlEvent`, `YamlScalarStyle`, `YamlCollectionStyle` |
| `YamlError.bf`, `YamlWarning.bf`, `YamlReadConfig.bf` | Error kinds and `YamlParseError`; `YamlWarningKind`, `YamlWarning`; the read config (limits, source name, BOM, stream buffer) |
| `YamlTestEvents.bf` | The yaml-test-suite's event notation for a reader's event and for a document's or stream's tree (shared by YamlTester and the tests) |
| `YamlDocument.bf` | `YamlNodeKind`, the node record, `YamlDocument` (reading one document: the composer, anchors, the duplicate-key check, resolution cache), `YamlStream` (every document) |
| `YamlDocument.Keys.bf` | Keys as values: hashes, big integers' digits, the comparison |
| `YamlDocument.Json.bf` | `WriteJson`: the iterative walk with alias expansion, the cycle check and the alias budget |
| `YamlNode.bf` | The `YamlNode` handle (as written, structure, lookups, resolved values), `YamlNodeList`, `YamlEntry`, `YamlEntryList` |
| `YamlNode.Mutation.bf` | Setters, structure changes and comments on `YamlNode`; new nodes and links on the document's side |
| `YamlWriter.bf` | `YamlWriter` (the event writer, its fragment mode for edits), `YamlWriteStyle`, `YamlWriteOptions`, `YamlQuoteStyle`, the scalar analysis |
| `YamlDocument.Write.bf` | `Write`: the normalized walk through YamlWriter, or PreserveStyle's splicing; `YamlStream.Write` |
| `YamlDocument.Style.bf` | PreserveStyle: node spans, dirty marks, logical ends, removal ranges, comments, the splices |
| `YamlObjectAttribute.bf` | `[YamlObject]` and the field attributes, `IYamlSerializable`, `IYamlConverter<T>`, `YamlNaming` |
| `YamlSerializerCodeGen.bf` | `YamlMapping` (FormatCore's `IMappingFormat`) and the generator of YamlRead/YamlWrite |
| `YamlBind.bf` | What converters and generated code call: values read from nodes (aliases copied, within the budget), errors with paths, values written |
| `YamlBind.Generated.bf` | The same for generated code: a bool returned, the error kept in the document, objects begun and ended |
| `YamlSerializer.bf` | The typed API: Read, ReadAll, ReadFile, Write, WriteFile |
| `YamlDocument.Merge.bf` | Merge keys (`MergedEntries`, `YamlMergedEntries`) and the checks of standard collection tags |
| `YamlSchema.bf` | `YamlSchema`, `YamlValueType`, `YamlIntKind`; `YamlResolver`: the four schemas' rules |

Tests are in `src/YamlBeef/tests/`: `YamlEdgeCaseTests` (spec-reference §15's reader cases the suite
lacks, numbered as there; each input read from memory and through 1-byte stream reads, which must agree),
`YamlDocumentTests` (values, schemas, duplicate keys, aliases, cycles, the alias budget),
`YamlLimitsTests` (limits, positions, collect-errors), `YamlWriterTests` (quoting, layout, options),
`YamlPreserveTests` (edits, comments, streams, handles), `YamlEditTests` (edits that the text around them, or
another part of the document, could change), `YamlObjectTests` (typed reading and writing),
`YamlExtrasTests` (merge keys, lenient mode, YAML 1.1 types),
with `YamlTestUtil`; `tests/codegen` holds the generator's build-time fixtures. `YamlTester/src/` is the CLI
(`SchemaTest.bf`: the yaml-test-schema check; `MutateTest.bf`: `-mutate`); `test-yaml-suite.sh`,
`test-yaml-schema.sh`, `test-yaml-corpus.sh`, `test-yaml-fuzz.sh` and `test-yaml-edits.sh` the scripts,
with `tests/tools/yaml-json-compare.py`, `yaml-mutate.py` and `yaml-events-normalize.py`.

## 3. Reading

### No token queue: steps and frames

libyaml's scanner queues tokens so it can insert `KEY` and `BLOCK-MAPPING-START` before a simple key once
it sees the `:`. YamlBeef has no queue. Its unit of work is a **step**: one node's head (properties, then
a scalar, an alias or a collection's start) or one structural decision (the next entry, the end of a
collection, a document boundary). A step appends the events it makes to a small queue (at most one
scalar or alias, plus collection starts and ends), and Next hands them out one by one before the next
step runs. Every value, anchor and tag of a step's events is copied into one reused `String` (`mText`),
decoded, folded and resolved, so an event's views are valid until the next call and the window never
needs rebasing.

What each open collection expects next is a **frame** on an explicit stack (`GrowList<Frame>`): the state
(`BlockSeqEntry`, `BlockMapKey`, `FlowMapValue`, …), an indentation and a first-entry flag. A block node
to read is itself a frame (`BlockNode`, with the parent's indentation `n` and what introduced it: a
sequence entry, an explicit key or value, an implicit value, a document root), so depth costs a frame,
never the call stack: `MaxDepth = 0` reads 200,000 nested sequences.

### Implicit keys: one line of lookahead

An implicit key is on one line and at most 1024 characters (§7.4.2, §8.2.2), so whether a node is the
first key of a block mapping (or the key of a single-pair mapping in a flow sequence) is decided by
`LookaheadKey`: from the node's start (its properties included) it skips the node on that line (an alias
name, a quoted scalar, a flow collection by bracket matching, a plain scalar to its `: `) and checks for a
value indicator. Nothing moves; the real read follows. Keys inside a flow mapping need no lookahead (a
mapping's entries are keys), and an explicit `?` needs none.

The lookahead stops after 1024 characters (`PastKeyLimit`, counting code points only when the bytes pass
the limit): nothing longer can be a key. That also bounds what nested flow collections cost, each read
ahead from its own start: without the bound `[[[…]]]` was quadratic (110 s for 100,000 levels in Debug);
with it, 200,000 levels take about 2 s in Debug. A line with a key over 1024 characters is therefore read
as a value and rejected at its `:` (`InvalidKey`, naming both rules).

Properties go with what is on their line: on the line of an implicit key they are the key's (`&a key: v`),
on lines before a block collection the collection's (`&a\nkey: v`). The properties loop stops before
properties on a new line that start a key, and a key whose properties were read on its own line is read
again from them (a rewind within the line).

### Block structure

Columns are byte offsets from the line start, which equal characters there: only spaces and the ASCII
indicators can precede a block node on its line. `SkipToContent` moves past blank and comment lines and
leaves the content line's leading spaces (`mLineIndent`) and whether a tab is among its leading white
space (`mLineTab`). From those:

- a node on a later line is empty when its line is indented `n` or less, but a `-` at exactly `n`
  continues a BLOCK-OUT node (`key:\n- a`, [201]);
- a block collection's entries are at the column of its first one; a line indented more that continues
  nothing is `InvalidIndentation`, less ends the collection, a non-entry at the same column ends a
  sequence (its parent judges the line) and is an error in a mapping;
- a tab where indentation is measured is an error; so is a tab between `-`, `?` or `:` and a compact
  collection on the same line (it would count as indentation, Y79Y); elsewhere tabs are separation;
- a block collection cannot start on the line of an implicit key or `---`; compact ones (after `-`, `?`,
  an explicit `:`) cannot have properties;
- a flow node in block context needs `n + 1` spaces on each of its lines (`s-separate(n+1)`), and only a
  comment may follow it on its last line.

### Scalars

Plain scalars end at `: `, ` #`, a flow indicator in flow context, or a line that does not continue them
(less indented than required, a comment, a document marker, a BOM at the line start, `: `); lines fold
as §6.5 says. Quoted scalars fold the same way, keep escaped white space, and reject a document marker
or an under-indented line inside them. Block scalars follow libyaml's loop (a held line break that folds
only between two lines that start with a non-space), with the indentation from the indicator (relative to
the parent's indentation, so a top-level `|1` counts from column −1, with a warning) or detected from
the first non-empty line, where a tab counts as content.

Two readings follow the suite over the spec's literal text (status.md): the end of the input ends a last
line as a line break would (`|\n  text∎` is `"text\n"`, L24T/01), and `%` escapes in tags are decoded
(6CK3).

### Speed

Phase 3's measured changes (`bench/instructions.sh`: instructions per input byte, before → after,
k8s / config / flow / small events: 35.5 → 21.6, 63.7 → 33.7, 93.7 → 54.0, 97.2 → 55.9):

- **Byte classes** (`YamlChar.sClass`, 256 entries): every scanner's inner loop skips its ordinary bytes
  with one table test, and only the bytes of its class (quotes, blanks, line breaks, `:`, `#`, controls,
  non-ASCII) go to the per-character path, where UTF-8 and printability are checked
  (`CheckCharSlow` settles C1 and U+FEFF/FFFE/FFFF from the lead byte).
- **Views, not copies:** a scalar that needs no decoding (a plain one on one line, a quoted one without
  escapes or line breaks) is queued as a range of the input (`EventRecord.mValueInInput`), valid while
  the window keeps the step; only folded or escaped values go through `mText`. Event properties are read
  from the record on request.
- **One scan per key:** a scalar that may be a key (the first entry of a block mapping, a block mapping's
  keys, a flow sequence's entries) is read once; when `:` follows on its line, the mapping's start is
  inserted before it in the step's queue (`InsertMappingStart`). `LookaheadKey` remains for collection
  keys and keys after properties, and a bracket scan remembers the matches of the collections it passed,
  so nested flow collections are each scanned once.
- **The line after a plain value** is measured once: the scanner's continuation check hands what it
  found to `SkipToContent` (`mPeekFrom`).
- `Next` is inlined to a few loads while events are queued.

### Characters, the window and errors

`YamlText` validates nothing up front: what is allowed depends on where it is (quoted scalars take any
non-C0 character, `nb-json`; everything else printable characters only; a BOM only at a document's start),
so `CheckChar` checks UTF-8 and printability as each scanner reads, and errors come in document order,
identical from memory and from a stream. The core reads a window (`mData[offset]` for absolute offsets in
`[mBase, mEnd)`) through `Avail`/`AvailN`, which call the cursor's `Fill` at the window's end; for memory
they fold to compares. The window keeps everything from the current step's start (`mKeep`), so lookahead
and rewinds stay inside it. Nothing keeps a view into the window across a refill (the `%TAG` handle and a
tag's handle are copied or held as offsets: views that once dangled there broke the stream modes).

Errors are recorded by `Fail` (located through the cursor) and returned as the empty-but-for-a-byte
`YamlFailure` (TomlBeef's lesson: an empty struct accepts any conversion); the first one stops the read
unless errors are collected (below). Messages say what was found and what the rule is (`A tab cannot be
used for indentation`, `A key in a flow sequence must be on one line with its :`); the character found is
read whole first (`AppendCharDescription`), so a stream whose window ends inside it describes it as memory
does. `tests/errors/` pins the first line of each of the suite's 94 error cases in every mode.

### Encodings

The cursors are FormatCore's transcoding ones (`YamlMemoryCursor`, `YamlStreamCursor`) with
`FirstCharacterDetector` (FormatCore 0.1.3): YAML's rule (§5.2) needs only the first character to be
ASCII, so a byte order mark or the zero bytes around that character choose UTF-8, UTF-16 or UTF-32, little-
or big-endian. UTF-8 is read in place and costs nothing; the others are decoded to UTF-8, all at once from
memory and as they are read from a stream, and every offset is a UTF-8 offset (`YamlReader.Encoding` says
what was found). So an encoding error (an odd trailing byte) comes before every event from memory and
after the events before it from a stream: the one difference between the two (`test-yaml-fuzz.sh` allows
it, the errors themselves must agree). An input error the reader ran into while taking it for the end of
the input (a stream's last odd byte) is reported after the step (`mCheckSteps`), so it is never lost.

### Limits

`MaxDepth` (512 by default) is checked at each collection's start, `MaxDocuments` at each document's,
`MaxScalarBytes` after the step that produced a scalar (with `mCheckSteps`: no cost when it is off),
`MaxInputBytes` and `MaxTokenBytes` by the cursors, `MaxNodes` by the document, `MaxAliasExpansion`
wherever aliases are copied (a scalar counts once more per KiB of its text) and wherever merges are
applied, `MaxRadixDigits` (4,096) where a hexadecimal, octal or binary integer beyond 64 bits is converted
to decimal, which takes time in the square of its digits: a key at the read, a value when it is asked for.
`MaxTypedDepth` (512) bounds the objects of a typed read inside one another, which are on the stack (632
bytes each in Release, 920 in Debug, for a class of 38 fields). Without any limit set, lengths that do
not fit 32 bits are errors: a scalar of more than 1 GiB decoded or 2 GiB of input, an input of more than
2 GiB with PreserveStyle, 1 GiB of JSON output.
`YamlReadConfig.Untrusted` is the preset for hostile input (64 MiB, 1 MiB per
construct and scalar, depth 128, 1,000 documents, 1,000,000 nodes, 100,000 nodes through aliases).
Limit, encoding and I/O errors always stop the read, collected or not.

### Collect-errors

With `CollectErrors`, `Next` returns each error once and goes on at the next call: `AfterError` decides
(fatal kinds, `MaxErrors`, an error before the stream started stop it) and `Recover` resynchronizes. It
resumes after the error's line, and always past the line the last recovery resumed on, so recovery
terminates. It pops the frames of the nodes being read, and closes each open flow collection (a key in
it waiting for a value gets an empty one). A block mapping whose key waits for a value gets an empty
one, and a document without a root gets an empty scalar. So every start keeps its end, and the
events stay balanced (YamlTester checks them in the suite's collect modes and on mutated inputs).
What is open, and whether a mapping's key waits, is kept in `mOpen` (a byte per open document or
collection, `NodePending` toggled by each node) only when collecting: the bookkeeping is gated on
`mCollect`, and `NextStep`'s rare paths (`StepFailed`, `CheckStep`) are calls so that it stays inlined
into `Next`. Losing that inlining cost 5% of the events pass in phase 4 before it was restored.
Recovery skips the rest of the error's line, so a second error on that line is not reported, and a
sequence entry that failed is left out (the sequence goes on).

### Documents and directives

`%YAML` (one per document; 1.x accepted, 1.1 and 1.3+ with a warning, 2.0 an error), `%TAG` (handles
reset per document, a repeated one an error) and reserved directives (ignored with a warning) come before
`---`; a directive after a document needs `...` first. Bare documents follow `...`; a BOM may start any
document. Warnings (`YamlReader.Warnings`) are kept with their positions; they never stop the read. The
`%YAML` version is reported with DocumentStart (`VersionMajor`, `VersionMinor`).

## 4. Documents

### The tree

`YamlDocument` is a table of `YamlNodeRecord`s (FormatCore's `GrowList`, linked by FormatCore's `Tree`:
parent, first and last child, siblings, count; slot 0 unused) built from the reader's events by an
iterative composer. A node keeps what was written: its kind (scalar, sequence, mapping, alias), the scalar
style or flow flag, its tag and anchor as IDs in an `InternTable`, a scalar's text (copied into a
`TextArena`: the input need not outlive the read) and its byte offset. A mapping's children are its keys
and values alternately, so a key can be any node (the suite's 15 collection-key cases). One document
per `YamlDocument` (`Read` rejects a second with MultipleDocuments); `YamlStream` reads them all with one
reader.

### Aliases

An alias is a node of its own pointing at the anchored node (`mTarget`): the most recent node with that
name before it in the document, registered when its start event arrives, so an alias inside it (`&a
[*a]`) refers to it and the document holds the cycle without copying anything. A document is as large as
its text, whatever its aliases would expand to. An alias to no anchor is `UndefinedAlias`. Value
accessors look through aliases (`YamlNode.Resolved`); anything that copies (JSON output now) counts the
nodes it produces through aliases against `MaxAliasExpansion` (automatic: max(10,000, 10 × the document's
nodes)) and stops at a cycle with `CyclicAlias`.

### Resolution

Scalars resolve to a type on request, under the document's schema (`YamlReadConfig.Schema`, or YAML 1.1
for a `%YAML 1.1` document), and the result is cached in the record (`YamlResolution`: type, integer
kind, value bits). `YamlResolver` holds the four schemas' rules, hand-written over FormatCore's
`DecimalParse`: untagged plain scalars by the schema's expressions (a first-character test skips most
strings), untagged quoted and block scalars as strings, the standard tags (`!!null`, `!!bool`, `!!int`,
`!!float`, `!!str`) by their type's expression in that schema (Invalid when the content does not fit, or
when the schema lacks the tag), any other tag as its text. Integers beyond uint64 keep their digits with
their radix and sign (`YamlIntKind.Big`), written exactly by FormatCore's `BigDecimal`. yaml-test-schema
is the oracle (`test-yaml-schema.sh`).

### Duplicate keys

Checked as each key arrives (a scalar or an alias; a collection key is unique by identity), against the
open mapping's key set: a scan for up to 16 keys, then a hash index (`YamlDocument.Keys.bf`). The hashes
are seeded per document, so an input cannot be prepared to make them collide. Keys are compared as values
(`YamlKeyValue`: the resolved type and canonical bits, the text for strings, the tag and text for
unresolved tags), so `1` and `0x1`, `a` and `"a"`, `~` and an empty key collide (§3.2.1.3). A long text is
kept once (`OneCopy`), so a long key that aliases repeat is compared by its place. The same sets find the
entries that merges bring and an `!!omap`'s repeated keys. Error (the
default) reports the second key; LastWins and FirstWins remove an entry with FormatCore's `RemoveSubtree`
(and the document's end runs `ReviveAliases` when one was: see Mutation); KeepAll checks nothing. The check happens while the key's event is current, so a stream can still locate
it.

### Building fast

A document read from text copies the input once into its arena and reads that copy in place, so every
scalar that needed no decoding is a view of it, not a copy (a YamlStream holds one copy for all its
documents). The build state (the anchor table, the open collections, the key sets) is a `YamlComposer`
a stream keeps for all its documents; a stream read again reuses its documents, and a document's name
table (tags, anchors) is created by the first name. The composer reads each event's texts at once
(`YamlReader.Describe`). The composer goes from `reader.Next()` to its switch with nothing between: the
collect-errors handling is a call on the error path only (`NextAfterError`); a wrapper on every event
cost 4–17% of the tree pass.

### Positions

Nodes keep their byte offset only. A document read from text keeps the UTF-8 text it was read from (its
source copy, or the reader's decoding of UTF-16/32, copied), and `YamlNode.TryGetPosition` finds the line
and column there when asked, through a `LineIndex` built on first use: the read pays nothing. A stream
keeps no text, so with `YamlReadConfig.Positions` a document read from one records each node's line and
column as it is read (8 bytes per node); without it a stream's nodes have none. Errors found after
reading (JSON output: a collection key, a cycle, an invalid value) are located the same way.

### Errors in documents

With `CollectErrors` the composer keeps each reader error (`YamlDocument.Errors`) and goes on; its own
errors are kept too: an undefined alias becomes an empty scalar, and a duplicate key is reported with
both entries kept. The read returns the first error, and the document holds what could be read. A
`YamlStream` lists every error in `Errors`, those after its last document included; each document also
has its own.

### JSON output

`WriteJson` walks the tree with an explicit stack (a frame per open collection), expanding aliases in
place: one compact JSON text, keys as the key's text, the scalars by their resolution (±∞ and NaN as the
strings `.inf`, `-.inf`, `.nan`, as the suite's conventions leave them). A collection key is
NotRepresentable, an invalid scalar InvalidValue. The suite's 279 `in.json` files are compared as JSON
sequences by value (`tests/tools/yaml-json-compare.py`).

## 5. Writing

### The emitter

`YamlWriter` is libyaml's emitter API shape: StartDocument/EndDocument, StartMapping/StartSequence with a
style, anchor and tag, Scalar with a requested `YamlWriteStyle`, Alias. It writes as it goes into a
String, with a frame per open collection. A block collection is opened lazily, at its first entry, so
that an empty one becomes `[]`/`{}`. It also decides the layout then: compact on the line of the parent's
`- `, `? ` or `: ` when it has no properties (`- - a`, `- k: v`), else on the next line at its indentation.
Keys are implicit when they can be (one line, at most 1000 bytes with escapes and properties, not a block scalar), else `? `;
collection keys always use `? `. The first misuse (a node outside a document, a mapping ending after a
key, an invalid anchor name or UTF-8) is recorded and Finish returns it.

Scalar styles (`Choose`):

- **Plain** when the text reads back as itself (`CanBePlain`: no leading indicator, no `: ` or ` #`, no
  tabs or line breaks, no flow indicators in flow, not a document marker).
- **Not Auto-plain** when a Core or YAML 1.1 reader would retype it (`IsRetyped`: `yes`, `0123`, `1_000`,
  `1:20`, dates, `<<`, `=`).
- **Literal** for several lines of safe text without trailing blanks.
- **Quotes** otherwise: single or double (`YamlWriteOptions.Quotes`). Double quotes escape every
  non-printable character and NEL/LS/PS.

Two rules are for other parsers, not the grammar. A root whose block scalar would need an indentation
indicator is double-quoted (PyYAML, libyaml, libfyaml and eemeli/yaml count it from another column), and
`?x` and `:x` are quoted in flow collections (PyYAML reads `[?x]` as a key). A document that a `%YAML 1.1`
directive had read under YAML 1.1 is written with it: its plain `yes` and `010` mean something else
without.

A requested style falls back when it cannot hold the value. Block scalars write their chomping from
the value's final line breaks, an indentation indicator only when the first line starts with a space,
and folded text with one blank line per line break between lines that fold.

`YamlWriteOptions.Width` (0, never, by default) breaks a line that is too long after the scalar is
written (`Fold`, on the output's tail, so the default costs one comparison): greedily, at single spaces
between other characters, which plain, quoted and folded scalars read back as the space. Keys and flow
collections are never broken; nor is a plain line before an indicator character, which some readers
would take for one. Continuation lines go where a block scalar's content would (`ContentIndent`).

`YamlDocument.Write(output, options)` walks the tree (no recursion) through the writer, normalized:

- collections in block style;
- scalars that resolve to a non-string as they were written (a plain `0x1F` stays plain);
- strings with Auto;
- tags, anchors and aliases as read.

YamlTester's `-emit` feeds the reader's events straight to the writer with their styles. The suite's
`emit`, `canonical` and `parse-out` modes and the corpus round trips read the output back
(`tests/tools/yaml-events-normalize.py` compares the events up to what the writer may change).

### PreserveStyle

A document read with `YamlReadConfig.PreserveStyle` keeps its UTF-8 source and, per node, a
`YamlNodeSpan`:

- its range: from its properties to after its last character (EventRecord's mStart/mEnd, set by the
  reader for every event: two stores);
- where its token starts;
- the indicator it follows (`-`, `?` or `:`), found while the node is read, by a scan on from where the
  source is accounted for. The text is never searched for one later: a value may end in ` ?`;
- what it was read as (Empty, Block, Kept, Flow, Collection), which a change of the node leaves alone;
- what changed: Changed, ChildrenChanged, SubtreeChanged, PropertiesChanged, TagChanged, KeysChanged.

Mutations mark nodes, and the dirty bits propagate to the root. `WritePreserving` copies the source and
splices in, sorted by position:

- **A changed node** is written anew in its range by the writer's fragment mode (`StartFragment`: the
  column, the parent's indentation, whether a block collection may start on the current line, flow, a
  flow sequence's item), in its old style when it still fits (`WriteNode` with keepStyles). It stays on
  its line when comments are between it and its indicator (`AfterIndicator`).
- **A changed anchor or tag** alone (`ReplaceProperties`) is written in the place of the old ones, so a
  collection keeps its text. New ones go right before a scalar or a flow collection, after the
  indicator of a block collection on lines of its own (`a: &x`), or on a line before one that starts on
  its parent's line (`- &x`) or is the root. Tags are verbatim in a document whose `%TAG` directives
  give `!` or `!!` another prefix.
- **Added entries** go after the read entry before them, with its column (`- ` or `key: `), or before the
  first read one.
- **Removed entries** leave out their lines, with the own-line comments right above them (recorded at
  removal, while their neighbors are known). A flow entry goes with its comma. When the first entries of a
  collection on its parent's line go (`- a: 1`), the next one moves up to it, with the comments above it.
- **Entries that duplicate keys dropped** (LastWins, FirstWins) are still in the source. Their ranges are
  recorded too, and left out once the entries or keys of their mapping change, or an anchor goes: a
  removed key would have its dropped value again.
- **Comments set** replace the source's. An entry that ends where the one around it does shares its
  comment (`LastEntryIn`), and one that ends in a block scalar has it on the scalar's first line.

Ties at one position are ordered by a rank: a collection's own properties, then additions after the entry
before (deeper collections first), then comments, then the next entry's edits; and a key before a value
written after it.

**After a block scalar** (`SettleBlockEnds`, a last pass over the output when one was written, or an entry
after one was removed), what follows it would be its text. A comment on its last line goes to its first,
blank lines lose their spaces (and go when it keeps them, `|+`), a deeper comment is indented as the
entry is.

Edits take time in proportion to what they touch: a mapping's values carry a flag (a key is not counted
from the first), the last line found is remembered (`LineStartOf`, for documents of one line), and read
nodes are in document order by their ID.

A YamlStream's documents tile its source (each to where the next starts: after `...`), so a stream
written unchanged is its source byte for byte. That includes BOMs, CRLF, comments, blank lines,
indentation and flow layout. A document that no longer has its part (`CreateRoot`) is written normalized
in its place, with `---` and `...` where its neighbors need them.

The hard part is where nodes end, since empty nodes have no text: the reader reports them at the next
token, possibly lines later. `SubtreeEnd` gives each node's logical end:

- an empty value right after its `:` (or its key when there is none);
- an empty item after its `-`;
- an empty key after its `?`;
- an empty node with properties after them;
- a block collection where its last read child ends;
- a keep-chomped block scalar after its trailing blank lines.

A node's end is settled before its children are removed (`SettleEnd`).

`test-yaml-edits.sh` drives this with `YamlTester -mutate SEED FILE`: random edits (set in every style, add,
insert, remove, change kind and collection style, rename, anchors, tags, aliases, comments; duplicate keys
kept or dropped), written, read back and compared with the edited document. It runs on every valid suite
case and a corpus sample. The cases it found are why `SubtreeEnd`, the ranks and the flow-pair rule
(`[a: b]` holds one entry: written as `{...}` when entries are added) look the way they do. It also found
a reader bug, a quote inside a plain scalar in a flow key (`{ it's: a }: b`, E167). The same edits on
mutated inputs (an audit's fuzzer, 2026-12: about 30 million runs, not in the repository) found the rarer
cases: explicit keys without a `:`, empty keys, `---` in a flow collection, comments in scalars' text.
`YamlEditTests` has one of each kind.

### Mutation

`YamlNode` setters:

- `SetString` keeps the node's quotes, or picks plain when that stays a string;
- `SetInt`, `SetDouble` (`1.0`, `1.0e+21`: floats under Core and 1.1), `SetBool`, `SetNull`;
- `SetScalar` (text and style as given), `SetMapping`, `SetSequence`;
- `SetAlias` (giving the target an `idNNN` anchor when it has none, or one that another node between them
  has too). The target must come before the node or be around it; anything else is refused. Aliases of
  the node itself refer to the target then;
- `SetAnchor`: the node's aliases take the new name; without one the first of them becomes a copy. A name
  that would make an alias refer to another node is refused;
- `SetTag`, `SetCollectionStyle`.

Structure:

- `Add()` and `Add(key)`; `Set(key)` and `RemoveKey` for the mapping's own entries (one that it merges is
  another mapping's: `Set` adds an entry that overrides it);
- `InsertBefore`/`InsertAfter` (items, or entries by key);
- `Remove`, `RemoveKey`, `Rename`;
- `KeyNode`, `ValueNode`;
- `YamlDocument.CreateRoot`.

New nodes are empty (null) until set. Removed nodes stay in the table, marked; handles carry the
document's generation, so a read or Clear invalidates them. A removal that takes an anchored node
(an edit, or a duplicate key's dropped entry) runs `ReviveAliases`: a preorder walk in which the first
alias to a removed node becomes a copy of it (the alias node's ID kept, its anchor carried, aliases
inside the copy retargeted) and later aliases refer to the copy, so the output reads back with the same
data. A node inside it that was copied already becomes an alias of that copy, so nothing is copied twice,
and `MaxNodes` counts the copies of a read. Comments (PreserveStyle only):
`TryGetCommentBefore`/`SetCommentBefore` for the own-line comments above an entry, and
`TryGetComment`/`SetComment` for the comment at the end of the line where it ends.

## 6. Typed mapping

`[YamlObject]` is the first production format on FormatCore's `Planner<TFormat>`; the siblings keep
their own planners. `YamlMapping : IMappingFormat` gives the planner YAML's parts:

- the levels and the field attributes (`[YamlName]`, `[YamlAlias]`, `[YamlIgnore]`, `[YamlRequired]`,
  `[YamlUseConverter]`);
- converters registered with `[YamlConverter]`;
- one place for key names, so collisions are build errors;
- `Nullable` only of value types.

`YamlSerializerCodeGen` emits `YamlRead(YamlNode, ITypedAllocator)` and `YamlWrite(YamlWriter)`. The
signatures are emitted in ApplyToType and the bodies in the mixin stage, through `MappingDriver`, as the
toy format does. Their shapes:

- **YamlRead** is one pass over the mapping's entries with a `switch` on the key (no lookup per field).
  A `_seen` flag per required field gives MissingValue after the pass; Strict sends unknown keys to
  UnknownKey. Values go through `YamlBind`.
- **YamlRead's calls** return a bool and keep the error in the document (`YamlBind.Generated.bf`), and one
  way out ends the object and adds its part of the path. A `Result<T, YamlParseError>` per field, each
  with its message buffer, took 9 to 14 KB of stack per object; it is under 1 KB now.
- **YamlWrite** writes events, `null` for nulls (OmitNulls leaves those fields out). A value that would not
  read back (an enum value without a case, a YamlTimestamp never set) is an InvalidValue error.
- **YamlRelease**, for structs, deletes what a read made in one (a struct has no destructor). Reads call it
  for the List items, Dictionary values and `T?` they replace, and when an item fails.

Reading goes through a YamlDocument, not events, so the document's rules hold:

- the schema resolves scalars (a bool field takes `yes` only under YAML 1.1);
- duplicate keys are rejected;
- the limits apply;
- every error has a line and column, plus the path from `ParseError.PrependPath` (`/servers/1/port`), and
  names the document's `SourceName`, a copy it keeps (`YamlDocument.WithSource`, which JSON output's errors
  go through too).

Values:

- **A String field** takes the scalar's text as written (`NO`, `1.10`, `yes` stay text), except a null
  (empty, `~`, `null`), which leaves it null.
- **Aliases are copied** (plan §9 Q6), since FormatCore's ownership has one owner per object.
  `YamlBind.Resolve` charges each copy's nodes to the document's alias budget (MaxAliasExpansion,
  counted per typed read) and reports an alias inside its own target as CyclicAlias.
- **YAML 1.1 types** are the format's scalars (`IMappingFormat.FormatScalar`): a `YamlTimestamp` takes a
  `!!timestamp` or a string in its form (Core leaves `2001-12-14` a string) and is written plain; a
  `YamlBinary` (a `List<uint8>`, so the planner does not take it for a container) takes `!!binary` or
  an untagged base64 string and is written `!!binary`; Lists and Dictionaries own their YamlBinary
  items (FormatCore 0.1.4's `NeedsDelete`). A plain `List<uint8>` stays a sequence of integers.
- **Polymorphism**, JsonBeef's model: a class with a `Discriminator` (or a base with one) is
  `IsPolymorphic` for the planner, so a field of it may be abstract. Its read looks up the name
  (`YamlBind.TypeNameOf`: the discriminator key's value through merges and aliases, or with `"!"` the
  mapping's local tag) and an `if` chain over the visible concrete `[YamlObject]` subclasses
  (`SubTypes`, through FormatCore's `Registry` in the mixin stage) creates the class it names; no name
  reads the base when it is concrete. A tree has the whole mapping, so the key may be anywhere. Each
  class's own read checks the name it is given (`CheckTypeName`, `CheckTag`); writing puts the key first,
  or the tag on the mapping. Tags are YAML's own way to name a type (`!circle {r: 2}`, as SnakeYAML and
  PyYAML do with their global tags), so both are offered.

`YamlSerializer` is the API: `Read` (text, node, struct or class), `ReadAll` (every document of a stream
into a list: the benchmark's Deployments), `ReadFile`, `Write`, `WriteFile`.

The build-time checks are FormatCore's codegen fixtures in `tests/codegen` (`test-codegen.sh`,
vendored): positive controls, the converter registered beside a second project (`Other`), and the
errors (unsupported, duplicate and colliding names, bad dictionary keys, two converters, abstract
fields, Nullable of a class, control characters; polymorphism with no subclass, two subclasses of one
name, a field named like the discriminator), and polymorphism beside `Other`.

## 7. Extras

### Merge keys

With `YamlReadConfig.MergeKeys` (on by default, plan §9 Q1), the builder flags a mapping whose key is
a plain `<<` (untagged or `!!merge`). One length test per node keeps that check cheap. When a flagged
mapping ends, its merge values are checked: a mapping, an alias of one, or a sequence of them, else
InvalidValue.

The document keeps `<<` as written: `Entries`, `Count`, writing and PreserveStyle see it.
`MergedEntries` gives the effective entries, which lookups (`node["key"]`), `WriteJson` (a pool of
entries per open merged mapping) and typed reads (`YamlBind.Entries`) use:

- the mapping's own entries in order, each `<<` replaced by the entries it brings;
- explicit keys win wherever they are; among merged ones, earlier sources win;
- keys compare as values (as the duplicate check does);
- nested merges apply, however many (the mappings being merged are on a list, not the stack);
- a mapping that merges itself is CyclicAlias.

Every entry and mapping it goes through counts against the alias budget, the ones that are overridden
too: a mapping that merges two that merge two each... has few entries and takes 2^depth steps to find. A
lookup that would take more finds nothing; JSON output and typed reads say ResourceLimitExceeded.

### Lenient mode

`YamlReadConfig.Lenient` accepts, with an `UnderIndentedFlow` or `UnderIndentedQuoted` warning per line,
lines of a flow collection or a quoted scalar inside a block collection that are indented less than
they must be or with a tab (`args: [\n  "--x"\n]`, `k: [a,\nb]`, `k: "a\nb"`): there indentation
decides nothing, and libyaml and PyYAML read them. The set comes from running PyYAML (with and without
libyaml) over the suite's error cases; the rest of what they accept stays strict (status.md L1).

### YAML 1.1 types

`!!timestamp` and `!!binary` resolve to their own types (`YamlValueType.Timestamp`, `Binary`) when
valid, else Invalid. Timestamps are also resolved implicitly under `YamlSchema.Yaml11`. Their
accessors are `YamlNode.TryGetTimestamp` (`YamlTimestamp`: date, time, fraction, zone) and
`TryGetBinary`. Collections with a standard tag are checked for their shape when they end:

- `!!map` must be a mapping and `!!seq` a sequence;
- `!!set` must be a mapping with null values;
- `!!omap` and `!!pairs` must be sequences of one-pair mappings, `!!omap`'s keys distinct.

JSON output writes timestamps and binary data as their text. No tag ever selects a Beef type.
