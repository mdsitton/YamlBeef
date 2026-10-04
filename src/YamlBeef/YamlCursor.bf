using System;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// The memory cursor: FormatCore's transcoding cursor with YAML's detection (YAML 1.2.2 §5.2: UTF-8,
/// UTF-16 and UTF-32, by a byte order mark or the zero bytes around the first character). UTF-8 input is
/// read in place; the others are decoded to UTF-8 once, and every offset is a UTF-8 offset.
internal typealias YamlMemoryCursor = TranscodingByteCursor<YamlText, FirstCharacterDetector>;
/// The stream cursor: the same, decoding as the stream is read through a buffer.
internal typealias YamlStreamCursor = TranscodingStreamCursor<YamlText, FirstCharacterDetector>;

/// Where YamlReaderCore's bytes come from: FormatCore's `IInputCursor` (YamlMemoryCursor,
/// YamlStreamCursor). This class turns a YamlReadConfig into the cursors' settings and their input
/// errors into YamlParseErrors.
internal static class YamlInput
{
	/// The cursor-level settings of `config`.
	public static InputSettings Settings(YamlReadConfig config)
	{
		InputSettings settings = default;
		settings.mMaxInputBytes = config.MaxInputBytes;
		settings.mMaxTokenBytes = config.MaxTokenBytes;
		settings.mStreamBufferBytes = config.StreamBufferBytes;
		settings.mBom = config.AllowBom ? .Skip : .Reject;
		settings.mFormatName = "YAML";
		return settings;
	}

	/// The input error as YAML's: its kind mapped, a rejected BOM worded with the setting that rejects it.
	public static YamlParseError Error(InputError error)
	{
		YamlErrorKind kind;
		switch (error.mKind)
		{
		case .InvalidUtf8:
			kind = .InvalidUtf8;
		case .InvalidEncoding:
			kind = .InvalidEncoding;
		case .InvalidChar:
			kind = .InvalidCharacter;
		case .UnsupportedEncoding:
			kind = .UnsupportedEncoding;
		case .ByteOrderMark:
			return YamlParseError(.InvalidCharacter, "A byte order mark (U+FEFF) is not allowed (YamlReadConfig.AllowBom is off)",
				error.mLine, error.mColumn, error.mOffset, error.mLength);
		case .ResourceLimitExceeded:
			kind = .ResourceLimitExceeded;
		case .IoError:
			kind = .IoError;
		}
		return YamlParseError(kind, error.mMessage, error.mLine, error.mColumn, error.mOffset, error.mLength);
	}
}
