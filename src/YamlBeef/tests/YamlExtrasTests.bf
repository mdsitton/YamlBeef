using System;
using System.Collections;

namespace YamlBeef;

/// Phase 7's extras: merge keys, lenient mode, YAML 1.1's types.
static class YamlExtrasTests
{
	static String Json(YamlDocument document)
	{
		let output = new String();
		if (document.WriteJson(output) case .Err(let error))
			output.Set(scope $"error {error.mKind}");
		return output;
	}

	[YamlObject]
	class Service
	{
		public String image ~ delete _;
		public int32 replicas;
		public Dictionary<String, String> labels ~ DeleteDictionaryAndKeysAndValues!(_);
	}

	[Test]
	public static void E182_MergeKeys()
	{
		let document = scope YamlDocument();
		Test.Assert(document.Read("base: &b {x: 1, y: 2}\nd:\n  <<: *b\n  y: 3\n") case .Ok);
		let d = document.Root["d"];
		Test.Assert(d["x"].GetInt64() == 1 && d["y"].GetInt64() == 3);
		var json = Json(document);
		Test.Assert(json == "{\"base\":{\"x\":1,\"y\":2},\"d\":{\"x\":1,\"y\":3}}");
		delete json;
		// The document keeps `<<` as written
		Test.Assert(d.Count == 2);
		for (let entry in d.Entries)
		{
			Test.Assert(entry.Key.Value == "<<" || entry.Key.Value == "y");
			break;
		}
		// Off: `<<` is an ordinary key
		YamlReadConfig config = .();
		config.MergeKeys = false;
		Test.Assert(document.Read("base: &b {x: 1, y: 2}\nd:\n  <<: *b\n  y: 3\n", config) case .Ok);
		Test.Assert(!document.Root["d"]["x"].IsValid && document.Root["d"]["<<"]["x"].GetInt64() == 1);
		json = Json(document);
		Test.Assert(json == "{\"base\":{\"x\":1,\"y\":2},\"d\":{\"<<\":{\"x\":1,\"y\":2},\"y\":3}}");
		delete json;
	}

	[Test]
	public static void MergeKeysWritten()
	{
		// A merge key stays plain when written (a quoted `<<` would be an ordinary key)
		let document = scope YamlDocument();
		Test.Assert(document.Read("b: &b {x: 1}\nd:\n  <<: *b\n  z: 2\n") case .Ok);
		let output = scope String();
		Test.Assert(document.Write(output, .()) case .Ok);
		Test.Assert(output == "b: &b\n  x: 1\nd:\n  <<: *b\n  z: 2\n");
		// An edit that changes a collection's kind drops a standard tag of the other kind
		Test.Assert(document.Read("s: !!seq [a]\n") case .Ok);
		document.Root["s"].SetMapping().Add("k").SetString("v");
		output.Clear();
		Test.Assert(document.Write(output, .()) case .Ok);
		Test.Assert(output == "s:\n  k: v\n");
		Test.Assert(document.Read(output) case .Ok);
	}

	[Test]
	public static void E183_MergeSequences()
	{
		let document = scope YamlDocument();
		// Earlier mappings win, explicit keys win wherever they are, merges nest
		Test.Assert(document.Read("a: &a {x: 1}\nb: &b {x: 2, y: 2, <<: {z: 3}}\nc:\n  w: 0\n  <<: [*a, *b]\n  y: 9\n") case .Ok);
		let c = document.Root["c"];
		Test.Assert(c["x"].GetInt64() == 1 && c["y"].GetInt64() == 9 && c["z"].GetInt64() == 3 && c["w"].GetInt64() == 0);
		let json = Json(document);
		Test.Assert(json.EndsWith("\"c\":{\"w\":0,\"x\":1,\"z\":3,\"y\":9}}"));
		delete json;
	}

	[Test]
	public static void E184_MergeErrors()
	{
		let document = scope YamlDocument();
		// A quoted `<<` is an ordinary key
		Test.Assert(document.Read("b: &b {x: 1}\nd:\n  \"<<\": *b\n") case .Ok && !document.Root["d"]["x"].IsValid);
		Test.Assert(document.Read("d:\n  <<: 1\n") case .Err(let notMapping) && notMapping.mKind == .InvalidValue && notMapping.mLine == 2);
		Test.Assert(document.Read("d:\n  <<: [{a: 1}, 2]\n") case .Err(let notMappings) && notMappings.mKind == .InvalidValue);
		// A mapping merged into itself
		Test.Assert(document.Read("&a {<<: *a, x: 1}\n") case .Ok);
		let json = Json(document);
		Test.Assert(json == "error CyclicAlias");
		delete json;
	}

