using System;

namespace YamlBeef;

/// @brief What YamlReader.Next reached: the events of YAML's serialization (YAML 1.2.2 §3.2.2), as
/// libyaml and the yaml-test-suite name them.
public enum YamlEvent : uint8
{
	/// @brief No event yet (before the first Next).
	None,
	/// @brief The start of the stream: always the first event.
	StreamStart,
	/// @brief The end of the stream: always the last event; further calls return it again.
	StreamEnd,
	/// @brief The start of a document: `IsExplicit` when it began with `---`.
	DocumentStart,
	/// @brief The end of a document: `IsExplicit` when it ended with `...`.
	DocumentEnd,
	/// @brief The start of a mapping (`CollectionStyle`, `Anchor`, `Tag`): its keys and values follow
	/// alternately, then MappingEnd.
	MappingStart,
	/// @brief The end of a mapping.
	MappingEnd,
	/// @brief The start of a sequence (`CollectionStyle`, `Anchor`, `Tag`): its entries follow, then
	/// SequenceEnd.
	SequenceStart,
	/// @brief The end of a sequence.
	SequenceEnd,
	/// @brief A scalar: `Value` (its content after escapes and folding), `ScalarStyle`, `Anchor`, `Tag`.
	/// An empty node (`key:` without a value) is an empty plain scalar.
	Scalar,
	/// @brief An alias (`*name`): `Value` is the anchor name it refers to.
	Alias
}

/// @brief How a scalar was written. Only plain scalars are subject to tag resolution (`12` is an
/// integer under the Core schema, `"12"` a string), so the style must be kept to resolve a value.
public enum YamlScalarStyle : uint8
{
	/// @brief Unquoted, including the empty scalar of an empty node.
	Plain,
	/// @brief `'...'`.
	SingleQuoted,
	/// @brief `"..."`.
	DoubleQuoted,
	/// @brief `|` block scalar.
	Literal,
	/// @brief `>` block scalar.
	Folded
}

/// @brief How a collection was written.
public enum YamlCollectionStyle : uint8
{
	/// @brief Indentation (`- a`, `key: value`).
	Block,
	/// @brief Brackets (`[a, b]`, `{key: value}`).
	Flow
}
