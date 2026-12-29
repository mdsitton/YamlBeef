using System;
using System.Collections;
using System.IO;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// @brief What a node of a document is, as written.
public enum YamlNodeKind : uint8
{
	/// @brief No node (an invalid handle).
	None,
	/// @brief A scalar.
	Scalar,
	/// @brief A sequence.
	Sequence,
	/// @brief A mapping: its children are keys and values, alternately.
	Mapping,
	/// @brief An alias (`*name`): it refers to the node that last had the anchor before it.
	Alias
}

[AllowDuplicates]
internal enum YamlNodeFlags : uint8
{
	None = 0,
	/// Removed (a duplicate key's entry); the slot stays until the document is cleared.
	Removed = 1,
	/// Collections: flow style.
	Flow = 2,
	/// mResolution holds the scalar's resolution.
	Resolved = 4,
	/// Made by a mutation: not read, so no position.
	New = 8,
	/// A mapping with a merge key `<<` (YamlReadConfig.MergeKeys): lookups see the merged entries.
	Merge = 16,
	/// A mapping's value: every second child of one (YamlDocument.IsKeyNode: the others are keys).
	Value = 32,
	/// A scalar set in code whose text is not valid UTF-8: writing it is an error.
	NotUtf8 = 64
}

/// A node: tree links (FormatCore's Tree), what was written (kind, style, tag, anchor, text), and the
/// scalar's resolution once asked for.
internal struct YamlNodeRecord : ITreeRecord
{
	public uint32 mParent;
	public uint32 mFirstChild;
	public uint32 mLastChild;
	public uint32 mNext;
	public uint32 mPrev;
	public int32 mCount;
	/// Scalar: its content, in the document's arena.
	public char8* mText;
	public int32 mLength;
	/// The tag's and the anchor's IDs in the document's name table (0: none). An alias's mAnchor is the
	/// name it refers to.
	public uint32 mTag;
	public uint32 mAnchor;
	/// Alias: the anchored node.
	public uint32 mTarget;
	/// Where the node starts in the input (its first property, or its content).
	public int mOffset;
	public YamlNodeKind mKind;
	public YamlScalarStyle mStyle;
	public YamlNodeFlags mFlags;
	public YamlResolution mResolution;

	public StringView Text
	{
		[Inline]
		get => .(mText, mLength);
	}

	public uint32 Parent
	{
		[Inline]
		get => mParent;
		[Inline]
		set mut => mParent = value;
	}

	public uint32 FirstChild
	{
		[Inline]
		get => mFirstChild;
		[Inline]
		set mut => mFirstChild = value;
	}

	public uint32 LastChild
	{
		[Inline]
		get => mLastChild;
		[Inline]
		set mut => mLastChild = value;
	}

	public uint32 Next
	{
		[Inline]
		get => mNext;
		[Inline]
		set mut => mNext = value;
	}

	public uint32 Prev
	{
		[Inline]
		get => mPrev;
		[Inline]
		set mut => mPrev = value;
	}

	public int32 ChildCount
	{
		[Inline]
		get => mCount;
		[Inline]
		set mut => mCount = value;
	}

	[Inline]
	public void SetLastChildAndCount(uint32 last, int32 count) mut
	{
		mLastChild = last;
		mCount = count;
	}

	public bool IsRemoved
	{
		[Inline]
		get => mFlags.HasFlag(.Removed);
	}

	[Inline]
	public void MarkRemoved() mut
	{
		mFlags |= .Removed;
	}
}

internal typealias YamlTree = Tree<YamlNodeRecord, const false>;

/// A mapping key as a value (§3.2.1.3), for the duplicate check: a resolved scalar's type and canonical
/// value, or a collection's identity.
internal struct YamlKeyValue : IHashable, IEquatable<YamlKeyValue>
{
	public enum Kind : uint8
	{
		Null,
		Bool,
		Int,
		UInt,
		BigInt,
		/// A big integer with more digits than MaxRadixDigits: its text as written.
		LongInt,
		Float,
		String,
		/// A scalar with a tag no schema resolves (`!foo a`), or invalid for its tag: the tag and text.
		Tagged,
		/// A collection: the node.
		Node
	}

	public Kind mKind;
	/// mText is long: the one copy every equal text has (YamlDocument.OneCopy), so its address says it all.
	public bool mOneCopy;
	/// Seeded per document (YamlDocument.Hashed).
	public uint32 mHash;
	public uint64 mBits;
	public StringView mText;

	public int GetHashCode() => (int)mHash;

	public bool Equals(YamlKeyValue other)
	{
		if (mHash != other.mHash || mKind != other.mKind || mBits != other.mBits || mText.Length != other.mText.Length)
			return false;
		return mText.Ptr == other.mText.Ptr || (!mOneCopy && mText == other.mText);
	}
}

