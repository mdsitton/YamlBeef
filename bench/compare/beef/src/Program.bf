using System;
using System.Collections;
using System.Diagnostics;
using System.IO;
using YamlBeef;

namespace YamlBeefBench;

/// YamlBeef's harness for the comparison benchmark (../run.sh; Release, built by ../build.sh beef):
///
///   YamlBeefBench <variant> <input> <min-samples>
///   YamlBeefBench <variant> <input> loop=N      (N runs after the check, untimed: ../../instructions.sh)
///   YamlBeefBench suite <listfile>               (the yaml-test-suite protocol of ../suite.py)
///
///   yamlbeef-events - YamlReader over the text: every event of every document, each scalar's value
///                     decoded (escapes, folding) and counted as check-events counts it, every check on.
///   yamlbeef-stream - the same through a Stream (YamlReader's default 64 KiB buffer); not a run.sh
///                     column: for ../../instructions.sh.
///   yamlbeef-tree   - YamlStream.Read: every document into a YamlDocument (styles, tags, anchors kept,
///                     aliases as references, duplicate keys checked as values), then deleted; prints
///                     check-text, walked once before timing with aliases expanded.
///   yamlbeef-typed  - YamlSerializer.ReadAll into [YamlObject] Deployments (deployments only; Typed.bf),
///                     then deleted; prints check-typed.
///   yamlbeef-emit   - the documents read once (untimed) into YamlStreams, written normalized by
///                     YamlStream.Write (MB/s of output).
///   yamlbeef-roundtrip - YamlReader's events straight into a YamlWriter, styles as read.
///   yamlbeef-preserve  - YamlStream.Read with PreserveStyle and Write: prints whether the output is the
///                     input byte for byte. emit, roundtrip and preserve print check-events of their
///                     output read again.
///
/// A .batch input is split at NUL bytes before timing (each stream its own String; one run parses every
/// stream once). Prints the check line (see ../../reference.py) first, then the timing, under the rule
/// every harness in bench/compare uses (Measure).
class Program
{
	struct Measurement
	{
		public double mMedianNs;
		public int mSamples;
		public bool mConverged;
	}

	/// Warm up for at least 1 s (at least one run), then time single runs until at least `minSamples`
	/// were taken and at least 60% lie within ±10% of their median, or 10 s / 1000 samples have passed.
	static Measurement Measure(int minSamples, delegate void() op)
	{
		let watch = scope Stopwatch(true);
		repeat
			op();
		while (watch.Elapsed.TotalSeconds < 1);

		let samples = scope List<double>();
		let sorted = scope List<double>();
		watch.Restart();
		while (true)
		{
			let t0 = watch.Elapsed.Ticks;
			op();
			samples.Add((watch.Elapsed.Ticks - t0) * 100.0); // TimeSpan ticks are 100 ns
			sorted.Clear();
			sorted.AddRange(samples);
			sorted.Sort(scope (a, b) => a <=> b);
			int n = sorted.Count;
			double median = (n % 2 == 1) ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2;
			if (n >= minSamples)
			{
				int within = 0;
				for (let s in samples)
				{
					if (s >= median * 0.9 && s <= median * 1.1)
						within++;
				}
				if (within >= 0.6 * n)
					return .() { mMedianNs = median, mSamples = n, mConverged = true };
			}
			if (n >= 1000 || watch.Elapsed.TotalSeconds >= 10)
				return .() { mMedianNs = median, mSamples = n, mConverged = false };
		}
	}

	/// The counts of check-events and check-text (../../reference.py).
	struct Check
	{
		public int mDocs, mMaps, mSeqs, mScalars, mAliases, mNulls, mChars;

		[Inline]
		public void Scalar(StringView value, bool plain) mut
		{
			mScalars++;
			if (plain && IsNullText(value))
				mNulls++;
			else
				mChars += Chars(value);
		}
	}

	[Inline]
	static bool IsNullText(StringView s)
	{
		return s.IsEmpty || s == "~" || s == "null" || s == "Null" || s == "NULL";
	}

	/// Code points in UTF-8 text: its bytes that are not continuation bytes (10xxxxxx), 8 at a time
	static int Chars(StringView s)
	{
		int count = 0;
		int p = 0;
		char8* text = s.Ptr;
		while (p + 8 <= s.Length)
		{
			uint64 word = *(uint64*)(text + p);
			uint64 continuation = word & ~(word << 1) & 0x8080808080808080UL;
			if (continuation == 0)
				count += 8;
			else
			{
				int bits = 0;
				for (uint64 c = continuation; c != 0; c &= c - 1)
					bits++;
				count += 8 - bits;
			}
			p += 8;
		}
		while (p < s.Length)
		{
			if (((uint8)text[p] & 0xC0) != 0x80)
				count++;
			p++;
		}
		return count;
	}

