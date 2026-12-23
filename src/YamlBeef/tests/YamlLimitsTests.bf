using System;

namespace YamlBeef;

/// Resource limits, positions and collect-errors (phase 4). The suite runs every case in the collect
/// modes and test-yaml-fuzz.sh mutated inputs through them; these pin the API and the policies.
static class YamlLimitsTests
{
	/// The events of `reader` as Trace writes them, but going on after each error (`error line:column
	/// Kind`) until the read stops; `stopped` when it stopped at an error.
	static void CollectTrace(YamlReader reader, String output)
	{
		while (true)
		{
			switch (reader.Next())
			{
			case .Ok(let event):
				YamlTestEvents.Append(reader, output);
				output.Append('\n');
				if (event == .StreamEnd)
					return;
			case .Err(let error):
				output.AppendF("error {}:{} {}\n", error.mLine, error.mColumn, error.mKind);
				if (reader.IsStopped)
				{
					output.Append("stopped\n");
					return;
				}
			}
		}
	}

	/// CollectTrace from memory and through 1-byte stream reads: both must give `expected`.
	static void CheckCollect(StringView input, StringView expected, YamlReadConfig config = .())
	{
		var collect = config;
		collect.CollectErrors = true;
		let reader = scope YamlReader(input, collect);
		let memory = scope String();
		CollectTrace(reader, memory);
		collect.StreamBufferBytes = 16;
		let stream = scope YamlTestStream(input, 1);
		reader.Reset(stream, collect);
		let streamed = scope String();
		CollectTrace(reader, streamed);
		if (memory != expected || streamed != expected)
		{
			Console.WriteLine("Input:    {}", input);
			Console.WriteLine("Expected:\n{}", expected);
			Console.WriteLine("Memory:\n{}", memory);
			Console.WriteLine("Stream:\n{}", streamed);
		}
		Test.Assert(memory == expected);
		Test.Assert(streamed == expected);
	}

	[Test]
	public static void Limits()
	{
		YamlReadConfig config = .();
		config.MaxDocuments = 2;
		let documents = scope YamlStream();
		Test.Assert(documents.Read("a\n---\nb\n", config) case .Ok);
		Test.Assert(documents.Read("a\n---\nb\n---\nc\n", config) case .Err(let manyDocuments) && manyDocuments.mKind == .ResourceLimitExceeded && manyDocuments.mLine == 4);

		config = .();
		config.MaxScalarBytes = 3;
		YamlTestUtil.Check("abc", "+STR\n+DOC\n=VAL :abc\n-DOC\n-STR\n", config);
		YamlTestUtil.Check("[ab, \"a\\tbc\"]", "+STR\n+DOC\n+SEQ []\n=VAL :ab\nerror 1:6 ResourceLimitExceeded\n", config);

		config = .();
		config.MaxNodes = 3;
		let document = scope YamlDocument();
		Test.Assert(document.Read("[a, b]", config) case .Ok);
		Test.Assert(document.Read("[a, b, c]", config) case .Err(let manyNodes) && manyNodes.mKind == .ResourceLimitExceeded);

		// The preset: limits on, the defaults' YAML otherwise
		let untrusted = YamlReadConfig.Untrusted;
		Test.Assert(untrusted.MaxDepth == 128 && untrusted.MaxScalarBytes == 1 << 20 && untrusted.MaxNodes == 1000000);
		Test.Assert(untrusted.Schema == .Core && untrusted.DuplicateKeys == .Error);
		Test.Assert(document.Read("a: [1, 2]\n", untrusted) case .Ok);
		let deep = scope String();
		for (int i < 129)
			deep.Append('[');
		Test.Assert(document.Read(deep, untrusted) case .Err(let tooDeep) && tooDeep.mKind == .ResourceLimitExceeded);
	}

