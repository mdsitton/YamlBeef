using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

[AllowDuplicates]
internal enum YamlSpanFlags : uint8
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
	Block = 64
}

/// A node's source range (PreserveStyle): from its properties to after its last character, and where
/// its token starts (a scalar's quote or first character, a flow collection's bracket).
internal struct YamlNodeSpan
{
	public int32 mStart;
	public int32 mToken;
	public int32 mEnd;
	public YamlSpanFlags mFlags;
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
	List<(int32 start, int32 end)> mDeletions ~ delete _;

	/// @brief Whether the document keeps its source: read with YamlReadConfig.PreserveStyle (Write then
	/// gives the source with the edits spliced in).
	public bool PreservesStyle => mSpans != null && mPositionText != null;

	/// Starts capturing for a read with PreserveStyle (or stops for one without).
	void StartCapture(bool preserve)
	{
		mDeletions?.Clear();
		ClearComments();
		if (!preserve)
		{
			DeleteAndNullify!(mSpans);
			return;
		}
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
		if (record.mKind == .Scalar && record.mLength == 0 && record.mStyle == .Plain)
			span.mFlags |= .Empty;
		if (record.mKind == .Scalar && (record.mStyle == .Literal || record.mStyle == .Folded))
			span.mFlags |= .Block;
		if (record.mKind == .Scalar && (record.mStyle == .Literal || record.mStyle == .Folded) && record.mLength > 0 && record.mText[record.mLength - 1] == '\n')
		{
			// `+` in the header (its two indicator characters after `|` or `>`)
			int p = (int)span.mToken + 1;
			for (int i < 2)
			{
				if (p < end && reader.InputText.Ptr != null && reader.InputText[p] == '+')
					span.mFlags |= .Kept;
				p++;
			}
		}
		mSpans.Add(span);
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
		if (IsCaptured(id) && mNodes[id].mFirstChild != 0 && !mNodes[id].mFlags.HasFlag(.Flow))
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
		for (uint32 p = mNodes[id].mParent; p != 0; p = mNodes[p].mParent)
		{
			ref YamlNodeSpan span = ref SpanOf(p);
			if (span.mFlags.HasFlag(.SubtreeChanged))
				break;
			span.mFlags |= .SubtreeChanged;
		}
	}

	// The source

	StringView Source => StringView(mPositionText, mPositionLength);

	[Inline]
	static bool IsBreakChar(char8 c) => c == '\n' || c == '\r';

	/// The start of the line holding `pos`.
	int LineStartOf(int pos)
	{
		int p = pos;
		while (p > 0 && !IsBreakChar(mPositionText[p - 1]))
			p--;
		return p;
	}

	/// The column of `pos` (bytes from its line's start: indentation is spaces).
	int ColumnOf(int pos) => pos - LineStartOf(pos);

