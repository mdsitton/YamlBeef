using System;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// Scalars (YAML 1.2.2 §7.3, §8.1, §6.5): plain, single- and double-quoted with line folding and
/// escapes, literal and folded block scalars with indentation detection and chomping. Each is copied
/// into mText as its content and queued with the pending properties.
extension YamlReaderCore<TCursor>
{
	/// The start of a plain scalar at mPos, or the error that explains why nothing can start there.
	Result<void, YamlFailure> CheckPlainStart(bool flow)
	{
		if (IsPlainFirst(mPos, flow))
			return .Ok;
		char8 c = mData[mPos];
		switch (c)
		{
		case '%':
			if (mPos == mLineStart)
				return .Err(DirectiveInDocument());
			return .Err(Fail(.InvalidCharacter, "`%` cannot start a plain scalar (it starts a directive at the start of a line): quote the value", mPos));
		case '@', '`':
			return .Err(Fail(.InvalidCharacter, scope $"`{c}` is a reserved indicator and cannot start a plain scalar: quote the value", mPos));
		case '|', '>':
			return .Err(Fail(.InvalidStructure, "A block scalar cannot be inside a flow collection", mPos));
		case '-', '?', ':':
			return .Err(Fail(.InvalidStructure, scope $"`{c}` alone is not a value here: quote it", mPos));
		case ']', '}':
			return .Err(Fail(.InvalidStructure, scope $"`{c}` closes no flow collection", mPos));
		default:
			return .Err(Unexpected(.InvalidStructure, "a value"));
		}
	}

	/// A plain scalar from mPos (`ns-plain` [131]): it ends at `: `, ` #`, the end of its line unless
	/// the next line continues it (indented at least `minIndent`, not a comment, a document marker or
	/// `: `), and in flow context at a flow indicator. Lines fold: one break is a space, n empty lines
	/// n line feeds; white space around breaks is dropped.
	Result<void, YamlFailure> ScanPlain(bool flow, int minIndent, bool singleLine)
	{
		int start = mPos;
		// The value is a view of the input while it is one line; a fold copies it into mText
		int valueStart = -1;
		uint8 stops = flow ? YamlChar.Plain | YamlChar.Flow : YamlChar.Plain;
		while (true)
		{
			int p = mPos;
			int contentEnd = p;
			while (true)
			{
				// A run of ordinary characters
				int runStart = p;
				while (p < mEnd && (YamlChar.sClass[(uint8)mData[p]] & stops) == 0)
					p++;
				if (p > runStart)
					contentEnd = p;
				if (!Avail(p))
					break;
				char8 c = mData[p];
				if (IsBlank(c))
				{
					// Blanks are content only before more content; ` #` starts a comment
					p++;
					while (Avail(p) && IsBlank(mData[p]))
						p++;
					if (Avail(p) && mData[p] == '#')
						break;
					continue;
				}
				if (IsBreak(c))
					break;
				if (c == ':')
				{
					if (ColonEndsPlain(p + 1, flow))
						break;
					p++;
				}
				else if (c == '#')
					p++;
				else if (flow && IsFlowIndicator(c))
					break;
				else
					p += Try!(CheckChar(p, false));
				contentEnd = p;
			}
			if (valueStart >= 0)
				mText.Append(mData + mPos, contentEnd - mPos);
			mPos = contentEnd;
			if (singleLine || !Avail(p) || !IsBreak(mData[p]))
				break;
			// Does a following line continue the scalar?
			int q = p;
			int breaks = 0;
			int lineStart = 0;
			int contentStart = -1;
			while (true)
			{
				q += BreakLength(q);
				lineStart = q;
				while (Avail(q) && mData[q] == ' ')
					q++;
				int spaces = q - lineStart;
				while (Avail(q) && IsBlank(mData[q]))
					q++;
				if (!Avail(q))
					break;
				char8 c = mData[q];
				if (IsBreak(c))
				{
					breaks++;
					continue;
				}
				if (spaces < minIndent || c == '#' || (q == lineStart && (IsDocumentMarker(lineStart) || IsBom(lineStart))) ||
					(c == ':' && ColonEndsPlain(q + 1, flow)) || (flow && IsFlowIndicator(c)))
				{
					// Not a continuation: in block context the next content line is what SkipToContent will
					// look for after this break (a comment line it skips: not that)
					if (!flow && c != '#')
					{
						mPeekFrom = p;
						mPeekLineStart = lineStart;
						mPeekContent = q;
						mPeekIndent = spaces;
						mPeekTab = q - lineStart != spaces;
					}
					break;
				}
				contentStart = q;
				break;
			}
			if (contentStart < 0)
				break;
			if (valueStart < 0)
			{
				valueStart = mText.Length;
				mText.Append(mData + start, mPos - start);
			}
			if (breaks == 0)
				mText.Append(' ');
			else
				mText.Append('\n', breaks);
			mPos = contentStart;
			mLineStart = lineStart;
		}
		if (valueStart < 0)
			EmitScalarView(.Plain, start, mPos, start);
		else
			EmitScalar(.Plain, valueStart, start);
		return .Ok;
	}

