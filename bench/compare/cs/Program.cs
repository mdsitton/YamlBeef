// C# YAML benchmark (YamlDotNet 18.1.0): YamlBench <mode> <input> <min-samples>
//   yamldotnet-events    - Parser over a StringReader: every event of every stream (MoveNext/Current).
//   yamldotnet-tree      - YamlStream.Load: every document into the RepresentationModel (YamlScalarNode
//                          keeps the text and style; an alias is the anchored node itself).
//   yamldotnet-native    - Deserializer.Deserialize<object> per document (Dictionary<object, object>,
//                          List<object>, scalars) built with WithAttemptingUnquotedStringTypeDeserialization,
//                          which resolves plain scalars to null/bool and the smallest numeric type that
//                          holds them (byte, int, long, ... and Single before Double: most fractions
//                          come out as 32-bit floats, so the number checksum differs wherever the input
//                          has fractions); without it every scalar stays a string and no value check
//                          can match.
//   yamldotnet-typed     - Deserializer.Deserialize<Deployment> per document (Typed.cs,
//                          CamelCaseNamingConvention).
//   yamldotnet-emit      - YamlStream.Save(writer, assignAnchors: false) (see Save below) of the
//                          RepresentationModel loaded untimed, one string per stream; the check parses
//                          the output again with YamlStream (check-text).
//   yamldotnet-roundtrip - YamlStream.Load + Save, timed together.
//   yamldotnet-emit-serializer, yamldotnet-roundtrip-serializer - the object path instead:
//                          Serializer.Serialize(TextWriter, object) of every document's object (from
//                          the Deserializer above), each after a "---" line, WithQuotingNecessaryStrings
//                          (without it, strings such as "123" or "true" are written plain and read back as
//                          numbers and booleans); checked with check-value, so fractions fail as above.
//   yamldotnet-suite     - the yaml-test-suite protocol (suite.py) over Parser events.
// YamlDotNet reads text: the UTF-8 input is decoded to strings before timing. Prints the check line
// (../reference.py) first; timings follow the shared rule (Measure); the 1 s warm-up lets the tiered JIT
// (with PGO) compile the library. Exits 1 on a parse error, 3 for a mode it lacks (typed: deployments
// only).
using System.Diagnostics;
using System.Text;
using YamlDotNet.Core;
using YamlDotNet.Core.Events;
using YamlDotNet.RepresentationModel;
using YamlDotNet.Serialization;
using YamlDotNet.Serialization.NamingConventions;

if (args.Length < 2)
{
	Console.Error.WriteLine("usage: YamlBench <mode> <input> <min-samples> | YamlBench yamldotnet-suite <listfile>");
	return 2;
}
string mode = args[0];
if (mode == "yamldotnet-suite")
{
	Suite.Run(args[1]);
	return 0;
}
string path = args[1];
int minSamples = int.Parse(args[2]);
byte[] file = File.ReadAllBytes(path);
long size = file.Length;
var texts = new List<string>();
if (path.EndsWith(".batch", StringComparison.Ordinal))
{
	int start = 0;
	for (int i = 0; i <= file.Length; i++)
	{
		if (i == file.Length || file[i] == 0)
		{
			if (i > start)
				texts.Add(Encoding.UTF8.GetString(file, start, i - start));
			start = i + 1;
		}
	}
}
else
	texts.Add(Encoding.UTF8.GetString(file));

var deserializer = new DeserializerBuilder().WithAttemptingUnquotedStringTypeDeserialization().Build();
// Without WithQuotingNecessaryStrings the serializer writes the string "123" as a plain 123
var serializer = new SerializerBuilder().WithQuotingNecessaryStrings().Build();

List<List<object?>> Load(List<string> streams)
{
	var all = new List<List<object?>>();
	foreach (var t in streams)
	{
		var docs = new List<object?>();
		var parser = new Parser(new StringReader(t));
		parser.Consume<StreamStart>();
		while (!parser.Accept<StreamEnd>(out _))
			docs.Add(deserializer.Deserialize<object?>(parser));
		all.Add(docs);
	}
	return all;
}

List<string> Dump(List<List<object?>> streams)
{
	var outs = new List<string>();
	foreach (var docs in streams)
	{
		// Serializer.Serialize writes a whole stream of one document: the documents of a stream are
		// written one after another, each after a "---" line
		var w = new StringWriter();
		foreach (var d in docs)
		{
			w.Write("---\n");
			serializer.Serialize(w, d!);
		}
		outs.Add(w.ToString());
	}
	return outs;
}

