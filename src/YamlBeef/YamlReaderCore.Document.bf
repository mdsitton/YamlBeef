using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// The stream and its documents: directives, the `---` and `...` markers, byte order marks at document
/// starts (YAML 1.2.2 chapter 9, §6.8).
extension YamlReaderCore<TCursor>
{
	/// What a directive's parameters and tag prefixes may hold, besides `%` escapes (`ns-uri-char` [39]
	/// without `%`).
	[Inline]
	static bool IsUriChar(char8 c)
	{
		if (c.IsLetterOrDigit && c < (char8)0x80)
			return true;
		switch (c)
		{
		case '-', '#', ';', '/', '?', ':', '@', '&', '=', '+', '$', ',', '_', '.', '!', '~', '*', '\'', '(', ')', '[', ']':
			return true;
		default:
			return false;
		}
	}

	/// `ns-word-char` [38].
	[Inline]
	static bool IsWordChar(char8 c) => (c.IsLetterOrDigit && c < (char8)0x80) || c == '-';

	/// Whether the three bytes at `pos` are a UTF-8 byte order mark.
	bool IsBom(int pos)
	{
		return AvailN(pos, 3) && (uint8)mData[pos] == 0xEF && (uint8)mData[pos + 1] == 0xBB && (uint8)mData[pos + 2] == 0xBF;
	}

	void ResetDocument()
	{
		mYamlDirective = false;
		mVersionMajor = 0;
		mVersionMinor = 0;
		if (mTagHandles.IsEmpty)
			return;
		ClearAndDeleteItems!(mTagHandles);
		// (A large index is not kept: clearing it takes time, for every document after)
		if (mTagIndex.SlotCount > 256)
			mTagIndex.Dispose();
		else
			mTagIndex.Clear();
	}

	/// Where `handle` is in mTagHandles, or a negative number. (Out of line, the key source in a variable: Beef 0.43.6 on
	/// Windows stops with "Unable to spill vreg" for this inlined into its caller in Debug.)
	[NoInline]
	int FindTagHandle(StringView handle)
	{
		if (mTagHandles.IsEmpty)
			return -1;
		let handles = TagHandles(mTagHandles);
		uint32 hash = mTagIndex.HashOf(handle);
		uint32 id = mTagIndex.Find(handles, handle, hash);
		return ((int)id - 1) * 2;
	}

	/// Whether a directive declares `!` or `!!`.
	internal bool OwnsHandles => !mTagHandles.IsEmpty && (FindTagHandle("!") >= 0 || FindTagHandle("!!") >= 0);

	/// The prefix a `%TAG` directive of the current document gives `handle`, or the default of `!` and
	/// `!!`. @return False when the handle is not declared.
	bool TryGetTagPrefix(StringView handle, out StringView prefix)
	{
		int declared = FindTagHandle(handle);
		if (declared >= 0)
		{
			prefix = mTagHandles[declared + 1];
			return true;
		}
		if (handle == "!")
		{
			prefix = "!";
			return true;
		}
		if (handle == "!!")
		{
			prefix = "tag:yaml.org,2002:";
			return true;
		}
		prefix = default;
		return false;
	}

	Result<void, YamlFailure> StepStreamStart()
	{
		switch (mCursor.Begin(ref mData, ref mBase, ref mEnd))
		{
		case .Ok(let start):
			mPos = start;
			mLineStart = start;
			mKeep = start;
		case .Err(let error):
			mError = YamlInput.Error(error);
			if (!mConfig.SourceName.IsEmpty)
				mError.SetSource(mConfig.SourceName);
			return .Err(default);
		}
		CheckWindow();
		AddEvent(.StreamStart, mPos);
		mStack.Back.mState = .DocumentStart;
		return .Ok;
	}

	/// Before a document: directives, `---`, the first line of a bare document, `...` lines without a
	/// document, or the end of the stream.
	Result<void, YamlFailure> StepDocumentStart()
	{
		ResetDocument();
		int directiveStart = -1;
		while (true)
		{
			if (!Try!(SkipToContent()))
			{
				if (directiveStart >= 0)
					return .Err(Fail(.InvalidDirective, "Directives must be followed by a document that starts with `---`", directiveStart));
				AddEvent(.StreamEnd, mPos);
				mStack.Back.mState = .StreamEnd;
				return .Ok;
			}
			if (mLineIndent == 0 && !mLineTab)
			{
				char8 c = mData[mPos];
				if (IsBom(mPos))
				{
					mPos += 3;
					mLineStart = mPos;
					continue;
				}
				if (c == '%')
				{
					if (directiveStart < 0)
						directiveStart = mPos;
					Try!(ParseDirective());
					continue;
				}
				if (IsDocumentMarker(mPos))
				{
					if (c == '-')
					{
						Try!(StartDocument(true));
						mPos += 3;
						mStack.Back.mState = .DocumentEnd;
						Push(.BlockNode, -1, .RootAfterMarker);
						return .Ok;
					}
					if (directiveStart >= 0)
						return .Err(Fail(.InvalidDirective, "Directives must be followed by a document that starts with `---`", directiveStart));
					mPos += 3;
					Try!(ExpectMarkerLineEnd());
					continue;
				}
			}
			if (directiveStart >= 0)
				return .Err(Unexpected(.InvalidDirective, "`---` after the directives"));
			Try!(StartDocument(false));
			mStack.Back.mState = .DocumentEnd;
			Push(.BlockNode, -1, .RootLineStart);
			return .Ok;
		}
	}