	/// After a line break inside a quoted scalar: the empty lines that follow and the next line's
	/// indentation (at least `minIndent` spaces), folded into mText: one break is a space, n empty lines
	/// n line feeds; after an escaped break (`\` at the end of a line) only the empty lines count.
	Result<void, YamlFailure> FoldQuotedLines(int start, int minIndent, bool escaped)
	{
		int breaks = 0;
		while (true)
		{
			if (IsDocumentMarker(mPos))
				return .Err(Fail(.InvalidStructure, "A document marker cannot be inside a quoted scalar (the scalar is not closed)", mPos, 3));
			int spaces = 0;
			while (Avail(mPos) && mData[mPos] == ' ')
			{
				mPos++;
				spaces++;
			}
			int indentEnd = mPos;
			while (Avail(mPos) && IsBlank(mData[mPos]))
				mPos++;
			if (!Avail(mPos))
				return .Err(Fail(.UnexpectedEndOfInput, "The quoted scalar is not closed", start));
			if (IsBreak(mData[mPos]))
			{
				breaks++;
				ConsumeBreak();
				continue;
			}
			if (spaces < minIndent)
			{
				// Lenient: as libyaml and PyYAML read it (`k: "a\nb"`, a tab for the indentation)
				if (!mConfig.Lenient)
					return .Err(Fail(.InvalidIndentation, scope $"The lines of a quoted scalar inside a block collection must be indented at least {minIndent} space(s) (tabs do not count)", indentEnd));
				Warn(.UnderIndentedQuoted, scope $"A line of the quoted scalar is indented less than {minIndent} space(s) (tabs do not count): read leniently", indentEnd);
			}
			break;
		}
		if (breaks > 0)
			mText.Append('\n', breaks);
		else if (!escaped)
			mText.Append(' ');
		return .Ok;
	}

	/// A double-quoted scalar from its `"` (`c-double-quoted` [109]): escapes decoded, lines folded.
	Result<void, YamlFailure> ScanDoubleQuoted(int minIndent)
	{
		int start = mPos;
		mPos++;
		// Without escapes or line breaks the value is a view of the input
		while (true)
		{
			while (mPos < mEnd && (YamlChar.sClass[(uint8)mData[mPos]] & YamlChar.Double) == 0)
				mPos++;
			if (!Avail(mPos))
				return .Err(Fail(.UnexpectedEndOfInput, "The double-quoted scalar is not closed", start));
			char8 c = mData[mPos];
			if (c == '"')
			{
				EmitScalarView(.DoubleQuoted, start + 1, mPos, start);
				mPos++;
				return .Ok;
			}
			if (c == '\\' || IsBreak(c))
				break;
			if (IsBlank(c))
				mPos++;
			else
				mPos += Try!(CheckChar(mPos, true));
		}
		int valueStart = mText.Length;
		mText.Append(mData + start + 1, mPos - start - 1);
		// mText's length without the raw blanks at its end: what a line break keeps
		int kept = valueStart + mText.Length - valueStart;
		while (kept > valueStart && IsBlank(mText[kept - 1]))
			kept--;
		while (true)
		{
			int runStart = mPos;
			while (mPos < mEnd && (YamlChar.sClass[(uint8)mData[mPos]] & YamlChar.Double) == 0)
				mPos++;
			if (mPos > runStart)
			{
				mText.Append(mData + runStart, mPos - runStart);
				kept = mText.Length;
			}
			if (!Avail(mPos))
				return .Err(Fail(.UnexpectedEndOfInput, "The double-quoted scalar is not closed", start));
			char8 c = mData[mPos];
			if (c == '"')
			{
				mPos++;
				break;
			}
			if (c == '\\')
			{
				if (Avail(mPos + 1) && IsBreak(mData[mPos + 1]))
				{
					// An escaped line break: no space, and the blanks before it are kept
					mPos++;
					ConsumeBreak();
					Try!(FoldQuotedLines(start, minIndent, true));
				}
				else
					Try!(DecodeEscape());
				kept = mText.Length;
				continue;
			}
			if (IsBlank(c))
			{
				mText.Append(c);
				mPos++;
				continue;
			}
			if (IsBreak(c))
			{
				mText.Length = kept;
				ConsumeBreak();
				Try!(FoldQuotedLines(start, minIndent, false));
				kept = mText.Length;
				continue;
			}
			int length = Try!(CheckChar(mPos, true));
			mText.Append(mData + mPos, length);
			mPos += length;
			kept = mText.Length;
		}
		EmitScalar(.DoubleQuoted, valueStart, start);
		return .Ok;
	}

