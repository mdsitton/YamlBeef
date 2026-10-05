using System;

namespace YamlBeef;

/// @brief Categories of warnings: input the reader accepts, as YAML 1.2.2 says it must, that likely
/// does not mean what its author expected.
public enum YamlWarningKind : uint8
{
	/// @brief `%YAML 1.1`: the document is read as YAML 1.2 (§6.8.1), whose rules differ (booleans,
	/// octal numbers, NEL/LS/PS as line breaks).
	Version11,
	/// @brief `%YAML 1.x` with x above 2: read as YAML 1.2 (§6.8.1).
	NewerMinorVersion,
	/// @brief A directive other than `%YAML` and `%TAG`: ignored (§6.8).
	ReservedDirective,
	/// @brief A block scalar's indentation indicator on a top-level node: the grammar counts it from
	/// column -1 (`--- |1` takes content from column 0), where libyaml and PyYAML count from 0.
	TopLevelIndentationIndicator,
	/// @brief YamlReadConfig.Lenient: a line of a flow collection inside a block collection indented
	/// less than it must be, or with a tab (`k: [\n  a\n]`, `k: [a,\nb]`), read as libyaml and PyYAML
	/// read it.
	UnderIndentedFlow,
	/// @brief YamlReadConfig.Lenient: a line of a quoted scalar inside a block collection indented less
	/// than it must be, or with a tab (`k: "a\nb"`), read as libyaml and PyYAML read it.
	UnderIndentedQuoted
}

/// @brief A warning with its location; it owns its text.
public class YamlWarning
{
	/// @brief The category.
	public YamlWarningKind mKind;
	/// @brief Human-readable description.
	public String mMessage ~ delete _;
	/// @brief 1-based line (0: unknown).
	public int32 mLine;
	/// @brief 1-based column, in code points.
	public int32 mColumn;
	/// @brief Byte offset into the input.
	public int64 mOffset;

	/// @brief An empty warning.
	public this()
	{
		mMessage = new .();
	}

	/// @brief Formats the warning as `line:column: message`.
	/// @param strBuffer The string to append to.
	public override void ToString(String strBuffer)
	{
		if (mLine > 0)
			strBuffer.AppendF("{}:{}: ", mLine, mColumn);
		strBuffer.Append(mMessage);
	}
}
