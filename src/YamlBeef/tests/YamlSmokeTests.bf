using System;
using FormatCore;

namespace YamlBeef;

static class YamlSmokeTests
{
	[Test]
	public static void Workspace_BuildsOnFormatCore()
	{
		// FormatCore is reachable through the Git dependency
		Test.Assert(FormatCoreVersion.Version.Length > 0);
		let reader = scope YamlReader("a: 1\n");
		Test.Assert(reader.Next() case .Ok(.StreamStart));
	}
}
