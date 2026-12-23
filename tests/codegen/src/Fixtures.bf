using System;
using System.Collections;
using YamlBeef;

namespace Fixtures;

// Each fixture is built alone by test-codegen.sh, with -define=FIXTURE_<name>. A line
// `// FIXTURE <name>: <text>` gives the text the build error must contain, or OK for a mapping that must
// build (a positive control: the checks must not reject it).

class Program
{
	public static int Main()
	{
		return 0;
	}
}

struct Temperature
{
	public double mCelsius;
}

// FIXTURE OkBaseline: OK
#if FIXTURE_OkBaseline
enum Color { Red, Green }
// (A typealias: Beef's parser stumbles on two closing angle brackets in a skipped #if region)
typealias Row = List<int32>;

[YamlObject(Naming = .KebabCase, Strict = true, OmitNulls = true)]
class Item
{
	public int32 id;
	public uint64 big;
	public String title ~ delete _;
	public Color color;
	public int32? maybe;
	public List<Row> grid ~ DeleteContainerAndItems!(_);
	public Dictionary<String, int32> totals ~ DeleteDictionaryAndKeys!(_);
	public Dictionary<int32, String> byNumber ~ DeleteDictionaryAndValues!(_);
	public Dictionary<Color, int32> byColor ~ delete _;
	[YamlName("label"), YamlAlias("caption")] public String name ~ delete _;
	[YamlIgnore] public int32 cache;
	[YamlRequired] public bool flag;
}
#endif

// FIXTURE OkRegisteredConverter: OK
#if FIXTURE_OkRegisteredConverter
// Registered in this project while another project (Other) also depends on YamlBeef: found by the
// mixin-stage lookup
[YamlConverter(typeof(Temperature))]
struct TemperatureYaml : IYamlConverter<Temperature>
{
	public static Result<void, YamlParseError> Read(YamlNode node, ref Temperature target)
	{
		if (!node.TryGetDouble(out target.mCelsius))
			return .Err(YamlBind.Invalid(node, "Expected a temperature"));
		return .Ok;
	}

	public static void Write(Temperature value, YamlWriter writer)
	{
		YamlBind.WriteDouble(writer, value.mCelsius);
	}
}

[YamlObject]
class Station
{
	public Temperature outside;
	public List<Temperature> history ~ delete _;
}
#endif

// FIXTURE OkSelfReference: OK
#if FIXTURE_OkSelfReference
// A type that holds itself: planned when its methods compile, so no type-initialization cycle
[YamlObject]
class TreeNode
{
	public String name ~ delete _;
	public List<TreeNode> children ~ DeleteContainerAndItems!(_);
}
#endif

// FIXTURE OkGeneric: OK
#if FIXTURE_OkGeneric
// The unspecialized pass gets stub bodies; Box<int32> real ones
[YamlObject]
class Box<T>
{
	public T value;
}

[YamlObject]
class Holder
{
	public Box<int32> boxed ~ delete _;
}
#endif

// FIXTURE OkInheritance: OK
#if FIXTURE_OkInheritance
[YamlObject]
class Base
{
	public int32 id;
}

[YamlObject(Naming = .SnakeCase)]
class Derived : Base
{
	public String displayName ~ delete _;
}
#endif

// FIXTURE Unsupported: fields of type char8 are not supported
#if FIXTURE_Unsupported
[YamlObject]
class Bad
{
	public char8 letter;
}
#endif

// FIXTURE DuplicateName: "x"
#if FIXTURE_DuplicateName
[YamlObject]
class Bad
{
	[YamlName("x")] public int32 a;
	[YamlName("x")] public int32 b;
}
#endif

// FIXTURE NamingCollision: "pool_size"
#if FIXTURE_NamingCollision
[YamlObject(Naming = .SnakeCase)]
class Bad
{
	public int32 poolSize;
	public int32 PoolSize;
}
#endif

// FIXTURE InheritanceCollision: "id"
#if FIXTURE_InheritanceCollision
[YamlObject]
class Base
{
	public int32 id;
}

[YamlObject]
class Derived : Base
{
	[YamlName("id")] public int32 ident;
}
#endif

// FIXTURE BadDictionaryKey: dictionary keys must be String, integers or enums
#if FIXTURE_BadDictionaryKey
[YamlObject]
class Bad
{
	public Dictionary<bool, int32> flags;
}
#endif

// FIXTURE TwoConverters: Fixtures.FirstYaml
#if FIXTURE_TwoConverters
[YamlConverter(typeof(Temperature))]
struct FirstYaml : IYamlConverter<Temperature>
{
	public static Result<void, YamlParseError> Read(YamlNode node, ref Temperature target) => .Ok;
	public static void Write(Temperature value, YamlWriter writer) => YamlBind.WriteNull(writer);
}

