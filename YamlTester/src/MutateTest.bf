using System;
using System.Collections;
using YamlBeef;

namespace YamlTester;

/// `-mutate SEED FILE`: PreserveStyle's edits checked. FILE is read with PreserveStyle, a few edits chosen by
/// SEED are made (scalars set in every style, entries added, inserted and removed, kinds and collection styles
/// changed, keys renamed, anchors, tags and aliases set and removed, comments), the documents are written and
/// the output read back: it must hold what the edited documents hold (structure, scalar content, type and tag,
/// what each alias refers to; the styles are the writer's), and the comment set last. Merge keys are read as
/// ordinary keys (an edit could make a merge's value a scalar), duplicate keys kept, or dropped with some
/// seeds. Prints `ok` or what differs (exit 1), and the output. (YAMLTESTER_VERBOSE: each edit to stderr.)
static class MutateTest
{
	static uint64 sState;
	static int sAnchors;
	static bool sVerbose;

	static int Random(int bound)
	{
		sState = sState * 6364136223846793005UL + 1442695040888963407UL;
		return (int)((sState >> 33) % (uint64)bound);
	}

	static StringView[?] sStrings = .("x", "yes", "a: b", "two\nlines\n", "", "#c", "12", "- dash", "it's", "tab\there", "\u{E9}t\u{E9}", "[x]", " lead", "trail ",
		"\nstart", "a\n\n", "a\n b\nc", "  \n x\n", "---", "...", "a #b", "a:", ":", "?", "-", "? a", "&x", "*x", "|", "\"q\"", "{", ",", "a,b", "\u{85}x", "\u{FEFF}b",
		"\u{1F600}", "a\r\nb", "null", "0x1F", ".inf", "<<", "a\tb", " ", "\n", "\n\n", "a\n---\nb", "x\n# y\n", "\0", "a\n\n\nb\n", "a b c d e f g h i j");

	static StringView AnyString() => sStrings[Random(sStrings.Count)];

	const String cComment = "the last comment";

