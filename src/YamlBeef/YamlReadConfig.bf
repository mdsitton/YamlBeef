using System;

namespace YamlBeef;

/// @brief What a document does with a mapping key equal to an earlier key of the same mapping. Keys are
/// compared as values under the document's schema (§3.2.1.3): `1`, `0x1` and `+1` are the same `!!int`
/// key under Core, `a` and `"a"` the same string, `~` and an empty key the same null; collections are
/// equal only to themselves (the same node through an alias).
public enum YamlDuplicateKeys : uint8
{
	/// @brief Reject the document at the second key (YAML 1.2: a mapping's keys are unique, §3.2.1.1).
	Error,
	/// @brief Keep only the last entry of each key, in its own position.
	LastWins,
	/// @brief Keep only the first entry of each key.
	FirstWins,
	/// @brief Keep every entry (no comparison); a lookup by key finds the first.
	KeepAll
}

/// @brief Settings for reading YAML: the source name for errors, how documents resolve values, and
/// resource limits for untrusted input. The defaults read YAML 1.2.2 exactly (a leading byte order mark
/// skipped, the Core schema, duplicate keys rejected) and limit the nesting depth.
public struct YamlReadConfig
{
	/// @brief Documents: how plain scalars resolve to types (Core by default).
	public YamlSchema Schema = .Core;
	/// @brief Documents: a document that declares `%YAML 1.1` resolves with YamlSchema.Yaml11 when
	/// Schema is Core (as ruamel.yaml and eemeli/yaml do). Off: the directive only warns.
	public bool Yaml11Directive = true;
	/// @brief Documents: what to do with duplicate mapping keys. The reader reports every key.
	public YamlDuplicateKeys DuplicateKeys = .Error;
	/// @brief Accept what hand-written files often do that YAML 1.2.2 rejects, as libyaml and PyYAML do,
	/// each with a warning (YamlReader.Warnings): lines of a flow collection or a quoted scalar inside a
	/// block collection indented too little or with a tab (`args: [\n  "--x"\n]`, `k: [a,\nb]`,
	/// `k: "a\nb"`). Off (the default): those are errors.
	public bool Lenient = false;
	/// @brief Documents: apply merge keys (YAML 1.1's `<<: *base`, used by docker-compose, GitLab CI,
	/// Ansible): a plain `<<` key's mapping (or sequence of mappings) adds the entries the mapping does
	/// not have itself, in lookups (`node["key"]`), JSON output and typed reads. The document keeps `<<`
	/// as written (Entries, writing). A merge key whose value is not a mapping, or a sequence of them, is
	/// an InvalidValue error. Off: `<<` is an ordinary key.
	public bool MergeKeys = true;
	/// @brief Documents and conversions that copy aliased nodes (JSON output): the most nodes they may
	/// produce through aliases; a scalar counts once more for each KiB of its text. Merge keys may go
	/// through as many entries, those that are overridden included. 0 = automatic: 10,000 or 10 times the
	/// document's nodes, whichever is more; that stops "billion laughs" while leaving ordinary reuse alone.
	/// -1 = unlimited.
	public int MaxAliasExpansion = 0;

	/// @brief Name of the input for error messages, typically its file path. Only viewed: it must
	/// outlive the read.
	public StringView SourceName = default;
	/// @brief Skip one leading UTF-8 byte order mark (YAML allows one at the start of the stream and of
	/// every document). Off: a BOM at the start of the input is an error.
	public bool AllowBom = true;

