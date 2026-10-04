using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// The error type of the reader's internal methods: the error itself is recorded in the reader by
/// Fail, and Next returns it. It has a field so that nothing converts into it by accident (Beef converts
/// any struct to an empty struct: TomlBeef's lesson).
internal struct YamlFailure
{
	public uint8 mUnused;
}

/// The reader itself, over a cursor (in-memory text or a buffered stream). It reads through a window:
/// `mData[offset]` for `mBase <= offset < mEnd`, offsets absolute, so the offsets it keeps survive the
/// window moving. Anything that may read at the window's end asks for more first (`Avail`, `AvailN`).
///
/// The parser has no token queue: a step reads one node's head (properties, then a scalar, an alias or
/// a collection's start) and queues the events it makes, at most one scalar or alias. Whether a node is
/// the first key of a block mapping is decided by reading ahead on its line (`LookaheadKey`): an
/// implicit key is on one line and at most 1024 characters, so that is enough, and the scan never goes
/// past the line. Open collections and what each expects next are frames on an explicit stack, so depth
/// costs a frame, not the call stack.
///
/// Invariants:
/// - **Text.** Every value, anchor and tag of the events a step queues is copied into mText (decoded,
///   folded, resolved), which is cleared when the next step starts: an event's views are valid until
///   the next call.
/// - **Retention.** The window keeps every byte from mKeep on: the start of the current step, so a step
///   can look ahead and rewind anywhere within it.
/// - **Lines.** mLineStart is the absolute offset of the current line; a block column is `pos -
///   mLineStart` (only spaces and the ASCII indicators `-`, `?`, `:` can precede a block node on its
///   line, so bytes are characters there). SkipToContent leaves mLineIndent (the leading spaces) and
///   mLineTab (a tab among the leading white space) for the line it stops on.
internal class YamlReaderCore<TCursor> where TCursor : IInputCursor
{
	internal enum State : uint8
	{
		StreamStart,
		/// Directives, `---`, a bare document's first line, or the end of the stream.
		DocumentStart,
		/// After the root node: `...`, `---` or the end of the stream.
		DocumentEnd,
		/// The stream's end was reported.
		StreamEnd,
		/// A block node: mIndent is its parent's indentation n, mEntry what introduced it.
		BlockNode,
		/// A block sequence (mIndent: the column of its `-`): the next entry or the end.
		BlockSeqEntry,
		/// A block mapping (mIndent: the column of its keys): the next key or the end.
		BlockMapKey,
		/// After an implicit key: `:` and the value.
		BlockMapValue,
		/// After an explicit key (`? key`): `:` and the value, or an empty value.
		BlockMapExplicitValue,
		/// An implicit key of a block mapping, on one line.
		BlockKey,
		/// A flow sequence (mIndent: the indentation its lines need): the next entry or `]`.
		FlowSeqEntry,
		/// A flow mapping: the next key or `}`.
		FlowMapKey,
		/// After a flow mapping's key: `:` and the value, or an empty value.
		FlowMapValue,
		/// After the key of a single-pair mapping in a flow sequence: `:` and the value.
		FlowPairValue,
		/// The end of a single-pair mapping.
		FlowPairEnd,
		/// A flow node (mIndent: the indentation its lines need).
		FlowNode,
		/// After a flow collection in block context: the rest of its line.
		LineEnd
	}

	/// What introduced a block node.
	internal enum Entry : uint8
	{
		/// A bare document's root, at the start of its first line.
		RootLineStart,
		/// An explicit document's root, after `---`.
		RootAfterMarker,
		/// A block sequence entry, after `-`.
		SeqEntry,
		/// An explicit key, after `?`.
		ExplicitKey,
		/// An explicit key's value, after `:`.
		ExplicitValue,
		/// An implicit key's value, after `:`.
		ImplicitValue
	}

	internal struct Frame
	{
		public State mState;
		public Entry mEntry;
		public bool mFirst;
		public int32 mIndent;

