using System;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// Block structure (YAML 1.2.2 §8.2, §6.1): block nodes and their properties, sequences, mappings with
/// implicit and explicit keys, indentation and tabs, and the one-line lookahead that decides implicit
/// keys.
extension YamlReaderCore<TCursor>
{
	/// What LookaheadKey found.
	internal enum KeyCheck : uint8
	{
		/// Not a key.
		NotKey,
		/// An implicit key: the line goes on with `:` after the node.
		Key,
		/// A quoted scalar or flow collection that does not end on its line: if it is followed by `:`,
		/// it is a key spanning lines, which YAML does not allow.
		Unclosed,
		/// More than 1024 characters without the end of a key: not a key, whatever follows.
		TooLong
	}

	/// The most characters an implicit key may have, up to its `:` (§7.4.2, §8.2.2).
	const int MaxImplicitKeyChars = 1024;

	/// Whether LookaheadKey's scan from `start` has passed MaxImplicitKeyChars at `p`. Counted lazily:
	/// code points only when the bytes pass `limit`, which then moves to the next point where they
	/// could. The bound makes each lookahead cost at most a few KiB, however long the line, so nested
	/// flow collections (each checked from its own start) cost linear time.
	[Inline]
	bool PastKeyLimit(int start, int p, ref int limit)
	{
		if (p < limit)
			return false;
		return PastKeyLimitSlow(start, p, ref limit);
	}

	bool PastKeyLimitSlow(int start, int p, ref int limit)
	{
		int chars = Utf8.CountCodePoints(mData, start, p);
		if (chars > MaxImplicitKeyChars)
			return true;
		limit = p + MaxImplicitKeyChars + 1 - chars;
		return false;
	}

	/// Whether the character at `pos` can start a plain scalar (`ns-plain-first` [126]): not an
	/// indicator, but `-`, `?` and `:` followed by a "safe" non-space.
	bool IsPlainFirst(int pos, bool flow)
	{
		switch (mData[pos])
		{
		case '-', '?', ':':
			if (!Avail(pos + 1))
				return false;
			char8 next = mData[pos + 1];
			return !IsBlank(next) && !IsBreak(next) && !(flow && IsFlowIndicator(next));
		case ',', '[', ']', '{', '}', '#', '&', '*', '!', '|', '>', '\'', '"', '%', '@', '`', ' ', '\t', '\n', '\r':
			return false;
		default:
			return true;
		}
	}

