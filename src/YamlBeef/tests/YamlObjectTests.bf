using System;
using System.Collections;
using System.IO;

namespace YamlBeef;

/// [YamlObject]: typed reading and writing through FormatCore's mapping framework.
static class YamlObjectTests
{
	enum Color
	{
		Red,
		DarkBlue
	}

	[YamlObject]
	struct Point
	{
		public int32 x;
		public int32 y;
	}

	[YamlObject]
	class Inner
	{
		public String name ~ delete _;
		public int32 port;
		public Inner next ~ delete _;
	}

	[YamlObject]
	class Settings
	{
		public String host ~ delete _;
		[YamlRequired]
		public int32 port;
		public bool tls;
		public double ratio;
		public float scale;
		public uint64 big;
		public Color color;
		public int32? limit;
		public Point point;
		public List<String> tags ~ DeleteContainerAndItems!(_);
		public Dictionary<String, int32> weights ~ DeleteDictionaryAndKeys!(_);
		public Dictionary<int32, String> names ~ DeleteDictionaryAndValues!(_);
		public Inner inner ~ delete _;
		public List<Inner> servers ~ DeleteContainerAndItems!(_);
		[YamlName("namespace"), YamlAlias("ns")]
		public String space ~ delete _;
		[YamlIgnore]
		public int32 ignored;
	}

	[YamlObject(Naming = .SnakeCase, Strict = true, OmitNulls = true)]
	class Strict
	{
		public int32 maxRetries;
		public String displayName ~ delete _;
	}

	[YamlObject]
	class Text
	{
		public String country ~ delete _;
		public String version ~ delete _;
		public String empty ~ delete _;
	}

	[YamlObject]
	class Flag
	{
		public bool on;
	}

	struct Celsius
	{
		public double mValue;
	}

	/// `21.5C`
	[YamlConverter(typeof(Celsius))]
	struct CelsiusYaml : IYamlConverter<Celsius>
	{
		public static Result<void, YamlParseError> Read(YamlNode node, ref Celsius target)
		{
			StringView text = node.Value;
			if (text.EndsWith('C'))
			{
				if (double.Parse(text.Substring(0, text.Length - 1)) case .Ok(let value))
				{
					target.mValue = value;
					return .Ok;
				}
			}
			return .Err(YamlBind.Invalid(node, "Expected a temperature such as `21.5C`"));
		}

		public static void Write(Celsius value, YamlWriter writer)
		{
			writer.Scalar(scope String()..AppendF("{}C", value.mValue), .Plain);
		}
	}

	/// A count written in words, for one field only
	struct Words : IYamlConverter<int32>
	{
		public static Result<void, YamlParseError> Read(YamlNode node, ref int32 target)
		{
			switch (node.Value)
			{
			case "one": target = 1;
			case "two": target = 2;
			default: return .Err(YamlBind.Invalid(node, "Expected one or two"));
			}
			return .Ok;
		}

		public static void Write(int32 value, YamlWriter writer)
		{
			writer.Scalar(value == 1 ? "one" : "two", .Plain);
		}
	}

	[YamlObject]
	class Station
	{
		public Celsius outside;
		public List<Celsius> history ~ delete _;
		[YamlUseConverter(typeof(Words))]
		public int32 sensors;
		public float scale;
	}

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

	[Test]
	public static void ReadValues()
	{
		let settings = scope Settings();
		let input = """
			host: example.com
			port: 0x1F90
			tls: true
			ratio: 0.5
			scale: 0.1
			big: 18446744073709551615
			color: DarkBlue
			limit: ~
			point: {x: 1, y: -2}
			tags: [a, "b c", 'yes']
			weights: {a: 1, b: 2}
			names: {1: one, 2: two}
			inner:
			  name: in
			  port: 2
			  next: {name: deeper, port: 3}
			servers:
			- {name: s1, port: 10}
			- name: s2
			  port: 11
			ns: kube-system
			ignored: 7
			""";
		Test.Assert(YamlSerializer.Read(input, settings) case .Ok);
		Test.Assert(settings.host == "example.com" && settings.port == 8080 && settings.tls && settings.ratio == 0.5 && settings.scale == 0.1f);
		Test.Assert(settings.big == uint64.MaxValue && settings.color == .DarkBlue && !settings.limit.HasValue);
		Test.Assert(settings.point.x == 1 && settings.point.y == -2);
		Test.Assert(settings.tags.Count == 3 && settings.tags[1] == "b c" && settings.tags[2] == "yes");
		Test.Assert(settings.weights["b"] == 2 && settings.names[2] == "two");
		Test.Assert(settings.inner.name == "in" && settings.inner.next.port == 3);
		Test.Assert(settings.servers.Count == 2 && settings.servers[1].name == "s2");
		Test.Assert(settings.space == "kube-system" && settings.ignored == 0);
		// Reading again fills the same object
		Test.Assert(YamlSerializer.Read("port: 1\ntags: [x]\n", settings) case .Ok);
		Test.Assert(settings.port == 1 && settings.tags.Count == 1 && settings.host == "example.com");
	}