		public this(State state, int indent, Entry entry = .SeqEntry, bool first = false)
		{
			mState = state;
			mEntry = entry;
			mFirst = first;
			mIndent = (int32)indent;
		}
	}

	/// A queued event; its texts are ranges of mText (length -1: none).
	internal struct EventRecord
	{
		public YamlEvent mKind;
		public YamlScalarStyle mStyle;
		/// Collections: flow style. Documents: explicit `---` / `...`.
		public bool mFlag;
		public int32 mAnchor;
		public int32 mAnchorLength;
		public int32 mTag;
		public int32 mTagLength;
		public int32 mValue;
		public int32 mValueLength;
		public int mOffset;
	}

	char8* mData;
	int mBase;
	int mPos;
	int mEnd;
	/// The window keeps every byte from here on (the current step's start).
	int mKeep;
	/// The start of the current line.
	int mLineStart;
	/// SkipToContent's results for the line it stopped on: its leading spaces, whether a tab is among
	/// its leading white space, and where the content is (a repeated call there returns at once).
	int mLineIndent;
	bool mLineTab;
	int mContentPos = -1;
	/// The cursor stopped on an error of the input; the reader's next error is replaced by it.
	bool mInputFailed;
	bool mFailed;
	YamlReadConfig mConfig;

	GrowList<Frame> mStack ~ delete _;
	/// Open collections.
	int mDepth;

	GrowList<EventRecord> mQueue ~ delete _;
	int mHead;
	/// The texts of the queued events.
	String mText ~ delete _;

	// Properties read for the next node
	int32 mPropAnchor;
	int32 mPropAnchorLength = -1;
	int32 mPropTag;
	int32 mPropTagLength = -1;

	/// The last node read in flow context was JSON-like (quoted, or a flow collection): a `:` right
	/// after it is a value indicator even without a space (`{"a":1}`).
	bool mLastJsonLike;

	// The document: its directives
	bool mYamlDirective;
	/// The `%YAML` version of the current document (0.0: none); set when its DocumentStart is reported.
	internal int32 mVersionMajor;
	internal int32 mVersionMinor;
	/// %TAG handles and prefixes, alternating.
	List<String> mTagHandles ~ DeleteContainerAndItems!(_);

	internal List<YamlWarning> mWarnings ~ DeleteContainerAndItems!(_);

	// The current event
	internal YamlEvent mEvent;
	internal YamlScalarStyle mScalarStyle;
	internal bool mFlag;
	internal StringView mValue;
	internal StringView mAnchor;
	internal StringView mTag;
	internal int mEventOffset;

	// Declared last: FormatCore's cursors and error are larger than the hot fields above, and placed
	// before them they cost up to 1% (KdlBeef's migration measured it)
	internal TCursor mCursor;
	internal YamlParseError mError;

	public this()
	{
		mStack = new .();
		mQueue = new .();
		mText = new .();
		mTagHandles = new .();
		mWarnings = new .();
		mConfig = .();
	}

	public void Reset(TCursor cursor, YamlReadConfig config)
	{
		mCursor = cursor;
		mConfig = config;
		mData = null;
		mBase = 0;
		mPos = 0;
		mEnd = 0;
		mKeep = 0;
		mLineStart = 0;
		mLineIndent = 0;
		mLineTab = false;
		mContentPos = -1;
		mInputFailed = false;
		mFailed = false;
		mStack.Clear();
		mStack.Add(.(.StreamStart, -1));
		mDepth = 0;
		mQueue.Clear();
		mHead = 0;
		mText.Clear();
		ClearProperties();
		mLastJsonLike = false;
		ResetDocument();
		ClearAndDeleteItems!(mWarnings);
		mEvent = .None;
		mValue = default;
		mAnchor = default;
		mTag = default;
		mEventOffset = 0;
		mError = default;
	}

