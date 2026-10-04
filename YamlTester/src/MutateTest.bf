using System;
using System.Collections;
using YamlBeef;

namespace YamlTester;

/// `-mutate SEED FILE`: PreserveStyle's edits checked. FILE is read with PreserveStyle (duplicate keys
/// kept), a few edits chosen by SEED are made (scalars set, entries added, inserted and removed, kinds
/// changed, keys renamed), the documents are written and the output read back: it must hold what the
/// edited documents hold (structure, scalar content, type and tag; the styles are the writer's). Files
/// with anchors are left as they are (an edit could remove an anchor an alias needs). Prints `ok` or what
/// differs (exit 1), and the output.
static class MutateTest
{
	static uint64 sState;

	static int Random(int bound)
	{
		sState = sState * 6364136223846793005UL + 1442695040888963407UL;
		return (int)((sState >> 33) % (uint64)bound);
	}

	static StringView[?] sStrings = .("x", "yes", "a: b", "two\nlines\n", "", "#c", "12", "- dash", "it's", "tab\there", "\u{E9}t\u{E9}", "[x]");

	public static int Run(String[] args)
	{
		if (args.Count != 3)
			return Program.Usage("-mutate needs a seed and a file");
		uint64 seed = 0;
		if (!(uint64.Parse(args[1]) case .Ok(out seed)))
			return Program.Usage("-mutate needs a number for its seed");
		sState = seed * 2654435761UL + 1;
		let input = scope List<uint8>();
		if (System.IO.File.ReadAll(args[2], input) case .Err)
			return Program.Usage(scope $"cannot read {args[2]}");
		StringView text = .((char8*)input.Ptr, input.Count);
		YamlReadConfig config = .();
		config.PreserveStyle = true;
		config.DuplicateKeys = .KeepAll;
		let stream = scope YamlStream();
		if (stream.Read(text, config) case .Err(let error))
			return Program.PrintError(error);
		let nodes = scope List<YamlNode>();
		for (let document in stream.Documents)
			Collect(document.Root, nodes);
		for (let node in nodes)
		{
			if (!node.Anchor.IsEmpty || node.IsAlias)
			{
				Console.WriteLine("ok (anchors: not edited)");
				return 0;
			}
			// (Keeping a `!!set`'s or an `!!omap`'s shape through edits is the caller's part)
			if (node.Tag == "tag:yaml.org,2002:set" || node.Tag == "tag:yaml.org,2002:omap" || node.Tag == "tag:yaml.org,2002:pairs")
			{
				Console.WriteLine("ok (shaped collections: not edited)");
				return 0;
			}
		}
		int edits = 1 + Random(4);
		for (int i < edits)
		{
			if (nodes.IsEmpty)
				break;
			let node = nodes[Random(nodes.Count)];
			if (!node.IsValid)
				continue;
			Edit(node, nodes);
		}
		let output = scope String();
		if (stream.Write(output) case .Err(let writeError))
			return Program.PrintError(writeError);
		let again = scope YamlStream();
		if (again.Read(output, config) case .Err(let readError))
		{
			Console.WriteLine("the output does not read back:");
			Program.PrintError(readError);
			Console.Write(output);
			return 1;
		}
		let why = scope String();
		if (again.Count != stream.Count)
			why.AppendF("{} documents, then {}", stream.Count, again.Count);
		for (int d = 0; d < stream.Count && why.IsEmpty; d++)
			Compare(stream[d].Root, again[d].Root, why);
		if (!why.IsEmpty)
		{
			Console.WriteLine($"differs: {why}");
			Console.Write(output);
			return 1;
		}
		Console.WriteLine("ok");
		return 0;
	}

	/// Every node under `root`, in document order (no recursion).
	static void Collect(YamlNode root, List<YamlNode> nodes)
	{
		if (!root.IsValid)
			return;
		let pending = scope List<YamlNode>();
		pending.Add(root);
		while (!pending.IsEmpty)
		{
			let node = pending.PopBack();
			nodes.Add(node);
			let children = scope List<YamlNode>();
			for (let child in node.Children)
				children.Add(child);
			for (int i = children.Count - 1; i >= 0; i--)
				pending.Add(children[i]);
		}
	}

