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
	/// @brief Documents and conversions that copy aliased nodes (JSON output): the most nodes they may
	/// produce through aliases. 0 = automatic: 10,000 or 10 times the document's nodes, whichever is
	/// more; that stops "billion laughs" while leaving ordinary reuse alone. -1 = unlimited.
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
	/// @brief Maximum input size in bytes. 0 = unlimited.
	public int MaxInputBytes = 0;
	/// @brief Streams: maximum bytes the reader holds for one construct plus its lookahead (a scalar,
	/// the line an implicit key is decided on). 0 = unlimited.
	public int MaxTokenBytes = 0;
	/// @brief Buffer size in bytes for reading a Stream. 0 = default (64 KiB); values below 16 are raised
	/// to 16.
	public int StreamBufferBytes = 0;

	public this()
	{
	}
}
