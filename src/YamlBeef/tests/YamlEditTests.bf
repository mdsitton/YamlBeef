using System;
using System.Collections;

namespace YamlBeef;

/// Edits where the text around them, or another part of the document, could change what is read back:
/// what is written must hold what the edited document holds. (test-yaml-edits.sh makes random ones.)
static class YamlEditTests
{
	/// Reads `input` with PreserveStyle, runs `edit`, and checks that the output is `expected` and holds the
	/// edited document's data.
	static void Check(StringView input, delegate void(YamlNode root) edit, StringView expected, YamlDuplicateKeys duplicates = .Error)
	{
		let document = scope YamlDocument();
		YamlReadConfig config = .();
		config.PreserveStyle = true;
		config.DuplicateKeys = duplicates;
		Test.Assert(document.Read(input, config) case .Ok);
		edit(document.Root);
		let output = scope String();
		Test.Assert(document.Write(output) case .Ok);
		if (output != expected)
			Console.WriteLine("Input:\n{}Expected:\n{}Got:\n{}", input, expected, output);
		Test.Assert(output == expected);
		CheckSame(document, output, config);
	}

	static void CheckSame(YamlDocument document, StringView output, YamlReadConfig config = .())
	{
		let again = scope YamlDocument();
		Test.Assert(again.Read(output, config) case .Ok);
		let json = scope String();
		let jsonAgain = scope String();
		Test.Assert(document.WriteJson(json) case .Ok);
		Test.Assert(again.WriteJson(jsonAgain) case .Ok);
		if (json != jsonAgain)
			Console.WriteLine("Document:\n{}\nRead back:\n{}\nFrom:\n{}", json, jsonAgain, output);
		Test.Assert(json == jsonAgain);
	}

	[Test]
	public static void RemoveTheFirstEntries()
	{
		// Of an entry on its parent's line, one after the other
		StringView item = "- url: u\n  name: n\n  x:\n    z: 1\n";
		Check(item, scope (root) => { root[0].RemoveKey("url"); root[0].RemoveKey("name"); }, "- x:\n    z: 1\n");
		Check(item, scope (root) => { root[0].RemoveKey("name"); root[0].RemoveKey("url"); }, "- x:\n    z: 1\n");
		Check("- a: 1\n  b: 2\n  c: 3\n", scope (root) => { root[0].RemoveKey("a"); root[0].RemoveKey("b"); root[0]["c"].InsertBefore("k").SetInt(4); }, "- k: 4\n  c: 3\n");
		// The comments of the entry that moves up stay with it
		Check("- a: 1\n  # about b\n  b: 2\n", scope (root) => { root[0].RemoveKey("a"); }, "- # about b\n  b: 2\n");
		// A collection with an anchor of its own is not on its parent's line
		Check("k: &x\n  a: 1\n  b: 2\n", scope (root) => { root["k"].RemoveKey("a"); }, "k: &x\n  b: 2\n");
		// Line breaks of other systems: the comment above goes with its entry
		Check("a: 1\r\n# about b\r\nb: 2\r\nc: 3\r\n", scope (root) => { root.RemoveKey("b"); }, "a: 1\r\nc: 3\r\n");
		// In a flow collection, a `---` that loses its comma would start a document
		Check("[\n---,\nx\n]\n", scope (root) => { root[1].Remove(); }, "[\n'---'\n]\n");
	}

	[Test]
	public static void TextThatLooksLikeAnIndicator()
	{
		StringView question = "question: Are you sure ?\nanswer: 42\nz: 1\n";
		Check(question, scope (root) => { root["answer"].Rename("reply"); }, "question: Are you sure ?\nreply: 42\nz: 1\n");
		Check(question, scope (root) => { root.RemoveKey("answer"); }, "question: Are you sure ?\nz: 1\n");
		Check(question, scope (root) => { root["answer"].InsertAfter("k").SetInt(1); }, "question: Are you sure ?\nanswer: 42\nk: 1\nz: 1\n");
		// An explicit empty key
		Check("? x\n?\na: 1\nb: 2\n", scope (root) => { root.RemoveKey("a"); }, "? x\n?\nb: 2\n");
		// `# text` of a scalar is no comment of the entry after it
		Check("- |\n  a\n  # text\n- b\n- c\n", scope (root) => { root[1].Remove(); }, "- |\n  a\n  # text\n- c\n");
		Check("a: '\n  #'\nb: 1\nc: 2\n", scope (root) => { root.RemoveKey("b"); }, "a: '\n  #'\nc: 2\n");
	}

