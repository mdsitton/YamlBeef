using System;

namespace YamlBeef;

/// YamlWriter and the documents' Write: quoting (spec-reference §15's emitter cases 191-195), layout,
/// options and misuse. The suite and the corpora check that the output reads back (test-yaml-suite.sh's
/// emit, canonical and parse-out modes; test-yaml-corpus.sh).
static class YamlWriterTests
{
	/// `value` written alone with the writer's choice, without the final line break.
	static void CheckScalar(StringView value, StringView expected, YamlWriteStyle style = .Auto)
	{
		let output = scope String();
		let writer = scope YamlWriter(output);
		writer.StartDocument();
		writer.Scalar(value, style);
		writer.EndDocument();
		Test.Assert(writer.Finish() case .Ok);
		if (output.EndsWith('\n'))
			output.RemoveFromEnd(1);
		if (output != expected)
			Console.WriteLine("Value {}: expected [{}], got [{}]", value, expected, output);
		Test.Assert(output == expected);
	}

	/// `value` as the value of key `k`, the whole output.
	static void CheckValue(StringView value, StringView expected)
	{
		let output = scope String();
		let writer = scope YamlWriter(output);
		writer.StartDocument();
		writer.StartMapping();
		writer.Scalar("k");
		writer.Scalar(value);
		writer.EndMapping();
		writer.EndDocument();
		Test.Assert(writer.Finish() case .Ok);
		if (output != expected)
			Console.WriteLine("Value {}: expected [{}], got [{}]", value, expected, output);
		Test.Assert(output == expected);
	}

	/// The document read from `input`, written with `options`, must be `expected` and read back to the
	/// same JSON.
	static void CheckDocument(StringView input, StringView expected, YamlWriteOptions options = .())
	{
		let document = scope YamlDocument();
		Test.Assert(document.Read(input) case .Ok);
		let output = scope String();
		Test.Assert(document.Write(output, options) case .Ok);
		if (output != expected)
			Console.WriteLine("Input:\n{}Expected:\n{}Got:\n{}", input, expected, output);
		Test.Assert(output == expected);
		let again = scope YamlDocument();
		Test.Assert(again.Read(output) case .Ok);
		// The same data (or the same reason JSON cannot hold it: a cycle, a collection key)
		let json = scope String();
		let jsonAgain = scope String();
		YamlErrorKind kind = .IoError;
		YamlErrorKind kindAgain = .IoError;
		if (document.WriteJson(json) case .Err(let error))
			kind = error.mKind;
		if (again.WriteJson(jsonAgain) case .Err(let errorAgain))
			kindAgain = errorAgain.mKind;
		Test.Assert(kind == kindAgain && json == jsonAgain);
	}

	[Test]
	public static void E191_RetypedStringsAreQuoted()
	{
		for (let value in StringView[]("yes", "No", "on", "y", "~", "null", "true", "123", "0o7", "0x1", "1e3", ".5", "1:20", "0123",
			"1_000", "2001-12-14", "<<", "", ".inf", "-.inf", ".NaN", "False", "OFF"))
		{
			let quoted = scope String()..AppendF("'{}'", value);
			CheckScalar(value, quoted);
		}
		// Asked for plain, they stay plain (an integer stays an integer)
		CheckScalar("123", "123", .Plain);
		CheckScalar("~", "~", .Plain);
	}

	[Test]
	public static void E192_IndicatorsAndSpaces()
	{
		for (let value in StringView[]("-", "- a", "?", ": x", "#x", "x #y", "x: y", "x:", "@x", "%x", "!x", "&x", "*x", "[x", "{x", "|x", ">x",
			"'x", "\"x", "---", "...", " a", "a ", "`x"))
		{
			let quoted = scope String();
			quoted.Append('\'');
			for (let c in value)
			{
				if (c == '\'')
					quoted.Append('\'');
				quoted.Append(c);
			}
			quoted.Append('\'');
			CheckScalar(value, quoted);
		}
		CheckScalar("a\tb", "\"a\\tb\"");
		for (let value in StringView[]("x#y", "a:b", "-1x", "\u{E9}", "a b", "?x", ":x", "-x", "a'b", "a\"b", "http://a.b/c?d=e#f"))
			CheckScalar(value, value);
	}