	[Test]
	public static void Strings()
	{
		// A String takes the scalar's text as written: no Norway problem, versions keep their zero; a
		// null is null
		let text = scope Text();
		Test.Assert(YamlSerializer.Read("country: NO\nversion: 1.10\nempty:\n", text) case .Ok);
		Test.Assert(text.country == "NO" && text.version == "1.10" && text.empty == null);
		// A boolean field takes the schema's booleans: `yes` only under YAML 1.1
		let flag = scope Flag();
		Test.Assert(YamlSerializer.Read("on: yes\n", flag) case .Err(let mismatch) && mismatch.mKind == .TypeMismatch);
		YamlReadConfig config = .();
		config.Schema = .Yaml11;
		Test.Assert(YamlSerializer.Read("on: yes\n", flag, config) case .Ok && flag.on);
	}

	/// A Dictionary's integer keys are read as its values are: `010` is 8 under YAML 1.1.
	[Test]
	public static void KeysUnderTheSchema()
	{
		for (let schema in YamlSchema[](.Core, .Json, .Yaml11))
		{
			let settings = scope Settings();
			YamlReadConfig config = .();
			config.Schema = schema;
			Test.Assert(YamlSerializer.Read("port: 1\nnames: {10: a}\n", settings, config) case .Ok);
			Test.Assert(settings.names.ContainsKey(10));
			let octal = YamlSerializer.Read("port: 1\nnames: {010: a}\n", settings, config);
			switch (schema)
			{
			case .Json:
				Test.Assert(octal case .Err(let error) && error.mKind == .TypeMismatch);
			case .Yaml11:
				Test.Assert(octal case .Ok);
				Test.Assert(settings.names.ContainsKey(8));
			default:
				Test.Assert(octal case .Ok);
				Test.Assert(settings.names.ContainsKey(10));
			}
		}
	}

	[Test]
	public static void Errors()
	{
		let settings = scope Settings();
		Test.Assert(YamlSerializer.Read("host: x\n", settings) case .Err(let missing) && missing.mKind == .MissingValue);
		Test.Assert(YamlSerializer.Read("port: 1\ninner:\n  port: high\n", settings) case .Err(let mismatch));
		Test.Assert(mismatch.mKind == .TypeMismatch && mismatch.mPath == "/inner/port" && mismatch.mLine == 3 && mismatch.mColumn == 9);
		Test.Assert(YamlSerializer.Read("port: 1\nservers:\n- port: 1\n- port: 99999999999\n", settings) case .Err(let range));
		Test.Assert(range.mKind == .OutOfRange && range.mPath == "/servers/1/port");
		Test.Assert(YamlSerializer.Read("port: 1\ncolor: Green\n", settings) case .Err(let unknownCase) && unknownCase.mKind == .InvalidValue);
		Test.Assert(YamlSerializer.Read("port: 1\ntags: {a: b}\n", settings) case .Err(let notSequence) && notSequence.mKind == .TypeMismatch);
		let strict = scope Strict();
		Test.Assert(YamlSerializer.Read("max_retries: 3\ndisplay_name: x\n", strict) case .Ok && strict.maxRetries == 3 && strict.displayName == "x");
		Test.Assert(YamlSerializer.Read("max_retries: 3\nextra: 1\n", strict) case .Err(let unknown) && unknown.mKind == .UnknownKey && unknown.mLine == 2);
		// The document's own errors come first
		Test.Assert(YamlSerializer.Read("port: 1\nport: 2\n", settings) case .Err(let duplicate) && duplicate.mKind == .DuplicateKey);
	}

	/// Makes its error itself instead of through YamlBind
	struct OwnError : IYamlConverter<int32>
	{
		public static Result<void, YamlParseError> Read(YamlNode node, ref int32 target)
		{
			return .Err(YamlParseError(.InvalidValue, "never right", 7, 1, 0));
		}

		public static void Write(int32 value, YamlWriter writer)
		{
			writer.Scalar("0", .Plain);
		}
	}

	[YamlObject]
	class Unreadable
	{
		[YamlUseConverter(typeof(OwnError))]
		public int32 value;
	}