List<YamlStream> LoadTrees(List<string> streams)
{
	var all = new List<YamlStream>();
	foreach (var t in streams)
	{
		var ys = new YamlStream();
		ys.Load(new StringReader(t));
		all.Add(ys);
	}
	return all;
}

List<string> Save(List<YamlStream> trees)
{
	var outs = new List<string>();
	foreach (var ys in trees)
	{
		var w = new StringWriter();
		// assignAnchors: false: the default anchors every node equal to another (YamlScalarNode equality is
		// by value, so repeated scalars such as "latest" get anchors and aliases), which writes anchored keys in
		// flow mappings that YamlDotNet's own parser then rejects; shared nodes are written out in full
		ys.Save(w, assignAnchors: false);
		outs.Add(w.ToString());
	}
	return outs;
}

string TreeLine(List<YamlStream> trees)
{
	var c = new Check.Counts();
	foreach (var ys in trees)
		foreach (var doc in ys.Documents)
		{
			c.Docs++;
			Check.Text(c, doc.RootNode);
		}
	return c.Text();
}

string ValueLine(List<List<object?>> streams)
{
	var v = new Check.Values();
	foreach (var docs in streams)
		foreach (var d in docs)
		{
			v.Docs++;
			v.Walk(d);
		}
	return v.Line();
}

Action op;
try
{
	switch (mode)
	{
		case "yamldotnet-events":
		{
			var c = new Check.Counts();
			foreach (var t in texts)
			{
				var parser = new Parser(new StringReader(t));
				while (parser.MoveNext())
				{
					switch (parser.Current)
					{
						case DocumentStart: c.Docs++; break;
						case MappingStart: c.Maps++; break;
						case SequenceStart: c.Seqs++; break;
						case Scalar s: c.Scalar(s.Value, s.Style == ScalarStyle.Plain); break;
						case AnchorAlias: c.Aliases++; break;
					}
				}
			}
			Console.WriteLine(c.Events());
			op = () =>
			{
				foreach (var t in texts)
				{
					var parser = new Parser(new StringReader(t));
					while (parser.MoveNext())
						if (parser.Current is null)
							throw new InvalidOperationException();
				}
			};
			break;
		}
		case "yamldotnet-tree":
		{
			var c = new Check.Counts();
			foreach (var t in texts)
			{
				var ys = new YamlStream();
				ys.Load(new StringReader(t));
				foreach (var doc in ys.Documents)
				{
					c.Docs++;
					Check.Text(c, doc.RootNode);
				}
			}
			Console.WriteLine(c.Text());
			op = () =>
			{
				foreach (var t in texts)
					new YamlStream().Load(new StringReader(t));
			};
			break;
		}
		case "yamldotnet-native":
			Console.WriteLine(ValueLine(Load(texts)));
			op = () => Load(texts);
			break;
		case "yamldotnet-typed":
		{
			if (!Path.GetFileName(path).StartsWith("deployments.", StringComparison.Ordinal))
				return 3;
			var typed = new DeserializerBuilder().WithNamingConvention(CamelCaseNamingConvention.Instance).Build();
			List<Deployment> LoadTyped()
			{
				var ds = new List<Deployment>();
				foreach (var t in texts)
				{
					var parser = new Parser(new StringReader(t));
					parser.Consume<StreamStart>();
					while (!parser.Accept<StreamEnd>(out _))
						ds.Add(typed.Deserialize<Deployment>(parser));
				}
				return ds;
			}
			Console.WriteLine(Check.TypedLine(LoadTyped()));
			op = () => LoadTyped();
			break;
		}
		case "yamldotnet-emit":
		{
			var loaded = LoadTrees(texts);
			var outs = Save(loaded);
			Console.WriteLine(TreeLine(LoadTrees(outs)));
			size = outs.Sum(s => (long)Encoding.UTF8.GetByteCount(s));
			op = () => Save(loaded);
			break;
		}
		case "yamldotnet-roundtrip":
			Console.WriteLine(TreeLine(LoadTrees(Save(LoadTrees(texts)))));
			op = () => Save(LoadTrees(texts));
			break;
		case "yamldotnet-emit-serializer":
		{
			var loaded = Load(texts);
			var outs = Dump(loaded);
			Console.WriteLine(ValueLine(Load(outs)));
			size = outs.Sum(s => (long)Encoding.UTF8.GetByteCount(s));
			op = () => Dump(loaded);
			break;
		}
		case "yamldotnet-roundtrip-serializer":
			Console.WriteLine(ValueLine(Load(Dump(Load(texts)))));
			op = () => Dump(Load(texts));
			break;
		default:
			Console.Error.WriteLine($"no such mode: {mode}");
			return 3;
	}
}
catch (Exception e)
{
	Console.Error.WriteLine("parse error: " + e.Message);
	return 1;
}
Console.Out.Flush();
var (median, n, converged) = Check.Measure(minSamples, op);
double ms = median / 1e6;
Console.WriteLine($"{ms:F3} ms/op {size / 1048576.0 / (ms / 1000.0):F1} MB/s (n={n}, {(converged ? "converged" : "capped")})");
return 0;