	/// After a document's root node: `...`, the next document's `---`, or the end of the stream.
	Result<void, YamlFailure> StepDocumentEnd()
	{
		while (true)
		{
			if (!Try!(SkipToContent()))
			{
				EmitDocument(.DocumentEnd, false, mPos);
				mStack.Back.mState = .DocumentStart;
				return .Ok;
			}
			if (mLineIndent == 0 && !mLineTab)
			{
				char8 c = mData[mPos];
				if (IsBom(mPos))
				{
					mPos += 3;
					mLineStart = mPos;
					continue;
				}
				if (IsDocumentMarker(mPos))
				{
					// (The state first: an error on the marker's line comes after the document ended)
					mStack.Back.mState = .DocumentStart;
					if (c == '.')
					{
						EmitDocument(.DocumentEnd, true, mPos);
						mPos += 3;
						Try!(ExpectMarkerLineEnd());
					}
					else
						EmitDocument(.DocumentEnd, false, mPos);
					return .Ok;
				}
				if (c == '%')
					return .Err(DirectiveInDocument());
			}
			return .Err(Unexpected(.InvalidStructure, "the end of the document (`...`, `---` or the end of the input) after its root node"));
		}
	}

	/// A document's start at mPos, within MaxDocuments.
	Result<void, YamlFailure> StartDocument(bool explicitMarker)
	{
		if (mConfig.MaxDocuments > 0 && ++mDocuments > mConfig.MaxDocuments)
			return .Err(Fail(.ResourceLimitExceeded, scope $"The stream has more documents than MaxDocuments ({mConfig.MaxDocuments})", mPos));
		EmitDocument(.DocumentStart, explicitMarker, mPos);
		return .Ok;
	}

	/// A `%` line inside a document, at mPos.
	YamlFailure DirectiveInDocument()
	{
		return Fail(.InvalidDirective, "A directive inside a document: end the document with `...` before the next document's directives", mPos);
	}

	/// After `...`: only a comment may follow on the line.
	Result<void, YamlFailure> ExpectMarkerLineEnd()
	{
		bool blank = SkipBlanks();
		if (!Avail(mPos) || IsBreak(mData[mPos]))
			return .Ok;
		if (mData[mPos] == '#' && blank)
			return SkipComment();
		return .Err(Unexpected(.InvalidStructure, "a comment or the end of the line after the document end marker `...`"));
	}

	/// After a directive's parameters: blanks, then a comment (after a blank) or the end of the line.
	Result<void, YamlFailure> ExpectDirectiveEnd(StringView name)
	{
		bool blank = SkipBlanks();
		if (!Avail(mPos) || IsBreak(mData[mPos]))
			return .Ok;
		if (mData[mPos] == '#')
		{
			if (blank)
				return SkipComment();
			return .Err(Fail(.InvalidDirective, "A comment must be separated from the directive by white space", mPos));
		}
		return .Err(Unexpected(.InvalidDirective, scope $"the end of the {name} directive"));
	}

	/// A directive line, from its `%`.
	Result<void, YamlFailure> ParseDirective()
	{
		int start = mPos;
		mPos++;
		int nameStart = mPos;
		while (Avail(mPos) && !IsBlank(mData[mPos]) && !IsBreak(mData[mPos]))
			mPos += Try!(CheckChar(mPos, false));
		StringView name = .(mData + nameStart, mPos - nameStart);
		if (name.IsEmpty)
			return .Err(Fail(.InvalidDirective, "Expected a directive name after `%`", start));
		if (name == "YAML")
			return ParseYamlDirective(start);
		if (name == "TAG")
			return ParseTagDirective(start);
		// A reserved directive: ignored, with its parameters and comment
		Warn(.ReservedDirective, scope $"The directive %{name} is not a YAML 1.2 directive: ignored", start);
		while (Avail(mPos) && !IsBreak(mData[mPos]))
		{
			if (mData[mPos] == '#' && IsBlank(mData[mPos - 1]))
				return SkipComment();
			mPos += Try!(CheckChar(mPos, false));
		}
		return .Ok;
	}

	/// The digits at mPos as a number (capped). @return False when there are none.
	bool ReadDigits(out int value)
	{
		value = 0;
		int start = mPos;
		while (Avail(mPos) && mData[mPos].IsDigit)
		{
			if (value < 1000000)
				value = value * 10 + (mData[mPos] - '0');
			mPos++;
		}
		return mPos > start;
	}