	[Test]
	public static void ByteOrderMark()
	{
		Check("\u{FEFF}- 1\n", scope (root) => { root.Add().SetInt(2); }, "\u{FEFF}- 1\n- 2\n");
		Check("\u{FEFF}a: 1\n", scope (root) => { root.Add("b").SetInt(2); root["a"].Rename("c"); }, "\u{FEFF}c: 1\nb: 2\n");
		Check("\u{FEFF}a: 1\nb: 2\n", scope (root) => { root["a"].InsertBefore("k").SetInt(0); root.RemoveKey("b"); }, "\u{FEFF}k: 0\na: 1\n");
	}

	[Test]
	public static void CollectionStyles()
	{
		Check("a: [1, 2]\nb: {x: 1}\n", scope (root) => { root["a"].SetCollectionStyle(.Block); root["b"].SetCollectionStyle(.Block); }, "a:\n- 1\n- 2\nb:\n  x: 1\n");
		Check("- a:\n  - 1\n  - b:\n- next\n", scope (root) => { root[0].SetCollectionStyle(.Flow); }, "- {a: [1, {b:}]}\n- next\n");
	}

	[Test]
	public static void NullItemsInFlow()
	{
		Check("a: [1, 2]\n", scope (root) => { root["a"].Add(); }, "a: [1, 2, ~]\n");
		Check("a: [1, 2]\n", scope (root) => { root["a"][0].InsertBefore(); root["a"][2].SetScalar(""); }, "a: [~, 1, ~]\n");
	}

	[Test]
	public static void AfterABlockScalar()
	{
		// A comment moves to the scalar's first line
		Check("a: 1 # note\nb: 2\n", scope (root) => { root["a"].SetScalar("echo hi", .Literal); }, "a: |- # note\n  echo hi\nb: 2\n");
		Check("a: |\n  x\nb: 2\n", scope (root) => { Test.Assert(root["a"].SetComment("note")); }, "a: | # note\n  x\nb: 2\n");
		Check("a: | # note\n  x\nb: 2\n", scope (root) =>
			{
				let comment = scope String();
				Test.Assert(root["a"].TryGetComment(comment) && comment == "note");
				root["a"].SetInt(1);
				comment.Clear();
				Test.Assert(root["a"].TryGetComment(comment) && comment == "note");
			}, "a: 1 # note\nb: 2\n");
		Check("steps:\n- run: x\n", scope (root) =>
			{
				let step = root["steps"].Add().SetMapping();
				step.Add("run").SetScalar("one\ntwo\n", .Literal);
				Test.Assert(root["steps"].SetComment("steps"));
			}, "steps:\n- run: x\n- run: | # steps\n    one\n    two\n");
		// Blank lines after it are not text of it, nor lost to it
		Check("a: |\n    x\n    \nb: 2\n", scope (root) => { root["a"].SetString("y\n"); }, "a: |\n  y\n\nb: 2\n");
		Check("a: x\n\nb: 2\n", scope (root) => { root["a"].SetScalar("y\n\n", .Literal); }, "a: |+\n  y\n\nb: 2\n");
		Check("a: x\n", scope (root) => { root["a"].SetScalar("y\n\n", .Literal); }, "a: |+\n  y\n\n");
		Check("a: >+\n  x\nb: 1\n\nc: 2\n", scope (root) => { root.RemoveKey("b"); }, "a: >+\n  x\nc: 2\n");
		Check("a: x\n   # deeper\nb: 2\n", scope (root) => { root["a"].SetScalar("y\n", .Literal); }, "a: |\n  y\n# deeper\nb: 2\n");
		// One that ends the source without a line break
		Check("a: |\n  x", scope (root) => { root.Add("b").SetInt(1); }, "a: |\n  x\nb: 1\n");
		Check("a: |+", scope (root) => { root.Add("b").SetInt(1); }, "a: |-\nb: 1\n");
	}

