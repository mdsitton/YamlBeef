using System;

namespace YamlBeef;

/// The reader's edge cases of docs/spec-reference.md §15 that the yaml-test-suite does not cover
/// (encodings and characters, line breaks, escapes, limits, warnings), numbered as there. Each input is
/// read from memory and through 1-byte stream reads, which must agree (YamlTestUtil.Check).
static class YamlEdgeCaseTests
{
	const String Doc = "+STR\n+DOC\n";
	const String End = "-DOC\n-STR\n";

	[Test]
	public static void E026_BomAtTheStart()
	{
		YamlTestUtil.Check("\xEF\xBB\xBFa: 1\n", Doc + "+MAP\n=VAL :a\n=VAL :1\n-MAP\n" + End);
	}

	[Test]
	public static void E027_BomInsideADocument()
	{
		YamlTestUtil.Check("- a\n\xEF\xBB\xBF- b\n", Doc + "+SEQ\n=VAL :a\n-SEQ\nerror 2:2 InvalidStructure\n");
		YamlTestUtil.Check("a\xEF\xBB\xBF\n", Doc + "error 1:2 InvalidCharacter\n");
	}

	[Test]
	public static void E028_BomAtALaterDocumentStart()
	{
		YamlTestUtil.Check("a\n...\n\xEF\xBB\xBFb\n", Doc + "=VAL :a\n-DOC ...\n+DOC\n=VAL :b\n" + End);
		YamlTestUtil.Check("a\n\xEF\xBB\xBF---\nb\n", Doc + "=VAL :a\n-DOC\n+DOC ---\n=VAL :b\n" + End);
	}

	[Test]
	public static void E029_BomInScalars()
	{
		YamlTestUtil.Check("\"a\xEF\xBB\xBFb\"", Doc + "=VAL \"a\xEF\xBB\xBFb\n" + End);
		YamlTestUtil.Check("a\xEF\xBB\xBFb", Doc + "error 1:2 InvalidCharacter\n");
	}

	[Test]
	public static void E030_Utf16AndUtf32()
	{
		// YAML 1.2.2 §5.2: UTF-16 and UTF-32 in both byte orders, with a byte order mark or detected from
		// the zero bytes around the first character; the events are the UTF-8 input's
		let text = "a: \xE4\xB8\xAD\nb: [\xF0\x9F\x98\x80, \"\\u00e9\"]\n";
		let expected = Doc + "+MAP\n=VAL :a\n=VAL :\xE4\xB8\xAD\n=VAL :b\n+SEQ []\n=VAL :\xF0\x9F\x98\x80\n=VAL \"\xC3\xA9\n-SEQ\n-MAP\n" + End;
		let wide = scope String();
		for (int unit = 2; unit <= 4; unit += 2)
		{
			for (int order < 2)
			{
				for (int bom < 2)
				{
					wide.Clear();
					YamlTestUtil.Encode(text, unit, order == 1, bom == 1, wide);
					YamlTestUtil.Check(wide, expected);
				}
			}
		}
		// What four-byte detection misses: one character, and a second character above U+00FF (`a中`)
		wide.Clear();
		YamlTestUtil.Encode("a", 2, false, false, wide);
		YamlTestUtil.Check(wide, Doc + "=VAL :a\n" + End);
		wide.Clear();
		YamlTestUtil.Encode("a\xE4\xB8\xAD", 2, true, false, wide);
		YamlTestUtil.Check(wide, Doc + "=VAL :a\xE4\xB8\xAD\n" + End);
		let reader = scope YamlReader(wide);
		Test.Assert(reader.Next() case .Ok && reader.Encoding == .Utf16BE);
		// A lone surrogate does not decode
		YamlTestUtil.Check("a\x00\x00\xD8\n\x00", "error 1:2 InvalidEncoding\n");
	}

	[Test]
	public static void E031_ControlCharacters()
	{
		YamlTestUtil.Check("a: b\x07c\n", Doc + "+MAP\n=VAL :a\nerror 1:5 InvalidCharacter\n");
		YamlTestUtil.Check("\"a\x07b\"\n", Doc + "error 1:3 InvalidCharacter\n");
		// (Not `a\0`: an ASCII character and a zero byte start UTF-16LE text, §5.2)
		YamlTestUtil.Check("ab\0c\n", Doc + "error 1:3 InvalidCharacter\n");
		YamlTestUtil.Check("# a\x1Bb\n", "+STR\nerror 1:4 InvalidCharacter\n");
	}