	/// Whether the line from `start` (properties, then a node: alias, quoted scalar, flow collection or
	/// plain scalar, or no node) is an implicit key: the node ends on this line and `:` follows, as a
	/// value indicator. Reads ahead without moving: a key is on one line and at most 1024 characters
	/// (§7.4.2, §8.2.2), so no more than that is read (TooLong past it).
	KeyCheck LookaheadKey(int start, bool flow)
	{
		int p = start;
		int limit = start + MaxImplicitKeyChars + 1;
		bool jsonLike = false;
		while (Avail(p) && (mData[p] == '&' || mData[p] == '!'))
		{
			if (mData[p] == '!' && Avail(p + 1) && mData[p + 1] == '<')
			{
				p += 2;
				while (Avail(p) && mData[p] != '>' && !IsBlank(mData[p]) && !IsBreak(mData[p]))
				{
					if (PastKeyLimit(start, p, ref limit))
						return .TooLong;
					p++;
				}
				if (Avail(p) && mData[p] == '>')
					p++;
			}
			else
			{
				p++;
				while (Avail(p) && !IsBlank(mData[p]) && !IsBreak(mData[p]) && !IsFlowIndicator(mData[p]))
				{
					if (PastKeyLimit(start, p, ref limit))
						return .TooLong;
					p++;
				}
			}
			while (Avail(p) && IsBlank(mData[p]))
				p++;
		}
		if (!Avail(p) || IsBreak(mData[p]))
			return .NotKey;
		char8 first = mData[p];
		// `:` as a value indicator: no node, an empty key (with properties, `!!null : a`)
		bool emptyNode = first == ':' && ColonEndsPlain(p + 1, flow);
		switch (first)
		{
		case _ when emptyNode:
			break;
		case '*':
			p++;
			while (Avail(p) && !IsBlank(mData[p]) && !IsBreak(mData[p]) && !IsFlowIndicator(mData[p]))
			{
				if (PastKeyLimit(start, p, ref limit))
					return .TooLong;
				p++;
			}
		case '"', '\'':
			let check = SkipQuotedOnLine(start, ref p, ref limit);
			if (check != .Key)
				return check;
			jsonLike = true;
		case '[', '{':
			jsonLike = true;
			// A collection inside one an earlier scan passed: its end is known
			while (mBracketNext < mBracketOpen.Count && mBracketOpen[mBracketNext] < p)
				mBracketNext++;
			if (mBracketNext < mBracketOpen.Count && mBracketOpen[mBracketNext] == p && mBracketClose[mBracketNext] >= 0)
			{
				p = mBracketClose[mBracketNext] + 1;
				break;
			}
			mBracketOpen.Clear();
			mBracketClose.Clear();
			mBracketStack.Clear();
			mBracketNext = 0;
			while (true)
			{
				int runEnd = Math.Min(mEnd, limit);
				while (p < runEnd && (YamlChar.sClass[(uint8)mData[p]] & YamlChar.Bracket) == 0)
					p++;
				if (!Avail(p) || IsBreak(mData[p]))
					return .Unclosed;
				if (PastKeyLimit(start, p, ref limit))
					return .TooLong;
				char8 c = mData[p];
				if (c == '[' || c == '{')
				{
					mBracketStack.Add(mBracketOpen.Count);
					mBracketOpen.Add(p);
					mBracketClose.Add(-1);
				}
				else if (c == ']' || c == '}')
				{
					if (mBracketStack.IsEmpty)
						return .NotKey;
					mBracketClose[mBracketStack.PopBack()] = p;
					if (mBracketStack.IsEmpty)
					{
						p++;
						break;
					}
				}
				else if ((c == '"' || c == '\'') && QuoteStartsNode(start, p))
				{
					let check = SkipQuotedOnLine(start, ref p, ref limit);
					if (check != .Key)
						return check;
					continue;
				}
				else if (c == '#' && IsBlank(mData[p - 1]))
					return .Unclosed;
				p++;
			}
			jsonLike = true;
		default:
			if (!IsPlainFirst(p, flow))
				return .NotKey;
			p++;
			uint8 stops = flow ? YamlChar.Plain | YamlChar.Flow : YamlChar.Plain;
			while (true)
			{
				int runEnd = Math.Min(mEnd, limit);
				while (p < runEnd && (YamlChar.sClass[(uint8)mData[p]] & stops) == 0)
					p++;
				if (!Avail(p) || IsBreak(mData[p]))
					return .NotKey;
				if (PastKeyLimit(start, p, ref limit))
					return .TooLong;
				char8 c = mData[p];
				if (c == ':' && ColonEndsPlain(p + 1, flow))
					break;
				if (c == '#' && IsBlank(mData[p - 1]))
					return .NotKey;
				if (flow && IsFlowIndicator(c))
					return .NotKey;
				p++;
			}
		}
		while (Avail(p) && IsBlank(mData[p]))
		{
			if (PastKeyLimit(start, p, ref limit))
				return .TooLong;
			p++;
		}
		if (!Avail(p) || mData[p] != ':')
			return .NotKey;
		if (!(flow && jsonLike) && !ColonEndsPlain(p + 1, flow))
			return .NotKey;
		if (PastKeyLimit(start, p, ref limit))
			return .TooLong;
		return .Key;
	}

	/// Whether the quote at `p` (inside a flow collection on LookaheadKey's line from `start`) starts a
	/// quoted scalar: it begins a node (after `[`, `{`, `,`, `?`, a `:` value indicator or a node's
	/// properties), rather than being a character of a plain scalar (`[it's]`).
	bool QuoteStartsNode(int start, int p)
	{
		int q = p;
		while (true)
		{
			while (q > start && IsBlank(mData[q - 1]))
				q--;
			if (q <= start)
				return true;
			char8 before = mData[q - 1];
			switch (before)
			{
			case '[', '{', ',', '?':
				return true;
			case ':':
				// A value indicator: followed by a blank, or after a JSON-like node (`"a":"b"`)
				if (q < p && IsBlank(mData[q]))
					return true;
				return q - 2 >= start && (mData[q - 2] == '"' || mData[q - 2] == '\'' || mData[q - 2] == ']' || mData[q - 2] == '}');
			default:
			}
			if (q == p)
				return false;
			// A blank before the quote: properties (`&a 'x'`, `!t "x"`) leave it at a node's start
			if (before == '>')
			{
				// A verbatim tag (`!<tag:yaml.org,2002:str>`) may hold flow indicators
				int open = q - 1;
				while (open > start && mData[open] != '<' && !IsBlank(mData[open]))
					open--;
				if (open > start && mData[open] == '<' && mData[open - 1] == '!')
				{
					q = open - 1;
					continue;
				}
			}
			int token = q - 1;
			while (token > start && !IsBlank(mData[token - 1]) && !IsFlowIndicator(mData[token - 1]))
				token--;
			if (mData[token] != '&' && mData[token] != '!')
				return false;
			q = token;
		}
	}