	[Test]
	public static void Positions()
	{
		let input = "a:\n  b: [x, y]\n  c: \"\u{E9}t\u{E9}\" # comment\n";
		let fromText = scope YamlDocument();
		Test.Assert(fromText.Read(input) case .Ok);
		int line = 0;
		int column = 0;
		Test.Assert(fromText.Root["a"]["b"][1].TryGetPosition(out line, out column) && line == 2 && column == 10);
		// Columns count code points
		Test.Assert(fromText.Root["a"]["c"].TryGetPosition(out line, out column) && line == 3 && column == 6);
		Test.Assert(fromText.Root.TryGetPosition(out line, out column) && line == 1 && column == 1);
		Test.Assert(!fromText.Root["missing"].TryGetPosition(out line, out column));

		// From a Stream: only with Positions
		YamlReadConfig config = .();
		config.StreamBufferBytes = 16;
		let fromStream = scope YamlDocument();
		Test.Assert(fromStream.Read(scope YamlTestStream(input, 1), config) case .Ok);
		Test.Assert(!fromStream.Root["a"]["b"][1].TryGetPosition(out line, out column));
		config.Positions = true;
		Test.Assert(fromStream.Read(scope YamlTestStream(input, 1), config) case .Ok);
		Test.Assert(fromStream.Root["a"]["b"][1].TryGetPosition(out line, out column) && line == 2 && column == 10);
		Test.Assert(fromStream.Root["a"]["c"].TryGetPosition(out line, out column) && line == 3 && column == 6);

		// A conversion error names the node
		Test.Assert(fromText.Read("a: 1\nb:\n  ? [k]\n  : v\n") case .Ok);
		Test.Assert(fromText.WriteJson(scope String()) case .Err(let error) && error.mKind == .NotRepresentable && error.mLine == 3);
	}

	[Test]
	public static void CollectErrors_Reader()
	{
		// An unclosed flow collection is closed where the error is; the block mapping goes on
		CheckCollect("a: [1\nb: {c: 2\n- x\n",
			"+STR\n+DOC\n+MAP\n=VAL :a\n+SEQ []\n=VAL :1\nerror 2:1 InvalidIndentation\n-SEQ\n" +
			"error 3:1 InvalidStructure\n-MAP\n-DOC\n-STR\n");
		// The value read before the error stays (the events queued before an error come after it); the
		// next line goes on
		CheckCollect("a: b: c\nd: e\n",
			"+STR\n+DOC\n+MAP\n=VAL :a\nerror 1:5 InvalidKey\n=VAL :b\n=VAL :d\n=VAL :e\n-MAP\n-DOC\n-STR\n");
		// A key waiting for its value gets an empty one
		CheckCollect("a:\n  ]\nb: c\n",
			"+STR\n+DOC\n+MAP\n=VAL :a\nerror 2:3 InvalidStructure\n=VAL :\n=VAL :b\n=VAL :c\n-MAP\n-DOC\n-STR\n");
		// A document without a root gets an empty scalar, and the next document is read
		CheckCollect("--- ]\n--- a\n",
			"+STR\n+DOC ---\nerror 1:5 InvalidStructure\n=VAL :\n-DOC\n+DOC ---\n=VAL :a\n-DOC\n-STR\n");
		// MaxErrors stops the read (a sequence entry that failed is left out)
		YamlReadConfig config = .();
		config.MaxErrors = 2;
		CheckCollect("- ]\n- ]\n- ]\n", "+STR\n+DOC\n+SEQ\nerror 1:3 InvalidStructure\nerror 2:3 InvalidStructure\nstopped\n", config);
		config.MaxErrors = 0;
		CheckCollect("- ]\n- a\n- ]\n", "+STR\n+DOC\n+SEQ\nerror 1:3 InvalidStructure\n=VAL :a\nerror 3:3 InvalidStructure\n-SEQ\n-DOC\n-STR\n", config);
		// Encoding and limit errors always stop it
		config = .();
		config.MaxDepth = 1;
		CheckCollect("- [[a]]\n- b\n", "+STR\n+DOC\n+SEQ\nerror 1:3 ResourceLimitExceeded\nstopped\n", config);
	}

