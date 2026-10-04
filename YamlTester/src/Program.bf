using System;
using System.Collections;
using System.IO;
using YamlBeef;

namespace YamlTester;

/// The test-suite CLI (docs/test-suites.md §7.1).
///
///   YamlTester [mode] [options] FILE    read FILE (`-`: standard input); print the result and exit 0,
///                                       or print the first error as `line:column: Kind: message` to
///                                       stderr and exit 1
///   YamlTester -schema-test SCHEMA FILE check yaml-test-schema's data/schema-SCHEMA.yaml (FILE) against
///                                       the resolver under SCHEMA (core, json, failsafe, yaml11)
///
/// Modes: -events (the default: the reader's events in the yaml-test-suite's notation),
/// -document-events (read every document into YamlDocuments, print the events of their trees: must equal
/// -events), -json (one compact JSON text per document, each on its own line; exit 4 when a document
/// cannot be JSON: a collection key, a cyclic alias). -stream N reads the input as a Stream in reads of
/// N bytes through an N-byte buffer (raised to the reader's minimum of 16), with any mode.
/// Options: -schema core|json|failsafe|yaml11, -dup error|last|first|keep, -max-depth N,
/// -max-alias-expansion N, -warnings (print each warning to stderr as `warning: line:column: message`).
/// Usage errors exit 2.
class Program
{
	enum Mode
	{
		Events,
		DocumentEvents,
		Json
	}

	public static int Main(String[] args)
	{
		if (args.Count > 0 && args[0] == "-schema-test")
			return SchemaTest.Run(args);
		var config = YamlReadConfig();
		int streamBuffer = 0;
		bool warnings = false;
		Mode mode = .Events;
		String path = null;
		for (int i = 0; i < args.Count; i++)
		{
			let arg = args[i];
			switch (arg)
			{
			case "-events":
				mode = .Events;
				continue;
			case "-document-events":
				mode = .DocumentEvents;
				continue;
			case "-json":
				mode = .Json;
				continue;
			case "-warnings":
				warnings = true;
				continue;
			case "-stream", "-max-depth", "-max-alias-expansion":
				int value = -2;
				if (i + 1 < args.Count && (int.Parse(args[i + 1]) case .Ok(let parsed)))
					value = parsed;
				if (value < -1)
					return Usage(scope $"{arg} needs a number");
				i++;
				if (arg == "-stream")
					streamBuffer = Math.Max(value, 1);
				else if (arg == "-max-depth")
					config.MaxDepth = value;
				else
					config.MaxAliasExpansion = value;
				continue;
			case "-schema":
				if (i + 1 >= args.Count || !ParseSchema(args[++i], out config.Schema))
					return Usage("-schema needs core, json, failsafe or yaml11");
				continue;
			case "-dup":
				if (i + 1 >= args.Count)
					return Usage("-dup needs error, last, first or keep");
				switch (args[++i])
				{
				case "error": config.DuplicateKeys = .Error;
				case "last": config.DuplicateKeys = .LastWins;
				case "first": config.DuplicateKeys = .FirstWins;
				case "keep": config.DuplicateKeys = .KeepAll;
				default: return Usage("-dup needs error, last, first or keep");
				}
				continue;
			}
			if ((arg == "-" || !arg.StartsWith("-")) && path == null)
			{
				path = arg;
				continue;
			}
			return Usage(scope $"unknown argument {arg}");
		}
		if (path == null)
			return Usage("no input file");

		let input = scope List<uint8>();
		if (path == "-")
		{
			// The raw bytes: the reader detects the encoding and BOM itself
			let stdin = Console.In.BaseStream;
			uint8[4096] buffer = ?;
			while (stdin.TryRead(.(&buffer, buffer.Count)) case .Ok(let count))
			{
				if (count == 0)
					break;
				input.AddRange(Span<uint8>(&buffer, count));
			}
		}
		else if (File.ReadAll(path, input) case .Err)
		{
			Console.Error.WriteLine($"error: cannot read {path}");
			return 2;
		}
		StringView text = .((char8*)input.Ptr, input.Count);

		MemoryStream memory = null;
		TrickleStream stream = null;
		defer { delete stream; delete memory; }
		if (streamBuffer > 0)
		{
			memory = new MemoryStream(input, false);
			stream = new TrickleStream(memory, streamBuffer);
			config.StreamBufferBytes = streamBuffer;
		}

		let output = scope String();
		int status = 0;
		let reader = scope YamlReader();
		switch (mode)
		{
		case .Events:
			if (stream != null)
				reader.Reset(stream, config);
			else
				reader.Reset(text, config);
			status = Events(reader, output);
			if (warnings)
				PrintWarnings(reader);
		case .DocumentEvents, .Json:
			let documents = scope YamlStream();
			let result = stream != null ? documents.Read(stream, config) : documents.Read(text, config);
			if (result case .Err(let error))
			{
				status = PrintError(error);
				break;
			}
			if (mode == .DocumentEvents)
				YamlTestEvents.AppendStream(documents, output);
			else
			{
				for (let document in documents.Documents)
				{
					if (document.WriteJson(output) case .Err(let jsonError))
					{
						PrintError(jsonError);
						status = jsonError.mKind == .NotRepresentable || jsonError.mKind == .CyclicAlias ? 4 : 1;
						output.Clear();
						break;
					}
					output.Append('\n');
				}
			}
		}
		Console.Out.Write(output);
		Console.Out.Flush();
		return status;
	}

	/// The reader's events into `output`; on an error, the events before it are printed and the error
	/// goes to stderr.
	static int Events(YamlReader reader, String output)
	{
		while (true)
		{
			switch (reader.Next())
			{
			case .Ok(let event):
				YamlTestEvents.Append(reader, output);
				output.Append('\n');
				if (event == .StreamEnd)
					return 0;
			case .Err(let error):
				// The events before the error go out too (informational for error cases)
				Console.Out.Write(output);
				output.Clear();
				return PrintError(error);
			}
		}
	}

	static void PrintWarnings(YamlReader reader)
	{
		for (let warning in reader.Warnings)
			Console.Error.WriteLine($"warning: {warning}");
	}

	public static bool ParseSchema(StringView name, out YamlSchema schema)
	{
		switch (name)
		{
		case "core": schema = .Core;
		case "json": schema = .Json;
		case "failsafe": schema = .Failsafe;
		case "yaml11": schema = .Yaml11;
		default:
			schema = .Core;
			return false;
		}
		return true;
	}

	/// `line:column: Kind: message` on stderr; exit status 1.
	public static int PrintError(YamlParseError error)
	{
		let text = scope String();
		text.AppendF("{}:{}: {}: {}", error.mLine, error.mColumn, error.mKind, error.mMessage);
		Console.Error.WriteLine(text);
		return 1;
	}

	public static int Usage(StringView message)
	{
		Console.Error.WriteLine($"YamlTester: {message}");
		Console.Error.WriteLine("usage: YamlTester [-events|-document-events|-json] [-stream N] [-schema S] [-dup D] [-max-depth N]");
		Console.Error.WriteLine("                  [-max-alias-expansion N] [-warnings] FILE|-");
		Console.Error.WriteLine("       YamlTester -schema-test core|json|failsafe|yaml11 FILE");
		return 2;
	}
}
