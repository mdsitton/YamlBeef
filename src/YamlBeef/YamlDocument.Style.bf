using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

[AllowDuplicates]
internal enum YamlSpanFlags : uint16
{
	None = 0,
	/// The node was read: its range is in the source.
	Captured = 1,
	/// Written anew in place of its range (its value, kind, properties or style changed).
	Changed = 2,
	/// Entries were added (written where they go) or removed (their source left out).
	ChildrenChanged = 4,
	/// A node below changed.
	SubtreeChanged = 8,
	/// Read as an empty node (no text of its own: the reader reports it where the next token is).
	Empty = 16,
	/// A keep-chomped block scalar (`|+`): the blank lines after its last line are its own.
	Kept = 32,
	/// A block scalar (`|`, `>`): its last line is text, with no room for a comment.
	Block = 64,
	/// Read as a flow collection, whatever its style is now.
	Flow = 128,
	/// Only its anchor or tag changed: written anew in the place of the ones it had.
	PropertiesChanged = 256,
	/// Its tag did (else the source's is kept as it is written there).
	TagChanged = 512,
	/// A mapping: a key is not what it was.
	KeysChanged = 1024,
	/// Read as a mapping or a sequence.
	Collection = 2048
}

/// A node's source range (PreserveStyle): from its properties to after its last character, and where
/// its token starts (a scalar's quote or first character, a flow collection's bracket).
internal struct YamlNodeSpan
{
	public int32 mStart;
	public int32 mToken;
	public int32 mEnd;
	/// What the node follows, found as it was read: a block sequence item's `-`, an explicit key's `?`, a
	/// mapping value's `:`; -1 when there is none. (Not searched for in the text later, which may end in
	/// one of them: `question: Are you sure ?`.)
	public int32 mIndicator;
	public YamlSpanFlags mFlags;
}

/// A source range left out when writing: a removed entry, or one a duplicate key dropped.
internal struct YamlDeletion
{
	public int32 mStart;
	public int32 mEnd;
	/// The mapping of a dropped entry (0: a removed one).
	public uint32 mParent;
	/// The value of an explicit key before it that has no `:` (0: none), and needs one when the entry after
	/// it starts with `:` (an empty key), which would be its.
	public uint32 mNeedsColon;
	/// What comes before is a block scalar that what comes after could become text of: its entry's column
	/// (-1: it is not), and whether it keeps the blank lines after it (`|+`).
	public int32 mBlockColumn;
	public bool mBlockKeeps;
}

/// PreserveStyle (YamlReadConfig.PreserveStyle): the document keeps its source and each node's range in
/// it. Writing copies the source and splices in what changed: a changed node is written anew in its
/// range (keeping its style when it can), an added entry is written after the entry before it with that
/// entry's indentation, a removed entry's lines are left out with the comments above it. So a document
/// written unchanged is its source byte for byte (JsonBeef's model, docs/architecture.md §5).
extension YamlDocument
{
	/// Each node's range, by ID (null: the document does not preserve its style).
	List<YamlNodeSpan> mSpans ~ delete _;
	/// This document's part of the source (a YamlStream's documents share one).
	internal int mRangeStart;
	internal int mRangeEnd;
	/// Where the read document ended in the source (after `...`): the next one's part starts there.
	internal int mEndBoundary;
	/// Comments set (SetCommentBefore, SetComment), by the entry's first node.
	Dictionary<uint32, String> mCommentsBefore ~ DeleteDictionaryAndValues!(_);
	Dictionary<uint32, String> mCommentsAfter ~ DeleteDictionaryAndValues!(_);
	/// The source ranges of removed entries, left out when writing.
	List<YamlDeletion> mDeletions ~ delete _;
	/// The entries duplicate keys dropped (LastWins, FirstWins): still in the source, and left out once
	/// their mapping's entries or keys change, or a removed key would have another value again.
	List<YamlDeletion> mDropped ~ delete _;
	/// They are left out whatever else changes: an anchor is gone or is another node's, and their aliases
	/// would refer to nothing.
	internal bool mLeaveOutDropped;
	/// Where the last dropped entry of a mapping ends, by the mapping: its source goes on to there.
	Dictionary<uint32, int32> mDroppedEnds ~ delete _;
	/// How far the source is accounted for by the nodes read so far (Capture).
	int mCapturedTo;
	/// A line known to start at mLineFrom and to have no break before mLineTo (LineStartOf): a document of
	/// one line is not searched back for every node.
	int mLineFrom;
	int mLineTo;
	/// The document's `%TAG` directives give `!` or `!!` a prefix of their own: tags are written verbatim.
	bool mOwnHandles;

	/// @brief Whether the document keeps its source: read with YamlReadConfig.PreserveStyle (Write then
	/// gives the source with the edits spliced in).
	public bool PreservesStyle => mSpans != null && mPositionText != null;

	/// Whether the document's part of its stream's source starts with `---` (not after the `...` of the one
	/// before it).
	internal bool StartsWithMarker => mRangeStart + 3 <= mPositionLength && StringView(mPositionText + mRangeStart, 3) == "---" && IsLineStart(mRangeStart);

	/// Starts capturing for a read of `source` with PreserveStyle (or stops for one without: empty).
	void StartCapture(StringView source)
	{
		mDeletions?.Clear();
		mDropped?.Clear();
		mDroppedEnds?.Clear();
		mLeaveOutDropped = false;
		mCapturedTo = 0;
		ClearComments();
		if (source.Ptr == null)
		{
			DeleteAndNullify!(mSpans);
			return;
		}
		// (The text the document keeps is set after the read: SetPositionText. This is the same)
		SetPositionText(source);
		if (mSpans == null)
			mSpans = new .();
		mSpans.Clear();
		mSpans.Add(default);
		mRangeStart = 0;
		mRangeEnd = int.MaxValue;
	}

	/// Records the reader's current event's range for the node just added.
	[Inline]
	void Capture(YamlReader reader, uint32 id)
	{
		reader.Span(let start, let end);
		YamlNodeSpan span;
		span.mStart = (int32)start;
		span.mToken = (int32)mNodes[id].mOffset;
		span.mEnd = (int32)end;
		span.mFlags = .Captured;
		ref YamlNodeRecord record = ref mNodes[id];
		if (record.mFlags.HasFlag(.Flow))
			span.mFlags |= .Flow;
		// What it follows, between the end of what was read before it and its start
		span.mIndicator = -1;
		bool empty = record.mKind == .Scalar && record.mLength == 0 && record.mStyle == .Plain;
		if (!mBuild.mOpen.IsEmpty)
		{
			uint32 parent = mBuild.mOpen.Back;
			char8 indicator = 0;
			if (mNodes[parent].mKind == .Mapping)
				indicator = (mNodes[parent].mCount & 1) == 0 ? '?' : ':';
			else if (!mSpans[parent].mFlags.HasFlag(.Flow))
				indicator = '-';
			if (indicator != 0)
				span.mIndicator = (int32)FindIndicator(indicator, start);
			if (span.mIndicator >= 0)
				mCapturedTo = (int)span.mIndicator + 1;
		}
		if (empty)
			mCapturedTo = Math.Max(mCapturedTo, PropertiesEnd(start, end));
		else if (record.mKind == .Mapping || record.mKind == .Sequence)
		{
			span.mFlags |= .Collection;
			// (A flow pair, `[a: b]`, has no bracket of its own)
			bool bracket = record.mFlags.HasFlag(.Flow) && span.mToken < mPositionLength && (mPositionText[span.mToken] == '{' || mPositionText[span.mToken] == '[');
			mCapturedTo = bracket ? (int)span.mToken + 1 : Math.Max(mCapturedTo, PropertiesEnd(start, span.mToken));
		}
		else
			mCapturedTo = end;
		if (empty)
			span.mFlags |= .Empty;
		if (record.mKind == .Scalar && (record.mStyle == .Literal || record.mStyle == .Folded))
		{
			span.mFlags |= .Block;
			// `+` in the header (its two indicator characters after `|` or `>`)
			for (int p = (int)span.mToken + 1; p < Math.Min((int)span.mToken + 3, mPositionLength); p++)
			{
				if (mPositionText[p] == '+')
					span.mFlags |= .Kept;
			}
		}
		mSpans.Add(span);
	}

	/// The indicator `wanted` between what was read before and `start`: white space, comments and, before a
	/// flow entry, `,` may come first. @return Its position, or -1.
	int FindIndicator(char8 wanted, int start)
	{
		int p = mCapturedTo;
		while (p < start)
		{
			char8 c = mPositionText[p];
			if (c == wanted)
				return p;
			if (c == '#')
			{
				while (p < start && !IsBreakChar(mPositionText[p]))
					p++;
				continue;
			}
			if (IsNodeChar(c) && (c != ',' || wanted == ':'))
				return -1;
			p++;
		}
		return -1;
	}

	/// A collection ended: a flow one at its bracket (the end event's range), a block one where its last
	/// entry does.
	void CaptureEnd(YamlReader reader, uint32 id)
	{
		ref YamlNodeSpan span = ref mSpans[id];
		if (mNodes[id].mFlags.HasFlag(.Flow))
		{
			reader.Span(let start, let end);
			span.mEnd = (int32)end;
			mCapturedTo = end;
		}
		else if (mNodes[id].mLastChild != 0)
			span.mEnd = Math.Max(span.mEnd, mSpans[mNodes[id].mLastChild].mEnd);
	}

