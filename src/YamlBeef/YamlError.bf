using System;
using FormatCore;

namespace YamlBeef;

/// @brief Categories of errors that can occur when reading YAML.
public enum YamlErrorKind : uint8
{
	// Encoding
	/// @brief Bytes that are not well-formed UTF-8.
	InvalidUtf8,
	/// @brief The input is in an encoding the reader does not take.
	UnsupportedEncoding,
	/// @brief UTF-16 or UTF-32 input that does not decode (an unpaired surrogate, a code unit cut off,
	/// a value beyond U+10FFFF).
	InvalidEncoding,
	/// @brief A character that is not allowed where it is: a control character, DEL, a C1 control or
	/// a byte order mark outside a quoted scalar, a reserved indicator (`@`, `` ` ``).
	InvalidCharacter,

	// Syntax
	/// @brief The input ended inside a construct (a quoted scalar, a flow collection).
	UnexpectedEndOfInput,
	/// @brief A line indented where nothing can be (a sibling at the wrong column, a continuation line
	/// not indented enough), or a tab used as indentation.
	InvalidIndentation,
	/// @brief Content where it cannot be: text after a value on its line, a missing `:` or `,`, a
	/// block collection on the line of its key, a closing bracket without its opening one.
	InvalidStructure,
	/// @brief An implicit key that spans lines or is longer than 1024 characters.
	InvalidKey,
	/// @brief An unknown escape in a double-quoted scalar, or a `\x`, `\u`, `\U` escape that is cut
	/// short, a lone surrogate or beyond U+10FFFF.
	InvalidEscape,
	/// @brief A block scalar's header (indicators, text after it) or its indentation.
	InvalidBlockScalar,
	/// @brief A `%YAML` or `%TAG` directive that is malformed or repeated, or directives without a
	/// document.
	InvalidDirective,
	/// @brief A malformed tag, or a tag handle no `%TAG` directive of the document declares.
	InvalidTag,
	/// @brief Properties (anchor, tag) where they cannot be: two anchors or tags on one node,
	/// properties on an alias or on a compact collection.
	InvalidProperties,

	// Composition (documents)
	/// @brief An alias (`*name`) with no anchor of that name before it in its document.
	UndefinedAlias,
	/// @brief A mapping key equal to an earlier key of the same mapping (YamlReadConfig.DuplicateKeys).
	DuplicateKey,
	/// @brief A YamlDocument.Read of a stream with more than one document (read it with YamlStream).
	MultipleDocuments,

	// Values and conversions
	/// @brief A scalar whose content does not fit its tag under the schema (`!!int abc`).
	InvalidValue,
	/// @brief An alias that refers to a node containing it, where a tree of values is needed (JSON
	/// output).
	CyclicAlias,
	/// @brief A node the target cannot hold: a collection used as a mapping key, in JSON output.
	NotRepresentable,

	// Typed reading ([YamlObject])
	/// @brief A node of another kind than the field needs (a sequence for a String, `abc` for an
	/// integer, `yes` for a bool under the Core schema).
	TypeMismatch,
	/// @brief A number outside the range of the field's type.
	OutOfRange,
	/// @brief A [YamlRequired] key that is not there.
	MissingValue,
	/// @brief A key no field takes, in a [YamlObject(Strict = true)] mapping.
	UnknownKey,

	// Limits
	/// @brief A resource limit of YamlReadConfig was exceeded.
	ResourceLimitExceeded,

	// File I/O
	/// @brief Reading the input failed.
	IoError
}

/// @brief A read error with its location: FormatCore's `ParseError` with YAML's error kinds.
///
/// The error owns nothing and needs no cleanup, so it can be dropped freely (including by `Try!`).
/// `mMessage` views a per-thread buffer: it stays valid until the next YamlParseError is created on the
/// same thread. Copy it to keep it longer, or `Detach` it.
public typealias YamlParseError = FormatCore.ParseError<YamlErrorKind>;

/// @brief An error that owns its text (FormatCore's `Diagnostic`): what YamlDocument.Errors keeps.
public typealias YamlDiagnostic = FormatCore.Diagnostic<YamlErrorKind>;