	[Test]
	public static void E032_FormFeed()
	{
		YamlTestUtil.Check("a: b\x0Cc\n", Doc + "+MAP\n=VAL :a\nerror 1:5 InvalidCharacter\n");
		YamlTestUtil.CheckValue("\"a\\fb\"", "a\x0Cb");
	}

	[Test]
	public static void E033_Del()
	{
		YamlTestUtil.Check("a: b\x7Fc\n", Doc + "+MAP\n=VAL :a\nerror 1:5 InvalidCharacter\n");
		YamlTestUtil.CheckValue("a: \"b\x7Fc\"\n", "a|b\x7Fc");
		YamlTestUtil.CheckValue("a: 'b\xC2\x80c'\n", "a|b\xC2\x80c");
		YamlTestUtil.Check("a: b\xC2\x80c\n", Doc + "+MAP\n=VAL :a\nerror 1:5 InvalidCharacter\n");
	}

	[Test]
	public static void E034_NelLsPsAreContent()
	{
		YamlTestUtil.CheckValue("a: b\xC2\x85c\n", "a|b\xC2\x85c");
		YamlTestUtil.CheckValue("a: b\xE2\x80\xA8c\n", "a|b\xE2\x80\xA8c");
		YamlTestUtil.CheckValue("a: b\xE2\x80\xA9c\n", "a|b\xE2\x80\xA9c");
	}

	[Test]
	public static void E036_CrAndCrlf()
	{
		YamlTestUtil.Check("a: 1\rb: 2\r", Doc + "+MAP\n=VAL :a\n=VAL :1\n=VAL :b\n=VAL :2\n-MAP\n" + End);
		YamlTestUtil.CheckValue("a: |\r\n  x\r\n  y\r\n", "a|x\ny\n");
		YamlTestUtil.CheckValue("a: >\r\n  x\r\n  y\r\n\r\n  z\r\n", "a|x y\nz\n");
		YamlTestUtil.CheckValue("\"a\r\n  b\r\n\r\n  c\"", "a b\nc");
		YamlTestUtil.CheckValue("a\r\n  b\r\n", "a b");
		YamlTestUtil.Check("---\r\n- a\r\n...\r\n", "+STR\n+DOC ---\n+SEQ\n=VAL :a\n-SEQ\n-DOC ...\n-STR\n");
	}

	[Test]
	public static void E037_InvalidUtf8()
	{
		YamlTestUtil.Check("a: b\xC3\x28\n", Doc + "+MAP\n=VAL :a\nerror 1:5 InvalidUtf8\n");
		YamlTestUtil.Check("\"\xED\xA0\x80\"\n", Doc + "error 1:2 InvalidUtf8\n");
		YamlTestUtil.Check("a\xF0\x9F\x98", Doc + "error 1:2 InvalidUtf8\n");
	}

	[Test]
	public static void E038_EscapedAndRawTextAreTheSame()
	{
		YamlTestUtil.CheckValue("- \xC3\xA9\n- \"\\u00e9\"\n- \"\\xe9\"\n- \"\\U000000E9\"\n", "\xC3\xA9|\xC3\xA9|\xC3\xA9|\xC3\xA9");
	}

	[Test]
	public static void E060_MaxDepth()
	{
		let input = scope String();
		input.Append('[', 600);
		input.Append(']', 600);
		let expected = scope String(Doc);
		for (int i < 512)
			expected.Append("+SEQ []\n");
		expected.Append("error 1:513 ResourceLimitExceeded\n");
		YamlTestUtil.Check(input, expected);

		let block = scope String();
		for (int i < 600)
			block.Append("- ");
		block.Append("x\n");
		let reader = scope YamlReader(block);
		int sequences = 0;
		while (reader.Next() case .Ok(let event))
		{
			if (event == .SequenceStart)
				sequences++;
		}
		Test.Assert(sequences == 512);
		Test.Assert(reader.Next() case .Err(let error) && error.mKind == .ResourceLimitExceeded && error.mColumn == 1025);

		// MaxDepth = 0: no limit, and depth costs no call stack
		YamlReadConfig config = .();
		config.MaxDepth = 0;
		let deep = scope String();
		deep.Append('[', 100000);
		deep.Append(']', 100000);
		reader.Reset(deep, config);
		int depth = 0;
		int maxDepth = 0;
		while (reader.Next() case .Ok(let event))
		{
			if (event == .SequenceStart)
				maxDepth = Math.Max(maxDepth, ++depth);
			else if (event == .SequenceEnd)
				depth--;
			else if (event == .StreamEnd)
				break;
		}
		Test.Assert(maxDepth == 100000 && depth == 0);
	}