	/// The next event; on failure the error is in mError.
	public Result<YamlEvent, YamlFailure> NextEvent()
	{
		if (mHead < mQueue.Count)
			return Pop();
		if (mFailed)
			return .Err(default);
		if (mStack.IsEmpty)
		{
			mEvent = .StreamEnd;
			mValue = default;
			mAnchor = default;
			mTag = default;
			return YamlEvent.StreamEnd;
		}
		mQueue.Clear();
		mHead = 0;
		mText.Clear();
		mKeep = mPos;
		while (mQueue.Count == 0)
		{
			if (Step() case .Err)
			{
				mFailed = true;
				return .Err(default);
			}
		}
		return Pop();
	}

	YamlEvent Pop()
	{
		let record = ref mQueue[mHead++];
		mEvent = record.mKind;
		mScalarStyle = record.mStyle;
		mFlag = record.mFlag;
		mValue = record.mValueLength >= 0 ? StringView(mText, record.mValue, record.mValueLength) : default;
		mAnchor = record.mAnchorLength >= 0 ? StringView(mText, record.mAnchor, record.mAnchorLength) : default;
		mTag = record.mTagLength >= 0 ? StringView(mText, record.mTag, record.mTagLength) : default;
		mEventOffset = record.mOffset;
		return mEvent;
	}

	Result<void, YamlFailure> Step()
	{
		Frame frame = mStack.Back;
		switch (frame.mState)
		{
		case .StreamStart:
			return StepStreamStart();
		case .DocumentStart:
			return StepDocumentStart();
		case .DocumentEnd:
			return StepDocumentEnd();
		case .StreamEnd:
			mStack.Clear();
			return .Ok;
		case .BlockNode:
			return StepBlockNode(frame);
		case .BlockSeqEntry:
			return StepBlockSeqEntry(frame);
		case .BlockMapKey:
			return StepBlockMapKey(frame);
		case .BlockMapValue:
			return StepBlockMapValue(frame);
		case .BlockMapExplicitValue:
			return StepBlockMapExplicitValue(frame);
		case .BlockKey:
			return StepBlockKey(frame);
		case .FlowSeqEntry:
			return StepFlowSeqEntry(frame);
		case .FlowMapKey:
			return StepFlowMapKey(frame);
		case .FlowMapValue:
			return StepFlowMapValue(frame);
		case .FlowPairValue:
			return StepFlowPairValue(frame);
		case .FlowPairEnd:
			mStack.PopBack();
			EmitEnd(.MappingEnd, mPos);
			return .Ok;
		case .FlowNode:
			return StepFlowNode(frame);
		case .LineEnd:
			mStack.PopBack();
			return ExpectLineEnd();
		}
	}

	[Inline]
	void Push(State state, int indent, Entry entry = .SeqEntry, bool first = false)
	{
		mStack.Add(.(state, indent, entry, first));
	}

	// Events

	[Inline]
	void ClearProperties()
	{
		mPropAnchorLength = -1;
		mPropTagLength = -1;
	}

	[Inline]
	bool HasProperties => mPropAnchorLength >= 0 || mPropTagLength >= 0;

	ref EventRecord AddEvent(YamlEvent kind, int offset)
	{
		ref EventRecord record = ref mQueue.AddDefault();
		record.mKind = kind;
		record.mOffset = offset;
		record.mAnchorLength = -1;
		record.mTagLength = -1;
		record.mValueLength = -1;
		return ref record;
	}

	/// Queues an event that takes the pending properties (a collection's start, a scalar, an alias).
	ref EventRecord AddNodeEvent(YamlEvent kind, int offset)
	{
		ref EventRecord record = ref AddEvent(kind, offset);
		record.mAnchor = mPropAnchor;
		record.mAnchorLength = mPropAnchorLength;
		record.mTag = mPropTag;
		record.mTagLength = mPropTagLength;
		ClearProperties();
		return ref record;
	}

