using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// Changing a document: the node table's side (new nodes, children, marks for PreserveStyle).
extension YamlDocument
{
	/// A new, unlinked node: an empty node (null) or an empty collection.
	internal uint32 NewNode(YamlNodeKind kind)
	{
		uint32 id = (uint32)mNodes.Count;
		ref YamlNodeRecord record = ref mNodes.AddDefault();
		record.mKind = kind;
		record.mText = "";
		record.mFlags = .New;
		if (mSpans != null)
			SpanOf(id);
		return id;
	}

	/// A new scalar holding the string `value` (see YamlNode.SetString).
	internal uint32 NewString(StringView value)
	{
		uint32 id = NewNode(.Scalar);
		SetText(id, value, StringStyle(value, .Plain));
		return id;
	}

	/// The style that keeps `value` a string: the old one when it was quoted (or a block scalar and the
	/// value has several lines), plain when that reads back as the string, else quotes.
	internal static YamlScalarStyle StringStyle(StringView value, YamlScalarStyle old)
	{
		if (old == .SingleQuoted || old == .DoubleQuoted)
			return old;
		if ((old == .Literal || old == .Folded) && value.Contains('\n'))
			return old;
		if (YamlWriter.CanBePlain(value, false) && !YamlWriter.IsRetyped(value))
			return .Plain;
		return YamlWriter.CanBeSingleQuoted(value) ? .SingleQuoted : .DoubleQuoted;
	}

	/// Removes the children of `id` (their source goes with the node, which is written anew).
	void RemoveChildren(uint32 id)
	{
		SettleEnd(id);
		if (mNodes[id].mFirstChild == 0)
			return;
		bool anchors = HasAnchors(id, false);
		while (mNodes[id].mFirstChild != 0)
			YamlTree.RemoveSubtree(mNodes.Ptr, mNodes[id].mFirstChild);
		if (anchors)
			ReviveAliases();
	}

	/// Whether a node of the subtree at `top` (or below it only) has an anchor.
	bool HasAnchors(uint32 top, bool self = true)
	{
		uint32 id = self ? top : YamlTree.NextPreorder(mNodes.Ptr, top, top, true);
		for (; id != 0; id = YamlTree.NextPreorder(mNodes.Ptr, top, id, true))
		{
			if (mNodes[id].mAnchor != 0 && mNodes[id].mKind != .Alias)
				return true;
		}
		return false;
	}

	/// Aliases to removed nodes (a duplicate key's dropped entry, an edit's removal): the first, in
	/// document order, becomes a copy of its node with the anchor, and the later ones refer to the copy.
	internal void ReviveAliases()
	{
		if (mRoot == 0)
			return;
		Dictionary<uint32, uint32> copies = null;
		// (A block: the dictionary is created later)
		defer { delete copies; }
		for (uint32 id = mRoot; id != 0; id = YamlTree.NextPreorder(mNodes.Ptr, mRoot, id, true))
		{
			uint32 target = mNodes[id].mTarget;
			if (mNodes[id].mKind != .Alias || !mNodes[target].IsRemoved)
				continue;
			if (copies == null)
				copies = new .();
			if (copies.TryGetValue(target, let copy))
			{
				mNodes[id].mTarget = copy;
				if (mNodes[id].mAnchor != mNodes[copy].mAnchor)
				{
					mNodes[id].mAnchor = mNodes[copy].mAnchor;
					MarkChanged(id, .Changed);
				}
				continue;
			}
			uint32 name = mNodes[id].mAnchor;
			CopyNode(id, target, copies);
			if (mNodes[id].mAnchor == 0)
				mNodes[id].mAnchor = name;
			for (uint32 from = YamlTree.NextPreorder(mNodes.Ptr, target, target, true); from != 0; from = YamlTree.NextPreorder(mNodes.Ptr, target, from, true))
			{
				uint32 node = NewNode(mNodes[from].mKind);
				CopyNode(node, from, copies);
				Append(copies[mNodes[from].mParent], node);
			}
		}
	}

	/// Makes `id` (an alias or a new node, without children) what `source` is, without its children;
	/// an alias inside a copied subtree refers to the copy of its node.
	void CopyNode(uint32 id, uint32 source, Dictionary<uint32, uint32> copies)
	{
		YamlNodeRecord from = mNodes[source];
		if (from.mKind == .Scalar)
			SetText(id, from.Text, from.mStyle);
		else if (from.mKind == .Alias)
		{
			SetText(id, "", .Plain);
			mNodes[id].mKind = .Alias;
			mNodes[id].mTarget = copies.TryGetValue(from.mTarget, let copy) ? copy : from.mTarget;
		}
		else
		{
			SetCollection(id, from.mKind);
			mNodes[id].mFlags |= from.mFlags & (.Flow | .Merge);
		}
		mNodes[id].mTag = from.mTag;
		mNodes[id].mAnchor = from.mAnchor;
		copies[source] = id;
	}

