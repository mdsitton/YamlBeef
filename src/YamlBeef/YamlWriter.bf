using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// @brief The style YamlWriter is asked to write a scalar in. A style the value or its place cannot
/// take (plain text with `: ` in it, a block scalar inside a flow collection or as a single-line key)
/// falls back to quotes.
public enum YamlWriteStyle : uint8
{
	/// @brief The writer chooses: plain when that is safe and the text would be read back as the same
	/// string (not `true`, `123`, `null`, and not what a YAML 1.1 reader retypes: `yes`, `0123`,
	/// `1_000`, `2001-12-14`, `<<`), a literal block for multi-line text, else quotes
	/// (YamlWriteOptions.Quotes).
	Auto,
	/// @brief Unquoted: the text as it is, without the schema check (a plain `123` stays an integer).
	/// An empty value writes an empty node.
	Plain,
	/// @brief `'...'`.
	SingleQuoted,
	/// @brief `"..."`, with escapes.
	DoubleQuoted,
	/// @brief `|` block scalar.
	Literal,
	/// @brief `>` block scalar.
	Folded
}

/// @brief The quotes YamlWriter prefers for a string that cannot be plain.
public enum YamlQuoteStyle : uint8
{
	/// @brief `'...'` when the text is one line of printable characters, `"..."` otherwise.
	Single,
	/// @brief Always `"..."`.
	Double
}

/// @brief How YamlWriter lays out its output.
public struct YamlWriteOptions
{
	/// @brief Spaces per nesting level of block mappings (2 to 9). Sequence entries nest by `- `.
	public int Indent = 2;
	/// @brief A block sequence that is a mapping's value is indented under its key (`key:\n  - a`);
	/// off, its entries start at the key's column (`key:\n- a`, the Kubernetes style).
	public bool IndentSequences = false;
	/// @brief The quotes for strings that cannot be plain.
	public YamlQuoteStyle Quotes = .Single;
	/// @brief The line break written.
	public StringView NewLine = "\n";
	/// @brief Write `%YAML 1.2` before every document.
	public bool VersionDirective = false;
	/// @brief Lines longer than this are broken at single spaces where a scalar allows it (plain, quoted
	/// and folded scalars that are not keys, outside flow collections; the break reads back as the
	/// space); a line without such a space stays long. 0: never.
	public int Width = 0;

	public this()
	{
	}
}

/// @brief Writes YAML from events into a String, the shape of libyaml's emitter: documents,
/// mappings and sequences opened and closed, scalars with a requested style, aliases. Block style by
/// default; empty collections are written `[]` and `{}`; keys that cannot be implicit (collections,
/// multi-line or long scalars) use `? `. The first misuse or invalid text (a malformed anchor name,
/// a value that is not UTF-8) is recorded: later calls write nothing and Finish returns it.
public class YamlWriter
{
	enum Context : uint8
	{
		Document,
		BlockSequence,
		BlockMapping,
		FlowSequence,
		FlowMapping,
		/// One node written into existing text (PreserveStyle's edits): the frame says where it goes.
		Fragment
	}

	struct Frame
	{
		public Context mContext;
		/// Block: the column of the entries (a sequence's `-`, a mapping's keys).
		public int32 mIndent;
		/// Children written (a mapping: keys and values).
		public int32 mCount;
		/// A mapping: the current entry's key was written with `?`.
		public bool mExplicitKey;
		/// A block collection not opened yet: written as `[]`/`{}` if it ends now; its properties are
		/// mProps from mPropsStart.
		public bool mPending;
		/// Opened on the line of its parent's indicator (`- - a`, `- k: v`): the first entry goes there.
		public bool mInline;
		/// The document wrote `---`.
		public bool mMarker;
		public int32 mPropsStart;
		/// Fragment: where a block mapping's and a block sequence's entries go when they cannot start on
		/// the current line, a block scalar's content, whether a collection may start on the current line
		/// (after `- `, or at the start of a line), whether the node is inside a flow collection.
		public int32 mMappingIndent;
		public int32 mSequenceIndent;
		public int32 mScalarIndent;
		public bool mCompact;
		public bool mFlow;
		/// Fragment: an item of a flow sequence, where an empty node needs some text.
		public bool mFlowItem;
	}

	String mOutput;
	YamlWriteOptions mOptions;
	List<Frame> mStack = new .() ~ delete _;
	/// Properties of pending block collections.
	String mProps = new .() ~ delete _;
	int mLineStart;
	bool mLineHasContent;
	bool mNeedSpace;
	int mDocuments;
	/// The last document ended without `...`.
	bool mOpenDocument;
	/// The output ends in a block scalar: where its header (`|-`) ends (-1: it does not), its parent's
	/// indentation, the line breaks its value ends in (PreserveStyle's edits settle what follows it).
	internal int mBlockHeaderEnd = -1;
	internal int mBlockParent;
	internal int mBlockBreaks;
	/// Tags are written `!<...>`: in a document whose `%TAG` directives give `!` or `!!` other prefixes.
	internal bool mVerbatimTags;
	/// A scalar being quoted or folded (never on the stack: it may be megabytes).
	String mScratch = new .() ~ delete _;
	bool mFailed;
	YamlErrorKind mErrorKind;
	String mErrorMessage = new .() ~ delete _;

	/// @brief A writer appending to `output`.
	/// @param output The string to append to.
	/// @param options The layout.
	public this(String output, YamlWriteOptions options = .())
	{
		mOutput = output;
		mOptions = options;
		mOptions.Indent = Math.Clamp(options.Indent, 2, 9);
		mLineStart = output.Length;
	}

