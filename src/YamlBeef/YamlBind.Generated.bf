using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// What the code [YamlObject] generates calls: YamlBind's reads as calls that return a bool and leave
/// their error in the document (Keep), to be returned once, at the end (Fail). Generated code calls itself
/// for nested objects, and every error or `Result` written into it was a part of its stack frame: 14 KB per
/// level in Debug and 9 KB in Release for a type of 38 fields.
extension YamlBind
{
	/// @brief The document of `node`: generated code hands it on as "the error is in here".
	public static YamlDocument DocumentOf(YamlNode node) => node.mDocument;

	/// @brief Keeps `error` in the document.
	/// @return The document.
	[NoInline]
	public static YamlDocument Keep(YamlDocument document, YamlParseError error)
	{
		document.mTypedError = error;
		return document;
	}

	/// @brief Whether `result` is an error, which the document then keeps (a nested read, a converter; one
	/// a converter made itself gets the source name here).
	[NoInline]
	public static bool Failed(YamlDocument document, Result<void, YamlParseError> result)
	{
		if (result case .Err(let error))
		{
			document.mTypedError = document.WithSource(error);
			return true;
		}
		return false;
	}

	/// @brief The kept error, returned.
	[NoInline]
	public static Result<void, YamlParseError> Fail(YamlDocument document) => .Err(document.mTypedError);

	/// @brief The kept error with `/name` put in front of its path.
	/// @return The document.
	[NoInline]
	public static YamlDocument InMember(YamlDocument document, StringView name)
	{
		document.mTypedError = AtMember(document.mTypedError, name);
		return document;
	}

	/// @brief The kept error with `/index` put in front of its path.
	/// @return The document.
	[NoInline]
	public static YamlDocument InIndex(YamlDocument document, int index)
	{
		document.mTypedError = AtIndex(document.mTypedError, index);
		return document;
	}

	/// The value of `result`, or false with its error kept.
	[Inline]
	static bool Take<T>(YamlNode node, Result<T, YamlParseError> result, out T value)
	{
		switch (result)
		{
		case .Ok(out value):
			return true;
		case .Err(let error):
			value = default;
			Keep(node.mDocument, error);
			return false;
		}
	}

	/// @brief An object's read starts: `node` as a mapping, one level deeper (YamlReadConfig.MaxTypedDepth).
	/// EndObject must follow when it succeeds.
	[NoInline]
	public static bool BeginObject(YamlNode node, out YamlNode mapping)
	{
		if (!Take(node, Mapping(node), out mapping))
			return false;
		let document = node.mDocument;
		if (document.mMaxTypedDepth > 0 && document.mTypedDepth >= document.mMaxTypedDepth)
		{
			Keep(document, At(node, .ResourceLimitExceeded, scope $"The objects are nested deeper than MaxTypedDepth ({document.mMaxTypedDepth})"));
			return false;
		}
		document.mTypedDepth++;
		return true;
	}

	/// @brief The object's read is over.
	[NoInline]
	public static void EndObject(YamlDocument document)
	{
		document.mTypedDepth--;
	}

	/// @brief Resolve as a bool.
	[NoInline]
	public static bool GetNode(YamlNode node, out YamlNode resolved) => Take(node, Resolve(node), out resolved);

	/// @brief Mapping as a bool.
	[NoInline]
	public static bool GetMapping(YamlNode node, out YamlNode mapping) => Take(node, Mapping(node), out mapping);

	/// @brief Sequence as a bool.
	[NoInline]
	public static bool GetSequence(YamlNode node, out YamlNode sequence) => Take(node, Sequence(node), out sequence);

	/// @brief Entries as a bool.
	[NoInline]
	public static bool GetEntries(YamlNode mapping, out YamlMergedEntries entries) => Take(mapping, Entries(mapping), out entries);

	/// @brief KeyText as a bool.
	[NoInline]
	public static bool GetKeyText(YamlNode key, out StringView text)
	{
		// (Nearly every key is a scalar: read here, without a Result of an error's size)
		ref YamlNodeRecord record = ref key.mDocument.mNodes[key.mId];
		if (record.mKind == .Scalar)
		{
			text = record.Text;
			return true;
		}
		return Take(key, KeyText(key), out text);
	}

	/// @brief TypeNameOf as a bool.
	[NoInline]
	public static bool GetTypeName(YamlNode node, StringView discriminator, out StringView name) => Take(node, TypeNameOf(node, discriminator), out name);

	/// @brief ReadBool as a bool.
	[NoInline]
	public static bool GetBool(YamlNode node, out bool value) => Take(node, ReadBool(node), out value);

	/// @brief ReadInteger as a bool.
	[NoInline]
	public static bool GetInteger(YamlNode node, int64 min, int64 max, out int64 value) => Take(node, ReadInteger(node, min, max), out value);

	/// @brief ReadUInt64 as a bool.
	[NoInline]
	public static bool GetUInt64(YamlNode node, out uint64 value) => Take(node, ReadUInt64(node), out value);

	/// @brief ReadDouble as a bool.
	[NoInline]
	public static bool GetDouble(YamlNode node, out double value) => Take(node, ReadDouble(node), out value);

	/// @brief ReadFloat as a bool.
	[NoInline]
	public static bool GetFloat(YamlNode node, out float value) => Take(node, ReadFloat(node), out value);

	/// @brief ReadTimestamp as a bool.
	[NoInline]
	public static bool GetTimestamp(YamlNode node, out YamlTimestamp value) => Take(node, ReadTimestamp(node), out value);

	/// @brief ReadText as a bool.
	[NoInline]
	public static bool GetText(YamlNode node, out StringView text) => Take(node, ReadText(node), out text);

	/// @brief ReadString as a bool.
	[NoInline]
	public static bool GetString(YamlNode node, ref String target, ITypedAllocator alloc) => !Failed(node.mDocument, ReadString(node, ref target, alloc));

	/// @brief ReadBinary as a bool.
	[NoInline]
	public static bool GetBinary(YamlNode node, ref YamlBinary target, ITypedAllocator alloc) => !Failed(node.mDocument, ReadBinary(node, ref target, alloc));

	/// @brief ParseKeyInteger as a bool.
	[NoInline]
	public static bool GetKeyInteger(YamlNode key, StringView text, int64 min, int64 max, out int64 value) => Take(key, ParseKeyInteger(key, text, min, max), out value);

	/// @brief ParseKeyUInt64 as a bool.
	[NoInline]
	public static bool GetKeyUInt64(YamlNode key, StringView text, out uint64 value) => Take(key, ParseKeyUInt64(key, text), out value);
}
