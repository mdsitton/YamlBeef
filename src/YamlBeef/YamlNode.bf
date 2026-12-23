using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// @brief A handle to a node of a YamlDocument (the document owns the node; a default handle is invalid,
/// and every accessor of an invalid handle returns a neutral value). The value accessors (`Type`,
/// `TryGet...`, indexers, `Count`) look through aliases to the anchored node; `Kind`, `Tag`, `Anchor` and
/// the styles describe the node as written.
public struct YamlNode : IEquatable<YamlNode>
{
	internal YamlDocument mDocument;
	internal uint32 mId;
	internal uint32 mGeneration;

	internal this(YamlDocument document, uint32 id)
	{
		mDocument = document;
		mId = id;
		mGeneration = document.mGeneration;
	}

	/// @brief Whether the handle names a node: a lookup that finds nothing gives an invalid one, and a
	/// node removed, or of a document read again or cleared since, is invalid.
	public bool IsValid => mDocument != null && mId != 0 && mGeneration == mDocument.mGeneration && mId < (uint32)mDocument.mNodes.Count &&
		!mDocument.mNodes[mId].IsRemoved;

	/// @brief The document.
	public YamlDocument Document => mDocument;

	ref YamlNodeRecord Record => ref mDocument.mNodes[mId];

	// As written

	/// @brief What the node is as written (an alias is an Alias; `Resolved` is what it refers to).
	public YamlNodeKind Kind => IsValid ? Record.mKind : .None;

	/// @brief The tag as written, in full (`tag:yaml.org,2002:str` for `!!str`, `!` for the non-specific
	/// tag), or empty when the node has none.
	public StringView Tag => IsValid && Record.mTag != 0 ? mDocument.mNames[Record.mTag] : default;

	/// @brief The node's anchor name, or empty. For an alias: the name it refers to.
	public StringView Anchor => IsValid && Record.mAnchor != 0 ? mDocument.mNames[Record.mAnchor] : default;

	/// @brief A scalar's style as written.
	public YamlScalarStyle ScalarStyle => IsValid ? Record.mStyle : .Plain;

	/// @brief A collection's style as written.
	public YamlCollectionStyle CollectionStyle => IsValid && Record.mFlags.HasFlag(.Flow) ? .Flow : .Block;

	/// @brief A scalar's content (after escapes and folding), as written: `12` and `"12"` both give
	/// `12`. Empty for collections; an alias gives its target's.
	public StringView Value
	{
		get
		{
			if (!IsValid)
				return default;
			ref YamlNodeRecord record = ref mDocument.mNodes[mDocument.Follow(mId)];
			return record.mKind == .Scalar ? record.Text : default;
		}
	}

	/// @brief Byte offset of the node in the input (its first property, or its content; in the UTF-8
	/// text when the input was UTF-16/32).
	public int Offset => IsValid ? Record.mOffset : 0;

	/// @brief Where the node starts: its 1-based line and column (in code points), for messages such as
	/// "port at config.yaml:12:5". A document read from text always has them; one read from a Stream when
	/// YamlReadConfig.Positions was set.
	/// @param line Receives the line.
	/// @param column Receives the column.
	/// @return Whether the position is known.
	public bool TryGetPosition(out int line, out int column)
	{
		line = 0;
		column = 0;
		return IsValid && mDocument.TryGetPosition(mId, out line, out column);
	}

	// Structure

	/// @brief The node an alias refers to; any other node itself.
	public YamlNode Resolved => IsValid ? YamlNode(mDocument, mDocument.Follow(mId)) : default;

	/// @brief Whether the node is an alias.
	public bool IsAlias => Kind == .Alias;

	/// @brief The parent collection, or invalid for the root.
	public YamlNode Parent => IsValid && Record.mParent != 0 ? YamlNode(mDocument, Record.mParent) : default;

	/// @brief Whether the node is a mapping's key.
	public bool IsKey
	{
		get
		{
			if (!IsValid || Record.mParent == 0 || mDocument.mNodes[Record.mParent].mKind != .Mapping)
				return false;
			// Keys are the odd children: count back to the first
			int index = 0;
			for (uint32 id = Record.mPrev; id != 0; id = mDocument.mNodes[id].mPrev)
				index++;
			return (index & 1) == 0;
		}
	}