	/// @brief Whether a call failed (Finish returns the error).
	public bool HasFailed => mFailed;

	/// @brief The write style of a style a reader reported: the same style, asked of the writer.
	/// @param style The style read.
	/// @return The write style.
	public static YamlWriteStyle StyleOf(YamlScalarStyle style) => (YamlWriteStyle)((int)style + 1);

	/// @brief Start a document.
	/// @param explicitStart Write `---` (always written for the second and later documents).
	public void StartDocument(bool explicitStart = false)
	{
		StartDocument(explicitStart, mOptions.VersionDirective ? "%YAML 1.2" : default);
	}

	/// `directive`: a `%YAML` line before it, or empty.
	internal void StartDocument(bool explicitStart, StringView directive)
	{
		if (mFailed)
			return;
		if (!mStack.IsEmpty)
		{
			Fail(.InvalidStructure, "A document cannot start inside another");
			return;
		}
		EndLine();
		if (!directive.IsEmpty)
		{
			if (mOpenDocument)
				RawLine("...");
			RawLine(directive);
		}
		Frame frame = default;
		frame.mContext = .Document;
		frame.mIndent = -1;
		if (explicitStart || mDocuments > 0 || !directive.IsEmpty)
		{
			Token("---");
			frame.mMarker = true;
		}
		mStack.Add(frame);
	}

	/// @brief End the document started last.
	/// @param explicitEnd Write `...`.
	public void EndDocument(bool explicitEnd = false)
	{
		if (mFailed)
			return;
		if (mStack.Count != 1 || mStack[0].mContext != .Document)
		{
			Fail(.InvalidStructure, "EndDocument without a document, or with collections open");
			return;
		}
		if (mStack[0].mCount == 0)
		{
			Fail(.InvalidStructure, "A document needs a root node");
			return;
		}
		mStack.Clear();
		EndLine();
		if (explicitEnd)
			RawLine("...");
		mOpenDocument = !explicitEnd;
		mDocuments++;
	}

	/// @brief Start a mapping: its keys and values follow alternately, then EndMapping.
	/// @param style Block or flow (inside a flow collection it is flow).
	/// @param anchor An anchor name to define, or empty.
	/// @param tag A tag (`tag:yaml.org,2002:map` is written `!!map`), or empty.
	public void StartMapping(YamlCollectionStyle style = .Block, StringView anchor = default, StringView tag = default)
	{
		StartCollection(true, style, anchor, tag);
	}

	/// @brief End the mapping started last.
	public void EndMapping()
	{
		EndCollection(true);
	}

	/// @brief Start a sequence: its entries follow, then EndSequence.
	/// @param style Block or flow (inside a flow collection it is flow).
	/// @param anchor An anchor name to define, or empty.
	/// @param tag A tag, or empty.
	public void StartSequence(YamlCollectionStyle style = .Block, StringView anchor = default, StringView tag = default)
	{
		StartCollection(false, style, anchor, tag);
	}

	/// @brief End the sequence started last.
	public void EndSequence()
	{
		EndCollection(false);
	}

	/// @brief Write a scalar.
	/// @param value Its content (UTF-8).
	/// @param style The style asked for (see YamlWriteStyle: Auto chooses).
	/// @param anchor An anchor name to define, or empty.
	/// @param tag A tag, or empty. With a tag, Auto writes the value plain whenever the syntax allows.
	public void Scalar(StringView value, YamlWriteStyle style = .Auto, StringView anchor = default, StringView tag = default)
	{
		if (!BeginNode(anchor))
			return;
		if (!IsValidUtf8(value))
		{
			Fail(.InvalidValue, "A scalar's value is not valid UTF-8");
			return;
		}
		if (!CheckTag(tag))
			return;
		ref Frame parent = ref mStack.Back;
		bool flow = InFlow(parent);
		bool key = IsKeyPlace(parent);
		bool properties = !anchor.IsEmpty || !tag.IsEmpty;
		YamlWriteStyle chosen = Choose(value, style, flow, key, !tag.IsEmpty);
		// A root block scalar whose text starts with a space needs an indentation indicator, which others
		// count from another column than the grammar does (PyYAML, libyaml, libfyaml, eemeli/yaml); one
		// without text has no indentation, and in PreserveStyle's source a comment may follow it, which
		// would be its text
		if (chosen == .Literal || chosen == .Folded)
		{
			bool fragmentRoot = parent.mContext == .Fragment && parent.mIndent < 0;
			if (((parent.mContext == .Document || fragmentRoot) && StartsWithSpace(value)) || (fragmentRoot && !StartsWithText(value)))
				chosen = .DoubleQuoted;
		}
		// A key that cannot be implicit: a block scalar, a long one, an empty one with properties
		bool explicitKey = key && (chosen == .Literal || chosen == .Folded || IsLongKey(value, anchor, tag) || (value.IsEmpty && chosen == .Plain && properties));
		Place(false, explicitKey, chosen == .Plain && value.IsEmpty && !properties);
		WriteProperties(anchor, tag);
		int start = mOutput.Length;
		switch (chosen)
		{
		case .Plain:
			if (value.IsEmpty)
			{
				// An empty node: nothing to write, but in a flow sequence an entry needs some text
				if ((parent.mContext == .FlowSequence || (parent.mContext == .Fragment && parent.mFlowItem)) && !properties)
					Token("~");
			}
			else
			{
				Token(value);
				FoldScalar(start, true, key, flow);
			}
		case .SingleQuoted:
			WriteSingle(value);
			FoldScalar(start, false, key, flow);
		case .DoubleQuoted:
			WriteDouble(value);
			FoldScalar(start, false, key, flow);
		case .Literal, .Folded:
			WriteBlock(value, chosen == .Literal);
		default:
		}
		// (An empty key's `:` keeps its space after an indicator: `- : v`, not `-: v`)
		EndNode(key && !explicitKey, value.IsEmpty && chosen == .Plain);
	}