	Result<void, YamlFailure> ParseYamlDirective(int start)
	{
		if (mYamlDirective)
			return .Err(Fail(.InvalidDirective, "A document can have only one %YAML directive", start));
		mYamlDirective = true;
		if (!SkipBlanks())
		{
			if (!Avail(mPos))
				return .Err(Fail(.InvalidDirective, "Expected a version (`1.2`) after %YAML, found the end of the input", mPos));
			return .Err(Unexpected(.InvalidDirective, "a version (`1.2`) after %YAML"));
		}
		int versionStart = mPos;
		if (!ReadDigits(let major) || !Avail(mPos) || mData[mPos] != '.')
			return .Err(Fail(.InvalidDirective, "Expected a version (`1.2`) after %YAML", versionStart));
		mPos++;
		if (!ReadDigits(let minor))
			return .Err(Fail(.InvalidDirective, "Expected a version (`1.2`) after %YAML", versionStart));
		if (!IsBlankOrEnd(mPos))
		{
			if (mData[mPos] == '#')
				return .Err(Fail(.InvalidDirective, "A comment must be separated from the directive by white space", mPos));
			return .Err(Fail(.InvalidDirective, "Expected a version (`1.2`) after %YAML", versionStart));
		}
		Try!(ExpectDirectiveEnd("%YAML"));
		if (major != 1)
			return .Err(Fail(.InvalidDirective, scope $"YAML {major}.{minor} is not supported: this reader reads YAML 1.2", versionStart));
		mVersionMajor = (int32)major;
		mVersionMinor = (int32)Math.Min(minor, int32.MaxValue);
		if (minor < 2)
			Warn(.Version11, scope $"%YAML 1.{minor}: the document is read as YAML 1.2", start);
		else if (minor > 2)
			Warn(.NewerMinorVersion, scope $"%YAML 1.{minor}: the document is read as YAML 1.2", start);
		return .Ok;
	}

	Result<void, YamlFailure> ParseTagDirective(int start)
	{
		if (!SkipBlanks() || !Avail(mPos) || mData[mPos] != '!')
			return .Err(Fail(.InvalidDirective, "Expected a tag handle (`!`, `!!` or `!name!`) after %TAG", mPos));
		int handleStart = mPos;
		mPos++;
		while (Avail(mPos) && IsWordChar(mData[mPos]))
			mPos++;
		if (Avail(mPos) && mData[mPos] == '!')
			mPos++;
		else if (mPos > handleStart + 1)
			return .Err(Fail(.InvalidDirective, "A named tag handle must end with `!` (`!name!`)", handleStart, mPos - handleStart));
		if (!IsBlankOrEnd(mPos))
			return .Err(Unexpected(.InvalidDirective, "white space after the tag handle"));
		// Copied now: reading the prefix may move the window
		let handle = scope String()..Append(mData + handleStart, mPos - handleStart);
		if (FindTagHandle(handle) >= 0)
			return .Err(Fail(.InvalidDirective, scope $"The tag handle {handle} is already declared in this document", handleStart, handle.Length));
		SkipBlanks();
		int prefixStart = mPos;
		if (!Avail(mPos) || IsBreak(mData[mPos]))
			return .Err(Fail(.InvalidDirective, "Expected a tag prefix after the tag handle", mPos));
		if (mData[mPos] != '!' && IsFlowIndicator(mData[mPos]))
			return .Err(Unexpected(.InvalidDirective, "a tag prefix"));
		while (Avail(mPos) && !IsBlank(mData[mPos]) && !IsBreak(mData[mPos]))
			Try!(SkipUriChar("tag prefix"));
		if (mPos - prefixStart > cMaxTagPrefix)
			return .Err(Fail(.ResourceLimitExceeded, scope $"A tag prefix longer than {cMaxTagPrefix} bytes: every tag that uses it repeats it", prefixStart));
		let prefix = new String();
		mTagHandles.Add(new String()..Append(handle));
		mTagHandles.Add(prefix);
		mTagIndex.InsertNew(mTagIndex.HashOf(handle), (uint32)(mTagHandles.Count / 2));
		Try!(AppendUriDecoded(prefixStart, mPos, prefix, prefixStart));
		return ExpectDirectiveEnd("%TAG");
	}

	/// A URI character at mPos (`%` with two hex digits included).
	Result<void, YamlFailure> SkipUriChar(StringView what)
	{
		char8 c = mData[mPos];
		if (c == '%')
		{
			if (!AvailN(mPos, 3) || Hex.DigitValue(mData[mPos + 1]) > 15 || Hex.DigitValue(mData[mPos + 2]) > 15)
				return .Err(Fail(.InvalidTag, scope $"`%` in a {what} must be followed by two hex digits", mPos));
			mPos += 3;
			return .Ok;
		}
		if (!IsUriChar(c))
			return .Err(Unexpected(.InvalidTag, scope $"a URI character in the {what}"));
		mPos++;
		return .Ok;
	}
}