	[Test]
	public static void E054_Lenient()
	{
		let input = "k: [\n  a\n]\nm: {\n  x: 1\n}\n";
		let document = scope YamlDocument();
		Test.Assert(document.Read(input) case .Err(let strict) && strict.mKind == .InvalidIndentation && strict.mLine == 3);
		YamlReadConfig config = .();
		config.Lenient = true;
		Test.Assert(document.Read(input, config) case .Ok);
		Test.Assert(document.Root["k"][0].Value == "a" && document.Root["m"]["x"].GetInt64() == 1);
		let reader = scope YamlReader(input, config);
		while (reader.Next() case .Ok(let event) && event != .StreamEnd)
		{
		}
		Test.Assert(reader.Warnings.Count == 2 && reader.Warnings[0].mKind == .UnderIndentedFlow && reader.Warnings[0].mLine == 3);
		// Flow lines and quoted lines under-indented or indented with a tab, as libyaml and PyYAML read
		// them (the suite's 9C9N, Y79Y/003, QB6E, DK95/01, errors without Lenient)
		let texts = StringView[]("flow: [a,\nb,\nc]\n", "- [\n\tfoo,\n foo\n ]\n", "quoted: \"a\nb\nc\"\n", "foo: \"bar\n\tbaz\"\n");
		let jsons = StringView[]("{\"flow\":[\"a\",\"b\",\"c\"]}", "[[\"foo\",\"foo\"]]", "{\"quoted\":\"a b c\"}", "{\"foo\":\"bar baz\"}");
		for (int i < texts.Count)
		{
			Test.Assert(document.Read(texts[i]) case .Err(let error) && error.mKind == .InvalidIndentation);
			Test.Assert(document.Read(texts[i], config) case .Ok);
			let output = scope String();
			Test.Assert(document.WriteJson(output) case .Ok && output == jsons[i]);
		}
		let quoted = scope YamlReader("k: \"a\nb\"\n", config);
		while (quoted.Next() case .Ok(let event) && event != .StreamEnd)
		{
		}
		Test.Assert(quoted.Warnings.Count == 1 && quoted.Warnings[0].mKind == .UnderIndentedQuoted && quoted.Warnings[0].mLine == 2);
	}

	[Test]
	public static void Yaml11Types()
	{
		let document = scope YamlDocument();
		Test.Assert(document.Read("- !!timestamp 2001-12-14t21:59:43.10-05:00\n- !!timestamp 2001-12-14\n- 2001-12-14\n- !!binary aGVs\n  bG8=\n- !!timestamp 2001-13-01\n- !!binary a=b\n") case .Ok);
		let root = document.Root;
		Test.Assert(root[0].TryGetTimestamp(let t) && t.Year == 2001 && t.Day == 14 && t.HasTime && t.Hour == 21 && t.Nanosecond == 100000000 && t.HasZone && t.OffsetMinutes == -300);
		Test.Assert(root[1].TryGetTimestamp(let date) && !date.HasTime && date.Month == 12);
		// Implicit only under YAML 1.1
		Test.Assert(root[2].Type == .String && !root[2].TryGetTimestamp(?));
		let bytes = scope List<uint8>();
		Test.Assert(root[3].TryGetBinary(bytes) && bytes.Count == 5 && bytes[0] == 'h' && bytes[4] == 'o');
		Test.Assert(root[4].Type == .Invalid && root[5].Type == .Invalid);
		YamlReadConfig config = .();
		config.Schema = .Yaml11;
		Test.Assert(document.Read("a: 2001-12-14 21:59:43.10 -5\nb: 2002-1-1\n", config) case .Ok);
		Test.Assert(document.Root["a"].TryGetTimestamp(let spaced) && spaced.Second == 43 && spaced.OffsetMinutes == -300 && document.Root["b"].Type == .String);
		// Collections: !!set, !!omap, !!pairs by their shape
		Test.Assert(document.Read("--- !!set\n? a\n? b\n") case .Ok);
		Test.Assert(document.Read("--- !!set\na: 1\n") case .Err(let set) && set.mKind == .InvalidValue);
		Test.Assert(document.Read("--- !!omap\n- a: 1\n- b: 2\n") case .Ok);
		Test.Assert(document.Read("--- !!omap\n- a: 1\n- a: 2\n") case .Err(let omap) && omap.mKind == .InvalidValue);
		Test.Assert(document.Read("--- !!pairs\n- a: 1\n- a: 2\n") case .Ok);
		Test.Assert(document.Read("--- !!pairs\n- [a]\n") case .Err);
		Test.Assert(document.Read("--- !!seq\na: 1\n") case .Err(let seq) && seq.mKind == .InvalidValue);
		// JSON writes them as their text
		Test.Assert(document.Read("[!!timestamp 2001-12-14, !!binary aGk=]") case .Ok);
		let json = Json(document);
		Test.Assert(json == "[\"2001-12-14\",\"aGk=\"]");
		delete json;
	}

	[Test]
	public static void TypedMerges()
	{
		let service = scope Service();
		let input = "defaults: &d\n  image: app:1\n  replicas: 2\n  labels: &l {tier: web}\nservice:\n  <<: *d\n  replicas: 5\n  labels:\n    <<: *l\n    team: a\n";
		let document = scope YamlDocument();
		Test.Assert(document.Read(input) case .Ok);
		Test.Assert(YamlSerializer.Read(document.Root["service"], service) case .Ok);
		Test.Assert(service.image == "app:1" && service.replicas == 5 && service.labels["tier"] == "web" && service.labels["team"] == "a");
	}
}