	/// @brief Write an alias of an anchor defined before it.
	/// @param anchor The anchor's name.
	public void Alias(StringView anchor)
	{
		if (!BeginNode(default))
			return;
		if (!IsValidAnchor(anchor))
		{
			Fail(.InvalidValue, "An alias needs a valid anchor name (no white space or flow indicators)");
			return;
		}
		ref Frame parent = ref mStack.Back;
		bool key = IsKeyPlace(parent);
		Place(false, false, false);
		let text = mScratch..Clear();
		text.Append('*');
		text.Append(anchor);
		Token(text);
		EndNode(key, true);
	}

	/// Starts writing one node into existing text at `column` of its line (PreserveStyle's edits).
	/// `lineHasContent`: something precedes it on the line; `needSpace`: a space must come first. `n` is
	/// the indentation of the node's parent (for a block scalar's indentation indicator), the other
	/// indents where entries and block scalar content go; `compact`: a block collection may start on this
	/// line (after `- ` or `? `); `flow`: the node is inside a flow collection; `flowItem`: as a sequence's
	/// item.
	internal void StartFragment(int column, bool lineHasContent, bool needSpace, int n, int mappingIndent, int sequenceIndent,
		int scalarIndent, bool compact, bool flow, bool flowItem)
	{
		mLineStart = mOutput.Length - column;
		mLineHasContent = lineHasContent;
		mNeedSpace = needSpace;
		Frame frame = default;
		frame.mContext = .Fragment;
		frame.mIndent = (int32)n;
		frame.mMappingIndent = (int32)mappingIndent;
		frame.mSequenceIndent = (int32)sequenceIndent;
		frame.mScalarIndent = (int32)scalarIndent;
		frame.mCompact = compact;
		frame.mFlow = flow;
		frame.mFlowItem = flowItem;
		mStack.Add(frame);
	}

	/// Ends a fragment.
	internal void EndFragment()
	{
		if (mFailed)
			return;
		if (mStack.Count != 1 || mStack[0].mContext != .Fragment || mStack[0].mCount != 1)
		{
			Fail(.InvalidStructure, "A fragment is one node");
			return;
		}
		mStack.Clear();
	}

	/// @brief Check that every document was ended.
	/// @return .Ok, or the first error.
	public Result<void, YamlParseError> Finish()
	{
		if (!mFailed && !mStack.IsEmpty)
			Fail(.InvalidStructure, "The output ends inside a document");
		if (mFailed)
			return .Err(YamlParseError(mErrorKind, mErrorMessage, 0, 0, 0, 0));
		return .Ok;
	}

	// Structure

	void StartCollection(bool mapping, YamlCollectionStyle style, StringView anchor, StringView tag)
	{
		if (!BeginNode(anchor) || !CheckTag(tag))
			return;
		ref Frame parent = ref mStack.Back;
		bool flow = style == .Flow || InFlow(parent);
		// A collection key is always explicit
		bool key = IsKeyPlace(parent);
		Place(true, key, false);
		Frame frame = default;
		frame.mIndent = parent.mIndent;
		if (flow)
		{
			WriteProperties(anchor, tag);
			Token(mapping ? "{" : "[");
			mNeedSpace = false;
			frame.mContext = mapping ? .FlowMapping : .FlowSequence;
		}
		else
		{
			// Opened at the first entry (or written `{}`/`[]` if there is none)
			frame.mContext = mapping ? .BlockMapping : .BlockSequence;
			frame.mPending = true;
			frame.mPropsStart = (int32)mProps.Length;
			let props = scope String();
			AppendProperties(anchor, tag, props);
			mProps.Append(props);
		}
		mStack.Add(frame);
	}

	void EndCollection(bool mapping)
	{
		if (mFailed)
			return;
		if (mStack.Count < 2)
		{
			Fail(.InvalidStructure, mapping ? "EndMapping without a mapping" : "EndSequence without a sequence");
			return;
		}
		Frame frame = mStack.Back;
		bool isMapping = frame.mContext == .BlockMapping || frame.mContext == .FlowMapping;
		if (isMapping != mapping)
		{
			Fail(.InvalidStructure, mapping ? "EndMapping closes a sequence" : "EndSequence closes a mapping");
			return;
		}
		if (mapping && (frame.mCount & 1) != 0)
		{
			Fail(.InvalidStructure, "A mapping ends after a key without its value");
			return;
		}
		mStack.PopBack();
		switch (frame.mContext)
		{
		case .FlowSequence, .FlowMapping:
			mNeedSpace = false;
			Token(mapping ? "}" : "]");
		default:
			if (frame.mPending)
			{
				// Empty: `[]` or `{}` in its place
				if (frame.mPropsStart < mProps.Length)
					Token(StringView(mProps, frame.mPropsStart));
				Token(mapping ? "{}" : "[]");
			}
			mProps.Length = frame.mPropsStart;
		}
		EndNode(false, false);
	}