	/// The span of `id`, grown to it for a node added since the read.
	ref YamlNodeSpan SpanOf(uint32 id)
	{
		while (mSpans.Count <= id)
			mSpans.Add(default);
		return ref mSpans[id];
	}

	/// Before a read node's children go: its end settled where they end (a block collection's end is
	/// found through them).
	internal void SettleEnd(uint32 id)
	{
		if (IsCaptured(id) && mNodes[id].mFirstChild != 0 && !mSpans[id].mFlags.HasFlag(.Flow))
			mSpans[id].mEnd = (int32)SubtreeEnd(id);
	}

	[Inline]
	bool IsCaptured(uint32 id) => mSpans != null && id < (uint32)mSpans.Count && mSpans[id].mFlags.HasFlag(.Captured);

	/// Marks `id` (and SubtreeChanged up to the root, stopping at the first ancestor already marked).
	internal void MarkChanged(uint32 id, YamlSpanFlags flags)
	{
		if (mSpans == null)
			return;
		SpanOf(id).mFlags |= flags;
		uint32 parent = mNodes[id].mParent;
		// (An alias of it may be a key)
		mLeaveOutDropped |= flags.HasFlag(.Changed) && mNodes[id].mAnchor != 0;
		if (parent != 0 && mNodes[parent].mKind == .Mapping && IsKeyNode(id) && (flags & (.Changed | .PropertiesChanged)) != .None)
			SpanOf(parent).mFlags |= .KeysChanged;
		for (uint32 p = mNodes[id].mParent; p != 0; p = mNodes[p].mParent)
		{
			ref YamlNodeSpan span = ref SpanOf(p);
			if (span.mFlags.HasFlag(.SubtreeChanged))
				break;
			span.mFlags |= .SubtreeChanged;
		}
	}

	/// Marks a change of the anchor or the tag of `id` only: they alone are written anew where the source
	/// has the node, which keeps its text (a collection its comments).
	internal void MarkProperties(uint32 id, bool tag)
	{
		// (An empty node has no text to put them before, a flow pair no place of its own)
		if (!IsCaptured(id) || IsEmptyNode(id) || (mSpans[id].mFlags.HasFlag(.Flow) && mNodes[id].mKind == .Mapping && IsFlowPair(id)))
			MarkChanged(id, .Changed);
		else
			MarkChanged(id, tag ? .PropertiesChanged | .TagChanged : .PropertiesChanged);
	}

	// The source

	[Inline]
	static bool IsBreakChar(char8 c) => c == '\n' || c == '\r';

	/// Whether a line starts at `pos`: at the start of the source, after a line break, and after a byte
	/// order mark there.
	[Inline]
	bool IsLineStart(int pos)
	{
		if (pos <= 0 || IsBreakChar(mPositionText[pos - 1]))
			return true;
		return (uint8)mPositionText[pos - 1] == 0xBF && pos >= 3 && (uint8)mPositionText[pos - 2] == 0xBB && (uint8)mPositionText[pos - 3] == 0xEF &&
			(pos == 3 || IsBreakChar(mPositionText[pos - 4]));
	}

	/// The start of the line holding `pos`.
	int LineStartOf(int pos)
	{
		if (pos >= mLineFrom && pos <= mLineTo)
			return mLineFrom;
		int p = pos;
		while (!IsLineStart(p))
		{
			// (Back into the line found last)
			if (p > mLineFrom && p <= mLineTo)
			{
				p = mLineFrom;
				break;
			}
			p--;
		}
		mLineFrom = p;
		mLineTo = pos;
		return p;
	}

	/// The start of the line before the one that starts at `lineStart` (not the first).
	int PreviousLine(int lineStart)
	{
		int lineBreak = lineStart - 1;
		if (lineBreak > 0 && mPositionText[lineBreak] == '\n' && mPositionText[lineBreak - 1] == '\r')
			lineBreak--;
		return LineStartOf(lineBreak);
	}

	/// The column of `pos` (bytes from its line's start: indentation is spaces).
	int ColumnOf(int pos) => pos - LineStartOf(pos);

	/// Whether only blanks precede `pos` on its line.
	bool StartsLine(int pos)
	{
		int p = pos;
		while (p > 0 && (mPositionText[p - 1] == ' ' || mPositionText[p - 1] == '\t'))
			p--;
		return IsLineStart(p);
	}

	/// After the line holding `pos` ends: past the rest of the line (a comment) and its line break.
	/// `noBreak`: the line is the source's last and has none.
	int LineTail(int pos, out bool noBreak)
	{
		int p = pos;
		while (p < mPositionLength && !IsBreakChar(mPositionText[p]))
			p++;
		// (At the end right after a line break, the last line ended already)
		noBreak = p >= mPositionLength && !(p == pos && p > 0 && IsBreakChar(mPositionText[p - 1]));
		if (p < mPositionLength && mPositionText[p] == '\r')
			p++;
		if (p < mPositionLength && mPositionText[p] == '\n')
			p++;
		return p;
	}

	[Inline]
	static bool IsNodeChar(char8 c) => !(c == ' ' || c == '\t' || IsBreakChar(c));

	/// Where an entry starts, given its first node: a block sequence item's `-`, a mapping entry's `?` or
	/// key.
	[Inline]
	int EntryStart(uint32 first) => mSpans[first].mIndicator >= 0 ? mSpans[first].mIndicator : mSpans[first].mStart;

	/// Where the source of `id` and everything under it ends: a block collection where its last read
	/// child does; an empty node (which has no text: the reader reports it where the next token is)
	/// right after its `:`, its key or its `-`.
	int SubtreeEnd(uint32 id)
	{
		uint32 node = id;
		// (An entry a duplicate key dropped is no child, but its source is the mapping's)
		int least = 0;
		while (true)
		{
			ref YamlNodeRecord record = ref mNodes[node];
			ref YamlNodeSpan span = ref mSpans[node];
			// (What the node was in the source decides: an empty node set to a collection since is empty)
			if ((record.mKind == .Mapping || record.mKind == .Sequence) && !span.mFlags.HasFlag(.Flow) && !IsEmptyNode(node))
			{
				if (mDroppedEnds != null && mDroppedEnds.TryGetValue(node, let dropped))
					least = Math.Max(least, dropped);
				uint32 last = record.mLastChild;
				while (last != 0 && !IsCaptured(last))
					last = mNodes[last].mPrev;
				if (last == 0)
					return Math.Max(span.mEnd, least);
				node = last;
				continue;
			}
			if (!IsEmptyNode(node))
				return Math.Max(span.mFlags.HasFlag(.Kept) ? KeptLinesEnd(span.mEnd) : span.mEnd, least);
			// An empty node with properties (`!!str`, `&a`) ends with them, another right after what it follows
			int end = PropertiesEnd(span.mStart, span.mEnd);
			if (end > span.mStart)
				return Math.Max(end, least);
			if (span.mIndicator >= 0)
				return Math.Max((int)span.mIndicator + 1, least);
			// A value without a `:` ends where its key does
			if (record.mParent != 0 && mNodes[record.mParent].mKind == .Mapping && !IsKeyNode(node))
			{
				node = record.mPrev;
				continue;
			}
			return Math.Max(span.mStart, least);
		}
	}

	/// After the blank lines that follow `pos`'s line (a keep-chomped block scalar's last lines).
	int KeptLinesEnd(int pos)
	{
		int end = pos;
		while (true)
		{
			int next = LineTail(end, let noBreak);
			if (noBreak)
				return end;
			int p = next;
			while (p < mPositionLength && (mPositionText[p] == ' ' || mPositionText[p] == '\t'))
				p++;
			// At the end of the input: a last blank line is the scalar's, the empty end after a line
			// break is not
			if (p >= mPositionLength)
				return p > next ? p : end;
			if (!IsBreakChar(mPositionText[p]))
				return end;
			end = p;
		}
	}

	/// Whether `id` was read as an empty node (an empty plain scalar: no text of its own).
	[Inline]
	bool IsEmptyNode(uint32 id) => mSpans[id].mFlags.HasFlag(.Empty);

	/// Where the entries of the block collection `id` start: its first one was read right after it (what it
	/// has itself, `&a` or a tag, comes before).
	[Inline]
	int EntriesStart(uint32 id) => EntryStart(id + 1);

	/// After the properties (`&a`, `!tag`, `!<uri>`: one of each) from `start`, before `limit`.
	int PropertiesEnd(int start, int limit) => PropertiesEnd(start, limit, ?, ?);