/// The keys of one open mapping while a document is built: a scan for few keys, an index for many.
internal class YamlKeySet
{
	/// Up to this many keys are compared one by one, more are indexed.
	const int cScanned = 16;
	/// The largest index kept for the next mapping: clearing one takes time in what it could hold, which
	/// every small mapping after a large one would pay.
	const int cKept = 1024;

	public GrowList<(YamlKeyValue key, uint32 node)> mKeys ~ delete _;
	/// The positions in mKeys, by key, when there are more than cScanned.
	Dictionary<YamlKeyValue, int> mIndex ~ delete _;
	/// FirstWins: a duplicate key whose entry is dropped once its value is read, and that value.
	public uint32 mDropKey;
	public uint32 mDropValue;

	public this()
	{
		mKeys = new .();
	}

	public void Clear()
	{
		if (mKeys.Count > cKept)
			DeleteAndNullify!(mIndex);
		else if (mKeys.Count > cScanned)
			mIndex.Clear();
		mKeys.Clear();
		mDropKey = 0;
		mDropValue = 0;
	}

	/// The position of `key` among the keys, or -1.
	public int IndexOf(YamlKeyValue key)
	{
		if (mKeys.Count > cScanned)
			return mIndex.TryGetValue(key, let index) ? index : -1;
		for (int i < mKeys.Count)
		{
			if (mKeys[i].key == key)
				return i;
		}
		return -1;
	}

	/// Adds a key that is not among them.
	public void Add(YamlKeyValue key, uint32 node)
	{
		mKeys.Add((key, node));
		if (mKeys.Count > cScanned + 1)
			mIndex[key] = mKeys.Count - 1;
		else if (mKeys.Count == cScanned + 1)
		{
			if (mIndex == null)
				mIndex = new .();
			for (int i < mKeys.Count)
				mIndex[mKeys[i].key] = i;
		}
	}
}

/// What a document needs only while it is read: the anchors, the open collections and the open
/// mappings' key sets. A YamlStream keeps one for all its documents.
internal class YamlComposer
{
	public Dictionary<uint32, uint32> mAnchors ~ delete _;
	public GrowList<uint32> mOpen ~ delete _;
	/// The key sets of the open mappings, by nesting of mappings (reused).
	public List<YamlKeySet> mKeySets ~ DeleteContainerAndItems!(_);
	public int mOpenMappings;
	public YamlDuplicateKeys mDuplicates;
	/// Locate each node as it is read (YamlReadConfig.Positions, a stream read).
	public bool mRecordPositions;
	/// YamlReadConfig.CollectErrors: errors are kept and the read goes on.
	public bool mCollect;
	/// A duplicate key's entry was dropped (LastWins, FirstWins): aliases to its nodes are revived at
	/// the end (YamlDocument.ReviveAliases).
	public bool mDropped;

	public this()
	{
		mAnchors = new .();
		mOpen = new .();
		mKeySets = new .();
	}

	/// A document starts.
	public void Start(YamlDuplicateKeys duplicates)
	{
		mDuplicates = duplicates;
		// (Cleared, a table takes time in what it could hold: not for every document after a large one)
		if (mAnchors.Count > 1024)
		{
			delete mAnchors;
			mAnchors = new .();
		}
		mAnchors.Clear();
		mOpen.Clear();
		mOpenMappings = 0;
		mDropped = false;
	}

	/// A mapping opens: its key set.
	public void OpenMapping()
	{
		if (mOpenMappings == mKeySets.Count)
			mKeySets.Add(new .());
		mKeySets[mOpenMappings++].Clear();
	}
}

/// @brief One YAML document as a tree of nodes: mappings (keys and values alternately, keys of any
/// kind), sequences, scalars and aliases. What was written is kept (styles, tags, anchors, aliases as
/// aliases); scalars resolve to types on request under the document's schema (`YamlNode.Type`,
/// `TryGetInt64`, ...). Aliases are references to the anchored node, never copies, so a document is as
/// large as its text whatever its aliases expand to; cycles (`&a [*a]`) are legal and kept.
///
/// ```
/// let document = scope YamlDocument();
/// Try!(document.Read(text));
/// let port = document.Root["server"]["port"].GetInt64(8080);
/// ```
public class YamlDocument
{
	internal GrowList<YamlNodeRecord> mNodes ~ delete _;
	/// Scalar text.
	internal TextArena mText ~ delete _;
	/// Tags and anchor names (created by the first one: most documents have none). Read through a
	/// nonzero ID only.
	internal InternTable mNames ~ delete _;
	internal uint32 mRoot;
	/// Changed by every read and Clear: handles from before are invalid.
	internal uint32 mGeneration;
	internal YamlSchema mSchema;
	internal bool mExplicitStart;
	internal bool mExplicitEnd;
	internal int32 mVersionMajor;
	internal int32 mVersionMinor;
	internal int mMaxAliasExpansion;
	/// The copy of the input the document was read from (owned by it, or by its YamlStream): scalar
	/// values that needed no decoding are views into it rather than copies. Empty for streams.
	internal char8* mSourceStart;
	internal char8* mSourceEnd;
	/// The UTF-8 text the node offsets index, kept for positions (null: a stream read, whose positions
	/// are recorded as it is read with YamlReadConfig.Positions, in mPositions).
	internal char8* mPositionText;
	internal int mPositionLength;
	LineIndex<YamlText> mLineIndex ~ delete _;
	/// Recorded positions, by node: the line (high 32 bits) and the column.
	GrowList<int64> mPositions ~ delete _;
	/// The source's name (created by the first one: null or empty when unnamed).
	String mSourceName ~ delete _;
	int mMaxNodes;