	[Test]
	public static void AnchorsAndTagsAlone()
	{
		// They are all that is written anew: a collection keeps its comments and blank lines
		StringView text = "# head\na: # one\n\n  # inner\n  x: 1\nb:\n- 1\n\n- y: 2\n  z: 3\n";
		Check(text, scope (root) => { root["a"].SetAnchor("m"); root["b"].SetTag("!list"); root["b"][1].SetAnchor("n"); },
			"# head\na: &m # one\n\n  # inner\n  x: 1\nb: !list\n- 1\n\n- &n\n  y: 2\n  z: 3\n");
		Check(text, scope (root) => { root.SetAnchor("root"); }, "# head\n&root\na: # one\n\n  # inner\n  x: 1\nb:\n- 1\n\n- y: 2\n  z: 3\n");
		Check("a: &m # one\n  x: 1\n&k b: !t {y: 1}\n", scope (root) =>
			{
				root["a"].SetAnchor("");
				root["b"].KeyNode.SetAnchor("");
				root["b"].SetTag("").SetAnchor("n");
			}, "a: # one\n  x: 1\nb: &n {y: 1}\n");
		Check("&r\na: 1\n", scope (root) => { root.SetAnchor(""); }, "a: 1\n");
		// The tag stays as it is written when the anchor alone changes
		Check("%TAG !e! tag:example.com,2000:\n---\n- !e!x 1\n- 2\n", scope (root) => { root[0].SetAnchor("a"); root[1].SetTag("tag:example.com,2000:y"); },
			"%TAG !e! tag:example.com,2000:\n---\n- &a !e!x 1\n- !<tag:example.com,2000:y> 2\n");
		// `!!` with a prefix of the document's own does not mean the YAML tags
		Check("%TAG !! tag:example.com,2000:\n---\n- 1\n", scope (root) => { root[0].SetTag("tag:yaml.org,2002:str"); },
			"%TAG !! tag:example.com,2000:\n---\n- !<tag:yaml.org,2002:str> 1\n");
		// Several lines stay several lines
		Check("a: one\n\n  two # note\n", scope (root) => { root["a"].SetAnchor("x"); }, "a: &x one\n\n  two # note\n");
		// The name does not take the `:`
		Check(": 1\n", scope (root) =>
			{
				for (let entry in root.Entries)
					entry.Key.SetAnchor("x");
			}, "&x : 1\n");
		Check("{\"a\":1}\n", scope (root) => { root["a"].Rename("5").SetTag("!t"); }, "{\"5\": !t 1}\n");
	}

	[Test]
	public static void AliasesFollowTheirNode()
	{
		StringView text = "- &a one\n- *a\n- two\n- *a\n";
		// A new name; none (the first alias is a copy then)
		Check(text, scope (root) => { Test.Assert(root[0].SetAnchor("b").IsValid); }, "- &b one\n- *b\n- two\n- *b\n");
		Check(text, scope (root) => { Test.Assert(root[0].SetAnchor("").IsValid); }, "- one\n- &a one\n- two\n- *a\n");
		// A name that another node's aliases use is refused
		Check(text, scope (root) => { Test.Assert(!root[2].SetAnchor("a").IsValid); }, text);
		// A node with aliases becomes one itself: they refer to its target
		Check("- one\n- &a two\n- *a\n", scope (root) => { Test.Assert(root[1].SetAlias(root[0]).IsValid); }, "- &id001 one\n- *id001\n- *id001\n");
		// Not to a node inside it, nor to one that comes later
		Check("- {x: 1}\n- two\n", scope (root) =>
			{
				Test.Assert(!root[0].SetAlias(root[0]["x"]).IsValid);
				Test.Assert(!root[0].SetAlias(root[1]).IsValid);
				Test.Assert(!root[0].SetAlias(root[0]).IsValid);
			}, "- {x: 1}\n- two\n");
		// Of two nodes with one name, the alias must mean the one asked for
		Check("- &a one\n- &a two\n- three\n", scope (root) => { root[2].SetAlias(root[0]); }, "- &id001 one\n- &a two\n- *id001\n");
		// (`{*a: 1}` would be an alias of `a:`)
		Check("- &a k\n- {x: 1}\n", scope (root) => { root[1]["x"].KeyNode.SetAlias(root[0]); }, "- &a k\n- {*a : 1}\n");
	}

