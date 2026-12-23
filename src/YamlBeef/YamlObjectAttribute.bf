using System;
using FormatCore.Mapping;

namespace YamlBeef;

/// @brief How field names (and the enum cases of a level's fields) become mapping keys: FormatCore's
/// naming policies (AsDeclared, CamelCase, PascalCase, SnakeCase, KebabCase, Lower).
public typealias YamlNaming = FormatCore.Mapping.NamingPolicy;

/// @brief Generates YamlRead and YamlWrite for a class or struct (IYamlSerializable), through
/// FormatCore's mapping framework: each public field is a mapping key (its name through Naming, or
/// [YamlName]). Supported fields: bool, integers, float, double, String, enums, YamlTimestamp, YamlBinary
/// (`!!binary`; a field, not a container's item), other [YamlObject]
/// types, `T?` of value types, `List<T>` and `Dictionary<K, V>` (String, integer or enum keys) of
/// these, and types with a [YamlConverter]. A class hierarchy with a Discriminator is read
/// polymorphically.
///
/// Numbers must fit their field: a finite one beyond a float's or double's range is an OutOfRange error,
/// not an infinity. Writing an enum value that is none of its cases, or a YamlTimestamp that was never
/// set, is an InvalidValue error.
///
/// Reading fills an existing object: a String, object, List or Dictionary field that is null gets a new
/// one, which the object then owns (declare such fields with `~ delete _` or a container delete), and an
/// existing List or Dictionary is emptied first, its items deleted. A struct has no destructor: what a
/// read made in it is deleted by its generated `YamlRelease()`, which reads call for the List items,
/// Dictionary values and `T?` they replace; the owner of a struct, or of a container of them, calls it at
/// the end. With an allocator the allocator owns all of it: types read that way have no `~ delete _`
/// fields.
[AttributeUsage(.Class | .Struct)]
public struct YamlObjectAttribute : Attribute, IComptimeTypeApply
{
	/// @brief How field names become keys (as declared by default).
	public YamlNaming Naming;
	/// @brief Reading: a key no field takes is an UnknownKey error (by default it is skipped).
	public bool Strict;
	/// @brief Writing: leave out fields that are null (null Strings, objects, lists, `T?` without a
	/// value) instead of writing `null`.
	public bool OmitNulls;
	/// @brief On a base class: what names each mapping's type, so that a field of the class reads the
	/// subclass it names (the [YamlObject] subclasses the user's project can see, each named by its
	/// TypeName). A key (`Discriminator = "kind"`: `{kind: circle, r: 2}`, written first), or `"!"` for
	/// the mapping's local tag (`!circle {r: 2}`). Subclasses inherit it; a mapping that names no type
	/// reads the base class itself, unless it is abstract.
	public String Discriminator;
	/// @brief This class's name for its base's Discriminator. Unset, the class's name through Naming.
	public String TypeName;

	[Comptime]
	public void ApplyToType(Type type)
	{
		YamlSerializerCodeGen.Emit(type, this);
	}
}

/// @brief Maps a field to the key `name`.
[AttributeUsage(.Field)]
public struct YamlNameAttribute : Attribute
{
	public String mName;

	/// @brief The key.
	/// @param name The key's text.
	public this(String name)
	{
		mName = name;
	}
}

/// @brief Also accepts the key `name` when reading (repeatable).
[AttributeUsage(.Field)]
public struct YamlAliasAttribute : Attribute
{
	public String mName;

	/// @brief Another key for the field.
	/// @param name The key's text.
	public this(String name)
	{
		mName = name;
	}
}

/// @brief The field is neither read nor written.
[AttributeUsage(.Field)]
public struct YamlIgnoreAttribute : Attribute
{
}

/// @brief Reading: the key must be there (MissingValue otherwise).
[AttributeUsage(.Field)]
public struct YamlRequiredAttribute : Attribute
{
}

/// @brief Registers the converter it is placed on (an IYamlConverter<T>) for every field and item of
/// type `target`.
[AttributeUsage(.Class | .Struct)]
public struct YamlConverterAttribute : Attribute
{
	public Type mTarget;

	/// @brief The type the converter reads and writes.
	/// @param target The type.
	public this(Type target)
	{
		mTarget = target;
	}
}

/// @brief Reads and writes one field with `converter` (an IYamlConverter of the field's type).
[AttributeUsage(.Field)]
public struct YamlUseConverterAttribute : Attribute
{
	public Type mConverter;

	/// @brief The converter.
	/// @param converter Its type.
	public this(Type converter)
	{
		mConverter = converter;
	}
}

/// @brief What [YamlObject] generates (or a type implements by hand).
public interface IYamlSerializable
{
	/// @brief Fill the object from a mapping node: each key a field takes is read (keys that are not
	/// there leave their field as it is).
	/// @param node The node (an alias is read as what it refers to).
	/// @param allocator Allocates the Strings, objects and containers read (null: the heap).
	/// @return .Ok, or the error, located at the node and with the path to it.
	Result<void, YamlParseError> YamlRead(YamlNode node, ITypedAllocator allocator = null) mut;

	/// @brief Write the object as a mapping.
	/// @param writer The writer.
	void YamlWrite(YamlWriter writer);
}

/// @brief A converter for one type T: registered with [YamlConverter(typeof(T))] or named with
/// [YamlUseConverter].
public interface IYamlConverter<T>
{
	/// @brief Read `target` from `node`.
	/// @param node The node.
	/// @param target The value to set.
	/// @return .Ok, or an error (YamlBind.Invalid makes one at the node).
	static Result<void, YamlParseError> Read(YamlNode node, ref T target);

	/// @brief Write `value` as one node.
	/// @param value The value.
	/// @param writer The writer.
	static void Write(T value, YamlWriter writer);
}
