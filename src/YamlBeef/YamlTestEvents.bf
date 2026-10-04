using System;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// @brief The yaml-test-suite's event notation (`test.event`): one line per event, as libyaml's
/// `run-parser-test-suite` prints it. For tests and debugging: comparing a reader's events with the
/// suite's, or with another implementation's.
public static class YamlTestEvents
{
	/// @brief Append the line of the reader's current event (without its line break): `+STR`, `+DOC
	/// ---`, `+MAP {} &a <tag>`, `=VAL &a <tag> :plain`, `=ALI *a`, ...
	/// @param reader The reader, after Next returned an event.
	/// @param output The string to append to.
	public static void Append(YamlReader reader, String output)
	{
		switch (reader.Event)
		{
		case .None:
			break;
		case .StreamStart:
			output.Append("+STR");
		case .StreamEnd:
			output.Append("-STR");
		case .DocumentStart:
			output.Append(reader.IsExplicit ? "+DOC ---" : "+DOC");
		case .DocumentEnd:
			output.Append(reader.IsExplicit ? "-DOC ..." : "-DOC");
		case .MappingStart:
			output.Append("+MAP");
			if (reader.CollectionStyle == .Flow)
				output.Append(" {}");
			AppendProperties(reader, output);
		case .MappingEnd:
			output.Append("-MAP");
		case .SequenceStart:
			output.Append("+SEQ");
			if (reader.CollectionStyle == .Flow)
				output.Append(" []");
			AppendProperties(reader, output);
		case .SequenceEnd:
			output.Append("-SEQ");
		case .Scalar:
			output.Append("=VAL");
			AppendProperties(reader, output);
			switch (reader.ScalarStyle)
			{
			case .Plain: output.Append(" :");
			case .SingleQuoted: output.Append(" '");
			case .DoubleQuoted: output.Append(" \"");
			case .Literal: output.Append(" |");
			case .Folded: output.Append(" >");
			}
			AppendEscaped(reader.Value, output);
		case .Alias:
			output.Append("=ALI *");
			output.Append(reader.Value);
		}
	}

	static void AppendProperties(YamlReader reader, String output)
	{
		AppendProperties(reader.Anchor, reader.Tag, output);
	}

	static void AppendProperties(StringView anchor, StringView tag, String output)
	{
		if (!anchor.IsEmpty)
		{
			output.Append(" &");
			output.Append(anchor);
		}
		if (!tag.IsEmpty)
		{
			output.Append(" <");
			output.Append(tag);
			output.Append('>');
		}
	}

	/// @brief Append the events of a document's nodes, one line each (with line breaks): `+DOC`, then the
	/// tree as the reader reported it (aliases as aliases, styles, anchors and tags as written), then
	/// `-DOC`. A document read from a stream gives the reader's events again (`YamlTester
	/// -document-events` checks it on every suite case).
	/// @param document The document.
	/// @param output The string to append to.
	public static void AppendDocument(YamlDocument document, String output)
	{
		output.Append(document.HasExplicitStart ? "+DOC ---\n" : "+DOC\n");
		if (document.mRoot != 0)
		{
			var walk = PreorderWalk<YamlNodeRecord>(document.mRoot);
			let nodes = document.mNodes.Ptr;
			while (walk.Next(nodes, let id, let leaving))
			{
				YamlNode node = .(document, id);
				ref YamlNodeRecord record = ref nodes[id];
				switch (record.mKind)
				{
				case .Mapping, .Sequence:
					bool mapping = record.mKind == .Mapping;
					if (leaving)
					{
						output.Append(mapping ? "-MAP\n" : "-SEQ\n");
						continue;
					}
					output.Append(mapping ? "+MAP" : "+SEQ");
					if (node.CollectionStyle == .Flow)
						output.Append(mapping ? " {}" : " []");
					AppendProperties(node.Anchor, node.Tag, output);
					output.Append('\n');
				case .Scalar:
					if (leaving)
						continue;
					output.Append("=VAL");
					AppendProperties(node.Anchor, node.Tag, output);
					switch (record.mStyle)
					{
					case .Plain: output.Append(" :");
					case .SingleQuoted: output.Append(" '");
					case .DoubleQuoted: output.Append(" \"");
					case .Literal: output.Append(" |");
					case .Folded: output.Append(" >");
					}
					AppendEscaped(record.Text, output);
					output.Append('\n');
				case .Alias:
					if (leaving)
						continue;
					output.Append("=ALI *");
					output.Append(node.Anchor);
					output.Append('\n');
				case .None:
					break;
				}
			}
		}
		output.Append(document.HasExplicitEnd ? "-DOC ...\n" : "-DOC\n");
	}

	/// @brief The events of a whole stream (`+STR`, each document's, `-STR`), with line breaks.
	/// @param stream The documents.
	/// @param output The string to append to.
	public static void AppendStream(YamlStream stream, String output)
	{
		output.Append("+STR\n");
		for (let document in stream.Documents)
			AppendDocument(document, output);
		output.Append("-STR\n");
	}

	/// The suite's escapes: `\\`, `\0`, `\b`, `\n`, `\r`, `\t`; every other character raw.
	static void AppendEscaped(StringView value, String output)
	{
		int runStart = 0;
		for (int i < value.Length)
		{
			StringView escape;
			switch (value[i])
			{
			case '\\': escape = "\\\\";
			case '\0': escape = "\\0";
			case '\b': escape = "\\b";
			case '\n': escape = "\\n";
			case '\r': escape = "\\r";
			case '\t': escape = "\\t";
			default: continue;
			}
			output.Append(value.Ptr + runStart, i - runStart);
			output.Append(escape);
			runStart = i + 1;
		}
		output.Append(value.Ptr + runStart, value.Length - runStart);
	}
}
