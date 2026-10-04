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
				for (uint32 item = record.mFirstChild; item != 0 && problem.IsEmpty; item = mNodes[item].mNext)
				{
					uint32 pair = Follow(item);
					if (mNodes[pair].mKind != .Mapping || mNodes[pair].mCount != 2)
						problem = "Each entry of an `!!omap` or `!!pairs` must be a one-pair mapping";
					else if (name == "omap")
					{
						for (uint32 earlier = record.mFirstChild; earlier != item; earlier = mNodes[earlier].mNext)
						{
							if (KeysEqual(mNodes[Follow(earlier)].mFirstChild, mNodes[pair].mFirstChild))
								problem = "An `!!omap`'s keys must be distinct";
						}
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

	[Inline]
	bool KeysEqual(uint32 a, uint32 b)
	{
		if (a == b)
			return true;
		return KeyValue(a).Equals(KeyValue(b));
	}

	/// The effective entries of `mapping` (which has merge keys) appended to `output`: its own entries
	/// in order, each `<<` replaced by the entries it merges that no explicit key and no earlier merge
	/// gave (`merged` set on those).
	internal Result<void, YamlParseError> MergedEntries(uint32 mapping, List<(uint32 key, uint32 value, bool merged)> output, int depth = 0)
	{
		if (depth > 64)
			return .Err(JsonError(.CyclicAlias, "Merge keys merge a mapping into itself (through aliases)", mapping));
		int start = output.Count;
		for (uint32 key = mNodes[mapping].mFirstChild; key != 0; key = mNodes[mNodes[key].mNext].mNext)
		{
			uint32 value = mNodes[key].mNext;
			if (value == 0)
				break;
			if (!IsMergeKey(key))
			{
				output.Add((key, value, false));
				continue;
			}
			uint32 source = Follow(value);
			if (mNodes[source].mKind == .Mapping)
				Try!(MergeSource(mapping, source, output, start, depth));
			else if (mNodes[source].mKind == .Sequence)
			{
				for (uint32 item = mNodes[source].mFirstChild; item != 0; item = mNodes[item].mNext)
				{
					uint32 itemSource = Follow(item);
					if (mNodes[itemSource].mKind != .Mapping)
						return .Err(JsonError(.InvalidValue, "A merge key's sequence holds something other than mappings", item));
					Try!(MergeSource(mapping, itemSource, output, start, depth));
				}
			}
			else
				return .Err(JsonError(.InvalidValue, "A merge key's value must be a mapping, an alias of one, or a sequence of them", value));
		}
		return .Ok;
	}

	/// The entries of `source` that `mapping` does not have (its explicit keys, the entries merged before).
	Result<void, YamlParseError> MergeSource(uint32 mapping, uint32 source, List<(uint32 key, uint32 value, bool merged)> output, int start, int depth)
	{
		let entries = scope List<(uint32 key, uint32 value, bool merged)>();
		if (mNodes[source].mFlags.HasFlag(.Merge))
			Try!(MergedEntries(source, entries, depth + 1));
		else
		{
			for (uint32 key = mNodes[source].mFirstChild; key != 0; key = mNodes[mNodes[key].mNext].mNext)
			{
				if (mNodes[key].mNext == 0)
					break;
				entries.Add((key, mNodes[key].mNext, true));
			}
		}
		for (let entry in entries)
		{
			bool present = false;
			for (uint32 key = mNodes[mapping].mFirstChild; key != 0 && !present; key = mNodes[mNodes[key].mNext].mNext)
			{
				if (!IsMergeKey(key) && KeysEqual(key, entry.key))
					present = true;
				if (mNodes[key].mNext == 0)
					break;
			}
			for (int i = start; i < output.Count && !present; i++)
				present = KeysEqual(output[i].key, entry.key);
			if (!present)
				output.Add((entry.key, entry.value, true));
		}
		return .Ok;
	}

	/// The value of the scalar key `text` in `mapping` (which has merge keys), merges applied; 0 if none.
	internal uint32 FindMerged(uint32 mapping, StringView text)
	{
		let entries = scope List<(uint32 key, uint32 value, bool merged)>();
		if (MergedEntries(mapping, entries) case .Err)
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
