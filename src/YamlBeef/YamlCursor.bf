using System;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// Where YamlReaderCore's bytes come from: FormatCore's `IInputCursor` (`ByteCursor<YamlText>` for
/// memory, `BufferedStreamCursor<YamlText>` for a Stream). This class turns a YamlReadConfig into the
/// cursors' settings and their input errors into YamlParseErrors.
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
		case .InvalidUtf8, .InvalidEncoding:
			kind = .InvalidUtf8;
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