	static void CheckError(Result<void, YamlParseError> result, StringView expected)
	{
		if (result case .Err(let error))
		{
			let text = scope String();
			error.ToString(text);
			if (text != expected)
				Console.WriteLine("Expected: {}\nGot:      {}", expected, text);
			Test.Assert(text == expected);
		}
		else
			Test.FatalError("Expected an error");
	}

	[Test]
	public static void Errors_NameTheSource()
	{
		YamlReadConfig config = .();
		config.SourceName = "app.yaml";
		let inner = scope Inner();
		CheckError(YamlSerializer.Read("name: a\nport: high\n", inner, config), "app.yaml:2:7: /port: Expected an integer, found a string (`high`)");
		CheckError(YamlSerializer.Read("next:\n  next: {port: [1]}\n", inner, config), "app.yaml:2:16: /next/next/port: Expected an integer, found a sequence");
		CheckError(YamlSerializer.Read("port: high\n", inner), "1:7: /port: Expected an integer, found a string (`high`)");
		Point point = default;
		CheckError(YamlSerializer.Read("x: y\n", ref point, config), "app.yaml:1:4: /x: Expected an integer, found a string (`y`)");
		CheckError(YamlSerializer.Read("value: 1\n", scope Unreadable(), config), "app.yaml:7:1: /value: never right");
		// Nothing to read, for which there is no position
		CheckError(YamlSerializer.Read("# only a comment\n", inner, config), "app.yaml: Expected a mapping, found no document");
		CheckError(YamlSerializer.Read("", ref point, config), "app.yaml: Expected a mapping, found no document");
		CheckError(YamlSerializer.Read("", inner), "Expected a mapping, found no document");

		let items = scope List<Inner>();
		defer { ClearAndDeleteItems!(items); }
		CheckError(YamlSerializer.ReadAll("port: 1\n---\nport: x\n", items, config), "app.yaml:3:7: /port: Expected an integer, found a string (`x`)");

		// CollectErrors: returned error outlives the serializer's scoped document
		var collectConfig = config;
		collectConfig.CollectErrors = true;
		let collected = YamlSerializer.Read("port: [1, 2\n", inner, collectConfig);
		let noise = scope List<String>();
		defer { ClearAndDeleteItems!(noise); }
		for (int i < 32)
			noise.Add(new String('x', 64));
		Test.Assert(collected case .Err(let collectedError) && collectedError.mSource == "app.yaml" && !collectedError.mMessage.IsEmpty);

		// A file's path, unless the config has a name
		let path = scope $"{Path.GetTempPath(.. scope .())}yamlbeef-object-test.yaml";
		defer { File.Delete(path).IgnoreError(); }
		Test.Assert(File.WriteAllText(path, "port: high\n") case .Ok);
		CheckError(YamlSerializer.ReadFile(path, inner), scope $"{path}:1:7: /port: Expected an integer, found a string (`high`)");
		CheckError(YamlSerializer.ReadFile(path, inner, config), "app.yaml:1:7: /port: Expected an integer, found a string (`high`)");
		Test.Assert(File.WriteAllText(path, "") case .Ok);
		CheckError(YamlSerializer.ReadFile(path, inner), scope $"{path}: Expected a mapping, found no document");
	}

	[Test]
	public static void SourceName()
	{
		let path = scope $"{Path.GetTempPath(.. scope .())}yamlbeef-source-test.yaml";
		defer { File.Delete(path).IgnoreError(); }
		Test.Assert(File.WriteAllText(path, "? [a]\n: 1\n") case .Ok);
		let document = scope YamlDocument();
		Test.Assert(document.SourceName.IsEmpty);
		Test.Assert(document.ReadFile(path) case .Ok && document.SourceName == path);
		// The document's own errors after the read
		let json = scope String();
		CheckError(document.WriteJson(json), scope $"{path}:1:3: A collection as a mapping key cannot be written as JSON");
		// Read again by its own name, which the read replaces
		Test.Assert(document.ReadFile(document.SourceName) case .Ok && document.SourceName == path);
		var sameSource = YamlReadConfig();
		sameSource.SourceName = document.SourceName;
		Test.Assert(document.Read("a: 1\n", sameSource) case .Ok && document.SourceName == path);
		// Nodes read typed later still name it
		Test.Assert(File.WriteAllText(path, "port: high\n") case .Ok);
		Test.Assert(document.ReadFile(document.SourceName) case .Ok);
		CheckError(YamlSerializer.Read(document.Root, scope Inner()), scope $"{path}:1:7: /port: Expected an integer, found a string (`high`)");
		// It goes with the document
		Test.Assert(document.Read("a: 1\n") case .Ok && document.SourceName.IsEmpty);
		CheckError(YamlSerializer.Read(document.Root["a"], scope Inner()), "1:4: Expected a mapping, found an integer (`1`)");
		Test.Assert(document.ReadFile(path) case .Ok);
		document.Clear();
		Test.Assert(document.SourceName.IsEmpty);

		let stream = scope YamlStream();
		Test.Assert(File.WriteAllText(path, "a: 1\n---\nb: 2\n") case .Ok);
		Test.Assert(stream.ReadFile(path) case .Ok && stream.Count == 2 && stream[0].SourceName == path && stream[1].SourceName == path);
		Test.Assert(stream.ReadFile(stream[1].SourceName) case .Ok && stream.Count == 2 && stream[0].SourceName == path && stream[1].SourceName == path);
		// Reading a deleted file by its own SourceName still names the path in the I/O error
		Test.Assert(File.WriteAllText(path, "a: 1\n") case .Ok);
		Test.Assert(document.ReadFile(path) case .Ok);
		File.Delete(path).IgnoreError();
		Test.Assert(document.ReadFile(document.SourceName) case .Err(let missingDoc) && missingDoc.mSource == path);
		Test.Assert(stream.ReadFile(stream[1].SourceName) case .Err(let missingStream) && missingStream.mSource == path);
		Test.Assert(stream.Read("a: 1\n") case .Ok && stream[0].SourceName.IsEmpty);
	}