	/// Makes `id` a scalar with `text` written in `style` (its tag kept).
	internal void SetText(uint32 id, StringView text, YamlScalarStyle style)
	{
		RemoveChildren(id);
		ref YamlNodeRecord record = ref mNodes[id];
		if (record.mKind == .Alias)
		{
			record.mAnchor = 0;
			record.mTarget = 0;
		}
		record.mKind = .Scalar;
		record.mText = text.IsEmpty ? "" : mText.Copy(text).Ptr;
		record.mLength = (int32)text.Length;
		record.mStyle = style;
		record.mFlags &= ~(.Resolved | .Flow);
		MarkChanged(id, .Changed);
	}

	/// Makes `id` an empty mapping or sequence (block style, its tag and anchor kept).
	internal void SetCollection(uint32 id, YamlNodeKind kind)
	{
		RemoveChildren(id);
		ref YamlNodeRecord record = ref mNodes[id];
		if (record.mKind == .Alias)
		{
			record.mAnchor = 0;
			record.mTarget = 0;
		}
		record.mKind = kind;
		record.mText = "";
		record.mLength = 0;
		record.mStyle = .Plain;
		record.mFlags &= ~(.Resolved | .Flow);
		// A standard tag of the other kind of collection (`!!seq` on what is now a mapping) goes
		if (record.mTag != 0)
		{
			StringView tag = mNames[record.mTag];
			bool mappingTag = tag == "tag:yaml.org,2002:map" || tag == "tag:yaml.org,2002:set";
			bool sequenceTag = tag == "tag:yaml.org,2002:seq" || tag == "tag:yaml.org,2002:omap" || tag == "tag:yaml.org,2002:pairs";
			if ((kind == .Mapping && sequenceTag) || (kind == .Sequence && mappingTag))
				record.mTag = 0;
		}
		MarkChanged(id, .Changed);
	}

	/// Links `child` (a new node, or a new key and its value) last under `parent`.
	internal void Append(uint32 parent, uint32 child)
	{
		YamlTree.LinkLast(mNodes.Ptr, parent, child);
		MarkChanged(parent, .ChildrenChanged);
	}

	/// Links `child` before or after `sibling`.
	internal void LinkBeside(uint32 sibling, uint32 child, bool after)
	{
		if (after)
			YamlTree.LinkAfter(mNodes.Ptr, sibling, child);
		else
			YamlTree.LinkBefore(mNodes.Ptr, sibling, child);
		MarkChanged(mNodes[child].mParent, .ChildrenChanged);
	}

	/// Removes an entry: `first` to `last` (a sequence item, or a key and its value).
	internal void RemoveEntry(uint32 first, uint32 last)
	{
		uint32 parent = mNodes[first].mParent;
		RemoveSource(parent, first, last);
		bool anchors = HasAnchors(first) || (last != first && HasAnchors(last));
		if (last != first)
			YamlTree.RemoveSubtree(mNodes.Ptr, last);
		YamlTree.RemoveSubtree(mNodes.Ptr, first);
		MarkChanged(parent, .ChildrenChanged);
		if (anchors)
			ReviveAliases();
	}

	/// An anchor name no node has (`id001`, ...), for an alias to a node without one.
	internal uint32 NewAnchorName()
	{
		let used = scope HashSet<uint32>();
		for (int i = 1; i < mNodes.Count; i++)
		{
			if (mNodes[i].mAnchor != 0)
				used.Add(mNodes[i].mAnchor);
		}
		for (int n = 1; ; n++)
		{
			let name = scope String()..AppendF("id{:D3}", n);
			uint32 existing = mNames != null ? mNames.Find(name) : 0;
			if (existing == 0 || !used.Contains(existing))
				return Names.Intern(name);
		}
	}

	/// @brief Make the document hold only a new root: an empty node (null) to set. Its source is dropped:
	/// it writes normalized.
	/// @return The root.
	public YamlNode CreateRoot()
	{
		Clear();
		mRoot = NewNode(.Scalar);
		return .(this, mRoot);
	}
}

