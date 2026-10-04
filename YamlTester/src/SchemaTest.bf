using System;
using YamlBeef;

namespace YamlTester;

/// `-schema-test SCHEMA FILE`: yaml-test-schema's `data/schema-SCHEMA.yaml` (docs/test-suites.md §4.1,
/// §7.6) against the resolver. Each entry maps an input (a scalar, `!!tag value`, or `#empty` for the
/// empty scalar) to `[type, loaded, dumped]`, or to `error` when the input is invalid under the schema.
/// The input is read as a document (`--- input`) under SCHEMA; its root must resolve to the type and
/// value (or be Invalid for `error`). The dumped column is the emitter's (phase 5). Prints each mismatch
/// and the counts as `valid N errors M mismatches K`; exit 1 on a mismatch.
static class SchemaTest
{
	public static int Run(String[] args)
	{
		YamlSchema schema = .Core;
		if (args.Count != 3 || !Program.ParseSchema(args[1], out schema))
			return Program.Usage("-schema-test needs a schema (core, json, failsafe, yaml11) and a file");
		let data = scope YamlDocument();
		if (data.ReadFile(args[2]) case .Err(let error))
			return Program.PrintError(error);
		int valid = 0;
		int errors = 0;
		int mismatches = 0;
		YamlReadConfig config = .();
		config.Schema = schema;
		let source = scope String();
		let document = scope YamlDocument();
		let actual = scope String();
		for (let entry in data.Root.Entries)
		{
			StringView input = entry.Key.Value;
			// `--- input`, with `#empty` standing for the empty scalar (`!!str #empty` is `--- !!str `)
			source.Set("--- ");
			source.Append(input);
			source.Replace("#empty", "");
			if (document.Read(source, config) case .Err(let readError))
			{
				Console.WriteLine($"{input}: read error {readError.mMessage}");
				mismatches++;
				continue;
			}
			let node = document.Root;
			actual.Clear();
			Describe(node, actual);
			if (entry.Value.Kind == .Scalar)
			{
				errors++;
				if (node.Type != .Invalid)
				{
					Console.WriteLine($"{input}: expected an error, resolved to {actual}");
					mismatches++;
				}
				continue;
			}
			valid++;
			StringView type = entry.Value[0].Value;
			StringView loaded = entry.Value[1].Value;
			if (!Matches(node, type, loaded))
			{
				Console.WriteLine($"{input}: expected {type} {loaded}, resolved to {actual}");
				mismatches++;
			}
		}
		Console.WriteLine($"valid {valid} errors {errors} mismatches {mismatches}");
		return mismatches == 0 ? 0 : 1;
	}

	/// What the node resolved to, for a message.
	static void Describe(YamlNode node, String output)
	{
		output.AppendF("{}", node.Type);
		output.Append(' ');
		switch (node.Type)
		{
		case .Int: node.AppendInteger(output);
		case .Float: output.AppendF("{}", node.GetDouble());
		case .Bool: output.Append(node.GetBool() ? "true" : "false");
		default: output.Append(node.Value);
		}
	}

	static bool Matches(YamlNode node, StringView type, StringView loaded)
	{
		double number = 0;
		if (node.Type == .Float)
			node.TryGetDouble(out number);
		switch (type)
		{
		case "null":
			return node.Type == .Null;
		case "bool":
			return node.TryGetBool(let value) && value == (loaded == "true()");
		case "int":
			let digits = scope String();
			return node.AppendInteger(digits) && digits == loaded;
		case "float":
			if (!(double.Parse(loaded) case .Ok(let expected)))
				return false;
			return node.Type == .Float && number == expected;
		case "inf":
			return node.Type == .Float && number == (loaded == "inf()" ? double.PositiveInfinity : double.NegativeInfinity);
		case "nan":
			return node.Type == .Float && number.IsNaN;
		case "str":
			return node.Type == .String && node.Value == loaded;
		default:
			return false;
		}
	}
}
