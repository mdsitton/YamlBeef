using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// JSON output: the document's data as one JSON text (yaml-test-suite's `in.json` conventions).
extension YamlDocument
{
	struct JsonFrame
	{
		public uint32 mNode;
		public uint32 mNext;
		public bool mMapping;
		public bool mFirst;
		/// Reached through an alias: what is written here counts against the alias budget.
		public bool mAliased;
		/// A mapping with merge keys: its effective entries are the pool's from mPoolNext to mPoolEnd
		/// (mPoolNext -1: not merged, its children are walked).
		public int32 mPoolNext;
		public int32 mPoolEnd;
		public int32 mPoolStart;
	}

	/// The alias budget of MaxAliasExpansion (0: automatic, -1: none).
	internal int AliasBudget()
	{
		if (mMaxAliasExpansion < 0)
			return int.MaxValue;
		if (mMaxAliasExpansion > 0)
			return mMaxAliasExpansion;
		return Math.Max(10000, 10 * NodeCount);
	}

	/// Nodes copied through aliases by the current typed read (YamlSerializer), against AliasBudget.
	int mTypedExpanded;
	/// Entries its merge keys went through, against AliasBudget too.
	internal int mTypedMerged;

	/// The objects open in the current typed read, one inside the other, and YamlReadConfig.MaxTypedDepth.
	internal int mTypedDepth;
	internal int mMaxTypedDepth;
	/// The error of the typed read that is failing (YamlBind.Keep).
	internal YamlParseError mTypedError;

	/// A typed read starts: nothing copied yet. (One that a converter starts inside another counts with it.)
	internal void StartTypedRead()
	{
		if (mTypedDepth > 0)
			return;
		mTypedExpanded = 0;
		mTypedMerged = 0;
	}

	/// What a node counts for when it is copied through an alias: one, and one more for each KiB of a
	/// scalar's text (a megabyte that a hundred thousand aliases of three bytes refer to).
	[Inline]
	int AliasCost(uint32 id)
	{
		ref YamlNodeRecord record = ref mNodes[id];
		return record.mKind == .Scalar ? 1 + (record.mLength >> 10) : 1;
	}

	/// A typed read copies the subtree at `target` through an alias. @return Whether the alias budget
	/// still holds.
	internal bool ChargeAlias(uint32 target)
	{
		int budget = AliasBudget();
		for (uint32 id = target; id != 0 && mTypedExpanded <= budget; id = YamlTree.NextPreorder(mNodes.Ptr, target, id, true))
			mTypedExpanded += AliasCost(id);
		return mTypedExpanded <= budget;
	}