	[Test]
	public static void E193_BlockAndDoubleQuoted()
	{
		CheckValue("a\nb", "k: |-\n  a\n  b\n");
		CheckValue("a\nb\n", "k: |\n  a\n  b\n");
		CheckValue("a\n\n", "k: |+\n  a\n\n");
		CheckValue(" a\nb", "k: |2-\n   a\n  b\n");
		CheckValue("\na\n", "k: |\n\n  a\n");
		CheckScalar("a\u{7}", "\"a\\a\"");
		CheckScalar("a\u{2028}b", "\"a\\Lb\"");
		CheckScalar("a\u{85}b\u{FEFF}\u{9F}", "\"a\\Nb\\uFEFF\\x9F\"");
		CheckScalar("tab\tend", "\"tab\\tend\"");
		// Trailing white space on a line is not left to editors: quoted
		CheckValue("a \nb", "k: \"a \\nb\"\n");
		// Folded only when asked for: one blank line per line break between lines that fold
		let output = scope String();
		let writer = scope YamlWriter(output);
		writer.StartDocument();
		writer.StartMapping();
		writer.Scalar("k");
		writer.Scalar("one\ntwo\n  three\nfour\n", .Folded);
		writer.EndMapping();
		writer.EndDocument();
		Test.Assert(output == "k: >\n  one\n\n  two\n    three\n  four\n");
		let document = scope YamlDocument();
		Test.Assert(document.Read(output) case .Ok);
		Test.Assert(document.Root["k"].Value == "one\ntwo\n  three\nfour\n");
	}

	[Test]
	public static void E195_AnchorsAndAliases()
	{
		CheckDocument("a: &x [1, two]\nb: *x\nc: &y\n  d: e\n", "a: &x\n- 1\n- two\nb: *x\nc: &y\n  d: e\n");
		CheckDocument("&r a: *r\n", "&r a: *r\n");
		// A cycle is written as an alias inside its anchor's node
		CheckDocument("&s [*s]\n", "&s\n- *s\n");
	}

	[Test]
	public static void Layout()
	{
		CheckDocument("a:\n  b: 1\n  c: [x, {d: 2}]\ne: []\nf: {}\ng:\n- - h\n  - i\n- j: k\n  l: m\n",
			"a:\n  b: 1\n  c:\n  - x\n  - d: 2\ne: []\nf: {}\ng:\n- - h\n  - i\n- j: k\n  l: m\n");
		// Collection keys and keys that cannot be implicit use `?`
		CheckDocument("? [a, b]\n: c\n? |\n  multi\n  line\n: d\n", "? - a\n  - b\n: c\n\"multi\\nline\\n\": d\n");
		// Tags as written, numbers as read
		CheckDocument("a: !!int 0x1F\nb: !local x\nc: !<tag:example.com,2000:t> y\nd: 0o17\ne: -.inf\nf: ~\ng:\n", "a: !!int 0x1F\nb: !local x\nc: !<tag:example.com,2000:t> y\nd: 0o17\ne: -.inf\nf: ~\ng:\n");
		// Options
		YamlWriteOptions options = .();
		options.Indent = 4;
		options.IndentSequences = true;
		options.Quotes = .Double;
		CheckDocument("a:\n  b: [x, 'yes']\n", "a:\n    b:\n        - x\n        - \"yes\"\n", options);
		// Documents
		let stream = scope YamlStream();
		Test.Assert(stream.Read("a\n---\n- b\n...\n--- !!str\n") case .Ok);
		let output = scope String();
		Test.Assert(stream.Write(output) case .Ok);
		// (An empty string, tagged or not, is written `''`)
		Test.Assert(output == "a\n---\n- b\n--- !!str ''\n");
		// An empty root needs its `---`
		Test.Assert(stream.Read("---\n") case .Ok);
		output.Clear();
		Test.Assert(stream.Write(output) case .Ok);
		Test.Assert(output == "---\n");
	}

