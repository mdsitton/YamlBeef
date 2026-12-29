using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// @brief What the code [YamlObject] generates calls for each value (and what converters can use):
/// reading a node as a field's type, located errors, writing values. Aliases are read as the node they
/// refer to (a copy), charged to YamlReadConfig.MaxAliasExpansion; an alias inside the node it refers
/// to is a CyclicAlias error.
public static class YamlBind
{
	/// An error at `node`'s position, naming its document's source.
	static YamlParseError At(YamlNode node, YamlErrorKind kind, StringView message)
	{
		int line = 0;
		int column = 0;
		node.TryGetPosition(out line, out column);
		let error = YamlParseError(kind, message, line, column, node.Offset, 1);
		return node.mDocument != null ? node.mDocument.WithSource(error) : error;
	}

	/// What a node is, for messages.
	static void Describe(YamlNode node, String output)
	{
		switch (node.Kind)
		{
		case .Mapping: output.Append("a mapping");
		case .Sequence: output.Append("a sequence");
		case .Scalar:
			switch (node.Type)
			{
			case .Null: output.Append("null");
			case .Bool: output.Append("a boolean");
			case .Int: output.Append("an integer");
			case .Float: output.Append("a float");
			case .Invalid: output.Append("an invalid value");
			default: output.Append("a string");
			}
			let text = node.Value;
			if (!text.IsEmpty && text.Length <= 40 && !text.Contains('\n'))
				output.AppendF(" (`{}`)", text);
		default: output.Append("nothing");
		}
	}

	/// @brief A TypeMismatch error at `node` (for converters): "Expected `expected`, found" what it is.
	/// @param node The node.
	/// @param expected What was expected (`a timestamp`).
	/// @return The error.
	public static YamlParseError Mismatch(YamlNode node, StringView expected)
	{
		let found = scope String();
		Describe(node, found);
		return At(node, .TypeMismatch, scope $"Expected {expected}, found {found}");
	}

	/// @brief The error with `/name` prepended to its path.
	/// @param error The error.
	/// @param name The key.
	/// @return The error.
	public static YamlParseError AtMember(YamlParseError error, StringView name)
	{
		var error;
		error.PrependPath(scope $"/{name}");
		return error;
	}

	/// @brief The error with `/index` prepended to its path.
	/// @param error The error.
	/// @param index The index.
	/// @return The error.
	public static YamlParseError AtIndex(YamlParseError error, int index)
	{
		var error;
		error.PrependPath(scope $"/{index}");
		return error;
	}

	/// @brief A MissingValue error: the mapping `node` lacks the required key `name`.
	public static YamlParseError Missing(YamlNode node, StringView name)
	{
		return At(node, .MissingValue, scope $"The required key `{name}` is missing");
	}

	/// @brief An UnknownKey error (a [YamlObject(Strict=true)] mapping with a key no field takes).
	public static YamlParseError Unknown(YamlNode key, StringView name)
	{
		return At(key, .UnknownKey, scope $"No field takes the key `{name}` (Strict)");
	}

	/// @brief An InvalidValue error: `text` is not one of the enum's `cases`.
	public static YamlParseError UnknownCase(YamlNode node, StringView text, StringView cases)
	{
		return At(node, .InvalidValue, scope $"`{text}` is not one of: {cases}");
	}

	/// @brief An InvalidValue error at `node` (for converters).
	/// @param node The node.
	/// @param message The message.
	/// @return The error.
	public static YamlParseError Invalid(YamlNode node, StringView message)
	{
		return At(node, .InvalidValue, message);
	}

	/// @brief The node itself, or for an alias the node it refers to (its nodes charged to the alias
	/// budget; an alias inside that node is a cycle).
	/// @param node The node.
	/// @return The node to read, or a CyclicAlias or ResourceLimitExceeded error.
	[Inline]
	public static Result<YamlNode, YamlParseError> Resolve(YamlNode node)
	{
		// (Generated code reads nodes of the document being read: valid handles, the record read directly)
		if (node.mDocument.mNodes[node.mId].mKind != .Alias)
			return node;
		return ResolveAlias(node);
	}

	static Result<YamlNode, YamlParseError> ResolveAlias(YamlNode node)
	{
		let document = node.mDocument;
		uint32 target = node.mDocument.Follow(node.mId);
		if (YamlTree.IsSelfOrAncestor(document.mNodes.Ptr, target, node.mId))
			return .Err(At(node, .CyclicAlias, scope $"The alias *{node.Anchor} is inside the node it refers to: a typed read cannot copy a cycle"));
		if (!document.ChargeAlias(target))
			return .Err(At(node, .ResourceLimitExceeded, "Aliases expand to more nodes than MaxAliasExpansion allows"));
		return YamlNode(document, target);
	}

