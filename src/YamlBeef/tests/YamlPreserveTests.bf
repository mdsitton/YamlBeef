using System;

namespace YamlBeef;

/// PreserveStyle and the mutation API: edits keep the rest of the source byte for byte. The suite and
/// the corpora check unchanged documents (test-yaml-suite.sh's preserve mode, test-yaml-corpus.sh).
static class YamlPreserveTests
{
	/// Reads `input` with PreserveStyle, runs `edit`, and checks the output is `expected` and reads back.
	static void Check(StringView input, delegate void(YamlNode root) edit, StringView expected)
	{
		let document = scope YamlDocument();
		YamlReadConfig config = .();
		config.PreserveStyle = true;
		Test.Assert(document.Read(input, config) case .Ok);
		Test.Assert(document.PreservesStyle);
		edit(document.Root);
		let output = scope String();
		Test.Assert(document.Write(output) case .Ok);
		if (output != expected)
			Console.WriteLine("Input:\n{}Expected:\n{}Got:\n{}", input, expected, output);
		Test.Assert(output == expected);
		let again = scope YamlDocument();
		Test.Assert(again.Read(output) case .Ok);
	}

	[Test]
	public static void Unchanged()
	{
		for (let input in StringView[]("a: 1  # one\n\n# lead\nb: [x,  y]   # flow\n", "\u{FEFF}# bom\r\nk: v\r\n", "- |\n  text\n\n- 'q' # c\n", "{a: 1}", ""))
			Check(input, scope (root) => { }, input);
	}

	[Test]
	public static void E190_ChangeAScalar()
	{
		Check("a: 1  # one\n\n# lead\nb: [x,  y]   # flow\n", scope (root) => { root["a"].SetInt(2); }, "a: 2  # one\n\n# lead\nb: [x,  y]   # flow\n");
		// Quotes kept, a string that needs them gets them
		Check("a: 'x'\nb: x\n", scope (root) => { root["a"].SetString("y"); root["b"].SetString("yes"); }, "a: 'y'\nb: 'yes'\n");
		// A block scalar becomes plain when the new value is one line
		Check("a: |\n  x\n  y\nb: 1\n", scope (root) => { root["a"].SetString("z"); }, "a: z\nb: 1\n");
		Check("a: |\n  x\n  y\nb: 1\n", scope (root) => { root["a"].SetString("p\nq\n"); }, "a: |\n  p\n  q\nb: 1\n");
		// In a sequence, in a flow collection, a key
		Check("- a\n- b # c\n", scope (root) => { root[1].SetDouble(1.5); }, "- a\n- 1.5 # c\n");
		Check("x: [a, {b: c}]\n", scope (root) => { root["x"][1]["b"].SetBool(true); }, "x: [a, {b: true}]\n");
		Check("old: 1 # keep\n", scope (root) => { root["old"].Rename("new key"); }, "new key: 1 # keep\n");
	}

	[Test]
	public static void ChangeTheKind()
	{
		Check("a: 1\nb: 2\n", scope (root) => { root["a"].SetMapping().Add("x").SetInt(1); }, "a:\n  x: 1\nb: 2\n");
		Check("a:\n  x: 1\nb: 2\n", scope (root) => { root["a"].SetString("s"); }, "a: s\nb: 2\n");
		Check("- 1\n- 2\n", scope (root) => { let s = root[0].SetSequence(); s.Add().SetInt(3); s.Add().SetInt(4); }, "- - 3\n  - 4\n- 2\n");
		Check("a: [1, 2]\n", scope (root) => { root["a"].SetSequence().Add().SetString("x"); }, "a:\n- x\n");
		// A mapping whose last value is empty (`? key` alone) ends with its key
		Check("c1:\n  ? - a\nc2: 1\n", scope (root) => { root["c1"].SetMapping().Add("x").SetInt(1); }, "c1:\n  x: 1\nc2: 1\n");
	}

	[Test]
	public static void AddEntries()
	{
		Check("server:\n  host: localhost  # dev\n  port: 80\nother: 1\n", scope (root) => { root["server"].Add("tls").SetBool(true); },
			"server:\n  host: localhost  # dev\n  port: 80\n  tls: true\nother: 1\n");
		Check("items:\n- a\n- b\n", scope (root) => { root["items"].Add().SetString("c"); root["items"][0].InsertBefore().SetString("z"); },
			"items:\n- z\n- a\n- b\n- c\n");
		// (`y` is quoted: a YAML 1.1 reader takes it for true)
		Check("a: 1\n", scope (root) => { root["a"].InsertBefore("first").SetMapping().Add("x").SetString("y"); }, "first:\n  x: 'y'\na: 1\n");
		Check("a: 1", scope (root) => { root.Add("b").SetInt(2); }, "a: 1\nb: 2\n");
		Check("b: [x,  y]\n", scope (root) => { root["b"].Add().SetString("z"); }, "b: [x,  y, z]\n");
		Check("b: {x: 1}\n", scope (root) => { root["b"].Add("z").SetInt(2); }, "b: {x: 1, z: 2}\n");
		Check("b: []\n", scope (root) => { root["b"].Add().SetString("z"); }, "b: [z]\n");
		Check("- a: 1\n", scope (root) => { root[0].Add("b").SetInt(2); }, "- a: 1\n  b: 2\n");
	}

