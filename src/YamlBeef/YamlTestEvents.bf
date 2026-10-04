using System;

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
		if (!reader.Anchor.IsEmpty)
		{
			output.Append(" &");
			output.Append(reader.Anchor);
		}
		if (!reader.Tag.IsEmpty)
		{
			output.Append(" <");
			output.Append(reader.Tag);
			output.Append('>');
		}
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
