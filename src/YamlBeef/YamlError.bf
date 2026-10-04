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