	/// @brief A sequence's entries, or a mapping's entries (key-value pairs); 0 for scalars.
	public int Count
	{
		get
		{
			if (!IsValid)
				return 0;
			ref YamlNodeRecord record = ref mDocument.mNodes[mDocument.Follow(mId)];
			switch (record.mKind)
			{
			case .Sequence: return record.mCount;
			case .Mapping: return record.mCount / 2;
			default: return 0;
			}
		}
	}

	/// @brief A sequence's entry at `index` (invalid out of range).
	public YamlNode this[int index]
	{
		get
		{
			if (!IsValid || index < 0)
				return default;
			uint32 target = mDocument.Follow(mId);
			if (mDocument.mNodes[target].mKind != .Sequence)
				return default;
			uint32 id = mDocument.mNodes[target].mFirstChild;
			for (int i = 0; i < index && id != 0; i++)
				id = mDocument.mNodes[id].mNext;
			return id != 0 ? YamlNode(mDocument, id) : default;
		}
	}

	/// @brief A mapping's value for the first scalar key whose content is `key` (`port` finds `port:`,
	/// `"port":` and `*alias:` of a scalar `port`), with merge keys applied (YamlReadConfig.MergeKeys:
	/// a key `<<: *base` provides is found), or invalid.
	public YamlNode this[StringView key]
	{
		get
		{
			if (!IsValid)
				return default;
			uint32 target = mDocument.Follow(mId);
			if (mDocument.mNodes[target].mKind != .Mapping)
				return default;
			// Merge keys: the merged entries
			if (mDocument.mNodes[target].mFlags.HasFlag(.Merge))
			{
				uint32 value = mDocument.FindMerged(target, key);
				return value != 0 ? YamlNode(mDocument, value) : default;
			}
			for (uint32 id = mDocument.mNodes[target].mFirstChild; id != 0; id = mDocument.mNodes[mDocument.mNodes[id].mNext].mNext)
			{
				ref YamlNodeRecord keyRecord = ref mDocument.mNodes[mDocument.Follow(id)];
				if (keyRecord.mKind == .Scalar && keyRecord.Text == key)
					return YamlNode(mDocument, mDocument.mNodes[id].mNext);
				if (mDocument.mNodes[id].mNext == 0)
					break;
			}
			return default;
		}
	}

	/// @brief Whether a mapping has a scalar key `key`.
	public bool Contains(StringView key) => this[key].IsValid;

	/// @brief The children as written: a sequence's entries, or a mapping's keys and values
	/// alternately.
	public YamlNodeList Children => .(IsValid ? YamlNode(mDocument, mDocument.Follow(mId)) : default);

	/// @brief A mapping's entries as key-value pairs.
	public YamlEntryList Entries => .(IsValid ? YamlNode(mDocument, mDocument.Follow(mId)) : default);

	// Values, resolved under the document's schema

	/// @brief The type under the document's schema (through an alias): a collection's kind, or what a
	/// scalar resolves to (`12` Int, `"12"` String, `~` Null, `!!int abc` Invalid).
	public YamlValueType Type => IsValid ? mDocument.Resolution(mDocument.Follow(mId)).mType : .Invalid;

	/// @brief The resolved tag in full: the tag as written, or the schema's for an untagged node
	/// (`tag:yaml.org,2002:int` for `12` under Core); empty for an Invalid scalar.
	public StringView ResolvedTag
	{
		get
		{
			if (!IsValid)
				return default;
			uint32 target = mDocument.Follow(mId);
			ref YamlNodeRecord record = ref mDocument.mNodes[target];
			if (record.mTag != 0 && mDocument.mNames[record.mTag] != "!")
				return mDocument.mNames[record.mTag];
			switch (mDocument.Resolution(target).mType)
			{
			case .Null: return "tag:yaml.org,2002:null";
			case .Bool: return "tag:yaml.org,2002:bool";
			case .Int: return "tag:yaml.org,2002:int";
			case .Float: return "tag:yaml.org,2002:float";
			case .String: return "tag:yaml.org,2002:str";
			case .Sequence: return "tag:yaml.org,2002:seq";
			case .Mapping: return "tag:yaml.org,2002:map";
			case .Timestamp: return "tag:yaml.org,2002:timestamp";
			case .Binary: return "tag:yaml.org,2002:binary";
			case .Invalid: return default;
			}
		}
	}