	/// Whether only blanks precede `pos` on its line.
	bool StartsLine(int pos)
	{
		int p = pos;
		while (p > 0 && (mPositionText[p - 1] == ' ' || mPositionText[p - 1] == '\t'))
			p--;
		return p == 0 || IsBreakChar(mPositionText[p - 1]);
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

	/// The indicator (`-` or `?`) a block entry's node follows, or -1: blanks and line breaks back from
	/// the node's start.
	int IndicatorBefore(int pos)
	{
		int p = pos;
		while (p > 0)
		{
			char8 c = mPositionText[p - 1];
			if (c == ' ' || c == '\t')
			{
				p--;
				continue;
			}
			if (!IsBreakChar(c))
				break;
			// Back over a line break: the line before without its comment (`- # empty`)
			p--;
			int lineStart = LineStartOf(p);
			for (int h = lineStart; h < p; h++)
			{
				if (mPositionText[h] == '#' && (h == lineStart || mPositionText[h - 1] == ' ' || mPositionText[h - 1] == '\t'))
				{
					p = h;
					break;
				}
			}
		}
		if (p > 0 && (mPositionText[p - 1] == '-' || mPositionText[p - 1] == '?') && (p - 1 == 0 || !IsNodeChar(mPositionText[p - 2])))
			return p - 1;
		return -1;
	}

	[Inline]
	static bool IsNodeChar(char8 c) => !(c == ' ' || c == '\t' || IsBreakChar(c));

	/// Where a block entry starts: a sequence entry's `-`, a mapping entry's `?` or key.
	int EntryStart(uint32 parent, uint32 first)
	{
		int start = mSpans[first].mStart;
		int indicator = IndicatorBefore(start);
		if (mNodes[parent].mKind == .Sequence)
			return indicator >= 0 ? indicator : start;
		// A `?` before a mapping that starts at its first key (`? earth: blue`) is the outer entry's
		if (indicator < 0 || mPositionText[indicator] != '?' || (CapturedEntry(parent, mNodes[parent].mFirstChild, true) == first && mSpans[parent].mStart == start))
			return start;
		return indicator;
	}

	/// Where the source of `id` and everything under it ends: a block collection where its last read
	/// child does; an empty node (which has no text: the reader reports it where the next token is)
	/// right after its `:`, its key or its `-`.
	int SubtreeEnd(uint32 id)
	{
		uint32 node = id;
		while (true)
		{
			ref YamlNodeRecord record = ref mNodes[node];
			// (What the node was in the source decides: an empty node set to a collection since is empty)
			if ((record.mKind == .Mapping || record.mKind == .Sequence) && !record.mFlags.HasFlag(.Flow) && !IsEmptyNode(node))
			{
				uint32 last = record.mLastChild;
				while (last != 0 && !IsCaptured(last))
					last = mNodes[last].mPrev;
				if (last == 0)
					return mSpans[node].mEnd;
				node = last;
				continue;
			}
			ref YamlNodeSpan span = ref mSpans[node];
			uint32 parent = record.mParent;
			if (!IsEmptyNode(node))
				return span.mFlags.HasFlag(.Kept) ? KeptLinesEnd(span.mEnd) : span.mEnd;
			// An empty node with properties (`!!str`, `&a`) ends with them
			if (span.mStart < span.mEnd)
			{
				int properties = PropertiesEnd(span.mStart, span.mEnd);
				if (properties > span.mStart)
					return properties;
			}
			if (parent == 0)
				return span.mStart;
			if (mNodes[parent].mKind == .Mapping)
			{
				if (IsKeyNode(node))
				{
					// After its `?`, or where its `:` is
					int indicator = IndicatorBefore(span.mStart);
					return indicator >= 0 && mPositionText[indicator] == '?' ? indicator + 1 : span.mStart;
				}
				uint32 key = record.mPrev;
				int colon = ColonBefore(key, span.mStart);
				if (colon >= 0)
					return colon + 1;
				node = key;
				continue;
			}
			if (mNodes[parent].mFlags.HasFlag(.Flow))
				return span.mStart;
			int dash = IndicatorBefore(span.mStart);
			return dash >= 0 ? dash + 1 : span.mEnd;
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

	/// After the properties (`&a`, `!tag`, `!<uri>`) from `start`, before `limit`.
	int PropertiesEnd(int start, int limit)
	{
		int p = start;
		int end = start;
		while (p < limit && (mPositionText[p] == '&' || mPositionText[p] == '!'))
		{
			if (mPositionText[p] == '!' && p + 1 < limit && mPositionText[p + 1] == '<')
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
			while (p < limit && (mPositionText[p] == ' ' || mPositionText[p] == '\t'))
				p++;
		}
		return end;
	}

	/// The own-line comments right above line `lineStart` (no blank line between), at the entry's
	/// column or deeper, after `floor` (where the entry before ends: a block scalar's `# lines` are
	/// text): they go with the entry.
	int OwnedCommentsStart(int lineStart, int column, int floor)
	{
		int start = lineStart;
		while (start > Math.Max(mRangeStart, floor))
		{
			int previous = LineStartOf(start - 1);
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

	/// The own-line comments above the read entry `owner` (CommentBefore): their range, or false.
	bool CommentBeforeRange(uint32 owner, out int start, out int end, out int column)
	{
		start = end = column = 0;
		uint32 parent = mNodes[owner].mParent;
		if (parent == 0 || !IsCaptured(owner) || mNodes[parent].mFlags.HasFlag(.Flow))
			return false;
		int entry = EntryStart(parent, owner);
		if (!StartsLine(entry))
			return false;
		uint32 previous = CapturedEntry(parent, mNodes[owner].mPrev, false);
		int floor = previous != 0 ? LineTail(SubtreeEnd(EntryLast(previous)), ?) : LineStartOf(mSpans[parent].mStart);
		if (previous == 0 && mSpans[parent].mStart == mSpans[owner].mStart)
			floor = mRangeStart;
		column = ColumnOf(entry);
		end = LineStartOf(entry);
		start = OwnedCommentsStart(end, column, floor);
		return true;
	}

	/// The comment after the read entry `owner` on its last line (Comment): from the blanks before its
	/// `#` to the line's end, or from the line's end when there is none.
	bool CommentAfterRange(uint32 owner, out int start, out int end, out bool found)
	{
		start = end = 0;
		found = false;
		uint32 parent = mNodes[owner].mParent;
		if (parent == 0 || !IsCaptured(owner) || mNodes[parent].mFlags.HasFlag(.Flow))
			return false;
		uint32 last = EntryLast(owner);
		if (!IsCaptured(last) || EndsInText(last))
			return false;
		int p = SubtreeEnd(last);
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
		while (start > 0 && (mPositionText[start - 1] == ' ' || mPositionText[start - 1] == '\t'))
			start--;
		return true;
	}

	/// Whether the subtree at `id` ends with text that a comment after it would join: a block scalar in
	/// the source, or a scalar now that may be written as one (several lines).
	internal bool EndsInText(uint32 id)
	{
		uint32 node = id;
		while (true)
		{
			ref YamlNodeRecord record = ref mNodes[node];
			if (record.mKind == .Scalar)
				return (IsCaptured(node) && mSpans[node].mFlags.HasFlag(.Block)) || record.Text.Contains('\n');
			if ((record.mKind != .Mapping && record.mKind != .Sequence) || record.mFlags.HasFlag(.Flow) || record.mLastChild == 0)
				return false;
			node = record.mLastChild;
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
		else if (CommentAfterRange(owner, let start, let end, let found) && found)
			AppendCommentLines(start, end, output);
		return output.Length > length;
	}

	/// Sets the entry's comment (empty removes it): written in place of the source's.
	internal void SetComment(uint32 id, bool before, StringView text)
	{
		if (mSpans == null)
			return;
		uint32 owner = CommentOwner(id);
		Dictionary<uint32, String> edits;
		if (before)
			edits = mCommentsBefore ?? (mCommentsBefore = new .());
		else
			edits = mCommentsAfter ?? (mCommentsAfter = new .());
		if (edits.TryGetValue(owner, let existing))
			existing.Set(text);
		else
			edits[owner] = new String(text);
		MarkChanged(mNodes[owner].mParent != 0 ? mNodes[owner].mParent : owner, .SubtreeChanged);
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
				if (!mNodes[owner].IsRemoved && CommentBeforeRange(owner, let start, let end, let column))
				{
					int textStart = texts.Length;
					if (!text.IsEmpty)
						AppendCommentText(text, column, texts, true);
					AddSplice(splices, start, end, texts, textStart, -2000);
				}
			}
		}
		if (mCommentsAfter != null)
		{
			for (let (owner, text) in mCommentsAfter)
			{
				if (!mNodes[owner].IsRemoved && CommentAfterRange(owner, let start, let end, ?))
				{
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
		uint32 next = CapturedEntry(parent, mNodes[last].mNext, true);
		uint32 previous = CapturedEntry(parent, mNodes[first].mPrev, false);
		if (next == 0 && previous == 0)
		{
			MarkChanged(parent, .Changed);
			return;
		}
		int start;
		int end;
		if (mNodes[parent].mFlags.HasFlag(.Flow))
		{
			// With the comma after it, or the last one with the comma before it
			if (next != 0)
			{
				start = EntryStart(parent, first);
				end = EntryStart(parent, next);
			}
			else
			{
				uint32 previousLast = mNodes[parent].mKind == .Mapping ? mNodes[previous].mNext : previous;
				start = SubtreeEnd(previousLast);
				end = SubtreeEnd(last);
			}
		}
		else
		{
			int entry = EntryStart(parent, first);
			if (StartsLine(entry))
			{
				// Its lines, with the comments above it
				int floor = 0;
				if (previous != 0)
					floor = LineTail(SubtreeEnd(mNodes[parent].mKind == .Mapping ? mNodes[previous].mNext : previous), ?);
				else
					floor = LineStartOf(mSpans[parent].mStart);
				start = OwnedCommentsStart(LineStartOf(entry), ColumnOf(entry), floor);
				end = LineTail(SubtreeEnd(last), ?);
			}
			else if (next != 0)
			{
				// The first entry on its parent's line (`- a: 1`): the next one moves up
				start = entry;
				end = EntryStart(parent, next);
			}
			else
			{
				MarkChanged(parent, .Changed);
				return;
			}
		}
		if (mDeletions == null)
			mDeletions = new .();
		mDeletions.Add(((int32)start, (int32)end));
		MarkChanged(parent, .ChildrenChanged);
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

	/// Whether `id` is a mapping's key (an even child).
	internal bool IsKeyNode(uint32 id)
	{
		int index = 0;
		for (uint32 p = mNodes[id].mPrev; p != 0; p = mNodes[p].mPrev)
			index++;
		return (index & 1) == 0;
	}

	// Writing

	struct Splice
	{
		public int mStart;
		public int mEnd;
		public int mText;
		public int mLength;
		/// At one position, lower first (a key's text before a value written after it with its `:`).
		public int mRank;
	}

	/// The source with the edits spliced in.
	internal Result<void, YamlParseError> WritePreserving(String output)
	{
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
				if (flags.HasFlag(.SubtreeChanged) || flags.HasFlag(.ChildrenChanged))
				{
					for (uint32 child = mNodes[id].mFirstChild; child != 0; child = mNodes[child].mNext)
						pending.Add(child);
				}
			}
		}
		int replaced = splices.Count;
		CommentSplices(splices, texts);
		if (mDeletions != null)
		{
			// A removal inside a node written anew since is in its range already
			for (let deletion in mDeletions)
			{
				bool covered = false;
				for (int i < replaced)
				{
					let splice = splices[i];
					if (splice.mStart < splice.mEnd && deletion.start < splice.mEnd && splice.mStart < deletion.end)
						covered = true;
				}
				if (!covered)
					splices.Add(.() { mStart = deletion.start, mEnd = deletion.end, mText = 0, mLength = 0 });
			}
		}
		// In source order; at one position the insertions before what is left out
		splices.Sort(scope (a, b) =>
			{
				if (a.mStart != b.mStart)
					return a.mStart <=> b.mStart;
				if (a.mEnd - a.mStart != b.mEnd - b.mStart)
					return (a.mEnd - a.mStart) <=> (b.mEnd - b.mStart);
				return a.mRank <=> b.mRank;
			});
		int end = Math.Min(mRangeEnd, mPositionLength);
		int pos = mRangeStart;
		for (let splice in splices)
		{
			int start = Math.Max(splice.mStart, pos);
			if (splice.mEnd < pos || (splice.mEnd == pos && splice.mStart < pos))
				continue;
			output.Append(mPositionText + pos, start - pos);
			output.Append(texts.Ptr + splice.mText, splice.mLength);
			pos = Math.Max(pos, splice.mEnd);
		}
		output.Append(mPositionText + pos, end - pos);
		return .Ok;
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
		splices.Add(splice);
	}

	/// Whether the source before `pos` lets a node start right there: a blank, a line break, `[` or `{`.
	bool SeparatedBefore(int pos)
	{
		if (pos <= 0)
			return true;
		char8 c = mPositionText[pos - 1];
		return c == ' ' || c == '\t' || IsBreakChar(c) || c == '[' || c == '{';
	}

	/// Where a mapping value's `:` is, between its key's end and `start`, or -1 (an explicit key without
	/// `: `, a flow key without a value).
	int ColonBefore(uint32 key, int start)
	{
		for (int p = SubtreeEnd(key); p < start; p++)
		{
			char8 c = mPositionText[p];
			if (c == ':')
				return p;
			if (c == '#')
			{
				// A comment runs to the line's end
				while (p < start && !IsBreakChar(mPositionText[p]))
					p++;
			}
		}
		return -1;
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
		if (empty)
			start = Math.Min(start, end);
		int textStart = texts.Length;
		if (parent == 0)
		{
			// A root after tab indentation starts its line anew (a tab cannot indent block content)
			int lineStart = LineStartOf(start);
			bool tab = false;
			bool blank = true;
			for (int p = lineStart; p < start; p++)
			{
				tab |= mPositionText[p] == '\t';
				blank &= mPositionText[p] == ' ' || mPositionText[p] == '\t';
			}
			if (tab && blank)
				start = lineStart;
			Try!(WriteFragment(id, texts, ColumnOf(start), !StartsLine(start), !SeparatedBefore(start), -1, 0, 0, 2, false, false, false));
		}
		else if (mNodes[parent].mFlags.HasFlag(.Flow))
		{
			bool key = mNodes[parent].mKind == .Mapping && IsKeyNode(id);
			if (!key && mNodes[parent].mKind == .Mapping && ColonBefore(mNodes[id].mPrev, start) < 0)
			{
				// A key without its `:` (`{a, b: c}`): the value comes with one (after a space when the
				// key is empty after its `?`, or `?:` would be text)
				start = end = SubtreeEnd(mNodes[id].mPrev);
				if (start > 0 && mPositionText[start - 1] == '?')
					texts.Append(' ');
				texts.Append(": ");
				rank = 1;
			}
			Try!(WriteKeyOrFlowFragment(id, key, texts, ColumnOf(start), !SeparatedBefore(start) && texts.Length == textStart, end));
		}
		else if (mNodes[parent].mKind == .Mapping)
		{
			if (IsKeyNode(id))
			{
				// An explicit key on the lines after its `?` (or after a tab) is written after the `?`
				bool needSpace = !SeparatedBefore(start);
				int indicator = IndicatorBefore(start);
				if (indicator >= 0 && mPositionText[indicator] == '?')
				{
					for (int p = indicator + 1; p < start; p++)
					{
						if (IsBreakChar(mPositionText[p]) || mPositionText[p] == '\t')
						{
							start = indicator + 1;
							needSpace = true;
							break;
						}
					}
				}
				Try!(WriteKeyOrFlowFragment(id, true, texts, ColumnOf(start), needSpace, end));
			}
			else
			{
				uint32 key = mNodes[id].mPrev;
				int entry = EntryStart(parent, key);
				int keyColumn = ColumnOf(entry);
				int colon = ColonBefore(key, start);
				bool needSpace = !SeparatedBefore(start);
				if (colon < 0)
				{
					// An explicit key with no `: ` line: one after the key's line
					start = LineTail(SubtreeEnd(key), let noBreak);
					rank = 1;
					if (!noBreak)
						start -= (start >= 2 && mPositionText[start - 2] == '\r') ? 2 : 1;
					end = start;
					texts.Append('\n');
					texts.Append(' ', keyColumn);
					texts.Append(':');
					needSpace = true;
				}
				else
				{
					bool sameLine = true;
					bool tab = false;
					for (int p = colon + 1; p < start; p++)
					{
						sameLine &= !IsBreakChar(mPositionText[p]);
						tab |= mPositionText[p] == '\t';
					}
					if (!sameLine || tab)
					{
						// Written after the `:` (its separator anew)
						start = colon + 1;
						needSpace = true;
					}
				}
				int column = texts.Length > textStart ? keyColumn + 1 : ColumnOf(start);
				Try!(WriteFragment(id, texts, column, true, needSpace, keyColumn, keyColumn + 2, keyColumn, keyColumn + 2, false, false, false));
			}
		}
		else
		{
			int dash = IndicatorBefore(start);
			int dashColumn = dash >= 0 ? ColumnOf(dash) : Math.Max(ColumnOf(start) - 2, 0);
			bool needSpace = !SeparatedBefore(start);
			if (dash >= 0)
			{
				// After `-` on another line, or with a tab between (a tab cannot separate a nested block
				// collection), the separator is written anew
				for (int p = dash + 1; p < start; p++)
				{
					if (IsBreakChar(mPositionText[p]) || mPositionText[p] == '\t')
					{
						start = dash + 1;
						needSpace = true;
						break;
					}
				}
				if (start == dash + 1)
					needSpace = true;
			}
			Try!(WriteFragment(id, texts, ColumnOf(start), true, needSpace, dashColumn, dashColumn + 2, dashColumn + 2, dashColumn + 2, true, false, false));
		}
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
		return .Ok;
	}

	/// A key (one line; quoted when a `:` follows it with no space, which only a JSON-like key allows), or
	/// a node in a flow collection.
	Result<void, YamlParseError> WriteKeyOrFlowFragment(uint32 id, bool key, String texts, int column, bool needSpace, int end)
	{
		ref YamlNodeRecord record = ref mNodes[id];
		YamlScalarStyle style = record.mStyle;
		bool adjacent = key && end + 1 < mPositionLength && mPositionText[end] == ':' && !(mPositionText[end + 1] == ' ' ||
			mPositionText[end + 1] == '\t' || IsBreakChar(mPositionText[end + 1]));
		if (adjacent && record.mKind == .Scalar && style == .Plain && Resolution(id).mType == .String)
			record.mStyle = .DoubleQuoted;
		defer { record.mStyle = style; }
		return WriteFragment(id, texts, column, true, needSpace, 0, 0, 0, 2, false, true, key);
	}

	/// The entries added to the read collection `id`: each run written after the read entry before it
	/// (or before the first read one) with that entry's layout.
	Result<void, YamlParseError> Insert(uint32 id, List<Splice> splices, String texts)
	{
		bool mapping = mNodes[id].mKind == .Mapping;
		bool flow = mNodes[id].mFlags.HasFlag(.Flow);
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
			// After the entry before them, and its own edit there, at the end of its line; at the start of
			// the next line (or before the next entry), before what is written there. Deeper collections'
			// first: they end the entry before
			int depth = 0;
			for (uint32 p = mNodes[id].mParent; p != 0; p = mNodes[p].mParent)
				depth++;
			int rank = -1 - depth;
			if (flow)
			{
				if (previous != 0)
				{
					uint32 previousLast = mapping ? mNodes[previous].mNext : previous;
					at = SubtreeEnd(previousLast);
					rank = 1000 - depth;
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
					at = EntryStart(id, next);
					for (uint32 e = runStart; e != next; e = mNodes[mapping ? mNodes[e].mNext : e].mNext)
					{
						Try!(WriteFlowEntry(e, mapping, texts));
						texts.Append(", ");
					}
				}
			}
			else
			{
				int entry = EntryStart(id, reference);
				int column = ColumnOf(entry);
				if (previous != 0)
				{
					uint32 previousLast = mapping ? mNodes[previous].mNext : previous;
					at = LineTail(SubtreeEnd(previousLast), let noBreak);
					if (noBreak)
					{
						texts.Append('\n');
						rank = 1000 - depth;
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
					for (uint32 e = runStart; e != next; e = mNodes[mapping ? mNodes[e].mNext : e].mNext)
					{
						Try!(WriteNewEntry(e, mapping, column, texts));
						texts.Append('\n');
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
		if (mCommentsAfter != null && mCommentsAfter.TryGetValue(first, let after) && !after.IsEmpty && !EndsInText(EntryLast(first)))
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
			return WriteFragment(first, texts, column + 1, true, true, column, column + 2, column + 2, column + 2, true, false, false);
		}
		uint32 value = mNodes[first].mNext;
		YamlNodeKind keyKind = mNodes[first].mKind;
		if (keyKind == .Mapping || keyKind == .Sequence)
		{
			// `? key` then `: value`
			texts.Append('?');
			Try!(WriteFragment(first, texts, column + 1, true, true, column, column + 2, column + 2, column + 2, true, false, false));
			texts.Append('\n');
			texts.Append(' ', column);
			texts.Append(':');
			return WriteFragment(value, texts, column + 1, true, true, column, column + 2, column + 2, column + 2, true, false, false);
		}
		int keyStart = texts.Length;
		Try!(WriteFragment(first, texts, column, false, false, 0, 0, 0, 2, false, true, true));
		if (keyKind == .Alias)
			texts.Append(' ');
		texts.Append(':');
		int valueColumn = column + (texts.Length - keyStart);
		return WriteFragment(value, texts, valueColumn, true, true, column, column + 2, column, column + 2, false, false, false);
	}

	/// A new flow entry: `item` or `key: value`.
	Result<void, YamlParseError> WriteFlowEntry(uint32 first, bool mapping, String texts)
	{
		if (!mapping)
			return WriteFragment(first, texts, 0, true, false, 0, 0, 0, 2, false, true, false);
		YamlNodeKind keyKind = mNodes[first].mKind;
		if (keyKind == .Mapping || keyKind == .Sequence)
			texts.Append("? ");
		Try!(WriteFragment(first, texts, 0, true, false, 0, 0, 0, 2, false, true, true));
		texts.Append(keyKind == .Scalar ? ":" : " :");
		return WriteFragment(mNodes[first].mNext, texts, 0, true, true, 0, 0, 0, 2, false, true, false);
	}

	/// `id`'s subtree written into `texts` as a fragment (YamlWriter.StartFragment's parameters; `key`: a
	/// mapping key, which stays on one line), without a final line break (the source has its own).
	Result<void, YamlParseError> WriteFragment(uint32 id, String texts, int column, bool lineHasContent, bool needSpace, int n,
		int mappingIndent, int sequenceIndent, int scalarIndent, bool compact, bool flow, bool key)
	{
		let writer = scope YamlWriter(texts);
		// A key is written as in a flow collection: on one line, never a block scalar
		writer.StartFragment(column, lineHasContent, needSpace, n, mappingIndent, sequenceIndent, scalarIndent, compact, flow || key);
		WriteNode(writer, id, true);
		writer.EndFragment();
		Try!(writer.Finish());
		if (texts.EndsWith('\n'))
			texts.RemoveFromEnd(1);
		return .Ok;
	}
}