	/// `tagStart`, `tagEnd`: the tag among them (empty when there is none).
	int PropertiesEnd(int start, int limit, out int tagStart, out int tagEnd)
	{
		tagStart = tagEnd = start;
		int p = start;
		int end = start;
		bool anchor = false;
		bool tag = false;
		while (p < limit && ((mPositionText[p] == '&' && !anchor) || (mPositionText[p] == '!' && !tag)))
		{
			int from = p;
			bool isTag = mPositionText[p] == '!';
			if (isTag && p + 1 < limit && mPositionText[p + 1] == '<')
			{
				while (p < limit && mPositionText[p] != '>')
					p++;
				p++;
			}
			else
			{
				while (p < limit && IsNodeChar(mPositionText[p]) && mPositionText[p] != ',' && mPositionText[p] != ']' && mPositionText[p] != '}')
					p++;
			}
			end = Math.Min(p, limit);
			if (isTag)
			{
				tag = true;
				tagStart = from;
				tagEnd = end;
			}
			else
				anchor = true;
			// (The second may be on a line after the first, comments between them)
			while (p < limit && !IsNodeChar(mPositionText[p]))
				p++;
			while (p < limit && mPositionText[p] == '#')
			{
				while (p < limit && !IsBreakChar(mPositionText[p]))
					p++;
				while (p < limit && !IsNodeChar(mPositionText[p]))
					p++;
			}
		}
		return end;
	}

	/// Where comments above the entry of `owner` can start: `# lines` of a block or quoted scalar right
	/// before it are text. That is the last node read before it with text of its own, whether it is still
	/// there or not.
	int CommentFloor(uint32 owner)
	{
		uint32 node = owner - 1;
		while (node != 0 && IsEmptyNode(node))
		{
			// (Its `-`, `?` or `:` is no comment)
			if (mSpans[node].mIndicator >= 0)
				return LineTail(mSpans[node].mIndicator, ?);
			node--;
		}
		if (node == 0 || node == mNodes[owner].mParent)
			return mRangeStart;
		// (A block collection of empty nodes alone: they have no text to be taken for a comment)
		if ((mSpans[node].mFlags & (.Collection | .Flow)) == .Collection)
			return LineTail(mSpans[node].mStart, ?);
		int end = mSpans[node].mEnd;
		return LineTail(mSpans[node].mFlags.HasFlag(.Kept) ? KeptLinesEnd(end) : end, ?);
	}

	/// The own-line comments right above line `lineStart` (no blank line between), at the entry's
	/// column or deeper, after `floor` (CommentFloor): they go with the entry.
	int OwnedCommentsStart(int lineStart, int column, int floor)
	{
		int start = lineStart;
		while (start > Math.Max(mRangeStart, floor))
		{
			int previous = PreviousLine(start);
			int p = previous;
			while (p < start && (mPositionText[p] == ' ' || mPositionText[p] == '\t'))
				p++;
			if (p >= start || mPositionText[p] != '#' || p - previous < column)
				break;
			start = previous;
		}
		return start;
	}

	// Comments

	void ClearComments()
	{
		for (let edits in Dictionary<uint32, String>[](mCommentsBefore, mCommentsAfter))
		{
			if (edits == null)
				continue;
			for (let text in edits.Values)
				delete text;
			edits.Clear();
		}
	}

	/// The node whose entry `id` is in owns its comments: a mapping entry's key, a sequence item.
	internal uint32 CommentOwner(uint32 id)
	{
		uint32 parent = mNodes[id].mParent;
		if (parent != 0 && mNodes[parent].mKind == .Mapping && !IsKeyNode(id))
			return mNodes[id].mPrev;
		return id;
	}

	/// The last node of the entry `owner` starts (a mapping entry's value).
	uint32 EntryLast(uint32 owner)
	{
		uint32 parent = mNodes[owner].mParent;
		return parent != 0 && mNodes[parent].mKind == .Mapping ? mNodes[owner].mNext : owner;
	}

	/// The innermost entry that ends where the entry `owner` does: they share the comment after it.
	uint32 LastEntryIn(uint32 owner)
	{
		uint32 entry = owner;
		while (true)
		{
			uint32 last = EntryLast(entry);
			if (!IsCaptured(last) || mSpans[last].mFlags.HasFlag(.Changed))
				return entry;
			// (An explicit key without a `:` ends the entry itself)
			if (last != entry && IsEmptyNode(last) && mSpans[last].mIndicator < 0)
				last = entry;
			ref YamlNodeRecord record = ref mNodes[last];
			if ((record.mKind != .Mapping && record.mKind != .Sequence) || (mSpans[last].mFlags & (.Flow | .Changed)) != .None || record.mLastChild == 0)
				return entry;
			entry = CommentOwner(record.mLastChild);
		}
	}

	/// The own-line comments above the read entry `owner` (CommentBefore): their range, or false.
	bool CommentBeforeRange(uint32 owner, out int start, out int end, out int column)
	{
		start = end = column = 0;
		uint32 parent = mNodes[owner].mParent;
		if (parent == 0 || !IsCaptured(owner) || !IsCaptured(parent) || mSpans[parent].mFlags.HasFlag(.Flow))
			return false;
		int entry = EntryStart(owner);
		if (!StartsLine(entry))
			return false;
		int floor = CommentFloor(owner);
		bool first = CapturedEntry(parent, mNodes[owner].mPrev, false) == 0;
		int parentStart = mSpans[parent].mStart;
		if (first && parentStart != entry)
			floor = Math.Max(floor, LineStartOf(parentStart));
		column = ColumnOf(entry);
		end = LineStartOf(entry);
		start = OwnedCommentsStart(end, column, floor);
		if (first && start == end && mNodes[parent].mParent == 0 && parentStart != entry && EntriesStart(parent) == entry && StartsLine(parentStart) && PreviousLine(end) == LineStartOf(parentStart))
		{
			// The root's anchor or tag is between them and its first entry
			end = LineStartOf(parentStart);
			start = OwnedCommentsStart(end, column, mRangeStart);
		}
		return true;
	}

	/// The comment after the read entry `owner` on its last line, or on the line of the block scalar it ends
	/// in (Comment): from the blanks before its `#` to the line's end, or from the line's end when there is
	/// none.
	bool CommentAfterRange(uint32 owner, out int start, out int end, out bool found)
	{
		start = end = 0;
		found = false;
		uint32 parent = mNodes[owner].mParent;
		if (parent == 0 || !IsCaptured(owner) || !IsCaptured(parent) || mSpans[parent].mFlags.HasFlag(.Flow))
			return false;
		uint32 last = EntryLast(owner);
		if (!IsCaptured(last))
			return false;
		// (After a block scalar's last line there is no room for one: its header has it, `|- # note`)
		int from = EndsInBlock(last, let scalar) ? mSpans[scalar].mToken : SubtreeEnd(last);
		int p = from;
		while (p < mPositionLength && !IsBreakChar(mPositionText[p]))
		{
			if (mPositionText[p] == '#' && p > 0 && (mPositionText[p - 1] == ' ' || mPositionText[p - 1] == '\t'))
			{
				found = true;
				break;
			}
			p++;
		}
		end = p;
		while (end < mPositionLength && !IsBreakChar(mPositionText[end]))
			end++;
		start = found ? p : end;
		while (start > from && (mPositionText[start - 1] == ' ' || mPositionText[start - 1] == '\t'))
			start--;
		return true;
	}

	/// Whether the source of the read subtree at `id` ends in a block scalar that is written as it was: what
	/// follows its last line on a line of its own could become text of it. `scalar`: which.
	bool EndsInBlock(uint32 id, out uint32 scalar)
	{
		uint32 node = id;
		while (true)
		{
			scalar = node;
			ref YamlNodeSpan span = ref mSpans[node];
			if (span.mFlags.HasFlag(.Changed))
				return false;
			if (span.mFlags.HasFlag(.Block))
				return true;
			ref YamlNodeRecord record = ref mNodes[node];
			if (span.mFlags.HasFlag(.Empty) && span.mIndicator < 0 && record.mFlags.HasFlag(.Value) && SubtreeEnd(node) == SubtreeEnd(record.mPrev))
			{
				// (The value of an explicit key without a `:`: the key ends the entry)
				node = record.mPrev;
				continue;
			}
			if ((record.mKind != .Mapping && record.mKind != .Sequence) || span.mFlags.HasFlag(.Flow))
				return false;
			uint32 last = record.mLastChild;
			while (last != 0 && !IsCaptured(last))
				last = mNodes[last].mPrev;
			if (last == 0)
				return false;
			node = last;
		}
	}

	/// Appends each comment line of the source range (the text after `#` and one space), `\n` between.
	void AppendCommentLines(int start, int end, String output)
	{
		int p = start;
		bool first = true;
		while (p < end)
		{
			int lineEnd = p;
			while (lineEnd < end && !IsBreakChar(mPositionText[lineEnd]))
				lineEnd++;
			int hash = p;
			while (hash < lineEnd && mPositionText[hash] != '#')
				hash++;
			if (hash < lineEnd)
			{
				if (!first)
					output.Append('\n');
				first = false;
				int text = hash + 1;
				if (text < lineEnd && mPositionText[text] == ' ')
					text++;
				output.Append(mPositionText + text, lineEnd - text);
			}
			p = LineTail(lineEnd, ?);
			if (p <= lineEnd)
				break;
		}
	}