	/// The build state while the document is read (the reader's YamlComposer).
	YamlComposer mBuild;
	/// The errors of a read with YamlReadConfig.CollectErrors (null: none).
	List<YamlDiagnostic> mErrors ~ DeleteContainerAndItems!(_);

	/// @brief An empty document.
	public this()
	{
		mNodes = new .();
		mText = new .();
		mKeySeed = ByteHash.NewSeed();
		Clear();
	}

	/// The name table, created by the first name.
	internal InternTable Names
	{
		[Inline]
		get => mNames ?? (mNames = new .());
	}

	/// @brief Remove every node.
	public void Clear()
	{
		mText.Reset();
		mSourceStart = null;
		mSourceEnd = null;
		mPositionText = null;
		mPositionLength = 0;
		DeleteAndNullify!(mSpans);
		mDeletions?.Clear();
		mDropped?.Clear();
		mDroppedEnds?.Clear();
		ClearComments();
		ClearNodes();
	}

	/// The node's line and column (1-based, the column in code points), from the kept text or the
	/// recorded positions.
	internal bool TryGetPosition(uint32 id, out int line, out int column)
	{
		line = 0;
		column = 0;
		if (mNodes[id].mFlags.HasFlag(.New))
			return false;
		if (mPositions != null && id < (uint32)mPositions.Count && mPositions[id] != 0)
		{
			line = (int)(mPositions[id] >> 32);
			column = (int)(mPositions[id] & 0xFFFFFFFF);
			return true;
		}
		if (mPositionText == null)
			return false;
		if (mLineIndex == null)
			mLineIndex = new .();
		mLineIndex.Locate(mPositionText, mPositionLength, mNodes[id].mOffset, out line, out column);
		return true;
	}

	/// After a read from text: keep the UTF-8 text the offsets index (the source copy, or the
	/// reader's transcoding of UTF-16/32 input, copied).
	internal void KeepPositionText(StringView text)
	{
		if (text.Ptr >= mSourceStart && text.Ptr < mSourceEnd || text.IsEmpty)
			SetPositionText(text);
		else
			SetPositionText(mText.Copy(text));
	}

	/// The text positions are found in (owned by the document or its YamlStream).
	internal void SetPositionText(StringView text)
	{
		mLineIndex?.Clear();
		mLineFrom = 0;
		mLineTo = 0;
		mPositionText = text.Ptr;
		mPositionLength = text.Length;
	}

	/// Removes the nodes but keeps the text (the source copy a read is about to use).
	void ClearNodes()
	{
		mGeneration++;
		mNodes.Clear();
		mNodes.AddDefault();
		mNames?.Clear();
		mSourceName?.Clear();
		if (mErrors != null)
			ClearAndDeleteItems!(mErrors);
		mRoot = 0;
		mSchema = .Core;
		mExplicitStart = false;
		mExplicitEnd = false;
		mVersionMajor = 0;
		mVersionMinor = 0;
		mMaxAliasExpansion = 0;
		mAnchorNumber = 0;
		mRepeatedAnchors = false;
		mTypedDepth = 0;
		mMaxTypedDepth = YamlReadConfig().MaxTypedDepth;
		ClearKeys();
	}

	/// @brief The root node: invalid when the stream had no document.
	public YamlNode Root => mRoot != 0 ? .(this, mRoot) : default;

	/// @brief The name of the source the document was read from (YamlReadConfig.SourceName, or ReadFile's
	/// path), which typed reads and JSON output name in their errors; empty if unnamed, and after a failed
	/// read.
	public StringView SourceName => mSourceName != null ? mSourceName : default(StringView);

	/// `error` with the document's source name, unless it names one already.
	internal YamlParseError WithSource(YamlParseError error)
	{
		var error;
		if (error.mSource.IsEmpty && !SourceName.IsEmpty)
			error.SetSource(SourceName);
		return error;
	}

	/// @brief The schema the document's scalars resolve under: YamlReadConfig.Schema, or Yaml11 for a
	/// `%YAML 1.1` document (YamlReadConfig.Yaml11Directive).
	public YamlSchema Schema => mSchema;

	/// @brief Whether the document began with `---`.
	public bool HasExplicitStart => mExplicitStart;