	/// Every event of `text`, or with `stream` of that stream (its text, read through the reader's
	/// default 64 KiB buffer from its start). @return False on a parse error.
	/// The reader's events straight into a YamlWriter, each in the style it was read in.
	static bool RoundTrip(YamlReader reader, StringView text, String output)
	{
		reader.Reset(text);
		let writer = scope YamlWriter(output);
		while (true)
		{
			switch (reader.Next())
			{
			case .Ok(let event):
				switch (event)
				{
				case .DocumentStart: writer.StartDocument(reader.IsExplicit);
				case .DocumentEnd: writer.EndDocument(reader.IsExplicit);
				case .MappingStart: writer.StartMapping(reader.CollectionStyle, reader.Anchor, reader.Tag);
				case .MappingEnd: writer.EndMapping();
				case .SequenceStart: writer.StartSequence(reader.CollectionStyle, reader.Anchor, reader.Tag);
				case .SequenceEnd: writer.EndSequence();
				case .Scalar: writer.Scalar(reader.Value, YamlWriter.StyleOf(reader.ScalarStyle), reader.Anchor, reader.Tag);
				case .Alias: writer.Alias(reader.Value);
				case .StreamEnd: return writer.Finish() case .Ok;
				default:
				}
			case .Err:
				return false;
			}
		}
	}

	static bool Events(YamlReader reader, StringView text, ref Check check, MemoryStream stream = null)
	{
		if (stream != null)
		{
			stream.Position = 0;
			reader.Reset(stream);
		}
		else
			reader.Reset(text);
		while (true)
		{
			switch (reader.Next())
			{
			case .Ok(let event):
				switch (event)
				{
				case .DocumentStart: check.mDocs++;
				case .MappingStart: check.mMaps++;
				case .SequenceStart: check.mSeqs++;
				case .Alias: check.mAliases++;
				case .Scalar: check.Scalar(reader.Value, reader.ScalarStyle == .Plain);
				case .StreamEnd: return true;
				default:
				}
			case .Err(let error):
				Console.Error.WriteLine(scope $"{error.mLine}:{error.mColumn}: {error.mMessage}");
				return false;
			}
		}
	}

	/// check-text over a document: aliases expanded (each counts as a copy of its node).
	static void Walk(YamlNode root, ref Check check)
	{
		let stack = scope List<YamlNode>();
		stack.Add(root);
		while (!stack.IsEmpty)
		{
			let node = stack.PopBack().Resolved;
			switch (node.Kind)
			{
			case .Scalar: check.Scalar(node.Value, node.ScalarStyle == .Plain);
			case .Sequence, .Mapping:
				if (node.Kind == .Mapping)
					check.mMaps++;
				else
					check.mSeqs++;
				// (In reverse order: the counts do not depend on it)
				for (let child in node.Children)
					stack.Add(child);
			default:
			}
		}
	}

	/// Set by a timed run that hit a parse error
	static bool failed;

