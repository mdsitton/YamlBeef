using System;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// Flow collections (YAML 1.2.2 §7.4, §7.5): sequences, mappings, single-pair mappings in sequences,
/// flow nodes, and the separation between them.
extension YamlReaderCore<TCursor>
{
	/// Blanks, comments and line breaks inside a flow collection, to the next content. Lines need
	/// `flowIndent` spaces before anything else (`s-flow-line-prefix` [69]); a document marker cannot be
	/// inside; the end of the input means the collection was not closed.
	Result<void, YamlFailure> SkipFlowSeparation(int flowIndent)
	{
		bool blank = false;
		while (true)
		{
			while (Avail(mPos) && IsBlank(mData[mPos]))
			{
				mPos++;
				blank = true;
			}
			if (!Avail(mPos))
				return .Err(Fail(.UnexpectedEndOfInput, "The flow collection is not closed (expected `]` or `}`)", mPos, 0));
			char8 c = mData[mPos];
			if (c == '#')
			{
				if (!blank)
					return .Err(Fail(.InvalidStructure, "A comment must be separated from what precedes it by white space", mPos));
				Try!(SkipComment());
				continue;
			}
			if (!IsBreak(c))
				return .Ok;
			ConsumeBreak();
			blank = true;
			if (IsDocumentMarker(mPos))
				return .Err(Fail(.InvalidStructure, "A document marker cannot be inside a flow collection (it is not closed)", mPos, 3));
			int spaces = 0;
			while (Avail(mPos) && mData[mPos] == ' ')
			{
				mPos++;
				spaces++;
			}
			if (spaces < flowIndent)
			{
				int p = mPos;
				while (Avail(p) && IsBlank(mData[p]))
					p++;
				// Lenient: a closing bracket at the parent's column (`args: [\n  a\n]`), as libyaml and PyYAML
				// read it
				if (mConfig.Lenient && Avail(p) && (mData[p] == ']' || mData[p] == '}'))
					Warn(.UnderIndentedFlow, scope $"The closing `{mData[p]}` is indented less than the flow collection's lines must be ({flowIndent} space(s)): read leniently", p);
				else if (Avail(p) && !IsBreak(mData[p]) && mData[p] != '#')
					return .Err(Fail(.InvalidIndentation, scope $"The lines of a flow collection inside a block collection must be indented at least {flowIndent} space(s) (tabs do not count)", p));
			}
		}
	}

	/// The closing bracket at mPos.
	Result<void, YamlFailure> EndFlow(YamlEvent kind)
	{
		mStack.PopBack();
		EmitEnd(kind, mPos);
		mPos++;
		mQueue.Back.mEnd = (int32)mPos;
		mLastJsonLike = true;
		return .Ok;
	}

	/// Whether the `:` at `pos` separates a flow mapping's value: after a JSON-like key always
	/// (`{"a":1}`), else when followed by white space or a flow indicator.
	[Inline]
	bool IsFlowValueIndicator(int pos) => mData[pos] == ':' && (mLastJsonLike || ColonEndsPlain(pos + 1, true));

	/// A flow sequence: the next entry (a node, or a single-pair mapping `a: b`, `? a : b`, `: b`) or `]`.
	Result<void, YamlFailure> StepFlowSeqEntry(Frame frame)
	{
		int indent = frame.mIndent;
		Try!(SkipFlowSeparation(indent));
		char8 c = mData[mPos];
		if (c == ']')
			return EndFlow(.SequenceEnd);
		if (frame.mFirst)
		{
			if (c == ',')
				return .Err(Fail(.InvalidStructure, "Expected an entry or `]` after `[`, found `,`", mPos));
			mStack.Back.mFirst = false;
		}
		else
		{
			if (c == ':')
				return .Err(Fail(.InvalidKey, "A key in a flow sequence (`[key: value]`) must be on one line with its `:`, and at most 1024 characters long", mPos));
			if (c != ',')
				return .Err(Unexpected(.InvalidStructure, "`,` or `]` in the flow sequence"));
			mPos++;
			Try!(SkipFlowSeparation(indent));
			c = mData[mPos];
			if (c == ']')
				return EndFlow(.SequenceEnd);
			if (c == ',')
				return .Err(Fail(.InvalidStructure, "Expected an entry between the commas of the flow sequence", mPos));
		}
		if (c == '?' && IsBlankOrEnd(mPos + 1))
		{
			Try!(EmitStart(.MappingStart, true, mPos));
			mPos++;
			Try!(SkipFlowSeparation(indent));
			Push(.FlowPairEnd, indent);
			Push(.FlowPairValue, indent);
			c = mData[mPos];
			if (c == ',' || c == ']' || (c == ':' && ColonEndsPlain(mPos + 1, true)))
			{
				EmitEmpty(mPos);
				mLastJsonLike = false;
			}
			else
				Push(.FlowNode, indent);
			return .Ok;
		}
		if (c == ':' && ColonEndsPlain(mPos + 1, true))
		{
			Try!(EmitStart(.MappingStart, true, mPos));
			EmitEmpty(mPos);
			mLastJsonLike = false;
			Push(.FlowPairEnd, indent);
			Push(.FlowPairValue, indent);
			return .Ok;
		}
		if (c == '"' || c == '\'' || IsPlainFirst(mPos, true))
		{
			// A scalar entry (the common case) is read once: when `:` follows it on its line, it was the
			// key of a single-pair mapping, whose start goes before it in the queue
			int index = mQueue.Count;
			int keyStart = mPos;
			int lineStart = mLineStart;
			bool quoted = c == '"' || c == '\'';
			if (c == '"')
				Try!(ScanDoubleQuoted(indent));
			else if (c == '\'')
				Try!(ScanSingleQuoted(indent));
			else
				Try!(ScanPlain(true, indent, false));
			mLastJsonLike = quoted;
			if (mLineStart == lineStart && KeyColonFollows(keyStart, true, quoted))
			{
				Try!(InsertMappingStart(index, true, keyStart));
				Push(.FlowPairEnd, indent);
				Push(.FlowPairValue, indent);
			}
			return .Ok;
		}
		if (LookaheadKey(mPos, true) == .Key)
		{
			Try!(EmitStart(.MappingStart, true, mPos));
			Push(.FlowPairEnd, indent);
			Push(.FlowPairValue, indent);
		}
		Push(.FlowNode, indent);
		return .Ok;
	}