	/// The entry's comments: set ones, else the source's.
	internal bool GetComment(uint32 id, bool before, String output)
	{
		if (mSpans == null)
			return false;
		uint32 owner = CommentOwner(id);
		if (!before)
			owner = LastEntryIn(owner);
		let edits = before ? mCommentsBefore : mCommentsAfter;
		if (edits != null && edits.TryGetValue(owner, let text))
		{
			output.Append(text);
			return !text.IsEmpty;
		}
		int length = output.Length;
		if (before)
		{
			if (CommentBeforeRange(owner, let start, let end, ?))
				AppendCommentLines(start, end, output);
		}
		else if (CommentAfterRange(owner, let start, let end, let found))
		{
			if (found)
				AppendCommentLines(start, end, output);
			else if (!EndsInBlock(EntryLast(owner), let last) && mSpans[last].mFlags.HasFlag(.Block) && HeaderComment(last, let header, let headerEnd))
			{
				// (A block scalar's, kept when it is written anew)
				AppendCommentLines(header, headerEnd, output);
			}
		}
		return output.Length > length;
	}

	/// Whether the node is inside one that is written anew (as a whole: its comments go).
	bool IsInChanged(uint32 id)
	{
		for (uint32 p = mNodes[id].mParent; p != 0; p = mNodes[p].mParent)
		{
			if (!IsCaptured(p) || mSpans[p].mFlags.HasFlag(.Changed))
				return true;
		}
		return false;
	}

	/// Whether the entry `owner` is written with comments: in a block collection that is not written anew,
	/// and not above one on its parent's line (`- a: 1`).
	bool HasCommentPlace(uint32 owner, bool before)
	{
		uint32 parent = mNodes[owner].mParent;
		if (parent == 0 || !IsCaptured(parent) || mSpans[parent].mFlags.HasFlag(.Flow) || IsInChanged(owner))
			return false;
		if (!before)
			return !IsCaptured(owner) || CommentAfterRange(owner, ?, ?, ?);
		if (IsCaptured(owner))
			return CommentBeforeRange(owner, ?, ?, ?) && !MovesUp(owner);
		// (A new entry before the first one read is where that was)
		uint32 next = CapturedEntry(parent, owner, true);
		return CapturedEntry(parent, owner, false) != 0 || (next != 0 && StartsLine(EntryStart(next)) && !MovesUp(next));
	}

	/// Sets the entry's comment (empty removes it): written in place of the source's. @return Whether there
	/// is a place for it.
	internal bool SetComment(uint32 id, bool before, StringView text)
	{
		if (mSpans == null)
			return false;
		uint32 owner = CommentOwner(id);
		if (!before)
			owner = LastEntryIn(owner);
		if (!HasCommentPlace(owner, before))
			return false;
		Dictionary<uint32, String> edits;
		if (before)
			edits = mCommentsBefore ?? (mCommentsBefore = new .());
		else
			edits = mCommentsAfter ?? (mCommentsAfter = new .());
		if (edits.TryGetValue(owner, let existing))
			existing.Set(text);
		else
			edits[owner] = new String(text);
		MarkChanged(mNodes[owner].mParent, .SubtreeChanged);
		return true;
	}

	/// `# line` for each line of `text`, each after `indent` spaces but the first (written where the
	/// line's indentation is already), each ending its line.
	static void AppendCommentText(StringView text, int indent, String output, bool firstIndented)
	{
		bool first = true;
		for (let line in text.Split('\n'))
		{
			if (!first || firstIndented)
				output.Append(' ', indent);
			first = false;
			output.Append('#');
			if (!line.IsEmpty)
			{
				output.Append(' ');
				output.Append(line);
			}
			output.Append('\n');
		}
	}

	/// The splices of the comments set on read entries.
	void CommentSplices(List<Splice> splices, String texts)
	{
		if (mCommentsBefore != null)
		{
			for (let (owner, text) in mCommentsBefore)
			{
				if (!mNodes[owner].IsRemoved && !IsInChanged(owner) && CommentBeforeRange(owner, var start, var end, let column))
				{
					int textStart = texts.Length;
					// (New entries before the first one are written with it: Insert)
					bool inserted = mNodes[owner].mPrev != 0 && CapturedEntry(mNodes[owner].mParent, mNodes[owner].mPrev, false) == 0;
					bool up = MovesUp(owner);
					if (up)
					{
						// (`- # about b`: on the line of the entry it takes the place of)
						start = MovedUpStart(owner);
						end = EntryStart(owner);
					}
					if (!text.IsEmpty && !inserted)
					{
						AppendCommentText(text, column, texts, !up);
						if (up)
							texts.Append(' ', column);
					}
					// (After entries added after the one before it, which come before what is written of this one)
					AddSplice(splices, start, end, texts, textStart, -1);
				}
			}
		}
		if (mCommentsAfter != null)
		{
			for (let (owner, text) in mCommentsAfter)
			{
				if (!mNodes[owner].IsRemoved && !IsInChanged(owner) && CommentAfterRange(owner, let start, let end, ?))
				{
					// (Written with the value of an explicit key that had none: Replace)
					uint32 last = EntryLast(owner);
					if (last != owner && mSpans[last].mFlags.HasFlag(.Changed) && mSpans[last].mIndicator < 0)
						continue;
					int textStart = texts.Length;
					if (!text.IsEmpty)
					{
						texts.Append(" # ");
						texts.Append(text);
					}
					// (At the line's end: after a value written there, before an entry added after it)
					AddSplice(splices, start, end, texts, textStart, 500);
				}
			}
		}
	}

	// Removal

	/// Records the source an entry leaves behind when removed (`first` to `last`: a sequence item, or a
	/// mapping's key and value); a collection left without read entries is written anew instead.
	internal void RemoveSource(uint32 parent, uint32 first, uint32 last)
	{
		if (mSpans == null || !IsCaptured(first) || !IsCaptured(parent))
			return;
		// The parent's end while its entries are all there (a block collection ends where its last does)
		SettleEnd(parent);
		if (!EntryRange(parent, first, last, let deletion))
		{
			MarkChanged(parent, .Changed);
			return;
		}
		if (mDeletions == null)
			mDeletions = new .();
		mDeletions.Add(deletion);
		MarkChanged(parent, .ChildrenChanged);
		if (mSpans[parent].mFlags.HasFlag(.Flow))
		{
			// (Without a `,` next to it, a plain `---` that starts a line is a document marker)
			AvoidMarker(CapturedEntry(parent, mNodes[last].mNext, true));
			uint32 previous = CapturedEntry(parent, mNodes[first].mPrev, false);
			AvoidMarker(previous);
			if (previous != 0)
				AvoidMarker(EntryLast(previous));
		}
	}

	/// Has a plain scalar that starts as a document marker (`---`, `...`) written anew: quoted.
	void AvoidMarker(uint32 id)
	{
		if (id == 0 || mNodes[id].mKind != .Scalar || mNodes[id].mStyle != .Plain)
			return;
		StringView text = mNodes[id].Text;
		if (text.StartsWith("---") || text.StartsWith("..."))
			MarkChanged(id, .Changed);
	}

	/// While the document is read: an entry of the mapping `parent` that a duplicate key drops. Its source
	/// stays until the mapping's entries change.
	void DropSource(uint32 parent, uint32 first, uint32 last)
	{
		if (!EntryRange(parent, first, last, var deletion))
			return;
		deletion.mParent = parent;
		if (mDropped == null)
			mDropped = new .();
		mDropped.Add(deletion);
		if (mNodes[last].mNext == 0 && !mSpans[parent].mFlags.HasFlag(.Flow))
		{
			// The last one so far: the mapping's source ends with it
			if (mDroppedEnds == null)
				mDroppedEnds = new .();
			mDroppedEnds[parent] = (int32)SubtreeEnd(last);
		}
	}

	/// Where the source of the block entry `owner` starts when it moves up to its collection's start: at the
	/// first of the comments right before it (blank lines may be between), else at the entry.
	int MovedUpStart(uint32 owner)
	{
		int start = EntryStart(owner);
		int floor = CommentFloor(owner);
		for (int line = LineStartOf(start); line > floor;)
		{
			line = PreviousLine(line);
			int p = line;
			while (mPositionText[p] == ' ' || mPositionText[p] == '\t')
				p++;
			if (mPositionText[p] == '#')
				start = p;
			else if (IsNodeChar(mPositionText[p]))
				break;
		}
		return start;
	}

	/// Whether the read entry `owner`, on a line of its own in the source, moves up to the line of its
	/// collection's parent, the entries before it being gone (`- a: 1`, `b: 2` without its `a`).
	bool MovesUp(uint32 owner)
	{
		uint32 parent = mNodes[owner].mParent;
		return CapturedEntry(parent, mNodes[owner].mPrev, false) == 0 && EntriesStart(parent) != EntryStart(owner) && !StartsLine(EntriesStart(parent));
	}