	public static int Run(String[] args)
	{
		if (args.Count != 3)
			return Program.Usage("-mutate needs a seed and a file");
		uint64 seed = 0;
		if (!(uint64.Parse(args[1]) case .Ok(out seed)))
			return Program.Usage("-mutate needs a number for its seed");
		sState = seed * 2654435761UL + 1;
		sVerbose = Environment.GetEnvironmentVariable("YAMLTESTER_VERBOSE", scope .()) case .Ok;
		let input = scope List<uint8>();
		if (System.IO.File.ReadAll(args[2], input) case .Err)
			return Program.Usage(scope $"cannot read {args[2]}");
		StringView text = .((char8*)input.Ptr, input.Count);
		YamlReadConfig config = .();
		config.PreserveStyle = true;
		uint64 policy = seed % 5;
		config.DuplicateKeys = policy == 3 ? .LastWins : (policy == 4 ? .FirstWins : .KeepAll);
		config.MergeKeys = false;
		let stream = scope YamlStream();
		if (stream.Read(text, config) case .Err(let error))
			return Program.PrintError(error);
		let nodes = scope List<YamlNode>();
		for (let document in stream.Documents)
			Collect(document.Root, nodes);
		for (let node in nodes)
		{
			// (Keeping a `!!set`'s or an `!!omap`'s shape through edits is the caller's part)
			if (node.Tag.StartsWith("tag:yaml.org,2002:") && node.Kind != .Scalar)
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
		// A comment, where there is a place for one
		YamlNode commented = default;
		bool before = Random(2) == 0;
		if (!nodes.IsEmpty)
		{
			let node = nodes[Random(nodes.Count)];
			if (node.IsValid && (before ? node.SetCommentBefore(cComment) : node.SetComment(cComment)))
				commented = node;
		}
		if (config.DuplicateKeys != .KeepAll)
		{
			for (let document in stream.Documents)
			{
				if (HasDuplicates(document.Root))
				{
					Console.WriteLine("ok (an edit made duplicate keys, which the read drops)");
					return 0;
				}
			}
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
			Compare(stream[d].Root, again[d].Root, commented, before, why);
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
			if (node.Kind == .Alias)
				continue;
			let children = scope List<YamlNode>();
			for (let child in node.Children)
				children.Add(child);
			for (int i = children.Count - 1; i >= 0; i--)
				pending.Add(children[i]);
		}
	}

	static void Log(YamlNode node, StringView what)
	{
		if (!sVerbose)
			return;
		node.TryGetPosition(let line, let column);
		Console.Error.WriteLine($"{what}: {node.Kind} at {line}:{column}{(node.IsKey ? " (key)" : "")}");
	}

	/// Makes a node a scalar or a small collection.
	static void Fill(YamlNode node, List<YamlNode> nodes, int depth)
	{
		nodes.Add(node);
		switch (Random(depth > 2 ? 3 : 6))
		{
		case 0:
			Log(node, "string");
			node.SetString(AnyString());
		case 1:
			Log(node, "integer");
			node.SetInt(Random(1000) - 500);
		case 2:
			YamlScalarStyle style = (.)(1 + Random(4));
			Log(node, scope $"{style}");
			node.SetScalar(AnyString(), style);
		case 3:
			Log(node, "nothing");
		case 4:
			Log(node, "mapping");
			node.SetMapping();
			for (int i < Random(3))
				Fill(node.Add(AnyString()), nodes, depth + 1);
			if (Random(3) == 0)
				node.SetCollectionStyle(.Flow);
		default:
			Log(node, "sequence");
			node.SetSequence();
			for (int i < Random(3))
				Fill(node.Add(), nodes, depth + 1);
			if (Random(3) == 0)
				node.SetCollectionStyle(.Flow);
		}
	}

	static void Edit(YamlNode node, List<YamlNode> nodes)
	{
		if (node.IsKey && Random(4) != 0)
		{
			Log(node, "rename or fill");
			if (Random(3) != 0)
				node.Rename(AnyString());
			else
				Fill(node, nodes, 1);
			return;
		}
		switch (Random(16))
		{
		case 0, 1:
			Fill(node, nodes, 0);
		case 2, 3:
			Log(node, "remove");
			node.Remove();
		case 4, 5:
			Log(node, "add");
			if (node.Kind == .Mapping)
				Fill(node.Add(AnyString()), nodes, 0);
			else if (node.Kind == .Sequence)
				Fill(node.Add(), nodes, 0);
			else
				node.SetNull();
		case 6, 7:
			bool after = Random(2) == 0;
			Log(node, after ? "insert after" : "insert before");
			if (node.Parent.Kind == .Sequence)
				Fill(after ? node.InsertAfter() : node.InsertBefore(), nodes, 0);
			else if (node.Parent.Kind == .Mapping)
				Fill(after ? node.InsertAfter(AnyString()) : node.InsertBefore(AnyString()), nodes, 0);
		case 8:
			Log(node, "comment");
			node.SetComment(Random(3) == 0 ? "" : "a comment # with a hash");
		case 9:
			Log(node, "comment before");
			node.SetCommentBefore(Random(3) == 0 ? "" : "above\n  indented line");
		case 10:
			Log(node, "tag");
			int tag = Random(3);
			node.SetTag(tag == 0 ? "" : (tag == 1 ? "!local" : "tag:example.com,2000:t{y}"));
		case 11, 12:
			Log(node, "anchor");
			node.SetAnchor(Random(3) == 0 ? "" : scope:: $"new{sAnchors++}");
		case 13, 14:
			// An alias of any node before it, or that it is inside (refused for others)
			let all = scope List<YamlNode>();
			Collect(node.Document.Root, all);
			let target = all[Random(all.Count)];
			Log(target, node.SetAlias(target).IsValid ? "target of an alias" : "refused as a target");
			Log(node, "alias");
		default:
			if (node.Kind != .Mapping && node.Kind != .Sequence)
				return;
			Log(node, "collection style");
			node.SetCollectionStyle(Random(2) == 0 ? .Flow : .Block);
		}
	}

	/// Whether an edit gave a mapping two equal keys (what LastWins and FirstWins would drop when read back).
	static bool HasDuplicates(YamlNode root)
	{
		let nodes = scope List<YamlNode>();
		Collect(root, nodes);
		for (let node in nodes)
		{
			if (node.Kind != .Mapping)
				continue;
			let seen = scope HashSet<String>();
			defer { ClearAndDeleteItems!(seen); }
			for (let entry in node.Entries)
			{
				let key = entry.Key.Resolved;
				let text = new String();
				if (key.Kind != .Scalar)
					text.AppendF("collection {}", (int)key.[Friend]mId);
				else if (key.Type == .Int && key.TryGetInt64(let number))
					text.AppendF("integer {}", number);
				else if (key.Type == .Null || key.Type == .Bool)
				{
					key.TryGetBool(let value);
					text.AppendF("{} {}", key.Type, value);
				}
				else
					text.AppendF("{} {}", key.Type, key.Value);
				if (!seen.Add(text))
				{
					delete text;
					return true;
				}
			}
		}
		return false;
	}

	/// What differs between two trees: kinds, scalars' content, types and tags, collections' sizes, what
	/// aliases refer to; and the comment of `commented` (above it, `before`).
	static void Compare(YamlNode expected, YamlNode actual, YamlNode commented, bool before, String why)
	{
		let pending = scope List<(YamlNode, YamlNode)>();
		let counterparts = scope Dictionary<int, YamlNode>();
		pending.Add((expected, actual));
		while (!pending.IsEmpty && why.IsEmpty)
		{
			let (a, b) = pending.PopBack();
			counterparts[(int)a.[Friend]mId] = b;
			if (a.Kind != b.Kind)
			{
				why.AppendF("a {} became a {}", a.Kind, b.Kind);
				return;
			}
			if (a == commented)
			{
				let comment = scope String();
				if (before)
					b.TryGetCommentBefore(comment);
				else
					b.TryGetComment(comment);
				// (A new first entry goes between the first one and the comments above it)
				if (before ? !comment.EndsWith(cComment) : comment != cComment)
					why.AppendF("the comment set last became `{}`", comment);
			}
			if (a.Kind == .Alias)
			{
				if (!counterparts.TryGetValue((int)a.Resolved.[Friend]mId, let target) || target != b.Resolved)
					why.AppendF("the alias *{} refers to another node", a.Anchor);
				continue;
			}
			if (a.Tag != b.Tag)
			{
				why.AppendF("tag {} became {}", a.Tag, b.Tag);
				return;
			}
			if (a.Kind == .Scalar)
			{
				if (a.Type != b.Type || (a.Value != b.Value && a.Type != .Null))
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
			// (In document order: an alias comes after its node)
			for (int i = childrenA.Count - 1; i >= 0; i--)
				pending.Add((childrenA[i], childrenB[i]));
		}
	}
}