	[Test]
	public static void RemoveEntries()
	{
		// An entry goes with the comment right above it
		Check("a: 1  # one\n\n# lead\nb: [x,  y]   # flow\nc: 3\n", scope (root) => { root.RemoveKey("b"); }, "a: 1  # one\n\nc: 3\n");
		Check("b: [x,  y, z]\n", scope (root) => { root["b"][0].Remove(); root["b"][1].Remove(); }, "b: [y]\n");
		Check("- a: 1\n  b: 2\n", scope (root) => { root[0].RemoveKey("a"); }, "- b: 2\n");
		Check("a:\n  x: 1\nb: 2\n", scope (root) => { root["a"].RemoveKey("x"); }, "a: {}\nb: 2\n");
		Check("- a\n- b\n- c\n", scope (root) => { root[1].Remove(); root.Add().SetString("d"); }, "- a\n- c\n- d\n");
		// Aliases to a removed anchor: the first becomes a copy carrying it
		Check("base: &b {x: 1}  # b\nuse: *b # u\nagain: *b\n", scope (root) => { root.RemoveKey("base"); }, "use: &b {x: 1} # u\nagain: *b\n");
		Check("a:\n  s: &s text\nb: [*s, *s]\n", scope (root) => { root["a"].SetInt(1); }, "a: 1\nb: [&s text, *s]\n");
	}

	[Test]
	public static void Comments()
	{
		let input = "# head\n\n# about a\n# two lines\na: 1 # one\nb:\n  # inner\n  c: 2  # two\n";
		let document = scope YamlDocument();
		YamlReadConfig config = .();
		config.PreserveStyle = true;
		Test.Assert(document.Read(input, config) case .Ok);
		let text = scope String();
		Test.Assert(document.Root["a"].TryGetCommentBefore(text) && text == "about a\ntwo lines");
		text.Clear();
		Test.Assert(document.Root["a"].TryGetComment(text) && text == "one");
		text.Clear();
		Test.Assert(document.Root["b"]["c"].TryGetCommentBefore(text) && text == "inner");
		text.Clear();
		Test.Assert(document.Root["b"]["c"].TryGetComment(text) && text == "two");
		text.Clear();
		// (`b` ends on `c`'s line: their comment after is the same)
		Test.Assert(document.Root["b"].TryGetComment(text) && text == "two");
		// Set, changed, removed; on a new entry
		Test.Assert(document.Root["a"].SetComment("uno"));
		Test.Assert(document.Root["a"].SetCommentBefore("about A"));
		// (An entry's comment is on the line where it ends: `b`'s would be `c`'s)
		Test.Assert(document.Root["b"]["c"].SetComment(""));
		let d = document.Root.Add("d");
		d.SetInt(4);
		Test.Assert(d.SetCommentBefore("new\nentry") && d.SetComment("four"));
		Test.Assert(!d.SetComment("two\nlines"));
		let output = scope String();
		Test.Assert(document.Write(output) case .Ok);
		Test.Assert(output == "# head\n\n# about A\na: 1 # uno\nb:\n  # inner\n  c: 2\n# new\n# entry\nd: 4 # four\n");
		// Without PreserveStyle there are none
		let plain = scope YamlDocument();
		Test.Assert(plain.Read(input) case .Ok);
		text.Clear();
		Test.Assert(!plain.Root["a"].TryGetComment(text) && !plain.Root["a"].SetComment("x"));
	}

	[Test]
	public static void Streams()
	{
		let stream = scope YamlStream();
		YamlReadConfig config = .();
		config.PreserveStyle = true;
		let input = "# head\na: 1\n---\nb: 2 # two\n...\n# tail\n";
		Test.Assert(stream.Read(input, config) case .Ok);
		let output = scope String();
		Test.Assert(stream.Write(output) case .Ok);
		Test.Assert(output == input);
		stream[1].Root["b"].SetInt(3);
		output.Clear();
		Test.Assert(stream.Write(output) case .Ok);
		Test.Assert(output == "# head\na: 1\n---\nb: 3 # two\n...\n# tail\n");
		// A comment-only stream
		Test.Assert(stream.Read("# only\n", config) case .Ok);
		output.Clear();
		Test.Assert(stream.Write(output) case .Ok);
		Test.Assert(output == "# only\n");
	}

	[Test]
	public static void Handles()
	{
		let document = scope YamlDocument();
		Test.Assert(document.Read("a: [1, 2]\nb: &x 3\n") case .Ok);
		let a = document.Root["a"];
		let item = a[0];
		Test.Assert(item.Remove() && !item.IsValid && a.Count == 1);
		// Aliases, and a node made from scratch
		let c = document.Root.Add("c").SetAlias(document.Root["b"]);
		Test.Assert(c.IsAlias && c.Resolved.GetInt64() == 3);
		let d = document.Root.Add("d").SetAlias(a);
		Test.Assert(d.IsValid && a.Anchor == "id001");
		// A node made by an edit was not read: no position
		Test.Assert(!d.TryGetPosition(?, ?) && a.TryGetPosition(?, ?));
		let output = scope String();
		Test.Assert(document.Write(output, .()) case .Ok);
		Test.Assert(output == "a: &id001\n- 2\nb: &x 3\nc: *x\nd: *id001\n");
		// A read invalidates the handles of the one before
		Test.Assert(document.Read("x: 1") case .Ok);
		Test.Assert(!a.IsValid && !c.IsValid);
		let root = document.CreateRoot();
		root.SetMapping().Add("k").SetString("v");
		output.Clear();
		Test.Assert(document.Write(output) case .Ok);
		Test.Assert(output == "k: v\n");
	}
}
