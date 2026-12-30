using System;

namespace YamlBeef;

/// YamlDocument and YamlStream: composition (anchors, aliases, duplicate keys), values under each
/// schema, lookups and JSON output. The suite and the corpora check the documents' events and JSON
/// wholesale (test-yaml-suite.sh, test-yaml-corpus.sh); these pin the API and the policies.
static class YamlDocumentTests
{
	static String Json(YamlDocument document)
	{
		let output = new String();
		if (document.WriteJson(output) case .Err(let error))
			output.Set(scope $"error {error.mKind}");
		return output;
	}

	[Test]
	public static void Values_CoreSchema()
	{
		let document = scope YamlDocument();
		Test.Assert(document.Read("int: 0x1F\noctal: 0o17\ndecimal: 017\nfloat: 1.5e3\nbool: True\nnull: ~\nempty:\nstr: \"12\"\nno: no\nversion: 1.10\nbig: 123456789012345678901234567890\n") case .Ok);
		let root = document.Root;
		Test.Assert(root.Type == .Mapping && root.Count == 11);
		Test.Assert(root["int"].GetInt64() == 31);
		Test.Assert(root["octal"].GetInt64() == 15);
		Test.Assert(root["decimal"].GetInt64() == 17);
		Test.Assert(root["float"].GetDouble() == 1500);
		Test.Assert(root["bool"].TryGetBool(let b) && b);
		Test.Assert(root["null"].IsNull && root["empty"].IsNull);
		Test.Assert(root["str"].Type == .String && root["str"].GetString() == "12");
		// The Norway problem does not exist under Core
		Test.Assert(root["no"].GetString() == "no");
		Test.Assert(root["version"].Type == .Float && root["version"].Value == "1.10");
		Test.Assert(root["big"].IntKind == .Big && !root["big"].TryGetInt64(?));
		let digits = scope String();
		Test.Assert(root["big"].AppendInteger(digits) && digits == "123456789012345678901234567890");
		Test.Assert(root["int"].ResolvedTag == "tag:yaml.org,2002:int");
		Test.Assert(root["missing"].IsValid == false && root["missing"].GetInt64(7) == 7);
	}

	[Test]
	public static void Values_ExplicitTags()
	{
		let document = scope YamlDocument();
		Test.Assert(document.Read("- !!int \"42\"\n- !!str 42\n- !!float 1\n- !!int abc\n- ! 12\n- !local 12\n- !!binary aGk=\n") case .Ok);
		let root = document.Root;
		Test.Assert(root[0].GetInt64() == 42);
		Test.Assert(root[1].Type == .String);
		Test.Assert(root[2].Type == .Float && root[2].GetDouble() == 1);
		Test.Assert(root[3].Type == .Invalid);
		Test.Assert(root[4].Type == .String && root[4].Tag == "!");
		Test.Assert(root[5].Type == .String && root[5].Tag == "!local");
		Test.Assert(root[6].Type == .Binary && root[6].Tag == "tag:yaml.org,2002:binary");
		// An invalid value cannot be written as JSON
		let json = Json(document);
		Test.Assert(json == "error InvalidValue");
		delete json;
	}

	[Test]
	public static void Schemas()
	{
		let document = scope YamlDocument();
		YamlReadConfig config = .();
		config.Schema = .Yaml11;
		Test.Assert(document.Read("- yes\n- 0123\n- 1:20\n- 1_000\n- 0b101\n- 1e3\n", config) case .Ok);
		Test.Assert(document.Root[0].GetBool() == true);
		Test.Assert(document.Root[1].GetInt64() == 83);
		Test.Assert(document.Root[2].GetInt64() == 80);
		Test.Assert(document.Root[3].GetInt64() == 1000);
		Test.Assert(document.Root[4].GetInt64() == 5);
		Test.Assert(document.Root[5].Type == .String);

		// `%YAML 1.1` selects the 1.1 schema (unless Yaml11Directive is off)
		Test.Assert(document.Read("%YAML 1.1\n---\ncountry: NO\n") case .Ok);
		Test.Assert(document.Schema == .Yaml11 && document.Root["country"].Type == .Bool);
		config = .();
		config.Yaml11Directive = false;
		Test.Assert(document.Read("%YAML 1.1\n---\ncountry: NO\n", config) case .Ok);
		Test.Assert(document.Schema == .Core && document.Root["country"].Type == .String);

		config = .();
		config.Schema = .Failsafe;
		Test.Assert(document.Read("- 1\n- ~\n- !!int 1\n", config) case .Ok);
		Test.Assert(document.Root[0].Type == .String && document.Root[1].Type == .String && document.Root[2].Type == .Invalid);

		config.Schema = .Json;
		Test.Assert(document.Read("- True\n- 017\n- 17\n- -0.5e3\n- null\n", config) case .Ok);
		Test.Assert(document.Root[0].Type == .String && document.Root[1].Type == .String);
		Test.Assert(document.Root[2].GetInt64() == 17 && document.Root[3].GetDouble() == -500 && document.Root[4].IsNull);
	}