	/// Checks a node may start here and opens a pending parent. @return Whether to go on.
	bool BeginNode(StringView anchor)
	{
		if (mFailed)
			return false;
		if (mStack.IsEmpty)
		{
			Fail(.InvalidStructure, "A node outside a document (StartDocument first)");
			return false;
		}
		ref Frame parent = ref mStack.Back;
		if ((parent.mContext == .Document || parent.mContext == .Fragment) && parent.mCount > 0)
		{
			Fail(.InvalidStructure, "A document has one root node");
			return false;
		}
		if (!anchor.IsEmpty && !IsValidAnchor(anchor))
		{
			Fail(.InvalidValue, "An anchor name cannot be empty or hold white space or flow indicators");
			return false;
		}
		if (parent.mPending)
			Open();
		return true;
	}

	/// Checks that `tag` can be written: a local tag or a URI (a `%TAG` prefix can make others, which only
	/// such a directive writes), in UTF-8. @return Whether to go on.
	bool CheckTag(StringView tag)
	{
		if (tag.IsEmpty || tag == "!" || (YamlChar.IsVerbatimTag(tag) && IsValidUtf8(tag)))
			return true;
		Fail(.InvalidValue, "A tag must be a local tag (`!name`) or a URI (`scheme:...`), in UTF-8");
		return false;
	}

	/// The bytes of a key written without `? `: an implicit key is at most 1024 characters.
	internal const int cMaxImplicitKey = 1000;

	/// Whether the key `value` could be too long for an implicit one, with its properties and escapes.
	static bool IsLongKey(StringView value, StringView anchor, StringView tag)
	{
		int length = value.Length + anchor.Length + tag.Length * 3;
		if (length > cMaxImplicitKey)
			return true;
		// (An escape is at most 6 characters)
		if (length * 6 <= cMaxImplicitKey)
			return false;
		int i = 0;
		while (i < value.Length)
		{
			int start = i;
			uint32 cp = Next(value, ref i);
			if (cp == 0x22 || cp == 0x5C || cp == 0x27 || cp == 0x09)
				length++;
			else if (!IsSafe(cp))
				length += 6 - (i - start);
		}
		return length > cMaxImplicitKey;
	}

	/// Whether `value` has a line with text, the first of which does not start with a space.
	static bool StartsWithText(StringView value)
	{
		for (let c in value)
		{
			if (c != '\n')
				return c != ' ';
		}
		return false;
	}

	/// Whether the first line of `value` with text starts with a space.
	static bool StartsWithSpace(StringView value)
	{
		int first = 0;
		while (first < value.Length && value[first] == '\n')
			first++;
		return first < value.Length && value[first] == ' ';
	}

	/// Whether a node of `parent` is inside a flow collection.
	static bool InFlow(Frame parent) => parent.mContext == .FlowSequence || parent.mContext == .FlowMapping || (parent.mContext == .Fragment && parent.mFlow);

	/// Whether the next node of `parent` is a mapping key.
	static bool IsKeyPlace(Frame parent) => (parent.mContext == .BlockMapping || parent.mContext == .FlowMapping) && (parent.mCount & 1) == 0;

	/// Opens the pending block collection on top: its properties, then where its entries go.
	void Open()
	{
		ref Frame frame = ref mStack.Back;
		Frame parent = mStack[mStack.Count - 2];
		frame.mPending = false;
		StringView props = StringView(mProps, frame.mPropsStart);
		bool afterIndicator = parent.mContext == .BlockSequence || (parent.mContext == .BlockMapping && parent.mExplicitKey) ||
			(parent.mContext == .BlockMapping && (parent.mCount & 1) == 0) ||
			(parent.mContext == .Fragment && (parent.mCompact || !mLineHasContent));
		if (afterIndicator && props.IsEmpty)
		{
			// Compact: the first entry on the indicator's line (`- - a`, `- k: v`, `? - a`), or where a
			// fragment starts a line
			frame.mIndent = (int32)(Column() + (mNeedSpace && mLineHasContent ? 1 : 0));
			frame.mInline = true;
		}
		else
		{
			if (!props.IsEmpty)
				Token(props);
			switch (parent.mContext)
			{
			case .Document:
				frame.mIndent = 0;
			case .BlockSequence:
				frame.mIndent = parent.mIndent + 2;
			case .BlockMapping:
				if (parent.mExplicitKey || (parent.mCount & 1) == 0)
					frame.mIndent = parent.mIndent + 2;
				else if (frame.mContext == .BlockSequence && !mOptions.IndentSequences)
					frame.mIndent = parent.mIndent;
				else
					frame.mIndent = parent.mIndent + (int32)mOptions.Indent;
			case .Fragment:
				frame.mIndent = frame.mContext == .BlockSequence ? parent.mSequenceIndent : parent.mMappingIndent;
			default:
				frame.mIndent = parent.mIndent + (int32)mOptions.Indent;
			}
		}
		mProps.Length = frame.mPropsStart;
	}