	Result<void, YamlFailure> EmitStart(YamlEvent kind, bool flow, int offset)
	{
		if (mConfig.MaxDepth > 0 && mDepth >= mConfig.MaxDepth)
			return .Err(Fail(.ResourceLimitExceeded, scope $"The nesting depth exceeds MaxDepth ({mConfig.MaxDepth})", offset));
		mDepth++;
		AddNodeEvent(kind, offset).mFlag = flow;
		return .Ok;
	}

	void EmitEnd(YamlEvent kind, int offset)
	{
		mDepth--;
		AddEvent(kind, offset);
	}

	/// A scalar whose value is mText from `valueStart` on.
	void EmitScalar(YamlScalarStyle style, int valueStart, int offset)
	{
		ref EventRecord record = ref AddNodeEvent(.Scalar, offset);
		record.mStyle = style;
		record.mValue = (int32)valueStart;
		record.mValueLength = (int32)(mText.Length - valueStart);
	}

	/// An empty node: an empty plain scalar (with the pending properties).
	void EmitEmpty(int offset)
	{
		EmitScalar(.Plain, mText.Length, offset);
	}

	void EmitDocument(YamlEvent kind, bool explicitMarker, int offset)
	{
		AddEvent(kind, offset).mFlag = explicitMarker;
	}

	// The window

	/// Whether the byte at `pos` is available, reading more of a stream if needed.
	[Inline]
	bool Avail(int pos)
	{
		return pos < mEnd || Grow(pos, 1);
	}

	/// Whether `count` bytes from `pos` are available, reading more of a stream if needed.
	[Inline]
	bool AvailN(int pos, int count)
	{
		return pos + count <= mEnd || Grow(pos, count);
	}

	/// Asks the cursor for more input, keeping the current step. @return Whether `count` bytes from
	/// `pos` are now available. Inlined so that for in-memory input (Fill is an inlined `false`) it
	/// folds to a compare.
	[Inline]
	bool Grow(int pos, int count)
	{
		bool grew = mCursor.Fill(ref mData, ref mBase, ref mEnd, Math.Min(mKeep, mPos), pos, count);
		if (!grew)
		{
			if (mCursor.HasInputError)
				mInputFailed = true;
			return false;
		}
		return pos + count <= mEnd;
	}

	// Characters

	[Inline]
	static bool IsBlank(char8 c) => c == ' ' || c == '\t';

	[Inline]
	static bool IsBreak(char8 c) => c == '\n' || c == '\r';

	[Inline]
	static bool IsFlowIndicator(char8 c) => c == ',' || c == '[' || c == ']' || c == '{' || c == '}';

	/// Whether `pos` is the end of the input, a blank or a line break: what makes `-`, `?` and `:`
	/// indicators in block context.
	[Inline]
	bool IsBlankOrEnd(int pos) => !Avail(pos) || IsBlank(mData[pos]) || IsBreak(mData[pos]);

	/// Whether `pos` is the end of the input, white space or a line break.
	[Inline]
	bool IsBreakOrEnd(int pos) => !Avail(pos) || IsBreak(mData[pos]);

	/// Whether the `:` before `pos` ends a plain scalar (and is a value indicator after one): followed
	/// by a blank, a line break or the end, or in flow context by a flow indicator.
	[Inline]
	bool ColonEndsPlain(int pos, bool flow) => IsBlankOrEnd(pos) || (flow && IsFlowIndicator(mData[pos]));

	/// The length of the line break at `pos` (CRLF is one).
	[Inline]
	int BreakLength(int pos) => (mData[pos] == '\r' && Avail(pos + 1) && mData[pos + 1] == '\n') ? 2 : 1;

	/// Consumes the line break at mPos; a new line starts.
	void ConsumeBreak()
	{
		mPos += BreakLength(mPos);
		mLineStart = mPos;
	}

	/// Whether `pos`, the start of a line, holds a document marker (`---` or `...` followed by white
	/// space, a line break or the end).
	bool IsDocumentMarker(int pos)
	{
		if (!AvailN(pos, 3))
			return false;
		char8 c = mData[pos];
		return (c == '-' || c == '.') && mData[pos + 1] == c && mData[pos + 2] == c && IsBlankOrEnd(pos + 3);
	}

