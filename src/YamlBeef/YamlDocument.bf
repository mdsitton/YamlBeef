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
	Resolved = 4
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
		Float,
		String,
		/// A scalar with a tag no schema resolves (`!foo a`), or invalid for its tag: the tag and text.
		Tagged,
		/// A collection: the node.
		Node
	}

	public Kind mKind;
	public uint64 mBits;
	public StringView mText;

	public int GetHashCode()
	{
		int hash = (int)mKind * 31 + mBits.GetHashCode();
		if (!mText.IsEmpty)
			hash = hash * 31 + mText.GetHashCode();
		return hash;
	}

	public bool Equals(YamlKeyValue other) => mKind == other.mKind && mBits == other.mBits && mText == other.mText;
}

/// The keys of one open mapping while a document is built: a scan for few keys, an index for many.
internal class YamlKeySet
{
	public GrowList<(YamlKeyValue key, uint32 node, int hash)> mKeys ~ delete _;
	public Dictionary<YamlKeyValue, int> mIndex ~ delete _;
	/// FirstWins: a duplicate key whose entry is dropped once its value is read, and that value.
	public uint32 mDropKey;
	public uint32 mDropValue;

	public this()
	{
		mKeys = new .();
	}

	public void Clear()
	{
		mKeys.Clear();
		mIndex?.Clear();
		mDropKey = 0;
		mDropValue = 0;
	}

	/// The position of `key` (whose hash is `hash`) among the keys, or -1.
	public int IndexOf(YamlKeyValue key, int hash)
	{
		if (mIndex != null)
			return mIndex.TryGetValue(key, let index) ? index : -1;
		for (int i < mKeys.Count)
		{
			if (mKeys[i].hash == hash && mKeys[i].key == key)
				return i;
		}
		return -1;
	}