	/// Writes what comes before a node in its parent: the line and `- `, a key's line (and `? ` when
	/// `explicitKey`), an explicit key's `: `, a flow collection's `, `.
	void Place(bool collection, bool explicitKey, bool emptyRoot)
	{
		ref Frame parent = ref mStack.Back;
		switch (parent.mContext)
		{
		case .Document:
			// An empty root needs `---`, or the document would vanish
			if (emptyRoot && !parent.mMarker)
			{
				Token("---");
				parent.mMarker = true;
			}
		case .BlockSequence:
			if (parent.mCount > 0 || !parent.mInline)
				NewLine(parent.mIndent);
			Token("-");
		case .BlockMapping:
			if ((parent.mCount & 1) == 0)
			{
				if (parent.mCount > 0 || !parent.mInline)
					NewLine(parent.mIndent);
				parent.mExplicitKey = explicitKey;
				if (explicitKey)
					Token("?");
			}
			else if (parent.mExplicitKey)
			{
				NewLine(parent.mIndent);
				Token(":");
			}
		case .FlowSequence:
			if (parent.mCount > 0)
			{
				Raw(",");
				mNeedSpace = true;
			}
		case .FlowMapping:
			if ((parent.mCount & 1) == 0)
			{
				if (parent.mCount > 0)
				{
					Raw(",");
					mNeedSpace = true;
				}
				parent.mExplicitKey = explicitKey;
				if (explicitKey)
					Token("?");
			}
			else if (parent.mExplicitKey)
				Token(":");
		case .Fragment:
			// What comes before the node is in the text already
		}
	}

	/// After a node: an implicit key's `:` (after a space when `spaced`: an alias, whose name could take
	/// the colon, or an empty key after an indicator), and the count.
	void EndNode(bool implicitKey, bool spaced)
	{
		if (mFailed)
			return;
		ref Frame parent = ref mStack.Back;
		if (implicitKey)
		{
			if (spaced)
				Token(":");
			else
				Raw(":");
			mNeedSpace = true;
		}
		else if ((parent.mContext == .BlockMapping || parent.mContext == .FlowMapping) && (parent.mCount & 1) == 1)
			parent.mExplicitKey = false;
		parent.mCount++;
	}

	// Output

	int Column() => mOutput.Length - mLineStart;

	/// A token on the current line, after a space when one is needed.
	void Token(StringView text)
	{
		mBlockHeaderEnd = -1;
		if (mNeedSpace && mLineHasContent)
			mOutput.Append(' ');
		mOutput.Append(text);
		mLineHasContent = true;
		mNeedSpace = true;
	}

	/// Text right after what came before.
	void Raw(StringView text)
	{
		mOutput.Append(text);
		mLineHasContent = true;
	}

	/// A new line indented to `indent` (none if the current line is still empty).
	void NewLine(int indent)
	{
		if (mLineHasContent)
		{
			mOutput.Append(mOptions.NewLine);
			mLineStart = mOutput.Length;
		}
		int column = Column();
		if (column < indent)
			mOutput.Append(' ', indent - column);
		mLineHasContent = false;
		mNeedSpace = false;
	}

	/// Ends the current line if it holds anything.
	void EndLine()
	{
		if (mLineHasContent)
		{
			mOutput.Append(mOptions.NewLine);
			mLineStart = mOutput.Length;
			mLineHasContent = false;
		}
		mNeedSpace = false;
	}

	/// A whole line (a directive, `...`).
	void RawLine(StringView text)
	{
		EndLine();
		mOutput.Append(text);
		mOutput.Append(mOptions.NewLine);
		mLineStart = mOutput.Length;
	}

	void WriteProperties(StringView anchor, StringView tag)
	{
		if (anchor.IsEmpty && tag.IsEmpty)
			return;
		let text = scope String();
		AppendProperties(anchor, tag, text);
		Token(text);
	}

	/// The properties of a node alone, as they are (PreserveStyle's edits).
	internal void Properties(StringView anchor, StringView tag)
	{
		if (!anchor.IsEmpty && !IsValidAnchor(anchor))
			Fail(.InvalidValue, "An anchor name cannot be empty or hold white space or flow indicators");
		else if (CheckTag(tag))
			AppendProperties(anchor, tag, mOutput);
	}

	void AppendProperties(StringView anchor, StringView tag, String output)
	{
		if (!anchor.IsEmpty)
		{
			output.Append('&');
			output.Append(anchor);
		}
		if (!tag.IsEmpty)
		{
			if (!anchor.IsEmpty)
				output.Append(' ');
			AppendTag(tag, output);
		}
	}

	/// A tag as written: `!!name` for the YAML tags, a local `!name` as it is, `!` alone, any other as
	/// `!<...>`; characters a tag cannot hold are `%`-escaped.
	void AppendTag(StringView tag, String output)
	{
		if (tag == "!")
		{
			output.Append('!');
			return;
		}
		if (mVerbatimTags)
		{
			// (Neither shorthand means what it does without the directives)
		}
		else if (tag.StartsWith(YamlResolver.TagPrefix) && tag.Length > YamlResolver.TagPrefix.Length)
		{
			StringView suffix = tag.Substring(YamlResolver.TagPrefix.Length);
			if (IsTagSuffix(suffix))
			{
				output.Append("!!");
				AppendUriEscaped(suffix, output, true);
				return;
			}
		}
		else if (tag.StartsWith('!') && tag.Length > 1 && IsTagSuffix(tag.Substring(1)))
		{
			output.Append('!');
			AppendUriEscaped(tag.Substring(1), output, true);
			return;
		}
		output.Append("!<");
		AppendUriEscaped(tag, output, false);
		output.Append('>');
	}

	/// Whether `text` can follow a tag handle: no `!`, no flow indicators (others are escaped).
	static bool IsTagSuffix(StringView text)
	{
		if (text.IsEmpty)
			return false;
		for (let c in text)
		{
			if (c == '!' || c == ',' || c == '[' || c == ']' || c == '{' || c == '}')
				return false;
		}
		return true;
	}

