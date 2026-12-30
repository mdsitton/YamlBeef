using System;
using FormatCore;
using internal FormatCore;

namespace YamlBeef;

/// YAML's character rules for FormatCore's generic text code (cursors, line counting): nothing is
/// validated up front. Which characters are allowed depends on where they are (quoted scalars take any
/// non-C0 character, plain text and indicators only printable ones, a BOM only at a document's start),
/// so the reader checks UTF-8 and printability as it scans; errors then come in document order and are
/// the same from memory and from a stream. LF, CR and CRLF are the newlines (YAML 1.2 dropped NEL, LS
/// and PS as line breaks).
struct YamlText : ITextPolicy
{
	public static bool ValidatesUpFront
	{
		[Inline]
		get => false;
	}

	[Inline]
	public static bool IsPlainWord(uint64 word) => Swar.IsAscii(word);

	/// One test of the four words' high bits (explicit rather than relying on ITextPolicy's default
	/// method: Beef's comptime VM aborts with "OOB method reference" on inherited default interface
	/// methods).
	[Inline]
	public static bool IsPlainBlock(uint64 a, uint64 b, uint64 c, uint64 d) => ((a | b | c | d) & Swar.High) == 0;

	[Inline]
	public static bool AllowsAscii(uint8 b) => true;

	public static bool BansCodePoints
	{
		[Inline]
		get => false;
	}

	[Inline]
	public static bool AllowsCodePoint(uint32 cp) => true;

	public static void AppendBanned(String message, uint32 cp)
	{
		message.Append("The character ");
		Hex.AppendCodePointName(message, cp);
		message.Append(" is not allowed");
	}

	[Inline]
	public static int NewlineLength(char8* text, int pos, int end) => Utf8.AsciiNewlineLength(text, pos, end);

	[Inline]
	public static uint64 MayHoldNewline(uint64 word) => Swar.BytesBelow0E(word);

	public static bool OnlyAsciiNewlines
	{
		[Inline]
		get => true;
	}
}