	/// @brief Whether the node resolves to null (`~`, `null`, an empty value under Core).
	public bool IsNull => Type == .Null;

	/// @brief The boolean, if the node resolves to one.
	public bool TryGetBool(out bool value)
	{
		value = false;
		if (!IsValid)
			return false;
		let resolution = mDocument.Resolution(mDocument.Follow(mId));
		if (resolution.mType != .Bool)
			return false;
		value = resolution.mBits != 0;
		return true;
	}

	/// @brief The boolean, or `fallback`.
	public bool GetBool(bool fallback = false) => TryGetBool(let value) ? value : fallback;

	/// @brief What an integer holds (Int64 for anything else).
	public YamlIntKind IntKind => Type == .Int ? mDocument.Resolution(mDocument.Follow(mId)).mIntKind : .Int64;

	/// @brief The integer, if the node resolves to one that fits int64.
	public bool TryGetInt64(out int64 value)
	{
		value = 0;
		if (!IsValid)
			return false;
		let resolution = mDocument.Resolution(mDocument.Follow(mId));
		if (resolution.mType != .Int || resolution.mIntKind != .Int64)
			return false;
		value = (int64)resolution.mBits;
		return true;
	}

	/// @brief The integer, or `fallback`.
	public int64 GetInt64(int64 fallback = 0) => TryGetInt64(let value) ? value : fallback;

	/// @brief The integer, if the node resolves to one from 0 to 2^64 − 1.
	public bool TryGetUInt64(out uint64 value)
	{
		value = 0;
		if (!IsValid)
			return false;
		let resolution = mDocument.Resolution(mDocument.Follow(mId));
		if (resolution.mType != .Int || resolution.mIntKind == .Big || (resolution.mIntKind == .Int64 && (int64)resolution.mBits < 0))
			return false;
		value = resolution.mBits;
		return true;
	}

	/// @brief The number as a double, if the node resolves to a float or an integer (big integers
	/// rounded).
	public bool TryGetDouble(out double value)
	{
		value = 0;
		if (!IsValid)
			return false;
		uint32 target = mDocument.Follow(mId);
		let resolution = mDocument.Resolution(target);
		switch (resolution.mType)
		{
		case .Float:
			value = FloatBits.FromBits(resolution.mBits);
			return true;
		case .Int:
			switch (resolution.mIntKind)
			{
			case .Int64: value = (double)(int64)resolution.mBits;
			case .UInt64: value = (double)resolution.mBits;
			case .Big: mDocument.BigFloats(target, resolution, out value, ?);
			}
			return true;
		default:
			return false;
		}
	}

	/// @brief The number as a float, rounded once (`(float)` of TryGetDouble's value rounds twice, which can
	/// give the neighbor of the nearest float), if the node resolves to a float or an integer.
	public bool TryGetFloat(out float value)
	{
		value = 0;
		if (!IsValid)
			return false;
		uint32 target = mDocument.Follow(mId);
		let resolution = mDocument.Resolution(target);
		switch (resolution.mType)
		{
		case .Float:
			value = YamlResolver.FloatOf(mDocument.mNodes[target].Text, FloatBits.FromBits(resolution.mBits));
			return true;
		case .Int:
			switch (resolution.mIntKind)
			{
			case .Int64: value = (float)(int64)resolution.mBits;
			case .UInt64: value = (float)resolution.mBits;
			case .Big: mDocument.BigFloats(target, resolution, ?, out value);
			}
			return true;
		default:
			return false;
		}
	}

	/// @brief The number as a double, or `fallback`.
	public double GetDouble(double fallback = 0) => TryGetDouble(let value) ? value : fallback;

	/// @brief An integer's value as decimal digits (any size: `0xFFFFFFFFFFFFFFFFFF` too).
	/// @param output The string to append to.
	/// @return False when the node is not an integer, or is one with more digits than
	/// YamlReadConfig.MaxRadixDigits in hexadecimal, octal or binary (its Value has them).
	public bool AppendInteger(String output)
	{
		if (Type != .Int)
			return false;
		uint32 target = mDocument.Follow(mId);
		let resolution = mDocument.Resolution(target);
		switch (resolution.mIntKind)
		{
		case .Int64: output.AppendF("{}", (int64)resolution.mBits);
		case .UInt64: output.AppendF("{}", resolution.mBits);
		case .Big:
			if (!mDocument.TryBigDigits(target, resolution, let digits))
				return false;
			output.Append(digits);
		}
		return true;
	}