	/// URI characters as they are, everything else `%XX` per UTF-8 byte (`%` itself too).
	static void AppendUriEscaped(StringView text, String output, bool shorthand)
	{
		for (let c in text)
		{
			bool keep = c.IsLetterOrDigit && (uint8)c < 0x80;
			if (!keep)
			{
				switch (c)
				{
				case '-', '#', ';', '/', '?', ':', '@', '&', '=', '+', '$', '_', '.', '~', '*', '\'', '(', ')':
					keep = true;
				case '!', ',', '[', ']':
					keep = !shorthand;
				default:
				}
			}
			if (keep)
				output.Append(c);
			else
			{
				output.Append('%');
				Hex.Append(output, (uint8)c, 2);
			}
		}
	}

	// Scalars

	/// The style a value is written in, from the style asked for and where it goes.
	YamlWriteStyle Choose(StringView value, YamlWriteStyle requested, bool flow, bool key, bool tagged)
	{
		switch (requested)
		{
		case .Plain:
			if (value.IsEmpty || CanBePlain(value, flow))
				return .Plain;
		case .SingleQuoted:
			if (CanBeSingleQuoted(value))
				return .SingleQuoted;
			return .DoubleQuoted;
		case .DoubleQuoted:
			return .DoubleQuoted;
		case .Literal, .Folded:
			if (!flow && CanBeBlock(value, false))
				return requested;
		case .Auto:
			if (!value.IsEmpty && CanBePlain(value, flow) && (tagged || !IsRetyped(value)))
				return .Plain;
			if (!flow && !key && value.Contains('\n') && CanBeBlock(value, true))
				return .Literal;
		}
		if (mOptions.Quotes == .Single && CanBeSingleQuoted(value))
			return .SingleQuoted;
		return .DoubleQuoted;
	}

	/// The next code point of `text` at `i` (moving `i` past it); `text` is valid UTF-8.
	[Inline]
	internal static uint32 Next(StringView text, ref int i)
	{
		char8 c = text[i];
		if ((uint8)c < 0x80)
		{
			i++;
			return (uint32)c;
		}
		uint32 cp = (uint32)Utf8.Decode(text.Ptr, i, let length);
		i += length;
		return cp;
	}

	/// Printable (§5.1) and not a line break, a byte order mark or what a YAML 1.1 reader breaks lines
	/// at (NEL, LS, PS): what plain, single-quoted and block scalars may hold as it is.
	internal static bool IsSafe(uint32 cp)
	{
		if (cp < 0x80)
			return (cp >= 0x20 && cp != 0x7F) || cp == 0x09;
		if (cp < 0xA0)
			return false;
		if (cp <= 0xD7FF)
			return cp != 0x2028 && cp != 0x2029;
		if (cp < 0xE000)
			return false;
		if (cp <= 0xFFFD)
			return cp != 0xFEFF;
		return cp >= 0x10000 && cp <= 0x10FFFF;
	}

	static bool IsBlank(char8 c) => c == ' ' || c == '\t';

	static bool IsFlowIndicator(char8 c) => c == ',' || c == '[' || c == ']' || c == '{' || c == '}';

	/// Whether `value` reads back as itself when written plain here (YAML 1.2.2 §7.3.3): no leading
	/// indicator (but `-`, `?`, `:` before a safe character), no `: ` or ` #`, one line of safe
	/// characters without tabs, in flow no flow indicators, not a document marker.
	/// The bytes CanBePlain passes without a look: printable ASCII but `:`, `#`, `,`, `[`, `]`, `{`, `}`.
	static bool[256] sPlainSafe = MakePlainSafe();

	static bool[256] MakePlainSafe()
	{
		bool[256] table = default;
		for (int b = 0x20; b < 0x7F; b++)
			table[b] = true;
		for (let c in StringView(":#,[]{}"))
			table[(uint8)c] = false;
		return table;
	}

	public static bool CanBePlain(StringView value, bool flow)
	{
		if (value.IsEmpty)
			return false;
		char8 first = value[0];
		switch (first)
		{
		case ',', '[', ']', '{', '}', '#', '&', '*', '!', '|', '>', '\'', '"', '%', '@', '`', ' ', '\t':
			return false;
		case '-', '?', ':':
			if (value.Length == 1 || value[1] == ' ' || value[1] == '\t' || (flow && IsFlowIndicator(value[1])))
				return false;
			// (Text in 1.2, but PyYAML reads `[?e]` as a key)
			if (flow && first != '-')
				return false;
		default:
		}
		char8 last = value[value.Length - 1];
		if (last == ' ' || last == '\t' || last == ':')
			return false;
		if (value.StartsWith("---") || value.StartsWith("..."))
			return false;
		int i = 0;
		while (i < value.Length)
		{
			char8 c = value[i];
			// Most characters need no look: printable ASCII but `:`, `#`, the flow indicators
			if (sPlainSafe[(uint8)c])
			{
				i++;
				continue;
			}
			if (c == ':' && i + 1 < value.Length && (value[i + 1] == ' ' || value[i + 1] == '\t' || (flow && IsFlowIndicator(value[i + 1]))))
				return false;
			if (c == '#' && i > 0 && (value[i - 1] == ' ' || value[i - 1] == '\t'))
				return false;
			// (A tab is valid inside a plain scalar but reads as a space: quoted it shows as `\t`)
			if ((flow && IsFlowIndicator(c)) || c == '\t')
				return false;
			if (!IsSafe(Next(value, ref i)))
				return false;
		}
		return true;
	}