	[Test]
	public static void Aliases()
	{
		let settings = scope Settings();
		Test.Assert(YamlSerializer.Read("port: 1\ninner: &i {name: a, port: 5}\nservers: [*i, *i]\n", settings) case .Ok);
		Test.Assert(settings.servers.Count == 2 && settings.servers[1].port == 5 && settings.servers[0] != settings.inner);
		// A cycle cannot be copied
		let inner = scope Inner();
		Test.Assert(YamlSerializer.Read("&a {name: x, next: *a}\n", inner) case .Err(let cycle) && cycle.mKind == .CyclicAlias);
		Test.Assert(StringView(cycle.mMessage).Contains("The alias *a is inside"));
		// The copies count against MaxAliasExpansion
		YamlReadConfig config = .();
		config.MaxAliasExpansion = 10;
		let bomb = "port: 1\ninner: &i {name: a, port: 5}\nservers: [*i, *i, *i, *i, *i]\n";
		Test.Assert(YamlSerializer.Read(bomb, settings, config) case .Err(let budget) && budget.mKind == .ResourceLimitExceeded);
	}

	[Test]
	public static void Write()
	{
		let settings = scope Settings();
		Test.Assert(YamlSerializer.Read("host: a\nport: 2\ntags: ['yes', '12', plain]\ncolor: Red\nlimit: 4\nspace: s\nservers: []\n", settings) case .Ok);
		settings.ratio = 1;
		let output = scope String();
		Test.Assert(YamlSerializer.Write(settings, output) case .Ok);
		Test.Assert(output.Contains("host: a\n") && output.Contains("ratio: 1.0\n") && output.Contains("- 'yes'\n- '12'\n- plain\n") && output.Contains("namespace: null\n"));
		Test.Assert(output.Contains("weights: null\n") && output.Contains("servers: []\n") && output.Contains("color: Red\n") && output.Contains("limit: 4\n"));
		// What is written reads back the same
		let again = scope Settings();
		Test.Assert(YamlSerializer.Read(output, again) case .Ok);
		Test.Assert(again.host == "a" && again.port == 2 && again.ratio == 1 && again.tags[0] == "yes" && again.tags[1] == "12" && again.limit == 4);
		let strict = scope Strict();
		strict.maxRetries = 2;
		output.Clear();
		Test.Assert(YamlSerializer.Write(strict, output) case .Ok);
		Test.Assert(output == "max_retries: 2\n");
	}

	[Test]
	public static void Converters()
	{
		let station = scope Station();
		Test.Assert(YamlSerializer.Read("outside: 21.5C\nhistory: [20C, 19.5C]\nsensors: two\nscale: 0.1\n", station) case .Ok);
		Test.Assert(station.outside.mValue == 21.5 && station.history[1].mValue == 19.5 && station.sensors == 2 && station.scale == 0.1f);
		let output = scope String();
		Test.Assert(YamlSerializer.Write(station, output) case .Ok);
		Test.Assert(output == "outside: 21.5C\nhistory:\n- 20C\n- 19.5C\nsensors: two\nscale: 0.1\n");
		// (A read that fails leaves what it read so far: the list was emptied before its first item)
		Test.Assert(YamlSerializer.Read("history: [hot]\n", station) case .Err(let invalid) && invalid.mKind == .InvalidValue && invalid.mPath == "/history/0");
	}

