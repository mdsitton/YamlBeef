using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// Merge keys (YAML 1.1's `<<`, YamlReadConfig.MergeKeys): the document keeps `<<` as written; lookups,
/// JSON output and typed reads see the mapping's effective entries. Each `<<` stands for the entries of
/// its mapping (or of each mapping of its sequence, earlier ones first) that the mapping does not have
/// itself: explicit keys win wherever they are.
extension YamlDocument
{
	/// Merge keys apply (YamlReadConfig.MergeKeys of the read).
	internal bool mMergeKeys;

	/// Whether `key` is a merge key: a plain `<<`, untagged or `!!merge`.
	internal bool IsMergeKey(uint32 key)
	{
		ref YamlNodeRecord record = ref mNodes[key];
		if (record.mKind != .Scalar || record.mLength != 2 || record.mStyle != .Plain || record.mText[0] != '<' || record.mText[1] != '<')
			return false;
		return record.mTag == 0 || mNames[record.mTag] == "tag:yaml.org,2002:merge";
	}

	/// Whether `value` can be merged: a mapping (through an alias), or a sequence of them.
	internal bool IsMergeable(uint32 value)
	{
		uint32 node = Follow(value);
		if (mNodes[node].mKind == .Mapping)
			return true;
		if (mNodes[node].mKind != .Sequence)
			return false;
		for (uint32 item = mNodes[node].mFirstChild; item != 0; item = mNodes[item].mNext)
		{
			if (mNodes[Follow(item)].mKind != .Mapping)
				return false;
		}
		return true;
	}

	/// A complete mapping with merge keys: their values must be mergeable.
	internal Result<void, YamlParseError> CheckMerges(YamlReader reader, uint32 mapping)
	{
		for (uint32 key = mNodes[mapping].mFirstChild; key != 0; key = mNodes[mNodes[key].mNext].mNext)
		{
			uint32 value = mNodes[key].mNext;
			if (value == 0)
				break;
			if (!IsMergeKey(key) || IsMergeable(value))
				continue;
			let error = reader.MakeError(.InvalidValue, "A merge key's value must be a mapping, an alias of one, or a sequence of them (YamlReadConfig.MergeKeys)", mNodes[value].mOffset);
			if (!mBuild.mCollect)
				return .Err(error);
			AddError(error);
		}
		return .Ok;
	}

	/// A complete collection with a standard tag must have its shape: `!!map` and `!!set` (null values)
	/// a mapping, `!!seq` a sequence, `!!omap` and `!!pairs` a sequence of one-pair mappings (`!!omap`'s
	/// keys distinct). A scalar's tag is checked when it resolves.
	internal Result<void, YamlParseError> CheckCollectionTag(YamlReader reader, uint32 id)
	{
		ref YamlNodeRecord record = ref mNodes[id];
		if (record.mTag == 0 || (record.mKind != .Mapping && record.mKind != .Sequence))
			return .Ok;
		StringView tag = mNames[record.mTag];
		if (!tag.StartsWith(YamlResolver.TagPrefix))
			return .Ok;
		StringView name = tag.Substring(YamlResolver.TagPrefix.Length);
		bool mapping = record.mKind == .Mapping;
		StringView problem = default;
		switch (name)
		{
		case "map":
			if (!mapping)
				problem = "`!!map` needs a mapping";
		case "seq":
			if (mapping)
				problem = "`!!seq` needs a sequence";
		case "set":
			if (!mapping)
				problem = "`!!set` needs a mapping";
			else
			{
				for (uint32 key = record.mFirstChild; key != 0 && problem.IsEmpty; key = mNodes[mNodes[key].mNext].mNext)
				{
					uint32 value = mNodes[key].mNext;
					if (value == 0)
						break;
					if (mNodes[Follow(value)].mKind != .Scalar || Resolution(Follow(value)).mType != .Null)
						problem = "A `!!set`'s values must be null (`? key`)";
				}
			}
		case "omap", "pairs":
			if (mapping)
				problem = name == "omap" ? "`!!omap` needs a sequence of one-pair mappings" : "`!!pairs` needs a sequence of one-pair mappings";
			else
			{
				let keys = scope YamlKeySet();
				for (uint32 item = record.mFirstChild; item != 0 && problem.IsEmpty; item = mNodes[item].mNext)
				{
					uint32 pair = Follow(item);
					if (mNodes[pair].mKind != .Mapping || mNodes[pair].mCount != 2)
						problem = "Each entry of an `!!omap` or `!!pairs` must be a one-pair mapping";
					else if (name == "omap")
					{
						uint32 key = mNodes[pair].mFirstChild;
						YamlKeyValue value = KeyValue(key);
						if (keys.IndexOf(value) >= 0)
							problem = "An `!!omap`'s keys must be distinct";
						else
							keys.Add(value, key);
					}
				}
			}
		default:
		}
		if (problem.IsEmpty)
			return .Ok;
		let error = reader.MakeError(.InvalidValue, problem, record.mOffset);
		if (!mBuild.mCollect)
			return .Err(error);
		AddError(error);
		return .Ok;
	}