	[Test]
	public static void CollectErrors_Document()
	{
		YamlReadConfig config = .();
		config.CollectErrors = true;
		let document = scope YamlDocument();
		// The first error is returned, every one is listed, and what could be read is kept
		Test.Assert(document.Read("a: *nope\nb: 1\nb: 2\nc: [x\n", config) case .Err(let first) && first.mKind == .UndefinedAlias);
		Test.Assert(document.Errors.Count == 3);
		Test.Assert(document.Errors[0].mKind == .UndefinedAlias && document.Errors[0].mLine == 1);
		Test.Assert(document.Errors[1].mKind == .DuplicateKey && document.Errors[1].mLine == 3);
		Test.Assert(document.Errors[2].mLine == 5);
		Test.Assert(document.Root["a"].IsNull && document.Root["c"][0].Value == "x");
		// A clean read clears them
		Test.Assert(document.Read("a: 1\n", config) case .Ok);
		Test.Assert(document.Errors.IsEmpty);

		let stream = scope YamlStream();
		Test.Assert(stream.Read("- a\n- ]\n---\nb: [\n", config) case .Err);
		Test.Assert(stream.Count == 2 && stream.Errors.Count == 2);
		Test.Assert(stream[0].Root[0].Value == "a" && stream[0].Errors.Count == 1 && stream[1].Errors.Count == 1);
	}

	[Test]
	public static void StreamsFailAsMemory()
	{
		// A stream's last odd UTF-16 byte is an error even where the reader took it for the end
		let odd = scope String();
		YamlTestUtil.Encode("foo: bar\n", 2, true, false, odd);
		odd.Length--;
		let reader = scope YamlReader(odd);
		Test.Assert(reader.Next() case .Err(let fromMemory) && fromMemory.mKind == .InvalidEncoding);
		YamlReadConfig config = .();
		config.StreamBufferBytes = 16;
		reader.Reset(scope YamlTestStream(odd, 1), config);
		Test.Assert(FirstError(reader, var fromStream) && fromStream.mKind == .InvalidEncoding && reader.IsStopped);

		// A character at the end of the stream's window is described whole
		let input = "a: [] \u{E9}\n";
		config.CollectErrors = true;
		for (int chunk in 1...4)
		{
			reader.Reset(scope YamlTestStream(input, chunk), config);
			Test.Assert(FirstError(reader, var error) && StringView(error.mMessage).EndsWith("found `\u{E9}`"));
		}
	}

	/// The document's JSON, or `error Kind`.
	static String JsonOf(StringView input, String output, YamlReadConfig config = .())
	{
		let document = scope YamlDocument();
		if (document.Read(input, config) case .Err(let readError))
			output.AppendF("error {}", readError.mKind);
		else if (document.WriteJson(output) case .Err(let error))
			output.Set(scope $"error {error.mKind}");
		return output;
	}

	/// A directive cut off at the end of the input: what comes after the input in memory is not looked at.
	[Test]
	public static void DirectivesCutOff()
	{
		for (let cut in StringView[]("%YAML", "%TAG", "%TAG ", "%TAG !a!", "%YAML 1"))
		{
			let first = scope String();
			for (let after in StringView[](" 1.2\n---\nx", "x", "\n---\nx", ".2\n--- x"))
			{
				let text = scope String()..Append(cut)..Append(after);
				let reader = scope YamlReader(StringView(text, 0, cut.Length));
				Test.Assert(FirstError(reader, var error));
				let message = scope String()..AppendF("{}:{} {}", error.mLine, error.mColumn, error.mMessage);
				if (first.IsEmpty)
					first.Set(message);
				Test.Assert(message == first);
			}
		}
	}

	/// A stream that fails after some bytes.
	class FailingStream : YamlTestStream
	{
		int mLeft;

		public this(StringView text, int chunk, int bytes) : base(text, chunk)
		{
			mLeft = bytes;
		}

		public override Result<int> TryRead(Span<uint8> data)
		{
			if (mLeft == 0)
				return .Err;
			let read = Try!(base.TryRead(.(data.Ptr, Math.Min(data.Length, mLeft))));
			mLeft -= read;
			return read;
		}
	}

	/// The input's own error, also when it comes inside a character; and where errors found in a complete
	/// collection are, which a stream has no text to look for in.
	[Test]
	public static void StreamErrors()
	{
		YamlReadConfig config = .();
		config.StreamBufferBytes = 16;
		StringView text = "a: \u{1F600}\u{1F600}\u{1F600}\u{1F600}\u{1F600}\n";
		for (int bytes < text.Length)
		{
			let reader = scope YamlReader();
			reader.Reset(scope FailingStream(text, 5, bytes), config);
			Test.Assert(FirstError(reader, var error));
			Test.Assert(error.mKind == .IoError);
		}
		for (let input in StringView[]("a:\n  b: !!omap [{x: 1}, {x: 2}]\n", "a:\n  b: !!seq {x: 1}\n", "a:\n  b:\n    <<: 1\n"))
		{
			let document = scope YamlDocument();
			Test.Assert(document.Read(input) case .Err(let fromText));
			Test.Assert(document.Read(scope YamlTestStream(input, 3), config) case .Err(let fromStream));
			Test.Assert(fromStream.mKind == fromText.mKind && fromStream.mLine > 0);
		}
	}

