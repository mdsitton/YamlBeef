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
			AnchorsGone();
	}

	/// Nodes with anchors were removed.
	void AnchorsGone()
	{
		mLeaveOutDropped = true;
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

	/// Aliases to removed nodes (a duplicate key's dropped entry, an edit's removal), or to `unanchored`: the
	/// first, in document order, becomes a copy of its node with the anchor, and the later ones refer to the
	/// copy.
	internal void ReviveAliases(uint32 unanchored = 0)
	{
		if (mRoot == 0)
			return;
		Dictionary<uint32, uint32> copies = null;
		// (A block: the dictionary is created later)
		defer { delete copies; }
		for (uint32 id = mRoot; id != 0; id = YamlTree.NextPreorder(mNodes.Ptr, mRoot, id, true))
		{
			uint32 target = mNodes[id].mTarget;
			if (mNodes[id].mKind != .Alias || !(mNodes[target].IsRemoved || (unanchored != 0 && target == unanchored)))
				continue;
			if (copies == null)
				copies = new .();
			if (copies.TryGetValue(target, let copy))
			{
				Retarget(id, copy);
				continue;
			}
			uint32 name = mNodes[id].mAnchor;
			CopyNode(id, target, copies);
			if (mNodes[id].mAnchor == 0)
				mNodes[id].mAnchor = name;
			uint32 from = YamlTree.NextPreorder(mNodes.Ptr, target, target, true);
			while (from != 0)
			{
				uint32 node;
				bool copied = copies.TryGetValue(from, var earlier);
				if (!copied && mNodes[from].mAnchor != 0 && mNodes[from].mKind != .Alias && !mNodes[from].IsRemoved)
				{
					// (Its anchor stays with it)
					copied = true;
					earlier = from;
				}
				if (copied)
				{
					// A node inside it that an alias before this one revived: an alias to that copy, so that
					// nothing is copied twice (a hundred anchors inside one another would be, a hundred times)
					node = NewNode(.Alias);
					mNodes[node].mTarget = earlier;
					mNodes[node].mAnchor = mNodes[earlier].mAnchor;
				}
				else
				{
					node = NewNode(mNodes[from].mKind);
					CopyNode(node, from, copies);
				}
				Append(copies[mNodes[from].mParent], node);
				from = YamlTree.NextPreorder(mNodes.Ptr, target, from, !copied);
			}
		}
	}

	/// Makes the alias `id` refer to `target`, by its anchor's name.
	void Retarget(uint32 id, uint32 target)
	{
		ref YamlNodeRecord record = ref mNodes[id];
		record.mTarget = target;
		if (record.mAnchor != mNodes[target].mAnchor)
		{
			record.mAnchor = mNodes[target].mAnchor;
			MarkChanged(id, .Changed);
		}
	}

	/// The aliases of `target` appended to `output`, in document order.
	void AliasesOf(uint32 target, List<uint32> output)
	{
		if (mRoot == 0)
			return;
		for (uint32 id = mRoot; id != 0; id = YamlTree.NextPreorder(mNodes.Ptr, mRoot, id, true))
		{
			if (mNodes[id].mKind == .Alias && mNodes[id].mTarget == target)
				output.Add(id);
		}
	}

	/// Whether `first` comes before `second` in the document, neither inside the other: only then can the
	/// second be an alias of the first.
	bool ComesBefore(uint32 first, uint32 second)
	{
		// (Nodes that were read are numbered in document order, and none is moved)
		if (!mNodes[first].mFlags.HasFlag(.New) && !mNodes[second].mFlags.HasFlag(.New))
			return first < second;
		uint32 a = first;
		uint32 b = second;
		int depthA = 0;
		for (uint32 p = mNodes[a].mParent; p != 0; p = mNodes[p].mParent)
			depthA++;
		int depthB = 0;
		for (uint32 p = mNodes[b].mParent; p != 0; p = mNodes[p].mParent)
			depthB++;
		for (; depthA > depthB; depthA--)
			a = mNodes[a].mParent;
		for (; depthB > depthA; depthB--)
			b = mNodes[b].mParent;
		if (a == b)
			return false;
		while (mNodes[a].mParent != mNodes[b].mParent)
		{
			a = mNodes[a].mParent;
			b = mNodes[b].mParent;
		}
		// From the second back and on at once: near siblings are found soon
		uint32 back = mNodes[b].mPrev;
		uint32 on = mNodes[b].mNext;
		while (back != 0 || on != 0)
		{
			if (back == a)
				return true;
			if (on == a)
				return false;
			if (back != 0)
				back = mNodes[back].mPrev;
			if (on != 0)
				on = mNodes[on].mNext;
		}
		return false;
	}

	/// Makes `id` an alias of `target` (YamlNode.SetAlias). @return Whether it can be one.
	internal bool SetAlias(uint32 id, uint32 target)
	{
		// A node that comes later, or that is inside this one, has no anchor before the alias; one this node
		// is inside does (a cycle)
		if (mNodes[target].mKind == .Alias || target == id || YamlTree.IsSelfOrAncestor(mNodes.Ptr, id, target) ||
			!(YamlTree.IsSelfOrAncestor(mNodes.Ptr, target, id) || ComesBefore(target, id)))
			return false;
		// Aliases of this node refer to what it is now: the target
		let aliases = scope List<uint32>();
		if (mNodes[id].mAnchor != 0 && mNodes[id].mKind != .Alias)
			AliasesOf(id, aliases);
		if (mNodes[target].mAnchor == 0 || (mRepeatedAnchors && IsShadowed(target, aliases.IsEmpty ? id : aliases.Back, id)))
			SetAnchor(target, NewAnchorName(), true);
		mLeaveOutDropped = true;
		SetText(id, "", .Plain);
		ref YamlNodeRecord record = ref mNodes[id];
		record.mKind = .Alias;
		record.mAnchor = mNodes[target].mAnchor;
		record.mTarget = target;
		record.mTag = 0;
		for (let alias in aliases)
		{
			if (!mNodes[alias].IsRemoved)
				Retarget(alias, target);
		}
		return true;
	}

	/// Whether a node between `target` and `last` (which comes later), other than `replaced`, has the
	/// target's anchor name: an alias at `last` would refer to that one.
	bool IsShadowed(uint32 target, uint32 last, uint32 replaced)
	{
		uint32 name = mNodes[target].mAnchor;
		for (uint32 id = YamlTree.NextPreorder(mNodes.Ptr, mRoot, target, true); id != 0 && id != last; id = YamlTree.NextPreorder(mNodes.Ptr, mRoot, id, id != replaced))
		{
			if (mNodes[id].mAnchor == name && mNodes[id].mKind != .Alias && id != replaced)
				return true;
		}
		return false;
	}

	/// Gives `id` the anchor `name` (0: none; `unused`: no node has it), its aliases with it
	/// (YamlNode.SetAnchor). @return Whether it can have it.
	internal bool SetAnchor(uint32 id, uint32 name, bool unused)
	{
		uint32 old = mNodes[id].mAnchor;
		if (old == name)
			return true;
		let aliases = scope List<uint32>();
		if (old != 0)
			AliasesOf(id, aliases);
		if (name == 0)
		{
			// Without the anchor its aliases are copies of it (the first, with the anchor, and aliases of
			// that); one inside the node cannot be
			for (let alias in aliases)
			{
				if (YamlTree.IsSelfOrAncestor(mNodes.Ptr, id, alias))
					return false;
			}
		}
		else if (!unused && HasNamesake(id, name, let aliased))
		{
			if (aliased || !aliases.IsEmpty)
				return false;
			mRepeatedAnchors = true;
		}
		mLeaveOutDropped |= old != 0;
		mNodes[id].mAnchor = name;
		MarkProperties(id, false);
		if (aliases.IsEmpty)
			return true;
		if (name == 0)
		{
			ReviveAliases(id);
			return true;
		}
		for (let alias in aliases)
			Retarget(alias, id);
		return true;
	}

	/// Whether another node has the anchor `name` (and, `aliased`, aliases): of two nodes of one name, an
	/// alias refers to the last one before it.
	bool HasNamesake(uint32 id, uint32 name, out bool aliased)
	{
		aliased = false;
		bool found = false;
		for (uint32 other = mRoot; other != 0; other = YamlTree.NextPreorder(mNodes.Ptr, mRoot, other, true))
		{
			ref YamlNodeRecord record = ref mNodes[other];
			if (record.mAnchor != name || other == id)
				continue;
			if (record.mKind != .Alias)
				found = true;
			else if (record.mTarget != id)
				aliased = true;
		}
		return found;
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
		record.mFlags &= ~(.Resolved | .Flow | .Merge | .NotUtf8);
		if (!YamlWriter.IsValidUtf8(text))
			record.mFlags |= .NotUtf8;
		// (A plain `<<` set as a key is a merge key)
		if (mMergeKeys && record.mParent != 0 && mNodes[record.mParent].mKind == .Mapping && IsKeyNode(id) && IsMergeKey(id))
			mNodes[record.mParent].mFlags |= .Merge;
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
		record.mFlags &= ~(.Resolved | .Flow | .Merge | .NotUtf8);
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

	/// Links `child` (a new node: an item, or a mapping's key and then its value) last under `parent`.
	internal void Append(uint32 parent, uint32 child)
	{
		YamlTree.LinkLast(mNodes.Ptr, parent, child);
		if (mNodes[parent].mKind == .Mapping && (mNodes[parent].mCount & 1) == 0)
			mNodes[child].mFlags |= .Value;
		MarkChanged(parent, .ChildrenChanged);
	}

	/// Links `child` before or after `sibling`; `value`: as a mapping's value.
	internal void LinkBeside(uint32 sibling, uint32 child, bool after, bool value = false)
	{
		if (value)
			mNodes[child].mFlags |= .Value;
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
			AnchorsGone();
	}

	/// The last number NewAnchorName gave.
	internal int mAnchorNumber;
	/// Two nodes may have an anchor of the same name (an alias refers to the last one before it).
	internal bool mRepeatedAnchors;

	/// An anchor name the document has not used (`id001`, ...), for an alias to a node without one.
	internal uint32 NewAnchorName()
	{
		while (true)
		{
			let name = scope String()..AppendF("id{:D3}", ++mAnchorNumber);
			if (Names.Find(name) == 0)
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

	/// @brief Make the node an alias of `target`, which gets an anchor (`id001`, ...) if it has none.
	/// Aliases of this node refer to `target` then too.
	/// @param target A node of the same document, not an alias, that comes before this one (YAML defines
	/// anchors before their aliases) or that this one is inside.
	/// @return The node, or an invalid handle if it cannot be an alias of `target` (nothing changes then).
	public YamlNode SetAlias(YamlNode target)
	{
		if (!IsValid || !target.IsValid || target.mDocument != mDocument || !mDocument.SetAlias(mId, target.mId))
			return default;
		return this;
	}

	/// @brief Set the node's tag (`tag:yaml.org,2002:str` is written `!!str`); empty removes it.
	/// @param tag The tag: a local one (`!name`) or a URI (writing fails for any other).
	/// @return The node.
	public YamlNode SetTag(StringView tag)
	{
		if (!IsValid || Record.mKind == .Alias)
			return this;
		Record.mTag = tag.IsEmpty ? 0 : mDocument.Names.Intern(tag);
		Record.mFlags &= ~.Resolved;
		mDocument.MarkProperties(mId, true);
		return this;
	}

	/// @brief Set the node's anchor; its aliases refer to it by the new name. Empty removes it: the first
	/// alias of the node, if there are any, becomes a copy of it with the anchor, for the others.
	/// @param anchor The anchor name (no white space or flow indicators).
	/// @return The node, or an invalid handle if it cannot have the anchor (nothing changes then): another
	/// node has that name, and one of the two has aliases (which would refer to the wrong one); or it is to
	/// lose an anchor that an alias inside it refers to.
	public YamlNode SetAnchor(StringView anchor)
	{
		if (!IsValid || Record.mKind == .Alias)
			return this;
		bool unused = anchor.IsEmpty || mDocument.Names.Find(anchor) == 0;
		if (!mDocument.SetAnchor(mId, anchor.IsEmpty ? 0 : mDocument.Names.Intern(anchor), unused))
			return default;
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

	/// @brief A mapping's own value for the scalar key `key`, or a new entry for it: one that the mapping
	/// only has through a merge key (`<<: *base`) is another mapping's, and the new entry overrides it.
	/// @param key The key.
	/// @return The value, or invalid if the node is not a mapping.
	public YamlNode Set(StringView key)
	{
		uint32 own = OwnEntry(key);
		return own != 0 ? .(mDocument, mDocument.mNodes[own].mNext) : Add(key);
	}

	/// The first key of this mapping that is a scalar with the content `key`, merge keys' entries not
	/// among them; 0 if there is none.
	uint32 OwnEntry(StringView key)
	{
		uint32 mapping = CollectionOf(.Mapping);
		if (mapping == 0)
			return 0;
		uint32 next = 0;
		for (uint32 id = mDocument.mNodes[mapping].mFirstChild; id != 0; id = next)
		{
			uint32 value = mDocument.mNodes[id].mNext;
			if (value == 0)
				break;
			next = mDocument.mNodes[value].mNext;
			ref YamlNodeRecord record = ref mDocument.mNodes[mDocument.Follow(id)];
			if (record.mKind == .Scalar && record.Text == key)
				return id;
		}
		return 0;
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
			mDocument.LinkBeside(keyId, value, true, true);
		}
		else
		{
			mDocument.LinkBeside(first, keyId, false);
			mDocument.LinkBeside(first, value, false, true);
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

	/// @brief Remove a mapping's own entry for the scalar key `key` (the first): not one it only has
	/// through a merge key, which is another mapping's.
	/// @param key The key (`<<` for a merge key).
	/// @return Whether it was there.
	public bool RemoveKey(StringView key)
	{
		uint32 own = OwnEntry(key);
		return own != 0 && YamlNode(mDocument, own).Remove();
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
	/// @return Whether it was set: the document preserves its style, the text is printable, and there is a
	/// place for it. There is none in a flow collection or one written anew (SetMapping, ...), nor above the
	/// first entry on its collection's line (the `a` of `- a: 1`: set it above the item).
	public bool SetCommentBefore(StringView comment)
	{
		return IsValid && mDocument.PreservesStyle && Record.mParent != 0 && IsCommentText(comment, true) && mDocument.SetComment(mId, true, comment);
	}

	/// @brief Set the comment after this node's entry, at the end of its last line (empty removes it); one
	/// that ends in a block scalar has it on the scalar's first line (`a: |- # comment`).
	/// @param comment The text, one line, without `#`.
	/// @return Whether it was set: the document preserves its style, the text is one printable line, and
	/// there is a place for it (none in a flow collection or one written anew: SetMapping, ...).
	public bool SetComment(StringView comment)
	{
		return IsValid && mDocument.PreservesStyle && Record.mParent != 0 && IsCommentText(comment, false) && mDocument.SetComment(mId, false, comment);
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