[YamlConverter(typeof(Temperature))]
struct SecondYaml : IYamlConverter<Temperature>
{
	public static Result<void, YamlParseError> Read(YamlNode node, ref Temperature target) => .Ok;
	public static void Write(Temperature value, YamlWriter writer) => YamlBind.WriteNull(writer);
}

[YamlObject]
class Bad
{
	public Temperature t;
}
#endif

// FIXTURE AbstractField: is abstract: reading cannot create one
#if FIXTURE_AbstractField
[YamlObject]
abstract class Animal
{
	public int32 legs;
}

[YamlObject]
class Bad
{
	public Animal pet;
}
#endif

// FIXTURE NullableClass: Nullable needs a value type
#if FIXTURE_NullableClass
[YamlObject]
class Inner
{
	public int32 a;
}

[YamlObject]
class Bad
{
	public Nullable<Inner> inner;
}
#endif

// FIXTURE ControlCharacterName: contains a control character
#if FIXTURE_ControlCharacterName
[YamlObject]
class Bad
{
	[YamlName("a\nb")] public int32 a;
}
#endif

// FIXTURE OkPolymorphic: OK
#if FIXTURE_OkPolymorphic
// The subclasses are in this project while another (Other) also depends on YamlBeef: found by the
// mixin-stage lookup (an empty list would stop the build)
[YamlObject(Discriminator = "kind")]
abstract class Shape
{
	public int32 id;
}

[YamlObject]
class Circle : Shape
{
	public double r;
}

[YamlObject(Discriminator = "!")]
class Step
{
	public int32 order;
}

[YamlObject]
class Holder
{
	public Shape shape ~ delete _;
	public List<Step> steps ~ DeleteContainerAndItems!(_);
}
#endif

// FIXTURE PolymorphicNoSubtypes: found no concrete [YamlObject] class for Fixtures.Shape
#if FIXTURE_PolymorphicNoSubtypes
[YamlObject(Discriminator = "kind")]
abstract class Shape
{
	public int32 id;
}

[YamlObject]
class Bad
{
	public Shape shape;
}
#endif

// FIXTURE PolymorphicSameName: have the type name "same"
#if FIXTURE_PolymorphicSameName
[YamlObject(Discriminator = "kind")]
abstract class Shape
{
	public int32 id;
}

[YamlObject(TypeName = "same")]
class A : Shape
{
}

[YamlObject(TypeName = "same")]
class B : Shape
{
}

[YamlObject]
class Bad
{
	public Shape shape;
}
#endif

// FIXTURE OkBinaryContainers: OK
#if FIXTURE_OkBinaryContainers
// A format scalar that is a class, in containers: owned by them (FormatCore 0.1.4)
typealias Blobs = Dictionary<String, YamlBinary>;

[YamlObject]
class Holder
{
	public YamlBinary one ~ delete _;
	public List<YamlBinary> list ~ DeleteContainerAndItems!(_);
	public Blobs named ~ DeleteDictionaryAndKeysAndValues!(_);
	public List<YamlTimestamp> times ~ delete _;
}
#endif

// FIXTURE EnumCaseCollision: [YamlObject] Fixtures.Bad.ports: the cases HttpPort and HTTPPort of Fixtures.Port are both named "http-port"
#if FIXTURE_EnumCaseCollision
enum Port { HttpPort, HTTPPort }

[YamlObject(Naming = .KebabCase)]
class Bad
{
	public System.Collections.List<Port> ports;
}
#endif

// FIXTURE EnumKeyCollision: [YamlObject] Fixtures.Bad.names: the cases HttpPort and HTTPPort of Fixtures.Port are both named "http-port"
#if FIXTURE_EnumKeyCollision
enum Port { HttpPort, HTTPPort }

[YamlObject(Naming = .KebabCase)]
class Bad
{
	public System.Collections.Dictionary<Port, String> names;
}
#endif

// FIXTURE OkEnumsWithRepeats: OK
#if FIXTURE_OkEnumsWithRepeats
// Names apart as declared, and two cases of one value
[AllowDuplicates]
enum Port { HttpPort = 80, HTTPPort = 80, Tls = 443 }

[YamlObject]
struct Good
{
	public Port port;
	public System.Collections.Dictionary<Port, Port> ports;
}
#endif

// FIXTURE DiscriminatorCollision: the key `kind` is the Discriminator
#if FIXTURE_DiscriminatorCollision
[YamlObject(Discriminator = "kind")]
class Shape
{
	public String kind ~ delete _;
}
#endif