	/// The effective entries of `mapping` (which has merge keys) appended to `output`: its own entries
	/// in order, each `<<` replaced by the entries it merges that no explicit key and no earlier merge
	/// gave (`merged` set on those). `work` counts the mappings and entries looked at, against the alias budget: a
	/// mapping that merges two that merge two each... has few entries and takes 2^depth steps to find.
	internal Result<void, YamlParseError> MergedEntries(uint32 mapping, List<(uint32 key, uint32 value, bool merged)> output, ref int work)
	{
		// Mappings that merge mappings that merge... are kept here, not on the stack: a document decides how
		// many there are
		let first = scope MergeFrame(output, false);
		OpenMerge(first, mapping);
		let frames = scope List<MergeFrame>();
		frames.Add(first);
		HashSet<uint32> open = null;
		defer
		{
			delete open;
			for (int i = 1; i < frames.Count; i++)
				delete frames[i];
		}
		while (true)
		{
			let frame = frames.Back;
			uint32 source;
			if (frame.mItem != 0)
			{
				// The next mapping of a merge key's sequence
				uint32 item = frame.mItem;
				frame.mItem = mNodes[item].mNext;
				source = Follow(item);
				if (mNodes[source].mKind != .Mapping)
					return .Err(JsonError(.InvalidValue, "A merge key's sequence holds something other than mappings", item));
			}
			else if (frame.mKey != 0)
			{
				uint32 key = frame.mKey;
				uint32 value = mNodes[key].mNext;
				frame.mKey = value != 0 ? mNodes[value].mNext : 0;
				if (value == 0)
					continue;
				if (!IsMergeKey(key))
				{
					frame.mEntries.Add((key, value, false));
					continue;
				}
				source = Follow(value);
				if (mNodes[source].mKind == .Sequence)
				{
					frame.mItem = mNodes[source].mFirstChild;
					continue;
				}
				if (mNodes[source].mKind != .Mapping)
					return .Err(JsonError(.InvalidValue, "A merge key's value must be a mapping, an alias of one, or a sequence of them", value));
			}
			else
			{
				// Complete: its entries join those of the one that merges it
				if (frames.Count == 1)
					return .Ok;
				let into = frames[frames.Count - 2];
				for (let entry in frame.mEntries)
					Try!(MergeEntry(entry.key, entry.value, frame.mMapping, into.mKeys, into.mEntries, ref work));
				open.Remove(frame.mMapping);
				frames.PopBack();
				delete frame;
				continue;
			}
			// (A mapping counts too: ones without entries can be merged 2^depth times as well)
			Try!(CountMerged(source, ref work));
			if (mNodes[source].mFlags.HasFlag(.Merge))
			{
				if (open == null)
					open = new .();
				if (source == mapping || !open.Add(source))
					return .Err(JsonError(.CyclicAlias, "Merge keys merge a mapping into itself (through aliases)", source));
				let next = new MergeFrame(new .(), true);
				frames.Add(next);
				OpenMerge(next, source);
				continue;
			}
			for (uint32 key = mNodes[source].mFirstChild; key != 0; key = mNodes[mNodes[key].mNext].mNext)
			{
				uint32 value = mNodes[key].mNext;
				if (value == 0)
					break;
				Try!(MergeEntry(key, value, source, frame.mKeys, frame.mEntries, ref work));
			}
		}
	}