	/// Merges of merges: as many as there are, without the stack; a real cycle is found; and mappings without
	/// entries merged 2^40 times are too much work.
	[Test]
	public static void MergeChains()
	{
		let document = scope YamlDocument();
		let text = scope String();
		YamlReadConfig config = .();
		for (int depth in int[](130, 2000))
		{
			text.Set("- &a0 {first: 0}\n");
			for (int i = 1; i <= depth; i++)
				text.AppendF("- &a{0} {{<<: *a{1}, k{0}: {0}}}\n", i, i - 1);
			// (The entries looked at grow with the square of it: the second is over the default budget)
			config.MaxAliasExpansion = depth > 130 ? -1 : 0;
			Test.Assert(document.Read(text, config) case .Ok);
			let last = document.Root[depth];
			Test.Assert(last["first"].Value == "0" && last["k1"].Value == "1" && last[scope $"k{depth}"].IsValid);
		}

		Test.Assert(document.Read("- &a {<<: {<<: {<<: *a}, x: 1}}\n") case .Ok);
		Test.Assert(!document.Root[0]["y"].IsValid);
		Test.Assert(document.WriteJson(scope .()) case .Err(let cycle) && cycle.mKind == .CyclicAlias);

		text.Set("- &a0 {}\n");
		for (int i = 1; i <= 40; i++)
			text.AppendF("- &a{0} {{<<: [*a{1}, *a{1}]}}\n", i, i - 1);
		config.MaxAliasExpansion = 100000;
		Test.Assert(document.Read(text, config) case .Ok);
		Test.Assert(!document.Root[40]["x"].IsValid);
		Test.Assert(document.WriteJson(scope .()) case .Err(let work) && work.mKind == .ResourceLimitExceeded);
	}

	/// Integers whose conversion to decimal takes quadratic time: limited where the digits are needed.
	[Test]
	public static void RadixDigits()
	{
		let digits = scope String()..Append('f', 4096);
		Test.Assert(JsonOf(scope $"a: 0x{digits}\n", scope .()).Length > 4900);
		Test.Assert(JsonOf(scope $"a: 0x{digits}f\n", scope .()) == "error ResourceLimitExceeded");
		Test.Assert(JsonOf(scope $"? 0x{digits}f\n: 1\n", scope .()) == "error ResourceLimitExceeded");
		Test.Assert(JsonOf(scope $"? 0x{digits}\n: 1\n? 0x{digits}\n: 2\n", scope .()) == "error DuplicateKey");
		Test.Assert(JsonOf(scope $"? 0o7{scope String()..Append('7', 100)}\n: 1\n? 0o07{scope String()..Append('7', 100)}\n: 2\n", scope .()) == "error DuplicateKey");
		// Decimal ones are only copied; within 64 bits the length does not matter
		let sevens = scope String()..Append('7', 9000);
		Test.Assert(JsonOf(scope $"[{sevens}, 0x{scope String()..Append('0', 9000)}1]", scope .()) == scope $"[{sevens},1]");
		// The value itself has no limit as text or as a double, nor does a mapping whose keys are not compared
		let document = scope YamlDocument();
		Test.Assert(document.Read(scope $"[0x{digits}f, 0x1{scope String()..Append('0', 200)}, -0x1, 0xFFFFFFFFFFFFFC01, 0x100000000000008001, 0x100000000000008000]") case .Ok);
		Test.Assert(document.Root[0].TryGetDouble(let huge) && huge == double.PositiveInfinity && !document.Root[0].AppendInteger(scope String()));
		Test.Assert(document.Root[1].TryGetDouble(let power) && power == Math.Pow(2.0, 800));
		// Rounded to nearest, ties to even, by every bit after the 53rd
		Test.Assert(document.Root[3].TryGetDouble(let up) && up == 18446744073709551616.0);
		Test.Assert(document.Root[4].TryGetDouble(let above) && above == 295147905179352825856.0 + 65536);
		Test.Assert(document.Root[5].TryGetDouble(let tie) && tie == 295147905179352825856.0);
		var config = YamlReadConfig();
		config.DuplicateKeys = .KeepAll;
		Test.Assert(document.Read(scope $"? 0x{digits}f\n: 1\n", config) case .Ok);
		config = .();
		config.MaxRadixDigits = 0;
		Test.Assert(JsonOf(scope $"a: 0x{digits}f\n", scope .(), config).Length > 4900);
	}