	[Test]
	public static void E062_ImplicitKeyLength()
	{
		let key = scope String();
		key.Append('x', 1024);
		key.Append(": v\n");
		let reader = scope YamlReader(key);
		let trace = scope String();
		YamlTestUtil.Trace(reader, trace);
		Test.Assert(trace.EndsWith("=VAL :v\n-MAP\n-DOC\n-STR\n"));

		// Past 1024 characters the line is not a key: the error is at the `:`
		key.Clear();
		key.Append('x', 1025);
		key.Append(": v\n");
		YamlTestUtil.Check(key, Doc + "error 1:1026 InvalidKey\n");

		key.Clear();
		key.Append('x', 1020);
		key.Append(' ', 10);
		key.Append(": v\n");
		YamlTestUtil.Check(key, Doc + "error 1:1031 InvalidKey\n");

		key.Set("a:\n  ");
		key.Append('x', 1025);
		key.Append(": v\n");
		YamlTestUtil.Check(key, Doc + "+MAP\n=VAL :a\nerror 2:1028 InvalidKey\n");

		// Characters, not bytes
		key.Clear();
		for (int i < 1024)
			key.Append("\xC3\xA9");
		key.Append(": v\n");
		reader.Reset(key);
		trace.Clear();
		YamlTestUtil.Trace(reader, trace);
		Test.Assert(trace.EndsWith("=VAL :v\n-MAP\n-DOC\n-STR\n"));
	}

	[Test]
	public static void E063_FlowKeyLength()
	{
		// No limit inside a flow mapping (YAML 1.2 dropped it), but a flow sequence's single-pair key has it
		let input = scope String("{\"");
		input.Append('x', 2000);
		input.Append("\": v}\n");
		let reader = scope YamlReader(input);
		let trace = scope String();
		YamlTestUtil.Trace(reader, trace);
		Test.Assert(trace.EndsWith("=VAL :v\n-MAP\n-DOC\n-STR\n"));

		input.Set("[");
		input.Append('x', 2000);
		input.Append(": v]\n");
		let expected = scope String(Doc + "+SEQ []\n=VAL :");
		expected.Append('x', 2000);
		expected.Append("\nerror 1:2002 InvalidKey\n");
		YamlTestUtil.Check(input, expected);
	}

	[Test]
	public static void E063_NestedFlowCollectionsCostLinearTime()
	{
		// Every entry of a flow sequence is checked for a `key:` after it; nested collections are each
		// read ahead from their own start, at most 1024 characters: 200,000 levels must not be quadratic
		YamlReadConfig config = .();
		config.MaxDepth = 0;
		let input = scope String();
		input.Append('[', 200000);
		input.Append(']', 200000);
		let reader = scope YamlReader(input, config);
		int events = 0;
		while (reader.Next() case .Ok(let event))
		{
			events++;
			if (event == .StreamEnd)
				break;
		}
		Test.Assert(events == 400004);
	}

	[Test]
	public static void E083_PercentAndReservedIndicators()
	{
		YamlTestUtil.Check("a: %Y-%m\n", Doc + "+MAP\n=VAL :a\nerror 1:4 InvalidCharacter\n");
		YamlTestUtil.Check("a: @x\n", Doc + "+MAP\n=VAL :a\nerror 1:4 InvalidCharacter\n");
		YamlTestUtil.Check("a: `x\n", Doc + "+MAP\n=VAL :a\nerror 1:4 InvalidCharacter\n");
	}

	[Test]
	public static void E085_TagOnAnEmptyNode()
	{
		YamlTestUtil.Check("a: !x\nb: &y\n", Doc + "+MAP\n=VAL :a\n=VAL <!x> :\n=VAL :b\n=VAL &y :\n-MAP\n" + End);
	}

