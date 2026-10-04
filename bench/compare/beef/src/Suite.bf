using System;
using System.Collections;
using System.IO;
using YamlBeef;

namespace YamlBeefBench;

/// The yaml-test-suite protocol of ../suite.py: for each case directory listed, `=== <dir>`, the
/// reader's events in test.event's notation, then `+++ ok` or `+++ error`.
static class Suite
{
	public static int Run(StringView listFile)
	{
		let list = scope String();
		if (File.ReadAllText(listFile, list) case .Err)
		{
			Console.Error.WriteLine(scope $"cannot read {listFile}");
			return 2;
		}
		let reader = scope YamlReader();
		let input = scope List<uint8>();
		let line = scope String();
		for (let dir in list.Split('\n'))
		{
			if (dir.IsEmpty)
				continue;
			Console.WriteLine(scope $"=== {dir}");
			input.Clear();
			File.ReadAll(scope $"{dir}/in.yaml", input).IgnoreError();
			reader.Reset(StringView((char8*)input.Ptr, input.Count));
			bool ok = true;
			while (true)
			{
				switch (reader.Next())
				{
				case .Ok(let event):
					line.Clear();
					YamlTestEvents.Append(reader, line);
					Console.WriteLine(line);
					if (event != .StreamEnd)
						continue;
				case .Err:
					ok = false;
				}
				break;
			}
			Console.WriteLine(ok ? "+++ ok" : "+++ error");
			Console.Out.Flush();
		}
		return 0;
	}
}
