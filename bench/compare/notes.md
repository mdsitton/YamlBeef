## Notes

**Inputs** (gen-inputs.py has the details, sources and licenses; every input is valid YAML 1.2 and
YAML 1.1 alike):

- **Real-world:** **k8s**, 1.9 MB: Argo CD v3.5.3's install.yaml, 59 manifests (Apache-2.0).
  **openapi**, 1.5 MB: Twilio's API v2010 OpenAPI description (MIT). **helm**, 219 KB:
  kube-prometheus-stack's values.yaml, mostly comments (Apache-2.0). **compose**, 25 KB: 39
  docker/awesome-compose files in one stream (CC0). **ansible**, 79 KB: 127 documents from
  geerlingguy/ansible-for-devops (MIT); it uses yes/no, so YAML 1.1 and 1.2 Core resolve it
  differently. **workflows**, 388 KB: a batch of 173 actions/starter-workflows files (MIT).
- **Generated:** **config** 2.0 MB (block style, comments). **flow** 1.3 MB (indented JSON plus one-line
  flow mappings). **text** 1.0 MB (block scalars with every chomping indicator, explicit indentation
  and more-indented lines; multi-line plain and quoted scalars). **anchors** 1.0 MB (anchors and
  aliases). **multidoc** 1.0 MB (2,025 small documents). **deep** 0.5 MB (block nesting to depth 64,
  flow to 32). **small** 1.0 MB (a batch of 3,910 small files). **deployments** 1.5 MB (767
  Kubernetes-Deployment-like documents, the typed track's input).

**Check lines** (reference.py): events and text trees are counted over scalar text, and native values
over resolved values with aliases expanded. Libraries differ on YAML 1.1 and 1.2 resolution, so
reference.py prints a YAML 1.2 Core value line and, where it differs, a YAML 1.1 one (PyYAML's). A
harness passes on either. The generated inputs are written so the two agree. The "schema matched"
tables say which line each implementation matched on ansible, the one input where they differ. A
library that resolves some scalars one way and others the other way (1.2 booleans with 1.1 octal, for
example) matches neither line and FAILs that input. Emit, roundtrip and preserve parse the emitted
text again with the same library and compare that, so an emitter that changes a value FAILs.

**Implementations** (pinned in fetch.sh and the harness manifests; each harness's header comment says
exactly what its columns time):

- **C** (from source, -O3, generic x86-64):
  - libyaml 0.2.5.
    - tree = yaml_parser_load's document.
    - emit = re-emitting the input's recorded events, built with yaml_*_event_initialize on every run,
      because yaml_emitter_dump destroys the document it writes.
  - libfyaml 0.9.6 (v1.0.0-beta2 is a prerelease and has the same parser bug).
    - Its CMake build adds its own -O2.
    - preserve uses FYPCF_PARSE_COMMENTS and FYECF_OUTPUT_COMMENTS, both marked experimental.
- **C++:**
  - rapidyaml 0.16.0, the single-header release.
    - One reused Parser and a new Tree per stream.
    - typed reads the Tree into structs.
    - preserve keeps scalar and flow styles but drops comments.
  - yaml-cpp 0.9.0: EventHandler, Node (LoadAll), Emitter, and typed through as<T>/convert<>.
  - Glaze v9.0.0 (header-only, C++23), its YAML reader and writer (`glaze/yaml.hpp`).
    - native = `glz::generic` (doubles, strings, bools, ordered maps); typed = the Deployment structs
      through `glz::meta` reflection; emit = `write_yaml` of every document after a `---`.
    - Its reader takes one document: it stops at the next `---` and reports how far it read
      (`error_ctx::count`), so the harness reads a stream document by document from that offset,
      stepping over a `...` line. Its docs list no multi-document streams and no merge keys.
    - No event API and no style-keeping tree: events, tree and preserve are n/a; the suite is
      accept/reject through the generic reader.
- **Rust 1.98.1:**
  - saphyr 0.1.0 and saphyr-parser 0.1.0. Yaml resolves scalars, so the tree prints a value line.
  - yaml-rust2 0.13.0.
  - serde_yaml 0.9.34+deprecated (archived; a legacy baseline built on unsafe-libyaml).
  - serde-saphyr 1.3.0 (typed only; it parses with its own granit-parser).
- **Go 1.27.1:**
  - go.yaml.in/yaml/v4 v4.0.0-rc.6 (Loader/Dumper with WithV4Defaults).
  - gopkg.in/yaml.v3 v3.0.1 (legacy baseline).
  - goccy/go-yaml v1.19.2. Its tree is the typed AST; preserve = ParseComments + File.String().
  - None of the three has a public event API.
- **Java** (OpenJDK 27; input decoded to a String outside the timing, except Jackson, which decodes
  the bytes itself):
  - SnakeYAML Engine 3.2: its CoreSchema is set for load and dump (its default is the JSON schema).
  - SnakeYAML 2.7.
  - Raised limits for both: the 50-alias limit for collections, SnakeYAML's nesting depth of 50 and
    the 3 MB code-point limit. With their defaults they reject anchors (and SnakeYAML rejects deep).
  - Jackson 3.2.3 YAML, running on the SnakeYAML Engine 3.0.1 it is built against.
    - It reads through YAMLAnchorReplayingFactory, its own alias-expanding factory; the plain
      YAMLMapper turns `*x` into the string "x".
    - tree = JsonNode, native = Object, typed = POJOs.
- **C#** (.NET 10): YamlDotNet 18.1.0.
  - Parser for events, YamlStream for the tree.
  - native = Deserializer into object with WithAttemptingUnquotedStringTypeDeserialization (without
    it every scalar stays a string).
  - emit/roundtrip = YamlStream.Save with assignAnchors: false. The default anchors every scalar equal
    to another and writes output its own parser rejects.
- **Python 3.14** (input decoded outside the timing):
  - PyYAML 6.0.3. The wheel bundles LibYAML 0.2.5: (C) = CParser/CSafeLoader/CSafeDumper, the others
    are pure Python.
  - ruamel.yaml 0.19.1 with ruamel.yaml.clib 0.2.15.
    - safe = typ='safe', with the C parser and emitter.
    - round-trip = the default YAML() with preserve_quotes; its CommentedMap tree counts in the tree
      track.
    - parse = the pure-Python round-trip parser's events.
- **JavaScript** (Node 26.10.0):
  - js-yaml 5.4.2, a rewrite with an event API (parseEvents) and an AST (eventsToAst).
  - yaml (eemeli) 2.9.1.
    - Document = parseAllDocuments; native = toJS with no alias-count limit (the default of 100
      rejects anchors).
    - emit = YAML.stringify of the JS values; preserve = Document.toString.
    - Its Lexer/Parser give a concrete syntax tree, not events, so there is no events column.
- **Perl 5.42:**
  - YAML::XS v0.910.0 (bundles LibYAML 0.2.5).
  - YAML::PP v0.41.0 (pure Perl, Core schema).
  - YAML::PP::LibYAML 0.005 with YAML::LibYAML::API v0.14.0.
- **Lua:** lyaml 6.2.9 against the pinned libyaml, on LuaJIT 2.1 and on Lua 5.5.1.
  - lyaml's compatibility code stops at Lua 5.4; the 5.5 build defines lua_objlen and lua_strlen as
    lua_rawlen.
  - YAML 1.1 resolution.
- **Zig 0.16.0:** zig-yaml at main e5cf8ac (0.3.0-dev; the 0.2.0 tag does not build with Zig 0.16).
  - Typed is n/a: its struct mapping cannot express string-keyed maps.
- **Beef:** no YAML parser written in Beef exists (docs/implementation-survey.md). The only hit,
  beef-wrap/libyaml-beef, binds libyaml with a broken ABI and is not a Beef implementation. YamlBeef
  (this repository; BeefBuild 0.43.6, Release, `beef/`, built by `build.sh beef`) has the events
  (`YamlReader`: every event, each value decoded, every check on), tree (`YamlStream.Read`: every
  document into a `YamlDocument`, duplicate keys checked as values; one stream read again per run) and
  suite columns, measured with `ONLY='YamlBeef.*'`; plot.py makes them the baselines. Its emit, round
  trip, preserve and typed columns come with its later phases.

**Why cells fail** (every input is valid; FAIL = rejected, crashed, or a check that differs. Each was
traced to the library, not the harness):

- **libfyaml 0.9.6** rejects a valid empty sequence item at its parent key's indentation followed by
  a dedent of more than one level (`a:\n  b:\n  -\nd: 1\n`). This hits config, anchors, multidoc, deep
  and small. deep also exceeds its default maximum depth of 64. Its emitter adds a newline to `>+`
  scalars (text). Its comment-preserving output does not parse for helm and ansible and is wrong for
  workflows.
- **yaml-cpp:**
  - Drops one trailing line break of `>+` folded scalars (text).
  - LoadAll stops at the first `--- null` document (multidoc: 1,842 of 2,025 documents).
- **Glaze v9.0.0:**
  - Rejects a plain scalar that starts with `~` followed by more text (`path: ~/.cabal`, a string):
    workflows. Its writer emits such strings plain, so emit and roundtrip of ansible
    (`dest: ~/kube-flannel-vagrant.yml`) write text its own reader rejects.
  - Rejects a comment line between a bare `-` and the item's block mapping (`-\n  # c\n  k: v\n`;
    `- # c` on the dash line is fine): config, multidoc and small.
  - deep exceeds its maximum recursion depth.
- **saphyr 0.1.0** reads an empty value (`key:`) as the string "" instead of null, which hits every
  input with an empty value.
- **serde_yaml** reads `True` as a string (ansible).
- **yaml.v4, yaml.v3 and goccy** resolve booleans the 1.2 way but `0644` as 1.1 octal (ansible,
  native).
- **goccy:**
  - Its parser turns a null sequence item followed by a sibling key into a mapping (anchors, config,
    deep, multidoc, small).
  - Its parser folds comment lines inside a multi-line plain scalar into the value (workflows).
  - Its emitter writes floats like 5e+14 without a decimal point, which it reads back as strings.
  - Its emitter writes text.yaml in a form its own parser rejects.
- **Jackson 3.2.3 YAML:**
  - SnakeYAML Engine 3.0.1 throws IndexOutOfBoundsException when a surrogate pair straddles its
    1024-character buffer (flow, anchors, multidoc; openapi and deployments on re-reading emitted
    text).
  - The anchor-replaying parser takes any `<<` scalar, even a quoted value, as a merge key (config,
    text, deep, small).
  - It resolves only lowercase true/false/null, so `~`, `True` and `0x1F` stay strings (helm,
    ansible).
- **YamlDotNet native** turns fractions into 32-bit floats (every input with fractions) and leaves
  `0o17` a string.
- **YAML::XS** treats only lowercase true/false as booleans (ansible).
- **lyaml:**
  - Its sexagesimal regex is looser than YAML 1.1's: `80:80` becomes 4880 (compose).
  - It dumps every empty table as `[]` (emit/roundtrip on every input with an empty mapping).
- **zig-yaml** has no block scalars, anchors, empty values or `\t` escapes and fails every input.
- **Emitters that change what they write**, on the text input:
  - libyaml and PyYAML (C): folded scalars with more-indented or tab lines.
  - rapidyaml: folded continuation lines without indentation.
  - yaml.v4: a block scalar its scanner rejects.
  - yaml.v3: output that cannot be read back (also workflows).
  - eemeli/yaml: re-folds more-indented lines wrongly.
  - YAML::PP writes floats of 1e15 and above as `6e+19.0` or `'1.5e+15'`, so they read back as strings
    (config, flow, anchors, multidoc, deep, small).
- **Emitters that change what they write**, on the deep input:
  - SnakeYAML and pure-Python PyYAML write stray `\ ` escapes when they fold long double-quoted
    strings at deep indentation; SnakeYAML Engine fails the same input too.
  - rapidyaml's own parser rejects its emitted text (max depth).
  - eemeli/yaml writes `undefined` into a string.
- **Preserving round trips:** none is byte-identical on any input; every library re-indents or
  respaces.
  - ruamel.yaml collapses two spaces after a period when it re-folds (openapi).

**Correctness track** (suite.py): "event streams matched" counts valid cases whose events equal
test.event line for line. Only implementations with an event API have that column. saphyr-parser's
and yaml-rust2's events give anchors as numbers and say neither whether a collection is in flow style
nor whether a document marker is explicit. Their suite adapter rebuilds those details from the source
text, so their event counts are a lower bound on the libraries' real conformance.

**Not included:**
- go-yaml events (internal parser).
- eemeli/yaml events (concrete syntax tree, not events).
- zig-yaml typed (above).
- libyaml-beef (not a Beef implementation).
- Languages without a toolchain here: Ruby (Psych), PHP (symfony/yaml, ext-yaml), Swift (Yams), Dart
  (package:yaml), Scala/Clojure (beyond the Java libraries), Elixir/Erlang (yamerl, yaml_elixir), R
  (yaml), Haskell (HsYAML), Nim (NimYAML), D (dyaml).

**Peak RSS** is the whole process (runtime, the input and garbage the collector has not yet
reclaimed), so for the JVM and .NET it mostly reflects heap sizing.