	[Test]
	public static void Width()
	{
		YamlWriteOptions options = .();
		options.Width = 20;
		// Plain, quoted and folded scalars break at single spaces; a plain line does not start with an
		// indicator; keys, flow collections and literal blocks stay as they are
		CheckDocument("text: one two three four five six\n", "text: one two three\n  four five six\n", options);
		CheckDocument("- a b c d e f g h i j k l m n o p\n- 'q r s t u v w x y z: a b c d e'\n- \"one\\ttwo three four five six\"\n",
			"- a b c d e f g h i\n  j k l m n o p\n- 'q r s t u v w x y\n  z: a b c d e'\n- \"one\\ttwo three\n  four five six\"\n", options);
		CheckDocument("a: b - c - d - e - f - g\n", "a: b - c - d - e -\n  f - g\n", options);
		CheckDocument("long key with many words here: x\n", "long key with many words here: x\n", options);
		CheckDocument("averyveryverylongwordwithoutspaces and more\n", "averyveryverylongwordwithoutspaces\n  and more\n", options);
		CheckDocument("t: a b c d e f g h i j k l m n o p\nl: |\n  aaa bbb ccc ddd eee fff ggg\n",
			"t: a b c d e f g h i\n  j k l m n o p\nl: |\n  aaa bbb ccc ddd eee fff ggg\n", options);

		let output = scope String();
		let writer = scope YamlWriter(output, options);
		writer.StartDocument();
		writer.StartMapping();
		writer.Scalar("f");
		writer.Scalar("aaa bbb ccc ddd eee fff ggg\n  kept as it is is it\nhhh iii\n", .Folded);
		writer.Scalar("flow");
		writer.StartSequence(.Flow);
		writer.Scalar("a b c d e f g h i j k l");
		writer.EndSequence();
		writer.EndMapping();
		writer.EndDocument();
		Test.Assert(writer.Finish() case .Ok);
		Test.Assert(output == "f: >\n  aaa bbb ccc ddd\n  eee fff ggg\n    kept as it is is it\n  hhh iii\nflow: [a b c d e f g h i j k l]\n");
		let document = scope YamlDocument();
		Test.Assert(document.Read(output) case .Ok);
		Test.Assert(document.Root["f"].Value == "aaa bbb ccc ddd eee fff ggg\n  kept as it is is it\nhhh iii\n");
	}

	[Test]
	public static void Flow()
	{
		let output = scope String();
		let writer = scope YamlWriter(output);
		writer.StartDocument();
		writer.StartMapping(.Flow, "m");
		writer.Scalar("a");
		writer.StartSequence();
		writer.Scalar("x, y");
		writer.Scalar("");
		writer.Scalar("multi\nline");
		writer.EndSequence();
		writer.StartSequence();
		writer.EndSequence();
		writer.Alias("m");
		writer.EndMapping();
		writer.EndDocument();
		Test.Assert(writer.Finish() case .Ok);
		Test.Assert(output == "&m {a: ['x, y', '', \"multi\\nline\"], ? [] : *m}\n");
		let document = scope YamlDocument();
		YamlReadConfig config = .();
		config.DuplicateKeys = .KeepAll;
		Test.Assert(document.Read(output, config) case .Ok);
		Test.Assert(document.Root["a"][0].Value == "x, y" && document.Root["a"][2].Value == "multi\nline");
	}

	/// Text that is valid as it is, and that other YAML parsers read as something else.
	[Test]
	public static void ForOtherParsers()
	{
		// A root block scalar's indentation indicator, which they count from column 0
		CheckScalar(" a\nb", "\" a\\nb\"");
		CheckScalar(" a\nb", "\" a\\nb\"", .Literal);
		CheckScalar("a\n b", "|-\n  a\n   b");
		YamlWriteOptions wide = .();
		wide.Indent = 9;
		CheckDocument("\" a\\nb\"\n", "\" a\\nb\"\n", wide);
		// (Below the root the indicator is counted from the parent)
		CheckValue(" a\nb", "k: |2-\n   a\n  b\n");
		// PyYAML reads `[?e]` as a key
		CheckDocument("['?e', ':x', '-y']\n", "- ?e\n- :x\n- -y\n");
		let document = scope YamlDocument();
		Test.Assert(document.Read("a: 1\n") case .Ok);
		let sequence = document.Root["a"].SetSequence().SetCollectionStyle(.Flow);
		sequence.Add().SetScalar("?e");
		sequence.Add().SetScalar(":x");
		sequence.Add().SetScalar("-y");
		let output = scope String();
		let writer = scope YamlWriter(output);
		writer.StartDocument();
		document.[Friend]WriteNode(writer, sequence.[Friend]mId, true);
		writer.EndDocument();
		Test.Assert(writer.Finish() case .Ok);
		Test.Assert(output == "['?e', ':x', -y]\n");
	}

	/// A folded scalar's lines break only where the break reads as the space it replaces.
	[Test]
	public static void FoldingBesideTabs()
	{
		YamlWriteOptions narrow = .();
		narrow.Width = 10;
		for (let value in StringView[]("bbbb \tcccc dddd", "bbbb\t cccc dddd", "bbbb cccc\t\tdddd eeee"))
		{
			let output = scope String();
			let writer = scope YamlWriter(output, narrow);
			writer.StartDocument();
			writer.StartMapping();
			writer.Scalar("k");
			writer.Scalar(value, .Folded);
			writer.EndMapping();
			writer.EndDocument();
			Test.Assert(writer.Finish() case .Ok);
			let document = scope YamlDocument();
			Test.Assert(document.Read(output) case .Ok);
			Test.Assert(document.Root["k"].Value == value);
		}
	}

