using System;
using FormatCore;

namespace YamlBeef;

static class YamlSmokeTests
{
	[Test]
	public static void Workspace_BuildsOnFormatCore()
	{
		Test.Assert(YamlVersion.V1_1 != YamlVersion.V1_2);
		// FormatCore is reachable through the workspace's path override
		Test.Assert(FormatCoreVersion.Version.Length > 0);
	}
}