	/// The source an entry of the read collection `parent` leaves behind when it goes (`first` to `last`: a
	/// sequence item, or a mapping's key and value). @return False when no other read entry is left: the
	/// collection is written anew then.
	bool EntryRange(uint32 parent, uint32 first, uint32 last, out YamlDeletion range)
	{
		range = default;
		range.mBlockColumn = -1;
		uint32 next = CapturedEntry(parent, mNodes[last].mNext, true);
		uint32 previous = CapturedEntry(parent, mNodes[first].mPrev, false);
		if (next == 0 && previous == 0)
			return false;
		uint32 previousLast = previous != 0 ? EntryLast(previous) : 0;
		int start;
		int end;
		if (mSpans[parent].mFlags.HasFlag(.Flow))
		{
			// With the comma after it, or the last one with the comma before it
			start = next != 0 ? EntryStart(first) : SubtreeEnd(previousLast);
			end = next != 0 ? EntryStart(next) : SubtreeEnd(last);
		}
		else if (previous == 0 && !StartsLine(EntriesStart(parent)))
		{
			// The first entry left of a collection on its parent's line (`- a: 1`): the next one moves up to
			// where the collection starts (entries before this one are gone already), with the comments and
			// blank lines before it when there are comments (`- # about b`)
			start = EntriesStart(parent);
			end = MovedUpStart(next);
		}
		else
		{
			// Its lines, with the comments above it
			int entry = EntryStart(first);
			int floor = CommentFloor(first);
			if (previous == 0)
				floor = Math.Max(floor, LineStartOf(mSpans[parent].mStart));
			start = OwnedCommentsStart(LineStartOf(entry), ColumnOf(entry), floor);
			end = LineTail(SubtreeEnd(last), ?);
			if (previousLast != previous && previousLast != 0 && mSpans[previousLast].mIndicator < 0)
				range.mNeedsColon = previousLast;
			// (Blank lines and deeper comments after it would be the text of a block scalar before it)
			if (previous != 0 && EndsInBlock(previousLast, let scalar))
			{
				range.mBlockColumn = (int32)ColumnOf(entry);
				range.mBlockKeeps = mSpans[scalar].mFlags.HasFlag(.Kept);
			}
		}
		range.mStart = (int32)start;
		range.mEnd = (int32)end;
		return true;
	}

	/// The first read entry from `id` on (forward) or back (an entry's first node: a mapping's key), or 0.
	uint32 CapturedEntry(uint32 parent, uint32 id, bool forward)
	{
		bool mapping = mNodes[parent].mKind == .Mapping;
		uint32 node = id;
		// Back from a value: to its key
		if (!forward && mapping && node != 0 && !IsKeyNode(node))
			node = mNodes[node].mPrev;
		while (node != 0)
		{
			if (IsCaptured(node))
				return node;
			node = forward ? mNodes[node].mNext : mNodes[node].mPrev;
			if (mapping && node != 0)
				node = forward ? mNodes[node].mNext : mNodes[node].mPrev;
		}
		return 0;
	}

	/// Whether `id`, a mapping's child, is a key.
	[Inline]
	internal bool IsKeyNode(uint32 id) => !mNodes[id].mFlags.HasFlag(.Value);

	// Writing

	struct Splice
	{
		public int mStart;
		public int mEnd;
		public int mText;
		public int mLength;
		/// At one position, lower first (a key's text before a value written after it with its `:`).
		public int mRank;
		/// A deletion: what comes before it (YamlDeletion).
		public int32 mBlockColumn;
		public bool mBlockKeeps;
	}

	/// A block scalar in what is written, with something after it that could become text of it: where its
	/// header (`|-`) and its last line end, its entry's column, the line breaks its value ends in.
	struct BlockEnd
	{
		/// -1: nothing to write to (a scalar of the source before a removed entry; mEnd starts a line).
		public int mHeader;
		public int mEnd;
		public int mColumn;
		public int mBreaks;
	}

	/// The block scalars that end what WriteFragment wrote, by position in its texts.
	List<BlockEnd> mBlockEnds ~ delete _;

	/// The source with the edits spliced in.
	internal Result<void, YamlParseError> WritePreserving(String output)
	{
		if (mBlockEnds == null)
			mBlockEnds = new .();
		mBlockEnds.Clear();
		// What is left out: removed entries, and those a duplicate key dropped once their mapping's entries
		// changed
		let deletions = scope List<Splice>();
		if (mDeletions != null)
		{
			for (let deletion in mDeletions)
				AddDeletion(deletion, deletions);
		}
		if (mDropped != null)
		{
			for (let dropped in mDropped)
			{
				if (!mNodes[dropped.mParent].IsRemoved && (mLeaveOutDropped || (mSpans[dropped.mParent].mFlags & (.ChildrenChanged | .KeysChanged)) != .None))
					AddDeletion(dropped, deletions);
			}
		}
		let splices = scope List<Splice>();
		let texts = scope String();
		if (mRoot != 0)
		{
			let pending = scope List<uint32>();
			pending.Add(mRoot);
			while (!pending.IsEmpty)
			{
				uint32 id = pending.PopBack();
				if (!IsCaptured(id))
					continue;
				YamlSpanFlags flags = mSpans[id].mFlags;
				if (flags.HasFlag(.Changed))
				{
					Try!(Replace(id, splices, texts));
					continue;
				}
				if (flags.HasFlag(.ChildrenChanged))
				{
					// (A single-pair mapping in a flow sequence, `[a: b]`, holds one entry: written as `{...}`)
					bool pair = mNodes[id].mKind == .Mapping && mNodes[id].mFlags.HasFlag(.Flow) && IsFlowPair(id);
					if (!HasCapturedChild(id) || pair)
					{
						Try!(Replace(id, splices, texts));
						continue;
					}
					Try!(Insert(id, splices, texts));
				}
				if (flags.HasFlag(.PropertiesChanged))
					Try!(ReplaceProperties(id, splices, texts));
				if (flags.HasFlag(.SubtreeChanged) || flags.HasFlag(.ChildrenChanged))
				{
					for (uint32 child = mNodes[id].mFirstChild; child != 0; child = mNodes[child].mNext)
						pending.Add(child);
				}
			}
		}
		CommentSplices(splices, texts);
		SortSplices(splices);
		if (!deletions.IsEmpty)
		{
			SortSplices(deletions);
			// (One inside a node written anew since is in its range already. Both in source order; the ranges written anew do not overlap)
			int at = 0;
			int replacedTo = 0;
			int edits = splices.Count;
			for (let deletion in deletions)
			{
				while (at < edits && splices[at].mStart < deletion.mEnd)
				{
					if (splices[at].mStart < splices[at].mEnd)
						replacedTo = Math.Max(replacedTo, splices[at].mEnd);
					at++;
				}
				if (replacedTo <= deletion.mStart)
					splices.Add(deletion);
			}
			SortSplices(splices);
		}
		int written = output.Length;
		let ends = scope List<BlockEnd>();
		int end = Math.Min(mRangeEnd, mPositionLength);
		int pos = mRangeStart;
		for (let splice in splices)
		{
			int start = Math.Max(splice.mStart, pos);
			if (splice.mEnd < pos || (splice.mEnd == pos && splice.mStart < pos))
				continue;
			output.Append(mPositionText + pos, start - pos);
			if (splice.mBlockColumn >= 0)
				ends.Add(.() { mHeader = -1, mEnd = output.Length, mColumn = splice.mBlockColumn, mBreaks = splice.mBlockKeeps ? 2 : 1 });
			if (splice.mLength > 0)
			{
				// (mBlockEnds is in the order of the texts)
				int index = 0;
				int high = mBlockEnds.Count;
				while (index < high)
				{
					int middle = (index + high) / 2;
					if (mBlockEnds[middle].mEnd <= splice.mText)
						index = middle + 1;
					else
						high = middle;
				}
				for (; index < mBlockEnds.Count && mBlockEnds[index].mEnd <= splice.mText + splice.mLength; index++)
				{
					var block = mBlockEnds[index];
					if (block.mHeader < splice.mText)
						continue;
					block.mHeader += output.Length - splice.mText;
					block.mEnd += output.Length - splice.mText;
					ends.Add(block);
				}
				output.Append(texts.Ptr + splice.mText, splice.mLength);
			}
			pos = Math.Max(pos, splice.mEnd);
		}
		output.Append(mPositionText + pos, end - pos);
		if (!ends.IsEmpty)
			SettleBlockEnds(output, written, ends);
		return .Ok;
	}

	/// In source order; at one position the insertions before what is left out.
	static void SortSplices(List<Splice> splices)
	{
		splices.Sort(scope (a, b) =>
			{
				if (a.mStart != b.mStart)
					return a.mStart <=> b.mStart;
				if (a.mEnd - a.mStart != b.mEnd - b.mStart)
					return (a.mEnd - a.mStart) <=> (b.mEnd - b.mStart);
				return a.mRank <=> b.mRank;
			});
	}

	void AddDeletion(YamlDeletion deletion, List<Splice> splices)
	{
		if (deletion.mNeedsColon != 0 && !mNodes[deletion.mNeedsColon].IsRemoved)
		{
			int p = deletion.mEnd;
			while (p < mPositionLength && (mPositionText[p] == '#' || !IsNodeChar(mPositionText[p])))
				p = mPositionText[p] == '#' ? LineTail(p, ?) : p + 1;
			if (p < mPositionLength && mPositionText[p] == ':')
				MarkChanged(deletion.mNeedsColon, .Changed);
		}
		Splice splice = default;
		splice.mStart = deletion.mStart;
		splice.mEnd = deletion.mEnd;
		splice.mBlockColumn = deletion.mBlockColumn;
		splice.mBlockKeeps = deletion.mBlockKeeps;
		splices.Add(splice);
	}