	/// @brief Whether `node` (through an alias) is null: an empty node, `~`, `null` under the schema.
	public static bool IsNull(YamlNode node)
	{
		let document = node.mDocument;
		uint32 id = document.Follow(node.mId);
		return document.mNodes[id].mKind == .Scalar && IsNullScalar(document, id);
	}

	/// Whether the scalar `id` resolves to null, without resolving the strings that cannot be one (the
	/// schema's nulls are plain and at most four characters unless tagged).
	[Inline]
	static bool IsNullScalar(YamlDocument document, uint32 id)
	{
		ref YamlNodeRecord record = ref document.mNodes[id];
		if (record.mTag == 0 && (record.mStyle != .Plain || record.mLength > 4))
			return false;
		return document.Resolution(id).mType == .Null;
	}

	[Inline]
	static YamlNodeKind KindOf(YamlNode node) => node.mDocument.mNodes[node.mId].mKind;

	/// @brief `node` as a mapping (through an alias), or a TypeMismatch error.
	public static Result<YamlNode, YamlParseError> Mapping(YamlNode node)
	{
		let resolved = Try!(Resolve(node));
		if (KindOf(resolved) != .Mapping)
			return .Err(Mismatch(resolved, "a mapping"));
		return resolved;
	}

	/// @brief `node` as a sequence (through an alias), or a TypeMismatch error.
	public static Result<YamlNode, YamlParseError> Sequence(YamlNode node)
	{
		let resolved = Try!(Resolve(node));
		if (KindOf(resolved) != .Sequence)
			return .Err(Mismatch(resolved, "a sequence"));
		return resolved;
	}

	/// @brief A mapping's entries for a typed read: with merge keys applied (each merged mapping charged to
	/// the alias budget, as a copy).
	/// @param mapping The mapping (resolved).
	/// @return The entries (to Dispose), or the merge's error.
	public static Result<YamlMergedEntries, YamlParseError> Entries(YamlNode mapping)
	{
		let document = mapping.mDocument;
		if (!document.mNodes[mapping.mId].mFlags.HasFlag(.Merge))
			return YamlMergedEntries(mapping, null);
		let entries = scope List<(uint32 key, uint32 value, bool merged)>();
		Try!(document.MergedEntries(mapping.mId, entries, ref document.mTypedMerged));
		let list = new List<YamlEntry>(entries.Count);
		for (let entry in entries)
		{
			if (entry.merged && !document.ChargeAlias(entry.value))
			{
				delete list;
				return .Err(At(mapping, .ResourceLimitExceeded, "Merged entries expand to more nodes than MaxAliasExpansion allows"));
			}
			YamlEntry item;
			item.Key = YamlNode(document, entry.key);
			item.Value = YamlNode(document, entry.value);
			list.Add(item);
		}
		return YamlMergedEntries(mapping, list);
	}

	/// @brief A mapping key's text: a scalar (through an alias); a collection key is a TypeMismatch.
	public static Result<StringView, YamlParseError> KeyText(YamlNode key)
	{
		let resolved = Try!(Resolve(key));
		ref YamlNodeRecord record = ref resolved.mDocument.mNodes[resolved.mId];
		if (record.mKind != .Scalar)
			return .Err(Mismatch(resolved, "a scalar key"));
		return record.Text;
	}

	/// A scalar (through an alias), or a TypeMismatch error naming `expected`.
	[Inline]
	static Result<YamlNode, YamlParseError> Scalar(YamlNode node, StringView expected)
	{
		let resolved = Try!(Resolve(node));
		if (KindOf(resolved) != .Scalar)
			return .Err(Mismatch(resolved, expected));
		return resolved;
	}

	/// @brief A boolean: `true` and `false` (and their capitalized forms but under the JSON schema; YAML
	/// 1.1's `yes`, `no`, `on`, `off` under that schema).
	public static Result<bool, YamlParseError> ReadBool(YamlNode node)
	{
		let scalar = Try!(Scalar(node, "a boolean"));
		if (!scalar.TryGetBool(let value))
			return .Err(Mismatch(scalar, "a boolean"));
		return value;
	}