	/// @brief Whether the document ended with `...`.
	public bool HasExplicitEnd => mExplicitEnd;

	/// @brief The `%YAML` directive's version (0.0: none).
	public (int major, int minor) Version => (mVersionMajor, mVersionMinor);

	/// @brief The number of nodes (removed ones included).
	public int NodeCount => mNodes.Count - 1;

	/// @brief The errors of a read with YamlReadConfig.CollectErrors, in order (the read returns the
	/// first, and the document holds what could be read around them). Empty otherwise.
	public List<YamlDiagnostic> Errors
	{
		get
		{
			if (mErrors == null)
				mErrors = new .();
			return mErrors;
		}
	}

	/// Whether the last read collected errors.
	internal bool HasErrors => mErrors != null && !mErrors.IsEmpty;

	/// @brief Read the only document of `input` (a stream of no documents leaves Root invalid; more than
	/// one is a MultipleDocuments error: read those with YamlStream).
	/// @param input The YAML text (UTF-8). Not a view of this document's own text (a scalar's Value), which
	/// reading releases first: copy that.
	/// @param config The schema, duplicate-key policy, limits and source name.
	/// @return .Ok, or the first error.
	public Result<void, YamlParseError> Read(StringView input, YamlReadConfig config = .())
	{
		// Copy SourceName before Clear() in case it views this document's own SourceName
		let sourceName = scope String(config.SourceName);
		var readConfig = config;
		readConfig.SourceName = sourceName;
		// One copy of the whole input, read in place: values that need no decoding stay views of it
		Clear();
		StringView source = mText.Copy(input);
		mSourceStart = source.Ptr;
		mSourceEnd = source.Ptr + source.Length;
		let reader = scope YamlReader(source, readConfig);
		Try!(ReadOnly(reader));
		KeepPositionText(reader.InputText);
		return .Ok;
	}

	/// @brief Read the only document of a stream (see Read(StringView)).
	/// @param stream The YAML text (UTF-8), read from its current position.
	/// @param config The schema, duplicate-key policy, limits, buffer size and source name.
	/// @return .Ok, or the first error.
	public Result<void, YamlParseError> Read(Stream stream, YamlReadConfig config = .())
	{
		let sourceName = scope String(config.SourceName);
		var readConfig = config;
		readConfig.SourceName = sourceName;
		Clear();
		// PreserveStyle keeps the source: read whole first
		if (readConfig.PreserveStyle)
		{
			let bytes = scope List<uint8>();
			if (ReadShell.ReadStreamBytes(stream, readConfig.MaxInputBytes, bytes) case .Err(let error))
			{
				var parseError = YamlInput.Error(error);
				if (!readConfig.SourceName.IsEmpty)
					parseError.SetSource(readConfig.SourceName);
				return .Err(parseError);
			}
			return Read(StringView((char8*)bytes.Ptr, bytes.Count), readConfig);
		}
		let reader = scope YamlReader();
		reader.Reset(stream, readConfig);
		return ReadOnly(reader);
	}

	/// @brief Read the only document of a file (see Read(StringView)).
	/// @param path The file.
	/// @param config The schema, duplicate-key policy, limits and source name (the path, when empty).
	/// @return .Ok, or the first error.
	public Result<void, YamlParseError> ReadFile(StringView path, YamlReadConfig config = .())
	{
		let bytes = scope List<uint8>();
		let sourceName = scope String(config.SourceName.IsEmpty ? path : config.SourceName);
		var fileConfig = config;
		fileConfig.SourceName = sourceName;
		if (ReadShell.ReadFileBytes(path, fileConfig.MaxInputBytes, bytes) case .Err(let error))
		{
			Clear();
			var parseError = YamlInput.Error(error);
			parseError.SetSource(fileConfig.SourceName);
			return .Err(parseError);
		}
		return Read(StringView((char8*)bytes.Ptr, bytes.Count), fileConfig);
	}

	Result<void, YamlParseError> ReadOnly(YamlReader reader)
	{
		if (reader.Next() case .Err(let startError))
		{
			Clear();
			return .Err(startError);
		}
		let composer = scope YamlComposer();
		if (!Try!(ReadNext(reader, composer)))
			return HasErrors ? .Err(mErrors[0].Error) : .Ok;
		// Collect-errors: the first error, and the document as it could be read
		if (HasErrors)
			return .Err(mErrors[0].Error);
		if (Try!(reader.Next()) != .StreamEnd)
		{
			let error = reader.MakeError(.MultipleDocuments, "The stream holds more than one document: read it with YamlStream", reader.Offset);
			Clear();
			return .Err(error);
		}
		return .Ok;
	}

	/// Reads the next document of `reader` (after StreamStart or a document). @return False at the end
	/// of the stream.
	internal Result<bool, YamlParseError> ReadNext(YamlReader reader, YamlComposer composer)
	{
		ClearNodes();
		mBuild = composer;
		defer { mBuild = null; }
		switch (Compose(reader))
		{
		case .Ok(let read):
			return read;
		case .Err(let error):
			Clear();
			return .Err(error);
		}
	}