	/// What follows a block scalar in the output from `start` on, made something that is not its text: a
	/// comment on its last line goes to its header's (`k: | # note`), blank lines after it lose their
	/// spaces, and go after one that keeps them (`|+`: its value has them all), and comments below it are
	/// indented as its entry is. `ends`: in order.
	void SettleBlockEnds(String output, int start, List<BlockEnd> ends)
	{
		// (Appended, or a document of megabytes would be on the stack)
		let source = scope String();
		source.Append(StringView(output, start));
		StringView text = source;
		output.Length = start;
		int copied = 0;
		for (let block in ends)
		{
			int p = block.mEnd - start;
			if (p < copied)
				continue;
			if (block.mHeader >= 0)
			{
				// The rest of its last line
				int lineEnd = p;
				while (lineEnd < text.Length && !IsBreakChar(text[lineEnd]))
					lineEnd++;
				StringView rest = text.Substring(p, lineEnd - p);
				rest.Trim();
				int header = block.mHeader - start;
				output.Append(text.Substring(copied, header - copied));
				if (!rest.IsEmpty)
					output..Append(' ')..Append(rest);
				output.Append(text.Substring(header, p - header));
				copied = lineEnd;
				if (lineEnd == text.Length)
				{
					// (Its last line needs its break: a value that ends in one has it)
					if (block.mBreaks > 0)
						output.Append('\n');
					continue;
				}
				p = AfterBreak(text, lineEnd);
			}
			output.Append(text.Substring(copied, p - copied));
			copied = p;
			while (copied < text.Length)
			{
				int content = copied;
				while (content < text.Length && (text[content] == ' ' || text[content] == '\t'))
					content++;
				if (content < text.Length && IsBreakChar(text[content]))
				{
					int next = AfterBreak(text, content);
					if (block.mBreaks <= 1)
						output.Append(text.Substring(content, next - content));
					copied = next;
					continue;
				}
				if (content == text.Length)
					copied = content;
				else if (text[content] == '#' && content - copied > block.mColumn)
				{
					// (A comment indented less than the text ends the scalar: what follows is safe)
					output.Append(' ', Math.Max(block.mColumn, 0));
					copied = content;
				}
				break;
			}
		}
		output.Append(text.Substring(copied));
	}

	static int AfterBreak(StringView text, int pos)
	{
		int p = pos;
		if (p < text.Length && text[p] == '\r')
			p++;
		if (p < text.Length && text[p] == '\n')
			p++;
		return p;
	}

	/// Whether the flow mapping `id` is a single pair in a flow sequence (`[a: b]`, `[{x: y}: z]`): it
	/// starts where its first key does, not at a `{` of its own.
	bool IsFlowPair(uint32 id)
	{
		int token = mSpans[id].mToken;
		if (mPositionText[token] != '{')
			return true;
		uint32 first = CapturedEntry(id, mNodes[id].mFirstChild, true);
		return first != 0 && mSpans[first].mStart <= token;
	}

	bool HasCapturedChild(uint32 id)
	{
		for (uint32 child = mNodes[id].mFirstChild; child != 0; child = mNodes[child].mNext)
		{
			if (IsCaptured(child))
				return true;
		}
		return false;
	}

	void AddSplice(List<Splice> splices, int start, int end, String texts, int textStart, int rank = 0)
	{
		Splice splice;
		splice.mStart = start;
		splice.mEnd = end;
		splice.mText = textStart;
		splice.mLength = texts.Length - textStart;
		splice.mRank = rank;
		splice.mBlockColumn = -1;
		splice.mBlockKeeps = false;
		splices.Add(splice);
	}

	/// Whether the source before `pos` lets a node start right there: a blank, the line's start, `[` or `{`.
	bool SeparatedBefore(int pos)
	{
		if (IsLineStart(pos))
			return true;
		char8 c = mPositionText[pos - 1];
		return c == ' ' || c == '\t' || c == '[' || c == '{';
	}

	/// Where a changed node of a block collection is written, `start` its place in the source and
	/// `indicator` what it follows. Usually there; when it is on a later line, or after a tab (which cannot
	/// separate a nested block collection), right after the indicator, the separator anew; but on its
	/// line when there are comments between them (indented to `column` when it is not, or by a tab).
	/// @return Whether it starts a line.
	bool AfterIndicator(int indicator, int column, ref int start, ref bool needSpace, String texts)
	{
		bool anew = start == indicator + 1;
		bool comment = false;
		bool tab = false;
		int p = indicator + 1;
		while (p < start)
		{
			char8 c = mPositionText[p];
			if (c == '#')
			{
				comment = true;
				while (p < start && !IsBreakChar(mPositionText[p]))
					p++;
				continue;
			}
			tab = c == '\t' || (tab && !IsBreakChar(c));
			anew |= c == '\t' || IsBreakChar(c);
			p++;
		}
		if (comment)
		{
			needSpace = false;
			// (A sequence can be at the column of its mapping's keys, nothing else can)
			if (tab || ColumnOf(start) < column - 1)
			{
				start = LineStartOf(start);
				texts.Append(' ', column);
			}
			return true;
		}
		if (anew)
		{
			start = indicator + 1;
			needSpace = true;
		}
		return false;
	}

	/// The comment on the line of the read block scalar `id`'s header, from the blanks before its `#`.
	bool HeaderComment(uint32 id, out int start, out int end)
	{
		start = mSpans[id].mToken;
		while (start < mPositionLength && IsNodeChar(mPositionText[start]))
			start++;
		end = start;
		while (end < mPositionLength && !IsBreakChar(mPositionText[end]))
			end++;
		int p = start;
		while (p < end && !IsNodeChar(mPositionText[p]))
			p++;
		return p < end && mPositionText[p] == '#';
	}

	/// Whether an entry that `id` ends has a comment set after it.
	bool HasSetComment(uint32 id)
	{
		if (mCommentsAfter == null || mCommentsAfter.IsEmpty)
			return false;
		uint32 node = id;
		while (node != 0)
		{
			if (mCommentsAfter.ContainsKey(CommentOwner(node)))
				return true;
			if (mNodes[node].mNext != 0)
				return false;
			node = mNodes[node].mParent;
		}
		return false;
	}