	/// Whether the content SkipToContent stopped on is a document marker at the start of its line.
	[Inline]
	bool AtDocumentMarker => mPos == mLineStart && IsDocumentMarker(mPos);

	/// Checks the character at `pos` (which must be available): a printable one (`c-printable` without
	/// line breaks and the BOM), or with `quoted` any but C0 controls other than tab (`nb-json`). UTF-8 is
	/// checked here, so every byte the reader keeps has passed this. @return Its length in bytes.
	[Inline]
	Result<int, YamlFailure> CheckChar(int pos, bool quoted)
	{
		uint8 b = (uint8)mData[pos];
		if (b >= 0x20 && b < 0x7F)
			return 1;
		return CheckCharSlow(pos, quoted);
	}

	Result<int, YamlFailure> CheckCharSlow(int pos, bool quoted)
	{
		uint8 b = (uint8)mData[pos];
		if (b < 0x80)
		{
			if (b == '\t' || (b == 0x7F && quoted))
				return 1;
			return .Err(InvalidChar(pos, quoted));
		}
		AvailN(pos, 4);
		int length = Utf8.ValidSequenceLength(mData, pos, mEnd);
		if (length == 0)
		{
			let message = scope String();
			Utf8.FindInvalid<YamlText>(mData, pos, Math.Min(mEnd, pos + 4), message, let kind, let badLength);
			return .Err(Fail(.InvalidUtf8, message, pos, Math.Max(badLength, 1)));
		}
		if (!quoted)
		{
			uint32 cp = (uint32)Utf8.Decode(mData, pos, let decodedLength);
			if ((cp >= 0x80 && cp < 0xA0 && cp != 0x85) || cp == 0xFEFF || cp == 0xFFFE || cp == 0xFFFF)
				return .Err(InvalidChar(pos, quoted));
		}
		return length;
	}

	YamlFailure InvalidChar(int pos, bool quoted)
	{
		let message = scope String();
		message.Append("The character ");
		Hex.AppendCharDescription(message, mData, pos, mEnd, let length);
		uint8 b = (uint8)mData[pos];
		if (b == 0xEF)
			message.Append(" is only allowed at the start of a document or inside a quoted scalar");
		else if (quoted)
			message.Append(" is not allowed in a quoted scalar (write it as an escape in double quotes)");
		else
			message.Append(" is not allowed here (it is only allowed, as an escape, in a double-quoted scalar)");
		return Fail(.InvalidCharacter, message, pos, length);
	}

	// Lines

	/// Skips blanks from mPos. @return Whether any were skipped.
	bool SkipBlanks()
	{
		int start = mPos;
		while (Avail(mPos) && IsBlank(mData[mPos]))
			mPos++;
		return mPos > start;
	}

	/// Skips a comment from its `#` to the end of its line (not the break), checking its characters.
	Result<void, YamlFailure> SkipComment()
	{
		mPos++;
		while (Avail(mPos))
		{
			char8 c = mData[mPos];
			if (IsBreak(c))
				break;
			mPos += Try!(CheckChar(mPos, false));
		}
		return .Ok;
	}

	/// The rest of the line after a value: blanks, then a comment (after at least one blank), a line
	/// break or the end. Leaves mPos at the break.
	Result<void, YamlFailure> ExpectLineEnd()
	{
		bool blank = SkipBlanks();
		if (!Avail(mPos))
			return .Ok;
		char8 c = mData[mPos];
		if (IsBreak(c))
			return .Ok;
		if (c == '#')
		{
			if (blank)
				return SkipComment();
			return .Err(Fail(.InvalidStructure, "A comment must be separated from what precedes it by white space", mPos));
		}
		if (c == ':' && IsBlankOrEnd(mPos + 1))
			return .Err(Fail(.InvalidKey, "A `key: value` pair cannot start here: an implicit key must be on one line and at most 1024 characters long, and a block mapping cannot start on the line of its parent's key or of `---`", mPos));
		return .Err(Unexpected(.InvalidStructure, "the end of the line or a comment after the value"));
	}