	/// A node inside others that lose their place is copied once: a hundred anchors inside one another, each
	/// aliased, are not 5,000 nodes.
	[Test]
	public static void RevivedAliasesAreCopiedOnce()
	{
		const int cDepth = 100;
		let text = scope String("k: ");
		for (int i < cDepth)
			text.AppendF("&a{} [", i);
		text.Append("x");
		text.Append(']', cDepth);
		text.Append("\nl: [");
		for (int i = cDepth - 1; i >= 0; i--)
			text.AppendF("*a{}, ", i);
		text.Append("]\nk: 1\n");
		YamlReadConfig config = .();
		config.DuplicateKeys = .LastWins;
		let document = scope YamlDocument();
		Test.Assert(document.Read(text, config) case .Ok);
		Test.Assert(document.NodeCount < 4 * cDepth);
		CheckSame(document, scope String()..Append(ToYaml(document, .. scope .())));
		config.MaxNodes = document.NodeCount - 1;
		Test.Assert(document.Read(text, config) case .Err(let error) && error.mKind == .ResourceLimitExceeded);
	}

	static void ToYaml(YamlDocument document, String output)
	{
		Test.Assert(document.Write(output) case .Ok);
	}

	[Test]
	public static void MergedEntriesAreAnotherMappings()
	{
		StringView text = "base: &b {port: 1, host: h}\none:\n  <<: *b\ntwo:\n  <<: *b\n";
		// Set overrides, and does not change what every other mapping merges
		Check(text, scope (root) => { root["one"].Set("port").SetInt(2); }, "base: &b {port: 1, host: h}\none:\n  <<: *b\n  port: 2\ntwo:\n  <<: *b\n");
		Check(text, scope (root) =>
			{
				Test.Assert(!root["one"].RemoveKey("port"));
				Test.Assert(root["one"]["port"].IsValid);
				Test.Assert(root["one"].RemoveKey("<<"));
				Test.Assert(!root["one"]["port"].IsValid);
			}, "base: &b {port: 1, host: h}\none: {}\ntwo:\n  <<: *b\n");
	}

	[Test]
	public static void DroppedDuplicatesDoNotComeBack()
	{
		StringView text = "a: 1\nb: 2\na: 3\n";
		Check(text, scope (root) => { root.RemoveKey("a"); }, "b: 2\n", .LastWins);
		Check(text, scope (root) => { root.RemoveKey("a"); }, "b: 2\n", .FirstWins);
		Check(text, scope (root) => { root["a"].Rename("c"); }, "b: 2\nc: 3\n", .LastWins);
		Check(text, scope (root) => { root["a"].Rename("c"); }, "c: 1\nb: 2\n", .FirstWins);
		// They stay while the mapping's entries do
		Check(text, scope (root) => { root["a"].SetInt(4); }, "a: 1\nb: 2\na: 4\n", .LastWins);
		// One with an alias goes with the anchor
		Check("k: &x 1\na: 2\na: *x\n", scope (root) => { root.RemoveKey("k"); }, "a: 2\n", .FirstWins);
	}

	[Test]
	public static void ExplicitKeys()
	{
		// A key without its `:`, given a value; what it was before others stays before them
		Check("? a\nb: 1\n", scope (root) => { root["a"].SetInt(2); root["a"].InsertAfter("k").SetInt(3); }, "? a\n: 2\nk: 3\nb: 1\n");
		// Without the entry between them the `:` of an empty key would be its
		Check("? a\nb: 1\n: 2\n", scope (root) => { root.RemoveKey("b"); }, "? a\n:\n: 2\n");
		// A key too long for `key: value`
		let key = scope String()..Append('k', 1100);
		Check("a: 1\nb:\n  c: 2\n", scope [&] (root) => { root["a"].Rename(key); root["b"].Rename(key).InsertAfter(scope $"{key}2").SetInt(3); },
			scope $"? {key}\n: 1\n? {key}\n:\n  c: 2\n? {key}2\n: 3\n", .KeepAll);
	}