	[Test]
	public static void Inheritance()
	{
		// Each level names its own fields
		let derived = scope Derived();
		Test.Assert(YamlSerializer.Read("id: 4\ndisplay_name: four\n", derived) case .Ok);
		Test.Assert(derived.id == 4 && derived.displayName == "four");
		let output = scope String();
		Test.Assert(YamlSerializer.Write(derived, output) case .Ok);
		Test.Assert(output == "id: 4\ndisplay_name: four\n");
	}

	[YamlObject(Discriminator = "kind")]
	abstract class Shape
	{
		public String label ~ delete _;
	}

	[YamlObject]
	class Circle : Shape
	{
		public double r;
	}

	[YamlObject(TypeName = "box")]
	class Square : Shape
	{
		public double side;
	}

	[YamlObject]
	class Drawing
	{
		public List<Shape> shapes ~ DeleteContainerAndItems!(_);
		public Shape main ~ delete _;
	}

	[YamlObject(Discriminator = "!", Naming = .SnakeCase)]
	class Step
	{
		public String name ~ delete _;
	}

	[YamlObject(Naming = .SnakeCase)]
	class RunStep : Step
	{
		public String command ~ delete _;
	}

	[YamlObject]
	class Pipeline
	{
		public List<Step> steps ~ DeleteContainerAndItems!(_);
	}

	[Test]
	public static void Polymorphism()
	{
		// A key names the class, anywhere in the mapping
		let drawing = scope Drawing();
		Test.Assert(YamlSerializer.Read("shapes:\n- kind: Circle\n  r: 2\n- {side: 3, kind: box, label: b}\nmain: {kind: Circle, r: 1}\n", drawing) case .Ok);
		Test.Assert(drawing.shapes.Count == 2 && (drawing.shapes[0] as Circle).r == 2 && (drawing.shapes[1] as Square).side == 3 && drawing.shapes[1].label == "b");
		Test.Assert(YamlSerializer.Read("main: {kind: box, side: 5}\n", drawing) case .Ok && (drawing.main as Square).side == 5);
		let output = scope String();
		Test.Assert(YamlSerializer.Write(drawing, output) case .Ok);
		Test.Assert(output.Contains("main:\n  kind: box\n  label: null\n  side: 5.0\n") && output.Contains("- kind: Circle\n"));
		let again = scope Drawing();
		Test.Assert(YamlSerializer.Read(output, again) case .Ok && (again.shapes[0] as Circle).r == 2 && (again.main as Square).side == 5);
		Test.Assert(YamlSerializer.Read("shapes: [{kind: hex}]\n", again) case .Err(let unknown) && unknown.mKind == .InvalidValue && unknown.mPath == "/shapes/0/kind");
		Test.Assert(YamlSerializer.Read("main: {r: 1}\n", again) case .Err(let missing) && missing.mKind == .MissingValue && missing.mPath == "/main");
		let circle = scope Circle();
		Test.Assert(YamlSerializer.Read("kind: box\nr: 1\n", circle) case .Err(let wrong) && wrong.mKind == .InvalidValue && wrong.mPath == "/kind");

		// Or the mapping's tag; no tag reads the base class
		let pipeline = scope Pipeline();
		Test.Assert(YamlSerializer.Read("steps:\n- !run_step {name: build, command: make}\n- name: plain\n", pipeline) case .Ok);
		Test.Assert((pipeline.steps[0] as RunStep).command == "make" && pipeline.steps[1].GetType() == typeof(Step) && pipeline.steps[1].name == "plain");
		output.Clear();
		Test.Assert(YamlSerializer.Write(pipeline, output) case .Ok);
		Test.Assert(output == "steps:\n- !run_step\n  name: build\n  command: make\n- !step\n  name: plain\n");
		let read = scope Pipeline();
		Test.Assert(YamlSerializer.Read(output, read) case .Ok && read.steps[0] is RunStep && read.steps[1].GetType() == typeof(Step));
		Test.Assert(YamlSerializer.Read("steps: [!other {name: x}]\n", read) case .Err(let tag) && tag.mKind == .InvalidValue && tag.mPath == "/steps/0");
	}

	[YamlObject]
	class Release
	{
		public YamlTimestamp date;
		public YamlTimestamp? built;
		public List<YamlTimestamp> history ~ delete _;
		public YamlBinary icon ~ delete _;
		public YamlBinary none ~ delete _;
		public List<YamlBinary> chunks ~ DeleteContainerAndItems!(_);
		public Dictionary<String, YamlBinary> files ~ DeleteDictionaryAndKeysAndValues!(_);
	}