	Result<bool, YamlParseError> Compose(YamlReader reader)
	{
		let config = reader.Config;
		mBuild.mCollect = config.CollectErrors;
		if (config.PreserveStyle && reader.InputText.Length > int32.MaxValue)
			return .Err(reader.MakeError(.ResourceLimitExceeded, "PreserveStyle keeps positions in 32 bits: the input is larger than 2 GiB", reader.Offset));
		StartCapture(config.PreserveStyle ? reader.InputText : default);
		mMergeKeys = config.MergeKeys;
		if (!config.SourceName.IsEmpty)
		{
			if (mSourceName == null)
				mSourceName = new .();
			mSourceName.Set(config.SourceName);
		}
		YamlEvent first;
		switch (reader.Next())
		{
		case .Ok(let event):
			first = event;
		case .Err(let error):
			first = Try!(NextAfterError(reader, error));
		}
		if (first == .StreamEnd)
			return false;
		mExplicitStart = reader.IsExplicit;
		mOwnHandles = reader.OwnsHandles;
		mVersionMajor = (int32)reader.VersionMajor;
		mVersionMinor = (int32)reader.VersionMinor;
		mSchema = config.Schema;
		if (mSchema == .Core && config.Yaml11Directive && mVersionMajor == 1 && mVersionMinor == 1)
			mSchema = .Yaml11;
		mMaxAliasExpansion = config.MaxAliasExpansion;
		mMaxNodes = config.MaxNodes;
		mMaxRadixDigits = config.MaxRadixDigits;
		mMaxTypedDepth = config.MaxTypedDepth;
		mBuild.Start(config.DuplicateKeys);
		// A stream keeps no text to find positions in: record them as the nodes are read
		mBuild.mRecordPositions = config.Positions && reader.InputText.Ptr == null;
		if (mBuild.mRecordPositions)
		{
			if (mPositions == null)
				mPositions = new .();
			mPositions.Clear();
			mPositions.Add(0);
		}
		else
			mPositions?.Clear();
		while (true)
		{
			YamlEvent event;
			switch (reader.Next())
			{
			case .Ok(let next):
				event = next;
			case .Err(let error):
				event = Try!(NextAfterError(reader, error));
			}
			if (mMaxNodes > 0 && mNodes.Count > mMaxNodes && event != .DocumentEnd && event != .MappingEnd && event != .SequenceEnd)
				return .Err(reader.MakeError(.ResourceLimitExceeded, scope $"The document has more nodes than MaxNodes ({mMaxNodes})", reader.Offset));
			switch (event)
			{
			case .DocumentEnd:
				mExplicitEnd = reader.IsExplicit;
				if (mBuild.mDropped)
				{
					ReviveAliases();
					if (mMaxNodes > 0 && NodeCount > mMaxNodes)
						return .Err(reader.MakeError(.ResourceLimitExceeded, scope $"The document has more nodes than MaxNodes ({mMaxNodes}), with those that aliases to dropped entries keep", reader.Offset));
				}
				if (mSpans != null)
				{
					// Where the next document's part of the source starts: after `...`, or at the end
					reader.Span(let endStart, ?);
					mEndBoundary = mExplicitEnd ? endStart + 3 : endStart;
				}
				return true;
			case .MappingStart, .SequenceStart:
				uint32 id = AddNode(reader, event == .MappingStart ? .Mapping : .Sequence);
				Try!(Attach(reader, id));
				mBuild.mOpen.Add(id);
				if (event == .MappingStart)
					mBuild.OpenMapping();
			case .MappingEnd, .SequenceEnd:
				uint32 id = mBuild.mOpen.PopBack();
				if (event == .MappingEnd)
					mBuild.mOpenMappings--;
				if (mSpans != null)
					CaptureEnd(reader, id);
				Completed(id);
				if (mNodes[id].mFlags.HasFlag(.Merge))
					Try!(CheckMerges(reader, id));
				if (mNodes[id].mTag != 0)
					Try!(CheckCollectionTag(reader, id));
			case .Scalar:
				uint32 id = AddNode(reader, .Scalar);
				Try!(Attach(reader, id));
				Completed(id);
			case .Alias:
				uint32 nameId = Names.Intern(reader.Value);
				if (!mBuild.mAnchors.TryGetValue(nameId, let target))
				{
					let error = reader.MakeError(.UndefinedAlias, scope $"The alias *{reader.Value} refers to no anchor before it in this document", reader.Offset, 1 + reader.Value.Length);
					if (!mBuild.mCollect)
						return .Err(error);
					// Collect-errors: an empty scalar stands for it
					AddError(error);
					uint32 empty = AddNode(reader, .Scalar);
					mNodes[empty].mText = mText.Copy("").Ptr;
					mNodes[empty].mLength = 0;
					Try!(Attach(reader, empty));
					Completed(empty);
					continue;
				}
				uint32 id = AddNode(reader, .Alias);
				mNodes[id].mAnchor = nameId;
				mNodes[id].mTarget = target;
				Try!(Attach(reader, id));
				Completed(id);
			default:
				return .Err(reader.MakeError(.InvalidStructure, "Unexpected event in a document", reader.Offset));
			}
		}
	}

