using System;
using System.IO;

namespace YamlBeef;

/// A read-only stream over text that returns at most `chunk` bytes per read, so the reader's refills
/// land at every position.
class YamlTestStream : Stream
{
	StringView mText;
	int mPos;
	int mChunk;

	public this(StringView text, int chunk)
	{
		mText = text;
		mChunk = Math.Max(chunk, 1);
	}

	public override int64 Position
	{
		get => mPos;
		set => mPos = (int)value;
	}

	public override int64 Length => mText.Length;

	public override bool CanRead => true;

	public override bool CanWrite => false;

	public override Result<int> TryRead(Span<uint8> data)
	{
		int count = Math.Min(Math.Min(data.Length, mChunk), mText.Length - mPos);
		Internal.MemCpy(data.Ptr, mText.Ptr + mPos, count);
		mPos += count;
		return count;
	}

	public override Result<int> TryWrite(Span<uint8> data)
	{
		return .Err;
	}

	public override Result<void> Close()
	{
		return .Ok;
	}
}

static class YamlTestUtil
{
	/// The events of `reader` in the yaml-test-suite's notation, one per line, then on failure
	/// `error line:column Kind`, then the warnings as `warning line:column Kind`.
	public static void Trace(YamlReader reader, String output)
	{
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
				output.AppendF("error {}:{} {}\n", error.mLine, error.mColumn, error.mKind);
			}
			break;
		}
		for (let warning in reader.Warnings)
			output.AppendF("warning {}:{} {}\n", warning.mLine, warning.mColumn, warning.mKind);
	}

	/// Reads `input` from memory and through 1-byte stream reads (a 16-byte buffer): both must give
	/// `expected` (the Trace), and the reader must give the same again after Reset.
	public static void Check(StringView input, StringView expected, YamlReadConfig config = .())
	{
		let reader = scope YamlReader(input, config);
		let memory = scope String();
		Trace(reader, memory);
		let stream = scope YamlTestStream(input, 1);
		var streamConfig = config;
		streamConfig.StreamBufferBytes = 16;
		reader.Reset(stream, streamConfig);
		let streamed = scope String();
		Trace(reader, streamed);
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

	/// The scalar values of `input`'s events, `|`-separated, through Check's two reads (which must
	/// agree): for cases about one value.
	public static void CheckValue(StringView input, StringView expected)
	{
		let reader = scope YamlReader(input);
		let values = scope String();
		let memory = scope String();
		Trace(reader, memory);
		reader.Reset(input);
		while (reader.Next() case .Ok(let event))
		{
			if (event == .StreamEnd)
				break;
			if (event == .Scalar)
			{
				if (!values.IsEmpty)
					values.Append('|');
				values.Append(reader.Value);
			}
		}
		let stream = scope YamlTestStream(input, 1);
		YamlReadConfig config = .();
		config.StreamBufferBytes = 16;
		reader.Reset(stream, config);
		let streamed = scope String();
		Trace(reader, streamed);
		if (values != expected || memory != streamed)
		{
			Console.WriteLine("Input:    {}", input);
			Console.WriteLine("Expected: {}", expected);
			Console.WriteLine("Values:   {}", values);
			Console.WriteLine("Memory:\n{}Stream:\n{}", memory, streamed);
		}
		Test.Assert(values == expected);
		Test.Assert(memory == streamed);
	}
}