	/// Moves `p` past the quoted scalar starting there if it ends on this line. @return Key when it does,
	/// Unclosed when it does not, TooLong past LookaheadKey's limit.
	KeyCheck SkipQuotedOnLine(int start, ref int p, ref int limit)
	{
		char8 quote = mData[p];
		uint8 stops = quote == '"' ? YamlChar.Double : YamlChar.Single;
		p++;
		while (true)
		{
			int runEnd = Math.Min(mEnd, limit);
			while (p < runEnd && (YamlChar.sClass[(uint8)mData[p]] & stops) == 0)
				p++;
			if (!Avail(p) || IsBreak(mData[p]))
				return .Unclosed;
			if (PastKeyLimit(start, p, ref limit))
				return .TooLong;
			char8 c = mData[p];
			if (c == '\\' && quote == '"')
			{
				if (!Avail(p + 1) || IsBreak(mData[p + 1]))
					return .Unclosed;
				p += 2;
				continue;
			}
			if (c == quote)
			{
				if (quote == '\'' && Avail(p + 1) && mData[p + 1] == '\'')
				{
					p += 2;
					continue;
				}
				p++;
				return .Key;
			}
			p++;
		}
	}

	/// After an indicator (or `---`, or a property): blanks, then a comment and line breaks to the next
	/// content. Sets `crossed` when a line break was crossed, `tab` when a tab was among the blanks on
	/// the indicator's line.
	Result<void, YamlFailure> SkipSeparation(ref bool crossed, ref bool tab)
	{
		while (Avail(mPos) && IsBlank(mData[mPos]))
		{
			if (mData[mPos] == '\t')
				tab = true;
			mPos++;
		}
		if (!Avail(mPos))
			return .Ok;
		if (mData[mPos] == '#')
		{
			Try!(SkipComment());
			if (!Avail(mPos))
				return .Ok;
		}
		if (IsBreak(mData[mPos]))
		{
			crossed = true;
			Try!(SkipToContent());
		}
		return .Ok;
	}

	/// Whether the node at mPos is empty: the end of the input, or a line that is not part of it (a
	/// document marker, a line indented `n` or less; but a `-` entry at the parent's column continues a
	/// BLOCK-OUT node: `key:\n- a`, [201]).
	bool AtNodeEnd(int n, bool blockOut, bool newLine)
	{
		if (!Avail(mPos))
			return true;
		if (!newLine)
			return false;
		if (AtDocumentMarker)
			return true;
		if (mLineIndent > n)
			return false;
		return !(blockOut && mLineIndent == n && !mLineTab && mData[mPos] == '-' && IsBlankOrEnd(mPos + 1));
	}

	YamlFailure TabIndentation(int pos)
	{
		return Fail(.InvalidIndentation, "A tab cannot be used for indentation (YAML indents with spaces only)", pos);
	}

	YamlFailure TabBeforeCollection(int pos)
	{
		return Fail(.InvalidIndentation, "A tab cannot separate an indicator from a nested block collection (it would count as indentation): use spaces", pos);
	}

	YamlFailure BadIndentation(int column)
	{
		return Fail(.InvalidIndentation, scope $"Unexpected indentation: this line continues nothing (the enclosing block collection's entries are at column {column + 1})", mPos);
	}