	/// The reader's next event; with CollectErrors its errors are kept and the read goes on (until the
	/// reader stops).
	/// After the reader's error: with CollectErrors it is kept and the read goes on (until the reader
	/// stops) to the next event; otherwise it is returned.
	Result<YamlEvent, YamlParseError> NextAfterError(YamlReader reader, YamlParseError failed)
	{
		var error = failed;
		while (true)
		{
			if (!mBuild.mCollect || reader.IsStopped)
				return .Err(error);
			AddError(error);
			switch (reader.Next())
			{
			case .Ok(let event):
				return event;
			case .Err(let next):
				error = next;
			}
		}
	}

	void AddError(YamlParseError error)
	{
		if (mErrors == null)
			mErrors = new .();
		mErrors.Add(new .(error));
	}

	/// A new node for the reader's current event, with its tag, anchor, text and offset.
	uint32 AddNode(YamlReader reader, YamlNodeKind kind)
	{
		uint32 id = (uint32)mNodes.Count;
		ref YamlNodeRecord record = ref mNodes.AddDefault();
		record.mKind = kind;
		reader.Describe(var text, let anchor, let tag, let style, let flag, out record.mOffset);
		if (mBuild.mRecordPositions)
		{
			reader.Locate(record.mOffset, let line, let column);
			mPositions.Add(((int64)line << 32) | column);
		}
		if (kind == .Scalar)
		{
			if (text.Ptr < mSourceStart || text.Ptr >= mSourceEnd)
				text = mText.Copy(text);
			record.mText = text.Ptr;
			record.mLength = (int32)text.Length;
			record.mStyle = style;
		}
		else if (flag)
			record.mFlags |= .Flow;
		if (kind != .Alias)
		{
			if (!tag.IsEmpty)
				record.mTag = Names.Intern(tag);
			if (!anchor.IsEmpty)
			{
				record.mAnchor = Names.Intern(anchor);
				// The most recent node with the name: aliases inside it (a cycle) refer to it too
				if (!mBuild.mAnchors.TryAdd(record.mAnchor, id))
				{
					mBuild.mAnchors[record.mAnchor] = id;
					mRepeatedAnchors = true;
				}
			}
		}
		if (mSpans != null)
			Capture(reader, id);
		return id;
	}

	/// Links a new node under the open collection (or as the root); a mapping's key is checked against
	/// the earlier keys.
	Result<void, YamlParseError> Attach(YamlReader reader, uint32 id)
	{
		if (mBuild.mOpen.IsEmpty)
		{
			mRoot = id;
			return .Ok;
		}
		uint32 parent = mBuild.mOpen.Back;
		YamlTree.LinkLastFresh(mNodes.Ptr, parent, id);
		ref YamlNodeRecord parentRecord = ref mNodes[parent];
		if (parentRecord.mKind != .Mapping)
			return .Ok;
		bool value = (parentRecord.mCount & 1) == 0;
		if (value)
			mNodes[id].mFlags |= .Value;
		// A merge key marks its mapping (its value is checked once complete: CheckMerges)
		else if (mNodes[id].mLength == 2 && mMergeKeys && IsMergeKey(id))
			parentRecord.mFlags |= .Merge;
		if (mBuild.mDuplicates == .KeepAll)
			return .Ok;
		let keys = mBuild.mKeySets[mBuild.mOpenMappings - 1];
		if (value)
		{
			if (keys.mDropKey != 0)
				keys.mDropValue = id;
			return .Ok;
		}
		// A key: collections are only equal to themselves, and only an alias can repeat one
		ref YamlNodeRecord record = ref mNodes[id];
		if (record.mKind == .Mapping || record.mKind == .Sequence)
			return .Ok;
		YamlKeyValue key = KeyValue(id);
		if (key.mKind == .LongInt)
			return .Err(reader.MakeError(.ResourceLimitExceeded, scope $"An integer key has more digits than MaxRadixDigits ({mMaxRadixDigits}): it cannot be compared with the mapping's other keys", reader.Offset));
		int index = keys.IndexOf(key);
		if (index < 0)
		{
			keys.Add(key, id);
			return .Ok;
		}
		switch (mBuild.mDuplicates)
		{
		case .Error:
			let text = scope String();
			AppendKeyText(id, text);
			let error = reader.MakeError(.DuplicateKey, scope $"Duplicate key {text}: the mapping already has it (keys are compared as values: YamlReadConfig.DuplicateKeys)", reader.Offset);
			if (!mBuild.mCollect)
				return .Err(error);
			// Collect-errors: reported, and both entries kept
			AddError(error);
		case .LastWins:
			// The earlier entry goes; this one stays where it is
			uint32 earlier = keys.mKeys[index].node;
			uint32 earlierValue = mNodes[earlier].mNext;
			if (mSpans != null && earlierValue != 0)
				DropSource(parent, earlier, earlierValue);
			YamlTree.RemoveSubtree(mNodes.Ptr, earlier);
			if (earlierValue != 0)
				YamlTree.RemoveSubtree(mNodes.Ptr, earlierValue);
			keys.mKeys[index].node = id;
			mBuild.mDropped = true;
		case .FirstWins:
			keys.mDropKey = id;
		case .KeepAll:
			break;
		}
		return .Ok;
	}