	[Test]
	public static void E099_InvalidEscapes()
	{
		YamlTestUtil.Check("\"\\x4\"", Doc + "error 1:2 InvalidEscape\n");
		YamlTestUtil.Check("\"\\u12\"", Doc + "error 1:2 InvalidEscape\n");
		YamlTestUtil.Check("\"\\U00110000\"", Doc + "error 1:2 InvalidEscape\n");
		YamlTestUtil.Check("\"\\q\"", Doc + "error 1:2 InvalidEscape\n");
	}

	[Test]
	public static void E101_EveryEscape()
	{
		YamlTestUtil.CheckValue("\"\\x41\\u0042\\U00000043\\0\\a\\b\\e\\v\\f\\r\\N\\_\\L\\P\\t\\\t\\ \\\"\\/\\\\\\n\"",
			"ABC\0\x07\x08\x1B\x0B\x0C\r\xC2\x85\xC2\xA0\xE2\x80\xA8\xE2\x80\xA9\t\t \"/\\\n");
	}

	[Test]
	public static void E102_Surrogates()
	{
		YamlTestUtil.CheckValue("\"\\uD83D\\uDE00\"", "\xF0\x9F\x98\x80");
		YamlTestUtil.Check("\"\\uD800\"", Doc + "error 1:2 InvalidEscape\n");
		YamlTestUtil.Check("\"\\uDC00\"", Doc + "error 1:2 InvalidEscape\n");
		YamlTestUtil.Check("\"\\uD800\\u0041\"", Doc + "error 1:2 InvalidEscape\n");
		YamlTestUtil.Check("\"\\U0000D800\"", Doc + "error 1:2 InvalidEscape\n");
	}

	[Test]
	public static void E108_EscapedLineBreaks()
	{
		YamlTestUtil.CheckValue("\"a\\\n    b\"", "ab");
		YamlTestUtil.CheckValue("\"a  \\\nb\"", "a  b");
		YamlTestUtil.CheckValue("\"a\\\n\n  b\"", "a\nb");
	}

	[Test]
	public static void E010_VersionDirectives()
	{
		YamlTestUtil.Check("%YAML 2.0\n---\nx\n", "+STR\nerror 1:7 InvalidDirective\n");
		YamlTestUtil.Check("%YAML 1.3\n---\nx\n", "+STR\n+DOC ---\n=VAL :x\n" + End + "warning 1:1 NewerMinorVersion\n");
		YamlTestUtil.Check("%YAML 1.1\n---\nx\n", "+STR\n+DOC ---\n=VAL :x\n" + End + "warning 1:1 Version11\n");
		YamlTestUtil.Check("%FOO bar baz # c\n---\nx\n", "+STR\n+DOC ---\n=VAL :x\n" + End + "warning 1:1 ReservedDirective\n");
		// Directives do not carry over to the next document
		YamlTestUtil.Check("%YAML 1.2\n---\na\n...\n%YAML 1.2\n---\nb\n",
			"+STR\n+DOC ---\n=VAL :a\n-DOC ...\n+DOC ---\n=VAL :b\n" + End);
	}

	[Test]
	public static void E126_BlockScalarHeaders()
	{
		YamlTestUtil.Check("--- |1-", "+STR\n+DOC ---\n=VAL |\n" + End + "warning 1:5 TopLevelIndentationIndicator\n");
		// The grammar's top-level indentation is -1: `|1` takes the content from column 0
		YamlTestUtil.Check("--- |1\n text\n", "+STR\n+DOC ---\n=VAL | text\\n\n" + End + "warning 1:5 TopLevelIndentationIndicator\n");
		YamlTestUtil.Check("a: |2-\n   x\n", Doc + "+MAP\n=VAL :a\n=VAL | x\n-MAP\n" + End);
	}

	[Test]
	public static void E134_BlockScalarAtTheEnd()
	{
		// The end of the input ends the last line as a line break would (the suite's L24T/01, JEF9/02)
		YamlTestUtil.CheckValue("a: |\n  text", "a|text\n");
		YamlTestUtil.CheckValue("a: |-\n  text", "a|text");
		YamlTestUtil.CheckValue("a: |+\n  text\n\n", "a|text\n\n");
		YamlTestUtil.CheckValue("a: >\n  text\n  more", "a|text more\n");
	}