	/// Whether a plain `value` would be read as something other than this string: a null, boolean or
	/// number under the Core schema or YAML 1.1 (`yes`, `0123`, `1_000`, `1:20`), a 1.1 timestamp, the
	/// merge key `<<` or the value key `=`.
	public static bool IsRetyped(StringView value)
	{
		if (YamlResolver.Implicit(value, .Core).mType != .String || YamlResolver.Implicit(value, .Yaml11).mType != .String)
			return true;
		if (value == "<<" || value == "=")
			return true;
		// 1.1 timestamps start with a date: four digits, `-`, one or two digits, `-`
		if (value.Length >= 8 && value[0].IsDigit && value[1].IsDigit && value[2].IsDigit && value[3].IsDigit && value[4] == '-' &&
			value[5].IsDigit && (value[6] == '-' || (value[6].IsDigit && value[7] == '-')))
			return true;
		return false;
	}

	/// Whether `value` can be single-quoted on one line: only safe characters, no tabs (which double
	/// quotes show as `\t`).
	public static bool CanBeSingleQuoted(StringView value)
	{
		int i = 0;
		while (i < value.Length)
		{
			if (value[i] == '\t' || !IsSafe(Next(value, ref i)))
				return false;
		}
		return true;
	}

	/// Whether `value` can be a block scalar: some text, only safe characters on its lines; for the
	/// automatic choice also no white space at a line's end (which editors strip).
	static bool CanBeBlock(StringView value, bool automatic)
	{
		bool text = false;
		int i = 0;
		while (i < value.Length)
		{
			char8 c = value[i];
			if (c == '\n')
			{
				if (automatic && i > 0 && (value[i - 1] == ' ' || value[i - 1] == '\t'))
					return false;
				i++;
				continue;
			}
			text = true;
			if (!IsSafe(Next(value, ref i)))
				return false;
		}
		if (automatic && value.Length > 0 && (value[value.Length - 1] == ' ' || value[value.Length - 1] == '\t'))
			return false;
		// Asked for, a block scalar holds line breaks alone too (`|-` empty, `|+` and empty lines)
		return text || !automatic;
	}

	void WriteSingle(StringView value)
	{
		let text = mScratch..Clear();
		text.Append('\'');
		// Runs between quotes as they are, each quote doubled
		int run = 0;
		for (int i < value.Length)
		{
			if (value[i] == '\'')
			{
				text.Append(value.Ptr + run, i + 1 - run);
				text.Append('\'');
				run = i + 1;
			}
		}
		text.Append(value.Ptr + run, value.Length - run);
		text.Append('\'');
		Token(text);
	}

	void WriteDouble(StringView value)
	{
		let text = mScratch..Clear();
		text.Append('"');
		int i = 0;
		while (i < value.Length)
		{
			int start = i;
			uint32 cp = Next(value, ref i);
			switch (cp)
			{
			case 0x22: text.Append("\\\"");
			case 0x5C: text.Append("\\\\");
			case 0: text.Append("\\0");
			case 0x07: text.Append("\\a");
			case 0x08: text.Append("\\b");
			case 0x09: text.Append("\\t");
			case 0x0A: text.Append("\\n");
			case 0x0B: text.Append("\\v");
			case 0x0C: text.Append("\\f");
			case 0x0D: text.Append("\\r");
			case 0x1B: text.Append("\\e");
			case 0x85: text.Append("\\N");
			case 0x2028: text.Append("\\L");
			case 0x2029: text.Append("\\P");
			default:
				if (IsSafe(cp))
					text.Append(value.Ptr + start, i - start);
				else if (cp <= 0xFF)
				{
					text.Append("\\x");
					Hex.Append(text, cp, 2);
				}
				else
				{
					text.Append("\\u");
					Hex.Append(text, cp, 4);
				}
			}
		}
		text.Append('"');
		Token(text);
	}

	/// `|` or `>` with the chomping the value's line breaks at its end need, an indentation indicator
	/// when its first line starts with a space, and its lines (folded: one blank line for each line
	/// break between two lines that do not start with white space).
	void WriteBlock(StringView value, bool literal)
	{
		int indent = ContentIndent(let n);
		int textEnd = value.Length;
		while (textEnd > 0 && value[textEnd - 1] == '\n')
			textEnd--;
		int breaks = value.Length - textEnd;
		mBlockParent = n;
		mBlockBreaks = breaks;
		StringView text = value.Substring(0, textEnd);
		let header = scope String();
		header.Append(literal ? '|' : '>');
		// The first line with text decides the indentation unless it starts with a space
		if (StartsWithSpace(text))
			header.Append((char8)('0' + (indent - n)));
		if (text.IsEmpty)
		{
			// No text: empty lines alone, which only keeping holds
			if (breaks > 0)
				mBlockBreaks = Math.Max(breaks, 2);
			header.Append(breaks == 0 ? '-' : '+');
			Token(header);
			mBlockHeaderEnd = mOutput.Length;
			if (breaks > 0)
			{
				for (int b <= breaks)
					WriteBreak();
				mLineHasContent = false;
			}
			mNeedSpace = false;
			return;
		}
		if (breaks == 0)
			header.Append('-');
		else if (breaks > 1)
			header.Append('+');
		Token(header);
		mBlockHeaderEnd = mOutput.Length;
		int lineStart = 0;
		// Folded: whether the last line with text folds (does not start with white space)
		bool previousFolds = false;
		while (lineStart <= text.Length)
		{
			int lineEnd = lineStart;
			while (lineEnd < text.Length && text[lineEnd] != '\n')
				lineEnd++;
			StringView line = text.Substring(lineStart, lineEnd - lineStart);
			if (!literal && !line.IsEmpty)
			{
				// Between two lines that fold, the value's line breaks are one more in the source (a
				// single break would fold to a space)
				bool folds = line[0] != ' ' && line[0] != '\t';
				if (folds && previousFolds)
					WriteBreak();
				previousFolds = folds;
			}
			WriteBreak();
			if (!line.IsEmpty)
			{
				mOutput.Append(' ', indent);
				mOutput.Append(line);
				// A folded line that folds may be broken further: its pieces fold back into it
				if (!literal && previousFolds && mOptions.Width > 0)
					Fold(mOutput.Length - line.Length, indent, false);
			}
			if (lineEnd >= text.Length)
				break;
			lineStart = lineEnd + 1;
		}
		// The line ends with its line break when the writer goes on; kept breaks beyond it are empty lines
		for (int b = 1; b < breaks; b++)
			WriteBreak();
		mLineHasContent = true;
		mNeedSpace = false;
		if (breaks > 1)
		{
			// The last empty line ends the scalar: the next line starts fresh
			mOutput.Append(mOptions.NewLine);
			mLineStart = mOutput.Length;
			mLineHasContent = false;
		}
	}