/// Changing nodes. Setters change the node in place and return it; aliases are replaced, not followed
/// (`SetString` on `*a` makes it a scalar). Structure methods act on the collection itself (through an
/// alias, on the anchored node) and return the new node. In a document read with PreserveStyle, the
/// rest of the source is kept as written: see YamlReadConfig.PreserveStyle.
extension YamlNode
{
	/// @brief Make the node the string `value`: written plain when that reads back as the same string,
	/// else quoted (a quoted node keeps its quotes); its tag is removed.
	/// @param value The string (UTF-8).
	/// @return The node.
	public YamlNode SetString(StringView value)
	{
		if (!IsValid)
			return this;
		YamlScalarStyle old = Record.mKind == .Scalar ? Record.mStyle : .Plain;
		Record.mTag = 0;
		mDocument.SetText(mId, value, YamlDocument.StringStyle(value, old));
		return this;
	}

	/// @brief Make the node the integer `value` (plain decimal); its tag is removed.
	/// @param value The integer.
	/// @return The node.
	public YamlNode SetInt(int64 value)
	{
		return SetPlain(scope String()..Append(value));
	}

	/// @brief Make the node the float `value` (`1.0`, `1.5e-07`, `.inf`, `-.inf`, `.nan`: floats under the
	/// Core schema and YAML 1.1); its tag is removed.
	/// @param value The float.
	/// @return The node.
	public YamlNode SetDouble(double value)
	{
		let text = scope String();
		if (value.IsNaN)
			text.Append(".nan");
		else if (value.IsInfinity)
			text.Append(value > 0 ? ".inf" : "-.inf");
		else
			ShortestDouble.Append(text, value, .() { mNotation = .EcmaScript, mFraction = .Mantissa, mExponentPlus = true });
		return SetPlain(text);
	}

	/// @brief Make the node `true` or `false`; its tag is removed.
	/// @param value The boolean.
	/// @return The node.
	public YamlNode SetBool(bool value)
	{
		return SetPlain(value ? "true" : "false");
	}

	/// @brief Make the node `null`; its tag is removed.
	/// @return The node.
	public YamlNode SetNull()
	{
		return SetPlain("null");
	}

	YamlNode SetPlain(StringView text)
	{
		if (!IsValid)
			return this;
		Record.mTag = 0;
		mDocument.SetText(mId, text, .Plain);
		return this;
	}

	/// @brief Make the node a scalar written as `text` in `style`, its tag kept: the text is taken as it
	/// is (a plain `0x1F` is an integer under the Core schema).
	/// @param text The scalar's content (UTF-8).
	/// @param style How it is written (a style that cannot hold it falls back to quotes).
	/// @return The node.
	public YamlNode SetScalar(StringView text, YamlScalarStyle style = .Plain)
	{
		if (IsValid)
			mDocument.SetText(mId, text, style);
		return this;
	}

	/// @brief Make the node an empty mapping (block style), its tag and anchor kept.
	/// @return The node.
	public YamlNode SetMapping()
	{
		if (IsValid)
			mDocument.SetCollection(mId, .Mapping);
		return this;
	}

	/// @brief Make the node an empty sequence (block style), its tag and anchor kept.
	/// @return The node.
	public YamlNode SetSequence()
	{
		if (IsValid)
			mDocument.SetCollection(mId, .Sequence);
		return this;
	}

	/// @brief Make the node an alias of `target`, which gets an anchor (`id001`, ...) if it has none. The
	/// target must come before the alias in the document (YAML defines anchors before their aliases).
	/// @param target A node of the same document, not an alias.
	/// @return The node, or an invalid handle if `target` cannot be aliased.
	public YamlNode SetAlias(YamlNode target)
	{
		if (!IsValid || !target.IsValid || target.mDocument != mDocument || target.Kind == .Alias || target.mId == mId)
			return default;
		ref YamlNodeRecord targetRecord = ref mDocument.mNodes[target.mId];
		if (targetRecord.mAnchor == 0)
		{
			targetRecord.mAnchor = mDocument.NewAnchorName();
			mDocument.MarkChanged(target.mId, .Changed);
		}
		uint32 name = mDocument.mNodes[target.mId].mAnchor;
		mDocument.SetText(mId, "", .Plain);
		ref YamlNodeRecord record = ref Record;
		record.mKind = .Alias;
		record.mAnchor = name;
		record.mTarget = target.mId;
		record.mTag = 0;
		return this;
	}

