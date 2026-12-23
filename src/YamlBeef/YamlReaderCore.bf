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

	/// A queued event; its texts are ranges of mText (length -1: none), but a value that needed no
	/// decoding is a range of the input (mValueInInput: offsets into the window, which keeps the step).
	internal struct EventRecord
	{
		public YamlEvent mKind;
		public YamlScalarStyle mStyle;
		/// Collections: flow style. Documents: explicit `---` / `...`.
		public bool mFlag;
		public bool mValueInInput;
		public int32 mAnchor;
		public int32 mAnchorLength;
		public int32 mTag;
		public int32 mTagLength;
		public int32 mValueLength;
		/// The node's source range (PreserveStyle): from its properties, to after its last character (a
		/// scalar's closing quote or last content line, an alias's name, a flow collection's bracket).
		/// Like mOffset and an input value's mValue, relative to the step's start (mStepBase): 32 bits
		/// hold them in any input, and the record is 40 bytes.
		public int32 mStart;
		public int32 mEnd;
		public int32 mValue;
		public int32 mOffset;
	}

	/// Where the current step started: the queued records' positions are relative to it.
	int mStepBase;

	/// `pos` relative to the step's start, as records keep it.
	[Inline]
	int32 Rel(int pos) => (int32)(pos - mStepBase);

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
	/// What a plain scalar's continuation check found after the line break at mPeekFrom: the next
	/// content line (its start, content, indentation and tab), so SkipToContent from that break need not
	/// measure it again (-1: nothing).
	int mPeekFrom = -1;
	int mPeekLineStart;
	int mPeekContent;
	int mPeekIndent;
	bool mPeekTab;
	/// The cursor stopped on an error of the input; the reader's next error is replaced by it.
	bool mInputFailed;
	/// Whether a step's events are checked once it is done (the input failed, MaxScalarBytes).
	bool mCheckSteps;
	bool mFailed;
	YamlReadConfig mConfig;

	GrowList<Frame> mStack ~ delete _;
	/// Open collections.
	int mDepth;
	/// For collect-errors' recovery (kept only when mCollect), the open document and collections,
	/// innermost last: OpenMapping (else a sequence or the document), and NodePending toggled by every
	/// node a mapping gets (a key waits for its value) or set by the document's root.
	GrowList<uint8> mOpen ~ delete _;
	bool mCollect;
	const uint8 OpenMapping = 1;
	const uint8 NodePending = 2;
	/// Errors reported (CollectErrors), and where the last one was.
	int mErrorCount;
	int mLastErrorOffset;
	/// Documents started (MaxDocuments).
	int mDocuments;

	/// LookaheadKey's bracket matches: the flow collections its last bracket scan passed, by their
	/// opening offset (ascending), with their closing offset (-1: not closed within the scan), so a
	/// nested collection's own lookahead is a lookup; mBracketNext moves forward through them.
	GrowList<int> mBracketOpen ~ delete _;
	GrowList<int> mBracketClose ~ delete _;
	GrowList<int> mBracketStack ~ delete _;
	int mBracketNext;

	GrowList<EventRecord> mQueue ~ delete _;
	int mHead;
	/// The texts of the queued events.
	String mText ~ delete _;

	// Properties read for the next node
	int32 mPropAnchor;
	int32 mPropAnchorLength = -1;
	int32 mPropTag;
	int32 mPropTagLength = -1;
	/// Where the pending properties start (int.MaxValue: none).
	int mPropStart = int.MaxValue;

	/// The last node read in flow context was JSON-like (quoted, or a flow collection): a `:` right
	/// after it is a value indicator even without a space (`{"a":1}`).
	bool mLastJsonLike;

	// The document: its directives
	bool mYamlDirective;
	/// The `%YAML` version of the current document (0.0: none); set when its DocumentStart is reported.
	internal int32 mVersionMajor;
	internal int32 mVersionMinor;
	/// %TAG handles and prefixes, alternating, and the handles' index (its ID n: the n-th pair, from 1).
	List<String> mTagHandles ~ DeleteContainerAndItems!(_);
	OpenIdIndex mTagIndex ~ _.Dispose();

	/// The handles, for their index.
	struct TagHandles : IKeySource
	{
		List<String> mHandles;

		public this(List<String> handles)
		{
			mHandles = handles;
		}

		public StringView KeyOf(uint32 id) => mHandles[((int)id - 1) * 2];
	}

	/// The longest prefix a %TAG directive may give: every tag that uses it repeats it.
	const int cMaxTagPrefix = 1024;

	internal List<YamlWarning> mWarnings ~ DeleteContainerAndItems!(_);

	// The current event
	internal YamlEvent mEvent;
	/// Its record in mQueue.
	int mCurrent;

	// Declared last: FormatCore's cursors and error are larger than the hot fields above, and placed
	// before them they cost up to 1% (KdlBeef's migration measured it)
	internal TCursor mCursor;
	internal YamlParseError mError;

	public this()
	{
		mStack = new .();
		mOpen = new .();
		mBracketOpen = new .();
		mBracketClose = new .();
		mBracketStack = new .();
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
		mPeekFrom = -1;
		mInputFailed = false;
		mCheckSteps = config.MaxScalarBytes > 0;
		mFailed = false;
		mStack.Clear();
		mStack.Add(.(.StreamStart, -1));
		mDepth = 0;
		mDocuments = 0;
		mOpen.Clear();
		mCollect = config.CollectErrors;
		mErrorCount = 0;
		mLastErrorOffset = -1;
		mBracketOpen.Clear();
		mBracketClose.Clear();
		mBracketNext = 0;
		mQueue.Clear();
		mHead = 0;
		mText.Clear();
		ClearProperties();
		mLastJsonLike = false;
		ResetDocument();
		ClearAndDeleteItems!(mWarnings);
		mEvent = .None;
		mCurrent = 0;
		mError = default;
	}

	/// The next event; on failure the error is in mError. Inlined: a queued event is a few loads.
	[Inline]
	public Result<YamlEvent, YamlFailure> NextEvent()
	{
		if (mHead < mQueue.Count)
			return Pop();
		return NextStep();
	}

	/// The queue is empty: the next steps fill it. Inlined into Next (the per-step loop).
	[Inline]
	Result<YamlEvent, YamlFailure> NextStep()
	{
		if (mFailed)
			return .Err(default);
		if (mStack.IsEmpty)
		{
			// Again: the stream's end (its record, the last of the queue, stays current)
			mEvent = .StreamEnd;
			return YamlEvent.StreamEnd;
		}
		mQueue.Clear();
		mHead = 0;
		mText.Clear();
		mKeep = mPos;
		mStepBase = mPos;
		while (mQueue.Count == 0)
		{
			if (Step() case .Err)
				return StepFailed();
		}
		if (mCheckSteps)
			return CheckStep();
		return Pop();
	}

	// (NextStep's rare paths are calls: its body stays small enough to be inlined into Next)

	/// A step failed: with collect-errors the error now, then the events queued before it and by the
	/// recovery; otherwise the read stops.
	Result<YamlEvent, YamlFailure> StepFailed()
	{
		if (!AfterError())
			mFailed = true;
		return .Err(default);
	}

	/// The checks of a step's events (mCheckSteps): the input failed where the step took it for the end
	/// (a stream's last odd UTF-16 byte), MaxScalarBytes. @return The first event, or the error.
	Result<YamlEvent, YamlFailure> CheckStep()
	{
		if (mInputFailed)
		{
			Fail(.InvalidEncoding, "The input could not be read", mPos);
			mFailed = true;
			return .Err(default);
		}
		if (mPos - mStepBase > int32.MaxValue - 16)
		{
			Fail(.ResourceLimitExceeded, "A node of more than 2 GiB of input", mStepBase);
			mFailed = true;
			return .Err(default);
		}
		if (mConfig.MaxScalarBytes > 0)
		{
			for (let record in mQueue.Span)
			{
				if (record.mValueLength > mConfig.MaxScalarBytes && record.mKind == .Scalar)
				{
					Fail(.ResourceLimitExceeded, scope $"A scalar's value is longer than MaxScalarBytes ({mConfig.MaxScalarBytes})", mStepBase + record.mOffset);
					mFailed = true;
					return .Err(default);
				}
			}
		}
		return Pop();
	}

	[Inline]
	YamlEvent Pop()
	{
		mCurrent = mHead++;
		mEvent = mQueue[mCurrent].mKind;
		return mEvent;
	}

	// The current event's properties, from its record (valid until the next step clears the queue)

	/// The current event's texts and properties from one look at its record (the document's builder).
	[Inline]
	internal void Describe(out StringView value, out StringView anchor, out StringView tag, out YamlScalarStyle style, out bool flag, out int offset)
	{
		let record = ref mQueue[mCurrent];
		value = record.mValueLength < 0 ? default : record.mValueInInput ? StringView(mData + mStepBase + record.mValue, record.mValueLength) :
			StringView(mText, record.mValue, record.mValueLength);
		anchor = record.mAnchorLength >= 0 ? StringView(mText, record.mAnchor, record.mAnchorLength) : default;
		tag = record.mTagLength >= 0 ? StringView(mText, record.mTag, record.mTagLength) : default;
		style = record.mStyle;
		flag = record.mFlag;
		offset = mStepBase + record.mOffset;
	}

	/// The current event's source range (EventRecord.mStart, mEnd).
	internal void Span(out int start, out int end)
	{
		let record = ref mQueue[mCurrent];
		start = mStepBase + record.mStart;
		end = mStepBase + record.mEnd;
	}

	/// Whether there is a current event with a record.
	bool HasCurrent
	{
		[Inline]
		get => mEvent != .None && mCurrent < mQueue.Count;
	}

	internal YamlScalarStyle mScalarStyle => HasCurrent ? mQueue[mCurrent].mStyle : .Plain;

	internal bool mFlag => HasCurrent && mQueue[mCurrent].mFlag;

	internal int mEventOffset => HasCurrent ? mStepBase + mQueue[mCurrent].mOffset : 0;

	internal StringView mValue
	{
		get
		{
			if (!HasCurrent)
				return default;
			let record = ref mQueue[mCurrent];
			if (record.mValueLength < 0)
				return default;
			if (record.mValueInInput)
				return StringView(mData + mStepBase + record.mValue, record.mValueLength);
			return StringView(mText, record.mValue, record.mValueLength);
		}
	}

	internal StringView mAnchor
	{
		get
		{
			if (!HasCurrent)
				return default;
			let record = ref mQueue[mCurrent];
			return record.mAnchorLength >= 0 ? StringView(mText, record.mAnchor, record.mAnchorLength) : default;
		}
	}

	internal StringView mTag
	{
		get
		{
			if (!HasCurrent)
				return default;
			let record = ref mQueue[mCurrent];
			return record.mTagLength >= 0 ? StringView(mText, record.mTag, record.mTagLength) : default;
		}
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
		mPropStart = int.MaxValue;
	}

	[Inline]
	bool HasProperties => mPropAnchorLength >= 0 || mPropTagLength >= 0;

	ref EventRecord AddEvent(YamlEvent kind, int offset)
	{
		ref EventRecord record = ref mQueue.AddDefault();
		record.mKind = kind;
		int32 rel = Rel(offset);
		record.mOffset = rel;
		record.mStart = rel;
		record.mEnd = rel;
		record.mAnchorLength = -1;
		record.mTagLength = -1;
		record.mValueLength = -1;
		return ref record;
	}

	/// A node is queued in the innermost open collection (or as the document's root).
	[Inline]
	void NoteNode()
	{
		if (mCollect && !mOpen.IsEmpty)
		{
			ref uint8 open = ref mOpen.Back;
			open = (open & OpenMapping) != 0 ? open ^ NodePending : open | NodePending;
		}
	}

	/// Queues an event that takes the pending properties (a collection's start, a scalar, an alias).
	ref EventRecord AddNodeEvent(YamlEvent kind, int offset)
	{
		NoteNode();
		ref EventRecord record = ref AddEvent(kind, offset);
		// (No properties: mPropStart is past any offset)
		record.mStart = Rel(Math.Min(mPropStart, offset));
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
		if (mCollect)
			mOpen.Add(kind == .MappingStart ? OpenMapping : 0);
		return .Ok;
	}

	/// A mapping's start inserted before the queued event at `index`: the key just read (in this step)
	/// turned out to start a mapping.
	Result<void, YamlFailure> InsertMappingStart(int index, bool flow, int offset)
	{
		if (mConfig.MaxDepth > 0 && mDepth >= mConfig.MaxDepth)
			return .Err(Fail(.ResourceLimitExceeded, scope $"The nesting depth exceeds MaxDepth ({mConfig.MaxDepth})", offset));
		mDepth++;
		mQueue.AddDefault();
		for (int i = mQueue.Count - 1; i > index; i--)
			mQueue[i] = mQueue[i - 1];
		ref EventRecord record = ref mQueue[index];
		record = default;
		record.mKind = .MappingStart;
		record.mOffset = Rel(offset);
		// (It starts where its first key does, properties included)
		record.mStart = mQueue[index + 1].mStart;
		record.mEnd = record.mOffset;
		record.mFlag = flow;
		record.mAnchorLength = -1;
		record.mTagLength = -1;
		record.mValueLength = -1;
		// (Its key, queued already, counted as the parent's node: the mapping is that node instead)
		if (mCollect)
			mOpen.Add(OpenMapping | NodePending);
		return .Ok;
	}

	/// Whether the node just read (from `keyStart` to mPos, on one line) is an implicit key: blanks,
	/// then `:` as a value indicator (after a JSON-like node in flow context, any `:`), within 1024
	/// characters of its start.
	bool KeyColonFollows(int keyStart, bool flow, bool jsonLike)
	{
		int q = mPos;
		while (Avail(q) && IsBlank(mData[q]))
			q++;
		if (!Avail(q) || mData[q] != ':')
			return false;
		if (!(flow && jsonLike) && !ColonEndsPlain(q + 1, flow))
			return false;
		return q - keyStart <= MaxImplicitKeyChars || Utf8.CountCodePoints(mData, keyStart, q) <= MaxImplicitKeyChars;
	}

	void EmitEnd(YamlEvent kind, int offset)
	{
		mDepth--;
		if (mCollect)
			mOpen.PopBack();
		AddEvent(kind, offset);
	}

	/// The most decoded text mText may hold: a String stops the program past 1 GiB (with room for what
	/// comes in ones and twos: a space for a line break, an escape).
	const int cMaxText = 0x3FFFFFFF - (1 << 20);

	/// The input from `start` to `end` appended to the text being decoded.
	[Inline]
	Result<void, YamlFailure> AppendRun(int start, int end)
	{
		if (mText.Length + (end - start) > cMaxText)
			return .Err(Fail(.ResourceLimitExceeded, "A scalar of more than 1 GiB", start));
		mText.Append(mData + start, end - start);
		return .Ok;
	}

	/// More input is at hand than an event's record holds offsets for (32 bits): each step's is checked
	/// (CheckStep). Asked where the input grows, not for every scalar.
	[Inline]
	void CheckWindow()
	{
		if (mEnd - mStepBase > int32.MaxValue - 16)
			mCheckSteps = true;
	}

	/// A scalar whose value is mText from `valueStart` on.
	void EmitScalar(YamlScalarStyle style, int valueStart, int offset)
	{
		ref EventRecord record = ref AddNodeEvent(.Scalar, offset);
		record.mStyle = style;
		record.mValue = (int32)valueStart;
		record.mValueLength = (int32)(mText.Length - valueStart);
		record.mEnd = Rel(mPos);
	}

	/// A scalar whose value is the input from `start` to `end` as it is.
	void EmitScalarView(YamlScalarStyle style, int start, int end, int offset)
	{
		ref EventRecord record = ref AddNodeEvent(.Scalar, offset);
		record.mStyle = style;
		record.mValueInInput = true;
		record.mValue = Rel(start);
		record.mValueLength = (int32)(end - start);
		// (A quoted view ends before its closing quote)
		record.mEnd = Rel(style == .Plain ? end : end + 1);
	}

	/// An empty node: an empty plain scalar (with the pending properties).
	void EmitEmpty(int offset)
	{
		EmitScalar(.Plain, mText.Length, offset);
		ref EventRecord record = ref mQueue.Back;
		record.mEnd = Math.Max(record.mStart, Rel(offset));
	}

	void EmitDocument(YamlEvent kind, bool explicitMarker, int offset)
	{
		if (mCollect)
		{
			if (kind == .DocumentStart)
				mOpen.Add(0);
			else if (kind == .DocumentEnd && !mOpen.IsEmpty)
				mOpen.PopBack();
		}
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
		// (False for a cursor over memory, which leaves nothing of the rest)
		if (mCursor.Fill(ref mData, ref mBase, ref mEnd, Math.Min(mKeep, mPos), pos, count))
		{
			CheckWindow();
			if (pos + count <= mEnd)
				return true;
		}
		// (Also when some of it came: a character the input's failure cuts is not a wrong one)
		if (mCursor.HasInputError)
		{
			mInputFailed = true;
			mCheckSteps = true;
		}
		return false;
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
		// Outside quoted scalars: no C1 control but NEL (C2 80-9F), no U+FEFF, U+FFFE, U+FFFF (EF BB BF,
		// EF BF BE, EF BF BF); the lead byte rules out the rest
		if (!quoted && (b == 0xC2 || b == 0xEF))
		{
			uint8 b1 = (uint8)mData[pos + 1];
			if (b == 0xC2 ? (b1 < 0xA0 && b1 != 0x85) : ((b1 == 0xBB && (uint8)mData[pos + 2] == 0xBF) || (b1 == 0xBF && (uint8)mData[pos + 2] >= 0xBE)))
				return .Err(InvalidChar(pos, quoted));
		}
		return length;
	}

	YamlFailure InvalidChar(int pos, bool quoted)
	{
		let message = scope String();
		message.Append("The character ");
		AppendCharDescription(message, pos, let length);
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
		while (true)
		{
			while (mPos < mEnd && (YamlChar.sClass[(uint8)mData[mPos]] & YamlChar.Line) == 0)
				mPos++;
			if (!Avail(mPos) || IsBreak(mData[mPos]))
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
		if (mPos == mPeekFrom)
		{
			mPeekFrom = -1;
			mLineStart = mPeekLineStart;
			mPos = mPeekContent;
			mLineIndent = mPeekIndent;
			mLineTab = mPeekTab;
			mContentPos = mPos;
			return true;
		}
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
			while (true)
			{
				while (indentEnd < mEnd && mData[indentEnd] == ' ')
					indentEnd++;
				if (indentEnd < mEnd || !Avail(indentEnd) || mData[indentEnd] != ' ')
					break;
			}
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

	// Collect-errors

	/// After an error: whether the read goes on (CollectErrors; then the reader has recovered). Input,
	/// encoding and resource-limit errors, an error before the stream started, and MaxErrors stop it.
	bool AfterError()
	{
		let kind = mError.mKind;
		bool fatal = mInputFailed || kind == .ResourceLimitExceeded || kind == .IoError || kind == .UnsupportedEncoding ||
			kind == .InvalidEncoding || mStack.IsEmpty || mStack.Back.mState == .StreamStart;
		if (!mConfig.CollectErrors || fatal || (mConfig.MaxErrors > 0 && ++mErrorCount >= mConfig.MaxErrors))
			return false;
		Recover();
		return true;
	}

	/// Resynchronizes after an error: the read goes on after the error's line (always past the line
	/// where the last recovery went on, so recovery terminates), with what cannot go on closed: the flow
	/// collections, the nodes being read; a mapping whose key waits for a value gets an empty one, and so
	/// does a document without a root. Every start event keeps its end.
	void Recover()
	{
		int r = Math.Max(mPos, (int)mError.mOffset);
		if (r <= mLastErrorOffset)
			r = mLastErrorOffset + 1;
		while (Avail(r) && !IsBreak(mData[r]))
			r++;
		mLastErrorOffset = r;
		mPos = r;
		if (mLineStart == mPos)
			mLineStart = mPos - 1;
		mContentPos = -1;
		mPeekFrom = -1;
		ClearProperties();
		mLastJsonLike = false;
		mBracketOpen.Clear();
		mBracketClose.Clear();
		mBracketNext = 0;
		while (!mStack.IsEmpty)
		{
			ref Frame top = ref mStack.Back;
			switch (top.mState)
			{
			case .BlockNode, .BlockKey, .FlowNode, .FlowPairValue, .LineEnd:
				mStack.PopBack();
				continue;
			case .FlowSeqEntry, .FlowMapKey, .FlowMapValue, .FlowPairEnd:
				mStack.PopBack();
				bool mapping = (mOpen.Back & OpenMapping) != 0;
				if (mapping && (mOpen.Back & NodePending) != 0)
					EmitEmpty(mPos);
				EmitEnd(mapping ? .MappingEnd : .SequenceEnd, mPos);
				continue;
			case .BlockMapKey, .BlockMapValue, .BlockMapExplicitValue:
				if ((mOpen.Back & NodePending) != 0)
					EmitEmpty(mPos);
				top.mState = .BlockMapKey;
				top.mFirst = false;
			case .BlockSeqEntry:
				top.mFirst = false;
			case .DocumentEnd:
				if (!mOpen.IsEmpty && (mOpen.Back & NodePending) == 0)
					EmitEmpty(mPos);
			default:
			}
			break;
		}
	}

	/// An error at `offset` that the reader does not record (the document's composition errors), located
	/// as the reader's own are. The offset must be within the current step (streams locate forward).
	internal YamlParseError MakeError(YamlErrorKind kind, StringView message, int offset, int length)
	{
		int line = 0;
		int column = 0;
		// (A stream locates forward only: what lies before the current step, a collection's start at its end,
		// is reported where the read is)
		if (mCursor.Locate(offset, var l, var c) || mCursor.Locate(Math.Max(mStepBase, offset), out l, out c))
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
		AppendCharDescription(message, mPos, let length);
		return Fail(kind, message, mPos, length);
	}

	/// The character at `pos` (which must be available) for an error message, its whole sequence read
	/// first so that a stream describes it as memory does.
	void AppendCharDescription(String message, int pos, out int length)
	{
		AvailN(pos, Math.Max(Utf8.SequenceLength(mData[pos]), 1));
		Hex.AppendCharDescription(message, mData, pos, mEnd, out length);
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