	[Test]
	public static void E163_TagEscapes()
	{
		// `%` escapes in tags are decoded (as libyaml does and the suite's 6CK3 expects)
		YamlTestUtil.Check("!foo%21bar x\n", Doc + "=VAL <!foo!bar> :x\n" + End);
		YamlTestUtil.Check("!<tag:a%2Cb> x\n", Doc + "=VAL <tag:a,b> :x\n" + End);
		YamlTestUtil.Check("!foo%2 x\n", Doc + "error 1:5 InvalidTag\n");
		YamlTestUtil.Check("!foo%FF x\n", Doc + "error 1:1 InvalidTag\n");
	}

	[Test]
	public static void E164_UndeclaredHandles()
	{
		YamlTestUtil.Check("%TAG !e! tag:example,2000:app/\n---\n- !e! foo\n", "+STR\n+DOC ---\n+SEQ\nerror 3:3 InvalidTag\n");
		YamlTestUtil.Check("- !h!bar baz\n", Doc + "+SEQ\nerror 1:3 InvalidTag\n");
		YamlTestUtil.Check("%TAG !e! a\n%TAG !e! b\n---\nx\n", "+STR\nerror 2:6 InvalidDirective\n");
		YamlTestUtil.Check("!<!> foo\n", Doc + "error 1:1 InvalidTag\n");
		YamlTestUtil.Check("!<$:?> foo\n", Doc + "error 1:1 InvalidTag\n");
	}

	[Test]
	public static void E166_TagsAreData()
	{
		YamlTestUtil.Check("x: !!python/object/apply:os.system [\"echo hi\"]\n",
			Doc + "+MAP\n=VAL :x\n+SEQ [] <tag:yaml.org,2002:python/object/apply:os.system>\n=VAL \"echo hi\n-SEQ\n-MAP\n" + End);
	}

	[Test]
	public static void E167_QuotesInFlowKeys()
	{
		// A quote inside a plain scalar is a character; one that starts a node starts a quoted scalar
		// (the implicit key's lookahead over the flow collection must tell them apart)
		YamlTestUtil.Check("{ it's: a }: b\n", Doc + "+MAP\n+MAP {}\n=VAL :it's\n=VAL :a\n-MAP\n=VAL :b\n-MAP\n" + End);
		YamlTestUtil.Check("[a 'b c', &x 'q', 'x]']: d\n", Doc + "+MAP\n+SEQ []\n=VAL :a 'b c'\n=VAL &x 'q\n=VAL 'x]\n-SEQ\n=VAL :d\n-MAP\n" + End);
		YamlTestUtil.Check("{\"a\":\"b\"}: c\n", Doc + "+MAP\n+MAP {}\n=VAL \"a\n=VAL \"b\n-MAP\n=VAL :c\n-MAP\n" + End);
		// (After a verbatim tag, whose comma ends nothing)
		YamlTestUtil.Check("[!<tag:yaml.org,2002:str> \"]\"]: v\n", Doc + "+MAP\n+SEQ []\n=VAL <tag:yaml.org,2002:str> \"]\n-SEQ\n=VAL :v\n-MAP\n" + End);
	}

	[Test]
	public static void StreamsAgreeOnLongInputs()
	{
		// Values longer than the 16-byte stream buffer, across refills: a multi-line plain scalar, a
		// block scalar, a quoted scalar with escapes and a key decided by reading ahead
		let input = scope String();
		input.Append("key with a long name that crosses the buffer: \"value with \\u00e9 escapes\\nand more text\"\n");
		input.Append("plain: this plain scalar\n  goes on over several lines\n  and folds them into one\n");
		input.Append("block: |\n  line one of a literal block scalar\n\n  line three after an empty line\n");
		input.Append("? [a flow, sequence, as a key]\n: {flow: mapping, as: a value}\n");
		YamlTestUtil.Check(input, Doc + "+MAP\n=VAL :key with a long name that crosses the buffer\n=VAL \"value with \xC3\xA9 escapes\\nand more text\n" +
			"=VAL :plain\n=VAL :this plain scalar goes on over several lines and folds them into one\n" +
			"=VAL :block\n=VAL |line one of a literal block scalar\\n\\nline three after an empty line\\n\n" +
			"+SEQ []\n=VAL :a flow\n=VAL :sequence\n=VAL :as a key\n-SEQ\n+MAP {}\n=VAL :flow\n=VAL :mapping\n=VAL :as\n=VAL :a value\n-MAP\n-MAP\n" + End);
	}
}