	/// @brief An integer from `min` to `max` (any notation of the schema: `0x1F`, `0o17`).
	public static Result<int64, YamlParseError> ReadInteger(YamlNode node, int64 min, int64 max)
	{
		let scalar = Try!(Scalar(node, "an integer"));
		if (scalar.Type != .Int)
			return .Err(Mismatch(scalar, "an integer"));
		if (!scalar.TryGetInt64(let value) || value < min || value > max)
			return .Err(At(scalar, .OutOfRange, scope $"`{Shortened(scalar.Value, .. scope .())}` is outside the range {min} to {max}"));
		return value;
	}

	/// @brief An integer from 0 to 2^64 − 1.
	public static Result<uint64, YamlParseError> ReadUInt64(YamlNode node)
	{
		let scalar = Try!(Scalar(node, "an integer"));
		if (scalar.Type != .Int)
			return .Err(Mismatch(scalar, "an integer"));
		if (!scalar.TryGetUInt64(let value))
			return .Err(At(scalar, .OutOfRange, scope $"`{Shortened(scalar.Value, .. scope .())}` is outside the range 0 to 18446744073709551615"));
		return value;
	}

	/// @brief A number: a float (`.inf`, `.nan` too) or an integer. A finite number beyond a double is an
	/// OutOfRange error, not an infinity.
	public static Result<double, YamlParseError> ReadDouble(YamlNode node)
	{
		let scalar = Try!(Scalar(node, "a number"));
		if (!scalar.TryGetDouble(let value))
			return .Err(Mismatch(scalar, "a number"));
		if (value.IsInfinity && !YamlResolver.IsInfinityText(scalar.Value))
			return .Err(At(scalar, .OutOfRange, scope $"`{Shortened(scalar.Value, .. scope .())}` is outside the range of a double"));
		return value;
	}

	/// @brief A number as a float: rounded once, from the text (through a double it would be rounded
	/// twice). A finite number beyond a float is an OutOfRange error.
	public static Result<float, YamlParseError> ReadFloat(YamlNode node)
	{
		let scalar = Try!(Scalar(node, "a number"));
		if (!scalar.TryGetFloat(let value))
			return .Err(Mismatch(scalar, "a number"));
		if (value.IsInfinity && !YamlResolver.IsInfinityText(scalar.Value))
			return .Err(At(scalar, .OutOfRange, scope $"`{Shortened(scalar.Value, .. scope .())}` is outside the range of a float"));
		return value;
	}

	static void Shortened(StringView text, String output) => YamlChar.AppendShortened(text, output);

	/// @brief A timestamp: a `!!timestamp`, or a string in its form (`2001-12-14`, `2001-12-14 21:59:43.10
	/// -5`), which the Core schema leaves a string.
	public static Result<YamlTimestamp, YamlParseError> ReadTimestamp(YamlNode node)
	{
		let scalar = Try!(Scalar(node, "a timestamp"));
		let type = scalar.Type;
		if ((type == .Timestamp || type == .String) && YamlResolver.TryTimestamp(scalar.Value, let value))
			return value;
		return .Err(Mismatch(scalar, "a timestamp"));
	}

	/// @brief Sets `target` (null: a new one from `alloc`, or the heap; else emptied) to the bytes of a
	/// `!!binary` node or an untagged string of base64, or to null for a null.
	public static Result<void, YamlParseError> ReadBinary(YamlNode node, ref YamlBinary target, ITypedAllocator alloc)
	{
		let scalar = Try!(Scalar(node, "base64 binary data"));
		if (IsNullScalar(scalar.mDocument, scalar.mId))
		{
			if (alloc == null)
				delete target;
			target = null;
			return .Ok;
		}
		let type = scalar.Type;
		StringView text = scalar.Value;
		if (type != .Binary && !(type == .String && YamlResolver.IsBase64(text)))
			return .Err(Mismatch(scalar, "base64 binary data"));
		if (target == null)
			target = (alloc != null) ? new:alloc YamlBinary() : new YamlBinary();
		else
			target.Clear();
		YamlResolver.DecodeBase64(text, target);
		return .Ok;
	}

	/// @brief A scalar's text (an enum case).
	public static Result<StringView, YamlParseError> ReadText(YamlNode node)
	{
		let scalar = Try!(Scalar(node, "a scalar"));
		return scalar.Value;
	}