	/// Writes `id` anew in its range, in the context its parent gives.
	Result<void, YamlParseError> Replace(uint32 id, List<Splice> splices, String texts)
	{
		ref YamlNodeSpan span = ref mSpans[id];
		uint32 parent = mNodes[id].mParent;
		int start = span.mStart;
		bool empty = span.mStart == span.mEnd || IsEmptyNode(id);
		int end = SubtreeEnd(id);
		int rank = 0;
		int spaceAt = -1;
		if (empty)
			start = Math.Min(start, end);
		int textStart = texts.Length;
		if (parent == 0)
		{
			int lineStart = LineStartOf(start);
			if (empty && start == end)
			{
				// (An empty root is where the source ends, which may be after a comment: `--- # c`)
				for (int p = lineStart; p < start; p++)
				{
					if (mPositionText[p] != '#')
						continue;
					if (StringView(mPositionText + lineStart, p - lineStart).StartsWith("---"))
						start = end = lineStart + 3;
					else
						texts.Append('\n');
					break;
				}
			}
			// A root after tab indentation starts its line anew (a tab cannot indent block content)
			bool tab = false;
			bool blank = true;
			for (int p = lineStart; p < start; p++)
			{
				tab |= mPositionText[p] == '\t';
				blank &= mPositionText[p] == ' ' || mPositionText[p] == '\t';
			}
			if (tab && blank)
				start = lineStart;
			// (An empty root without `---` needs some text, or the document would vanish)
			if (texts.Length > textStart)
				Try!(WriteFragment(id, texts, 0, false, false, -1, 0, 0, 2, false, false, false, !mExplicitStart));
			else
				Try!(WriteFragment(id, texts, ColumnOf(start), !StartsLine(start), !SeparatedBefore(start), -1, 0, 0, 2, false, false, false, !mExplicitStart));
		}
		else if (mSpans[parent].mFlags.HasFlag(.Flow))
		{
			bool mapping = mNodes[parent].mKind == .Mapping;
			bool key = mapping && IsKeyNode(id);
			if (mapping && !key && span.mIndicator < 0)
			{
				// A key without its `:` (`{a, b: c}`): the value comes with one (after a space when the
				// key is empty after its `?`, or `?:` would be text)
				start = end = SubtreeEnd(mNodes[id].mPrev);
				if ((start > 0 && mPositionText[start - 1] == '?') || NameEnds(mNodes[id].mPrev))
					texts.Append(' ');
				texts.Append(": ");
				rank = 1;
			}
			bool needSpace = !SeparatedBefore(start) && texts.Length == textStart;
			if (key)
				Try!(WriteKeyFragment(id, texts, ColumnOf(start), needSpace, end, out spaceAt));
			else
				Try!(WriteFragment(id, texts, ColumnOf(start), true, needSpace, 0, 0, 0, 2, false, true, false, !mapping));
		}
		else if (mNodes[parent].mKind == .Mapping)
		{
			if (IsKeyNode(id))
			{
				bool needSpace = !SeparatedBefore(start);
				if (span.mIndicator >= 0)
					AfterIndicator(span.mIndicator, ColumnOf(span.mIndicator) + 2, ref start, ref needSpace, texts);
				int column = ColumnOf(start) + (texts.Length - textStart);
				Try!(WriteKeyFragment(id, texts, column, needSpace, end, out spaceAt));
				if (span.mIndicator < 0 && texts.Length == textStart)
				{
					// Empty, without properties: its `:` is the entry's start then, which would be that of an
					// explicit key before it that has none
					while (end < mPositionLength && (mPositionText[end] == ' ' || mPositionText[end] == '\t'))
						end++;
					uint32 previous = mNodes[id].mPrev;
					if (previous != 0 && IsCaptured(previous) && mSpans[previous].mIndicator < 0)
						MarkChanged(previous, .Changed);
				}
				else if (span.mIndicator < 0 && texts.Length - textStart > YamlWriter.cMaxImplicitKey)
				{
					// Too long for an implicit key: `? key` and the `:` on a line of its own
					texts.Insert(textStart, "? ");
					texts.Append('\n');
					texts.Append(' ', column);
				}
			}
			else
			{
				uint32 key = mNodes[id].mPrev;
				int keyColumn = ColumnOf(EntryStart(key));
				bool needSpace = !SeparatedBefore(start);
				if (span.mIndicator < 0)
				{
					// An explicit key with no `: ` line: one after the key's lines, before entries added after it
					start = end = LineTail(SubtreeEnd(key), let noBreak);
					rank = InsertRank(parent, noBreak) - 1;
					if (noBreak)
					{
						EndBlockLine(key);
						texts.Append('\n');
					}
					texts.Append(' ', keyColumn);
					texts.Append(':');
					Try!(WriteFragment(id, texts, keyColumn + 1, true, true, keyColumn, keyColumn + 2, keyColumn, keyColumn + 2, false, false, false, false));
					if (mCommentsAfter != null && mCommentsAfter.TryGetValue(key, let after) && !after.IsEmpty)
					{
						texts.Append(" # ");
						texts.Append(after);
					}
					if (!noBreak)
						texts.Append('\n');
					AddSplice(splices, start, end, texts, textStart, rank);
					return .Ok;
				}
				bool ownLine = AfterIndicator(span.mIndicator, keyColumn + 2, ref start, ref needSpace, texts);
				int column = ColumnOf(start) + (texts.Length - textStart);
				Try!(WriteFragment(id, texts, column, !ownLine, needSpace, keyColumn, keyColumn + 2, keyColumn, keyColumn + 2, false, false, false, false));
			}
		}
		else
		{
			int dash = span.mIndicator;
			int dashColumn = dash >= 0 ? ColumnOf(dash) : Math.Max(ColumnOf(start) - 2, 0);
			bool needSpace = !SeparatedBefore(start);
			bool ownLine = dash >= 0 && AfterIndicator(dash, dashColumn + 2, ref start, ref needSpace, texts);
			int column = ColumnOf(start) + (texts.Length - textStart);
			Try!(WriteFragment(id, texts, column, !ownLine, needSpace, dashColumn, dashColumn + 2, dashColumn + 2, dashColumn + 2, true, false, false, false));
		}
		// (A block scalar's comment is on its first line)
		if (span.mFlags.HasFlag(.Block) && HeaderComment(id, let header, let headerEnd) && !HasSetComment(id))
			texts.Append(mPositionText + header, headerEnd - header);
		// A value written from a new line drops the blanks before it
		if (texts.Length > textStart && texts[textStart] == '\n')
		{
			while (start > 0 && (mPositionText[start - 1] == ' ' || mPositionText[start - 1] == '\t'))
				start--;
		}
		// An empty node right before other text (a root before `...`): the text goes on its own line
		if (empty && texts.Length > textStart && end < mPositionLength && !IsBreakChar(mPositionText[end]) && mPositionText[end] != ' ' &&
			mPositionText[end] != '\t' && mPositionText[end] != ',' && mPositionText[end] != ']' && mPositionText[end] != '}' && mPositionText[end] != '#' &&
			mPositionText[end] != ':')
			texts.Append('\n');
		AddSplice(splices, start, end, texts, textStart, rank);
		if (spaceAt >= 0)
		{
			int space = texts.Length;
			texts.Append(' ');
			AddSplice(splices, spaceAt, spaceAt, texts, space, -1);
		}
		return .Ok;
	}

	/// A key, on one line, in the place of one that ends at `end`. When the value follows its `:` with no
	/// space (`{"a":1}`), which only a JSON-like key allows, a string is quoted, and after another key
	/// the `:` needs one written at `spaceAt` (else -1).
	Result<void, YamlParseError> WriteKeyFragment(uint32 id, String texts, int column, bool needSpace, int end, out int spaceAt)
	{
		spaceAt = -1;
		ref YamlNodeRecord record = ref mNodes[id];
		YamlScalarStyle style = record.mStyle;
		int colon = mSpans[record.mNext].mIndicator;
		bool adjacent = colon >= 0 && colon + 1 < mPositionLength && IsNodeChar(mPositionText[colon + 1]);
		if (adjacent && record.mKind == .Scalar && style == .Plain && Resolution(id).mType == .String)
			record.mStyle = .DoubleQuoted;
		int textStart = texts.Length;
		// (In a flow mapping an empty key without a `:` is nothing)
		bool text = colon < 0 && mSpans[record.mParent].mFlags.HasFlag(.Flow);
		let result = WriteFragment(id, texts, column, true, needSpace, 0, 0, 0, 2, false, true, true, text);
		record.mStyle = style;
		Try!(result);
		// (The name of an alias, of an empty key's anchor or of its tag would go on with the `:`)
		if (colon == end && NameEnds(id))
			texts.Append(' ');
		if (adjacent && !mSpans[record.mNext].mFlags.HasFlag(.Changed))
		{
			int first = textStart + (needSpace ? 1 : 0);
			bool quoted = first < texts.Length && (texts[first] == '"' || texts[first] == '\'' || texts[first] == '[' || texts[first] == '{');
			if (!quoted)
				spaceAt = colon + 1;
		}
		return .Ok;
	}

	/// The rank of the entries written after those of the collection `id` read before them: at the start of
	/// the next line (or before the next entry), before what is written there, or, `atEnd` (the source's
	/// last line, without a break), after its edits. Deeper collections' first: they end the entry before.
	int InsertRank(uint32 id, bool atEnd)
	{
		int depth = 0;
		for (uint32 p = mNodes[id].mParent; p != 0; p = mNodes[p].mParent)
			depth++;
		return (atEnd ? 1000000 : -2) - 2 * depth;
	}

	/// Something goes after the source's last line, which has no break and which `id` ends: when that is a
	/// block scalar's, its value has no line break either, and one after it needs `|-`.
	void EndBlockLine(uint32 id)
	{
		if (EndsInBlock(id, let scalar) && !mNodes[scalar].Text.EndsWith('\n'))
			MarkChanged(scalar, .Changed);
	}

	/// Whether `id` as written ends in a name that a `:` right after it would be part of: an alias, or an
	/// empty node with an anchor or a tag.
	bool NameEnds(uint32 id)
	{
		ref YamlNodeRecord record = ref mNodes[id];
		return record.mKind == .Alias || (record.mKind == .Scalar && record.mLength == 0 && record.mStyle == .Plain && (record.mAnchor | record.mTag) != 0);
	}

	/// The anchor and tag of `id`, which are all that changed, in the place of those it had; new ones right
	/// before a scalar or a flow collection, on the line of its indicator for a block collection (`a: &x`),
	/// or on one of their own before it (a root, `- &x` and its entries below).
	Result<void, YamlParseError> ReplaceProperties(uint32 id, List<Splice> splices, String texts)
	{
		ref YamlNodeSpan span = ref mSpans[id];
		ref YamlNodeRecord record = ref mNodes[id];
		bool block = (record.mKind == .Mapping || record.mKind == .Sequence) && !span.mFlags.HasFlag(.Flow);
		int start = span.mStart;
		// (A block collection's first node may have some itself)
		int end = PropertiesEnd(start, block ? EntriesStart(id) : (int)span.mToken, let tagStart, let tagEnd);
		int textStart = texts.Length;
		StringView anchor = record.mAnchor != 0 ? mNames[record.mAnchor] : default;
		let writer = scope YamlWriter(texts);
		writer.mVerbatimTags = mOwnHandles;
		if (tagEnd > tagStart && !span.mFlags.HasFlag(.TagChanged))
		{
			writer.Properties(anchor, default);
			if (texts.Length > textStart)
				texts.Append(' ');
			texts.Append(mPositionText + tagStart, tagEnd - tagStart);
		}
		else
			writer.Properties(anchor, record.mTag != 0 ? mNames[record.mTag] : default);
		Try!(writer.Finish());
		if (end > start)
		{
			if (texts.Length == textStart)
			{
				// None left: with the blanks after them, or with their line when there is nothing else on it
				int blanks = end;
				while (end < mPositionLength && (mPositionText[end] == ' ' || mPositionText[end] == '\t'))
					end++;
				// (A comment after them needs one)
				if (end < mPositionLength && mPositionText[end] == '#' && start > 0 && IsNodeChar(mPositionText[start - 1]))
					end = blanks;
				bool lineEnds = end >= mPositionLength || IsBreakChar(mPositionText[end]);
				if (lineEnds && StartsLine(start))
				{
					start = LineStartOf(start);
					end = LineTail(end, ?);
				}
				else if (lineEnds)
				{
					while (start > 0 && (mPositionText[start - 1] == ' ' || mPositionText[start - 1] == '\t'))
						start--;
				}
				else if (IsLineStart(start) && end + 3 <= mPositionLength)
				{
					// (`&a --- b` without the anchor would start a document)
					StringView mark = .(mPositionText + end, 3);
					if (mark == "---" || mark == "...")
						return Replace(id, splices, texts);
				}
			}
			AddSplice(splices, start, end, texts, textStart);
			return .Ok;
		}
		if (texts.Length == textStart)
			return .Ok;
		if (!block)
		{
			// (`{a:[b]}`: only a quote or a bracket can follow the `:` right away)
			if (span.mIndicator >= 0 && start == span.mIndicator + 1)
				texts.Insert(textStart, " ");
			texts.Append(' ');
			AddSplice(splices, start, start, texts, textStart);
			return .Ok;
		}
		if (span.mIndicator >= 0 && StartsLine(start))
		{
			texts.Insert(textStart, " ");
			AddSplice(splices, span.mIndicator + 1, span.mIndicator + 1, texts, textStart);
			return .Ok;
		}
		// (The root's first entries may be gone, with their lines)
		int at = start;
		if (record.mParent == 0 && (mLeaveOutDropped || (span.mFlags & (.ChildrenChanged | .KeysChanged)) != .None))
			at = EntryStart(CapturedEntry(id, record.mFirstChild, true));
		texts.Append('\n');
		texts.Append(' ', ColumnOf(at));
		// (Before all that is written at its first entry)
		AddSplice(splices, at, at, texts, textStart, -1000000);
		return .Ok;
	}