	public static int Main(String[] args)
	{
		if (args.Count == 2 && args[0] == "suite")
			return Suite.Run(args[1]);
		if (args.Count < 3)
		{
			Console.Error.WriteLine("usage: YamlBeefBench <yamlbeef-events|yamlbeef-tree> <input> <min-samples|loop=N>");
			Console.Error.WriteLine("       YamlBeefBench suite <listfile>");
			return 2;
		}
		let variant = args[0];
		let path = args[1];
		let raw = scope List<uint8>();
		if (File.ReadAll(path, raw) case .Err)
		{
			Console.Error.WriteLine(scope $"cannot read {path}");
			return 2;
		}
		int total = raw.Count;
		StringView file = .((char8*)raw.Ptr, raw.Count);
		let docs = scope List<String>();
		defer { ClearAndDeleteItems!(docs); }
		if (path.EndsWith(".batch"))
		{
			for (let stream in file.Split('\0'))
			{
				if (!stream.IsEmpty)
					docs.Add(new String(stream));
			}
		}
		else
			docs.Add(new String(file));
		int minSamples = int.Parse(args[2]) case .Ok(let v) ? v : 5;
		// `loop=N`: N runs and no timing, for counting instructions (../../instructions.sh)
		int loops = 0;
		if (args[2].StartsWith("loop=") && int.Parse(args[2].Substring(5)) case .Ok(let n))
			loops = n;

		Check check = default;
		let reader = scope YamlReader();
		let stream = scope YamlStream();
		let streams = scope List<MemoryStream>();
		defer { ClearAndDeleteItems!(streams); }
		let loadedStreams = scope List<YamlStream>();
		defer { ClearAndDeleteItems!(loadedStreams); }
		let outputs = scope List<String>();
		defer { ClearAndDeleteItems!(outputs); }
		delegate void() op;
		switch (variant)
		{
		case "yamlbeef-events", "yamlbeef-stream":
			// The streams are made once, outside the timing (each run reads them from their start)
			if (variant == "yamlbeef-stream")
			{
				for (let d in docs)
				{
					let memory = new MemoryStream();
					memory.TryWrite(Span<uint8>((uint8*)d.Ptr, d.Length)).IgnoreError();
					streams.Add(memory);
				}
			}
			for (int i < docs.Count)
			{
				if (!Events(reader, docs[i], ref check, streams.IsEmpty ? null : streams[i]))
					return 1;
			}
			Console.WriteLine(scope $"check-events: {check.mDocs} {check.mMaps} {check.mSeqs} {check.mScalars} {check.mAliases} {check.mNulls} {check.mChars}");
			op = scope:: [=]() =>
			{
				Check c = default;
				for (int i < docs.Count)
				{
					if (!Events(reader, docs[i], ref c, streams.IsEmpty ? null : streams[i]))
						failed = true;
				}
			};
		case "yamlbeef-tree":
			for (let d in docs)
			{
				if (stream.Read(d) case .Err(let error))
				{
					Console.Error.WriteLine(scope $"{error.mLine}:{error.mColumn}: {error.mMessage}");
					return 1;
				}
				for (let document in stream.Documents)
				{
					check.mDocs++;
					Walk(document.Root, ref check);
				}
			}
			Console.WriteLine(scope $"check-text: {check.mDocs} {check.mMaps} {check.mSeqs} {check.mScalars} {check.mNulls} {check.mChars}");
			// One YamlStream read again for every stream (it keeps its memory, as the JSON harnesses' parsers
			// are reused)
			op = scope:: () =>
			{
				for (let d in docs)
				{
					if (stream.Read(d) case .Err)
						failed = true;
				}
			};
		case "yamlbeef-typed":
			// The Deployment model only (reference.py's typed track)
			if (!path.Contains("deployments"))
				return 3;
			let checkList = scope List<Deployment>();
			defer { ClearAndDeleteItems!(checkList); }
			for (let d in docs)
			{
				if (!Typed.Read(d, checkList))
					return 1;
			}
			Typed.PrintCheck(checkList);
			op = scope:: [=]() =>
			{
				for (let d in docs)
				{
					let list = scope List<Deployment>();
					if (!Typed.Read(d, list))
						failed = true;
					ClearAndDeleteItems!(list);
				}
			};
		case "yamlbeef-emit", "yamlbeef-roundtrip", "yamlbeef-preserve":
			YamlReadConfig config = .();
			config.PreserveStyle = variant == "yamlbeef-preserve";
			// emit: every stream loaded once, outside the timing, and written by each run
			if (variant == "yamlbeef-emit")
			{
				for (let d in docs)
				{
					let loaded = new YamlStream();
					loadedStreams.Add(loaded);
					if (loaded.Read(d) case .Err(let error))
					{
						Console.Error.WriteLine(scope $"{error.mLine}:{error.mColumn}: {error.mMessage}");
						return 1;
					}
				}
			}
			for (int i < docs.Count)
				outputs.Add(new String());
			op = scope:: [=]() =>
			{
				for (int i < docs.Count)
				{
					let output = outputs[i];
					output.Clear();
					switch (variant)
					{
					case "yamlbeef-emit":
						if (loadedStreams[i].Write(output, YamlWriteOptions()) case .Err)
							failed = true;
					case "yamlbeef-roundtrip":
						if (!RoundTrip(reader, docs[i], output))
							failed = true;
					default:
						if (stream.Read(docs[i], config) case .Err || stream.Write(output) case .Err)
							failed = true;
					}
				}
			};
			op();
			if (failed)
				return 1;
			// The output read again: it must say what the input said
			for (let output in outputs)
			{
				if (!Events(reader, output, ref check, null))
				{
					Console.Error.WriteLine("the emitted text does not parse");
					return 1;
				}
			}
			Console.WriteLine(scope $"check-events: {check.mDocs} {check.mMaps} {check.mSeqs} {check.mScalars} {check.mAliases} {check.mNulls} {check.mChars}");
			if (variant == "yamlbeef-preserve")
			{
				bool identical = true;
				for (int i < docs.Count)
					identical &= outputs[i] == docs[i];
				Console.WriteLine(scope $"identical: {identical ? 1 : 0}");
			}
			// emit: MB/s of output
			if (variant == "yamlbeef-emit")
			{
				total = 0;
				for (let output in outputs)
					total += output.Length;
			}
		default:
			Console.Error.WriteLine(scope $"unknown variant {variant}");
			return 3;
		}
		Console.Out.Flush();
		if (loops > 0)
		{
			for (int i < loops)
				op();
			return failed ? 1 : 0;
		}
		let m = Measure(minSamples, op);
		if (failed)
			return 1;
		double ms = m.mMedianNs / 1e6;
		Console.WriteLine(scope String()..AppendF("{0:F3} ms/op {1:F1} MB/s (n={2}, {3})", ms, total / 1048576.0 / (ms / 1000.0),
			m.mSamples, m.mConverged ? "converged" : "capped"));
		return 0;
	}
}