	/// @brief Set the node's tag (`tag:yaml.org,2002:str` is written `!!str`); empty removes it.
	/// @param tag The tag.
	/// @return The node.
	public YamlNode SetTag(StringView tag)
	{
		if (!IsValid || Record.mKind == .Alias)
			return this;
		Record.mTag = tag.IsEmpty ? 0 : mDocument.Names.Intern(tag);
		Record.mFlags &= ~.Resolved;
		mDocument.MarkChanged(mId, .Changed);
		return this;
	}

	/// @brief Set the node's anchor (aliases written later refer to it); empty removes it.
	/// @param anchor The anchor name (no white space or flow indicators).
	/// @return The node.
	public YamlNode SetAnchor(StringView anchor)
	{
		if (!IsValid || Record.mKind == .Alias)
			return this;
		Record.mAnchor = anchor.IsEmpty ? 0 : mDocument.Names.Intern(anchor);
		mDocument.MarkChanged(mId, .Changed);
		return this;
	}

	/// @brief Write a collection in block or flow style.
	/// @param style The style.
	/// @return The node.
	public YamlNode SetCollectionStyle(YamlCollectionStyle style)
	{
		if (!IsValid || (Record.mKind != .Mapping && Record.mKind != .Sequence))
			return this;
		if (style == .Flow)
			Record.mFlags |= .Flow;
		else
			Record.mFlags &= ~.Flow;
		mDocument.MarkChanged(mId, .Changed);
		return this;
	}

	// Structure

	/// The collection this node is (through an alias), if it is a `kind`.
	uint32 CollectionOf(YamlNodeKind kind)
	{
		if (!IsValid)
			return 0;
		uint32 id = mDocument.Follow(mId);
		return mDocument.mNodes[id].mKind == kind ? id : 0;
	}

	/// @brief Append an entry to a sequence: an empty node (null) to set.
	/// @return The new entry, or invalid if the node is not a sequence.
	public YamlNode Add()
	{
		uint32 sequence = CollectionOf(.Sequence);
		if (sequence == 0)
			return default;
		uint32 id = mDocument.NewNode(.Scalar);
		mDocument.Append(sequence, id);
		return .(mDocument, id);
	}

	/// @brief Append an entry to a mapping: the key `key` (a string) and an empty value (null) to set.
	/// Duplicate keys are not checked (Set finds an existing one).
	/// @param key The key.
	/// @return The new value, or invalid if the node is not a mapping.
	public YamlNode Add(StringView key)
	{
		uint32 mapping = CollectionOf(.Mapping);
		if (mapping == 0)
			return default;
		uint32 keyId = mDocument.NewString(key);
		uint32 value = mDocument.NewNode(.Scalar);
		mDocument.Append(mapping, keyId);
		mDocument.Append(mapping, value);
		return .(mDocument, value);
	}

	/// @brief A mapping's value for the scalar key `key` (as the indexer finds it), or a new entry for
	/// it.
	/// @param key The key.
	/// @return The value, or invalid if the node is not a mapping.
	public YamlNode Set(StringView key)
	{
		let existing = this[key];
		if (existing.IsValid)
			return existing;
		return Add(key);
	}

	/// The entry this node is in: a sequence item, or a mapping's key and value.
	bool EntryOf(out uint32 first, out uint32 last, out bool mapping)
	{
		first = 0;
		last = 0;
		mapping = false;
		if (!IsValid || Record.mParent == 0)
			return false;
		mapping = mDocument.mNodes[Record.mParent].mKind == .Mapping;
		if (!mapping)
		{
			first = mId;
			last = mId;
			return true;
		}
		first = mDocument.IsKeyNode(mId) ? mId : Record.mPrev;
		last = mDocument.mNodes[first].mNext;
		return last != 0;
	}

	/// @brief Insert an empty item (null) before this sequence item.
	/// @return The new item, or invalid if the node is not in a sequence.
	public YamlNode InsertBefore() => InsertItem(false);

	/// @brief Insert an empty item (null) after this sequence item.
	/// @return The new item, or invalid if the node is not in a sequence.
	public YamlNode InsertAfter() => InsertItem(true);

	YamlNode InsertItem(bool after)
	{
		if (!EntryOf(let first, let last, let mapping) || mapping)
			return default;
		uint32 id = mDocument.NewNode(.Scalar);
		mDocument.LinkBeside(after ? last : first, id, after);
		return .(mDocument, id);
	}

	/// @brief Insert an entry with the key `key` before the entry this node (a key or a value) is in.
	/// @param key The key.
	/// @return The new value (null, to set), or invalid if the node is not in a mapping.
	public YamlNode InsertBefore(StringView key) => InsertEntry(key, false);

