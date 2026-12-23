using System;
using System.Collections;
using System.IO;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// @brief A pull reader over a YAML 1.2.2 stream: each call to `Next` reads the next event
/// (libyaml's events: stream, document, mapping, sequence, scalar, alias). It builds no document; an
/// event's texts (`Value`, `Anchor`, `Tag`) are valid until the next call to `Next` or `Reset`.
///
/// The input is UTF-8 text in memory, or a Stream read through a buffer. Everything is checked as it
/// is read: UTF-8, the characters allowed where they are, indentation and tabs, implicit keys, escapes,
/// directives and tag handles; nesting is limited by `YamlReadConfig.MaxDepth` and costs no stack. The
/// first error ends the read: `Next` returns it again on every later call.
///
/// Scalars are reported with their style and their content after escapes and folding, untyped: tags
/// are resolved to their full form (`!!str` is `tag:yaml.org,2002:str`) but never select a type, and
/// aliases are reported as the anchor names they refer to.
///
/// ```
/// let reader = scope YamlReader(text);
/// while (true)
/// {
///     switch (Try!(reader.Next()))
///     {
///     case .Scalar: Console.WriteLine(reader.Value);
///     case .StreamEnd: return .Ok;
///     default:
///     }
/// }
/// ```
public class YamlReader
{
	internal YamlReaderCore<YamlMemoryCursor> mBytes ~ delete _;
	internal YamlReaderCore<YamlStreamCursor> mStream ~ delete _;
	/// The transcoding buffers of memory input in UTF-16/32 (created by the first), and of streams.
	TranscodingState mBytesState ~ delete _;
	TranscodingState mStreamState ~ delete _;
	internal bool mStreaming;

	/// @brief Create a reader with no input; call Reset before reading.
	public this()
	{
		mBytes = new .();
	}

	/// @brief Create a reader over `input`, which must outlive the reader's use of it.
	/// @param input The YAML text (UTF-8; a leading BOM is skipped).
	public this(StringView input) : this()
	{
		Reset(input);
	}

	/// @brief Create a reader over `input` with a config.
	/// @param input The YAML text (UTF-8).
	/// @param config The limits and source name.
	public this(StringView input, YamlReadConfig config) : this()
	{
		Reset(input, config);
	}

	/// @brief Start reading `input` from the beginning with the default config, reusing the reader's
	/// buffers.
	/// @param input The YAML text (UTF-8; a leading BOM is skipped).
	public void Reset(StringView input)
	{
		Reset(input, .());
	}

	/// @brief Start reading `input` from the beginning, reusing the reader's buffers.
	/// @param input The YAML text (UTF-8).
	/// @param config The limits and source name (only viewed: it must outlive the read).
	public void Reset(StringView input, YamlReadConfig config)
	{
		mStreaming = false;
		if (mBytesState == null)
			mBytesState = new .();
		mBytes.Reset(YamlMemoryCursor(input, mBytesState, YamlInput.Settings(config), default), config);
	}

	/// @brief Start reading a stream with the default config.
	/// @param stream The YAML text (UTF-8); read from its current position, and must outlive the
	/// reader's use of it.
	public void Reset(Stream stream)
	{
		Reset(stream, .());
	}

	/// @brief Start reading a stream through a buffer of `config.StreamBufferBytes` (see also
	/// `config.MaxTokenBytes`).
	/// @param stream The YAML text (UTF-8); read from its current position, and must outlive the
	/// reader's use of it.
	/// @param config The limits, buffer size and source name.
	public void Reset(Stream stream, YamlReadConfig config)
	{
		mStreaming = true;
		if (mStream == null)
		{
			mStream = new .();
			mStreamState = new .();
		}
		mStream.Reset(YamlStreamCursor(stream, mStreamState, YamlInput.Settings(config), default), config);
	}

	/// @brief Read the next event.
	/// @return The event, or the read's error.
	[Inline]
	public Result<YamlEvent, YamlParseError> Next()
	{
		if (!mStreaming)
		{
			if (mBytes.NextEvent() case .Ok(let event))
				return .Ok(event);
			return .Err(mBytes.mError);
		}
		if (mStream.NextEvent() case .Ok(let event))
			return .Ok(event);
		return .Err(mStream.mError);
	}

	/// @brief Whether the read has stopped at an error: Next returns it again. With
	/// YamlReadConfig.CollectErrors an error does not stop the read (Next goes on after it) unless it is
	/// an encoding, I/O or resource-limit error, or MaxErrors was reached.
	public bool IsStopped => mStreaming ? mStream.[Friend]mFailed : mBytes.[Friend]mFailed;