	[Test]
	public static void TimestampsAndBinary()
	{
		// Timestamps tagged, implicit or in a string's form; base64 tagged or not
		let release = scope Release();
		Test.Assert(YamlSerializer.Read("date: 2001-12-14\nbuilt: !!timestamp 2001-12-14 21:59:43.10 -5\nhistory: ['2002-1-2t3:04:05Z']\nicon: !!binary R0lG\nnone: AAEC/w==\n", release) case .Ok);
		Test.Assert(release.date.Year == 2001 && release.date.Day == 14 && !release.date.HasTime);
		Test.Assert(release.built.Value.Hour == 21 && release.built.Value.Nanosecond == 100000000 && release.built.Value.OffsetMinutes == -300);
		Test.Assert(release.history[0].Month == 1 && release.history[0].HasZone && release.history[0].OffsetMinutes == 0);
		Test.Assert(release.icon.Count == 3 && release.icon[0] == (uint8)'G' && release.none.Count == 4 && release.none[3] == 0xFF);
		let output = scope String();
		Test.Assert(YamlSerializer.Write(release, output) case .Ok);
		Test.Assert(output == "date: 2001-12-14\nbuilt: 2001-12-14T21:59:43.1-05:00\nhistory:\n- 2002-01-02T03:04:05Z\nicon: !!binary R0lG\nnone: !!binary AAEC/w==\nchunks: null\nfiles: null\n");
		let again = scope Release();
		Test.Assert(YamlSerializer.Read(output, again) case .Ok && again.built.Value.OffsetMinutes == -300 && again.none[3] == 0xFF);
		Test.Assert(YamlSerializer.Read("date: tomorrow\n", again) case .Err(let notDate) && notDate.mKind == .TypeMismatch && notDate.mPath == "/date");
		Test.Assert(YamlSerializer.Read("icon: not base64!\n", again) case .Err(let notBinary) && notBinary.mKind == .TypeMismatch);
		Test.Assert(YamlSerializer.Read("icon: ~\nbuilt: null\n", again) case .Ok && again.icon == null && !again.built.HasValue);

		// In containers, which own them: refilled, the old items deleted (LeakSanitizer checks)
		let blobs = "chunks: [!!binary AAE=, AgM=, ~]\nfiles: {a: !!binary BA==, b: ~}\n";
		for (int i < 2)
			Test.Assert(YamlSerializer.Read(blobs, again) case .Ok);
		Test.Assert(again.chunks.Count == 3 && again.chunks[1][1] == 3 && again.chunks[2] == null && again.files["a"][0] == 4 && again.files["b"] == null);
		output.Clear();
		Test.Assert(YamlSerializer.Write(again, output) case .Ok);
		Test.Assert(output.Contains("chunks:\n- !!binary AAE=\n- !!binary AgM=\n- null\nfiles:\n  a: !!binary BA==\n  b: null\n"));
		Test.Assert(YamlSerializer.Read("chunks: [AAE=, '!']\n", again) case .Err(let badChunk) && badChunk.mPath == "/chunks/1");
	}

	/// A struct that holds a String, freed by its owner through its generated YamlRelease
	[YamlObject]
	struct Person
	{
		public String name;
		public int32 age;
	}

	/// Structs in every place that can hold one
	[YamlObject]
	struct Team
	{
		public String title;
		public Person lead;
		public Person? deputy;
		public List<Person> members;
		public Dictionary<String, Person> byRole;
		public Dictionary<int32, Person?> byNumber;
		public List<List<Person>> groups;
		public List<Team> sub;
		public YamlBinary badge;
		public Inner inner;
	}

	[YamlObject]
	class Teams
	{
		public Team main ~ _.YamlRelease();
		public Team? second ~ { if (_.HasValue) _.Value.YamlRelease(); };
		public Dictionary<String, Team> others ~ { if (_ != null) { for (let entry in _) { delete entry.key; entry.value.YamlRelease(); } delete _; } };
	}