	[Test]
	public static void CommentsBeforeAValue()
	{
		// (Between a key and a value on a later line)
		Check("a: # note\n  1\nb: 2\n", scope (root) => { root["a"].SetInt(3); }, "a: # note\n  3\nb: 2\n");
		Check("a: # note\n- 1\nb: 2\n", scope (root) => { root["a"].SetInt(3); }, "a: # note\n  3\nb: 2\n");
		Check("a: # note\n  1\nb: 2\n", scope (root) => { root["a"].SetSequence().Add().SetInt(3); }, "a: # note\n  - 3\nb: 2\n");
		// At the end of the source
		Check("--- # note", scope (root) => { root.SetInt(3); }, "--- 3 # note");
		Check("a: # note", scope (root) => { root["a"].SetInt(3); }, "a: 3 # note");
		Check("- a\n-  # note", scope (root) => { root.Add().SetInt(3); }, "- a\n-  # note\n- 3\n");
		// Above an entry that another is added before
		Check("a: 1\nb: 2\n", scope (root) => { root["b"].SetCommentBefore("about b"); root["b"].InsertBefore("k").SetInt(0); }, "a: 1\nk: 0\n# about b\nb: 2\n");
	}

	[Test]
	public static void CommentsWithoutAPlace()
	{
		Check("a: [1, 2]\nb:\n- x: 1\n  y: 2\nc: 1\n", scope (root) =>
			{
				Test.Assert(!root["a"][0].SetComment("no"));
				Test.Assert(!root["b"][0]["x"].SetCommentBefore("no"));
				Test.Assert(root["b"][0].SetCommentBefore("item"));
				Test.Assert(root["b"][0]["x"].SetComment("x"));
				root["c"].SetMapping().Add("k").SetInt(1);
				Test.Assert(!root["c"]["k"].SetComment("no"));
				// The last entry's is that of the ones it ends
				Test.Assert(root["b"][0]["y"].SetComment("y"));
				Test.Assert(root["b"].SetComment("b"));
			}, "a: [1, 2]\nb:\n# item\n- x: 1 # x\n  y: 2 # b\nc:\n  k: 1\n");
	}

	[Test]
	public static void StreamDocumentsWrittenAnew()
	{
		YamlReadConfig config = .();
		config.PreserveStyle = true;
		StringView text = "# one\na: 1\n---\n# two\nb: 2\n...\n# three\nc: 3\n";
		StringView[3] expected = .("new\n---\n# two\nb: 2\n...\n# three\nc: 3\n", "# one\na: 1\n--- new\n...\n# three\nc: 3\n", "# one\na: 1\n---\n# two\nb: 2\n...\n--- new\n");
		for (int i < 3)
		{
			let stream = scope YamlStream();
			Test.Assert(stream.Read(text, config) case .Ok);
			Test.Assert(stream.Count == 3);
			stream[i].CreateRoot().SetString("new");
			let output = scope String();
			Test.Assert(stream.Write(output) case .Ok);
			if (output != expected[i])
				Console.WriteLine("Expected:\n{}Got:\n{}", expected[i], output);
			Test.Assert(output == expected[i]);
			let again = scope YamlStream();
			Test.Assert(again.Read(output, config) case .Ok);
			Test.Assert(again.Count == 3);
			for (int d < 3)
				Test.Assert((again[d].Root.Value == "new") == (d == i));
		}
	}

	[Test]
	public static void InvalidUtf8()
	{
		let document = scope YamlDocument();
		Test.Assert(document.Read("a: 1\n") case .Ok);
		document.Root["a"].SetString("x\xFF");
		let output = scope String();
		Test.Assert(document.Write(output) case .Err);
		Test.Assert(document.WriteJson(output) case .Err(let error) && error.mKind == .InvalidValue);
		document.Root["a"].SetString("x");
		output.Clear();
		Test.Assert(document.WriteJson(output) case .Ok);
		Test.Assert(output == "{\"a\":\"x\"}");
	}
}