	/// @brief Append the document's data as compact JSON: scalars resolved under the document's schema
	/// (null, booleans, numbers; ±infinity and NaN as the strings `.inf`, `-.inf`, `.nan`; everything else
	/// a string), mapping keys as their text, aliases expanded (counted against
	/// YamlReadConfig.MaxAliasExpansion). A document with no root writes `null`.
	/// @param output The string to append to.
	/// @return .Ok, or NotRepresentable (a collection key), CyclicAlias (an alias inside the node it
	/// refers to), InvalidValue (a scalar invalid for its tag) or ResourceLimitExceeded (the alias
	/// budget); the output then holds what was written before.
	public Result<void, YamlParseError> WriteJson(String output)
	{
		if (mRoot == 0)
		{
			output.Append("null");
			return .Ok;
		}
		int budget = AliasBudget();
		int expanded = 0;
		int merged = 0;
		let stack = scope GrowList<JsonFrame>();
		// Merge keys: the effective entries of the open merged mappings
		let pool = scope List<(uint32 key, uint32 value, bool merged)>();
		uint32 node = mRoot;
		bool aliased = false;
		while (true)
		{
			// Write `node` (a value), then continue with the innermost open collection
			if (output.Length > cMaxJson)
				return .Err(RoomError(node));
			if (mNodes[node].mKind == .Alias)
			{
				uint32 target = mNodes[node].mTarget;
				for (let frame in stack.Span)
				{
					if (frame.mNode == target)
						return .Err(JsonError(.CyclicAlias, scope $"The alias *{mNames[mNodes[node].mAnchor]} is inside the node it refers to: JSON cannot hold a cycle", node));
				}
				node = target;
				aliased = true;
			}
			if (aliased)
			{
				expanded += AliasCost(node);
				if (expanded > budget)
					return .Err(ExpansionError(budget, node));
			}
			ref YamlNodeRecord record = ref mNodes[node];
			switch (record.mKind)
			{
			case .Sequence, .Mapping:
				bool mapping = record.mKind == .Mapping;
				output.Append(mapping ? '{' : '[');
				JsonFrame frame;
				frame.mNode = node;
				frame.mNext = record.mFirstChild;
				frame.mMapping = mapping;
				frame.mFirst = true;
				frame.mAliased = aliased;
				frame.mPoolNext = -1;
				frame.mPoolEnd = -1;
				frame.mPoolStart = 0;
				if (mapping && record.mFlags.HasFlag(.Merge))
				{
					frame.mPoolStart = (int32)pool.Count;
					frame.mPoolNext = frame.mPoolStart;
					Try!(MergedEntries(node, pool, ref merged));
					frame.mPoolEnd = (int32)pool.Count;
				}
				stack.Add(frame);
			default:
				Try!(WriteJsonScalar(node, output));
			}
			// The next value to write, closing what is done
			node = 0;
			while (!stack.IsEmpty)
			{
				ref JsonFrame frame = ref stack.Back;
				if (frame.mPoolNext >= 0)
				{
					// A merged mapping: its effective entries (merged pairs count as copied through aliases)
					if (frame.mPoolNext >= frame.mPoolEnd)
					{
						output.Append('}');
						// (Inner frames' entries came after this one's and are gone already)
						pool.Count = frame.mPoolStart;
						stack.PopBack();
						continue;
					}
					if (!frame.mFirst)
						output.Append(',');
					frame.mFirst = false;
					let entry = pool[frame.mPoolNext++];
					uint32 key = Follow(entry.key);
					if (mNodes[key].mKind != .Scalar)
						return .Err(JsonError(.NotRepresentable, "A collection as a mapping key cannot be written as JSON", entry.key));
					bool counted = frame.mAliased || entry.merged;
					if (counted || key != entry.key)
					{
						expanded += AliasCost(key);
						if (expanded > budget)
							return .Err(ExpansionError(budget, entry.key));
					}
					Try!(AppendJsonString(key, output));
					output.Append(':');
					node = entry.value;
					aliased = counted;
					break;
				}
				if (frame.mNext == 0)
				{
					output.Append(frame.mMapping ? '}' : ']');
					stack.PopBack();
					continue;
				}
				if (!frame.mFirst)
					output.Append(',');
				frame.mFirst = false;
				uint32 child = frame.mNext;
				frame.mNext = mNodes[child].mNext;
				if (frame.mMapping)
				{
					// The key as a string, then its value
					uint32 key = Follow(child);
					if (mNodes[key].mKind != .Scalar)
						return .Err(JsonError(.NotRepresentable, "A collection as a mapping key cannot be written as JSON", child));
					if (frame.mAliased || key != child)
					{
						expanded += AliasCost(key);
						if (expanded > budget)
							return .Err(ExpansionError(budget, child));
					}
					Try!(AppendJsonString(key, output));
					output.Append(':');
					uint32 value = frame.mNext;
					frame.mNext = mNodes[value].mNext;
					child = value;
				}
				node = child;
				aliased = frame.mAliased;
				break;
			}
			if (node == 0)
				return .Ok;
		}
	}

	YamlParseError ExpansionError(int budget, uint32 node)
	{
		return JsonError(.ResourceLimitExceeded, scope $"Aliases expand to more than MaxAliasExpansion ({budget}) nodes (a scalar counts once more for each KiB of its text)", node);
	}

	YamlParseError JsonError(YamlErrorKind kind, StringView message, uint32 node)
	{
		TryGetPosition(node, let line, let column);
		return WithSource(YamlParseError(kind, message, line, column, mNodes[node].mOffset, 1));
	}

