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
///
/// Modes: -events (the default: the reader's events in the yaml-test-suite's notation), -stream N (the
/// same, read from a Stream in reads of N bytes through an N-byte buffer, raised to the reader's minimum
/// of 16, so refills land everywhere).
/// Options: -warnings (print each warning to stderr as `warning: line:column: message`), -max-depth N.
/// Usage errors exit 2.
class Program
{
	public static int Main(String[] args)
	{
		var config = YamlReadConfig();
		int streamBuffer = 0;
		bool warnings = false;
		String path = null;
		for (int i = 0; i < args.Count; i++)
		{
			let arg = args[i];
			if (arg == "-events")
				continue;
			if (arg == "-stream" || arg == "-max-depth")
			{
				if (i + 1 >= args.Count)
					return Usage(scope $"{arg} needs a number");
				if (!(int.Parse(args[++i]) case .Ok(let value)) || value < 0)
					return Usage(scope $"{arg} needs a number");
				if (arg == "-stream")
					streamBuffer = Math.Max(value, 1);
				else
					config.MaxDepth = value;
				continue;
			}
			if (arg == "-warnings")
			{
				warnings = true;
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

		let reader = scope YamlReader();
		MemoryStream memory = null;
		TrickleStream stream = null;
		defer { delete stream; delete memory; }
		if (streamBuffer > 0)
		{
			memory = new MemoryStream(input, false);
			stream = new TrickleStream(memory, streamBuffer);
			config.StreamBufferBytes = streamBuffer;
			reader.Reset(stream, config);
		}
		else
			reader.Reset(text, config);

		let output = scope String();
		int status = 0;
		while (true)
		{
			switch (reader.Next())
			{
			case .Ok(let event):
				YamlTestEvents.Append(reader, output);
				output.Append('\n');
				if (event == .StreamEnd)
					break;
				continue;
			case .Err(let error):
				// The events before the error go out too (informational for error cases)
				Console.Out.Write(output);
				status = PrintError(error);
			}
			break;
		}
		if (status == 0)
			Console.Out.Write(output);
		if (warnings)
		{
			for (let warning in reader.Warnings)
				Console.Error.WriteLine($"warning: {warning}");
		}
		Console.Out.Flush();
		return status;
	}

	/// `line:column: Kind: message` on stderr; exit status 1.
	public static int PrintError(YamlParseError error)
	{
		let text = scope String();
		text.AppendF("{}:{}: {}: {}", error.mLine, error.mColumn, error.mKind, error.mMessage);
		Console.Error.WriteLine(text);
		return 1;
	}

	static int Usage(StringView message)
	{
		Console.Error.WriteLine($"YamlTester: {message}");
		Console.Error.WriteLine("usage: YamlTester [-events] [-stream N] [-warnings] [-max-depth N] FILE|-");
		return 2;
	}
}