	/// Keys are compared as values, long ones and those behind aliases too.
	[Test]
	public static void Keys_LongAndAliased()
	{
		let long = scope String()..Append('x', 5000);
		Test.Assert(JsonOf(scope $"- &a \"{long}\"\n- &b \"{long}\"\n- &c \"{long}y\"\n- {{*a : 1, *c : 2}}\n", scope .()).EndsWith("y\":2}]"));
		for (let pair in StringView[]("*a : 1, *b : 2", "*a : 1, *a : 2", "*c : 1, *a : 2, *b : 3"))
			Test.Assert(JsonOf(scope $"- &a \"{long}\"\n- &b \"{long}\"\n- &c \"{long}y\"\n- {{{pair}}}\n", scope .()) == "error DuplicateKey");
		Test.Assert(JsonOf(scope $"? {long}\n: 1\n? '{long}'\n: 2\n", scope .()) == "error DuplicateKey");
		// Of different types they are different keys
		let number = scope String()..Append('7', 500);
		Test.Assert(JsonOf(scope $"? {number}\n: 1\n? '{number}'\n: 2\n? !t {number}\n: 3\n", scope .()).EndsWith("\":3}"));
		// More than the keys that are compared one by one, in mappings one after another
		let text = scope String();
		for (int count in int[](3, 40, 5, 2000, 17, 16, 1, 18))
		{
			text.Append("- {");
			for (int i < count)
				text.AppendF("k{}: {}, ", i, i);
			text.Append("}\n");
		}
		Test.Assert(!JsonOf(text, scope .()).StartsWith("error"));
		text.Append("- {");
		for (int i < 40)
			text.AppendF("k{}: {}, ", i, i);
		text.Append("k20: 1}\n");
		Test.Assert(JsonOf(text, scope .()) == "error DuplicateKey");
		Test.Assert(JsonOf("!!omap [a: 1, b: 2, a: 3]", scope .()) == "error InvalidValue");
		Test.Assert(JsonOf("!!omap [a: 1, b: 2, 'c': 3]", scope .()) == "[{\"a\":1},{\"b\":2},{\"c\":3}]");
	}

	/// What a few bytes of aliases and merge keys may stand for is limited.
	[Test]
	public static void Aliases_Amplification()
	{
		// Merge keys that go through 2^40 entries for one
		let merges = scope String("a0: &a0 {k: 1}\n");
		for (int i in 1 ... 40)
			merges.AppendF("a{0}: &a{0} {{<<: [*a{1}, *a{1}]}}\n", i, i - 1);
		Test.Assert(JsonOf(merges, scope .()) == "error ResourceLimitExceeded");
		let document = scope YamlDocument();
		Test.Assert(document.Read(merges) case .Ok);
		Test.Assert(!document.Root["a40"]["none"].IsValid);
		// A megabyte behind each of a thousand aliases, as values and as keys
		let long = scope String()..Append('x', 1 << 20);
		let text = scope String();
		text.AppendF("- &a \"{}\"\n", long);
		for (int i < 1000)
			text.Append("- *a\n");
		Test.Assert(JsonOf(text, scope .()) == "error ResourceLimitExceeded");
		text.Set(scope $"- &a \"{long}\"\n");
		for (int i < 1000)
			text.Append("- {*a : 1}\n");
		Test.Assert(JsonOf(text, scope .()) == "error ResourceLimitExceeded");
		// Ordinary reuse is not
		text.Set("base: &b {a: 1, b: 2, c: 3}\n");
		for (int i < 500)
			text.AppendF("job{}: {{<<: *b, c: 4, script: &s{} [x, y]}}\n", i, i);
		Test.Assert(JsonOf(text, scope .()).EndsWith("\"job499\":{\"a\":1,\"b\":2,\"c\":4,\"script\":[\"x\",\"y\"]}}"));
	}