	/// @brief The last event Next returned.
	public YamlEvent Event => mStreaming ? mStream.mEvent : mBytes.mEvent;

	/// @brief Scalar: its content (after escapes, folding and chomping; it may hold U+0000). Alias: the
	/// anchor name it refers to.
	public StringView Value => mStreaming ? mStream.mValue : mBytes.mValue;

	/// @brief MappingStart, SequenceStart, Scalar: the node's anchor name, or empty when it has none.
	public StringView Anchor => mStreaming ? mStream.mAnchor : mBytes.mAnchor;

	/// @brief MappingStart, SequenceStart, Scalar: the node's tag in full (`tag:yaml.org,2002:str`,
	/// `!local`, `!` for the non-specific tag), or empty when it has none.
	public StringView Tag => mStreaming ? mStream.mTag : mBytes.mTag;

	/// @brief Scalar: how it was written.
	public YamlScalarStyle ScalarStyle => mStreaming ? mStream.mScalarStyle : mBytes.mScalarStyle;

	/// @brief MappingStart, SequenceStart: block or flow.
	public YamlCollectionStyle CollectionStyle => (mStreaming ? mStream.mFlag : mBytes.mFlag) ? .Flow : .Block;

	/// @brief DocumentStart: whether it began with `---`. DocumentEnd: whether it ended with `...`.
	public bool IsExplicit => mStreaming ? mStream.mFlag : mBytes.mFlag;

	/// @brief Byte offset into the input where the event's source starts (a node's first property, a
	/// scalar's first character or quote, a collection's first indicator or bracket).
	public int Offset => mStreaming ? mStream.mEventOffset : mBytes.mEventOffset;

	/// @brief The encoding the input was read in (UTF-8, UTF-16LE/BE, UTF-32LE/BE: YAML 1.2.2 §5.2), known
	/// once the first event was read.
	public TextEncoding Encoding => mStreaming ? mStream.mCursor.Encoding : mBytes.mCursor.Encoding;

	/// @brief DocumentStart (until the next one): the major version of the document's `%YAML`
	/// directive, or 0 when it has none.
	public int VersionMajor => mStreaming ? mStream.mVersionMajor : mBytes.mVersionMajor;

	/// @brief DocumentStart (until the next one): the minor version of the document's `%YAML`
	/// directive (`%YAML 1.1`: 1).
	public int VersionMinor => mStreaming ? mStream.mVersionMinor : mBytes.mVersionMinor;

	/// Whether a `%TAG` directive of the current document gives `!` or `!!` a prefix of its own.
	internal bool OwnsHandles => mStreaming ? mStream.OwnsHandles : mBytes.OwnsHandles;

	/// The config the reader was last reset with.
	internal YamlReadConfig Config => mStreaming ? mStream.[Friend]mConfig : mBytes.[Friend]mConfig;

	/// The current event's value, anchor, tag, scalar style, flag (flow, explicit marker) and offset at
	/// once (the document's builder).
	[Inline]
	internal void Describe(out StringView value, out StringView anchor, out StringView tag, out YamlScalarStyle style, out bool flag, out int offset)
	{
		if (mStreaming)
			mStream.Describe(out value, out anchor, out tag, out style, out flag, out offset);
		else
			mBytes.Describe(out value, out anchor, out tag, out style, out flag, out offset);
	}

	/// The current event's source range (PreserveStyle): from its properties to after its last character
	/// (block collections and documents: where they were reported).
	internal void Span(out int start, out int end)
	{
		if (mStreaming)
			mStream.Span(out start, out end);
		else
			mBytes.Span(out start, out end);
	}

	/// The line and column of `offset` (within the current step for a stream: they locate forward).
	internal bool Locate(int offset, out int line, out int column)
	{
		if (mStreaming)
			return mStream.mCursor.Locate(offset, out line, out column);
		return mBytes.mCursor.Locate(offset, out line, out column);
	}

	/// Memory input: the UTF-8 text the offsets index (the input, or its transcoding); empty for a stream.
	internal StringView InputText => mStreaming ? default : mBytes.mCursor.Text;

	/// An error at `offset` of the current event, located as the reader's own errors are.
	internal YamlParseError MakeError(YamlErrorKind kind, StringView message, int offset, int length = 1)
	{
		return mStreaming ? mStream.MakeError(kind, message, offset, length) : mBytes.MakeError(kind, message, offset, length);
	}

	/// @brief The warnings of the read so far: input YAML 1.2.2 says to accept that likely does not mean
	/// what its author expected (`%YAML 1.1`, reserved directives). Owned by the reader; cleared by Reset.
	public List<YamlWarning> Warnings => mStreaming ? mStream.mWarnings : mBytes.mWarnings;
}