	/// A block node (`s-l+block-node` [196], `s-l+block-indented` [185]): its properties, then a block
	/// collection, a block scalar, the first key of a block mapping, or a flow node; or nothing.
	Result<void, YamlFailure> StepBlockNode(Frame frame)
	{
		mStack.PopBack();
		int n = frame.mIndent;
		Entry entry = frame.mEntry;
		bool newLine = entry == .RootLineStart;
		bool tabBefore = false;
		if (!newLine)
			Try!(SkipSeparation(ref newLine, ref tabBefore));
		bool blockOut = entry == .ImplicitValue || entry == .ExplicitKey || entry == .ExplicitValue;
		bool compact = entry == .SeqEntry || entry == .ExplicitKey || entry == .ExplicitValue;
		if (AtNodeEnd(n, blockOut, newLine))
		{
			EmitEmpty(mPos);
			return .Ok;
		}
		// Properties: on the node's own line or on lines before it. Those on the line of an implicit key
		// are the key's (`&a key: v`); those before a block collection's line are the collection's.
		int linePropsStart = -1;
		char8 c = mData[mPos];
		if (c == '&' || c == '!')
		{
			while (true)
			{
				if (linePropsStart < 0)
					linePropsStart = mPos;
				Try!(ParseProperty(false));
				bool crossed = false;
				Try!(SkipSeparation(ref crossed, ref tabBefore));
				if (crossed)
				{
					newLine = true;
					linePropsStart = -1;
				}
				if (AtNodeEnd(n, blockOut, newLine))
				{
					EmitEmpty(mPos);
					return .Ok;
				}
				c = mData[mPos];
				if (c != '&' && c != '!')
					break;
				if (crossed && LookaheadKey(mPos, false) == .Key)
					break;
			}
		}
		int column = mPos - mLineStart;
		c = mData[mPos];
		if ((c == '-' || c == '?') && IsBlankOrEnd(mPos + 1))
		{
			if (newLine)
			{
				if (linePropsStart >= 0)
					return .Err(Fail(.InvalidProperties, "The properties of a block collection must be on a line before it", linePropsStart));
				if (mLineTab)
					return .Err(TabIndentation(mPos));
			}
			else
			{
				if (!compact)
				{
					if (c == '-')
						return .Err(Fail(.InvalidStructure, "A block sequence cannot start on this line: start it on the next line", mPos));
					return .Err(Fail(.InvalidStructure, "A mapping with an explicit key (`?`) cannot start on this line: start it on the next line", mPos));
				}
				if (HasProperties)
					return .Err(Fail(.InvalidProperties, "A compact block collection (on the line of its parent's `-`, `?` or `:`) cannot have properties", mPos));
				if (tabBefore)
					return .Err(TabBeforeCollection(mPos));
			}
			if (c == '-')
			{
				Try!(EmitStart(.SequenceStart, false, mPos));
				Push(.BlockSeqEntry, column, .SeqEntry, true);
			}
			else
			{
				Try!(EmitStart(.MappingStart, false, mPos));
				Push(.BlockMapKey, column, .SeqEntry, true);
			}
			return .Ok;
		}
		if (c == '|' || c == '>')
			return ScanBlockScalar(n);
		if (newLine || compact)
		{
			int keyStart = linePropsStart >= 0 ? linePropsStart : mPos;
			bool quoted = c == '"' || c == '\'';
			if (!HasProperties && (quoted || IsPlainFirst(mPos, false)))
			{
				// A scalar (the common case) is read once: when `:` follows it on its line, it was the first
				// key of a mapping, whose start goes before it in the queue
				int index = mQueue.Count;
				int lineStart = mLineStart;
				if (c == '"')
					Try!(ScanDoubleQuoted(n + 1));
				else if (c == '\'')
					Try!(ScanSingleQuoted(n + 1));
				else
					Try!(ScanPlain(false, n + 1, false));
				if (mLineStart == lineStart && KeyColonFollows(keyStart, false, quoted))
				{
					if (newLine && mLineTab)
						return .Err(TabIndentation(keyStart));
					if (!newLine && tabBefore)
						return .Err(TabBeforeCollection(keyStart));
					Try!(InsertMappingStart(index, false, keyStart));
					Push(.BlockMapValue, keyStart - mLineStart);
					return .Ok;
				}
				return ExpectLineEnd();
			}
			if (LookaheadKey(keyStart, false) == .Key)
			{
				if (newLine && mLineTab)
					return .Err(TabIndentation(keyStart));
				if (!newLine && tabBefore)
					return .Err(TabBeforeCollection(keyStart));
				if (linePropsStart >= 0)
				{
					// Every pending property is on this line: they are the key's, read again with it
					ClearProperties();
					mPos = linePropsStart;
				}
				Try!(EmitStart(.MappingStart, false, keyStart));
				Push(.BlockMapKey, keyStart - mLineStart, .SeqEntry, true);
				return .Ok;
			}
		}
		return FlowNodeInBlock(n + 1);
	}