	Result<void, YamlParseError> WriteJsonScalar(uint32 id, String output)
	{
		let resolution = Resolution(id);
		switch (resolution.mType)
		{
		case .Null:
			output.Append("null");
		case .Bool:
			output.Append(resolution.mBits != 0 ? "true" : "false");
		case .Int:
			switch (resolution.mIntKind)
			{
			case .Int64: output.AppendF("{}", (int64)resolution.mBits);
			case .UInt64: output.AppendF("{}", resolution.mBits);
			case .Big:
				if (!TryBigDigits(id, resolution, let digits))
					return .Err(JsonError(.ResourceLimitExceeded, scope $"An integer has more digits than MaxRadixDigits ({mMaxRadixDigits}) to convert to decimal", id));
				Try!(CheckRoom(id, digits.Length, output));
				output.Append(digits);
			}
		case .Float:
			double value = FloatBits.FromBits(resolution.mBits);
			if (value.IsNaN)
				output.Append("\".nan\"");
			else if (value.IsInfinity)
				output.Append(value > 0 ? "\".inf\"" : "\"-.inf\"");
			else
				ShortestDouble.Append(output, value, FloatLayout.JsonPlain);
		case .String, .Timestamp, .Binary:
			// (A timestamp or base64 data as its text)
			Try!(AppendJsonString(id, output));
		default:
			let tag = mNodes[id].mTag != 0 ? mNames[mNodes[id].mTag] : "";
			return .Err(JsonError(.InvalidValue, scope $"The scalar `{mNodes[id].Text}` is not a valid {tag} under the {mSchema} schema", id));
		}
		return .Ok;
	}

	/// A String holds at most 1 GiB, and stops the program past it (with room for what is not checked: a
	/// number, punctuation).
	const int cMaxJson = 0x3FFFFFFF - 4096;

	YamlParseError RoomError(uint32 id) => JsonError(.ResourceLimitExceeded, "The JSON text is longer than a String can be (1 GiB)", id);

	/// Whether `output` can take `length` more bytes.
	Result<void, YamlParseError> CheckRoom(uint32 id, int length, String output)
	{
		if (output.Length + length > cMaxJson)
			return .Err(RoomError(id));
		return .Ok;
	}

	/// The scalar `id` as a JSON string: `"`, `\` and controls escaped, everything else as is (the text is
	/// UTF-8).
	Result<void, YamlParseError> AppendJsonString(uint32 id, String output)
	{
		StringView text = mNodes[id].Text;
		if (mNodes[id].mFlags.HasFlag(.NotUtf8))
			return .Err(JsonError(.InvalidValue, "A scalar's value is not valid UTF-8", id));
		// (An escape is up to 6 bytes for one)
		if (output.Length + text.Length * 6 > (1 << 28))
			Try!(CheckRoom(id, EscapedLength(text), output));
		output.Append('"');
		int runStart = 0;
		for (int i < text.Length)
		{
			char8 c = text[i];
			if (c != '"' && c != '\\' && (uint8)c >= 0x20)
				continue;
			output.Append(text.Ptr + runStart, i - runStart);
			switch (c)
			{
			case '"': output.Append("\\\"");
			case '\\': output.Append("\\\\");
			case '\n': output.Append("\\n");
			case '\r': output.Append("\\r");
			case '\t': output.Append("\\t");
			case '\b': output.Append("\\b");
			case '\x0C': output.Append("\\f");
			default:
				output.Append("\\u00");
				Hex.Append(output, (uint8)c, 2);
			}
			runStart = i + 1;
		}
		output.Append(text.Ptr + runStart, text.Length - runStart);
		output.Append('"');
		return .Ok;
	}

	/// The bytes of `text` in a JSON string, at most.
	static int EscapedLength(StringView text)
	{
		int length = 2 + text.Length;
		for (let c in text.RawChars)
		{
			if ((uint8)c < 0x20)
				length += 5;
			else if (c == '"' || c == '\\')
				length++;
		}
		return length;
	}
}