	/// @brief Insert an entry with the key `key` after the entry this node (a key or a value) is in.
	/// @param key The key.
	/// @return The new value (null, to set), or invalid if the node is not in a mapping.
	public YamlNode InsertAfter(StringView key) => InsertEntry(key, true);

	YamlNode InsertEntry(StringView key, bool after)
	{
		if (!EntryOf(let first, let last, let mapping) || !mapping)
			return default;
		uint32 keyId = mDocument.NewString(key);
		uint32 value = mDocument.NewNode(.Scalar);
		if (after)
		{
			mDocument.LinkBeside(last, keyId, true);
			mDocument.LinkBeside(keyId, value, true);
		}
		else
		{
			mDocument.LinkBeside(first, keyId, false);
			mDocument.LinkBeside(first, value, false);
		}
		return .(mDocument, value);
	}

	/// @brief Remove the entry this node is in: a sequence item, or a mapping entry (given its key or its
	/// value). In a PreserveStyle document its lines go, with the comments right above it.
	/// @return Whether something was removed (not the root).
	public bool Remove()
	{
		if (!EntryOf(let first, let last, ?))
			return false;
		mDocument.RemoveEntry(first, last);
		return true;
	}

	/// @brief Remove a mapping's entry for the scalar key `key` (the first, as the indexer finds it).
	/// @param key The key.
	/// @return Whether it was there.
	public bool RemoveKey(StringView key)
	{
		let value = this[key];
		return value.IsValid && value.Remove();
	}

	/// @brief Change the key of the mapping entry this node (a key or a value) is in to the string `key`.
	/// @param key The new key.
	/// @return The node.
	public YamlNode Rename(StringView key)
	{
		if (EntryOf(let first, ?, let mapping) && mapping)
			YamlNode(mDocument, first).SetString(key);
		return this;
	}

	// Comments (documents read with YamlReadConfig.PreserveStyle: others keep none)

	/// @brief The comment lines right above this node's entry (a sequence item, or a mapping entry given
	/// its key or value; no blank line between), each line's text after `#` and a space, `\n` between.
	/// @param output The string to append to.
	/// @return Whether there are any.
	public bool TryGetCommentBefore(String output) => IsValid && mDocument.GetComment(mId, true, output);

	/// @brief The comment after this node's entry, at the end of the line where it ends, without `# `.
	/// @param output The string to append to.
	/// @return Whether there is one.
	public bool TryGetComment(String output) => IsValid && mDocument.GetComment(mId, false, output);

	/// @brief Set the comment lines above this node's entry (`\n` between lines; empty removes them).
	/// They move and go with the entry.
	/// @param comment The text, without `#`.
	/// @return Whether it was set: the document preserves its style, and the text is printable.
	public bool SetCommentBefore(StringView comment)
	{
		if (!IsValid || !mDocument.PreservesStyle || Record.mParent == 0 || !IsCommentText(comment, true))
			return false;
		mDocument.SetComment(mId, true, comment);
		return true;
	}

	/// @brief Set the comment after this node's entry, at the end of its last line (empty removes it). An
	/// entry that ends in a block scalar (or a multi-line string) has no room for one: it is not written.
	/// @param comment The text, one line, without `#`.
	/// @return Whether it was set: the document preserves its style, and the text is one printable line.
	public bool SetComment(StringView comment)
	{
		if (!IsValid || !mDocument.PreservesStyle || Record.mParent == 0 || !IsCommentText(comment, false))
			return false;
		mDocument.SetComment(mId, false, comment);
		return true;
	}

	/// Printable text (lines when `lines`) that a comment can hold.
	static bool IsCommentText(StringView text, bool lines)
	{
		if (!YamlWriter.IsValidUtf8(text))
			return false;
		int i = 0;
		while (i < text.Length)
		{
			if (text[i] == '\n' && lines)
			{
				i++;
				continue;
			}
			if (!YamlWriter.IsSafe(YamlWriter.Next(text, ref i)))
				return false;
		}
		return true;
	}

	/// @brief A mapping value's key (invalid for anything else).
	public YamlNode KeyNode => EntryOf(let first, ?, let mapping) && mapping && first != mId ? .(mDocument, first) : default;

	/// @brief A mapping key's value (invalid for anything else).
	public YamlNode ValueNode => EntryOf(let first, let last, let mapping) && mapping && first == mId ? .(mDocument, last) : default;
}