	/// The entries added to the read collection `id`: each run written after the read entry before it
	/// (or before the first read one) with that entry's layout.
	Result<void, YamlParseError> Insert(uint32 id, List<Splice> splices, String texts)
	{
		bool mapping = mNodes[id].mKind == .Mapping;
		bool flow = mSpans[id].mFlags.HasFlag(.Flow);
		uint32 previous = 0;
		uint32 node = mNodes[id].mFirstChild;
		while (node != 0)
		{
			uint32 last = mapping ? mNodes[node].mNext : node;
			if (IsCaptured(node))
			{
				previous = node;
				node = mNodes[last].mNext;
				continue;
			}
			// A run of new entries, up to the next read one
			uint32 runStart = node;
			uint32 next = 0;
			while (node != 0)
			{
				if (IsCaptured(node))
				{
					next = node;
					break;
				}
				uint32 entryLast = mapping ? mNodes[node].mNext : node;
				node = mNodes[entryLast].mNext;
			}
			uint32 reference = previous != 0 ? previous : next;
			int textStart = texts.Length;
			int at;
			int rank;
			if (flow)
			{
				rank = InsertRank(id, previous != 0);
				if (previous != 0)
				{
					uint32 previousLast = mapping ? mNodes[previous].mNext : previous;
					at = SubtreeEnd(previousLast);
					// (After a lone `?`, a space first: `?,` would be text)
					if (at > 0 && mPositionText[at - 1] == '?')
						texts.Append(' ');
					for (uint32 e = runStart; e != next; e = mNodes[mapping ? mNodes[e].mNext : e].mNext)
					{
						texts.Append(", ");
						Try!(WriteFlowEntry(e, mapping, texts));
					}
				}
				else
				{
					at = EntryStart(next);
					for (uint32 e = runStart; e != next; e = mNodes[mapping ? mNodes[e].mNext : e].mNext)
					{
						Try!(WriteFlowEntry(e, mapping, texts));
						texts.Append(", ");
					}
				}
			}
			else
			{
				int entry = EntryStart(reference);
				int column = ColumnOf(entry);
				if (previous != 0)
				{
					uint32 previousLast = mapping ? mNodes[previous].mNext : previous;
					at = LineTail(SubtreeEnd(previousLast), let noBreak);
					rank = InsertRank(id, noBreak);
					if (noBreak)
					{
						EndBlockLine(previousLast);
						texts.Append('\n');
					}
					for (uint32 e = runStart; e != next; e = mNodes[mapping ? mNodes[e].mNext : e].mNext)
					{
						texts.Append(' ', column);
						Try!(WriteNewEntry(e, mapping, column, texts));
						texts.Append('\n');
					}
				}
				else
				{
					at = entry;
					rank = InsertRank(id, false);
					for (uint32 e = runStart; e != next; e = mNodes[mapping ? mNodes[e].mNext : e].mNext)
					{
						Try!(WriteNewEntry(e, mapping, column, texts));
						texts.Append('\n');
						texts.Append(' ', column);
					}
					// (The comment set above the entry they are before stays with it: CommentSplices)
					if (mCommentsBefore != null && mCommentsBefore.TryGetValue(next, let before) && !before.IsEmpty && StartsLine(entry))
					{
						AppendCommentText(before, column, texts, false);
						texts.Append(' ', column);
					}
				}
			}
			AddSplice(splices, at, at, texts, textStart, rank);
		}
		return .Ok;
	}

	/// A new block entry with the comments set on it: the ones before it on their own lines, the one after
	/// it at the end of its last line.
	Result<void, YamlParseError> WriteNewEntry(uint32 first, bool mapping, int column, String texts)
	{
		if (mCommentsBefore != null && mCommentsBefore.TryGetValue(first, let before) && !before.IsEmpty)
		{
			AppendCommentText(before, column, texts, false);
			texts.Append(' ', column);
		}
		Try!(WriteBlockEntry(first, mapping, column, texts));
		if (mCommentsAfter != null && mCommentsAfter.TryGetValue(first, let after) && !after.IsEmpty)
		{
			texts.Append(" # ");
			texts.Append(after);
		}
		return .Ok;
	}

	/// A new block entry at `column` (its line's indentation written): `- item` or `key: value`.
	Result<void, YamlParseError> WriteBlockEntry(uint32 first, bool mapping, int column, String texts)
	{
		if (!mapping)
		{
			texts.Append('-');
			return WriteFragment(first, texts, column + 1, true, true, column, column + 2, column + 2, column + 2, true, false, false, false);
		}
		uint32 value = mNodes[first].mNext;
		YamlNodeKind keyKind = mNodes[first].mKind;
		if (keyKind == .Mapping || keyKind == .Sequence)
		{
			// `? key` then `: value`
			texts.Append('?');
			Try!(WriteFragment(first, texts, column + 1, true, true, column, column + 2, column + 2, column + 2, true, false, false, false));
			texts.Append('\n');
			texts.Append(' ', column);
			texts.Append(':');
			return WriteFragment(value, texts, column + 1, true, true, column, column + 2, column + 2, column + 2, true, false, false, false);
		}
		int keyStart = texts.Length;
		Try!(WriteFragment(first, texts, column, false, false, 0, 0, 0, 2, false, true, true, false));
		if (texts.Length - keyStart > YamlWriter.cMaxImplicitKey)
		{
			// Too long for an implicit key
			texts.Insert(keyStart, "? ");
			texts.Append('\n');
			texts.Append(' ', column);
			keyStart = texts.Length;
		}
		else if (NameEnds(first))
			texts.Append(' ');
		texts.Append(':');
		int valueColumn = column + (texts.Length - keyStart);
		return WriteFragment(value, texts, valueColumn, true, true, column, column + 2, column, column + 2, false, false, false, false);
	}

	/// A new flow entry: `item` or `key: value`.
	Result<void, YamlParseError> WriteFlowEntry(uint32 first, bool mapping, String texts)
	{
		if (!mapping)
			return WriteFragment(first, texts, 0, true, false, 0, 0, 0, 2, false, true, false, true);
		YamlNodeKind keyKind = mNodes[first].mKind;
		if (keyKind == .Mapping || keyKind == .Sequence)
			texts.Append("? ");
		Try!(WriteFragment(first, texts, 0, true, false, 0, 0, 0, 2, false, true, true, false));
		texts.Append((keyKind != .Scalar || NameEnds(first)) ? " :" : ":");
		return WriteFragment(mNodes[first].mNext, texts, 0, true, true, 0, 0, 0, 2, false, true, false, false);
	}

	/// `id`'s subtree written into `texts` as a fragment (YamlWriter.StartFragment's parameters; `key`: a
	/// mapping key, which stays on one line), without a final line break (the source has its own).
	Result<void, YamlParseError> WriteFragment(uint32 id, String texts, int column, bool lineHasContent, bool needSpace, int n,
		int mappingIndent, int sequenceIndent, int scalarIndent, bool compact, bool flow, bool key, bool flowItem)
	{
		int textStart = texts.Length;
		let writer = scope YamlWriter(texts);
		writer.mVerbatimTags = mOwnHandles;
		// A key is written as in a flow collection: on one line, never a block scalar
		writer.StartFragment(column, lineHasContent, needSpace, n, mappingIndent, sequenceIndent, scalarIndent, compact, flow || key, flowItem);
		WriteNode(writer, id, true);
		writer.EndFragment();
		Try!(writer.Finish());
		if (texts.Length > textStart && texts.EndsWith('\n'))
			texts.RemoveFromEnd(1);
		if (writer.mBlockHeaderEnd >= 0 && mBlockEnds != null)
			mBlockEnds.Add(.() { mHeader = writer.mBlockHeaderEnd, mEnd = texts.Length, mColumn = writer.mBlockParent, mBreaks = writer.mBlockBreaks });
		return .Ok;
	}
}
