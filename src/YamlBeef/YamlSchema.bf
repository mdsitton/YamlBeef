using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// @brief How untagged plain scalars (and the standard tags) resolve to types (YAML 1.2.2 chapter 10).
public enum YamlSchema : uint8
{
	/// @brief YAML 1.2's recommended schema (§10.3): `null`/`~`/empty, `true`/`false` in three cases,
	/// decimal, `0o` octal and `0x` hex integers (leading zeros are decimal: `017` is 17), floats with
	/// `.inf` and `.nan`; everything else is a string.
	Core,
	/// @brief The JSON schema (§10.2): only JSON's forms (`null`, `true`, `false`, JSON numbers) are not
	/// strings (`True` and the empty plain scalar are strings, as yaml-test-schema has it).
	Json,
	/// @brief The failsafe schema (§10.1): every scalar is a string; `!!null`, `!!bool`, `!!int` and
	/// `!!float` are invalid.
	Failsafe,
	/// @brief YAML 1.1's types (yaml.org/type): `yes`/`no`/`on`/`off`/`y`/`n` booleans, `0`-prefixed
	/// octal, `0b` binary, `_` separators, base-60 numbers (`1:20`). For files written for YAML 1.1
	/// readers (PyYAML); never the default.
	Yaml11
}

/// @brief What a node is once resolved under a schema.
public enum YamlValueType : uint8
{
	/// @brief A scalar whose content does not fit its tag (`!!int abc`), or a standard tag the schema
	/// does not have (`!!int 1` under Failsafe).
	Invalid,
	/// @brief `!!null`.
	Null,
	/// @brief `!!bool`.
	Bool,
	/// @brief `!!int`: an int64, a uint64 or (beyond 64 bits) a big integer kept as its digits.
	Int,
	/// @brief `!!float`, including ±infinity and NaN.
	Float,
	/// @brief `!!str`, and every scalar with a tag the schema does not resolve (`!local`, `!!binary`,
	/// the non-specific `!`): its text.
	String,
	/// @brief A sequence (whatever its tag).
	Sequence,
	/// @brief A mapping (whatever its tag).
	Mapping,
	/// @brief `!!timestamp` (YAML 1.1): a date (`2001-12-14`) or a date and time (`2001-12-14 21:59:43.10
	/// -5`): `YamlNode.TryGetTimestamp`. Implicit under YamlSchema.Yaml11 only, else by its tag.
	Timestamp,
	/// @brief `!!binary` (YAML 1.1): base64 text, white space ignored: `YamlNode.TryGetBinary`.
	Binary
}

/// @brief A YAML 1.1 timestamp's fields (`!!timestamp`): a date, or a date and time with an optional
/// fraction and zone.
public struct YamlTimestamp
{
	public int32 Year;
	public int32 Month;
	public int32 Day;
	/// @brief Whether there is a time of day (else the date alone).
	public bool HasTime;
	public int32 Hour;
	public int32 Minute;
	public int32 Second;
	/// @brief The fraction of the second, in nanoseconds (digits beyond nine dropped).
	public int32 Nanosecond;
	/// @brief Whether a zone was given (`Z`, `-5`, `+05:30`); none means local time.
	public bool HasZone;
	/// @brief The zone's offset from UTC in minutes (`-5` is -300).
	public int32 OffsetMinutes;

	/// @brief The timestamp as YAML 1.1 writes it: `2001-12-14`, or `2001-12-14T21:59:43.1-05:00` (the
	/// fraction without trailing zeros, `Z` for UTC, no zone for local time).
	/// @param output The string to append to.
	public override void ToString(String output)
	{
		output.AppendF("{:D4}-{:D2}-{:D2}", Year, Month, Day);
		if (!HasTime)
			return;
		output.AppendF("T{:D2}:{:D2}:{:D2}", Hour, Minute, Second);
		if (Nanosecond > 0)
		{
			let fraction = scope String()..AppendF("{:D9}", Nanosecond);
			while (fraction.EndsWith('0'))
				fraction.RemoveFromEnd(1);
			output.Append('.');
			output.Append(fraction);
		}
		if (!HasZone)
			return;
		if (OffsetMinutes == 0)
		{
			output.Append('Z');
			return;
		}
		int32 minutes = Math.Abs(OffsetMinutes);
		output.AppendF("{}{:D2}:{:D2}", OffsetMinutes < 0 ? '-' : '+', minutes / 60, minutes % 60);
	}
}

