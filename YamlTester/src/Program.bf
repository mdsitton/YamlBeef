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
/// -max-alias-expansion N, -warnings (print each warning to stderr as `warning: line:column: message`),
/// -lenient (YamlReadConfig.Lenient), -no-merge (YamlReadConfig.MergeKeys off),
/// -emit (the reader's events through YamlWriter, styles kept), -emit -canonical (the documents written
/// normalized), -emit -preserve (the documents read with PreserveStyle and written back: the input),
/// -width N (YamlWriteOptions.Width for -emit and -emit -canonical),
/// -collect (YamlReadConfig.CollectErrors: every error to stderr, the first first, the read going on; the
/// events must stay balanced, exit 5 if they do not), -positions (YamlReadConfig.Positions).
/// Usage errors exit 2.
class Program
{
	enum Mode
	{
		Events,
		DocumentEvents,
		Json,
		Emit
	}

	public static int Main(String[] args)
	{
		if (args.Count > 0 && args[0] == "-schema-test")
			return SchemaTest.Run(args);
		if (args.Count > 0 && args[0] == "-mutate")
			return MutateTest.Run(args);
		var config = YamlReadConfig();
		int streamBuffer = 0;
		bool warnings = false;
		bool canonical = false;
		YamlWriteOptions writeOptions = .();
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
			case "-emit":
				mode = .Emit;
				continue;
			case "-canonical":
				canonical = true;
				continue;
			case "-preserve":
				config.PreserveStyle = true;
				continue;
			case "-lenient":
				config.Lenient = true;
				continue;
			case "-no-merge":
				config.MergeKeys = false;
				continue;
			case "-warnings":
				warnings = true;
				continue;
			case "-collect":
				config.CollectErrors = true;
				continue;
			case "-positions":
				config.Positions = true;
				continue;
			case "-stream", "-max-depth", "-max-alias-expansion", "-width":
				int value = -2;
				if (i + 1 < args.Count && (int.Parse(args[i + 1]) case .Ok(let parsed)))
					value = parsed;
				if (value < -1)
					return Usage(scope $"{arg} needs a number");
				i++;
				if (arg == "-stream")
					streamBuffer = Math.Max(value, 1);
				else if (arg == "-width")
					writeOptions.Width = value;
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
			status = Events(reader, output, config.CollectErrors);
			if (warnings)
				PrintWarnings(reader);
		case .Emit when !canonical && !config.PreserveStyle:
			if (stream != null)
				reader.Reset(stream, config);
			else
				reader.Reset(text, config);
			status = Emit(reader, output, writeOptions);
		case .DocumentEvents, .Json, .Emit:
			let documents = scope YamlStream();
			let result = stream != null ? documents.Read(stream, config) : documents.Read(text, config);
			if (result case .Err(let error))
			{
				// Collect-errors: every error, then what could be read
				if (config.CollectErrors && error.mKind != .ResourceLimitExceeded && !documents.Errors.IsEmpty)
				{
					for (let each in documents.Errors)
						PrintError(each.Error);
					status = 1;
				}
				else
				{
					status = PrintError(error);
					break;
				}
			}
			if (mode == .DocumentEvents)
				YamlTestEvents.AppendStream(documents, output);
			else if (mode == .Emit)
			{
				let written = config.PreserveStyle ? documents.Write(output) : documents.Write(output, writeOptions);
				if (written case .Err(let writeError))
				{
					output.Clear();
					status = PrintError(writeError);
				}
			}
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
		default:
		}
		Console.Out.Write(output);
		Console.Out.Flush();
		return status;
	}

	/// The reader's events into `output`; on an error, the events before it are printed and the error
	/// goes to stderr. With collect-errors every error goes to stderr and the read goes on: the events
	/// must stay balanced (exit 5 if they do not), and the exit status is 1 if there was an error.
	static int Events(YamlReader reader, String output, bool collect)
	{
		int status = 0;
		// Collect-errors' check: the open collections (true: a mapping) and their children
		let open = scope List<(bool mapping, int children)>();
		bool documentOpen = false;
		while (true)
		{
			switch (reader.Next())
			{
			case .Ok(let event):
				YamlTestEvents.Append(reader, output);
				output.Append('\n');
				switch (event)
				{
				case .DocumentStart:
					documentOpen = true;
				case .DocumentEnd:
					if (!open.IsEmpty || !documentOpen)
						return Unbalanced("-DOC with collections open or no document");
					documentOpen = false;
				case .MappingStart, .SequenceStart, .Scalar, .Alias:
					if (!open.IsEmpty)
						open.Back.children++;
					if (event == .MappingStart || event == .SequenceStart)
						open.Add((event == .MappingStart, 0));
				case .MappingEnd, .SequenceEnd:
					if (open.IsEmpty || open.Back.mapping != (event == .MappingEnd) || (open.Back.mapping && open.Back.children % 2 != 0))
						return Unbalanced("an end without its start, or a mapping with a key and no value");
					open.PopBack();
				case .StreamEnd:
					if (documentOpen)
						return Unbalanced("-STR inside a document");
					return status;
				default:
				}
			case .Err(let error):
				// The events before the error go out too (informational for error cases)
				Console.Out.Write(output);
				output.Clear();
				status = PrintError(error);
				if (!collect || reader.IsStopped)
					return status;
			}
		}
	}

	/// The reader's events through YamlWriter, each in the style it was read in (scalar styles, flow or
	/// block, `---` and `...`), into `output`; on an error nothing is printed and the error goes to stderr.
	static int Emit(YamlReader reader, String output, YamlWriteOptions options)
	{
		let writer = scope YamlWriter(output, options);
		while (true)
		{
			switch (reader.Next())
			{
			case .Ok(let event):
				switch (event)
				{
				case .DocumentStart:
					writer.StartDocument(reader.IsExplicit);
				case .DocumentEnd:
					writer.EndDocument(reader.IsExplicit);
				case .MappingStart:
					writer.StartMapping(reader.CollectionStyle, reader.Anchor, reader.Tag);
				case .MappingEnd:
					writer.EndMapping();
				case .SequenceStart:
					writer.StartSequence(reader.CollectionStyle, reader.Anchor, reader.Tag);
				case .SequenceEnd:
					writer.EndSequence();
				case .Scalar:
					writer.Scalar(reader.Value, YamlWriter.StyleOf(reader.ScalarStyle), reader.Anchor, reader.Tag);
				case .Alias:
					writer.Alias(reader.Value);
				case .StreamEnd:
					if (writer.Finish() case .Err(let writeError))
					{
						output.Clear();
						return PrintError(writeError);
					}
					return 0;
				default:
				}
			case .Err(let error):
				output.Clear();
				return PrintError(error);
			}
		}
	}

	static int Unbalanced(StringView what)
	{
		Console.Error.WriteLine($"collect-errors left the events unbalanced: {what}");
		return 5;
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
		Console.Error.WriteLine("                  [-max-alias-expansion N] [-warnings] [-collect] [-positions] FILE|-");
		Console.Error.WriteLine("       YamlTester -schema-test core|json|failsafe|yaml11 FILE");
		return 2;
	}
}