	/// %TAG handles are found through an index, and a prefix every tag repeats cannot be long.
	[Test]
	public static void TagHandles()
	{
		let text = scope String();
		for (int i < 300)
			text.AppendF("%TAG !h{}! tag:x,{}:\n", i, i);
		text.Append("---\n[!h0!a x, !h299!b y, !!str 1]\n--- !h1!a z\n");
		let stream = scope YamlStream();
		Test.Assert(stream.Read(text) case .Err(let undeclared) && undeclared.mKind == .InvalidTag);
		text.Length -= "--- !h1!a z\n".Length;
		Test.Assert(stream.Read(text) case .Ok);
		Test.Assert(stream[0].Root[0].Tag == "tag:x,0:a" && stream[0].Root[1].Tag == "tag:x,299:b" && stream[0].Root[2].Tag == "tag:yaml.org,2002:str");
		Test.Assert(JsonOf(scope $"%TAG !a! x\n%TAG !b! y\n%TAG !a! z\n---\na\n", scope .()) == "error InvalidDirective");
		Test.Assert(JsonOf(scope $"%TAG !a! x{scope String()..Append('y', 1023)}\n---\na\n", scope .()) == "\"a\"");
		Test.Assert(JsonOf(scope $"%TAG !a! x{scope String()..Append('y', 1024)}\n---\na\n", scope .()) == "error ResourceLimitExceeded");
	}

	/// Long numbers, strings, names and handles are not copied to the stack.
	[Test]
	public static void LongText_StaysOffTheStack()
	{
		const int cLength = 4 << 20;
		bool ok = false;
		let thread = scope System.Threading.Thread(new [&]() =>
			{
				let digits = scope String()..Append('7', cLength);
				let words = scope String();
				while (words.Length < cLength)
					words.Append("it's a \"word\" ");
				words.Append('x');
				let document = scope YamlDocument();
				if (document.Read(scope $"[0.{digits}, .{digits}, -{digits}.5, {digits}, 0x{digits}, 1e{digits}]") case .Err)
					return;
				for (let node in document.Root.Children)
				{
					if (!node.TryGetDouble(?) || !node.TryGetFloat(?))
						return;
				}
				if (!(document.Read(scope $"%TAG !{digits}! x\n---\n- &{digits} !{digits}!t a\n- *{digits}\n") case .Ok))
					return;
				YamlWriteOptions options = .();
				options.Width = 80;
				for (let style in YamlWriteStyle[](.SingleQuoted, .DoubleQuoted, .Plain, .Folded, .Literal, .Auto))
				{
					let output = scope String();
					let writer = scope YamlWriter(output, options);
					writer.StartDocument();
					writer.StartSequence();
					writer.Scalar(words, style, digits);
					writer.Alias(digits);
					writer.EndSequence();
					writer.EndDocument();
					if (writer.Finish() case .Err)
						return;
					if (document.Read(output) case .Err)
						return;
					if (document.Root[0].Value != words)
						return;
				}
				// An edited document, whose block scalar has something after it to settle
				YamlReadConfig config = .();
				config.PreserveStyle = true;
				let lines = scope String()..Append("a: 1 # c\nb: 2\nc: '")..Append(digits)..Append("' # d\n");
				if (document.Read(lines, config) case .Err)
					return;
				document.Root["a"].SetScalar(words, .Literal);
				document.Root["b"].SetScalar(words);
				document.Root["c"].SetComment(digits);
				document.Root.RemoveKey("b");
				let edited = scope String();
				if (document.Write(edited) case .Err)
					return;
				if (document.Read(edited, config) case .Err)
					return;
				if (document.Root["a"].Value != words || document.Root["c"].Value != digits)
					return;
				ok = true;
			}, 512 * 1024);
		thread.Start(false);
		thread.Join();
		Test.Assert(ok);
	}

	/// Reads to the first error. @return Whether there was one (then in `error`, valid until the next
	/// read).
	static bool FirstError(YamlReader reader, out YamlParseError error)
	{
		error = default;
		while (true)
		{
			switch (reader.Next())
			{
			case .Ok(let event):
				if (event == .StreamEnd)
					return false;
			case .Err(let found):
				error = found;
				return true;
			}
		}
	}
}