	/// A node is complete: FirstWins drops a duplicate's entry once its value is.
	void Completed(uint32 id)
	{
		if (mBuild.mOpenMappings == 0 || mBuild.mOpen.IsEmpty)
			return;
		let keys = mBuild.mKeySets[mBuild.mOpenMappings - 1];
		if (keys.mDropValue == id && mNodes[id].mParent == mBuild.mOpen.Back)
		{
			if (mSpans != null)
				DropSource(mNodes[id].mParent, keys.mDropKey, id);
			YamlTree.RemoveSubtree(mNodes.Ptr, keys.mDropKey);
			YamlTree.RemoveSubtree(mNodes.Ptr, id);
			keys.mDropKey = 0;
			keys.mDropValue = 0;
			mBuild.mDropped = true;
		}
	}

	/// The key's text for a message: a scalar quoted, an alias as `*name`.
	void AppendKeyText(uint32 id, String output)
	{
		ref YamlNodeRecord record = ref mNodes[id];
		if (record.mKind == .Alias)
		{
			output.Append('*');
			output.Append(mNames[record.mAnchor]);
			return;
		}
		output.Append('`');
		YamlChar.AppendShortened(record.Text, output);
		output.Append('`');
	}

	// Resolution

	/// The node an alias refers to, or the node itself.
	[Inline]
	internal uint32 Follow(uint32 id) => mNodes[id].mKind == .Alias ? mNodes[id].mTarget : id;

	/// A scalar's resolution under the document's schema (cached in its record).
	internal YamlResolution Resolution(uint32 id)
	{
		ref YamlNodeRecord record = ref mNodes[id];
		switch (record.mKind)
		{
		case .Sequence: return .Of(.Sequence);
		case .Mapping: return .Of(.Mapping);
		case .Scalar: break;
		default: return .Of(.Invalid);
		}
		if (!record.mFlags.HasFlag(.Resolved))
		{
			StringView tag = record.mTag != 0 ? mNames[record.mTag] : default;
			record.mResolution = YamlResolver.Resolve(record.Text, tag, record.mStyle == .Plain, mSchema);
			record.mFlags |= .Resolved;
		}
		return record.mResolution;
	}
}

/// @brief A YAML stream: its documents, in order (`a: 1\n---\nb: 2` holds two).
public class YamlStream
{
	List<YamlDocument> mDocuments ~ DeleteContainerAndItems!(_);
	/// Documents of an earlier read, cleared, for the next (a stream read again keeps its memory).
	List<YamlDocument> mSpare ~ DeleteContainerAndItems!(_);
	/// Every error of a read with YamlReadConfig.CollectErrors.
	List<YamlDiagnostic> mErrors ~ DeleteContainerAndItems!(_);
	YamlComposer mComposer ~ delete _;
	/// The copy of the input the documents were read from (their undecoded values are views into it).
	TextArena mSource ~ delete _;
	StringView mSourceText;
	/// Read with PreserveStyle: the UTF-8 text the documents' ranges tile.
	bool mPreserving;
	StringView mPreserveText;

	/// @brief An empty stream.
	public this()
	{
		mDocuments = new .();
		mSpare = new .();
		mErrors = new .();
		mComposer = new .();
		mSource = new .();
	}

	/// @brief The documents.
	public List<YamlDocument> Documents => mDocuments;

	/// @brief The number of documents.
	public int Count => mDocuments.Count;

	/// @brief The document at `index`.
	public YamlDocument this[int index] => mDocuments[index];

	/// @brief Remove every document.
	public void Clear()
	{
		for (let document in mDocuments)
		{
			document.Clear();
			mSpare.Add(document);
		}
		mDocuments.Clear();
		ClearAndDeleteItems!(mErrors);
		mSource.Reset();
		mSourceText = default;
		mPreserving = false;
		mPreserveText = default;
	}

	/// @brief Every error of a read with YamlReadConfig.CollectErrors, in order (each document's are also
	/// in its own Errors; those after the last document only here). The read returns the first.
	public List<YamlDiagnostic> Errors => mErrors;