	/// A mapping whose merge keys are being applied (MergedEntries).
	class MergeFrame
	{
		public uint32 mMapping;
		/// Its next key, and the next item of the sequence its current merge key has.
		public uint32 mKey;
		public uint32 mItem;
		/// Its explicit keys, and those merged so far.
		public YamlKeySet mKeys = new .() ~ delete _;
		public List<(uint32 key, uint32 value, bool merged)> mEntries;
		bool mOwnsEntries;

		public this(List<(uint32 key, uint32 value, bool merged)> entries, bool owns)
		{
			mEntries = entries;
			mOwnsEntries = owns;
		}

		public ~this()
		{
			if (mOwnsEntries)
				delete mEntries;
		}
	}

	/// Starts with `mapping`: its explicit keys win wherever they are.
	void OpenMerge(MergeFrame frame, uint32 mapping)
	{
		frame.mMapping = mapping;
		frame.mKey = mNodes[mapping].mFirstChild;
		for (uint32 key = frame.mKey; key != 0; key = mNodes[mNodes[key].mNext].mNext)
		{
			if (!IsMergeKey(key))
			{
				YamlKeyValue value = KeyValue(key);
				if (frame.mKeys.IndexOf(value) < 0)
					frame.mKeys.Add(value, key);
			}
			if (mNodes[key].mNext == 0)
				break;
		}
	}

	/// An entry of `source`, unless its key is among `keys` (the merging mapping's explicit ones, and
	/// those merged before), which it joins.
	Result<void, YamlParseError> MergeEntry(uint32 key, uint32 value, uint32 source, YamlKeySet keys, List<(uint32 key, uint32 value, bool merged)> output, ref int work)
	{
		Try!(CountMerged(source, ref work));
		YamlKeyValue keyValue = KeyValue(key);
		if (keys.IndexOf(keyValue) < 0)
		{
			keys.Add(keyValue, key);
			output.Add((key, value, true));
		}
		return .Ok;
	}

	/// One more of `source`'s entries, or the mapping itself, looked at.
	[Inline]
	Result<void, YamlParseError> CountMerged(uint32 source, ref int work)
	{
		int budget = AliasBudget();
		if (++work > budget)
			return .Err(JsonError(.ResourceLimitExceeded, scope $"Merge keys go through more entries than MaxAliasExpansion allows ({budget})", source));
		return .Ok;
	}

	/// The value of the scalar key `text` in `mapping` (which has merge keys), merges applied; 0 if none.
	internal uint32 FindMerged(uint32 mapping, StringView text)
	{
		let entries = scope List<(uint32 key, uint32 value, bool merged)>();
		int work = 0;
		if (MergedEntries(mapping, entries, ref work) case .Err)
			return 0;
		for (let entry in entries)
		{
			ref YamlNodeRecord key = ref mNodes[Follow(entry.key)];
			if (key.mKind == .Scalar && key.Text == text)
				return entry.value;
		}
		return 0;
	}
}

/// @brief A mapping's entries with its merge keys applied (YamlBind.Entries): its own entries, each `<<`
/// replaced by the entries it merges. Owns a list when there were merges (Dispose frees it).
public struct YamlMergedEntries : IEnumerable<YamlEntry>, IDisposable
{
	YamlNode mMapping;
	List<YamlEntry> mList;

	internal this(YamlNode mapping, List<YamlEntry> list)
	{
		mMapping = mapping;
		mList = list;
	}

	public void Dispose() mut
	{
		DeleteAndNullify!(mList);
	}

	public Enumerator GetEnumerator() => .(mMapping, mList);

	public struct Enumerator : IEnumerator<YamlEntry>
	{
		YamlEntryList.Enumerator mDirect;
		List<YamlEntry> mList;
		int mIndex;

		public this(YamlNode mapping, List<YamlEntry> list)
		{
			mDirect = YamlEntryList(mapping).GetEnumerator();
			mList = list;
			mIndex = 0;
		}

		public Result<YamlEntry> GetNext() mut
		{
			if (mList == null)
				return mDirect.GetNext();
			if (mIndex >= mList.Count)
				return .Err;
			return mList[mIndex++];
		}
	}
}