	/// A single-quoted scalar from its `'` (`c-single-quoted` [120]): `''` is a quote, lines folded.
	Result<void, YamlFailure> ScanSingleQuoted(int minIndent)
	{
		int start = mPos;
		mPos++;
		// Without `''` or line breaks the value is a view of the input
		while (true)
		{
			while (mPos < mEnd && (YamlChar.sClass[(uint8)mData[mPos]] & YamlChar.Single) == 0)
				mPos++;
			if (!Avail(mPos))
				return .Err(Fail(.UnexpectedEndOfInput, "The single-quoted scalar is not closed", start));
			char8 c = mData[mPos];
			if (c == '\'')
			{
				if (Avail(mPos + 1) && mData[mPos + 1] == '\'')
					break;
				EmitScalarView(.SingleQuoted, start + 1, mPos, start);
				mPos++;
				return .Ok;
			}
			if (IsBreak(c))
				break;
			if (IsBlank(c))
				mPos++;
			else
				mPos += Try!(CheckChar(mPos, true));
		}
		int valueStart = mText.Length;
		mText.Append(mData + start + 1, mPos - start - 1);
		int kept = mText.Length;
		while (kept > valueStart && IsBlank(mText[kept - 1]))
			kept--;
		while (true)
		{
			int runStart = mPos;
			while (mPos < mEnd && (YamlChar.sClass[(uint8)mData[mPos]] & YamlChar.Single) == 0)
				mPos++;
			if (mPos > runStart)
			{
				mText.Append(mData + runStart, mPos - runStart);
				kept = mText.Length;
			}
			if (!Avail(mPos))
				return .Err(Fail(.UnexpectedEndOfInput, "The single-quoted scalar is not closed", start));
			char8 c = mData[mPos];
			if (c == '\'')
			{
				if (Avail(mPos + 1) && mData[mPos + 1] == '\'')
				{
					mText.Append('\'');
					mPos += 2;
					kept = mText.Length;
					continue;
				}
				mPos++;
				break;
			}
			if (IsBlank(c))
			{
				mText.Append(c);
				mPos++;
				continue;
			}
			if (IsBreak(c))
			{
				mText.Length = kept;
				ConsumeBreak();
				Try!(FoldQuotedLines(start, minIndent, false));
				kept = mText.Length;
				continue;
			}
			int length = Try!(CheckChar(mPos, true));
			mText.Append(mData + mPos, length);
			mPos += length;
			kept = mText.Length;
		}
		EmitScalar(.SingleQuoted, valueStart, start);
		return .Ok;
	}