/// @brief What an integer holds.
public enum YamlIntKind : uint8
{
	/// @brief Fits int64.
	Int64,
	/// @brief 2^63 to 2^64 − 1: fits uint64 only.
	UInt64,
	/// @brief Beyond 64 bits: kept as its digits (YAML integers are arbitrary-sized, §10.2.1.3).
	Big
}

/// A scalar resolved under a schema. Int: mBits holds the int64 or uint64; for a big integer the
/// digits' radix, sign and offset in the scalar's text. Float: the double's bits. Bool: 0 or 1.
internal struct YamlResolution
{
	public YamlValueType mType;
	public YamlIntKind mIntKind;
	public uint64 mBits;

	[Inline]
	public static Self Of(YamlValueType type) => .() { mType = type };

	/// A big integer: radix (bits 0-7), negative (bit 8), the digits' offset in the text (bits 16-47).
	public static Self BigInt(uint32 radix, bool negative, int digitsStart)
	{
		Self result = .();
		result.mType = .Int;
		result.mIntKind = .Big;
		result.mBits = (uint64)radix | (negative ? 0x100UL : 0) | ((uint64)digitsStart << 16);
		return result;
	}

	public uint32 BigRadix => (uint32)(mBits & 0xFF);
	public bool BigNegative => (mBits & 0x100) != 0;
	public int BigDigitsStart => (int)((mBits >> 16) & 0xFFFFFFFF);
}

/// The schemas' resolution rules: the standard tags (`tag:yaml.org,2002:`) and, for untagged plain
/// scalars, each schema's regular expressions (spec-reference §10), hand-written over FormatCore's
/// number parsing. yaml-test-schema (test-yaml-schema.sh) is the oracle.
internal static class YamlResolver
{
	public const String TagPrefix = "tag:yaml.org,2002:";

	/// Resolves a scalar: `text` its content, `tag` its tag (empty: none), `plain` whether it was
	/// written plain (only untagged plain scalars are resolved implicitly; any other untagged scalar is
	/// a string, §3.3.2).
	public static YamlResolution Resolve(StringView text, StringView tag, bool plain, YamlSchema schema)
	{
		if (tag.IsEmpty)
			return plain ? Implicit(text, schema) : .Of(.String);
		if (!tag.StartsWith(TagPrefix))
			return .Of(.String);
		StringView name = tag.Substring(TagPrefix.Length);
		switch (name)
		{
		case "str":
			return .Of(.String);
		case "null", "bool", "int", "float":
			if (schema == .Failsafe)
				return .Of(.Invalid);
			YamlResolution result = default;
			bool valid;
			switch (name)
			{
			case "null": valid = TryNull(text, schema, out result);
			case "bool": valid = TryBool(text, schema, out result);
			case "int": valid = TryInt(text, schema, out result);
			default: valid = TryFloat(text, schema, out result);
			}
			return valid ? result : .Of(.Invalid);
		case "seq", "map", "set", "omap", "pairs":
			return .Of(.Invalid);
		case "timestamp":
			return TryTimestamp(text, ?) ? .Of(.Timestamp) : .Of(.Invalid);
		case "binary":
			return IsBase64(text) ? .Of(.Binary) : .Of(.Invalid);
		default:
			return .Of(.String);
		}
	}

	[Inline]
	static bool Digits(StringView text, ref int p, int min, int max, out int32 value)
	{
		value = 0;
		int start = p;
		while (p < text.Length && p - start < max && text[p].IsDigit)
			value = value * 10 + (text[p++] - '0');
		return p - start >= min;
	}

