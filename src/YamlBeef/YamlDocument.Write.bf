using System;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// YAML output: the document normalized through YamlWriter.
extension YamlDocument
{
	/// @brief Append the document as YAML: read with YamlReadConfig.PreserveStyle, its source with the
	/// edits spliced in (byte for byte when unchanged); otherwise normalized (Write with options).
	/// @param output The string to append to.
	/// @return .Ok, or the writer's error.
	public Result<void, YamlParseError> Write(String output)
	{
		if (PreservesStyle)
			return WritePreserving(output);
		return Write(output, YamlWriteOptions());
	}

	/// @brief Append the document as YAML, normalized: block collections (empty ones `[]` and `{}`),
	/// scalars that resolve to a null, boolean or number written as they were (`0x1F` stays `0x1F`),
	/// strings written plain when that reads back as the same string, else as a literal block (several
	/// lines) or quoted; tags, anchors and aliases as read. Reading the output gives the same data.
	/// A document with no root writes nothing.
	/// @param output The string to append to.
	/// @param options The layout.
	/// @return .Ok, or the writer's error (the output then holds what was written before).
	public Result<void, YamlParseError> Write(String output, YamlWriteOptions options)
	{
		let writer = scope YamlWriter(output, options);
		WriteTo(writer);
		return writer.Finish();
	}

	/// The document's events into `writer` (nothing for a document with no root).
	internal void WriteTo(YamlWriter writer)
	{
		if (mRoot == 0)
			return;
		writer.StartDocument();
		WriteNode(writer, mRoot);
		writer.EndDocument();
	}

	/// The events of the subtree at `subtree` into `writer`, normalized (block collections, the writer's
	/// choice for strings); `keepStyles` keeps flow collections and quoted or block strings as they are
	/// (PreserveStyle's edits: a changed node keeps its style when it can).
	internal void WriteNode(YamlWriter writer, uint32 subtree, bool keepStyles = false)
	{
		let stack = scope GrowList<(uint32 node, uint32 next)>();
		uint32 node = subtree;
		while (true)
		{
			ref YamlNodeRecord record = ref mNodes[node];
			StringView anchor = record.mAnchor != 0 && record.mKind != .Alias ? mNames[record.mAnchor] : default;
			StringView tag = record.mTag != 0 ? mNames[record.mTag] : default;
			switch (record.mKind)
			{
			case .Mapping:
				writer.StartMapping(keepStyles && record.mFlags.HasFlag(.Flow) ? .Flow : .Block, anchor, tag);
				stack.Add((node, record.mFirstChild));
			case .Sequence:
				writer.StartSequence(keepStyles && record.mFlags.HasFlag(.Flow) ? .Flow : .Block, anchor, tag);
				stack.Add((node, record.mFirstChild));
			case .Alias:
				writer.Alias(mNames[record.mAnchor]);
			default:
				YamlWriteStyle style = ScalarStyle(node);
				if (keepStyles && style == .Auto && record.mStyle != .Plain)
					style = YamlWriter.StyleOf(record.mStyle);
				writer.Scalar(StringView(record.mText, record.mLength), style, anchor, tag);
			}
			if (writer.HasFailed)
				return;
			// The next node: the innermost open collection's next child, closing those that are done
			node = 0;
			while (!stack.IsEmpty)
			{
				ref (uint32 node, uint32 next) top = ref stack.Back;
				if (top.next != 0)
				{
					node = top.next;
					top.next = mNodes[node].mNext;
					break;
				}
				if (mNodes[top.node].mKind == .Mapping)
					writer.EndMapping();
				else
					writer.EndSequence();
				stack.PopBack();
			}
			if (node == 0)
				break;
		}
	}

	/// The style a scalar is written in when normalized: as it was when it resolves to anything but a
	/// string (a plain `123`, `~`, an empty node; a scalar invalid for its tag), the writer's choice for
	/// a string.
	YamlWriteStyle ScalarStyle(uint32 node)
	{
		ref YamlNodeRecord record = ref mNodes[node];
		// A merge key stays plain (a quoted `<<` is an ordinary key)
		if (IsMergeKey(node))
			return .Plain;
		let resolution = Resolution(node);
		if (resolution.mType == .String)
			return .Auto;
		return YamlWriter.StyleOf(record.mStyle);
	}
}

extension YamlStream
{
	/// @brief Append every document as YAML: read with YamlReadConfig.PreserveStyle, the source with each
	/// document's edits spliced in (byte for byte when unchanged); otherwise normalized.
	/// @param output The string to append to.
	/// @return .Ok, or the writer's error.
	public Result<void, YamlParseError> Write(String output)
	{
		if (mPreserving)
		{
			// (A stream of no documents is its comments and blank lines)
			if (mDocuments.IsEmpty)
				output.Append(mPreserveText);
			for (let document in mDocuments)
				Try!(document.WritePreserving(output));
			return .Ok;
		}
		return Write(output, YamlWriteOptions());
	}

	/// @brief Append every document as YAML, normalized (see YamlDocument.Write); the second and later
	/// start with `---`.
	/// @param output The string to append to.
	/// @param options The layout.
	/// @return .Ok, or the writer's error.
	public Result<void, YamlParseError> Write(String output, YamlWriteOptions options)
	{
		let writer = scope YamlWriter(output, options);
		for (let document in mDocuments)
		{
			document.WriteTo(writer);
			if (writer.HasFailed)
				break;
		}
		return writer.Finish();
	}
}
