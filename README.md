# YamlBeef

A YAML 1.2 parser and writer for the [Beef programming language](https://www.beeflang.org/). It reads
configuration and data files into a document or straight into your own types, and edits hand-written
files without disturbing their comments or layout.

- **Correct.** Passes all 402 cases of the [YAML test suite](https://github.com/yaml/yaml-test-suite),
  from memory and from streams.
- **Keeps your files intact.** With `PreserveStyle`, a file is written back byte for byte, with only
  your edits changed.
- **Typed.** `[YamlObject]` generates reading and writing for your classes and structs at compile time.
- **Fast.** Parses events about 3× as fast as libyaml, and builds documents 2.7× as fast
  ([Performance](#performance)).
- **Clear errors.** Line, column and a message that says what was expected; it can also report every
  error in a file, for editors and linters.
- **Safe on untrusted input.** Limits on size, depth and alias expansion, in one preset.

Built on [FormatCore](https://github.com/mdsitton/FormatCore). See
[docs/architecture.md](docs/architecture.md) and [docs/status.md](docs/status.md).

## Installation

Add YamlBeef to your workspace and to the project that uses it (a local `{Path = "../YamlBeef"}`
works too):

```toml
# BeefSpace.toml
[Projects]
MyApp = {Path = "."}
YamlBeef = {Git = "https://github.com/mdsitton/YamlBeef.git"}
```

```toml
# BeefProj.toml
[Dependencies]
corlib = "*"
YamlBeef = {Git = "https://github.com/mdsitton/YamlBeef.git"}
```

BeefBuild fetches [FormatCore](https://github.com/mdsitton/FormatCore) automatically on the first
build. Linux x64 and Windows x64 are both tested.

## Quick start

Given this `config.yaml`:

```yaml
# Deployed by CI
server:
  host: example.com   # public name
  port: 8080
  tags: [web, "eu"]
logging: {level: info}
```

read it into a document and look values up:

```beef
using YamlBeef;

let document = scope YamlDocument();
if (document.ReadFile("config.yaml") case .Err(let error))
{
	Console.Error.WriteLine($"{error}");             // config.yaml:4:9: ...
	return;
}

let server = document.Root["server"];
StringView host = server["host"].GetString("localhost");
int64 port = server["port"].GetInt64(80);            // 80 if it is missing or not an integer
Console.WriteLine($"{host}:{port}");                 // example.com:8080
for (let tag in server["tags"].Children)
	Console.WriteLine(tag.Value);
```

Errors own nothing and need no cleanup. In a method that returns `Result<void, YamlParseError>`,
`Try!(document.ReadFile("config.yaml"))` passes them on, as the examples below do.

## Reading documents

`YamlDocument` reads text (`Read`), a `Stream` (`Read`) or a file (`ReadFile`). Looking up something
that is not there gives an invalid node rather than a crash, so lookups chain safely:

```beef
let server = document.Root["server"];

if (server["port"].TryGetInt64(let port))            // also TryGetString, TryGetBool, TryGetDouble, ...
	Console.WriteLine($"port {port}");
if (!server["tls"]["certificate"].IsValid)
	Console.WriteLine("no certificate");

for (let entry in server.Entries)                    // a mapping's entries, in order
	Console.WriteLine($"{entry.Key.Value} is a {entry.Value.Type}");

if (server["port"].TryGetPosition(let line, let column))
	Console.WriteLine($"the port is set at {line}:{column}");
```

Nodes and the text they return belong to the document: they are valid until it is read again, cleared
or deleted.

**Several documents in one file**, separated by `---`, are read with `YamlStream`:

```beef
let stream = scope YamlStream();
Try!(stream.ReadFile("manifests.yaml"));
for (let manifest in stream.Documents)
	Console.WriteLine(manifest.Root["kind"].Value);
```

**Settings** are passed as a `YamlReadConfig`, for example
`document.Read(text, .() { Schema = .Yaml11, DuplicateKeys = .LastWins })`:

| Setting | Default | What it does |
|---|---|---|
| `Schema` | `.Core` | How unquoted values get their types: `.Core` (YAML 1.2), `.Json`, `.Failsafe` (every scalar is a string) or `.Yaml11` |
| `DuplicateKeys` | `.Error` | `.LastWins`, `.FirstWins` or `.KeepAll` accept a repeated key |
| `MergeKeys` | on | Applies `<<: *base` in lookups, JSON and typed reads |
| `PreserveStyle` | off | Keeps the source, so that edits leave the rest of the file as it was |
| `Lenient` | off | Accepts under-indented flow collections and quoted strings, as libyaml does |
| `CollectErrors` | off | Reads on after an error and lists them all in `document.Errors` |
| `Yaml11Directive` | on | Reads a document that declares `%YAML 1.1` with the YAML 1.1 types |

The [limits](#untrusted-input) are settings too.

## Editing files

Read with `PreserveStyle`, change what you need, and write it back:

```beef
let document = scope YamlDocument();
Try!(document.ReadFile("config.yaml", .() { PreserveStyle = true }));

let server = document.Root["server"];
server["port"].SetInt(9090);
server["tags"].Add().SetString("prod");
server.Set("timeout").SetInt(30);                    // finds the key, or adds it
server["timeout"].SetComment("seconds");
document.Root.RemoveKey("logging");

let text = scope String();
Try!(document.Write(text));
File.WriteAllText("config.yaml", text);
```

Everything that was not edited stays exactly as it was:

```yaml
# Deployed by CI
server:
  host: example.com   # public name
  port: 9090
  tags: [web, "eu", prod]
  timeout: 30 # seconds
```

There are also `InsertBefore`, `InsertAfter`, `Remove` and `Rename`, and methods for comments, tags,
anchors, aliases and collection styles. Three things to know:

- `Set` and `RemoveKey` change only a mapping's own entries. One that comes from a merge
  (`<<: *base`) is changed where it is written, so other users of `base` are not affected by accident.
- `SetComment` and `SetCommentBefore` return `false` where a comment has no place, such as inside a
  flow collection.
- `SetAlias` and `SetAnchor` return an invalid node, and change nothing, when the edit would leave an
  alias pointing at the wrong node.

## Typed reading and writing

`[YamlObject]` maps a class or struct to a mapping, with code generated at compile time. Given
`app.yaml`:

```yaml
name: api
log-level: warn
db:
  url: postgres://localhost/app
tags: [web, eu]
limits:
  requests: 1000
  burst: 50
```

declare matching Beef types and read, update and write it back:

```beef
enum LogLevel { Debug, Info, Warn }

[YamlObject(Naming = .SnakeCase)]                    // PoolSize <-> pool_size
class Database
{
	public String Url ~ delete _;
	public int32 PoolSize = 4;                       // kept when the key is missing
}

[YamlObject(Naming = .SnakeCase)]
class Config
{
	[YamlRequired]
	public String Name ~ delete _;

	public uint16 Port = 8080;                       // range-checked

	[YamlName("log-level")]
	public LogLevel Level = .Info;

	public Database Db ~ delete _;                   // a nested mapping
	public List<String> Tags ~ DeleteContainerAndItems!(_);
	public Dictionary<String, int32> Limits ~ DeleteDictionaryAndKeys!(_);

	[YamlIgnore]
	public int CacheHits;
}
```

```beef
let config = scope Config();
Try!(YamlSerializer.ReadFile("app.yaml", config));
config.Port = 9090;
Try!(YamlSerializer.WriteFile(config, "app.yaml"));
```

Written YAML (`app.yaml`):

```yaml
name: api
port: 9090
log-level: warn
db:
  url: postgres://localhost/app
  pool_size: 4
tags:
- web
- eu
limits:
  requests: 1000
  burst: 50
```

An error (such as `pool_size: many` on line 5) names the file, the position and the path to the
value:

```
app.yaml:5:14: /db/pool_size: Expected an integer, found a string (`many`)
```

Fields can be bools, numbers, `String`, enums, `YamlTimestamp`, `YamlBinary`, other `[YamlObject]`
types, optional values (`int32?`), and `List` and `Dictionary` of these. `YamlSerializer` also reads
from one node of a document (`Read(document.Root["db"], database)`) and every document of a stream
into a list (`ReadAll`).

| Attribute | What it does |
|---|---|
| `[YamlObject(Naming = ...)]` | How field and enum names are written: `.CamelCase`, `.PascalCase`, `.SnakeCase`, `.KebabCase`, `.Lower`, or as declared |
| `[YamlObject(Strict = true)]` | A key that no field takes is an error |
| `[YamlObject(OmitNulls = true)]` | Fields that are null are left out when writing |
| `[YamlName("key")]`, `[YamlAlias("old")]` | The field's key, and other keys accepted when reading |
| `[YamlRequired]`, `[YamlIgnore]` | The key must be there; the field is skipped |
| `[YamlUseConverter(typeof(...))]` | Reads and writes this field with your own converter |

**Class hierarchies** are told apart by a key, or by a tag such as `!circle` with
`Discriminator = "!"`:

```beef
[YamlObject(Discriminator = "kind", Naming = .SnakeCase)]
abstract class Shape
{
}

[YamlObject(Naming = .SnakeCase)]
class Circle : Shape
{
	public float Radius;
}

[YamlObject(TypeName = "box")]
class Rectangle : Shape
{
	public float width, height;
}

[YamlObject(Naming = .SnakeCase)]
class Drawing
{
	public List<Shape> Shapes ~ DeleteContainerAndItems!(_);
}
```

Input YAML (the discriminator key can appear anywhere in the mapping):

```yaml
shapes:
- kind: circle
  radius: 2.5
- {width: 3, height: 4, kind: box}
```

Written YAML (`YamlSerializer.Write(drawing, output)` writes the discriminator first; with
`Discriminator = "!"`, mappings carry local tags such as `!circle` and `!box` instead):

```yaml
shapes:
- kind: circle
  radius: 2.5
- kind: box
  width: 3.0
  height: 4.0
```

**Converters** handle types you cannot annotate, everywhere they are used:

```beef
[YamlConverter(typeof(Vector3))]
struct Vector3Yaml : IYamlConverter<Vector3>
{
	public static Result<void, YamlParseError> Read(YamlNode node, ref Vector3 target)
	{
		if (node.Count != 3 || !node[0].TryGetFloat(out target.X) ||
			!node[1].TryGetFloat(out target.Y) || !node[2].TryGetFloat(out target.Z))
			return .Err(YamlBind.Invalid(node, "Expected [x, y, z]"));
		return .Ok;
	}

	public static void Write(Vector3 value, YamlWriter writer)
	{
		writer.StartSequence(.Flow);
		writer.Scalar(scope $"{value.X}", .Plain);
		writer.Scalar(scope $"{value.Y}", .Plain);
		writer.Scalar(scope $"{value.Z}", .Plain);
		writer.EndSequence();
	}
}
```

## Writing YAML and JSON

Build a document, and write it as YAML or JSON:

```beef
let document = scope YamlDocument();
let root = document.CreateRoot().SetMapping();
root.Add("name").SetString("demo");
root.Add("version").SetString("1.10");               // written "1.10", so it stays a string
let ports = root.Add("ports").SetSequence();
ports.Add().SetInt(80);
ports.Add().SetInt(443);

let yaml = scope String();
Try!(document.Write(yaml, .() { IndentSequences = true, Quotes = .Double }));

let json = scope String();
Try!(document.WriteJson(json));                      // {"name":"demo","version":"1.10","ports":[80,443]}
```

Strings are written plain where they read back as the same string, and quoted where a YAML 1.2 or 1.1
reader would take them for something else (`yes`, `0123`, `2001-12-14`). `YamlWriteOptions` sets the
indentation, quotes, line width and line breaks.

`YamlWriter` writes without a document, one event at a time.

## Reading events

`YamlReader` goes through YAML without building a document, from text or from a `Stream` that is never
loaded whole:

```beef
let reader = scope YamlReader(text);
while (true)
{
	switch (Try!(reader.Next()))
	{
	case .Scalar:    Console.WriteLine(reader.Value);
	case .StreamEnd: return .Ok;
	default:
	}
}
```

## Untrusted input

`YamlReadConfig.Untrusted` limits what a hostile file can cost. Start from it and adjust, or set the
limits you need on a default config:

```beef
var config = YamlReadConfig.Untrusted;
config.MaxInputBytes = 1024 * 1024;
Try!(document.Read(text, config));                   // ResourceLimitExceeded when over a limit
```

| Limit | Default | `Untrusted` | Applies to |
|---|---:|---:|---|
| `MaxInputBytes` | none | 64 MiB | The whole input |
| `MaxDepth` | 512 | 128 | Nested mappings and sequences |
| `MaxNodes` | none | 1,000,000 | Nodes of one document |
| `MaxDocuments` | none | 1,000 | Documents of a stream |
| `MaxScalarBytes` | none | 1 MiB | One value's text |
| `MaxTokenBytes` | none | 1 MiB | What a `Stream` read holds in memory for one construct |
| `MaxAliasExpansion` | automatic | 100,000 | Nodes copied through aliases ("billion laughs") |
| `MaxTypedDepth` | 512 | 512 | Nested objects in typed reads |
| `MaxRadixDigits` | 4,096 | 4,096 | Digits of a hexadecimal, octal or binary integer beyond 64 bits |

The automatic alias limit is 10,000 nodes or 10 times the document's own, whichever is more. For these
settings 0 means no limit, except for `MaxAliasExpansion`, where 0 is automatic and -1 is no limit.
Tags never create types, whatever the settings.

## How values are read

YAML 1.2 differs from the YAML 1.1 that many older tools read, so a few things can surprise:

| Written | Default (`.Core`) | `.Yaml11` |
|---|---|---|
| `NO`, `yes`, `on` | string | boolean |
| `010` | integer 10 | integer 8 |
| `1:20` | string | integer 80 |
| `1_000` | string | integer 1000 |
| `2001-12-14` | string | timestamp |
| `1.10` | float 1.1 | float 1.1 |

- A `String` field of a `[YamlObject]` type takes the text as written, so `country: NO` and
  `version: 1.10` arrive as `NO` and `1.10`.
- Integers of any size are kept exactly, in JSON output too.
- Aliases are references to the node they name, so a document stays as large as its text. JSON output
  and typed reads copy them.
- UTF-8, UTF-16 and UTF-32 input is detected.

## Performance

Measured in October 2026 on a Ryzen 9 5900X, one thread, against 25 other implementations in 11
languages. The ranges run over up to 14 real and generated inputs, and the comparisons are averages
(geometric means) over the inputs both libraries could handle:

| Task | YamlBeef | Compared with the fastest others |
|---|---:|---|
| Read events | 123–671 MB/s | 3.0× libyaml |
| Read a document | 92–448 MB/s | 1.1× rapidyaml, 2.7× libyaml |
| Read into types | 86 MB/s | 0.7× rapidyaml, 1.1× glaze |
| Write a document | 128–284 MB/s | 0.3× rapidyaml, 0.9× glaze, 1.7× libyaml |
| Read and write back | 74–376 MB/s | level with rapidyaml, 2.5× libyaml |
| The same, keeping comments and style | 104–386 MB/s | 1.3× rapidyaml, which drops comments; 6.7× libfyaml |

In the last task, YamlBeef was the only one to give every file back unchanged. Its weakest spot is
writing, where rapidyaml is nearly four times as fast.

<p align="center"><img src="docs/benchmark-tree.svg" alt="Speed of reading YAML into a document: YamlBeef compared with 19 other implementations" width="820"></p>

<details>
<summary>More charts: events, typed reading, writing, round trips, and the full table</summary>

<p align="center"><img src="docs/benchmark-events.svg" alt="Speed of reading YAML events, compared with other implementations" width="820"></p>

<p align="center"><img src="docs/benchmark-typed.svg" alt="Speed of reading YAML into typed structs, compared with other implementations" width="820"></p>

<p align="center"><img src="docs/benchmark-emit.svg" alt="Speed of writing YAML, compared with other implementations" width="820"></p>

<p align="center"><img src="docs/benchmark-roundtrip.svg" alt="Speed of reading YAML and writing it back, compared with other implementations" width="820"></p>

<p align="center"><img src="docs/benchmark-preserve.svg" alt="Speed of reading and writing back with comments and styles kept, compared with other implementations" width="820"></p>

<p align="center"><img src="docs/benchmark-table.svg" alt="Every benchmark result, in MB/s, for every implementation and input" width="880"></p>

</details>

[bench/compare/results.md](bench/compare/results.md) has every figure, the memory use, how many of the
test suite's cases each implementation passes, and how it was all measured. To reproduce it:

```bash
beefbuild -config=Release
cd bench/compare
./fetch.sh && ./build.sh && ./gen-inputs.py
./run.sh > results.md && ./plot.py
```

## Known limitations

- Looking a key up scans its mapping, and `node[index]` walks the sequence. Loop over `Entries` or
  `Children` rather than looking up every item of a large collection.
- Types read with an allocator must not have `~ delete _` fields: the allocator owns what is read.
- `PreserveStyle` writes UTF-16 and UTF-32 files back as UTF-8.
- Two mapping keys that are themselves collections are never found to be duplicates (`? [a]` twice).

[docs/status.md](docs/status.md) lists the open items in full.

## Building and testing

```bash
beefbuild                                 # the library and YamlTester, its command-line tool
beefbuild -test                           # the unit tests; -config=TestRelease for Release settings

bash tests/fetch-suites.sh                # the YAML test suite and 5,319 real-world files, then:
bash ./test-yaml-suite.sh                 # the test suite, reading and writing
bash ./test-yaml-corpus.sh                # the real-world files, read and written back
bash ./test-yaml-edits.sh                 # random edits with PreserveStyle
bash ./test-yaml-fuzz.sh                  # damaged input
```

`YamlTester` is also handy for looking at a file:

```bash
./build/Debug_Linux64/YamlTester/YamlTester -json config.yaml      # as JSON
./build/Debug_Linux64/YamlTester/YamlTester -collect config.yaml   # its events, and every error in it
```

## Documentation

- [docs/architecture.md](docs/architecture.md): how the reader, documents, writer and typed mapping work
- [docs/status.md](docs/status.md): test results, choices made and open items
- [docs/spec-reference.md](docs/spec-reference.md): the YAML 1.2.2 rules and edge cases
- [docs/test-suites.md](docs/test-suites.md): the test suite and the real-world files
- [docs/implementation-survey.md](docs/implementation-survey.md): how other implementations work

## Related libraries

The same author's Beef libraries for other formats:
[TomlBeef](https://github.com/mdsitton/TomlBeef), [JsonBeef](https://github.com/mdsitton/JsonBeef),
[XmlBeef](https://github.com/mdsitton/XmlBeef) and [KdlBeef](https://github.com/mdsitton/KdlBeef).

## License

MIT (see [LICENSE](LICENSE)). The test suite, the real-world files and the benchmark's inputs have
their own licenses; they are fetched, not included.