	/// A flow node as a block node's content (`s-l+flow-in-block` [198]): its lines need `flowIndent`
	/// spaces; after it only a comment may follow on its last line.
	Result<void, YamlFailure> FlowNodeInBlock(int flowIndent)
	{
		char8 c = mData[mPos];
		switch (c)
		{
		case '*':
			Try!(ScanAlias());
			return ExpectLineEnd();
		case '[', '{':
			Try!(EmitStart(c == '[' ? .SequenceStart : .MappingStart, true, mPos));
			mPos++;
			Push(.LineEnd, 0);
			Push(c == '[' ? .FlowSeqEntry : .FlowMapKey, flowIndent, .SeqEntry, true);
			return .Ok;
		case '"':
			Try!(ScanDoubleQuoted(flowIndent));
			return ExpectLineEnd();
		case '\'':
			Try!(ScanSingleQuoted(flowIndent));
			return ExpectLineEnd();
		default:
			Try!(CheckPlainStart(false));
			Try!(ScanPlain(false, flowIndent, false));
			return ExpectLineEnd();
		}
	}

	/// A block sequence: the next `-` entry at its column, or its end.
	Result<void, YamlFailure> StepBlockSeqEntry(Frame frame)
	{
		if (frame.mFirst)
			mStack.Back.mFirst = false;
		else
		{
			bool content = Try!(SkipToContent());
			if (!content || AtDocumentMarker || mLineIndent < frame.mIndent)
			{
				mStack.PopBack();
				EmitEnd(.SequenceEnd, mPos);
				return .Ok;
			}
			if (mLineIndent > frame.mIndent)
				return .Err(BadIndentation(frame.mIndent));
			if (mLineTab)
				return .Err(TabIndentation(mPos));
			if (!(mData[mPos] == '-' && IsBlankOrEnd(mPos + 1)))
			{
				// Not an entry: the sequence ends (`key:\n- a\nnext: b`); its parent judges the line
				mStack.PopBack();
				EmitEnd(.SequenceEnd, mPos);
				return .Ok;
			}
		}
		mPos++;
		Push(.BlockNode, frame.mIndent, .SeqEntry);
		return .Ok;
	}

	/// A block mapping: the next key at its column (`? key`, `: value` with an empty key, or an
	/// implicit key), or its end.
	Result<void, YamlFailure> StepBlockMapKey(Frame frame)
	{
		if (frame.mFirst)
			mStack.Back.mFirst = false;
		else
		{
			bool content = Try!(SkipToContent());
			if (!content || AtDocumentMarker || mLineIndent < frame.mIndent)
			{
				mStack.PopBack();
				EmitEnd(.MappingEnd, mPos);
				return .Ok;
			}
			if (mLineIndent > frame.mIndent)
				return .Err(BadIndentation(frame.mIndent));
			if (mLineTab)
				return .Err(TabIndentation(mPos));
		}
		char8 c = mData[mPos];
		if (c == '?' && IsBlankOrEnd(mPos + 1))
		{
			mPos++;
			mStack.Back.mState = .BlockMapExplicitValue;
			Push(.BlockNode, frame.mIndent, .ExplicitKey);
			return .Ok;
		}
		if (c == ':' && IsBlankOrEnd(mPos + 1))
		{
			EmitEmpty(mPos);
			mStack.Back.mState = .BlockMapValue;
			return .Ok;
		}
		if (IsPlainFirst(mPos, false))
		{
			// A plain key (the common case): read it, then its `:` must follow on the line
			int keyStart = mPos;
			Try!(ScanPlain(false, 0, true));
			if (!KeyColonFollows(keyStart, false, false))
			{
				if (mPos - keyStart > MaxImplicitKeyChars && Utf8.CountCodePoints(mData, keyStart, mPos) > MaxImplicitKeyChars)
					return .Err(Fail(.InvalidKey, "Expected a mapping key: an implicit key must be at most 1024 characters long, up to its `:` (a longer key needs `? `)", keyStart));
				return .Err(Fail(.InvalidStructure, "Expected a mapping key (`key: value`) at the mapping's indentation", keyStart));
			}
			mStack.Back.mState = .BlockMapValue;
			return .Ok;
		}
		if (c == '"' || c == '\'')
		{
			// A quoted key, read once; it must end on its line, followed by `:`
			int keyStart = mPos;
			int lineStart = mLineStart;
			Try!(c == '"' ? ScanDoubleQuoted(0) : ScanSingleQuoted(0));
			if (mLineStart != lineStart)
				return .Err(Fail(.InvalidKey, "Expected a mapping key: an implicit key must be on one line (a key spanning lines needs `? `)", keyStart));
			if (!KeyColonFollows(keyStart, false, true))
			{
				if (mPos - keyStart > MaxImplicitKeyChars && Utf8.CountCodePoints(mData, keyStart, mPos) > MaxImplicitKeyChars)
					return .Err(Fail(.InvalidKey, "Expected a mapping key: an implicit key must be at most 1024 characters long, up to its `:` (a longer key needs `? `)", keyStart));
				return .Err(Fail(.InvalidStructure, "Expected a mapping key (`key: value`) at the mapping's indentation", keyStart));
			}
			mStack.Back.mState = .BlockMapValue;
			return .Ok;
		}
		switch (LookaheadKey(mPos, false))
		{
		case .Key:
			break;
		case .Unclosed:
			return .Err(Fail(.InvalidKey, "Expected a mapping key: an implicit key must be on one line (a key spanning lines needs `? `)", mPos));
		case .TooLong:
			return .Err(Fail(.InvalidKey, "Expected a mapping key: an implicit key must be at most 1024 characters long, up to its `:` (a longer key needs `? `)", mPos));
		case .NotKey:
			if (c == '%' && mPos == mLineStart)
				return .Err(DirectiveInDocument());
			if (c == '-' && IsBlankOrEnd(mPos + 1))
				return .Err(Fail(.InvalidStructure, "Expected a mapping key, found a sequence entry at the mapping's indentation", mPos));
			return .Err(Fail(.InvalidStructure, "Expected a mapping key (`key: value`) at the mapping's indentation", mPos));
		}
		mStack.Back.mState = .BlockMapValue;
		Push(.BlockKey, frame.mIndent);
		return .Ok;
	}