	/// The escape at mPos (`\` and at least one more character available or not), decoded into mText.
	Result<void, YamlFailure> DecodeEscape()
	{
		int start = mPos;
		if (!Avail(mPos + 1))
			return .Err(Fail(.UnexpectedEndOfInput, "The double-quoted scalar is not closed", start));
		char8 e = mData[mPos + 1];
		mPos += 2;
		uint32 cp;
		switch (e)
		{
		case '0': cp = 0;
		case 'a': cp = 7;
		case 'b': cp = 8;
		case 't', '\t': cp = 9;
		case 'n': cp = 10;
		case 'v': cp = 11;
		case 'f': cp = 12;
		case 'r': cp = 13;
		case 'e': cp = 0x1B;
		case ' ': cp = 0x20;
		case '"': cp = 0x22;
		case '/': cp = 0x2F;
		case '\\': cp = 0x5C;
		case 'N': cp = 0x85;
		case '_': cp = 0xA0;
		case 'L': cp = 0x2028;
		case 'P': cp = 0x2029;
		case 'x':
			cp = Try!(ReadHexEscape(start, 2));
		case 'u':
			cp = Try!(ReadHexEscape(start, 4));
			if (cp >= 0xDC00 && cp <= 0xDFFF)
				return .Err(Fail(.InvalidEscape, "A \\u escape of a low surrogate must follow one of a high surrogate", start, 6));
			if (cp >= 0xD800 && cp <= 0xDBFF)
			{
				if (!AvailN(mPos, 2) || mData[mPos] != '\\' || mData[mPos + 1] != 'u')
					return .Err(Fail(.InvalidEscape, "A \\u escape of a high surrogate must be followed by one of a low surrogate", start, 6));
				int lowStart = mPos;
				mPos += 2;
				uint32 low = Try!(ReadHexEscape(lowStart, 4));
				if (low < 0xDC00 || low > 0xDFFF)
					return .Err(Fail(.InvalidEscape, "A \\u escape of a high surrogate must be followed by one of a low surrogate", start, 12));
				cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
			}
		case 'U':
			cp = Try!(ReadHexEscape(start, 8));
			if (cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF))
				return .Err(Fail(.InvalidEscape, "A \\U escape must be a Unicode scalar value (at most 10FFFF, not a surrogate)", start, 10));
		default:
			let message = scope String();
			message.Append("Unknown escape: ");
			AppendCharDescription(message, start + 1, let length);
			message.Append(" after `\\` (YAML's escapes: \\0 \\a \\b \\t \\n \\v \\f \\r \\e \\  \\\" \\/ \\\\ \\N \\_ \\L \\P \\x \\u \\U)");
			return .Err(Fail(.InvalidEscape, message, start, 1 + length));
		}
		if (cp < 0x80)
			mText.Append((char8)cp);
		else
			Utf8.Encode(mText, cp);
		return .Ok;
	}

	/// `count` hex digits at mPos, consumed.
	Result<uint32, YamlFailure> ReadHexEscape(int start, int count)
	{
		uint32 value = 0;
		for (int i < count)
		{
			uint8 digit = Avail(mPos) ? Hex.DigitValue(mData[mPos]) : 255;
			if (digit > 15)
				return .Err(Fail(.InvalidEscape, scope $"The escape needs {count} hex digits", start, mPos - start));
			value = (value << 4) | digit;
			mPos++;
		}
		return value;
	}

	/// A block scalar from its `|` or `>` (`c-l+literal` [170], `c-l+folded` [174]) as the content of a
	/// node whose parent's indentation is `n`: the header, then the content lines, indented by the
	/// indicator's amount past `n` or as detected from the first non-empty line. Ends at the start of
	/// the first line that is not part of it.
	Result<void, YamlFailure> ScanBlockScalar(int n)
	{
		int start = mPos;
		bool literal = mData[mPos] == '|';
		mPos++;
		int indicator = 0;
		// -1 strip, 0 clip, 1 keep
		int chomp = 0;
		bool chompSet = false;
		for (int i < 2)
		{
			if (!Avail(mPos))
				break;
			char8 c = mData[mPos];
			if (c >= '1' && c <= '9' && indicator == 0)
			{
				indicator = c - '0';
				mPos++;
			}
			else if (c >= '0' && c <= '9')
				return .Err(Fail(.InvalidBlockScalar, "A block scalar's indentation indicator is one digit from 1 to 9", mPos));
			else if ((c == '-' || c == '+') && !chompSet)
			{
				chomp = c == '-' ? -1 : 1;
				chompSet = true;
				mPos++;
			}
			else
				break;
		}
		bool blank = SkipBlanks();
		if (Avail(mPos) && !IsBreak(mData[mPos]))
		{
			if (mData[mPos] != '#')
				return .Err(Unexpected(.InvalidBlockScalar, "a comment or the end of the line after the block scalar's header (its content starts on the next line)"));
			if (!blank)
				return .Err(Fail(.InvalidBlockScalar, "A comment after a block scalar's header must be separated from it by white space", mPos));
			Try!(SkipComment());
		}
		if (indicator > 0 && n < 0)
			Warn(.TopLevelIndentationIndicator, scope $"A top-level block scalar's indentation indicator counts from column -1 (YAML 1.2.2's grammar): its content starts after {n + indicator} space(s)", start);
		YamlScalarStyle style = literal ? .Literal : .Folded;
		int valueStart = mText.Length;
		// Where its source ends (PreserveStyle): the header's line, then each content line's end
		int contentEnd = mPos;
		if (!Avail(mPos))
		{
			EmitScalar(style, valueStart, start);
			return .Ok;
		}
		ConsumeBreak();
		int indent;
		if (indicator > 0)
			indent = n + indicator;
		else
		{
			// Detected from the first non-empty line (one with anything but spaces); no leading empty
			// line may have more spaces than it
			int q = mPos;
			int maxEmpty = 0;
			int maxEmptyLine = 0;
			int detected = -1;
			while (true)
			{
				int lineStart = q;
				while (Avail(q) && mData[q] == ' ')
					q++;
				int spaces = q - lineStart;
				if (!Avail(q) || IsBreak(mData[q]))
				{
					if (spaces > maxEmpty)
					{
						maxEmpty = spaces;
						maxEmptyLine = lineStart;
					}
					if (!Avail(q))
						break;
					q += BreakLength(q);
					continue;
				}
				if (!(spaces == 0 && IsDocumentMarker(lineStart)))
					detected = spaces;
				break;
			}
			if (detected > n)
			{
				if (maxEmpty > detected)
					return .Err(Fail(.InvalidBlockScalar, scope $"This leading empty line of the block scalar has more spaces ({maxEmpty}) than its first line of content ({detected}): an indentation indicator would make them content", maxEmptyLine + detected, maxEmpty - detected));
				indent = detected;
			}
			else
				indent = Math.Max(n + 1, maxEmpty);
		}
		// libyaml's loop: a line break after a content line is held until the next content line shows
		// whether it folds
		bool leadingBreak = false;
		bool leadingBlank = false;
		int trailingBreaks = 0;
		bool content = Try!(BlockScalarBreaks(indent, ref trailingBreaks));
		while (content)
		{
			bool trailingBlank = IsBlank(mData[mPos]);
			if (!literal && leadingBreak && !leadingBlank && !trailingBlank)
			{
				if (trailingBreaks == 0)
					mText.Append(' ');
			}
			else if (leadingBreak)
				mText.Append('\n');
			if (trailingBreaks > 0)
				mText.Append('\n', trailingBreaks);
			trailingBreaks = 0;
			leadingBreak = false;
			leadingBlank = trailingBlank;
			int lineStart = mPos;
			while (true)
			{
				while (mPos < mEnd && (YamlChar.sClass[(uint8)mData[mPos]] & YamlChar.Line) == 0)
					mPos++;
				if (!Avail(mPos) || IsBreak(mData[mPos]))
					break;
				mPos += Try!(CheckChar(mPos, false));
			}
			mText.Append(mData + lineStart, mPos - lineStart);
			contentEnd = mPos;
			if (!Avail(mPos))
			{
				// The end of the input ends the last line as a line break would: `|\n  text∎` is
				// "text\n", as the yaml-test-suite's reference parser and eemeli/yaml read it (L24T/01)
				leadingBreak = true;
				break;
			}
			ConsumeBreak();
			leadingBreak = true;
			content = Try!(BlockScalarBreaks(indent, ref trailingBreaks));
		}
		if (chomp != -1 && leadingBreak)
			mText.Append('\n');
		if (chomp == 1 && trailingBreaks > 0)
			mText.Append('\n', trailingBreaks);
		EmitScalar(style, valueStart, start);
		mQueue.Back.mEnd = Rel(contentEnd);
		return .Ok;
	}

	/// At the start of a line in a block scalar indented `indent`: empty lines (counted in
	/// `trailingBreaks`), then a content line (mPos after its indentation: true), or the line that ends
	/// the scalar (mPos at its start: false) or the end of the input (false).
	Result<bool, YamlFailure> BlockScalarBreaks(int indent, ref int trailingBreaks)
	{
		while (true)
		{
			int lineStart = mPos;
			if (IsDocumentMarker(lineStart) || IsBom(lineStart))
				return false;
			int p = lineStart;
			while (p - lineStart < indent && Avail(p) && mData[p] == ' ')
				p++;
			if (!Avail(p))
			{
				// A last line of spaces without a line break is an empty line all the same (JEF9/02)
				if (p > lineStart)
					trailingBreaks++;
				mPos = p;
				return false;
			}
			char8 c = mData[p];
			if (IsBreak(c))
			{
				trailingBreaks++;
				mPos = p;
				ConsumeBreak();
				continue;
			}
			if (p - lineStart == indent)
			{
				mPos = p;
				return true;
			}
			if (c == '\t')
			{
				// A line of only white space here can be neither content nor an empty line: the tab
				// stands where the indentation is (Y79Y)
				int r = p;
				while (Avail(r) && IsBlank(mData[r]))
					r++;
				if (!Avail(r) || IsBreak(mData[r]))
					return .Err(Fail(.InvalidIndentation, "A tab cannot be used for indentation (in this line after the block scalar)", p));
			}
			mPos = lineStart;
			mLineStart = lineStart;
			return false;
		}
	}
}