	/// Moves to the next content: past the rest of the current line (blanks, a comment) unless mPos is
	/// at the start of a line, then past empty and comment lines. Sets mLineIndent and mLineTab for the
	/// line it stops on; a repeated call there returns at once. @return False at the end of the input.
	Result<bool, YamlFailure> SkipToContent()
	{
		if (mPos == mContentPos && Avail(mPos))
			return true;
		if (mPos != mLineStart)
		{
			SkipBlanks();
			if (Avail(mPos) && mData[mPos] == '#')
				Try!(SkipComment());
			if (!Avail(mPos))
				return false;
			if (!IsBreak(mData[mPos]))
				return .Err(Unexpected(.InvalidStructure, "the end of the line"));
			ConsumeBreak();
		}
		while (true)
		{
			int indentEnd = mPos;
			while (Avail(indentEnd) && mData[indentEnd] == ' ')
				indentEnd++;
			mLineIndent = indentEnd - mLineStart;
			mPos = indentEnd;
			mLineTab = false;
			while (Avail(mPos) && IsBlank(mData[mPos]))
			{
				mLineTab = true;
				mPos++;
			}
			if (!Avail(mPos))
				return false;
			char8 c = mData[mPos];
			if (c == '#')
			{
				Try!(SkipComment());
				if (!Avail(mPos))
					return false;
			}
			else if (!IsBreak(c))
			{
				mContentPos = mPos;
				return true;
			}
			ConsumeBreak();
		}
	}

	// Errors

	/// Records the error (Next reports it) and returns the token internal methods fail with. After the
	/// input itself failed (a stream's I/O or size error), that error is reported instead: the reader's
	/// own came from running into the end of what could be read.
	YamlFailure Fail(YamlErrorKind kind, StringView message, int offset, int length = 1)
	{
		if (mInputFailed && mCursor.TryGetInputError(let inputError))
			mError = YamlInput.Error(inputError);
		else
		{
			int line = 0;
			int column = 0;
			if (mCursor.Locate(offset, var l, var c))
			{
				line = l;
				column = c;
			}
			mError = YamlParseError(kind, message, line, column, offset, length);
		}
		if (!mConfig.SourceName.IsEmpty)
			mError.SetSource(mConfig.SourceName);
		return .();
	}

	/// An error at `offset` that the reader does not record (the document's composition errors), located
	/// as the reader's own are. The offset must be within the current step (streams locate forward).
	internal YamlParseError MakeError(YamlErrorKind kind, StringView message, int offset, int length)
	{
		int line = 0;
		int column = 0;
		if (mCursor.Locate(offset, var l, var c))
		{
			line = l;
			column = c;
		}
		var error = YamlParseError(kind, message, line, column, offset, length);
		if (!mConfig.SourceName.IsEmpty)
			error.SetSource(mConfig.SourceName);
		return error;
	}

	/// "Expected X, found Y" at mPos (which must be available).
	YamlFailure Unexpected(YamlErrorKind kind, StringView expected)
	{
		let message = scope String();
		message.Append("Expected ");
		message.Append(expected);
		message.Append(", found ");
		Hex.AppendCharDescription(message, mData, mPos, mEnd, let length);
		return Fail(kind, message, mPos, length);
	}

	void Warn(YamlWarningKind kind, StringView message, int offset)
	{
		let warning = new YamlWarning();
		warning.mKind = kind;
		warning.mMessage.Append(message);
		warning.mOffset = offset;
		if (mCursor.Locate(offset, let line, let column))
		{
			warning.mLine = (int32)line;
			warning.mColumn = (int32)column;
		}
		mWarnings.Add(warning);
	}
}