	/// Structs that hold something, read over one another in every place, also by a repeated key, a merge
	/// and reads that fail (leaks and double frees show under LeakSanitizer and in Debug).
	[Test]
	public static void Structs_ReadAgain()
	{
		static void Team(String output, StringView name, int depth)
		{
			void Person(StringView of) => output.AppendF("{{name: \"{} of {}, a name long enough for the heap\", age: 3}}", of, name);
			output.AppendF("{{title: \"the title of {}, long enough for the heap\", lead: ", name);
			Person("the lead");
			output.Append(", deputy: ");
			Person("the deputy");
			output.Append(", members: [");
			Person("one");
			output.Append(", ");
			Person("two");
			output.Append("], byRole: {first: ");
			Person("a role");
			output.Append(", first: ");
			Person("the same role");
			output.Append("}, byNumber: {1: ");
			Person("a number");
			output.Append(", 1: null, 1: ");
			Person("the same number");
			output.Append(", 2: null}, groups: [[");
			Person("a group");
			output.Append("], []], badge: !!binary aGVsbG8gd29ybGQhISE=, inner: {name: \"an inner name long enough for the heap\"}, sub: ");
			if (depth == 0)
				output.Append("null}");
			else
			{
				output.Append('[');
				Team(output, scope $"{name}'s sub", depth - 1);
				output.Append("]}");
			}
		}
		let text = scope String("main: ");
		Team(text, "main", 2);
		text.Append("\nsecond: ");
		Team(text, "second", 1);
		text.Append("\nothers: {a: ");
		Team(text, "a", 1);
		text.Append(", a: ");
		Team(text, "the second a", 1);
		text.Append("}\nsecond: ");
		Team(text, "the last second", 0);
		text.Append("\nmain: ");
		Team(text, "the last main", 0);
		text.Append('\n');
		var config = YamlReadConfig();
		config.DuplicateKeys = .KeepAll;
		let teams = scope Teams();
		for (int i < 3)
		{
			if (YamlSerializer.Read(text, teams, config) case .Err(let error))
				Test.FatalError(scope $"{error}");
			Test.Assert(teams.main.lead.name.StartsWith("the lead of the last main") && teams.main.sub == null);
			Test.Assert(teams.second.Value.deputy.Value.name.StartsWith("the deputy of the last second"));
			Test.Assert(teams.main.byRole["first"].name.StartsWith("the same role") && teams.main.byNumber[1].Value.name.StartsWith("the same number"));
			Test.Assert(teams.others["a"].sub[0].title.StartsWith("the title of the second a's sub"));
		}
		// The same into an object that is not empty, each number in turn one that does not fit
		int from = 0;
		int failed = 0;
		while (true)
		{
			int at = text.IndexOf("age: 3", from);
			if (at < 0)
				break;
			text[at + 5] = 'x';
			Test.Assert(YamlSerializer.Read(text, teams, config) case .Err(let error) && error.mKind == .TypeMismatch);
			text[at + 5] = '3';
			from = at + 6;
			failed++;
		}
		Test.Assert(failed > 50);
		Test.Assert(YamlSerializer.Read(text, teams, config) case .Ok);
		Test.Assert(YamlSerializer.Read("main: {deputy: null, members: null, byRole: {}, byNumber: null, groups: []}\nsecond: null\nothers: null\n", teams) case .Ok);
		Test.Assert(!teams.second.HasValue && teams.others == null && teams.main.byRole.Count == 0);
	}

	[YamlObject]
	class Chain
	{
		public Chain next ~ delete _;
		public Dictionary<String, Chain> named ~ DeleteDictionaryAndKeysAndValues!(_);
	}

	/// Objects nest to MaxTypedDepth, through aliases too, which nest deeper than the text does.
	[Test]
	public static void MaxTypedDepth()
	{
		static String Nested(int depth, String output, StringView inner = "{}")
		{
			for (int i < depth - 1)
				output.Append("{next: ");
			output.Append(inner);
			output.Append('}', depth - 1);
			return output;
		}
		static int Depth(Chain chain) => chain == null ? 0 : 1 + Depth(chain.next);

		var config = YamlReadConfig();
		config.MaxTypedDepth = 20;
		let chain = scope Chain();
		Test.Assert(YamlSerializer.Read(Nested(20, scope .()), chain, config) case .Ok && Depth(chain) == 20);
		Test.Assert(YamlSerializer.Read(Nested(21, scope .()), chain, config) case .Err(let error) && error.mKind == .ResourceLimitExceeded);
		Test.Assert(error.mMessage.Contains("MaxTypedDepth (20)") && error.mPath.StartsWith("/next/next/") && error.mLine == 1);
		// (The count is right again after an error)
		let document = scope YamlDocument();
		Test.Assert(document.Read(scope $"[{Nested(21, scope .())}, {Nested(20, scope .())}]", config) case .Ok);
		for (int i < 3)
		{
			Test.Assert(YamlSerializer.Read(document.Root[0], chain) case .Err);
			let fresh = scope Chain();
			Test.Assert(YamlSerializer.Read(document.Root[1], fresh) case .Ok && Depth(fresh) == 20);
		}
		config.MaxTypedDepth = 0;
		Test.Assert(YamlSerializer.Read(Nested(400, scope .()), chain, config) case .Ok && Depth(chain) == 400);
		// The default: 400 levels, and an alias of 400 more in the innermost
		Test.Assert(YamlReadConfig().MaxTypedDepth == 512);
		Test.Assert(document.Read(scope $"- &a {Nested(400, scope .())}\n- {Nested(400, scope .(), "*a")}\n") case .Ok);
		Test.Assert(YamlSerializer.Read(document.Root[0], chain) case .Ok);
		Test.Assert(YamlSerializer.Read(document.Root[1], chain) case .Err(let deep) && deep.mKind == .ResourceLimitExceeded && deep.mMessage.Contains("MaxTypedDepth (512)"));
		// Skipped content nests as MaxDepth allows
		Test.Assert(YamlSerializer.Read(scope $"other: {Nested(500, scope .())}\n", chain) case .Ok);
	}