	/// An implicit key of a block mapping (LookaheadKey said it is one, on this line).
	Result<void, YamlFailure> StepBlockKey(Frame frame)
	{
		mStack.PopBack();
		while (mData[mPos] == '&' || mData[mPos] == '!')
		{
			Try!(ParseProperty(false));
			SkipBlanks();
		}
		char8 c = mData[mPos];
		if (c == ':' && IsBlankOrEnd(mPos + 1))
		{
			// No node: an empty key with properties (`!!null : a`)
			EmitEmpty(mPos);
			return .Ok;
		}
		switch (c)
		{
		case '*':
			Try!(ScanAlias());
		case '"':
			Try!(ScanDoubleQuoted(0));
		case '\'':
			Try!(ScanSingleQuoted(0));
		case '[', '{':
			Try!(EmitStart(c == '[' ? .SequenceStart : .MappingStart, true, mPos));
			mPos++;
			Push(c == '[' ? .FlowSeqEntry : .FlowMapKey, frame.mIndent + 1, .SeqEntry, true);
		default:
			Try!(ScanPlain(false, 0, true));
		}
		return .Ok;
	}

	/// After an implicit key: its `:`, then the value.
	Result<void, YamlFailure> StepBlockMapValue(Frame frame)
	{
		SkipBlanks();
		if (!Avail(mPos) || mData[mPos] != ':')
		{
			if (!Avail(mPos))
				return .Err(Fail(.UnexpectedEndOfInput, "Expected `:` after the mapping key", mPos, 0));
			return .Err(Unexpected(.InvalidStructure, "`:` after the mapping key"));
		}
		mPos++;
		mStack.Back.mState = .BlockMapKey;
		Push(.BlockNode, frame.mIndent, .ImplicitValue);
		return .Ok;
	}

	/// After an explicit key: `:` at the mapping's column and the value, or an empty value.
	Result<void, YamlFailure> StepBlockMapExplicitValue(Frame frame)
	{
		bool content = Try!(SkipToContent());
		mStack.Back.mState = .BlockMapKey;
		if (!content || AtDocumentMarker || mLineIndent < frame.mIndent)
		{
			EmitEmpty(mPos);
			return .Ok;
		}
		if (mLineIndent > frame.mIndent)
			return .Err(BadIndentation(frame.mIndent));
		if (mLineTab)
			return .Err(TabIndentation(mPos));
		if (mData[mPos] == ':' && IsBlankOrEnd(mPos + 1))
		{
			mPos++;
			Push(.BlockNode, frame.mIndent, .ExplicitValue);
			return .Ok;
		}
		EmitEmpty(mPos);
		return .Ok;
	}
}