	static void Edit(YamlNode node, List<YamlNode> nodes)
	{
		// YAMLTESTER_VERBOSE: each edit to stderr
		let verbose = scope String();
		if (Environment.GetEnvironmentVariable("YAMLTESTER_VERBOSE", verbose) case .Ok)
		{
			node.TryGetPosition(let line, let column);
			Console.Error.WriteLine($"edit {node.Kind} at {line}:{column}{(node.IsKey ? " (key)" : "")}");
		}
		if (node.IsKey)
		{
			node.Rename(sStrings[Random(sStrings.Count)]);
			return;
		}
		int operation = Random(10);
		if (!verbose.IsEmpty || Environment.GetEnvironmentVariable("YAMLTESTER_VERBOSE", verbose) case .Ok)
			Console.Error.WriteLine($"  operation {operation}");
		switch (operation)
		{
		case 0:
			node.SetString(sStrings[Random(sStrings.Count)]);
		case 1:
			node.SetInt(Random(1000) - 500);
		case 2:
			node.Remove();
		case 3:
			if (node.Kind == .Mapping)
				node.Add(scope $"k{Random(100)}").SetString(sStrings[Random(sStrings.Count)]);
			else if (node.Kind == .Sequence)
				nodes.Add(node.Add().SetDouble(Random(100) / 4.0));
			else
				node.SetNull();
		case 4:
			let mapping = node.SetMapping();
			mapping.Add("a").SetBool(true);
			mapping.Add("b").SetSequence().Add().SetString("item");
		case 5:
			let sequence = node.SetSequence();
			sequence.Add().SetString(sStrings[Random(sStrings.Count)]);
			sequence.Add().SetMapping().Add("in").SetInt(1);
		case 6:
			if (node.Parent.Kind == .Sequence)
				node.InsertAfter().SetString(sStrings[Random(sStrings.Count)]);
			else if (node.Parent.Kind == .Mapping)
				node.InsertBefore(scope $"n{Random(100)}").SetString(sStrings[Random(sStrings.Count)]);
		case 7:
			node.SetComment(Random(3) == 0 ? "" : "a comment # with a hash");
		case 8:
			node.SetCommentBefore(Random(3) == 0 ? "" : "above\n  indented line");
		default:
			node.SetString(sStrings[Random(sStrings.Count)]);
		}
	}

	/// What differs between two trees: kinds, scalars' content, types and tags, collections' sizes.
	static void Compare(YamlNode expected, YamlNode actual, String why)
	{
		let pending = scope List<(YamlNode, YamlNode)>();
		pending.Add((expected, actual));
		while (!pending.IsEmpty && why.IsEmpty)
		{
			let (a, b) = pending.PopBack();
			if (a.Kind != b.Kind)
			{
				why.AppendF("a {} became a {}", a.Kind, b.Kind);
				return;
			}
			if (a.Tag != b.Tag)
			{
				why.AppendF("tag {} became {}", a.Tag, b.Tag);
				return;
			}
			if (a.Kind == .Scalar)
			{
				if (a.Value != b.Value || a.Type != b.Type)
					why.AppendF("scalar `{}` ({}) became `{}` ({})", a.Value, a.Type, b.Value, b.Type);
				continue;
			}
			let childrenA = scope:: List<YamlNode>();
			let childrenB = scope:: List<YamlNode>();
			for (let child in a.Children)
				childrenA.Add(child);
			for (let child in b.Children)
				childrenB.Add(child);
			if (childrenA.Count != childrenB.Count)
			{
				why.AppendF("a {} of {} nodes has {}", a.Kind, childrenA.Count, childrenB.Count);
				return;
			}
			for (int i < childrenA.Count)
				pending.Add((childrenA[i], childrenB[i]));
		}
	}
}
