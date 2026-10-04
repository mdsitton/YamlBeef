# YAML 1.2 implementer's reference

A checklist of the exact rules, the implementation-defined points and the edge cases that trip YAML
implementations, compiled from the documents themselves (fetched 2026-10-03):

- **YAML 1.2.2** (revision 2021-10-01, <https://yaml.org/spec/1.2.2/>). Production numbers `[1]`..`[211]`
  and section numbers `§x.y` point into it unless marked otherwise. 1.2.2 changed no production names or
  numbers relative to 1.2.0/1.2.1; it is an errata and wording release.
- **YAML 1.2 changes list** (<https://yaml.org/spec/1.2.2/ext/changes/>), cited as `changes`, and
  **YAML 1.2.0** (2009) §1.3 "Relation to JSON" for what 1.2.2 dropped.
- **YAML 1.1** (2005-01-18, <https://yaml.org/spec/1.1/>), cited as `1.1 [n]`/`1.1 §x`, and the 1.1
  **type repository** (<https://yaml.org/type/>: `bool`, `int`, `float`, `null`, `timestamp`, `merge`,
  `value`, `set`, `omap`, `pairs`, `binary`), cited as `type/bool` etc.
- The **yaml-test-suite** (<https://github.com/yaml/yaml-test-suite>, the `src/` cases at `da267a5c`,
  2025-12-25; YamlBeef pins its own copy under `tests/suites/`), cited by its four-character IDs
  (`2SXE`, `DK95/3` = sub-case 3). The suite is the de facto conformance test; its event notation is used
  below.
- Library behavior: PyYAML 6.0.3 was run locally (marked **checked**); everything else is from the
  libraries' documentation and changelogs and is marked as such where it matters.

"section N" means a section of this document. **error** = the input must be rejected with a located
error; **OK** = accepted with the stated result; **policy** = implementation-defined, the choice is
YamlBeef's (recommendations are marked **Recommend**). Productions are parameterized: `n` is the
current indentation (may be −1 for the document node), `c` the context (section 4), `t` the chomping
(section 7.5).

**Event notation** (yaml-test-suite `tree`): `+STR`/`-STR` stream, `+DOC ---`/`-DOC ...` (marker shown
only when explicit), `+MAP`/`+SEQ` (`{}`/`[]` appended for flow style), `=VAL` scalar with style prefix
`:` plain, `'` single, `"` double, `|` literal, `>` folded, `=ALI *name`; properties appear as `&anchor`
and `<tag>` before the value. Inside values `\n`, `\t`, `\\` are escapes and `␣` is a significant space.
In inputs `↵` or `\n` is a line break, `→` a tab, `␣` a space where it matters, `∎` end of input without
a final line break.

## 1. Characters and encoding (§5.1, §5.2, §5.4 – §5.6)

```
[1]  c-printable ::= x09 | x0A | x0D | [x20-x7E] | x85 | [xA0-xD7FF] | [xE000-xFFFD] | [x010000-x10FFFF]
[2]  nb-json     ::= x09 | [x20-x10FFFF]
[3]  c-byte-order-mark ::= xFEFF
[24] b-line-feed ::= x0A          [25] b-carriage-return ::= x0D       [26] b-char ::= x0A | x0D
[27] nb-char     ::= c-printable - b-char - c-byte-order-mark
[28] b-break     ::= ( x0D x0A ) | x0D | x0A
[31] s-space ::= x20   [32] s-tab ::= x09   [33] s-white ::= s-space | s-tab   [34] ns-char ::= nb-char - s-white
[35] ns-dec-digit [0-9]   [36] ns-hex-digit [0-9A-Fa-f]   [37] ns-ascii-letter   [38] ns-word-char ::= [0-9A-Za-z-]
[39] ns-uri-char ::= '%' hex hex | ns-word-char | # ; / ? : @ & = + $ , _ . ! ~ * ' ( ) [ ]
[40] ns-tag-char ::= ns-uri-char - '!' - c-flow-indicator
```

- **The printable set** excludes C0 controls except TAB/LF/CR, DEL `x7F`, C1 controls except NEL `x85`,
  surrogates, `xFFFE`, `xFFFF` (§5.1). Outside quoted scalars **any** non-printable character is an
  error, including raw form feed `x0C`, vertical tab, NUL, ESC and DEL. **Inside quoted scalars** the set
  widens to `nb-json` [2]: every non-C0 character, so a raw DEL, a raw C1 control or a raw U+FEFF is
  legal inside `"..."` and `'...'` (JSON compatibility) but not in plain or block scalars. A processor
  "must accept all characters in this printable subset" on input and "must only produce" printable
  characters on output, escaping the rest; it "should" also escape known non-printables (§5.1).
- **Line breaks are only LF, CR and CRLF** [24]–[28]. NEL `x85`, LS U+2028 and PS U+2029 are ordinary
  non-break content characters in 1.2 (they were line breaks in 1.1; a 1.2 processor reading a 1.1
  document "should" treat them as non-break characters "with an appropriate warning", §5.4). A lone CR
  is a line break. Inside scalar content every break is normalized to a single LF [29]; the original form
  is presentation (§5.4). Outside content any break ends a line [30].
- **White space is only space and tab** [31]–[33]. NBSP, ideographic space etc. are `ns-char`
  (content). Tabs are white space for separation but never indentation (section 4.2).
- **Encodings** (§5.2): a processor "must support the UTF-8 and UTF-16 character encodings" and, "for
  JSON compatibility, the UTF-32 encodings must also be supported". Detection, in order: `00 00 FE FF`
  UTF-32BE; `00 00 00 xx` UTF-32BE; `FF FE 00 00` UTF-32LE; `xx 00 00 00` UTF-32LE; `FE FF` UTF-16BE;
  `00 xx` UTF-16BE; `FF FE` UTF-16LE; `xx 00` UTF-16LE; `EF BB BF` UTF-8; default UTF-8. Without a BOM
  "the stream must begin with an ASCII character" so the null pattern works. All documents of a stream
  use one encoding. **Recommend**: detect per the table, transcode UTF-16/32 to UTF-8 once at the input
  boundary (FormatCore cursors stay UTF-8), keep positions in the transcoded text but report the encoding
  in diagnostics; invalid UTF-8 (overlong, surrogates, > U+10FFFF, truncation) and unpaired UTF-16
  surrogates are errors. Output UTF-8 without BOM ("recommended output encoding is UTF-8", §5.2).
- **BOM**: allowed at the start of the stream and **at the start of any document** (`l-document-prefix`
  [202], and `c-byte-order-mark` as a stream-level item in [211]), i.e. after `...` or before a `---`.
  A BOM inside a document's content is an error (§5.2, Example 5.2) — except inside quoted scalars, where
  it is content (`nb-json`), and should be escaped on output (`\uFEFF`).
- **Indicators** [4]–[23]: `-` `?` `:` `,` `[` `]` `{` `}` `#` `&` `*` `!` `|` `>` `'` `"` `%` and the
  reserved `@` and `` ` `` [21] (Example 5.10: a plain scalar may not start with them). Flow indicators
  [23] are `, [ ] { }`. Every indicator is excluded from the first character of a plain scalar except
  `-`, `?`, `:` followed by a "safe" non-space (section 7.1); `%` included: `a: %Y-%m` is an **error**.
- **Tag/URI characters** [39]–[40]: §5.6 says `%XX` escapes are kept as written — "the YAML processor
  must not expand such escaped characters. Tag characters must be preserved and compared exactly as
  presented" — but the yaml-test-suite decodes them, as libyaml does (6CK3: `!e!tag%21` is `...tag!`),
  and YamlBeef follows the suite. Shorthand suffixes cannot contain `!` or flow indicators [40]; verbatim
  tags can contain `,[]`.

## 2. The stream and documents (ch. 9, §6.8)

```
[82]  l-directive ::= '%' ( ns-yaml-directive | ns-tag-directive | ns-reserved-directive ) s-l-comments
[83]  ns-reserved-directive ::= ns-directive-name ( s-separate-in-line ns-directive-parameter )*
[86]  ns-yaml-directive ::= "YAML" s-separate-in-line ns-yaml-version      [87] ns-yaml-version ::= digit+ '.' digit+
[88]  ns-tag-directive ::= "TAG" s-separate-in-line c-tag-handle s-separate-in-line ns-tag-prefix
[89]  c-tag-handle ::= c-named-tag-handle | "!!" | '!'        [92] c-named-tag-handle ::= '!' ns-word-char+ '!'
[93]  ns-tag-prefix ::= c-ns-local-tag-prefix ('!' ns-uri-char*) | ns-global-tag-prefix (ns-tag-char ns-uri-char*)
[202] l-document-prefix ::= c-byte-order-mark? l-comment*
[203] c-directives-end ::= "---"      [204] c-document-end ::= "..."      [205] l-document-suffix ::= "..." s-l-comments
[206] c-forbidden ::= <start-of-line> ( "---" | "..." ) ( b-char | s-white | <end-of-input> )
[207] l-bare-document ::= s-l+block-node(-1,BLOCK-IN)   /* Excluding c-forbidden content */
[208] l-explicit-document ::= "---" ( l-bare-document | ( e-node s-l-comments ) )
[209] l-directive-document ::= l-directive+ l-explicit-document
[210] l-any-document ::= l-directive-document | l-explicit-document | l-bare-document
[211] l-yaml-stream ::= l-document-prefix* l-any-document?
                        ( ( l-document-suffix+ l-document-prefix* l-any-document? )
                          | c-byte-order-mark | l-comment | l-explicit-document )*
```

- **A stream holds zero or more documents** (§9.2). Empty input, only comments, only `...` lines: zero
  documents. Documents are **completely independent** (§9.1): directives, tag handles and anchors do not
  carry over. (1.1 §9.2: a document with no directives inherited the previous document's; dropped in
  1.2, changes.)
- **Three document forms**: *bare* (no marker; its first non-comment line may not start with `%`, §9.1.3);
  *explicit* (`---`, may be completely empty → null scalar `e-node`); *directives* (one or more
  directives, then `---`). Directives require the `---`: `%YAML 1.2` alone, or followed by `...`, is an
  error (`9MMA`, `B63P`).
- **Separation**: "If a document is not terminated by a document end marker line, then the following
  document must begin with a directives end marker line" (§9.2). So `a\n---\nb` is two documents;
  `---\na\n...\nb` is two (the second bare, `7Z25`); a directive after a document needs `...` first
  (`9HCY`, `EB22`, `RHX7`: error). Without `...`, a line starting with `%` mid-document is content
  (`XLQ9`: `---\nscalar\n%YAML 1.2` is the plain scalar `scalar %YAML 1.2`).
- **Markers** are `---`/`...` at column 0 followed by white space, a break or end of input [206].
  `---word` is content (`82AN`); `--- a` puts a node on the marker line. **c-forbidden** excludes these
  lines from all bare-document content, including inside multi-line quoted scalars (`5TRB`, `RXY3`,
  `9MQT/1`: error) and flow collections (`N782`: error); `...x` is content (`9MQT/0`). After `...`
  only a comment may follow on the line (`3HFZ`: `... invalid` is an error).
- **What may sit on the `---` line**: a scalar, a flow collection, properties, a block scalar header,
  a comment. Not a block mapping or sequence (`--- a: b` and `--- &x a: b` are errors, `9KBC`, `CXX2`),
  but properties of one may (`--- &a\n- x`, `--- !!map\n? a`, `FTA2`, `35KP`).
- **`%YAML`** (§6.8.1): accept `1.2` and absent; accept `1.1` (process "as if they were version 1.2,
  giving a warning on points of incompatibility"); `1.3`+ (same major, higher minor) → process with a
  warning (`BEC7`); `2.0` → "should be rejected". Repeated `%YAML` in one document → error even if equal
  (Example 6.15, `SF5V`, `MUS6/1`). The version is `digit+ . digit+`; extra parameters are an error
  (`H7TQ`), a comment needs preceding white space (`MUS6/0` `%YAML 1.1#...` error). **Recommend**:
  `%YAML 1.1` switches the default schema to the 1.1 compatibility schema (section 10.5) when the schema
  is `Auto` — what ruamel.yaml and eemeli/yaml do — and is otherwise only a warning.
- **`%TAG`** (§6.8.2): repeated handle in one document → error (Example 6.17). Defaults: `!` → `!`,
  `!!` → `tag:yaml.org,2002:`; both may be overridden (`P76L`: `%TAG !! tag:example.com,2000:app/` makes
  `!!int` a different tag). A named handle `!e!` must be declared in the same document (`QLJ7`: error
  when used in a later document). A prefix starting with `!` makes local tags; otherwise it must be a URI
  prefix.
- **Reserved directives** (`%FOO bar baz`, `%YAM 1.1`, `%YAMLL 1.1`): ignored "with an appropriate
  warning" (§6.8, `2LFX`, `MUS6/5`). The test suite skips odd-but-grammatical variants (`ZYU8`:
  `%YAML1.1`, `%***`, `%YAML 1.1 1.2`, `%YAML 1.12345`) because 1.3 intends to forbid them.
  **Recommend**: accept with a warning, reject in strict mode.
- **End of stream**: the final line break may be omitted (`b-comment` includes `<end-of-input>` [76],
  "for JSON compatibility"); output "should" end with one (§6.6).

## 3. Processing model and information model (ch. 3)

- **Three models** (§3.1, §3.2): *representation graph* (nodes with tag and content; mappings
  unordered with unique keys; may share nodes and contain **cycles** — "a mapping could even contain
  itself as a key or a value", §3.2.1.1), *serialization tree* (adds key order and anchors/aliases,
  §3.2.2), *presentation stream* (adds styles, scalar formats, comments, directives, indentation,
  §3.2.3). Parsing yields the serialization tree (events); composing yields the graph; constructing
  yields native data. Construction "must be based only on" the representation: not on comments, key
  order, styles, anchor names, tag handles (§3.1.2). A style-preserving tool is an explicit exception the
  spec permits for presentation, not for construction.
- **What the event layer must carry**: stream/document start and end (explicit `---`/`...` flags for
  round trip), directives (version, tag handles), node start with anchor, tag (resolved through the
  handles, plus the shorthand as written), style (plain/single/double/literal/folded, block/flow), scalar
  value, alias name, and source span. **Plain vs non-plain must survive to tag resolution**: an untagged
  plain scalar has non-specific tag `?`, any other untagged scalar `!` (§3.3.2, §6.9.1) — `12` is an
  int, `"12"` a string. An explicit `!` tag is not the same as no tag: `! 12` resolves to `!!str`
  (`S4JQ`, `8MK2`). There is no syntax for `?` (§6.9.1).
- **Anchors** (§3.2.2.2): an alias "refers to the most recent event in the serialization having the
  specified anchor"; anchors need not be unique (re-definition overrides, Example 7.1/`3GZX`) and need
  not be used; they are serialization details discarded by composing.
- **Equality** (§3.2.1.3): same tag and same canonical form for scalars (`0o13` and `0xB` are equal
  `!!int`s), recursive for collections; tags compare character by character; equality of a node that
  contains itself is implementation-defined.
- **Loading failure points** (§3.3): ill-formed stream; unidentified alias; unresolved tag; unrecognized
  tag; invalid content for the tag; non-unique keys; unavailable native type. A "partial representation"
  (unresolved tags, no canonical forms) is allowed; a complete one is needed to construct native data.
  Section 11 maps these to YamlBeef errors.

## 4. Structure: indentation, separation, contexts (ch. 4, ch. 6)

### 4.1 The contexts (§4.2)

| `c` | Where | What it changes |
|---|---|---|
| `BLOCK-OUT` | the value of a block mapping entry and both parts of an explicit (`?`/`:`) entry | a nested block sequence may sit at the **same** indentation as its parent key (`seq-space(n,BLOCK-OUT) ::= l+block-sequence(n-1)` [201], `AZ63`) |
| `BLOCK-IN` | the document node (`n = -1`) and block sequence entries | nested sequences must be indented further; compact forms allowed after `-` |
| `BLOCK-KEY` | implicit key of a block mapping | single line, ≤ 1024 characters, in-line separation only [80]; plain uses the "out" safe set (flow indicators allowed: `a[b]: c`, `bla]keks: foo` `AZW3`); quoted keys one line (`7LBH`, `D49Q`) |
| `FLOW-OUT` | a flow node directly in block context ([197]) | plain may contain `, [ ] { }` (`a: x,y` is one string); multi-line scalars allowed |
| `FLOW-IN` | inside `[...]`/`{...}` | plain excludes `, [ ] { }` [129]; multi-line allowed; `:` followed by a flow indicator separates (`{a:,}`) |
| `FLOW-KEY` | implicit key inside a flow collection, and any flow collection that is itself an implicit key | single line, in-line separation only (`C2SP` `[23\n]: 42` error); plain excludes flow indicators |

`in-flow(c)` [136] maps `FLOW-OUT`/`FLOW-IN` to `FLOW-IN` and `BLOCK-KEY`/`FLOW-KEY` to `FLOW-KEY`.

### 4.2 Indentation and tabs (§6.1 – §6.3)

```
[63] s-indent(n) ::= s-space × n            (spaces only)
[66] s-separate-in-line ::= s-white+ | <start-of-line>
[67] s-line-prefix(n,BLOCK-*) ::= s-indent(n)          s-line-prefix(n,FLOW-*) ::= s-indent(n) s-separate-in-line?
[70] l-empty(n,c) ::= ( s-line-prefix(n,c) | s-indent-less-than(n) ) b-as-line-feed
[80] s-separate(n,BLOCK-*|FLOW-OUT|FLOW-IN) ::= s-separate-lines(n)    s-separate(n,*-KEY) ::= s-separate-in-line
[81] s-separate-lines(n) ::= ( s-l-comments s-flow-line-prefix(n) ) | s-separate-in-line
```

- **Indentation is spaces only**: "tab characters must not be used in indentation" (§6.1). "Each node
  must be indented further than its parent node. All sibling nodes must use the exact same indentation
  level", though each sibling's content may be indented independently. The amount is presentation.
- **Tabs are legal as separation** (§6.2): after `:` (`- foo:→ bar`, `6BCT`), after `-` or `?` *before a
  scalar* (`-→-1` is `["-1"]`, `Y79Y/10`; `? a\n: -→b`, `A2M4`), before comments (`c: d→#X`, `DC7X`),
  trailing on lines, inside flow line prefixes after the required spaces (`foo:\n ␣→bar` is
  `{foo: bar}`, `DK95/0`; `x:\n - x\n  →x` is `{x: ["x x"]}`, `UV7Q`), and at the start of a top-level
  flow collection (`→[\n→]` is `[]`, `6CA3`; `→{}`, `Q5MG`). A whitespace-only line containing tabs is
  an empty/comment line (`DK95/3`, `DK95/4`).
- **Tabs are an error** where they would be indentation: the start of a block collection line
  (`4EJS`, `DK95/6`); between `-`/`?`/`:` and a **compact** nested block collection, because the
  indicator and the following spaces count as the nested collection's indentation [185] (`-→-`,
  `- →-`, `?→-`, `?→key:`, `:→-` all error, `Y79Y/4..9`); as the only "indentation" of a flow scalar
  continuation line (`foo: "bar\n→→baz"` error, `DK95/1`; `"bar\n  →baz"` is `bar baz`, `DK95/2`); a tab
  line inside a block scalar whose content indent is ≥ 1 (`foo: |\n→\nbar: 1` error, `Y79Y/0`;
  `foo: |\n ␣→\nbar: 1` is `{foo: "\t\n", bar: 1}`, `Y79Y/1`).
- **Flow content inside a block parent is indented too**: every line of a flow node nested at indent `n`
  needs at least `n+1` spaces ([197] `s-separate(n+1,FLOW-OUT)`), so `flow: [a,\nb,\nc]` is an error
  (`9C9N`) and `k: {\nk\n:\nv\n}` is an error while the same with one leading space is OK (`VJP3`).
  Multi-line quoted values likewise (`quoted: "a\nb\nc"` error, `QB6E`). At the top level (`n = -1`)
  column 0 is fine (`ZK9H`, `M7NX`). **Policy**: a closing `]`/`}` at the parent's column
  (`args: [\n  "--x"\n]`, common in hand-written configs) is an error by the grammar but accepted by
  libyaml/PyYAML (**checked**: `k: [\n  a\n]` loads); **Recommend** reject in strict mode, accept with
  a warning in a `Lenient` option.

### 4.3 Comments (§6.6)

```
[75] c-nb-comment-text ::= '#' nb-char*      [76] b-comment ::= b-non-content | <end-of-input>
[77] s-b-comment ::= ( s-separate-in-line c-nb-comment-text? )? b-comment
[78] l-comment ::= s-separate-in-line c-nb-comment-text? b-comment
[79] s-l-comments ::= ( s-b-comment | <start-of-line> ) l-comment*
```

- "Comments must be separated from other tokens by white space characters" (§6.6): `a: b#c` is the
  scalar `b#c`; `key: "value"# x` (`SU5Z`), `[a]#x` (`9JBA`), `[a,#x` (`CVW2`), `|# x` (`X4QW`) are
  errors. `#` inside a plain scalar is content unless preceded by white space [130].
- **Where allowed**: on their own line at any indentation ("independent of the indentation level"),
  after any token that may end a line, between a key and its block value (`key:  # c\n  value`, `5NYZ`,
  `P94K`), between `?` key and `:` value (`X8DW`), inside flow collections wherever `s-separate-lines`
  is allowed (`7TMG`, `K3WX`), after `---`, `...` and directives.
- **Not allowed**: inside scalars (a `#` line inside a block scalar at or past the content indent is
  content, `DK3J`, `4QFQ`), inside implicit keys (in-line separation only), and **between the lines of a
  multi-line plain scalar**: a comment ends the scalar, so `key: word1\n# x\n  word2` (`8XDJ`) and
  `word1  # c\nword2` (`BS4K`) are errors, as is a trailing comment followed by more text
  (`BF9H`).
- A **block scalar header comment** cannot be followed by comment lines: the next lines belong to the
  scalar (§8.1.1, "the only case where a comment must not be followed by additional comment lines").
  **Trailing comments after a block scalar**: the first must be less indented than the content [169]
  (the only indentation constraint on comment lines).
- A line of only white space outside scalars is a comment line (§6.6). Comments are not attached to
  nodes in the spec (§3.2.3.3); any attachment is the round-trip layer's heuristic (section 13).

## 5. Block collections (§8.2)

```
[183] l+block-sequence(n) ::= ( s-indent(n+1+m) c-l-block-seq-entry(n+1+m) )+
[184] c-l-block-seq-entry(n) ::= '-' [ lookahead ≠ ns-char ] s-l+block-indented(n,BLOCK-IN)
[185] s-l+block-indented(n,c) ::= ( s-indent(m) ( ns-l-compact-sequence(n+1+m) | ns-l-compact-mapping(n+1+m) ) )
                                  | s-l+block-node(n,c) | ( e-node s-l-comments )
[187] l+block-mapping(n) ::= ( s-indent(n+1+m) ns-l-block-map-entry(n+1+m) )+
[189] c-l-block-map-explicit-entry(n) ::= c-l-block-map-explicit-key(n) ( l-block-map-explicit-value(n) | e-node )
[190] c-l-block-map-explicit-key(n) ::= '?' s-l+block-indented(n,BLOCK-OUT)
[191] l-block-map-explicit-value(n) ::= s-indent(n) ':' s-l+block-indented(n,BLOCK-OUT)
[192] ns-l-block-map-implicit-entry(n) ::= ( ns-s-block-map-implicit-key | e-node ) c-l-block-map-implicit-value(n)
[193] ns-s-block-map-implicit-key ::= c-s-implicit-json-key(BLOCK-KEY) | ns-s-implicit-yaml-key(BLOCK-KEY)
[194] c-l-block-map-implicit-value(n) ::= ':' ( s-l+block-node(n,BLOCK-OUT) | ( e-node s-l-comments ) )
[196] s-l+block-node(n,c) ::= s-l+block-in-block(n,c) | s-l+flow-in-block(n)
[199] s-l+block-scalar(n,c) ::= s-separate(n+1,c) ( c-ns-properties(n+1,c) s-separate(n+1,c) )? ( c-l+literal(n) | c-l+folded(n) )
[200] s-l+block-collection(n,c) ::= ( s-separate(n+1,c) c-ns-properties(n+1,c) )? s-l-comments ( seq-space(n,c) | l+block-mapping(n) )
[201] seq-space(n,BLOCK-OUT) ::= l+block-sequence(n-1)     seq-space(n,BLOCK-IN) ::= l+block-sequence(n)
```

- **`-`, `?`, `:` need white space (or a break) after them** to be indicators: `-42`, `-foo: x`,
  `?foo: x`, `:foo: x` are plain scalars (`2EBW`, `FBC9`). An entry may be empty (`- # Empty`, `W42U`),
  a block node on following lines, or a compact nested collection on the same line (`- - a`, `- a: b`,
  `? a: b\n: c: d`, `V9D5`); compact collections **cannot carry properties** (§8.2.1, §8.2.2).
- **The `:` of a block mapping value always needs white space after it** — no adjacent values in block
  context, even after a quoted key (§8.2.2, unlike flow, section 6).
- **A block collection cannot start on the line of its parent key**: `key: - a` (`5U3A`) and
  `a: b: c` (`ZCZ6`), `a: 'b': c` (`ZL4Z`) are errors; the value of an implicit entry on the same line is
  a flow node or block scalar only. Properties of a block collection may sit on the key line or on their
  own more-indented line (`top1: &node1\n  &k1 key1: one`, `U3XV`: `&node1` on the map, `&k1` on the key;
  `seq:\n &anchor\n- a`, `SKE5`; `key: &anchor\n !!map\n  a: b`, `BU8L`) but not at the parent's
  indentation (`seq:\n&anchor\n- a`, `G9HC`; `key: &x\n!!map`, `H7J7`: errors) and never two anchors on
  one scalar (`top2: &node2\n  &v2 val2`, `4JVG`: error). `&anchor - entry` is an error (`SY6V`).
- **Implicit keys** [154]/[155]: "restricted to a single line" and "the `:` indicator must appear at most
  1024 Unicode characters beyond the start of the key" (§7.4.2, §8.2.2) — counted in code points,
  properties and trailing separation included. In 1.2 the limit applies to block mapping keys and to
  single-pair entries of flow sequences, **not** to keys inside `{...}` (changes: "maximum key length of
  1024 characters has been removed for flow mapping keys"; 1.1 applied it everywhere). A multi-line plain
  or quoted implicit key is an error (`G7JE`, `7LBH`, `D49Q`, `JKF3`). Implicit keys may be any flow node:
  quoted, alias (`*a : x`, `E76Z`), flow collection (`[flow]: block`, `LX3P`; `&key [a, b]: value`,
  `6BFJ`), empty (`: a`, `2JQS`, `S3PD`).
- **Explicit keys** `? ` allow any node as key, including block collections and multi-line scalars
  (`? - a\n  - b\n: - c`, `M5DY`; `?\n- a\n:\n- c`, `6PBE`, zero-indented sequences in BLOCK-OUT), and
  a missing value (`? a\n? b\nc:`, `7W2P`: all null). Explicit and implicit entries mix freely
  (`GH63`, `RR7F`). Multi-line plain keys are fine after `?` (`? a\n  true\n: null\n  d`, `JTV5`:
  `{"a true": "null d"}`).
- **Where the block ends**: a line less indented than the collection ends it; a line at the same
  indentation that is not an entry is an error (`foo:\n  bar\ninvalid`, `236B`; `- a\n- b\ninvalid`,
  `TD5N`; `top2` without colon, `7MNF`), as is a line between sibling indentations (`DMG6`, `4HVU`,
  `ZVH3`, `EW3V`, `N4JP`, `U44R`). `- single multiline\n - sequence entry` is one plain scalar
  `single multiline - sequence entry` (`AB8U`): a more-indented `- ` line continues a plain scalar.
- **Mapping entries are not keyed by line starts**: `x: { y: z }in: valid` (`62EZ`) and
  `- { y: z }- invalid` (`P2EQ`) are errors.

## 6. Flow collections and flow nodes (§7.4, §7.5, §7.1, §7.2)

```
[137] c-flow-sequence(n,c) ::= '[' s-separate(n,c)? in-flow(n,c)? ']'
[138] ns-s-flow-seq-entries(n,c) ::= ns-flow-seq-entry(n,c) s-separate(n,c)? ( ',' s-separate(n,c)? ns-s-flow-seq-entries(n,c)? )?
[139] ns-flow-seq-entry(n,c) ::= ns-flow-pair(n,c) | ns-flow-node(n,c)
[140] c-flow-mapping(n,c) ::= '{' s-separate(n,c)? ns-s-flow-map-entries(n,in-flow(c))? '}'
[142] ns-flow-map-entry(n,c) ::= ( '?' s-separate(n,c) ns-flow-map-explicit-entry(n,c) ) | ns-flow-map-implicit-entry(n,c)
[144] ns-flow-map-implicit-entry(n,c) ::= ns-flow-map-yaml-key-entry | c-ns-flow-map-empty-key-entry | c-ns-flow-map-json-key-entry
[147] c-ns-flow-map-separate-value(n,c) ::= ':' [ lookahead ≠ ns-plain-safe(c) ] ( ( s-separate(n,c) ns-flow-node(n,c) ) | e-node )
[149] c-ns-flow-map-adjacent-value(n,c) ::= ':' ( ( s-separate(n,c)? ns-flow-node(n,c) ) | e-node )
[150] ns-flow-pair(n,c) ::= ( '?' s-separate(n,c) ns-flow-map-explicit-entry(n,c) ) | ns-flow-pair-entry(n,c)
[152] ns-flow-pair-yaml-key-entry ::= ns-s-implicit-yaml-key(FLOW-KEY) c-ns-flow-map-separate-value(n,c)
[153] c-ns-flow-pair-json-key-entry ::= c-s-implicit-json-key(FLOW-KEY) c-ns-flow-map-adjacent-value(n,c)
[157] c-flow-json-content ::= c-flow-sequence | c-flow-mapping | c-single-quoted | c-double-quoted
[161] ns-flow-node(n,c) ::= c-ns-alias-node | ns-flow-content(n,c) | ( c-ns-properties(n,c) ( ( s-separate(n,c) ns-flow-content(n,c) ) | e-scalar ) )
```

- **Commas**: one between entries; **one trailing comma** allowed (`[a, b, ]`, `{a: 1, }`); a leading
  or doubled comma is an error (`[ , a]` `9MAG`, `[a, , ]` `CTN5`), as is a missing one
  (`{ foo: 1\n bar: 2 }` `T833`, `[ word1\n# c\n  word2 ]` `CML9`). Extra `]` (`4H7K`) and unterminated
  collections (`6JTT`) are errors.
- **The JSON-key rule** [148]/[149]: after a "JSON-like" key (quoted scalar or flow collection) the `:`
  may be adjacent to the value: `{"a":1}` = `{a: 1}`, `{ "key"::value }` has value `:value` (`5T43`),
  `[ {JSON: like}:adjacent ]` (`9MMW`). After a plain key, `:` is a separator only if **not** followed by
  a `ns-plain-safe(c)` character [147]: `{a:1}` is the single key `a:1` with a null value (**checked**
  in PyYAML too); `{a: :x}` has value `:x` (`58MP`); `{url: http://e.org}` (`UDM2`); `{omitted value:,}`
  → null value (`4ABK`). A writer must put a space after `:` (§7.4.2 "should separate").
- **Entries without `:`** in a flow mapping are keys with null values (`{a, b: c}`, `{ multi\n  line,
  a: b}` → key `multi line`, `8KB6`); explicit `?` allows a completely empty entry (`{ ? }`, `DFF7`;
  `{ ? foo :, : bar }` → `{foo: null, null: bar}`, `FRK4`); `{ ?foo: bar }` has key `?foo` (`652Z`).
- **Single-pair mappings inside flow sequences** (§7.4.2): `[a: b, c]` = `[{a: b}, c]` (`QF4Y`,
  `9MMW`); they cannot carry properties for the mapping; the key is an implicit key (one line, ≤ 1024,
  `:` on the same line: `[ key\n  : value ]` `DK4H` and `[ "key"\n  :value ]` `ZXT5` are errors) unless
  `?` is used (`[\n? foo\n bar : baz\n]` → `[{"foo bar": baz}]`, `CT4Q`). In a flow **mapping** the key
  may span lines and the `:` may start a later line (`{foo\n: bar}`, `{"foo"\n: "bar"}`, `4MUZ`;
  `{ "foo" # c\n  :bar }`, `K3WX`). Empty keys: `[ : empty key ]` (`CFD4`).
- **Plain scalars in flow** stop at `, [ ] { }` and at `: `/`:`+flow-indicator and ` #`; a lone `-` is not
  a plain scalar (`[-]` `YJV2`, `[-, -]` `G5U8`: errors) but `[:x]`, `[?x]`, `- :,` are (`HM87`,
  `S7BG`). Multi-line plain and quoted entries fold (`8UDB`). Flow collections nest freely
  (`4FJ6`: complex keys inside flow); block collections never nest in flow.
- **Completely empty nodes** are only valid "following some explicit indication for their existence"
  (§7.2): after `:`, `?`, `-`, `---`, or properties (`!!str`, `&a` alone → empty scalar, `FH7J`,
  `PW8X`, `WZ62`). Empty content is a plain empty scalar (non-specific `?`) and resolves to null in
  JSON/Core (to `""` when tagged `!!str` or `!`).
- **Aliases** [104] cannot have properties or content: `&b *a` is an error (`SR86`, `SU74`). The
  alias name runs to white space or a flow indicator, so `*a:` is the alias `a:` (`2SXE`) and a key alias
  needs a space: `*b : x` (`E76Z`).

## 7. Scalars (§6.5, §7.3, §8.1)

### 7.1 Plain style (§7.3.3)

```
[126] ns-plain-first(c) ::= ( ns-char - c-indicator ) | ( ( '?' | ':' | '-' ) [ lookahead = ns-plain-safe(c) ] )
[127] ns-plain-safe(FLOW-OUT|BLOCK-KEY) ::= ns-char          ns-plain-safe(FLOW-IN|FLOW-KEY) ::= ns-char - c-flow-indicator
[130] ns-plain-char(c) ::= ( ns-plain-safe(c) - ':' - '#' ) | ( [ lookbehind = ns-char ] '#' ) | ( ':' [ lookahead = ns-plain-safe(c) ] )
[132] nb-ns-plain-in-line(c) ::= ( s-white* ns-plain-char(c) )*        [133] ns-plain-one-line(c) ::= ns-plain-first(c) nb-ns-plain-in-line(c)
[134] s-ns-plain-next-line(n,c) ::= s-flow-folded(n) ns-plain-char(c) nb-ns-plain-in-line(c)
[135] ns-plain-multi-line(n,c) ::= ns-plain-one-line(c) s-ns-plain-next-line(n,c)*
```

- **Never empty, never leading or trailing white space** (trailing spaces/tabs are stripped as
  separation). First character: not an indicator, except `-`/`?`/`:` followed by a safe character
  (`-1`, `:x`, `?x`, `::vector`, `-foo`). `- `, `? `, `: ` start structure; `#`, `&`, `*`, `!`, `|`, `>`,
  `'`, `"`, `%`, `@`, `` ` ``, `[`, `]`, `{`, `}`, `,` cannot start a plain scalar (so `a: [b]c`,
  `a: @x`, `a: %x`, `a: !x` are not plain strings: the first three are errors, the last is a tag on an
  empty scalar).
- **Inside**: `: ` (colon + space/tab/break/end) and ` #` end the scalar; `:` followed by a safe
  character and `#` preceded by a non-space are content (`a:b`, `key ends with two colons::: value` →
  key `key ends with two colons::`, `8CWC`; `this is#not: a comment`, `2EBW`; `k:#foo\n &a !t s` is the
  single scalar `k:#foo &a !t s`, `3MYT`). Tabs, `\`, `'`, `"`, `?`, `@`, `%` are content inside
  (`4V8U`, `JR7V`). In flow contexts `, [ ] { }` also end it.
- **Multi-line plain** (flow folding, section 7.4): continuation lines must be indented more than the
  parent collection (in block context) and may not start with `- ` at the sibling indentation, a
  comment, or a `: ` that would make it a key — `this\n is\n  invalid: x` (`2CMS`) and
  `key:\n  word1 word2\n  no: key` (`HU3P`) are errors; `a\nb␣␣\n  c\nd\n\ne` is `a b c d\ne` (`9YRD`).
  A plain scalar used as an implicit key is single-line.
- **Plain scalars are the only style subject to tag resolution** (`?` tag, section 10), so the scalar's
  style must be kept.

### 7.2 Single-quoted style (§7.3.2)

- `'` is escaped by doubling (`''`) [117]; nothing else is an escape — `\` is literal (`'|\-*-/|'`,
  `G4RS`; `'foo: bar\': baz'` is the key `foo: bar\` with value `baz'`, `6H3V`). Content is `nb-json`
  [118]: raw tabs and any non-C0 character; no way to write non-printables.
- Multi-line: flow folding (section 7.4); leading and trailing white space of each continuation line is
  dropped; `'\n  '` is `" "`, `'\n\n  '` is `"\n"` (`NAT4`). Single line inside implicit keys [121].

### 7.3 Double-quoted style and escapes (§5.7, §7.3.1)

```
[107] nb-double-char ::= c-ns-esc-char | ( nb-json - '\' - '"' )
[112] s-double-escaped(n) ::= s-white* '\' b-non-content l-empty(n,FLOW-IN)* s-flow-line-prefix(n)
[113] s-double-break(n) ::= s-double-escaped(n) | s-flow-folded(n)
```

| Escape | Char | Escape | Char | Escape | Char |
|---|---|---|---|---|---|
| `\0` | U+0000 | `\a` | U+0007 | `\b` | U+0008 |
| `\t`, `\`+TAB | U+0009 | `\n` | U+000A | `\v` | U+000B |
| `\f` | U+000C | `\r` | U+000D | `\e` | U+001B |
| `\`+SPACE | U+0020 | `\"` | `"` | `\/` | `/` (1.2 only) |
| `\\` | `\` | `\N` | U+0085 | `\_` | U+00A0 |
| `\L` | U+2028 | `\P` | U+2029 | `\xXX` | 2 hex digits |
| `\uXXXX` | 4 hex | `\UXXXXXXXX` | 8 hex | `\`+line break | escaped break (no content) |

- **Any other escape is an error** (`"\."` `55WF`, `"\'"` `HRE5`, `"\q"`, `"\x4"`, `"\u12"`), as are
  `\U` values above U+10FFFF. Hex digits are case-insensitive. The spec does not say how to treat
  surrogates from `\u`: **Recommend** combine a valid `\uD83D\uDE00` pair into U+1F600 (JSON
  compatibility, section 12) and reject unpaired surrogates (libyaml rejects all surrogate escapes;
  PyYAML **checked** returns lone surrogates in the string). `\x80`–`\xFF` are code points U+0080–U+00FF,
  not bytes.
- **Line folding** applies: trailing white space before a break is dropped, a single break becomes a
  space, `n` empty lines become `n` LFs, leading white space on continuation lines is dropped
  (`" 1st non-empty\n\n 2nd non-empty␣\n→3rd non-empty "` → `" 1st non-empty\n2nd non-empty 3rd
  non-empty "`, `7A4E`; first-line leading and last-line trailing spaces are content).
- **Escaped line break** [112]: `\` at end of line removes the break and the next line's prefix, and
  **keeps** white space before the `\`: `"folded␣\nto a space,→\n␣\nto a line feed, or →\\\n \\ →non-content"`
  → `"folded to a space,\nto a line feed, or \t \tnon-content"` (`NP9H`). Escaped white space (`\t`,
  `\ `) at line ends or starts survives folding (`DE56`, `3RLN`), raw white space does not.
- Raw tabs inside are content (`"Quoted →"` → `"Quoted \t"`, `J3BT`). Continuation lines inside a block
  parent need indentation (section 4.2). Single line inside implicit keys [110].

### 7.4 Line folding (§6.5)

```
[71] b-l-trimmed(n,c) ::= b-non-content l-empty(n,c)+       [72] b-as-space ::= b-break
[73] b-l-folded(n,c) ::= b-l-trimmed(n,c) | b-as-space      [74] s-flow-folded(n) ::= s-separate-in-line? b-l-folded(n,FLOW-IN) s-flow-line-prefix(n)
```

- A break followed by one or more empty lines: the first break is discarded, each empty line becomes LF.
  A break followed directly by text becomes one space. **Flow folding** (plain, quoted) also discards
  white space around breaks and folds "without exception"; whitespace-only lines (even with tabs) are
  empty lines (`NB6Z`: `value\n  with\n  →\n  tabs` → `value with\ntabs`). **Block folding** (`>`) does
  not fold breaks adjacent to more-indented lines, and the final break and trailing lines are chomped,
  never folded (section 7.5).

### 7.5 Block scalars (§8.1)

```
[162] c-b-block-header(t) ::= ( ( c-indentation-indicator c-chomping-indicator(t) ) | ( c-chomping-indicator(t) c-indentation-indicator ) ) s-b-comment
[163] c-indentation-indicator ::= [1-9]          [164] c-chomping-indicator ::= '-' (STRIP) | '+' (KEEP) | "" (CLIP)
[165] b-chomped-last(STRIP) ::= b-non-content | <end-of-input>     b-chomped-last(CLIP|KEEP) ::= b-as-line-feed | <end-of-input>
[167] l-strip-empty(n) ::= ( s-indent-less-or-equal(n) b-non-content )* l-trail-comments(n)?
[168] l-keep-empty(n) ::= l-empty(n,BLOCK-IN)* l-trail-comments(n)?
[169] l-trail-comments(n) ::= s-indent-less-than(n) c-nb-comment-text b-comment l-comment*
[170] c-l+literal(n) ::= '|' c-b-block-header(t) l-literal-content(n+m,t)
[171] l-nb-literal-text(n) ::= l-empty(n,BLOCK-IN)* s-indent(n) nb-char+
[174] c-l+folded(n) ::= '>' c-b-block-header(t) l-folded-content(n+m,t)
[175] s-nb-folded-text(n) ::= s-indent(n) ns-char nb-char*        [177] s-nb-spaced-text(n) ::= s-indent(n) s-white nb-char*
```

- **Header**: `|` or `>`, then optional indentation digit `1`–`9` and chomping `-`/`+` in either order
  (`|2-` = `|-2`, `D83L`), then white space + comment or the line end. `|0`, `|10` (`2G84`), text after
  the header (`> first line`, `S4GJ`) and `|#c` (`X4QW`) are errors.
- **Content indentation**: with an indicator, "the indentation level of the block scalar plus the
  integer value" — relative to the **parent's indentation `n`**, not the column of `|`
  (`folded:\n   !foo\n  >1\n value` → `value\n`, `M5C3`; `- >1\n  folded` → `" folded\n"`, `P2AD`).
  Without one, auto-detection: "the number of leading spaces on the first non-empty line"; if there is
  none, "the number of spaces on the longest line" (§8.1.1.1). **Traps**:
  1. A "non-empty" line is any line with a non-space character — a `#` line (`>\n \n  \n  # detected`
     → `"\n\n# detected\n"`, `R4YG`) or a tab (`>\n ␣→\n detected` → `"\t\ndetected\n"`) counts.
  2. "It is an error for any of the leading empty lines to contain more spaces than the first non-empty
     line" (`W9L4`, `5LLU`, and `S98Z` where the first non-empty line is ` # comment` at 1 space).
  3. "It is an error if any non-empty line does not begin with a number of spaces greater than or equal
     to the content indentation level" — but a less-indented line simply ends the scalar if it fits the
     parent structure; it is an error only when it fits nothing.
  4. Lines with more spaces than the content indent are content: a trailing `␣␣␣` line under indent 2
     is the content line `" "` (`foo: |\n  x\n␣␣␣\n` → `"x\n \n"`, `L24T`), not an empty line.
  5. Auto-detected content may be at column 0 for a top-level scalar (`--- >\nline1\n# no comment\nline3`
     → `"line1 # no comment line3\n"`, `DK3J`; `FP8R`) but must be deeper than a parent collection.
  6. A top-level indentation indicator: the grammar gives `n = -1`, so `--- |1\n␣text` has content
     indent 0 → `" text\n"`; libyaml/PyYAML count from 0 (**checked**: PyYAML gives `"text"`). The test
     suite avoids the case. **Recommend** follow the grammar, warn, and never emit an indicator at the
     top level (indent the content instead and let detection work).
- **Literal** `|`: every content character after the indentation is kept, including tabs and spaces;
  breaks are normalized to LF; empty lines are kept (`|\n literal\n →text\n\n\n` → `"literal\n\ttext\n"`,
  `M9B4`; `DWX9`: `|\n␣\n␣␣\n  literal\n␣␣␣\n␣␣\n  text\n\n # Comment` → `"\n\nliteral\n \n\ntext\n"`).
- **Folded** `>`: lines starting with a non-space are folded (a single break → space, `k` empty lines →
  `k` LFs); lines starting with white space after the indentation ("more-indented" or "spaced" lines,
  [177]) and the breaks around them are kept literally (`>\n folded\n line\n\n next\n line\n   * bullet\n
  \n   * list\n   * lines\n\n last\n line` → `"\nfolded line\nnext line\n  * bullet\n\n  * list\n  *
  lines\n\nlast line\n"`, `7T8X`; `>\n  foo␣\n␣\n  →␣bar\n\n  baz` → `"foo \n\n\t bar\n\nbaz\n"`,
  `MJS9`). A leading more-indented line needs an indicator (`a: >2\n   more indented\n  regular` →
  `" more indented\nregular\n"`, `F6MC`).
- **Chomping** (§8.1.1.2): STRIP `-` removes the final break and all trailing empty lines; CLIP (default)
  keeps the final break, removes trailing empty lines; KEEP `+` keeps both. `strip: |-\n  text` →
  `"text"`, `clip: |\n  text` → `"text\n"`, `keep: |+\n  text\n` → `"text\n"` (`A6F9`); a scalar of only
  empty lines is all trailing lines: `>-\n\n` → `""`, `>\n\n` → `""`, `|+\n\n` → `"\n"` (`K858`); at end
  of input without a final break, CLIP gives no break (`|\n  text∎` → `"text"`). Trailing lines keep
  spaces beyond the indentation (`--- |+\n ab\n␣\n␣␣\n...` → `"ab\n\n \n"`, `6FWR`).
- Block scalars cannot be implicit keys; inside flow collections they do not exist; they cannot contain
  non-printable characters (no escapes, §8.1.2).

## 8. Node properties: anchors, aliases, tags (§6.9, §7.1, §6.8.2)

```
[96]  c-ns-properties(n,c) ::= ( tag ( s-separate(n,c) anchor )? ) | ( anchor ( s-separate(n,c) tag )? )
[97]  c-ns-tag-property ::= c-verbatim-tag | c-ns-shorthand-tag | c-non-specific-tag
[98]  c-verbatim-tag ::= "!<" ns-uri-char+ '>'          [99] c-ns-shorthand-tag ::= c-tag-handle ns-tag-char+
[100] c-non-specific-tag ::= '!'                        [101] c-ns-anchor-property ::= '&' ns-anchor-name
[102] ns-anchor-char ::= ns-char - c-flow-indicator     [103] ns-anchor-name ::= ns-anchor-char+
```

- **Order**: tag and anchor in either order, at most one of each, separated by white space (multi-line
  allowed in block context: `&a1\n!!str\nscalar1`, `9KAX`).
- **Anchor names** are any non-space printable characters except `, [ ] { }`: `&:@*!$"<foo>:` (`W5VH`),
  `&an:chor` (`Y2GN`), `&😁` (`8XYN`), `&a:` (`2SXE`). libyaml/PyYAML accept only `[A-Za-z0-9_-]`
  (**checked**: `&a: x` loads in PyYAML as an anchored null key, a different parse). **Recommend** parse
  per spec, emit only `[A-Za-z0-9_-]+` names, and bound name length.
- **Aliases** must refer to an anchor that **precedes** them in the same document (§7.1); an undefined
  alias is an error ("unidentified alias", §3.3.1). An anchor may be referenced from inside its own node:
  `&a [ *a ]` and `&m { self: *m }` are **legal** and denote cyclic graphs (§3.2.1.1).
- **Tag forms**: verbatim `!<tag:yaml.org,2002:str>` / `!<!bar>` delivered as is, not resolved
  (`7FWL`); it "must either begin with a `!` (a local tag) or be a valid URI": `!<!>` and `!<$:?>` are
  errors (Example 6.25). Shorthand = handle + non-empty suffix: `!local` → `!local`, `!!str` →
  `tag:yaml.org,2002:str`, `!e!foo` → declared prefix + `foo` (`!e!` with empty suffix and an undeclared
  handle are errors, Example 6.27). `%XX` escapes stay as written. Suffixes cannot contain `!` or flow
  indicators (`!invalid{}tag` `LHL4`, `!!str,` `U99R`: errors). `!` alone is the non-specific tag
  (`! a` → `!!str "a"`).
- **Resolution** (§3.3.2): only from (1) the non-specific tag (`?` for plain scalars and untagged
  collections, `!` otherwise), (2) the path from the root (keys along the path), (3) the node's content and
  kind. Not from comments, indentation, style other than plain/non-plain, siblings, or the paired value.
  `!` resolves to `!!seq`/`!!map`/`!!str` by kind. Schemas (section 10) define the `?` rules. Aliases
  resolve from the anchored occurrence.
- **Recognition and validity** (§3.3.3): an explicit tag the processor does not know is "unrecognized";
  a scalar with an unrecognized tag gives only a partial representation; a collection with one is still
  complete. `!!int "abc"` is invalid content. **Recommend**: the document keeps every tag as text and
  never fails on unknown tags; the typed mapping and `As<T>` accessors fail on invalid content
  (`!!int abc`) with the node's location; an option rejects unknown tags.

## 9. Keys

- **Complex keys** (section 5, §3.2.1.1): any node may be a key — sequences, mappings, aliases, tagged
  nodes (`? [a, b]\n: c`, `{[d, e]: f}` `SBG9`, `X38W`). Most native maps cannot hold them (PyYAML
  **checked**: `? [a]\n: 1` fails to construct, unhashable). **Recommend**: the document stores keys as
  nodes; string-keyed lookup works only for scalar keys; typed mapping errors on non-scalar keys unless
  the target is a list of pairs.
- **Duplicate keys are an error in 1.2**: "The content of a mapping node is an unordered set of key/value
  node pairs, with the restriction that each of the keys is unique" (§3.2.1.1); 1.2.1 added to §1.3 that
  JSON "SHOULD" vs YAML "MUST" means only JSON with unique keys is portable. Equality is by tag and
  canonical form (§3.2.1.3): under Core, `1`, `0x1`, `0o1`, `+1` are the same `!!int` key; `a` and `"a"`
  are the same `!!str` key; `"1"` and `1` differ; `~`, `null` and empty are the same null key (so
  `: a\n: b`, `2JQS`, is well-formed but has duplicate keys); `1.0` and `1.00` are equal floats.
  Duplicate detection is a **composition** failure, not a parse failure: the event stream is fine (the
  test suite has duplicate-key cases among valid inputs).
- What libraries do: PyYAML — last wins silently (**checked**); SnakeYAML 1.x/2.x — `allowDuplicateKeys`
  defaults to true (last wins); ruamel.yaml, go-yaml v3, js-yaml 4, eemeli/yaml (`uniqueKeys: true`) —
  error by default; libyaml — events only, no check. **Recommend** `DuplicateKeys = Error` by default
  (located at the second key, naming the first), with `LastWins`, `FirstWins`, `KeepAll` options;
  compare scalar keys by resolved tag + canonical value (hash), collections structurally only when
  enabled (cost), aliases by node identity.
- **Key order** is a serialization detail (§3.2.2.1) that "must not be used to convey application
  information" — but every config tool depends on it, and the round trip must keep it. The document keeps
  source order; `!!omap` is the spec's ordered alternative.
- **Merge keys `<<`** (1.1 `type/merge`, not part of 1.2): a plain `<<` key resolves to `!!merge`; its
  value is a mapping (or alias to one) or a sequence of them; each pair "is inserted into the current
  mapping, unless the key already exists in it"; with a sequence, "keys in mapping nodes earlier in the
  sequence override keys specified in later" ones. Explicit keys win regardless of position. A quoted
  `"<<"` is an ordinary string key. Merges are not recursive into values (shallow), and merged mappings may
  themselves contain `<<`. Real configs depend on them (docker-compose `x-` fragments, GitLab CI,
  Ansible); ruamel.yaml, go-yaml v3, js-yaml, PyYAML and SnakeYAML apply them by default, eemeli/yaml only
  with `merge: true` (default for 1.1 only). **Recommend**: the document keeps `<<` as written (round
  trip); a `MergeKeys` option (default on) applies them in lookup, typed mapping and "resolved" export;
  `<<: 1` or `<<: [1]` is an error when merging is on; merged pairs count toward alias expansion limits.
- **`=` value key** (`type/value`) — essentially unimplemented anywhere; treat as a string.

## 10. Schemas (ch. 10) and the 1.1 type repository

### 10.1 Failsafe (§10.1)

`!!map`, `!!seq`, `!!str`. `!` resolves by kind; `?` nodes stay unresolved (a partial representation).
"The recommended schema for generic YAML tools"; useful as the "everything is a string" mode for tools
that must not reinterpret values.

### 10.2 JSON schema (§10.2)

Adds `!!null`, `!!bool`, `!!int`, `!!float`. Untagged collections → `!!seq`/`!!map`. Plain scalars,
first match wins:

| Regex (anchored, case-sensitive) | Tag |
|---|---|
| `null` | `!!null` |
| `true \| false` | `!!bool` |
| `-? ( 0 \| [1-9] [0-9]* )` | `!!int` |
| `-? ( 0 \| [1-9] [0-9]* ) ( \. [0-9]* )? ( [eE] [-+]? [0-9]+ )?` | `!!float` |
| anything else | **error** in §10.2's table; yaml-test-schema (and YamlBeef) resolve it to `!!str` |

Note the 1.2.2 float regex accepts `1.` (JSON requires a digit after the dot; the spec says it "cannot be
addressed in the 1.2.2 specification"). Empty plain scalars and `True`, `~`, `+1`, `.inf` are errors under
the JSON schema by the table, but strings in yaml-test-schema, the oracle YamlBeef follows (and the spec's
own examples treat unmatched plain scalars as strings). Canonical forms: int `0 | -? [1-9] [0-9]*`; float `0`, `.inf`, `-.inf`, `.nan` or
`-? [1-9] ( \. [0-9]* [1-9] )? ( e [-+] [1-9] [0-9]* )?`; bool `true`/`false`; null `null`.

### 10.3 Core schema (§10.3) — the recommended default

| Regex | Tag |
|---|---|
| `null \| Null \| NULL \| ~` and the empty plain scalar | `!!null` |
| `true \| True \| TRUE \| false \| False \| FALSE` | `!!bool` |
| `[-+]? [0-9]+` | `!!int` (base 10) |
| `0o [0-7]+` | `!!int` (base 8) |
| `0x [0-9a-fA-F]+` | `!!int` (base 16) |
| `[-+]? ( \. [0-9]+ \| [0-9]+ ( \. [0-9]* )? ) ( [eE] [-+]? [0-9]+ )?` | `!!float` |
| `[-+]? ( \.inf \| \.Inf \| \.INF )` | `!!float` (infinity) |
| `\.nan \| \.NaN \| \.NAN` | `!!float` (NaN) |
| anything else | `!!str` |

Consequences: `0123` and `007` are **decimal** ints (123, 7); `0o17` = 15; `0x1F` = 31 but `0X1F`, `0O17`,
`-0x1F`, `+0o7`, `0b101`, `1_000` are strings; `1e3`, `1E3`, `1.`, `.5`, `+.5`, `-1.5e-3` are floats; `.`,
`e3`, `1e`, `1.0.0`, `-.nan`, `+.nan`, `nan`, `inf`, `NULL_` are strings; mixed case (`nULL`, `tRUE`,
`.iNF`) is a string; `-0` is the int 0, `-0.0` the float −0.0. Integers are "arbitrary sized" (§10.2.1.3):
a processor "may reject such a value as an error, truncate it with a warning or find some other manner to
round-trip it". **Recommend**: int64 and uint64 exactly, larger integers kept as text with an `IsBigInt`
flag (error only when converted to a too-small type); floats parsed correctly rounded with FormatCore's
number code. Explicitly tagged non-plain scalars resolve by their tag: `!!int "42"` is 42; `!!str 42` is
`"42"`; `!!float 1` is 1.0.

### 10.4 YAML 1.1 type repository (what 1.1 parsers resolve implicitly)

| Type | 1.1 regex (from `yaml.org/type/`) | Examples that differ from Core |
|---|---|---|
| `!!bool` | `y\|Y\|yes\|Yes\|YES\|n\|N\|no\|No\|NO\|true\|True\|TRUE\|false\|False\|FALSE\|on\|On\|ON\|off\|Off\|OFF` | `no`, `NO` (the **Norway problem**: `country: NO` → false), `on`, `off`, `yes`, `y`, `n` |
| `!!int` | `[-+]?0b[0-1_]+ \| [-+]?0[0-7_]+ \| [-+]?(0\|[1-9][0-9_]*) \| [-+]?0x[0-9a-fA-F_]+ \| [-+]?[1-9][0-9_]*(:[0-5]?[0-9])+` | `0123` = 83 (octal), `1_000`, `0b101` = 5, `1:20` = 80 and `190:20:30` = 685230 (**sexagesimal**: docker `ports: - 22:22` → 1342), signed hex; `08`, `09` are strings |
| `!!float` | `[-+]?([0-9][0-9_]*)?\.[0-9.]*([eE][-+][0-9]+)? \| [-+]?[0-9][0-9_]*(:[0-5]?[0-9])+\.[0-9_]* \| [-+]?\.(inf\|Inf\|INF) \| \.(nan\|NaN\|NAN)` | a dot is required: `1e3` is a **string**; `1:20.5` = 80.5; the regex even matches `1.2.3` (PyYAML's narrower one does not: **checked** string) |
| `!!null` | `~ \| null \| Null \| NULL \|` (empty) | same as Core |
| `!!timestamp` | `[0-9]{4}-[0-9]{2}-[0-9]{2}` or the long form with `[Tt]` or spaces, optional fraction and zone (`Z`, `±h`, `±hh:mm`) | `2001-12-14` is a date, `2001-12-14 21:59:43.10 -5` a datetime; strings in Core |
| `!!merge` | `<<` | section 9 |
| `!!value` | `=` | rarely implemented |
| `!!binary`, `!!set`, `!!omap`, `!!pairs` | explicit tags only (`!!set` = mapping with null values; `!!omap`/`!!pairs` = sequence of one-pair mappings; `!!binary` = base64, white space ignored) | `565N`, `2XXW`, `J7PZ` (the suite marks them "unknown-tag" for 1.2) |

PyYAML **checked** deviates from its own spec: `y`/`Y`/`n`/`N` stay strings, `0o17` is a string, `1e3`
is a string; `on: push` (a GitHub Actions trigger) loads as `{True: 'push'}`; `1.10` is the float 1.1
(true in every schema: quote versions).

### 10.5 What libraries do by default (from their documentation unless marked)

| Library | Schema by default | Notes |
|---|---|---|
| PyYAML 6 | YAML 1.1 (**checked**, minus `y/n`) | `safe_load` safe; `yaml.load` with `Loader`/`UnsafeLoader` instantiates Python objects (`!!python/object/apply`); timestamps → `datetime`; merge keys on; duplicates last-wins |
| ruamel.yaml | 1.2 Core (`typ='rt'` round-trip default); 1.1 rules with `%YAML 1.1` or `version=(1,1)` | merge keys on; duplicate keys error; round-trip types keep comments, styles, anchors |
| libyaml | none (events/tokens only) | 1.1 grammar; fails a number of 1.2 suite cases (tagged `libyaml-err`, e.g. tab separation in `6BCT`, `A2M4`, `R4YG`); anchors `[A-Za-z0-9_-]` |
| go-yaml v3 (`gopkg.in/yaml.v3`; archived 2025, continued as `github.com/yaml/go-yaml` v4) | 1.2-ish | per its README: 1.1 bools (`yes/no/on/off`) only when decoding into a typed `bool`, strings otherwise; `0o777` and legacy `0777` both octal; no sexagesimal; merge keys on; duplicate keys error; quotes 1.1-ambiguous strings on output; alias-ratio limit against expansion |
| sigs.k8s.io/yaml (Kubernetes, Helm) | YAML → JSON via a go-yaml v2 fork | 1.1 booleans (`value: yes` becomes `true`, hence quoted env values); CVE-2019-11253 was a YAML bomb against the API server |
| js-yaml 4 | Core plus `!!timestamp`, `!!binary`, `!!omap`, `!!pairs`, `!!set`, merge | only `true/false` booleans; `load` is safe since 4.0 (code tags moved out); duplicate keys error unless `json: true` (then last wins) |
| eemeli/yaml (npm `yaml`) | 1.2 Core; `version: '1.1'` → `yaml-1.1` schema | `uniqueKeys: true`, `merge: false` for 1.2, `maxAliasCount: 100`; Document + CST keep comments, blank lines, styles (section 13) |
| SnakeYAML 1.x/2.x (Java) | YAML 1.1 | 1.x `new Yaml()` instantiated arbitrary classes from global tags (CVE-2022-1471, fixed by 2.0's tag inspector); `allowDuplicateKeys` true; `maxAliasesForCollections` 50; nesting depth and code point limits added after CVEs |
| SnakeYAML Engine | YAML 1.2 (JSON and Core schemas) | no class instantiation from tags |

**Recommend** for YamlBeef: `Schema = Core` by default; `Failsafe`, `Json` and `Yaml11` selectable;
`Auto` (default) uses `Yaml11` for documents that say `%YAML 1.1`. The typed mapping resolves by the
**target type** (path-based resolution is allowed by §3.3.2): a plain scalar mapped to a `String` field
is its text (`version: 1.10` → `"1.10"`, `country: NO` → `"NO"`), mapped to `bool` it accepts the Core
forms (plus the 1.1 forms only in `Yaml11` mode, as go-yaml v3 does); untyped access reports the
schema's tag. `!!timestamp`/`!!binary`/`!!set`/`!!omap` are recognized only on explicit tags (and the
1.1 schema resolves timestamps). No tag ever selects a Beef type by name.

## 11. Errors and well-formedness (§3.3)

- **Well-formed** = matches `l-yaml-stream` [211] "taken as a whole" plus the prose constraints: aliases
  identified, no duplicate `%YAML`/`%TAG`, block scalar indentation rules, the 1024 limit. "A YAML
  processor should reject ill-formed streams and unidentified aliases. A YAML processor may recover from
  syntax errors, possibly by ignoring certain parts of the input, but it must provide a mechanism for
  reporting such errors" (§3.3.1) — the collect-errors mode fits this.
- **YamlBeef error classes** (each with line, column in code points, byte offset, and the construct being
  parsed): encoding (invalid UTF-8/16/32, BOM inside a document, non-printable character); syntax
  (indentation, tab as indentation, missing `:`/`,`/closing bracket, invalid escape, comment without
  space, content after `...`, block collection on a key line, implicit key spanning lines or > 1024
  characters); directive (repeated, unsupported major version, missing `---`, directive after an
  unterminated document); reference (undefined alias, undeclared tag handle); composition (duplicate
  key, invalid content for a tag, cyclic alias where a tree is required, merge of a non-mapping);
  limit (section 12). Warnings: `%YAML 1.1`/`1.3`, reserved directives, NEL/LS/PS in a 1.1 document,
  closing flow bracket at the parent column (lenient), top-level indentation indicator.
- **Where libraries are lenient** (so expect real files that rely on it): closing flow indicators at the
  parent column; tab handling (libyaml rejects some valid tab separation, others accept tab indentation
  in places); `%` and `@` starting plain scalars (rejected by all mainstream parsers — good); multi-line
  implicit keys (rejected); duplicate keys (often accepted); 1.1 vs 1.2 escape `\/`; anchors with `:`.
  Many "errors" in hand-edited files are actually silent mis-parses (section 15: `key:value` is a
  string, `- a\n -b` is one scalar, `a: b #c` vs `a: b#c`), so the error messages should point at likely
  intent where cheap ("did you mean `key: value`?" is not required, but positions must be exact).
- **Common ambiguities to decide once**: `*a:` alias names; `{a:1}`; `- -1`; where a multi-line plain
  scalar ends; whether a comment between key and value belongs to either; whether `--- |` content at
  column 0 is allowed (it is, at the top level).

## 12. Security and limits

| Threat | What goes wrong | Mitigation |
|---|---|---|
| Alias expansion ("billion laughs") | `a: &a [x,x,x,x,x,x,x,x,x]`, `b: &b [*a,*a,...]` × 9 levels: under 1 KB of input, 9⁹ ≈ 387M scalars when expanded. Parsing and a node graph with shared references are linear; **expansion** (tree copy, JSON export, typed mapping, deep equality, merge keys, duplicate-key hashing of collection keys, naive visitors) is exponential. Kubernetes CVE-2019-11253, go-yaml v2 CVE-2019-11254, SnakeYAML CVE-2017-18640 | Document keeps aliases as references (no copying on parse). Count nodes visited through aliases during any expansion: `MaxAliasExpansion` (e.g. 10× the document's node count, or an absolute cap) — eemeli `maxAliasCount` 100, SnakeYAML `maxAliasesForCollections` 50, go-yaml v3 allows aliasing up to a ratio of decode operations that tightens with size |
| Cycles | `&a [*a]`, `&m {k: *m}`, `&a {*a: x}`: legal (§3.2.1.1), infinite on naive expansion, equality is implementation-defined | Keep as references; detect cycles (visiting set / depth) when exporting to a tree or mapping to types → error "cyclic alias"; the emitter writes `*a` |
| Tag-driven instantiation | PyYAML `yaml.load` + `!!python/object/apply:os.system` (CVE-2017-18342; FullLoader bypasses CVE-2019-20477, CVE-2020-1747, CVE-2020-14343); SnakeYAML `!!javax.script.ScriptEngineManager` (CVE-2022-1471); Ruby Psych before 4 (`YAML.load`), js-yaml 3 `!!js/function` | Tags are data. No type lookup by tag name, ever; the typed mapping is compile-time and chooses types from the target, not the document |
| Deep nesting | `[`×100,000, `- `×N on one line (compact sequences), `{a: {a: ...}}`; recursive parsers, destructors, emitters and equality overflow the stack (SnakeYAML CVE-2022-25857, CVE-2022-38749..38752) | `MaxDepth` (siblings use 256 for config formats; **Recommend** 256 default) checked on every collection start, explicit parser stack, iterative free/emit/compare |
| Huge anchors / keys / scalars | One anchor on a 100 MB scalar aliased 1,000 times; 1 MB anchor names; implicit-key lookahead | `MaxScalarBytes`, `MaxAnchorNameLength`, the 1024 implicit-key limit (bounded lookahead), `MaxInputBytes`, `MaxNodes`, `MaxDocuments` for streams; SnakeYAML's `codePointLimit` (3 MB default) is the same idea |
| Quadratic parsing | Re-scanning a potential simple key at every token; plain-scalar folding by repeated concatenation; anchor lookup by linear search; duplicate-key check O(n²) | Bounded key lookahead; one-pass folding into one buffer; hashed anchor table (seeded) with "most recent wins"; hashed duplicate detection |
| Parser differentials | Two parsers (1.1 vs 1.2, first vs last duplicate wins, `<<` on/off, `*a:` names) see different data — a problem for signed or policy-checked configs | Strict defaults: duplicates error, 1.2 Core, documented merge behavior |

**Recommend** one config struct (as `XmlReadConfig`/JsonBeef's) with `MaxDepth = 256`,
`MaxAliasExpansion`, `MaxInputBytes = 0` (unlimited), `MaxScalarBytes = 0`, `MaxNodes = 0`,
`MaxDocuments = 0`, `MaxAnchors`, and an `Untrusted` preset with finite values for all of them.

## 13. Emitting and the style-preserving round trip

### 13.1 Emitter rules

- **Output must be a well-formed 1.2 stream**, printable characters only (§5.1), UTF-8, LF line breaks
  by default, a final line break (§6.6), no BOM (unless the round-trip mode read one).
- **Quoting plain scalars** — a string may be written plain only if all hold: non-empty; no leading or
  trailing white space; first character is not an indicator (`-?:` only when followed by a safe
  non-space); contains no `: ` / `:` at the end / ` #` / tab-before-`#`; contains no line break and no
  non-printable or BOM; in flow context no `, [ ] { }` and no `:` followed by a flow indicator; does not
  start a line with `---`/`...`; as an implicit key, ≤ 1024 characters; and it does **not resolve to a
  non-string** under the output schema (Core: `null`, `~`, `true`, `False`, `123`, `+1`, `0o7`, `0x1F`,
  `1.5`, `1e3`, `.5`, `.inf`, `.NaN`, the empty string). **Recommend** also quote strings that a 1.1
  reader would retype — `yes/no/on/off/y/n` in any of their cases, `0123`, `0b1`, `1_000`, `1:20`,
  `2001-12-14`-style dates, `<<`, `=` — as go-yaml v3 and ruamel.yaml do, because the reader is often
  PyYAML, Ansible or Kubernetes. PyYAML **checked** gets this wrong in the other direction: it emits
  `1e3` and `0o17` plain, which Core readers retype as numbers.
- **Choosing a quote style**: single quotes when the string is printable and single-line (only `'`
  doubled); double quotes when it contains non-printables, needs escapes, or leading/trailing white space
  on folded lines; escape U+0085, U+2028, U+2029, U+FEFF and C1 controls (1.1 readers break lines at
  NEL/LS/PS); never rely on `\/`. Multi-line strings → literal block `|` when every line is printable and
  has no trailing white space at line ends that matter (literal keeps them, but editors strip them);
  chomping from the content (`|-` no final break, `|` one, `|+` more); an indentation indicator only when
  the first line starts with a space ("should only emit an explicit indentation indicator for cases where
  detection will fail", §8.1.1.1); a string ending in `\n\n` with `|+` at the end of a document is fine.
- **Numbers and specials**: ints in decimal; floats shortest round-trip with a `.` or exponent so they
  re-read as floats (`1.0`, not `1`), `.inf`, `-.inf`, `.nan`; null as `null` (configurable `~` or empty
  value); bools `true`/`false`.
- **Collections**: block style by default, empty collections as `[]`/`{}`; complex keys with `? `;
  configurable indentation (2 default), sequence indentation under a mapping key (`key:\n  - a` or the
  Kubernetes style `key:\n- a`, both valid via BLOCK-OUT), optional flow style for short scalar-only
  collections. Line width: **Recommend** no folding of plain or quoted scalars by default (re-folding
  creates diffs and multi-line plain scalars are fragile), opt-in width ~80 (libyaml's default).
- **Documents**: `---` when there are directives, more than one document, or a root that needs it; `...`
  when a directive follows or a `|+` scalar ends the document; `%YAML 1.2` only on request. Tags only
  where resolution would otherwise differ (an int-looking string gets quotes, not `!!str`), handles via
  `%TAG` when given. Anchors: names `[A-Za-z0-9_-]+`, generated (`id001`, as PyYAML) only for shared
  nodes, defined before every alias, cycles written as aliases.
- **No canonical form in 1.2.2**: libyaml's "canonical" output (explicit `---`, `%YAML`, every node
  tagged, flow style, double-quoted scalars) is a convention; the test suite compares events and its own
  normalized `out.yaml`/`emit.yaml`. For tests, YamlBeef should produce the suite's event text from its
  reader (and, for the emitter, compare reread events, not bytes).

### 13.2 What a style-preserving round trip must keep

Reading and writing an unchanged document reproduces it byte for byte (as TomlBeef's `PreserveStyle`
and JsonBeef's preserve mode do). Things that carry style in YAML:

- **Comments**: own-line comments at any indentation (before the first document, between documents,
  before entries, after the last entry of a nested block at a lower indentation, inside flow
  collections), end-of-line comments after keys, values, `-`, `?`, `:`, `---`, `...`, directives and
  block scalar headers (`| # c`), comments between a key and its block value. Attachment for edits: an
  end-of-line comment belongs to the node ending on its line; own-line comments belong to the following
  sibling at their indentation (or the parent's end when nothing follows) — ruamel.yaml attaches a
  comment after the last item of a nested block to that item, so deleting the item loses or moves it;
  avoid that.
- **Blank lines** between entries (and inside flow collections), trailing white space where it is not
  content, line endings (LF/CRLF/mixed), final newline or not, the BOM.
- **Indentation per collection** (YAML allows siblings' contents to differ: `a:\n  b: 1\nc:\n    d: 2`),
  the sequence-under-key style (indented or not), compact forms (`- a: 1` vs `-\n  a: 1`), space after
  `-`, spaces before and after `:` (`key   : v`), alignment of values.
- **Node styles**: block vs flow for each collection, flow spacing and line breaks, trailing commas;
  scalar style (plain/single/double/literal/folded) and the **source text** of each scalar: line breaks
  of multi-line plain and quoted scalars, escape choices (`\u00e9` vs `é`, `\x0a` vs `\n`), `''`, block
  header indicators (`|2-`, `>+`) exactly as written, number spelling (`0x1F`, `1_000`, `+1`, `1.0e3`,
  `.Inf`), null spelling (`~`, `null`, empty).
- **Keys**: order, duplicates (if kept), explicit `?` form, quoting.
- **Properties**: anchor names, tag text as written (`!!str` vs `!<tag:yaml.org,2002:str>` vs a `%TAG`
  handle), their order (`&a !t` vs `!t &a`) and line placement; aliases stay aliases; `<<` merges stay
  unmerged.
- **Documents**: `---`/`...` presence, comments after markers, directives, empty documents.
- **Edits**: changing a scalar rewrites only its token (choosing a style that keeps its type: setting the
  string `yes` where a plain scalar was needs quotes); inserting an entry infers indentation, sequence
  style and flow/block from siblings; deleting an entry removes its owned comments and blank line but not
  the next entry's; changing a plain multi-line scalar may re-flow only that scalar.
- Prior art: **ruamel.yaml** (`typ='rt'`) keeps comments, key order, flow/block, block scalar style,
  anchor names, merge keys, tags, and quotes with `preserve_quotes=True`, but normalizes indentation to
  one global setting (`mapping`, `sequence`, `offset`), re-flows long scalars at its width, and loses some
  spacing inside flow collections. **eemeli/yaml** keeps comments (`commentBefore`, `comment`), blank
  lines (`spaceBefore`), scalar type, flow flag, anchors, tags and directives on its `Document`, but
  re-stringifying normalizes layout; its **CST** (`Lexer`/`Parser`, `CST.stringify`,
  `CST.setScalarValue`) is lossless and supports minimal edits. **Recommend** the latter model: a
  token/trivia layer that owns every byte (like TomlBeef's preserve mode), with the document nodes
  pointing into it.

## 14. YAML 1.2 vs 1.1, and JSON

### 14.1 Differences an implementation must know (changes list, 1.1 spec)

- **Schema**: Core replaces the 1.1 type repository as the recommended default (section 10): only
  `true/false` booleans, no `_` in numbers, `0o` octal (`010` is 10), no binary or sexagesimal ints, no
  implicit timestamps, `!!pairs`/`!!omap`/`!!set`/`!!timestamp`/`!!binary` dropped from the defaults, no
  `<<`/`=` keys.
- **Line breaks**: NEL, LS, PS were breaks in 1.1 ([25]–[28] `b-specific`/`b-generic` in 1.1), content
  in 1.2. 1.1 folding normalized them; 1.2 does not.
- **Characters**: 1.1 quoted scalars allowed only printable characters; 1.2 allows all non-C0 (`nb-json`).
  1.1 plain scalars could not contain tabs (1.1 [154]); 1.2 allows them inside. 1.1 required UTF-8 or
  UTF-16 and "explicitly not" UTF-32; 1.2 requires all three.
- **Escapes**: `\/` new in 1.2; the rest unchanged from 1.1 (`\N \_ \L \P \e \x \u \U \0 \a \v` and
  `\`+TAB already existed).
- **Anchors and tags**: 1.1 anchor names were `ns-char+` (could contain `,[]{}`); 1.2 excludes flow
  indicators. 1.1 shorthands could contain `,[]{}`; 1.2 cannot but may contain `#`.
- **Flow**: 1.2 allows `:` adjacent to the value after a JSON-like key (`{"key":value}`) and drops the
  1024 limit for flow mapping keys.
- **Documents**: 1.2 documents are independent (no directive inheritance), and a document end marker is
  "always required before a directive".
- **Plain scalars**: 1.2.1 fixed the lookaheads ([126], [130], [147]) to use `ns-plain-safe(c)`; 1.1 let
  `:`/`#` follow any plain character regardless of flow context.
- **`%YAML 1.1` in a 1.2 processor**: process as 1.2 with warnings (§6.8.1). In practice switch the
  schema (section 2), and treat NEL/LS/PS per 1.2 with a warning.

### 14.2 JSON as a subset of YAML 1.2

- YAML 1.2's main goal was "making YAML a strict superset of JSON" (§1.2): every JSON text is a single
  flow node in a bare document. Requirements this puts on the parser: UTF-32 and UTF-16 input (§5.2);
  `nb-json` content in quoted scalars (raw DEL, C1, U+2028); `\/`; adjacent `:` after quoted keys; no
  1024 limit on flow mapping keys; no final line break needed; `\uXXXX\uXXXX` surrogate pairs (combine
  them, section 7.3); a top-level scalar (`"a"`, `42`) as a document.
- **Exceptions** — JSON texts that are not valid or not equivalent YAML:
  - Duplicate object names: JSON "SHOULD" be unique, YAML "MUST" (§3.2.1.1; 1.2.1 §1.3): an error in a
    conforming loader.
  - Indentation by tabs inside a nested block context does not arise in pure JSON (the whole text is one
    flow node at the top level, where tab prefixes are separation, `6CA3`), but JSON embedded as a value
    in a YAML file follows section 4.2.
  - Number resolution: under the JSON schema every JSON number resolves as JSON does; under Core
    `1E400`/`-0` etc. are fine, but large integers may exceed a processor's native type (allowed, §10.2.1.3).
  - JSON allows any whitespace layout; YAML 1.1 parsers (libyaml, PyYAML) still impose the 1024-character
    simple-key limit on flow keys and reject some JSON; that is a 1.1 problem, not 1.2.

## 15. Edge cases worth a test

"OK:" = accepted with the result (JSON-like value or events); "error:" = rejected; "Core/1.1/JSON:" =
the resolved value under that schema. Inputs use `\n` for line breaks, `→` for TAB, `␣` for a space
where it matters, `∎` for end of input without a final break, `U+XXXX` for a code point and `xx` for raw
bytes. Suite IDs are given where the case comes from the yaml-test-suite.

### Streams, documents, directives

1. `` (empty) → OK: no documents (`AVM7`). `# only a comment\n` → OK: no documents (`98YD`).
2. `...\n` → OK: no documents (`HWV9`). `# c\n...\n` → no documents (`QT73`).
3. `---\n` → one document, null (`+DOC --- =VAL : -DOC`). `---\n---\n` → two null documents (`6XDY`).
4. `--- a\n--- b\n` → two documents `a`, `b`. `a\n---\nb\n` → two documents.
5. `---\nscalar1\n...\nkey: value\n` → two documents; the second is bare (`7Z25`).
6. `Bare\ndocument\n...\n# No document\n...\n|\n%!PS-Adobe-2.0 # Not the first line\n` → two documents:
   `"Bare document"` and `"%!PS-Adobe-2.0 # Not the first line\n"` (`M7A3`).
7. `%YAML 1.2\n---\ntext\n` → OK (`27NA`). `%YAML 1.2\n` → error: no document (`9MMA`);
   `%YAML 1.2\n...\n` → error (`B63P`).
8. `%YAML 1.2\n%YAML 1.2\n---\n` → error: repeated (`SF5V`). `%YAML 1.1#x\n---\n` → error (`MUS6/0`).
9. `%YAML 1.2 foo\n---\n` → error: extra parameter (`H7TQ`). `%YAML→1.1\n---\n` → OK (`MUS6/3`).
10. `%YAML 1.3\n---\n"foo"\n` → OK with a warning (`BEC7`). `%YAML 2.0\n---\nx\n` → error: major version.
11. `%FOO bar baz # c\n---\n"foo"\n` → OK, warning: reserved directive ignored (`2LFX`).
12. `---\nkey: value\n%YAML 1.2\n---\n` → error: `...` required before a directive (`RHX7`, `EB22`).
13. `!foo "bar"\n%TAG ! tag:example.com,2000:app/\n---\n!foo "bar"\n` → error (`9HCY`); with `...` after
    the first document → OK: `<!foo> "bar"`, then `<tag:example.com,2000:app/foo> "bar"` (`9WXW`).
14. `%TAG !p! tag:x,2011:\n--- !p!A\na: b\n--- !p!B\nc: d\n` → error: `!p!` undeclared in document 2
    (`QLJ7`).
15. `%TAG !e! tag:a:\n%TAG !e! tag:b:\n---\nx\n` → error: repeated TAG handle.
16. `---\nscalar\n%YAML 1.2\n` → OK: plain scalar `scalar %YAML 1.2` (`XLQ9`).
17. `---word1\nword2\n` → OK: `"---word1 word2"` (`82AN`).
18. `--- key1: value1\n    key2: value2\n` → error (`9KBC`). `--- &anchor a: b\n` → error (`CXX2`).
19. `--- &sequence\n- a\n` → OK: anchored sequence (`FTA2`). `--- !!map\n? a\n: b\n` → OK (`35KP`).
20. `--- "a\n...x\nb"\n` → OK: `"a ...x b"`; `--- "a\n... x\nb"\n` → error (`9MQT`).
21. `---\n'\n...\n'\n` → error (`RXY3`). `[\n--- ,\n...\n]\n` → error (`N782`).
22. `---\nkey: value\n... invalid\n` → error (`3HFZ`). `... # c\n` → OK.
23. `--- foo  # comment\n--- foo  # comment\n` → two documents `foo` (`L383`).
24. `---\na: b\n---\n` → two documents: `{a: b}` and null (`PUW8`).
25. `{ matches\n% : 20 }` after `---` → key `matches %` (`UT92`).

### Encoding and characters

26. `EF BB BF` `a: 1\n` → OK: `{a: 1}`, BOM skipped (kept in round-trip mode).
27. `- a\n` `U+FEFF` `- b\n` → error: BOM inside a document (Example 5.2).
28. `a\n...\n` `U+FEFF` `b\n` → OK: two documents (BOM at a document start).
29. `"a` `U+FEFF` `b"` → OK: string containing U+FEFF (quoted `nb-json`); plain `a` `U+FEFF` `b` → error.
30. `FF FE` + UTF-16LE `a: 1\n` → OK: `{a: 1}`. `61 00 3A 00 ...` (UTF-16LE, no BOM) → OK, detected by
    the null pattern. `00 00 FE FF` + UTF-32BE `[1]` → OK: `[1]`.
31. `a: b` `07` `c` (raw BEL) → error: non-printable. `"a` `07` `b"` → error too (C0 outside `nb-json`).
32. `a: b` `0C` `c` (raw form feed) → error. `"a\fb"` → OK: U+000C.
33. `a: b` `7F` `c` (raw DEL in plain) → error; `"b` `7F` `c"` → OK: string with U+007F (PyYAML
    **checked** rejects both).
34. `a: b` `C2 85` `c` (NEL) → 1.2: OK, one-line plain `b` U+0085 `c`; 1.1: two lines.
35. `a: b` `U+2028` `c` → 1.2: OK, one scalar; PyYAML **checked**: error (treats LS as a break).
36. `a: 1\rb: 2\r` (CR only) → OK: `{a: 1, b: 2}`. `a: |\r\n  x\r\n  y\r\n` → `{a: "x\ny\n"}`.
37. `a: b` `C3 28` (invalid UTF-8) → error: encoding, at the byte.
38. `a: é` vs `a: "\u00e9"` vs `a: "\xe9"` → the same value (`\x` is a code point, not a byte).

### Indentation and tabs

39. `a:\n→b: 1\n` → error: tab indentation (`4EJS`).
40. `foo:\n␣→bar\n` → OK: `{foo: bar}` (`DK95/0`).
41. `foo: "bar\n→→baz"\n` → error (`DK95/1`); `foo: "bar\n␣␣→baz"\n` → `{foo: "bar baz"}` (`DK95/2`).
42. `foo: 1\n→\nbar: 2\n` → OK (`DK95/4`). `foo:\n  a: 1\n  →b: 2\n` → error (`DK95/6`).
43. `-→-\n` → error (`Y79Y/4`); `-→-1\n` → `["-1"]` (`Y79Y/10`); `?→key:\n` → error (`Y79Y/8`).
44. `- foo:→ bar\n- - baz\n  -→baz\n` → `[{foo: bar}, [baz, baz]]` (`6BCT`).
45. `→[\n→]\n` → `[]` (`6CA3`). `→{}\n` → `{}` (`Q5MG`).
46. `x:\n - x\n  →x\n` → `{x: ["x x"]}` (`UV7Q`).
47. `- [\n→\n foo\n ]\n` → `[[foo]]`; `- [\n→foo,\n foo\n ]\n` → error (`Y79Y/2`, `/3`).
48. `key:\n  ok: 1\n wrong: 2\n` → error (`DMG6`). `key:\n   - ok\n   - also ok\n  - wrong\n` → error
    (`4HVU`).
49. `k1: v1\n k2: v2\n` → error (`EW3V`). `- key: value\n - item1\n` → error (`ZVH3`).
50. `one:\n- 2\n- 3\nfour: 5\n` → `{one: [2, 3], four: 5}` (`AZ63`).
51. `- - s1_i1\n  - s1_i2\n- s2\n` → `[[s1_i1, s1_i2], s2]` (`3ALJ`).
52. `- single multiline\n - sequence entry\n` → `["single multiline - sequence entry"]` (`AB8U`).
53. `flow: [a,\nb,\nc]\n` → error (`9C9N`). `k: {\n k\n :\n v\n }\n` → `{k: {k: v}}` (`VJP3/1`).
54. `k: [\n  a\n]\n` → error by the grammar (lenient: `{k: [a]}`, warning).
55. `quoted: "a\nb\nc"\n` → error (`QB6E`); `"a\nb\nc"` at the top level → `"a b c"`.
56. `seq:\n &anchor\n- a\n- b\n` → `{seq: &anchor [a, b]}` (`SKE5`); `seq:\n&anchor\n- a\n` → error (`G9HC`).
57. `key: &anchor\n !!map\n  a: b\n` → OK (`BU8L`); `key: &x\n!!map\n  a: b\n` → error (`H7J7`).
58. `key: - a\n     - b\n` → error (`5U3A`). `a: b: c: d\n` → error (`ZCZ6`).
59. `foo:\n  bar\ninvalid\n` → error (`236B`). `- item1\n&node\n- item2\n` → error (`GT5M`).
60. `[`×300 + `]`×300 → error at `MaxDepth = 256`, located at the 257th `[`; `- `×300 + `x` on one line →
    the same limit.

### Implicit and explicit keys

61. `"a\nb": 1\n` (escaped `\n`) → OK; `"c\n d": 1\n` (real break) → error (`7LBH`). Same for single
    quotes (`D49Q`) and plain (`G7JE`).
62. `x`×1024 + `: v` → OK; `x`×1025 + `: v` → error: implicit key over 1024 characters; `x`×1020 +
    `␣`×10 + `: v` → error (separation counts); `é`×1024 + `: v` → OK (characters, not bytes).
63. `{` + `"` + `x`×2000 + `"` + `: v}` → OK (no limit in flow mappings); `[` + `x`×2000 + `: v]` → error
    (single-pair implicit key).
64. `? a\n? b\nc:\n` → `{a: null, b: null, c: null}` (`7W2P`).
65. `: a\n: b\n` → events: two empty keys (`2JQS`); composed: error, duplicate null key.
66. `::\n` → `{":": null}` (`UKK6/1`). `- :\n` → `[{null: null}]` (`UKK6/0`). `- ? : x\n` → `[{{null: x}:
    null}]` (`M2N8/0`).
67. `[flow]: block\n` → `{[flow]: block}` (`LX3P`); `[23\n]: 42\n` → error (`C2SP`).
68. `? - Detroit Tigers\n  - Chicago cubs\n:\n  - 2001-07-23\n` → sequence key → sequence value (`M5DY`).
69. `---\n?\n- a\n- b\n:\n- c\n- d\n` → `{[a, b]: [c, d]}` (`6PBE`).
70. `- sun: yellow\n- ? earth: blue\n  : moon: white\n` → `[{sun: yellow}, {{earth: blue}: {moon: white}}]`
    (`V9D5`).
71. `? a\n  true\n: null\n  d\n? e\n  42\n` → `{"a true": "null d", "e 42": null}` (`JTV5`).
72. `&a a: &b b\n*b : *a\n` → `{a: b, b: a}` (`E76Z`).
73. `"top1" :␣\n  "key1" : &alias1 scalar1\n` → space before `:` after a quoted key is fine (`26DV`).
74. `a: 1\na: 2\n` → error by default (duplicate); `LastWins` → `{a: 2}`; PyYAML **checked** `{a: 2}`.
75. `1: a\n0x1: b\n` → Core: duplicate (both `!!int` 1). `"1": a\n1: b\n` → not duplicate. `a: 1\n"a": 2\n`
    → duplicate. `~: a\nnull: b\n` → duplicate.
76. `? [a, b]\n: 1\n? [a, b]\n: 2\n` → duplicate (structural equality) when collection keys are compared.

### Plain scalars

77. `a: b # c\n` → `{a: b}`; `a: b#c\n` → `{a: "b#c"}`; `a: b→# c\n` → `{a: b}` (`DC7X`).
78. `a:b\n` → the string `"a:b"`; `{a:1}` → `{"a:1": null}`; `{"a":1}` → `{a: 1}`.
79. `k:#foo\n &a !t s\n` → the single string `"k:#foo &a !t s"` (`3MYT`).
80. `key ends with two colons::: value\n` → `{"key ends with two colons::": value}` (`8CWC`).
81. `-foo: x\n?foo: y\n:foo: z\nthis is#not: a comment\n` → four string keys (`2EBW`).
82. `a!"#$%&'()*+,-./09:;<=>?@AZ[\]^_`az{|}~: safe\n` → that whole text is the key (`2EBW`).
83. `a: %Y-%m\n` → error: `%` cannot start a plain scalar (PyYAML **checked** errors too).
84. `a: @x\n`, `` a: `x `` → error: reserved indicators.
85. `a: !x\n` → `{a: <!x> ""}` (a tag, not a string). `a: &x\n` → anchored null. `a: *x\n` (no anchor) →
    error: undefined alias.
86. `- a?string\n- another ? string\n- [a?string]\n- {key?: value}\n` → `?` is content (`JR7V`).
87. `plain\value\with\backslashes\n` → backslashes literal (`4V8U`).
88. `a: b\n c\nd:\n e\n  f\n` → `{a: "b c", d: "e f"}` (`A984`).
89. `plain: a\n b\n\n c\n` → `{plain: "a b\nc"}` (`36F6`). `a\nb␣␣\n  c\nd\n\ne\n` → `"a b c d\ne"` (`9YRD`).
90. `key:\n  value\n  with\n  →\n  tabs\n` → `{key: "value with\ntabs"}` (`NB6Z`).
91. `this\n is\n  invalid: x\n` → error (`2CMS`). `key:\n  word1 word2\n  no: key\n` → error (`HU3P`).
92. `key: word1\n#  xxx\n  word2\n` → error (`8XDJ`). `word1  # comment\nword2\n` → error (`BS4K`).
93. `- bla"keks: foo\n- bla]keks: foo\n` → keys `bla"keks`, `bla]keks` (`AZW3`).
94. `key: value\nthis is #not a: key\n` → error (`GDY7`).
95. `[-]` → error (`YJV2`); `[:x]` → `[":x"]`, `[?x]` → `["?x"]` (`HM87`); `- :,\n` → `[":,"]` (`S7BG`).
96. `a: x,y\n` → `{a: "x,y"}`; `[x,y]` → `[x, y]`; `a: [x]y\n` → error.

### Quoted scalars

97. `'here''s to "quotes"'` → `here's to "quotes"` (`4GC6`).
98. `'foo: bar\': baz'` → `{"foo: bar\\": "baz'"}` (`6H3V`). `"foo: bar\": baz"` → one string (`4UYU`).
99. `"\."` → error (`55WF`); `"\'"` → error (`HRE5`); `"\x4"`, `"\u12"`, `"\U00110000"` → error.
100. `"a\/b"` → `a/b` (`3UYS`; a 1.1 parser rejects).
101. `"\x41\u0042\U00000043\0\a\b\e\v\f\r\N\_\L\P"` → `ABC` U+0000 U+0007 U+0008 U+001B U+000B U+000C
     U+000D U+0085 U+00A0 U+2028 U+2029.
102. `"\uD83D\uDE00"` → U+1F600 (recommended); `"\uD800"` → error (recommended; PyYAML **checked** keeps a
     lone surrogate).
103. `"inline\→tab"` (backslash + TAB) → `inline\ttab` (`KH5V/1`); `"\ "` → a space.
104. `"folded␣\nto a space,→\n␣\nto a line feed, or →\\\n \\ →non-content"` →
     `"folded to a space,\nto a line feed, or \t \tnon-content"` (`NP9H`).
105. `" 1st non-empty\n\n 2nd non-empty␣\n→3rd non-empty "` → `" 1st non-empty\n2nd non-empty 3rd non-empty "`
     (`7A4E`).
106. `"5 trailing→\n    tab"` → `"5 trailing tab"`; `"1 trailing\t\n    tab"` → `"1 trailing\t tab"`
     (`DE56`).
107. `a: '\n  '\nc: "\n  "\ne: '\n\n  '\n` → `{a: " ", c: " ", e: "\n"}` (`NAT4`).
108. `"a\` + `\n` + `    b"` → `"ab"`; `"a  \` + `\n` + `b"` → `"a  b"` (spaces before `\` kept).
109. `key: "missing closing quote\n` → error at end of input (`CQ3W`).
110. `key1: "quoted1"\nkey2: "quoted2" trailing content\n` → error (`Q4CL`, `JY7Z`).
111. `key: "value"# c\n` → error (`SU5Z`). `key: "value" # c\n` → OK.
112. `"foo\nbar:baz\tx \\$%^&*()x": 23\n'x\ny:z\tx $%^&*()x': 24\n` → quoted keys keep `\` literally only in
     the single-quoted one (`6SLA`).

### Block scalars

113. `|\n literal\n →text\n\n\n` → `"literal\n\ttext\n"` (`M9B4`). `>\n folded\n text\n\n\n` →
     `"folded text\n"` (`G992`).
114. `strip: |-\n  text\nclip: |\n  text\nkeep: |+\n  text\n` → `"text"`, `"text\n"`, `"text\n"` (`A6F9`).
115. `strip: >-\n\nclip: >\n\nkeep: |+\n\n` → `""`, `""`, `"\n"` (`K858`).
116. `--- |+\n ab\n␣\n␣␣\n...\n` → `"ab\n\n \n"` (`6FWR`). `--- |-\n ab\n␣\n␣\n...\n` → `"ab"` (`753E`).
117. `a: |\n ab\n␣\n cd\n ef\n␣\n\n...\n` → `{a: "ab\n\ncd\nef\n"}` (`M29M`).
118. `foo: |\n  x\n␣␣␣\n` → `{foo: "x\n \n"}` (`L24T`: the space line is content).
119. `|\n␣\n␣␣\n  literal\n␣␣␣\n␣␣\n  text\n\n # Comment\n` → `"\n\nliteral\n \n\ntext\n"` (`DWX9`).
120. `>\n ab\n cd\n␣\n ef\n\n\n gh\n` → `"ab cd\nef\n\ngh\n"` (`TS54`).
121. `>\n  foo␣\n␣\n  →␣bar\n\n  baz\n` → `"foo \n\n\t bar\n\nbaz\n"` (`MJS9`).
122. `- |\n detected\n- >\n␣\n␣␣\n  # detected\n- |1\n  explicit\n- >\n␣→\n detected\n` →
     `["detected\n", "\n\n# detected\n", " explicit\n", "\t\ndetected\n"]` (`R4YG`).
123. `a: >2\n   more indented\n  regular\n` → `{a: " more indented\nregular\n"}` (`F6MC`).
124. `- |2-\n  explicit indent and chomp\n- |-2\n  chomp and explicit indent\n` → both without final
     break (`D83L`).
125. `folded:\n   !foo\n  >1\n value\n` → `{folded: <!foo> "value\n"}` (`M5C3`: indicator relative to `n`).
126. `--- |0\n` and `--- |10\n` → error (`2G84`). `--- |1-∎` → `""`.
127. `block: |\n␣␣␣␣␣\n  more spaces at the beginning\n` → error (`W9L4`).
128. `empty block scalar: >\n␣\n␣␣\n␣␣␣\n # comment\n` → error (`S98Z`).
129. `--- >\nline1\n# no comment\nline3\n` → `"line1 # no comment line3\n"` (`DK3J`).
130. `foo: |\n→\nbar: 1\n` → error; `foo: |\n␣→\nbar: 1\n` → `{foo: "\t\n", bar: 1}` (`Y79Y/0`, `/1`).
131. `folded: > first line\n  second line\n` → error (`S4GJ`). `block: ># c\n  x\n` → error (`X4QW`).
132. `a: | # c\n  # not a comment\n` → `{a: "# not a comment\n"}`.
133. `--- |1\n␣text\n` → grammar: `" text\n"` (warning); libyaml-style: `"text\n"`.
134. `a: |\n  text∎` → `{a: "text\n"}`: the end of input ends the last line as a line break would, as the
     yaml-test-suite (L24T/01, JEF9/02) and eemeli/yaml read it (PyYAML gives `"text"`, as the grammar's
     `b-chomped-last` would); `a: |+\n  text\n\n∎` → `"text\n\n"`.

### Flow collections

135. `[a, b, ]` → `[a, b]`; `{a: 1, }` → `{a: 1}`; `[ , a]` → error (`9MAG`); `[a, , ]` → error (`CTN5`).
136. `[ a, b, c ] ]` → error (`4H7K`); `[ [ a, b, c ]` → error (`6JTT`).
137. `{ foo: 1\n bar: 2 }` → error: missing comma (`T833`). `key: [ word1\n#  xxx\n  word2 ]` → error (`CML9`).
138. `[ word1\n# comment\n, word2]` → `[word1, word2]` (`7TMG`).
139. `{\nunquoted : "separate",\nhttp://foo.com,\nomitted value:,\n}` → `{unquoted: separate,
     "http://foo.com": null, "omitted value": null}` (`4ABK`).
140. `- { "key":value }\n- { "key"::value }\n` → `[{key: value}, {key: ":value"}]` (`5T43`).
141. `{x: :x}` → `{x: ":x"}` (`58MP`). `{url: http://e.org}` → OK (`UDM2`).
142. `{ ? foo :, : bar }` → `{foo: null, null: bar}` (`FRK4`). `{ ?foo: bar }` → `{"?foo": bar}` (`652Z`).
143. `[ a: b, c ]` → `[{a: b}, c]`; `[\n? foo\n bar : baz\n]` → `[{"foo bar": baz}]` (`CT4Q`).
144. `[ key\n  : value ]` → error (`DK4H`); `{foo\n: bar}` → `{foo: bar}` (`4MUZ/2`).
145. `{ "foo" # comment\n  :bar }` → `{foo: bar}` (`K3WX`).
146. `- { multi\n  line, a: b}` → `[{"multi line": null, a: b}]` (`8KB6`).
147. `[ a, b, c, ]#invalid` → error (`9JBA`). `[ a, b, c,#invalid\n]` → error (`CVW2`).
148. `---\n[\n  [ a, [ [[b,c]]: d, e]]: 23\n]\n` → nested complex keys (`4FJ6`).
149. `x: { y: z }in: valid\n` → error (`62EZ`). `- { y: z }- invalid\n` → error (`P2EQ`).

### Anchors, aliases, tags

150. `First: &anchor Foo\nSecond: *anchor\nOverride: &anchor Bar\nReuse: *anchor\n` → `Reuse` is `Bar`
     (`3GZX`).
151. `a: &a [*a]` → OK: cyclic sequence (PyYAML **checked** `{a: [[...]]}`); JSON export or typed mapping
     → error "cyclic alias". `&m {self: *m}` → OK, cyclic.
152. `key1: &a value\nkey2: &b *a\n` → error (`SR86`). `&b *alias : value2` → error (`SU74`).
153. `top1: &node1\n  &k1 key1: val1\ntop2: &node2\n  &v2 val2\n` → error: two anchors on one node (`4JVG`).
154. `&anchor - sequence entry\n` → error (`SY6V`).
155. `a: &:@*!$"<foo>: scalar a\nb: *:@*!$"<foo>:\n` → anchor `:@*!$"<foo>:` (`W5VH`).
156. `&a: key: &a value\nfoo:\n  *a:\n` → `{key: value, foo: key}`: the anchor and alias are named `a:`
     (`2SXE`).
157. `- &😁 unicode anchor\n` → OK (`8XYN`).
158. `! a` → `<!> a` → `!!str` (`8MK2`); `- "12"\n- 12\n- ! 12\n` → `["12", 12, "12"]` (`S4JQ`); `!\n` →
     empty `!!str` (`UKK6/2`).
159. `!<tag:yaml.org,2002:str> foo :\n  !<!bar> baz\n` → verbatim tags (`7FWL`); `!<!> foo` and
     `!<$:?> bar` → error (Example 6.25).
160. `%TAG !e! tag:example,2000:app/\n---\n- !e! foo\n` → error: empty suffix; `- !h!bar baz` → error:
     undeclared handle (Example 6.27).
161. `!invalid{}tag scalar` → error (`LHL4`); `- !!str, xxx` → error (`U99R`).
162. `%TAG !! tag:example.com,2000:app/\n---\n!!int 1 - 3\n` → `<tag:example.com,2000:app/int> "1 - 3"` (`P76L`).
163. `%TAG !m! !my-\n--- !m!light fluorescent\n` → local tag `!my-light` (`5TYM`). `!foo%21bar x` → tag
     `!foo!bar` (decoded, as the suite's 6CK3 expects; see section 1).
164. `- !!str\n-\n  !!null : a\n  b: !!str\n- !!str : !!null\n` → tagged empty scalars (`FH7J`).
165. `!!int "42"` → 42; `!!str 42` → `"42"`; `!!int abc` → error at construction; `!!bool yes` (Core) → error.
166. `x: !!python/object/apply:os.system ["echo hi"]` → OK as data: a sequence with that tag; nothing runs.
167. `&a1\n!!str\nscalar1\n` → properties on separate lines (`9KAX`).

### Schemas

168. `null`, `Null`, `NULL`, `~`, empty → Core null; `nULL` → string; JSON: only `null`, empty → error.
169. `true`, `True`, `TRUE`, `false` → bool; `yes`, `no`, `on`, `off`, `y`, `n`, `Yes`, `OFF` → Core string,
     1.1 bool (PyYAML **checked**: `y`/`n` stay strings).
170. `country: NO` → Core `"NO"`, 1.1 `false`. `on: push` → Core `{on: push}`, PyYAML `{True: push}`.
171. `0123` → Core 123, 1.1 83 (octal); `08` → Core 8, 1.1 string; JSON → error.
172. `0o17` → Core 15, PyYAML `"0o17"`; `0O17` → Core string. `0x1F` → 31; `0X1F`, `-0x1F` → Core string.
173. `+12` → Core 12, JSON error. `-0` → Core int 0; `-0.0` → float −0.0.
174. `1_000` → Core string, 1.1 1000. `0b101` → Core string, 1.1 5.
175. `1:20` → Core string, 1.1 80; `22:22` → 1.1 1342; `190:20:30` → 1.1 685230.
176. `1e3` → Core 1000.0, PyYAML string; `1.` → float 1.0; `.5` → 0.5; `.` → string; `1.0.0` → string.
177. `.inf`, `-.Inf`, `+.INF` → ±infinity; `.nan`, `.NaN` → NaN; `-.nan`, `nan`, `inf` → Core string.
178. `version: 1.10` → float 1.1 in every schema (quote it); typed mapping into `String` → `"1.10"`.
179. `2001-12-14` → Core string; 1.1 timestamp (PyYAML `date(2001, 12, 14)`).
180. `123456789012345678901234567890` → `!!int`, kept exactly as text (big int); into `int64` → error.
181. `'true'`, `"1"`, `|\n  1\n` → always strings (non-plain).
182. `base: &b {x: 1, y: 2}\nd:\n  <<: *b\n  y: 3\n` → merge on: `d = {x: 1, y: 3}`; merge off:
     `d = {"<<": {x: 1, y: 2}, y: 3}`.
183. `<<: [*a, *b]` with `a: {x: 1}`, `b: {x: 2, y: 2}` → `{x: 1, y: 2}` (earlier wins).
184. `"<<": *b` → an ordinary key `<<`. `<<: 1` → error with merging on.

### Comments

185. `key:    # Comment\n  value\n` → `{key: value}` (`5NYZ`); `key:    # Comment\n        # lines\n  value\n`
     → same (`P94K`).
186. `? key\n# comment\n: value\n` → `{key: value}` (`X8DW`).
187. `a: "double\n  quotes" # lala\nb: plain\n value  # lala\nc  : #lala\n  d\n? # lala\n - seq1\n: # lala\n
     - #lala\n  seq2\n` → `{a: "double quotes", b: "plain value", c: d, [seq1]: [seq2]}` (`XW4D`).
188. `  # Comment\n␣␣␣\n\n\n` → no documents (`8G76`).
189. `- # Empty\n- |\n block node\n` → `[null, "block node\n"]` (`W42U`).
190. Round trip of `a: 1  # one\n\n# lead\nb: [x,  y]   # flow\n` → byte-identical output; after setting
     `a` to 2 only `1` changes.

### Emitter

191. Strings `yes`, `No`, `on`, `y`, `~`, `null`, `true`, `123`, `0o7`, `0x1`, `1e3`, `.5`, `1:20`, `0123`,
     `1_000`, `2001-12-14`, `<<`, `` → emitted quoted (`'yes'`, `''`, ...).
192. Strings `-`, `- a`, `?`, `: x`, `#x`, `x #y`, `x: y`, `x:`, `@x`, `%x`, `!x`, `&x`, `*x`, `[x`, `{x`,
     `|x`, `>x`, `'x`, `"x`, `---`, `...`, ` a`, `a ` → quoted; `x#y`, `a:b`, `-1x`, `é` → plain.
193. `"a\nb"` → `|-\n  a\n  b`; `"a\nb\n"` → `|\n  a\n  b`; `"a\n\n"` → `|+`; `" a\nb"` → `|2-` (or
     double-quoted); `"a\u0007"` → `"a\a"`; `"a\u2028b"` → `"a\Lb"`.
194. Float 1.0 → `1.0`; 1e20 → `1.0e+20` (or `100000000000000000000.0`); +∞ → `.inf`; NaN → `.nan`.
195. Shared node → `&id001` on first occurrence, `*id001` after; a cyclic node → anchor plus alias inside
     itself; reread events equal the original events.