	/// A YAML 1.1 timestamp (yaml.org/type/timestamp): `yyyy-mm-dd`, or `yyyy-m-d` then `T`, `t` or
	/// blanks, `h:mm:ss`, an optional fraction, then optionally blanks and `Z` or `±h[:mm]`.
	public static bool TryTimestamp(StringView text, out YamlTimestamp value)
	{
		value = default;
		int p = 0;
		if (!Digits(text, ref p, 4, 4, out value.Year) || p >= text.Length || text[p++] != '-')
			return false;
		int monthStart = p;
		if (!Digits(text, ref p, 1, 2, out value.Month) || p >= text.Length || text[p++] != '-')
			return false;
		int dayStart = p;
		if (!Digits(text, ref p, 1, 2, out value.Day))
			return false;
		bool shortForm = dayStart - monthStart == 3 && p - dayStart == 2;
		if (value.Month < 1 || value.Month > 12 || value.Day < 1 || value.Day > DaysIn(value.Year, value.Month))
			return false;
		if (p == text.Length)
			return shortForm;
		// The time: after `T`, `t` or blanks
		if (text[p] == 'T' || text[p] == 't')
			p++;
		else
		{
			int blanks = p;
			while (p < text.Length && (text[p] == ' ' || text[p] == '\t'))
				p++;
			if (p == blanks)
				return false;
		}
		value.HasTime = true;
		if (!Digits(text, ref p, 1, 2, out value.Hour) || p >= text.Length || text[p++] != ':' || !Digits(text, ref p, 2, 2, out value.Minute) ||
			p >= text.Length || text[p++] != ':' || !Digits(text, ref p, 2, 2, out value.Second))
			return false;
		if (value.Hour > 23 || value.Minute > 59 || value.Second > 60)
			return false;
		if (p < text.Length && text[p] == '.')
		{
			p++;
			int32 scale = 100000000;
			while (p < text.Length && text[p].IsDigit)
			{
				value.Nanosecond += (text[p++] - '0') * scale;
				scale /= 10;
			}
		}
		while (p < text.Length && (text[p] == ' ' || text[p] == '\t'))
			p++;
		if (p == text.Length)
			return true;
		value.HasZone = true;
		if (text[p] == 'Z')
			return p + 1 == text.Length;
		if (text[p] != '+' && text[p] != '-')
			return false;
		int sign = text[p++] == '-' ? -1 : 1;
		if (!Digits(text, ref p, 1, 2, let hours))
			return false;
		int32 minutes = 0;
		if (p < text.Length && text[p] == ':')
		{
			p++;
			if (!Digits(text, ref p, 2, 2, out minutes))
				return false;
		}
		value.OffsetMinutes = (int32)(sign * (hours * 60 + minutes));
		return p == text.Length && hours <= 23 && minutes <= 59;
	}

