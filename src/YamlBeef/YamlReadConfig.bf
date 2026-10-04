using System;

namespace YamlBeef;

/// @brief Settings for reading YAML: the source name for errors, and resource limits for untrusted
/// input. The defaults read YAML 1.2.2 exactly (a leading byte order mark skipped) and limit only the
/// nesting depth.
public struct YamlReadConfig
{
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
