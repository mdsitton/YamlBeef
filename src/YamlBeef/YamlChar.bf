using System;

namespace YamlBeef;

/// YAML's byte classes for the scanners' fast loops: a byte whose class has none of a loop's bits is
/// ordinary content there (copied or skipped as is), anything else is looked at one by one. Non-ASCII
/// bytes and controls are always in the slow path, where UTF-8 and printability are checked.
internal static class YamlChar
{
	/// Not ordinary in a block-context plain scalar: `:`, `#`, blanks, line breaks, controls, DEL,
	/// non-ASCII.
	public const uint8 Plain = 1;
	/// The flow indicators `,[]{}` (they also end a plain scalar in flow context).
	public const uint8 Flow = 2;
	/// Not ordinary in a double-quoted scalar: `"`, `\`, blanks, line breaks, controls, non-ASCII.
	public const uint8 Double = 4;
	/// Not ordinary in a single-quoted scalar: `'`, blanks, line breaks, controls, non-ASCII.
	public const uint8 Single = 8;
	/// Not ordinary in a block scalar's line or a comment: line breaks, controls but tab, DEL,
	/// non-ASCII.
	public const uint8 Line = 16;
	/// What a bracket scan stops at: brackets, quotes, `#`, line breaks.
	public const uint8 Bracket = 32;

	public static uint8[256] sClass = Build();

	/// A verbatim tag's content is a local tag (`!` and more) or a URI with a scheme.
	public static bool IsVerbatimTag(StringView content)
	{
		if (content.IsEmpty)
			return false;
		if (content[0] == '!')
			return content.Length > 1;
		if (!content[0].IsLetter)
			return false;
		for (int i = 1; i < content.Length; i++)
		{
			char8 c = content[i];
			if (c == ':')
				return true;
			if (!c.IsLetterOrDigit && c != '+' && c != '.' && c != '-')
				return false;
		}
		return false;
	}

	/// `text` for a message: a long one cut (between characters), with `...`.
	public static void AppendShortened(StringView text, String output)
	{
		if (text.Length <= 60)
		{
			output.Append(text);
			return;
		}
		int cut = 57;
		while (cut > 0 && ((uint8)text[cut] & 0xC0) == 0x80)
			cut--;
		output.Append(text.Substring(0, cut));
		output.Append("...");
	}

	static uint8[256] Build()
	{
		uint8[256] table = default;
		for (int i < 256)
		{
			uint8 bits = 0;
			if (i < 0x20 || i >= 0x7F)
			{
				bits = Plain | Double | Single;
				if (i != 0x09)
					bits |= Line;
				// DEL is content in quoted scalars, but not in plain or block ones
				if (i == 0x7F)
					bits = Plain | Line;
			}
			switch ((char8)i)
			{
			case ':': bits |= Plain;
			case '#': bits |= Plain | Bracket;
			case ' ': bits |= Plain | Double | Single;
			case '"': bits |= Double | Bracket;
			case '\\': bits |= Double;
			case '\'': bits |= Single | Bracket;
			case ',': bits |= Flow;
			case '[', ']', '{', '}': bits |= Flow | Bracket;
			case '\n', '\r': bits |= Bracket;
			default:
			}
			table[i] = bits;
		}
		return table;
	}
}