	static int DaysIn(int year, int month)
	{
		switch (month)
		{
		case 2: return (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 29 : 28;
		case 4, 6, 9, 11: return 30;
		default: return 31;
		}
	}

	/// Whether `text` is base64 (yaml.org/type/binary): its characters, white space ignored, a length
	/// that is a multiple of four, `=` only as padding at the end.
	public static bool IsBase64(StringView text)
	{
		int count = 0;
		int padding = 0;
		for (let c in text)
		{
			if (c == ' ' || c == '\t' || c == '\n' || c == '\r')
				continue;
			if (c == '=')
				padding++;
			else if (padding > 0 || !(c.IsLetterOrDigit && (uint8)c < 0x80 || c == '+' || c == '/'))
				return false;
			count++;
		}
		return count % 4 == 0 && padding <= 2;
	}

	/// Decodes base64 `text` (IsBase64) into `output`.
	public static void DecodeBase64(StringView text, List<uint8> output)
	{
		uint32 bits = 0;
		int count = 0;
		for (let c in text)
		{
			int value;
			if (c >= 'A' && c <= 'Z')
				value = c - 'A';
			else if (c >= 'a' && c <= 'z')
				value = c - 'a' + 26;
			else if (c >= '0' && c <= '9')
				value = c - '0' + 52;
			else if (c == '+')
				value = 62;
			else if (c == '/')
				value = 63;
			else
				continue;
			bits = (bits << 6) | (uint32)value;
			count += 6;
			if (count >= 8)
			{
				count -= 8;
				output.Add((uint8)(bits >> count));
			}
		}
	}

	/// Encodes `data` as base64 (with padding, on one line) into `output`.
	public static void EncodeBase64(Span<uint8> data, String output)
	{
		const String cDigits = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
		int i = 0;
		for (; i + 3 <= data.Length; i += 3)
		{
			uint32 bits = ((uint32)data[i] << 16) | ((uint32)data[i + 1] << 8) | data[i + 2];
			output.Append(cDigits[(bits >> 18) & 63]);
			output.Append(cDigits[(bits >> 12) & 63]);
			output.Append(cDigits[(bits >> 6) & 63]);
			output.Append(cDigits[bits & 63]);
		}
		int rest = data.Length - i;
		if (rest == 0)
			return;
		uint32 last = (uint32)data[i] << 16;
		if (rest == 2)
			last |= (uint32)data[i + 1] << 8;
		output.Append(cDigits[(last >> 18) & 63]);
		output.Append(cDigits[(last >> 12) & 63]);
		output.Append(rest == 2 ? cDigits[(last >> 6) & 63] : '=');
		output.Append('=');
	}

	/// An untagged plain scalar under the schema.
	public static YamlResolution Implicit(StringView text, YamlSchema schema)
	{
		if (schema == .Failsafe)
			return .Of(.String);
		if (text.IsEmpty)
			return schema == .Json ? .Of(.String) : .Of(.Null);
		YamlResolution result;
		// Numbers start with a digit, a sign or `.`; nulls and booleans are at most five characters
		// starting with one of these letters (a cheap first test for the common strings)
		char8 c = text[0];
		if (c.IsDigit || c == '-' || c == '+' || c == '.')
		{
			if (TryInt(text, schema, out result) || TryFloat(text, schema, out result))
				return result;
			// YAML 1.1 dates and times
			if (schema == .Yaml11 && text.Length >= 8 && TryTimestamp(text, ?))
				return .Of(.Timestamp);
			return .Of(.String);
		}
		if (text.Length <= 5 && (c == '~' || c == 'n' || c == 'N' || c == 't' || c == 'T' || c == 'f' || c == 'F' || c == 'y' ||
			c == 'Y' || c == 'o' || c == 'O'))
		{
			if (TryNull(text, schema, out result) || TryBool(text, schema, out result))
				return result;
		}
		return .Of(.String);
	}

	public static bool TryNull(StringView text, YamlSchema schema, out YamlResolution result)
	{
		result = .Of(.Null);
		switch (text.Length)
		{
		case 0: return schema != .Json;
		case 1: return text[0] == '~' && schema != .Json;
		case 4:
			if (text == "null")
				return true;
			return schema != .Json && (text == "Null" || text == "NULL");
		default: return false;
		}
	}

	/// The value of a boolean word: `true` and `false` in every schema but Failsafe, their capitalized
	/// and upper-case forms but under JSON, and YAML 1.1's yes/no/on/off/y/n words in the same three
	/// cases. Tested by length first (most strings are not booleans).
	public static bool TryBool(StringView text, YamlSchema schema, out YamlResolution result)
	{
		result = .Of(.Bool);
		int value = -1;
		bool core = false;
		switch (text.Length)
		{
		case 1:
			switch (text[0])
			{
			case 'y', 'Y': value = 1;
			case 'n', 'N': value = 0;
			default:
			}
		case 2:
			if (text == "on" || text == "On" || text == "ON")
				value = 1;
			else if (text == "no" || text == "No" || text == "NO")
				value = 0;
		case 3:
			if (text == "yes" || text == "Yes" || text == "YES")
				value = 1;
			else if (text == "off" || text == "Off" || text == "OFF")
				value = 0;
		case 4:
			core = true;
			if (text == "true")
				value = 1;
			else if (schema != .Json && (text == "True" || text == "TRUE"))
				value = 1;
		case 5:
			core = true;
			if (text == "false")
				value = 0;
			else if (schema != .Json && (text == "False" || text == "FALSE"))
				value = 0;
		default:
		}
		if (value < 0 || (!core && schema != .Yaml11))
			return false;
		result.mBits = (uint64)value;
		return true;
	}

	[Inline]
	static bool AllDigits(StringView text, uint32 radix, bool underscores)
	{
		if (text.IsEmpty)
			return false;
		bool any = false;
		for (let c in text)
		{
			if (c == '_' && underscores)
				continue;
			if (Hex.DigitValue(c) >= radix)
				return false;
			any = true;
		}
		return any;
	}

	/// Digits in `radix` (after the sign and prefix at `digitsStart`) as an Int resolution: int64,
	/// uint64 or big.
	static YamlResolution IntOf(StringView text, int digitsStart, uint32 radix, bool negative)
	{
		StringView digits = text.Substring(digitsStart);
		if (DecimalParse.TryParseRadix(digits, radix, let magnitude))
		{
			YamlResolution result = .Of(.Int);
			if (negative)
			{
				if (magnitude <= (uint64)int64.MaxValue + 1)
				{
					result.mBits = magnitude == 0 ? 0 : (uint64)(-(int64)(magnitude - 1) - 1);
					return result;
				}
				return .BigInt(radix, true, digitsStart);
			}
			result.mIntKind = magnitude > (uint64)int64.MaxValue ? .UInt64 : .Int64;
			result.mBits = magnitude;
			return result;
		}
		return .BigInt(radix, negative, digitsStart);
	}

	public static bool TryInt(StringView text, YamlSchema schema, out YamlResolution result)
	{
		result = default;
		if (text.IsEmpty)
			return false;
		int start = 0;
		bool negative = false;
		if (text[0] == '-' || text[0] == '+')
		{
			if (schema == .Json && text[0] == '+')
				return false;
			negative = text[0] == '-';
			start = 1;
		}
		StringView body = text.Substring(start);
		switch (schema)
		{
		case .Json:
			// -?(0|[1-9][0-9]*)
			if (!AllDigits(body, 10, false) || (body.Length > 1 && body[0] == '0'))
				return false;
			result = IntOf(text, start, 10, negative);
			return true;
		case .Core, .Failsafe:
			// [-+]?[0-9]+ | 0o[0-7]+ | 0x[0-9a-fA-F]+ (no sign on the prefixed forms)
			if (start == 0 && body.Length > 2 && body[0] == '0' && (body[1] == 'o' || body[1] == 'x'))
			{
				uint32 radix = body[1] == 'o' ? 8 : 16;
				if (!AllDigits(body.Substring(2), radix, false))
					return false;
				result = IntOf(text, 2, radix, false);
				return true;
			}
			if (!AllDigits(body, 10, false))
				return false;
			result = IntOf(text, start, 10, negative);
			return true;
		case .Yaml11:
			// [-+]?0b[01_]+ | [-+]?0[0-7_]+ | [-+]?(0|[1-9][0-9_]*) | [-+]?0x[0-9a-fA-F_]+ | [-+]?[1-9][0-9_]*(:[0-5]?[0-9])+
			if (body.Length > 2 && body[0] == '0' && (body[1] == 'b' || body[1] == 'x'))
			{
				uint32 radix = body[1] == 'b' ? 2 : 16;
				if (!AllDigits(body.Substring(2), radix, true))
					return false;
				result = IntOf(text, start + 2, radix, negative);
				return true;
			}
			if (body.Length > 1 && body[0] == '0')
			{
				if (!AllDigits(body.Substring(1), 8, true))
					return false;
				result = IntOf(text, start + 1, 8, negative);
				return true;
			}
			if (body.Contains(':'))
				return TrySexagesimal(body, negative, false, out result);
			if (body.IsEmpty || body[0] == '_' || !AllDigits(body, 10, true))
				return false;
			result = IntOf(text, start, 10, negative);
			return true;
		}
	}

	/// YAML 1.1's base 60 (`190:20:30`, `1:20.5`): the first part `[1-9][0-9_]*` (`[0-9][0-9_]*` for a
	/// float), then `:[0-5]?[0-9]` parts, and for a float `.[0-9_]*`.
	static bool TrySexagesimal(StringView body, bool negative, bool isFloat, out YamlResolution result)
	{
		result = default;
		StringView fraction = default;
		StringView parts = body;
		if (isFloat)
		{
			int dot = body.IndexOf('.');
			if (dot < 0)
				return false;
			fraction = body.Substring(dot + 1);
			parts = body.Substring(0, dot);
			for (let c in fraction)
			{
				if (!c.IsDigit && c != '_')
					return false;
			}
		}
		uint64 value = 0;
		int partIndex = 0;
		for (var part in parts.Split(':'))
		{
			if (partIndex == 0)
			{
				if (part.IsEmpty || (!isFloat && part[0] == '0') || part[0] == '_' || !AllDigits(part, 10, true))
					return false;
				if (!DecimalParse.TryParseRadix(part, 10, out value))
					return false;
			}
			else
			{
				if (part.IsEmpty || part.Length > 2 || !AllDigits(part, 10, false) || (part.Length == 2 && part[0] > '5'))
					return false;
				if (value > (uint64.MaxValue - 59) / 60)
					return false;
				uint64 digits = 0;
				for (let c in part)
					digits = digits * 10 + (uint64)(c - '0');
				value = value * 60 + digits;
			}
			partIndex++;
		}
		if (partIndex < 2)
			return false;
		if (isFloat)
		{
			double d = (double)value;
			let digits = scope String("0.");
			for (let c in fraction)
			{
				if (c != '_')
					digits.Append(c);
			}
			if (digits.Length > 2)
			{
				DecimalParse.ParseDouble(digits, let f, false);
				d += f;
			}
			result = .Of(.Float);
			result.mBits = FloatBits.ToBits(negative ? -d : d);
			return true;
		}
		result = .Of(.Int);
		if (negative)
		{
			if (value > (uint64)int64.MaxValue + 1)
				return false;
			result.mBits = value == 0 ? 0 : (uint64)(-(int64)(value - 1) - 1);
		}
		else
		{
			result.mIntKind = value > (uint64)int64.MaxValue ? .UInt64 : .Int64;
			result.mBits = value;
		}
		return true;
	}

	/// `[0-9]+` (with `_` when `underscores`), at least one digit. @return The end of the run.
	static int Digits(StringView text, int pos, bool underscores, out int count)
	{
		count = 0;
		int p = pos;
		while (p < text.Length && (text[p].IsDigit || (underscores && text[p] == '_')))
		{
			if (text[p] != '_')
				count++;
			p++;
		}
		return p;
	}

	/// Whether the text of a Float that is infinite says so (`.inf`), rather than a number too large.
	public static bool IsInfinityText(StringView text) => text.EndsWith("inf", .OrdinalIgnoreCase);

	/// The float of a Float's text (TryFloat took it, with the double `value`), rounded once.
	public static float FloatOf(StringView text, double value)
	{
		if (value.IsNaN || IsInfinityText(text) || text.Contains(':'))
			return (float)value;
		StringView unsigned = text;
		bool negative = text[0] == '-';
		if (negative || text[0] == '+')
			unsigned = text.Substring(1);
		if (!DecimalParse.ParseFloat32(WithLeadingDigit(unsigned, scope String()), let single))
			return (float)value;
		return negative ? -single : single;
	}

	/// `number` (without a sign) as the number parser wants it, with a digit before the point: `.5` behind
	/// a `0` in `buffer`. (The buffer is the heap's when it is long: a scalar may be megabytes.)
	static StringView WithLeadingDigit(StringView number, String buffer)
	{
		if (number[0] != '.')
			return number;
		buffer.Append('0');
		buffer.Append(number);
		return buffer;
	}

	public static bool TryFloat(StringView text, YamlSchema schema, out YamlResolution result)
	{
		result = .Of(.Float);
		if (text.IsEmpty)
			return false;
		int p = 0;
		bool negative = false;
		if (text[0] == '-' || text[0] == '+')
		{
			if (schema == .Json && text[0] == '+')
				return false;
			negative = text[0] == '-';
			p = 1;
		}
		StringView body = text.Substring(p);
		if (schema != .Json)
		{
			// [-+]?.inf in three cases; .nan in three cases, without a sign
			if (body == ".inf" || body == ".Inf" || body == ".INF")
			{
				result.mBits = FloatBits.ToBits(negative ? -double.PositiveInfinity : double.PositiveInfinity);
				return true;
			}
			if (body == ".nan" || body == ".NaN" || body == ".NAN")
			{
				if (p != 0)
					return false;
				result.mBits = FloatBits.ToBits(double.NaN);
				return true;
			}
		}
		bool underscores = schema == .Yaml11;
		if (underscores && body.Contains(':'))
			return TrySexagesimal(body, negative, true, out result);
		// The mantissa
		int q = Digits(text, p, underscores, let intDigits);
		if (schema == .Json && (intDigits == 0 || (intDigits > 1 && text[p] == '0')))
			return false;
		if (underscores && intDigits > 0 && text[p] == '_')
			return false;
		int fracDigits = 0;
		bool dot = q < text.Length && text[q] == '.';
		if (dot)
		{
			int fracStart = q + 1;
			q = Digits(text, fracStart, underscores, out fracDigits);
			// YAML 1.1: the fraction starts with a digit (`._14` is a string)
			if (underscores && fracDigits > 0 && text[fracStart] == '_')
				return false;
		}
		if (intDigits + fracDigits == 0)
			return false;
		switch (schema)
		{
		case .Yaml11:
			// A dot is required; the exponent needs its sign
			if (!dot)
				return false;
		case .Core, .Failsafe:
			// `[0-9]+` or `\.[0-9]+` or `[0-9]+\.[0-9]*`
			if (intDigits == 0 && fracDigits == 0)
				return false;
		case .Json:
			break;
		}
		if (q < text.Length && (text[q] == 'e' || text[q] == 'E'))
		{
			q++;
			if (q < text.Length && (text[q] == '+' || text[q] == '-'))
				q++;
			else if (schema == .Yaml11)
				return false;
			q = Digits(text, q, false, let expDigits);
			if (expDigits == 0)
				return false;
		}
		if (q != text.Length)
			return false;
		// The number without its sign, for the parser (which skips the separators)
		if (!DecimalParse.ParseDouble(WithLeadingDigit(text.Substring(p), scope String()), let value, underscores))
			return false;
		result.mBits = FloatBits.ToBits(negative ? -value : value);
		return true;
	}
}