	/// An implicit key is at most 1024 characters long, its escapes and properties too.
	[Test]
	public static void LongKeys()
	{
		let long = scope String()..Append('\x01', 400);
		let plain = scope String()..Append('k', 900);
		for (let key in StringView[](long, plain, "short"))
		{
			let output = scope String();
			let writer = scope YamlWriter(output);
			writer.StartDocument();
			writer.StartMapping();
			writer.Scalar(key, .Auto, scope String()..Append('a', 200));
			writer.Scalar("v");
			writer.EndMapping();
			writer.EndDocument();
			Test.Assert(writer.Finish() case .Ok);
			Test.Assert(output.StartsWith('?') == (key != "short"));
			let document = scope YamlDocument();
			Test.Assert(document.Read(output) case .Ok);
			Test.Assert(document.Root[key].Value == "v");
		}
	}

	/// A document read under YAML 1.1 for its directive says so when it is written, or `yes`, `010` and `1:20`
	/// would be strings and another number.
	[Test]
	public static void Yaml11Directive()
	{
		CheckDocument("%YAML 1.1\n---\n- yes\n- 010\n- 1:20\n- 'no'\n", "%YAML 1.1\n---\n- yes\n- 010\n- 1:20\n- 'no'\n");
		CheckDocument("%YAML 1.2\n---\na: 1\n", "a: 1\n");
		YamlWriteOptions options = .();
		options.VersionDirective = true;
		CheckDocument("%YAML 1.1\n---\n- yes\n", "%YAML 1.1\n---\n- yes\n", options);
		let stream = scope YamlStream();
		Test.Assert(stream.Read("a: yes\n...\n%YAML 1.1\n---\na: yes\n---\na: yes\n") case .Ok);
		let output = scope String();
		Test.Assert(stream.Write(output) case .Ok);
		// (The string `yes` is quoted: a YAML 1.1 reader takes it for true)
		Test.Assert(output == "a: 'yes'\n...\n%YAML 1.1\n---\na: yes\n---\na: 'yes'\n");
		Test.Assert(stream.Read(output) case .Ok);
		Test.Assert(stream[0].Root["a"].Type == .String && stream[1].Root["a"].Type == .Bool && stream[2].Root["a"].Type == .String);
	}

	[Test]
	public static void AnchorsAndTags()
	{
		// NEL, LS and PS are characters of a name in YAML 1.2
		CheckDocument("- &a\u{85}b\u{2028} x\n- *a\u{85}b\u{2028}\n", "- &a\u{85}b\u{2028} x\n- *a\u{85}b\u{2028}\n");
		// Only a `%TAG` prefix can make a tag that is not a URI: it cannot be written without it
		let document = scope YamlDocument();
		Test.Assert(document.Read("%TAG !e! a\n---\n!e!b c\n") case .Ok);
		let output = scope String();
		Test.Assert(document.Write(output) case .Err(let error) && error.mKind == .InvalidValue && StringView(error.mMessage).StartsWith("A tag must be"));
	}

	[Test]
	public static void Misuse()
	{
		let output = scope String();
		var writer = scope YamlWriter(output);
		writer.Scalar("a");
		Test.Assert(writer.Finish() case .Err(let outside) && outside.mKind == .InvalidStructure);

		writer = scope:: YamlWriter(output);
		writer.StartDocument();
		writer.StartMapping();
		writer.Scalar("k");
		writer.EndMapping();
		Test.Assert(writer.Finish() case .Err(let half) && half.mKind == .InvalidStructure);

		writer = scope:: YamlWriter(output);
		writer.StartDocument();
		writer.Scalar("a", .Auto, "bad anchor");
		Test.Assert(writer.Finish() case .Err(let anchor) && anchor.mKind == .InvalidValue);

		writer = scope:: YamlWriter(output);
		writer.StartDocument();
		writer.Scalar(StringView("a\xFFb"));
		Test.Assert(writer.Finish() case .Err(let utf8) && utf8.mKind == .InvalidValue);

		writer = scope:: YamlWriter(output);
		writer.StartDocument();
		writer.Scalar("a");
		writer.Scalar("b");
		Test.Assert(writer.Finish() case .Err(let twoRoots) && twoRoots.mKind == .InvalidStructure);

		writer = scope:: YamlWriter(output);
		writer.StartDocument();
		writer.StartSequence();
		writer.EndMapping();
		Test.Assert(writer.Finish() case .Err(let mismatch) && mismatch.mKind == .InvalidStructure);
	}
}