	/// After a single-pair mapping's key: `:` and the value, or an empty value.
	Result<void, YamlFailure> StepFlowPairValue(Frame frame)
	{
		mStack.PopBack();
		Try!(SkipFlowSeparation(frame.mIndent));
		if (IsFlowValueIndicator(mPos))
		{
			mPos++;
			Try!(SkipFlowSeparation(frame.mIndent));
			char8 c = mData[mPos];
			if (c == ',' || c == ']')
				EmitEmpty(mPos);
			else
				Push(.FlowNode, frame.mIndent);
			return .Ok;
		}
		EmitEmpty(mPos);
		return .Ok;
	}

	/// A flow mapping: the next key (`? key`, an empty key before `:`, or a node) or `}`.
	Result<void, YamlFailure> StepFlowMapKey(Frame frame)
	{
		int indent = frame.mIndent;
		Try!(SkipFlowSeparation(indent));
		char8 c = mData[mPos];
		if (c == '}')
			return EndFlow(.MappingEnd);
		if (frame.mFirst)
		{
			if (c == ',')
				return .Err(Fail(.InvalidStructure, "Expected an entry or `}` after `{`, found `,`", mPos));
			mStack.Back.mFirst = false;
		}
		else
		{
			if (c != ',')
				return .Err(Unexpected(.InvalidStructure, "`,` or `}` in the flow mapping"));
			mPos++;
			Try!(SkipFlowSeparation(indent));
			c = mData[mPos];
			if (c == '}')
				return EndFlow(.MappingEnd);
			if (c == ',')
				return .Err(Fail(.InvalidStructure, "Expected an entry between the commas of the flow mapping", mPos));
		}
		mStack.Back.mState = .FlowMapValue;
		if (c == '?' && IsBlankOrEnd(mPos + 1))
		{
			mPos++;
			Try!(SkipFlowSeparation(indent));
			c = mData[mPos];
			if (c == ',' || c == '}' || (c == ':' && ColonEndsPlain(mPos + 1, true)))
			{
				EmitEmpty(mPos);
				mLastJsonLike = false;
			}
			else
				Push(.FlowNode, indent);
			return .Ok;
		}
		if (c == ':' && ColonEndsPlain(mPos + 1, true))
		{
			EmitEmpty(mPos);
			mLastJsonLike = false;
			return .Ok;
		}
		Push(.FlowNode, indent);
		return .Ok;
	}

	/// After a flow mapping's key: `:` and the value, or an empty value.
	Result<void, YamlFailure> StepFlowMapValue(Frame frame)
	{
		Try!(SkipFlowSeparation(frame.mIndent));
		mStack.Back.mState = .FlowMapKey;
		if (IsFlowValueIndicator(mPos))
		{
			mPos++;
			Try!(SkipFlowSeparation(frame.mIndent));
			char8 c = mData[mPos];
			if (c == ',' || c == '}')
				EmitEmpty(mPos);
			else
				Push(.FlowNode, frame.mIndent);
			return .Ok;
		}
		EmitEmpty(mPos);
		return .Ok;
	}

	/// A flow node (`ns-flow-node` [161]): properties, then an alias, a flow collection, a quoted or
	/// plain scalar, or nothing.
	Result<void, YamlFailure> StepFlowNode(Frame frame)
	{
		mStack.PopBack();
		int indent = frame.mIndent;
		char8 c = mData[mPos];
		if (c == '&' || c == '!')
		{
			while (c == '&' || c == '!')
			{
				Try!(ParseProperty(true));
				Try!(SkipFlowSeparation(indent));
				c = mData[mPos];
			}
			if (c == ',' || c == ']' || c == '}' || (c == ':' && ColonEndsPlain(mPos + 1, true)))
			{
				EmitEmpty(mPos);
				mLastJsonLike = false;
				return .Ok;
			}
		}
		switch (c)
		{
		case '*':
			mLastJsonLike = false;
			return ScanAlias();
		case '[', '{':
			Try!(EmitStart(c == '[' ? .SequenceStart : .MappingStart, true, mPos));
			mPos++;
			Push(c == '[' ? .FlowSeqEntry : .FlowMapKey, indent, .SeqEntry, true);
		case '"':
			Try!(ScanDoubleQuoted(indent));
			mLastJsonLike = true;
		case '\'':
			Try!(ScanSingleQuoted(indent));
			mLastJsonLike = true;
		default:
			Try!(CheckPlainStart(true));
			Try!(ScanPlain(true, indent, false));
			mLastJsonLike = false;
		}
		return .Ok;
	}
}