	public void Add(YamlKeyValue key, uint32 node, int hash)
	{
		mKeys.Add((key, node, hash));
		if (mIndex != null)
			mIndex[key] = mKeys.Count - 1;
		else if (mKeys.Count > 16)
		{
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
		mAnchors.Clear();
		mOpen.Clear();
		mOpenMappings = 0;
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

	/// The build state while the document is read (the reader's YamlComposer).
	YamlComposer mBuild;

	/// @brief An empty document.
	public this()
	{
		mNodes = new .();
		mText = new .();
		Clear();
	}

	/// The name table, created by the first name.
	InternTable Names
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
		ClearNodes();
	}

	/// Removes the nodes but keeps the text (the source copy a read is about to use).
	void ClearNodes()
	{
		mNodes.Clear();
		mNodes.AddDefault();
		mNames?.Clear();
		mRoot = 0;
		mSchema = .Core;
		mExplicitStart = false;
		mExplicitEnd = false;
		mVersionMajor = 0;
		mVersionMinor = 0;
		mMaxAliasExpansion = 0;
	}

	/// @brief The root node: invalid when the stream had no document.
	public YamlNode Root => mRoot != 0 ? .(this, mRoot) : default;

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

	/// @brief Read the only document of `input` (a stream of no documents leaves Root invalid; more than
	/// one is a MultipleDocuments error: read those with YamlStream).
	/// @param input The YAML text (UTF-8).
	/// @param config The schema, duplicate-key policy, limits and source name.
	/// @return .Ok, or the first error.
	public Result<void, YamlParseError> Read(StringView input, YamlReadConfig config = .())
	{
		// One copy of the whole input, read in place: values that need no decoding stay views of it
		Clear();
		StringView source = mText.Copy(input);
		mSourceStart = source.Ptr;
		mSourceEnd = source.Ptr + source.Length;
		let reader = scope YamlReader(source, config);
		return ReadOnly(reader);
	}

	/// @brief Read the only document of a stream (see Read(StringView)).
	/// @param stream The YAML text (UTF-8), read from its current position.
	/// @param config The schema, duplicate-key policy, limits, buffer size and source name.
	/// @return .Ok, or the first error.
	public Result<void, YamlParseError> Read(Stream stream, YamlReadConfig config = .())
	{
		Clear();
		let reader = scope YamlReader();
		reader.Reset(stream, config);
		return ReadOnly(reader);
	}

	/// @brief Read the only document of a file (see Read(StringView)).
	/// @param path The file.
	/// @param config The schema, duplicate-key policy, limits and source name (the path, when empty).
	/// @return .Ok, or the first error.
	public Result<void, YamlParseError> ReadFile(StringView path, YamlReadConfig config = .())
	{
		let bytes = scope List<uint8>();
		var fileConfig = config;
		if (fileConfig.SourceName.IsEmpty)
			fileConfig.SourceName = path;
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
			return .Ok;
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
		let first = Try!(reader.Next());
		if (first == .StreamEnd)
			return false;
		let config = reader.Config;
		mExplicitStart = reader.IsExplicit;
		mVersionMajor = (int32)reader.VersionMajor;
		mVersionMinor = (int32)reader.VersionMinor;
		mSchema = config.Schema;
		if (mSchema == .Core && config.Yaml11Directive && mVersionMajor == 1 && mVersionMinor == 1)
			mSchema = .Yaml11;
		mMaxAliasExpansion = config.MaxAliasExpansion;
		mBuild.Start(config.DuplicateKeys);
		while (true)
		{
			let event = Try!(reader.Next());
			switch (event)
			{
			case .DocumentEnd:
				mExplicitEnd = reader.IsExplicit;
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
				Completed(id);
			case .Scalar:
				uint32 id = AddNode(reader, .Scalar);
				Try!(Attach(reader, id));
				Completed(id);
			case .Alias:
				uint32 nameId = Names.Intern(reader.Value);
				if (!mBuild.mAnchors.TryGetValue(nameId, let target))
					return .Err(reader.MakeError(.UndefinedAlias, scope $"The alias *{reader.Value} refers to no anchor before it in this document", reader.Offset, 1 + reader.Value.Length));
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

	/// A new node for the reader's current event, with its tag, anchor, text and offset.
	uint32 AddNode(YamlReader reader, YamlNodeKind kind)
	{
		uint32 id = (uint32)mNodes.Count;
		ref YamlNodeRecord record = ref mNodes.AddDefault();
		record.mKind = kind;
		reader.Describe(var text, let anchor, let tag, let style, let flag, out record.mOffset);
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
				mBuild.mAnchors[record.mAnchor] = id;
			}
		}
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
		if (parentRecord.mKind != .Mapping || mBuild.mDuplicates == .KeepAll)
			return .Ok;
		let keys = mBuild.mKeySets[mBuild.mOpenMappings - 1];
		if ((parentRecord.mCount & 1) == 0)
		{
			// A value
			if (keys.mDropKey != 0)
				keys.mDropValue = id;
			return .Ok;
		}
		// A key: collections are only equal to themselves, and only an alias can repeat one
		ref YamlNodeRecord record = ref mNodes[id];
		if (record.mKind == .Mapping || record.mKind == .Sequence)
			return .Ok;
		YamlKeyValue key = KeyValue(id);
		int hash = key.GetHashCode();
		int index = keys.IndexOf(key, hash);
		if (index < 0)
		{
			keys.Add(key, id, hash);
			return .Ok;
		}
		switch (mBuild.mDuplicates)
		{
		case .Error:
			let text = scope String();
			AppendKeyText(id, text);
			return .Err(reader.MakeError(.DuplicateKey, scope $"Duplicate key {text}: the mapping already has it (keys are compared as values: YamlReadConfig.DuplicateKeys)", reader.Offset));
		case .LastWins:
			// The earlier entry goes; this one stays where it is
			uint32 earlier = keys.mKeys[index].node;
			uint32 earlierValue = mNodes[earlier].mNext;
			YamlTree.RemoveSubtree(mNodes.Ptr, earlier);
			if (earlierValue != 0)
				YamlTree.RemoveSubtree(mNodes.Ptr, earlierValue);
			keys.mKeys[index].node = id;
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
			YamlTree.RemoveSubtree(mNodes.Ptr, keys.mDropKey);
			YamlTree.RemoveSubtree(mNodes.Ptr, id);
			keys.mDropKey = 0;
			keys.mDropValue = 0;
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
		StringView text = record.Text;
		if (text.Length > 60)
		{
			output.Append(text.Substring(0, 57));
			output.Append("...");
		}
		else
			output.Append(text);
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

	/// A big integer's value as decimal digits.
	internal void AppendBigInt(uint32 id, YamlResolution resolution, String output)
	{
		StringView text = mNodes[id].Text;
		BigDecimal.AppendRadixAsDecimal(output, text.Substring(resolution.BigDigitsStart), resolution.BigRadix, resolution.BigNegative);
	}

	/// The key `id` (a scalar or an alias) as a value, for the duplicate check.
	YamlKeyValue KeyValue(uint32 id)
	{
		uint32 target = Follow(id);
		ref YamlNodeRecord record = ref mNodes[target];
		YamlKeyValue key = default;
		if (record.mKind != .Scalar)
		{
			key.mKind = .Node;
			key.mBits = target;
			return key;
		}
		YamlResolution resolution = Resolution(target);
		switch (resolution.mType)
		{
		case .Null:
			key.mKind = .Null;
		case .Bool:
			key.mKind = .Bool;
			key.mBits = resolution.mBits;
		case .Int:
			switch (resolution.mIntKind)
			{
			case .Int64:
				key.mKind = .Int;
				key.mBits = resolution.mBits;
			case .UInt64:
				key.mKind = .UInt;
				key.mBits = resolution.mBits;
			case .Big:
				key.mKind = .BigInt;
				let digits = scope String();
				AppendBigInt(target, resolution, digits);
				key.mText = mText.Copy(digits);
			}
		case .Float:
			key.mKind = .Float;
			double value = FloatBits.FromBits(resolution.mBits);
			// Equal values are equal keys: -0.0 is 0.0, and every NaN is .nan
			if (value == 0)
				value = 0;
			key.mBits = value.IsNaN ? 0x7FF8000000000000UL : FloatBits.ToBits(value);
		case .String:
			StringView tag = record.mTag != 0 ? mNames[record.mTag] : default;
			if (tag.IsEmpty || tag == "!" || tag == "tag:yaml.org,2002:str")
				key.mKind = .String;
			else
			{
				key.mKind = .Tagged;
				key.mBits = record.mTag;
			}
			key.mText = record.Text;
		default:
			key.mKind = .Tagged;
			key.mBits = record.mTag;
			key.mText = record.Text;
		}
		return key;
	}
}

/// @brief A YAML stream: its documents, in order (`a: 1\n---\nb: 2` holds two).
public class YamlStream
{
	List<YamlDocument> mDocuments ~ DeleteContainerAndItems!(_);
	/// Documents of an earlier read, cleared, for the next (a stream read again keeps its memory).
	List<YamlDocument> mSpare ~ DeleteContainerAndItems!(_);
	YamlComposer mComposer ~ delete _;
	/// The copy of the input the documents were read from (their undecoded values are views into it).
	TextArena mSource ~ delete _;
	StringView mSourceText;

	/// @brief An empty stream.
	public this()
	{
		mDocuments = new .();
		mSpare = new .();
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
		mSource.Reset();
		mSourceText = default;
	}

	/// @brief Read every document of `input`.
	/// @param input The YAML text (UTF-8).
	/// @param config The schema, duplicate-key policy, limits and source name.
	/// @return .Ok, or the first error (the stream is then empty).
	public Result<void, YamlParseError> Read(StringView input, YamlReadConfig config = .())
	{
		Clear();
		mSourceText = mSource.Copy(input);
		let reader = scope YamlReader(mSourceText, config);
		return ReadAll(reader);
	}

	/// @brief Read every document of a stream.
	/// @param stream The YAML text (UTF-8), read from its current position.
	/// @param config The schema, duplicate-key policy, limits, buffer size and source name.
	/// @return .Ok, or the first error (the stream is then empty).
	public Result<void, YamlParseError> Read(Stream stream, YamlReadConfig config = .())
	{
		Clear();
		let reader = scope YamlReader();
		reader.Reset(stream, config);
		return ReadAll(reader);
	}

	/// @brief Read every document of a file.
	/// @param path The file.
	/// @param config The schema, duplicate-key policy, limits and source name (the path, when empty).
	/// @return .Ok, or the first error (the stream is then empty).
	public Result<void, YamlParseError> ReadFile(StringView path, YamlReadConfig config = .())
	{
		let bytes = scope List<uint8>();
		var fileConfig = config;
		if (fileConfig.SourceName.IsEmpty)
			fileConfig.SourceName = path;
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
					document.Clear();
					mSpare.Add(document);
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