	/// @brief Sets `target` (null: a new String from `alloc`, or the heap) to a scalar's text as written
	/// (`1.10` stays `1.10`, `yes` stays `yes`), or to null for a null (an empty node, `~`, `null`).
	public static Result<void, YamlParseError> ReadString(YamlNode node, ref String target, ITypedAllocator alloc)
	{
		let scalar = Try!(Scalar(node, "a string"));
		if (IsNullScalar(scalar.mDocument, scalar.mId))
		{
			if (alloc == null)
				delete target;
			target = null;
			return .Ok;
		}
		StringView text = scalar.mDocument.mNodes[scalar.mId].Text;
		if (target == null)
			target = (alloc != null) ? new:alloc String(text) : new String(text);
		else
			target.Set(text);
		return .Ok;
	}

	// Polymorphism

	/// @brief The type name a mapping gives for `discriminator`: the value of that key (a scalar, through
	/// merges and aliases), or for `"!"` its local tag without the `!`; empty when there is none.
	/// @param node The node (a mapping, through an alias).
	/// @param discriminator The key, or `"!"`.
	/// @return The name, or a TypeMismatch error (not a mapping, or the key's value not a scalar).
	public static Result<StringView, YamlParseError> TypeNameOf(YamlNode node, StringView discriminator)
	{
		let mapping = Try!(Mapping(node));
		if (discriminator == "!")
		{
			StringView tag = mapping.Tag;
			return tag.Length > 1 && tag[0] == '!' && tag[1] != '!' ? tag.Substring(1) : default;
		}
		let value = mapping[discriminator];
		if (!value.IsValid)
			return default;
		let scalar = Try!(Resolve(value));
		if (KindOf(scalar) != .Scalar)
			return .Err(AtMember(Mismatch(scalar, "a type name"), discriminator));
		return scalar.Value;
	}

	/// @brief The error for a mapping that names no type a field can hold: MissingValue when it names
	/// none (and the base class is abstract), else InvalidValue.
	/// @param node The mapping.
	/// @param discriminator The key, or `"!"`.
	/// @param typeName The name given (empty: none).
	/// @param expected The names the field takes (as written: `!circle` for tags).
	/// @return The error.
	public static YamlParseError UnknownType(YamlNode node, StringView discriminator, StringView typeName, StringView expected)
	{
		bool tag = discriminator == "!";
		if (typeName.IsEmpty)
		{
			if (tag)
				return At(node, .MissingValue, scope $"The mapping has no tag to name its type (one of: {expected})");
			return At(node, .MissingValue, scope $"The mapping has no `{discriminator}` key to name its type (one of: {expected})");
		}
		if (tag)
			return At(node, .InvalidValue, scope $"Unknown tag `!{typeName}` (expected one of: {expected})");
		return AtMember(At(node[discriminator], .InvalidValue, scope $"Unknown `{discriminator}`: `{typeName}` (expected one of: {expected})"), discriminator);
	}

	/// @brief Reading a class's own keys: its discriminator key's value must be its type name.
	/// @param value The key's value.
	/// @param discriminator The key.
	/// @param expected The class's type name.
	/// @return .Ok, or an InvalidValue error.
	public static Result<void, YamlParseError> CheckTypeName(YamlNode value, StringView discriminator, StringView expected)
	{
		let scalar = Try!(Scalar(value, "a type name"));
		if (scalar.Value != expected)
			return .Err(At(scalar, .InvalidValue, scope $"`{discriminator}` is `{scalar.Value}`, but the mapping is read as `{expected}`"));
		return .Ok;
	}

	/// @brief Reading a class named by tags: a local tag on the mapping must be its own.
	/// @param mapping The mapping.
	/// @param expected The class's type name.
	/// @return .Ok, or an InvalidValue error.
	public static Result<void, YamlParseError> CheckTag(YamlNode mapping, StringView expected)
	{
		let name = Try!(TypeNameOf(mapping, "!"));
		if (!name.IsEmpty && name != expected)
			return .Err(At(mapping, .InvalidValue, scope $"The tag is `!{name}`, but the mapping is read as `!{expected}`"));
		return .Ok;
	}

	/// A Dictionary key's text as the document's schema reads a plain scalar (`010` is 8 under YAML 1.1, as
	/// it is as a value); Failsafe, which has strings only, as Core.
	static YamlResolution KeyInteger(YamlNode key, StringView text)
	{
		let schema = key.mDocument.mSchema;
		return YamlResolver.Implicit(text, schema == .Failsafe ? .Core : schema);
	}