static class Check
{
	/// Warm up for at least 1 s (at least once), then time single runs until at least minSamples were
	/// taken and at least 60% lie within ±10% of their median, or 10 s / 1000 samples have passed.
	public static (double, int, bool) Measure(int minSamples, Action op)
	{
		var warm = Stopwatch.StartNew();
		do
			op();
		while (warm.Elapsed.TotalSeconds < 1);
		var samples = new List<double>();
		var total = Stopwatch.StartNew();
		while (true)
		{
			long t0 = Stopwatch.GetTimestamp();
			op();
			samples.Add((Stopwatch.GetTimestamp() - t0) * 1e9 / Stopwatch.Frequency);
			var sorted = samples.OrderBy(x => x).ToList();
			int n = sorted.Count;
			double median = n % 2 == 1 ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2;
			if (n >= minSamples && samples.Count(s => s >= median * 0.9 && s <= median * 1.1) >= 0.6 * n)
				return (median, n, true);
			if (n >= 1000 || total.Elapsed.TotalSeconds >= 10)
				return (median, n, false);
		}
	}

	public static long CodePoints(string s)
	{
		long n = 0;
		foreach (var c in s)
			if (!char.IsLowSurrogate(c))
				n++;
		return n;
	}

	public static bool IsNullText(string s) => s is "" or "~" or "null" or "Null" or "NULL";

	public static ulong Bits(double d) => (ulong)BitConverter.DoubleToInt64Bits(d + 0.0);

	public sealed class Counts
	{
		public long Docs, Maps, Seqs, Scalars, Aliases, Nulls, Chars;

		public void Scalar(string value, bool plain)
		{
			Scalars++;
			if (plain && IsNullText(value))
				Nulls++;
			else
				Chars += CodePoints(value);
		}

		public string Events() => $"check-events: {Docs} {Maps} {Seqs} {Scalars} {Aliases} {Nulls} {Chars}";
		public string Text() => $"check-text: {Docs} {Maps} {Seqs} {Scalars} {Nulls} {Chars}";
	}

	public static void Text(Counts c, YamlNode node)
	{
		switch (node)
		{
			case YamlScalarNode s:
				c.Scalar(s.Value ?? "", s.Style == ScalarStyle.Plain);
				break;
			case YamlMappingNode m:
				c.Maps++;
				foreach (var kv in m.Children)
				{
					Text(c, kv.Key);
					Text(c, kv.Value);
				}
				break;
			case YamlSequenceNode q:
				c.Seqs++;
				foreach (var x in q.Children)
					Text(c, x);
				break;
			default:
				throw new InvalidOperationException("unexpected node " + node.GetType());
		}
	}

	public sealed class Values
	{
		public long Docs, Maps, Seqs, Keys, Strings, Numbers, Trues, Falses, Nulls, Others, Chars;
		public ulong NumSum;

		void Number(double d)
		{
			Numbers++;
			NumSum += Bits(d);
		}