	[AllowDuplicates]
	enum Port { Web = 80, Http = 80, Tls = 443 }

	[YamlObject]
	class Values
	{
		public float single;
		public double number;
		public Port port;
		public List<float> singles ~ delete _;
		public Dictionary<Port, Port> ports ~ delete _;
		public YamlTimestamp? time;
	}

	/// What a field cannot hold, or YAML cannot, is an error, not another value.
	[Test]
	public static void Values_ThatDoNotFit()
	{
		let values = scope Values();
		// Rounded once, from the text (through a double the first two give the neighbor)
		Test.Assert(YamlSerializer.Read("singles: [7.038531e-26, 0x1000001000000001, .5, -1.5e3, 3.4028235e38, 1e-60, .inf, -.INF, .nan, 16777217, 0b1]", values) case .Err(let binary) && binary.mPath == "/singles/10");
		Test.Assert(YamlSerializer.Read("singles: [7.038531e-26, 0x1000001000000001, .5, -1.5e3, 3.4028235e38, 1e-60, .inf, -.INF, .nan, 16777217, 5., +2.5]", values) case .Ok);
		let singles = values.singles;
		// (By its bits: the compiler rounds the literal twice too)
		float first = singles[0];
		Test.Assert(*(uint32*)&first == 0x15AE43FD && singles[1] == 1152921642045800448.0f && singles[2] == 0.5f && singles[3] == -1500 && singles[4] == float.MaxValue);
		Test.Assert(singles[5] == 0 && singles[6] == float.PositiveInfinity && singles[7] == float.NegativeInfinity && singles[8].IsNaN && singles[9] == 16777216 && singles[10] == 5 && singles[11] == 2.5f);
		for (let text in StringView[]("single: 1e39", "single: -4e38", "single: 1e999", "number: 1e999", "number: -1e999", "single: 0x1000000000000000000000000000000000"))
			Test.Assert(YamlSerializer.Read(text, values) case .Err(let error) && error.mKind == .OutOfRange, scope String(text));
		let huge = scope String("number: 0x1")..Append('0', 300);
		Test.Assert(YamlSerializer.Read(huge, values) case .Err(let big) && big.mKind == .OutOfRange && big.mMessage.Length < 200);
		Test.Assert(YamlSerializer.Read("single: .inf\nnumber: -.inf", values) case .Ok && values.single.IsInfinity && values.number == double.NegativeInfinity);

		// Two cases of one value: both names are read, the first is written; no case is an error
		values.single = 1;
		values.number = 2;
		values.singles.Clear();
		Test.Assert(YamlSerializer.Read("port: Http\nports: {Http: Tls}", values) case .Ok && values.port == .Web && values.ports[.Web] == .Tls);
		let output = scope String();
		Test.Assert(YamlSerializer.Write(values, output) case .Ok && output.Contains("port: Web\n") && output.Contains("Web: Tls\n"), output);
		values.port = (Port)7;
		Test.Assert(YamlSerializer.Write(values, output..Clear()) case .Err(let noCase) && noCase.mKind == .InvalidValue && noCase.mMessage.StartsWith("7 is none of the cases"));
		values.port = .Tls;
		values.ports[(Port)8] = .Web;
		Test.Assert(YamlSerializer.Write(values, output..Clear()) case .Err(let noKey) && noKey.mKind == .InvalidValue);
		values.ports.Clear();
		values.time = YamlTimestamp();
		Test.Assert(YamlSerializer.Write(values, output..Clear()) case .Err(let noTime) && noTime.mKind == .InvalidValue);
	}

	[Test]
	public static void ReadAll()
	{
		let items = scope List<Inner>();
		defer { ClearAndDeleteItems!(items); }
		Test.Assert(YamlSerializer.ReadAll("name: a\n---\nname: b\nport: 2\n", items) case .Ok);
		Test.Assert(items.Count == 2 && items[1].name == "b" && items[1].port == 2);
	}
}