	/// @brief The date and time, if the node resolves to a YAML 1.1 timestamp (`!!timestamp`, or a plain
	/// `2001-12-14` under YamlSchema.Yaml11).
	/// @param value Receives the fields.
	/// @return Whether it is one.
	public bool TryGetTimestamp(out YamlTimestamp value)
	{
		value = default;
		return Type == .Timestamp && YamlResolver.TryTimestamp(Value, out value);
	}

	/// @brief The bytes, if the node is `!!binary` (base64).
	/// @param output The list the bytes are appended to.
	/// @return Whether it is one.
	public bool TryGetBinary(List<uint8> output)
	{
		if (Type != .Binary)
			return false;
		YamlResolver.DecodeBase64(Value, output);
		return true;
	}

	/// @brief The text, if the node resolves to a string (`!!str`, a quoted scalar, a plain scalar no
	/// other type matches, or a scalar with a tag the schema does not resolve).
	public bool TryGetString(out StringView value)
	{
		value = default;
		if (Type != .String)
			return false;
		value = Value;
		return true;
	}

	/// @brief The string, or `fallback`.
	public StringView GetString(StringView fallback = "") => TryGetString(let value) ? value : fallback;

	public bool Equals(YamlNode other) => mDocument == other.mDocument && mId == other.mId;
	public static bool operator ==(YamlNode lhs, YamlNode rhs) => lhs.Equals(rhs);
	public static bool operator !=(YamlNode lhs, YamlNode rhs) => !lhs.Equals(rhs);
}

/// @brief A collection's children, for `for (let child in node.Children)`.
public struct YamlNodeList : IEnumerable<YamlNode>
{
	YamlNode mParent;

	internal this(YamlNode parent)
	{
		mParent = parent;
	}

	/// @brief The number of children (a mapping's keys and values both count).
	public int Count => mParent.IsValid ? mParent.mDocument.mNodes[mParent.mId].mCount : 0;

	public Enumerator GetEnumerator() => .(mParent);

	public struct Enumerator : IEnumerator<YamlNode>
	{
		YamlDocument mDocument;
		uint32 mNext;

		public this(YamlNode parent)
		{
			mDocument = parent.mDocument;
			mNext = parent.IsValid ? mDocument.mNodes[parent.mId].mFirstChild : 0;
		}

		public Result<YamlNode> GetNext() mut
		{
			if (mNext == 0)
				return .Err;
			uint32 id = mNext;
			mNext = mDocument.mNodes[id].mNext;
			return YamlNode(mDocument, id);
		}
	}
}

/// @brief A mapping entry: its key and value nodes.
public struct YamlEntry
{
	/// @brief The key (any node: scalar, collection or alias).
	public YamlNode Key;
	/// @brief The value.
	public YamlNode Value;
}

/// @brief A mapping's entries, for `for (let entry in node.Entries)`.
public struct YamlEntryList : IEnumerable<YamlEntry>
{
	YamlNode mMapping;

	internal this(YamlNode mapping)
	{
		mMapping = mapping;
	}

	/// @brief The number of entries.
	public int Count => mMapping.Kind == .Mapping ? mMapping.Count : 0;

	public Enumerator GetEnumerator() => .(mMapping);

	public struct Enumerator : IEnumerator<YamlEntry>
	{
		YamlDocument mDocument;
		uint32 mNext;

		public this(YamlNode mapping)
		{
			mDocument = mapping.mDocument;
			mNext = mapping.Kind == .Mapping ? mDocument.mNodes[mapping.mId].mFirstChild : 0;
		}

		public Result<YamlEntry> GetNext() mut
		{
			if (mNext == 0)
				return .Err;
			uint32 key = mNext;
			uint32 value = mDocument.mNodes[key].mNext;
			mNext = value != 0 ? mDocument.mNodes[value].mNext : 0;
			YamlEntry entry;
			entry.Key = YamlNode(mDocument, key);
			entry.Value = YamlNode(mDocument, value);
			return entry;
		}
	}
}