	/// @brief Read every document of `input`.
	/// @param input The YAML text (UTF-8). Not a view of a document of this stream (a scalar's Value),
	/// which reading releases first: copy that.
	/// @param config The schema, duplicate-key policy, limits and source name.
	/// @return .Ok, or the first error (the stream is then empty).
	public Result<void, YamlParseError> Read(StringView input, YamlReadConfig config = .())
	{
		let sourceName = scope String(config.SourceName);
		var readConfig = config;
		readConfig.SourceName = sourceName;
		Clear();
		mSourceText = mSource.Copy(input);
		let reader = scope YamlReader(mSourceText, readConfig);
		return ReadAll(reader);
	}

	/// @brief Read every document of a stream.
	/// @param stream The YAML text (UTF-8), read from its current position.
	/// @param config The schema, duplicate-key policy, limits, buffer size and source name.
	/// @return .Ok, or the first error (the stream is then empty).
	public Result<void, YamlParseError> Read(Stream stream, YamlReadConfig config = .())
	{
		let sourceName = scope String(config.SourceName);
		var readConfig = config;
		readConfig.SourceName = sourceName;
		Clear();
		// PreserveStyle keeps the source: read whole first
		if (readConfig.PreserveStyle)
		{
			let bytes = scope List<uint8>();
			if (ReadShell.ReadStreamBytes(stream, readConfig.MaxInputBytes, bytes) case .Err(let error))
			{
				var parseError = YamlInput.Error(error);
				if (!readConfig.SourceName.IsEmpty)
					parseError.SetSource(readConfig.SourceName);
				return .Err(parseError);
			}
			return Read(StringView((char8*)bytes.Ptr, bytes.Count), readConfig);
		}
		let reader = scope YamlReader();
		reader.Reset(stream, readConfig);
		return ReadAll(reader);
	}

	/// @brief Read every document of a file.
	/// @param path The file.
	/// @param config The schema, duplicate-key policy, limits and source name (the path, when empty).
	/// @return .Ok, or the first error (the stream is then empty).
	public Result<void, YamlParseError> ReadFile(StringView path, YamlReadConfig config = .())
	{
		let bytes = scope List<uint8>();
		let sourceName = scope String(config.SourceName.IsEmpty ? path : config.SourceName);
		var fileConfig = config;
		fileConfig.SourceName = sourceName;
		if (ReadShell.ReadFileBytes(path, fileConfig.MaxInputBytes, bytes) case .Err(let error))
		{
			Clear();
			var parseError = YamlInput.Error(error);
			parseError.SetSource(fileConfig.SourceName);
			return .Err(parseError);
		}
		return Read(StringView((char8*)bytes.Ptr, bytes.Count), fileConfig);
	}

	Result<void, YamlParseError> ReadAll(YamlReader reader)
	{
		if (reader.Next() case .Err(let startError))
		{
			Clear();
			return .Err(startError);
		}
		while (true)
		{
			let document = mSpare.IsEmpty ? new YamlDocument() : mSpare.PopBack();
			document.mSourceStart = mSourceText.Ptr;
			document.mSourceEnd = mSourceText.Ptr + mSourceText.Length;
			switch (document.ReadNext(reader, mComposer))
			{
			case .Ok(let read):
				if (!read)
				{
					mSpare.Add(document);
					// Positions are found in the UTF-8 text: the source copy, or the transcoding of UTF-16/32
					// input copied once for every document
					StringView text = reader.InputText;
					if (!text.IsEmpty && (text.Ptr < mSourceText.Ptr || text.Ptr >= mSourceText.Ptr + mSourceText.Length))
						text = mSource.Copy(text);
					for (let each in mDocuments)
						each.SetPositionText(text);
					// PreserveStyle: the documents' parts tile the text (each to where the next starts)
					if (reader.Config.PreserveStyle && reader.InputText.Ptr != null)
					{
						mPreserving = true;
						mPreserveText = text;
						int previous = 0;
						for (int i < mDocuments.Count)
						{
							let each = mDocuments[i];
							each.mRangeStart = previous;
							each.mRangeEnd = i == mDocuments.Count - 1 ? text.Length : Math.Max(each.mEndBoundary, previous);
							previous = each.mRangeEnd;
						}
					}
					// Collect-errors: every error (those after the last document too), the first returned,
					// and the documents as they could be read
					for (let each in mDocuments)
					{
						if (each.HasErrors)
						{
							for (let error in each.Errors)
								mErrors.Add(new .(error.Error));
						}
					}
					if (document.HasErrors)
					{
						for (let error in document.Errors)
							mErrors.Add(new .(error.Error));
					}
					document.Clear();
					if (!mErrors.IsEmpty)
						return .Err(mErrors[0].Error);
					return .Ok;
				}
				mDocuments.Add(document);
			case .Err(let error):
				mSpare.Add(document);
				Clear();
				return .Err(error);
			}
		}
	}
}