	[Test]
	public static void DuplicateKeys()
	{
		let document = scope YamlDocument();
		Test.Assert(document.Read("a: 1\nb: 2\na: 3\n") case .Err(let error) && error.mKind == .DuplicateKey && error.mLine == 3 && error.mColumn == 1);
		// Compared as values: 1 and 0x1 are the same int, `a` and "a" the same string, ~ and empty the same null
		Test.Assert(document.Read("1: a\n0x1: b\n") case .Err(let e1) && e1.mKind == .DuplicateKey);
		Test.Assert(document.Read("a: 1\n\"a\": 2\n") case .Err(let e2) && e2.mKind == .DuplicateKey);
		Test.Assert(document.Read("~: a\n: b\n") case .Err(let e3) && e3.mKind == .DuplicateKey);
		Test.Assert(document.Read("\"1\": a\n1: b\n1.0: c\n") case .Ok);
		Test.Assert(document.Read("&k a: 1\n*k : 2\n") case .Err(let e4) && e4.mKind == .DuplicateKey);
		// Collections are only equal to themselves
		Test.Assert(document.Read("[a]: 1\n[a]: 2\n") case .Ok);

		YamlReadConfig config = .();
		config.DuplicateKeys = .LastWins;
		Test.Assert(document.Read("a: 1\nb: 2\na: {x: 3}\n", config) case .Ok);
		let json = Json(document);
		Test.Assert(json == "{\"b\":2,\"a\":{\"x\":3}}");
		delete json;
		config.DuplicateKeys = .FirstWins;
		Test.Assert(document.Read("a: 1\nb: 2\na: {x: 3}\nc: 4\n", config) case .Ok);
		let first = Json(document);
		Test.Assert(first == "{\"a\":1,\"b\":2,\"c\":4}");
		delete first;
		config.DuplicateKeys = .KeepAll;
		Test.Assert(document.Read("a: 1\na: 2\n", config) case .Ok);
		Test.Assert(document.Root.Count == 2 && document.Root["a"].GetInt64() == 1);

		// An alias to a dropped entry's node: the first becomes a copy with the anchor, later ones
		// refer to it, before and after the drop
		config.DuplicateKeys = .LastWins;
		Test.Assert(document.Read("a: &x {k: [1, *x]}\nb: *x\na: 2\nc: *x\n", config) case .Ok);
		let output = scope String();
		Test.Assert(document.Write(output) case .Ok);
		Test.Assert(output == "b: &x\n  k:\n  - 1\n  - *x\na: 2\nc: *x\n");
		Test.Assert(document.Root["c"].Resolved == document.Root["b"] && document.Root["b"]["k"][1].Resolved == document.Root["b"]);
		config.DuplicateKeys = .FirstWins;
		Test.Assert(document.Read("a: 1\na: &y [2]\nb: *y\n", config) case .Ok);
		Test.Assert(document.Write(output..Clear()) case .Ok);
		Test.Assert(output == "a: 1\nb: &y\n- 2\n");
	}

	[Test]
	public static void Aliases()
	{
		let document = scope YamlDocument();
		Test.Assert(document.Read("base: &b {x: 1}\nuse: *b\nagain: *b\n") case .Ok);
		let use = document.Root["use"];
		Test.Assert(use.IsAlias && use.Anchor == "b" && use.Resolved == document.Root["base"]);
		Test.Assert(use["x"].GetInt64() == 1);
		let json = Json(document);
		Test.Assert(json == "{\"base\":{\"x\":1},\"use\":{\"x\":1},\"again\":{\"x\":1}}");
		delete json;

		// The most recent anchor of a name
		Test.Assert(document.Read("- &a 1\n- *a\n- &a 2\n- *a\n") case .Ok);
		Test.Assert(document.Root[1].GetInt64() == 1 && document.Root[3].GetInt64() == 2);

		Test.Assert(document.Read("a: *nothing\n") case .Err(let error) && error.mKind == .UndefinedAlias && error.mLine == 1 && error.mColumn == 4);
		// Anchors do not carry over to the next document
		let stream = scope YamlStream();
		Test.Assert(stream.Read("&a x\n--- *a\n") case .Err(let e2) && e2.mKind == .UndefinedAlias && stream.Count == 0);
	}