	/// @brief An integer key of a Dictionary (its text read as the schema reads integers).
	public static Result<int64, YamlParseError> ParseKeyInteger(YamlNode key, StringView text, int64 min, int64 max)
	{
		let resolution = KeyInteger(key, text);
		if (resolution.mType != .Int || resolution.mIntKind != .Int64)
			return .Err(At(key, .TypeMismatch, scope $"The key `{text}` is not an integer"));
		int64 value = (int64)resolution.mBits;
		if (value < min || value > max)
			return .Err(At(key, .OutOfRange, scope $"The key {value} is outside the range {min} to {max}"));
		return value;
	}

	/// @brief An unsigned 64-bit integer key of a Dictionary.
	public static Result<uint64, YamlParseError> ParseKeyUInt64(YamlNode key, StringView text)
	{
		let resolution = KeyInteger(key, text);
		if (resolution.mType != .Int || resolution.mIntKind == .Big || (resolution.mIntKind == .Int64 && (int64)resolution.mBits < 0))
			return .Err(At(key, .TypeMismatch, scope $"The key `{text}` is not an unsigned integer"));
		return resolution.mBits;
	}

	// Writing

	/// @brief Writes `null`.
	public static void WriteNull(YamlWriter writer)
	{
		writer.Scalar("null", .Plain);
	}

	/// @brief Writes an integer.
	public static void WriteInteger(YamlWriter writer, int64 value)
	{
		writer.Scalar(scope String()..Append(value), .Plain);
	}

	/// @brief Writes an unsigned integer.
	public static void WriteUInt64(YamlWriter writer, uint64 value)
	{
		writer.Scalar(scope String()..Append(value), .Plain);
	}

	/// @brief Writes a double: the shortest text that reads back as it, a float under the Core schema
	/// and YAML 1.1 (`1.0`, `1.0e+21`, `.inf`, `-.inf`, `.nan`).
	public static void WriteDouble(YamlWriter writer, double value)
	{
		let text = scope String();
		if (value.IsNaN)
			text.Append(".nan");
		else if (value.IsInfinity)
			text.Append(value > 0 ? ".inf" : "-.inf");
		else
			ShortestDouble.Append(text, value, .() { mNotation = .EcmaScript, mFraction = .Mantissa, mExponentPlus = true });
		writer.Scalar(text, .Plain);
	}

	/// @brief Writes a float with its own shortest text (`0.1`, not 0.10000000149011612).
	public static void WriteFloat(YamlWriter writer, float value)
	{
		let text = scope String();
		if (value.IsNaN)
			text.Append(".nan");
		else if (value.IsInfinity)
			text.Append(value > 0 ? ".inf" : "-.inf");
		else
			ShortestDouble.Append(text, value, .() { mNotation = .EcmaScript, mFraction = .Mantissa, mExponentPlus = true });
		writer.Scalar(text, .Plain);
	}

	/// @brief Writes a timestamp plain (`2001-12-14T21:59:43.1-05:00`: a timestamp under YAML 1.1, a
	/// string a typed read takes back under Core). One that is no date (never set: month 0) is an
	/// InvalidValue error of the writer.
	public static void WriteTimestamp(YamlWriter writer, YamlTimestamp value)
	{
		let text = scope String()..Append(value);
		if (!YamlResolver.TryTimestamp(text, ?))
			writer.Fail(.InvalidValue, scope $"`{text}` is not a timestamp (one that was never set?)");
		else
			writer.Scalar(text, .Plain);
	}

	/// @brief An enum value that is none of its cases has no name to write: an InvalidValue error of the
	/// writer (generated code).
	/// @param writer The writer.
	/// @param typeName The enum's name.
	/// @param value The value.
	public static void InvalidEnum(YamlWriter writer, StringView typeName, int64 value)
	{
		writer.Fail(.InvalidValue, scope $"{value} is none of the cases of {typeName}");
	}

	/// @brief Writes bytes as `!!binary` (base64 on one line), or `null`.
	public static void WriteBinary(YamlWriter writer, YamlBinary value)
	{
		if (value == null)
		{
			WriteNull(writer);
			return;
		}
		let text = scope String();
		YamlResolver.EncodeBase64(value, text);
		writer.Scalar(text, .Auto, default, "tag:yaml.org,2002:binary");
	}

	/// @brief Writes a string (quoted where it would read as another type), or `null`.
	public static void WriteString(YamlWriter writer, String value)
	{
		if (value == null)
			WriteNull(writer);
		else
			writer.Scalar(value, .Auto);
	}
}