		public void Walk(object? v)
		{
			switch (v)
			{
				case null: Nulls++; break;
				case IDictionary<object, object?> m:
					Maps++;
					Keys += m.Count;
					foreach (var x in m.Values)
						Walk(x);
					break;
				case string s:
					Strings++;
					Chars += CodePoints(s);
					break;
				case System.Collections.IList l:
					Seqs++;
					foreach (var x in l)
						Walk(x);
					break;
				case bool b:
					if (b) Trues++;
					else Falses++;
					break;
				case int i: Number(i); break;
				case long i: Number(i); break;
				case uint i: Number(i); break;
				case ulong i: Number(i); break;
				case short i: Number(i); break;
				case ushort i: Number(i); break;
				case byte i: Number(i); break;
				case sbyte i: Number(i); break;
				case double d: Number(d); break;
				case float f: Number(f); break;
				case decimal m: Number(double.Parse(m.ToString(System.Globalization.CultureInfo.InvariantCulture), System.Globalization.CultureInfo.InvariantCulture)); break;
				default: Others++; break;
			}
		}

		public string Line() =>
			$"check-value: {Docs} {Maps} {Seqs} {Keys} {Strings} {Numbers} {Trues} {Falses} {Nulls} {Others} {Chars} {NumSum:x16}";
	}

	public static string TypedLine(List<Deployment> ds)
	{
		long replicas = 0, containers = 0, ports = 0, portSum = 0, env = 0, imageChars = 0, labels = 0, paused = 0;
		ulong numsum = 0;
		foreach (var d in ds)
		{
			replicas += d.Spec.Replicas;
			foreach (var c in d.Spec.Template.Spec.Containers)
			{
				containers++;
				foreach (var p in c.Ports)
				{
					ports++;
					portSum += p.Port;
				}
				env += c.Env.Count;
				imageChars += CodePoints(c.Image);
			}
			labels += d.Metadata.Labels.Count + d.Spec.Template.Metadata.Labels.Count;
			if (d.Spec.Paused)
				paused++;
			numsum += Bits(d.Spec.MinReadyRatio);
		}
		return $"check-typed: {ds.Count} {replicas} {containers} {ports} {portSum} {env} {imageChars} {labels} {paused} {numsum:x16}";
	}
}

static class Suite
{
	static string Escape(string s) =>
		s.Replace("\\", "\\\\").Replace("\n", "\\n").Replace("\t", "\\t").Replace("\b", "\\b").Replace("\r", "\\r");

	static string Props(AnchorName anchor, TagName tag)
	{
		var s = "";
		if (!anchor.IsEmpty)
			s += " &" + anchor.Value;
		if (!tag.IsEmpty)
			s += " <" + tag.Value + ">";
		return s;
	}

	static string? Line(ParsingEvent e) => e switch
	{
		StreamStart => "+STR",
		StreamEnd => "-STR",
		DocumentStart d => d.IsImplicit ? "+DOC" : "+DOC ---",
		DocumentEnd d => d.IsImplicit ? "-DOC" : "-DOC ...",
		MappingStart m => "+MAP" + (m.Style == MappingStyle.Flow ? " {}" : "") + Props(m.Anchor, m.Tag),
		SequenceStart q => "+SEQ" + (q.Style == SequenceStyle.Flow ? " []" : "") + Props(q.Anchor, q.Tag),
		MappingEnd => "-MAP",
		SequenceEnd => "-SEQ",
		AnchorAlias a => "=ALI *" + a.Value.Value,
		Scalar s => "=VAL" + Props(s.Anchor, s.Tag) + " " + (s.Style switch
		{
			ScalarStyle.SingleQuoted => "'",
			ScalarStyle.DoubleQuoted => "\"",
			ScalarStyle.Literal => "|",
			ScalarStyle.Folded => ">",
			_ => ":",
		}) + Escape(s.Value),
		_ => null, // comments
	};

	public static void Run(string listFile)
	{
		var stdout = Console.Out;
		foreach (var raw in File.ReadAllLines(listFile))
		{
			var dir = raw.Trim();
			if (dir.Length == 0)
				continue;
			stdout.WriteLine("=== " + dir);
			var sb = new StringBuilder();
			string status = "ok";
			try
			{
				var text = Encoding.UTF8.GetString(File.ReadAllBytes(Path.Combine(dir, "in.yaml")));
				var parser = new Parser(new StringReader(text));
				while (parser.MoveNext())
				{
					var l = Line(parser.Current!);
					if (l != null)
						sb.Append(l).Append('\n');
				}
			}
			catch (Exception)
			{
				status = "error";
			}
			stdout.Write(sb.ToString());
			stdout.WriteLine("+++ " + status);
			stdout.Flush();
		}
	}
}