	[Test]
	public static void Cycles()
	{
		// Legal in a document; JSON cannot hold them
		let document = scope YamlDocument();
		Test.Assert(document.Read("&a [*a]\n") case .Ok);
		Test.Assert(document.Root[0].Resolved == document.Root);
		let json = Json(document);
		Test.Assert(json == "error CyclicAlias");
		delete json;
		Test.Assert(document.Read("&m {self: *m}\n") case .Ok);
		let json2 = Json(document);
		Test.Assert(json2 == "error CyclicAlias");
		delete json2;
	}

	[Test]
	public static void AliasExpansionBudget()
	{
		// Billion laughs: 9 levels of 9 aliases are 9^9 nodes expanded; the document stays small
		let input = scope String("a: &a [x, x, x, x, x, x, x, x, x]\n");
		for (char8 c = 'b'; c <= 'i'; c++)
		{
			input.AppendF("{0}: &{0} [", c);
			for (int i < 9)
				input.AppendF(i == 0 ? "*{0}" : ", *{0}", (char8)(c - 1));
			input.Append("]\n");
		}
		let document = scope YamlDocument();
		Test.Assert(document.Read(input) case .Ok);
		Test.Assert(document.NodeCount < 200);
		let json = Json(document);
		Test.Assert(json == "error ResourceLimitExceeded");
		delete json;

		YamlReadConfig config = .();
		config.MaxAliasExpansion = 100;
		Test.Assert(document.Read("a: &a [1, 2, 3]\nb: [*a, *a, *a]\n", config) case .Ok);
		let small = Json(document);
		Test.Assert(small == "{\"a\":[1,2,3],\"b\":[[1,2,3],[1,2,3],[1,2,3]]}");
		delete small;
		config.MaxAliasExpansion = 5;
		Test.Assert(document.Read("a: &a [1, 2, 3]\nb: [*a, *a, *a]\n", config) case .Ok);
		let limited = Json(document);
		Test.Assert(limited == "error ResourceLimitExceeded");
		delete limited;
	}

	[Test]
	public static void Documents()
	{
		let document = scope YamlDocument();
		Test.Assert(document.Read("") case .Ok);
		Test.Assert(!document.Root.IsValid);
		Test.Assert(document.Read("a\n---\nb\n") case .Err(let error) && error.mKind == .MultipleDocuments && error.mLine == 2);
		Test.Assert(document.Read("--- !!map &m\n? [a]\n: x\n...\n") case .Ok);
		Test.Assert(document.HasExplicitStart && document.HasExplicitEnd);
		Test.Assert(document.Root.Tag == "tag:yaml.org,2002:map" && document.Root.Anchor == "m");
		for (let entry in document.Root.Entries)
		{
			Test.Assert(entry.Key.Kind == .Sequence && entry.Key[0].Value == "a" && entry.Value.Value == "x");
			Test.Assert(entry.Key.IsKey && !entry.Value.IsKey);
		}
		let json = Json(document);
		Test.Assert(json == "error NotRepresentable");
		delete json;

		let stream = scope YamlStream();
		Test.Assert(stream.Read("a: 1\n---\n- b\n...\n%YAML 1.2\n---\nc\n") case .Ok);
		Test.Assert(stream.Count == 3);
		Test.Assert(stream[0].Root["a"].GetInt64() == 1 && stream[1].Root[0].Value == "b" && stream[2].Version == (1, 2));
		int count = 0;
		for (let child in stream[1].Root.Children)
			count++;
		Test.Assert(count == 1);
	}

	[Test]
	public static void StreamsAgree()
	{
		let input = "base: &b {x: 1, y: [a, b]}\nlist:\n- *b\n- \"long string value beyond the stream buffer\"\n";
		let fromMemory = scope YamlDocument();
		Test.Assert(fromMemory.Read(input) case .Ok);
		let fromStream = scope YamlDocument();
		let stream = scope YamlTestStream(input, 1);
		YamlReadConfig config = .();
		config.StreamBufferBytes = 16;
		Test.Assert(fromStream.Read(stream, config) case .Ok);
		let a = Json(fromMemory);
		let b = Json(fromStream);
		Test.Assert(a == b && a.Contains("\"list\":[{\"x\":1"));
		delete a;
		delete b;
	}

	[Test]
	public static void TextPolicy_IsPlainBlock()
	{
		uint8[32] buf = default;
		for (int i < 32)
			buf[i] = (uint8)'a';
		for (int pos < 32)
		{
			uint8 saved = buf[pos];
			for (int val < 256)
			{
				buf[pos] = (uint8)val;
				uint64[4] words = ?;
				Internal.MemCpy(&words[0], &buf[0], 32);
				bool expected = val < 0x80;
				Test.Assert(YamlText.IsPlainBlock(words[0], words[1], words[2], words[3]) == expected);
			}
			buf[pos] = saved;
		}
	}
}