	/// @brief Maximum nesting depth of mappings and sequences (block and flow together): 1 allows
	/// `[a]` but not `[[a]]`. 0 = unlimited (the reader is iterative: depth costs a stack record, not
	/// the call stack).
	public int MaxDepth = 512;
	/// @brief Typed reads ([YamlObject], also from a YamlNode): the most objects nested in one another.
	/// Generated code calls itself for nested objects, so depth costs stack there: about 1 KB per level in
	/// Debug and 0.7 KB in Release for a type of 38 fields, so the default fits the 1 MB of a Windows
	/// program. Aliases can nest objects deeper than the document's text does, so this holds whatever
	/// MaxDepth is. 0 = unlimited.
	public int MaxTypedDepth = 512;
	/// @brief Maximum input size in bytes. 0 = unlimited.
	public int MaxInputBytes = 0;
	/// @brief Streams: maximum bytes the reader holds for one construct plus its lookahead (a scalar,
	/// the line an implicit key is decided on). 0 = unlimited.
	public int MaxTokenBytes = 0;
	/// @brief Maximum documents in a stream. 0 = unlimited.
	public int MaxDocuments = 0;
	/// @brief Maximum bytes of one scalar's value (after escapes and folding). 0 = unlimited.
	public int MaxScalarBytes = 0;
	/// @brief Documents: maximum digits, underscores included, of a hexadecimal, octal or binary integer
	/// beyond 64 bits whose decimal digits are needed: as a mapping key (keys are compared as values), in
	/// JSON output and by YamlNode.AppendInteger. The conversion takes time quadratic in the length: half
	/// a millisecond at the default, 10 seconds for 640,000 digits. A longer key is a
	/// ResourceLimitExceeded error of the read. 0 = unlimited.
	public int MaxRadixDigits = 4096;
	/// @brief Documents: maximum nodes of one document (every scalar, collection and alias). 0 =
	/// unlimited.
	public int MaxNodes = 0;
	/// @brief Buffer size in bytes for reading a Stream. 0 = default (64 KiB); values below 16 are raised
	/// to 16.
	public int StreamBufferBytes = 0;

	/// @brief Documents read from a Stream: record each node's line and column as it is read
	/// (`YamlNode.TryGetPosition`). A document read from text finds them from its copy of the text when
	/// asked, at no cost to the read.
	public bool Positions = false;

	/// @brief Documents: keep the source and each node's place in it, so that Write gives the source back
	/// byte for byte when nothing changed, else with the edits spliced in: what was set, added or given
	/// another anchor or tag is written anew, the rest stays as it is (comments, blank lines, quoting,
	/// indentation and flow layout). A collection that becomes another one (SetMapping, SetCollectionStyle,
	/// its last entry removed) is written anew as a whole, without its comments. Next to an edit, a comment
	/// or a blank line that would become the text of a block scalar moves or goes, and entries that
	/// LastWins or FirstWins dropped are left out once their mapping's entries or keys change. The input is
	/// at most 2 GiB, and a Stream is read whole first. UTF-16 and UTF-32 input is written back as UTF-8.
	public bool PreserveStyle = false;

	/// @brief Report every error instead of stopping at the first (for editors and linters): after an
	/// error the reader skips the rest of its line, closes what cannot go on (open flow collections, a
	/// mapping waiting for a value gets an empty one) and reads on, so the events stay balanced.
	/// YamlReader.Next returns each error once and continues on the next call; a YamlDocument keeps what it
	/// could read and lists the errors in `Errors`. Encoding, I/O and resource-limit errors still stop the
	/// read, as does MaxErrors.
	public bool CollectErrors = false;
	/// @brief With CollectErrors: stop after this many errors. 0 = no limit.
	public int MaxErrors = 100;

	public this()
	{
	}

	/// @brief Limits for input from an untrusted source: 64 MiB of input, 1 MiB per construct (streams)
	/// and per scalar, depth 128, 1,000 documents, 1,000,000 nodes per document, aliases expanding to at
	/// most 100,000 nodes; duplicate keys rejected, Core schema. Tags never select types in any
	/// configuration.
	public static Self Untrusted
	{
		get
		{
			Self config = .();
			config.MaxInputBytes = 64 << 20;
			config.MaxTokenBytes = 1 << 20;
			config.MaxScalarBytes = 1 << 20;
			config.MaxDepth = 128;
			config.MaxDocuments = 1000;
			config.MaxNodes = 1000000;
			config.MaxAliasExpansion = 100000;
			return config;
		}
	}
}
