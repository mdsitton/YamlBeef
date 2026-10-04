using System;
using YamlBeef;

namespace Other;

/// A second user of YamlBeef in the fixture workspace: its presence is what made generators' old
/// AlwaysVisible lookups miss the Fixtures project's converters.
[YamlObject]
class OtherThing
{
	public int32 value;
}
