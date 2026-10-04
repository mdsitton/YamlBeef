using System;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// Node properties and aliases (YAML 1.2.2 §6.9, §7.1): anchors and alias names, tags resolved
/// through the document's `%TAG` handles.
extension YamlReaderCore<TCursor>
{
	/// A shorthand tag's suffix character (`ns-tag-char` [40]: a URI character but `!` and the flow
	/// indicators), `%` escapes checked by SkipUriChar.
	[Inline]
	static bool IsTagChar(char8 c) => c == '%' || (IsUriChar(c) && c != '!' && !IsFlowIndicator(c));

	/// One property at mPos (`&anchor` or a tag) into the pending properties.
	Result<void, YamlFailure> ParseProperty(bool flow)
	{
		int start = mPos;
		if (!HasProperties)
			mPropStart = (int32)start;
		if (mData[mPos] == '&')
		{
			if (mPropAnchorLength >= 0)
				return .Err(Fail(.InvalidProperties, "A node can have only one anchor", start));
			mPos++;
			int nameStart = mText.Length;
			Try!(ScanName(start, "An anchor"));
			mPropAnchor = (int32)nameStart;
			mPropAnchorLength = (int32)(mText.Length - nameStart);
		}
		else
		{
			if (mPropTagLength >= 0)
				return .Err(Fail(.InvalidProperties, "A node can have only one tag", start));
			int tagStart = mText.Length;
			Try!(ScanTag());
			mPropTag = (int32)tagStart;
			mPropTagLength = (int32)(mText.Length - tagStart);
		}
		if (!IsBlankOrEnd(mPos) && !(flow && IsFlowIndicator(mData[mPos])))
			return .Err(Unexpected(mData[start] == '&' ? .InvalidProperties : .InvalidTag, "white space after the node's property"));
		return .Ok;
	}

	/// An anchor or alias name after its `&` or `*` (`ns-anchor-name` [103]: any printable characters
	/// but white space and the flow indicators), copied into mText.
	Result<void, YamlFailure> ScanName(int start, StringView what)
	{
		int nameStart = mPos;
		while (Avail(mPos))
		{
			char8 c = mData[mPos];
			if (IsBlank(c) || IsBreak(c) || IsFlowIndicator(c))
				break;
			mPos += Try!(CheckChar(mPos, false));
		}
		if (mPos == nameStart)
			return .Err(Fail(.InvalidProperties, scope $"{what} needs a name", start));
		mText.Append(mData + nameStart, mPos - nameStart);
		return .Ok;
	}

	/// An alias at mPos (`*name`): queued, with no properties allowed.
	Result<void, YamlFailure> ScanAlias()
	{
		int start = mPos;
		if (HasProperties)
			return .Err(Fail(.InvalidProperties, "An alias cannot have properties (an anchor or a tag)", start));
		mPos++;
		int nameStart = mText.Length;
		Try!(ScanName(start, "An alias"));
		NoteNode();
		ref EventRecord record = ref AddEvent(.Alias, start);
		record.mEnd = (int32)mPos;
		record.mValue = (int32)nameStart;
		record.mValueLength = (int32)(mText.Length - nameStart);
		return .Ok;
	}

	/// A tag at mPos (`!`), resolved into mText: verbatim as written, a shorthand through its handle's
	/// prefix (`%` escapes kept as written, §5.6), the non-specific `!` as `!`.
	Result<void, YamlFailure> ScanTag()
	{
		int start = mPos;
		mPos++;
		if (Avail(mPos) && mData[mPos] == '<')
		{
			mPos++;
			int contentStart = mPos;
			while (true)
			{
				if (!Avail(mPos))
					return .Err(Fail(.InvalidTag, "The verbatim tag is not closed with `>`", start));
				char8 c = mData[mPos];
				if (c == '>')
					break;
				if (IsBlank(c) || IsBreak(c))
					return .Err(Fail(.InvalidTag, "The verbatim tag is not closed with `>`", start));
				Try!(SkipUriChar("verbatim tag"));
			}
			StringView content = .(mData + contentStart, mPos - contentStart);
			mPos++;
			if (!IsVerbatimTag(content))
				return .Err(Fail(.InvalidTag, "A verbatim tag must be a local tag (`!name`) or a URI (`scheme:...`)", start, mPos - start));
			return AppendUriDecoded(contentStart, mPos - 1, mText, start);
		}
		// The handle: `!`, `!!` or `!name!`
		int q = mPos;
		while (Avail(q) && IsWordChar(mData[q]))
			q++;
		// The handle is `mData[start ..< handleEnd]` (offsets: a view would not survive the window
		// moving while the suffix is read), or `!` when handleEnd is 0
		int handleEnd = 0;
		if (Avail(q) && mData[q] == '!')
		{
			handleEnd = q + 1;
			mPos = q + 1;
		}
		int suffixStart = mPos;
		while (Avail(mPos) && IsTagChar(mData[mPos]))
			Try!(SkipUriChar("tag"));
		StringView handle = handleEnd > 0 ? StringView(mData + start, handleEnd - start) : "!";
		if (mPos == suffixStart)
		{
			if (suffixStart == start + 1)
			{
				// The non-specific tag
				mText.Append('!');
				return .Ok;
			}
			return .Err(Fail(.InvalidTag, scope $"The tag handle {handle} must be followed by a suffix", start, mPos - start));
		}
		if (!TryGetTagPrefix(handle, let prefix))
			return .Err(Fail(.InvalidTag, scope $"The tag handle {handle} is not declared by a %TAG directive of this document", start, handle.Length));
		mText.Append(prefix);
		return AppendUriDecoded(suffixStart, mPos, mText, start);
	}

	/// Appends `mData[from ..< to]` (URI characters, already checked) with its `%` escapes decoded, as
	/// libyaml does and the yaml-test-suite expects (`!e!tag%21` is `...tag!`, 6CK3); the decoded text
	/// must be UTF-8.
	Result<void, YamlFailure> AppendUriDecoded(int from, int to, String output, int start)
	{
		int outputStart = output.Length;
		for (int i = from; i < to; i++)
		{
			char8 c = mData[i];
			if (c == '%')
			{
				output.Append((char8)((Hex.DigitValue(mData[i + 1]) << 4) | Hex.DigitValue(mData[i + 2])));
				i += 2;
			}
			else
				output.Append(c);
		}
		let message = scope String();
		if (Utf8.FindInvalid<YamlText>(output.Ptr, outputStart, output.Length, message, let kind, let length) >= 0)
			return .Err(Fail(.InvalidTag, "The tag's `%` escapes do not decode to UTF-8 text", start, to - start));
		return .Ok;
	}

	/// A verbatim tag's content is a local tag (`!` and more) or a URI with a scheme.
	static bool IsVerbatimTag(StringView content)
	{
		if (content.IsEmpty)
			return false;
		if (content[0] == '!')
			return content.Length > 1;
		if (!content[0].IsLetter)
			return false;
		for (int i = 1; i < content.Length; i++)
		{
			char8 c = content[i];
			if (c == ':')
				return true;
			if (!c.IsLetterOrDigit && c != '+' && c != '.' && c != '-')
				return false;
		}
		return false;
	}
}