	void WriteBreak()
	{
		mOutput.Append(mOptions.NewLine);
		mLineStart = mOutput.Length;
	}

	/// Where the lines of a scalar of the node on top go (a block scalar's content, a flow scalar's
	/// continuation lines), and its parent's indentation `n`.
	int ContentIndent(out int n)
	{
		ref Frame parent = ref mStack.Back;
		switch (parent.mContext)
		{
		case .Document:
			n = -1;
			return mOptions.Indent;
		case .BlockMapping:
			n = parent.mIndent;
			return parent.mExplicitKey ? n + 2 : n + mOptions.Indent;
		case .Fragment:
			n = parent.mIndent;
			return parent.mScalarIndent;
		default:
			n = parent.mIndent;
			return n + 2;
		}
	}

	/// YamlWriteOptions.Width: breaks the plain or quoted scalar written from `start` when its line is
	/// too long, unless it is a key or inside a flow collection.
	void FoldScalar(int start, bool plain, bool key, bool flow)
	{
		if (mOptions.Width > 0 && !key && !flow && Column() > mOptions.Width)
			Fold(start, ContentIndent(?), plain);
	}

	/// Breaks the text from `start` to the end (on the current line) at single spaces between other
	/// characters, so its lines stay within YamlWriteOptions.Width where they can: plain, quoted and
	/// folded scalars read such a line break back as the space. Continuation lines are indented to
	/// `indent`; in a plain scalar a line does not start with an indicator.
	void Fold(int start, int indent, bool plain)
	{
		if (Column() <= mOptions.Width)
			return;
		let text = mScratch..Set(StringView(mOutput, start));
		mOutput.Length = start;
		int done = 0;
		int column = start - mLineStart;
		int last = -1;
		for (int i = 1; i <= text.Length; i++)
		{
			bool end = i == text.Length;
			// (A tab beside the break would be dropped with it, or start a line that does not fold)
			if (!end && !(text[i] == ' ' && !IsBlank(text[i - 1]) && i + 1 < text.Length && !IsBlank(text[i + 1]) && (!plain || !IsPlainIndicator(text[i + 1]))))
				continue;
			if (column + (i - done) > mOptions.Width && last >= 0)
			{
				mOutput.Append(text.Ptr + done, last - done);
				mOutput.Append(mOptions.NewLine);
				mLineStart = mOutput.Length;
				mOutput.Append(' ', indent);
				done = last + 1;
				column = indent;
			}
			last = i;
		}
		mOutput.Append(text.Ptr + done, text.Length - done);
	}

	/// Characters a plain continuation line is not started with (indicators, some only before a space,
	/// but avoided alone too).
	static bool IsPlainIndicator(char8 c)
	{
		switch (c)
		{
		case '-', '?', ':', ',', '[', ']', '{', '}', '#', '&', '*', '!', '|', '>', '\'', '"', '%', '@', '`':
			return true;
		default:
			return false;
		}
	}

	// Checks

	internal static bool IsValidUtf8(StringView text)
	{
		int i = 0;
		while (i < text.Length)
		{
			// ASCII eight bytes at a time
			while (i + 8 <= text.Length && (*(uint64*)(text.Ptr + i) & 0x8080808080808080UL) == 0)
				i += 8;
			if (i >= text.Length)
				break;
			if ((uint8)text[i] < 0x80)
			{
				i++;
				continue;
			}
			int length = Utf8.ValidSequenceLength(text.Ptr, i, text.Length);
			if (length <= 0)
				return false;
			i += length;
		}
		return true;
	}

	/// Whether `name` is an anchor name (§6.9.2: printable characters but white space, line breaks and the
	/// flow indicators; NEL, LS and PS are none of those in YAML 1.2, and are read).
	public static bool IsValidAnchor(StringView name)
	{
		if (name.IsEmpty || !IsValidUtf8(name))
			return false;
		int i = 0;
		while (i < name.Length)
		{
			char8 c = name[i];
			if (IsBlank(c) || IsFlowIndicator(c))
				return false;
			uint32 cp = Next(name, ref i);
			if (!IsSafe(cp) && cp != 0x85 && cp != 0x2028 && cp != 0x2029)
				return false;
		}
		return true;
	}

	internal void Fail(YamlErrorKind kind, StringView message)
	{
		if (mFailed)
			return;
		mFailed = true;
		mErrorKind = kind;
		mErrorMessage.Set(message);
	}
}
