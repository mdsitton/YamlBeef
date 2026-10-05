using System;
using System.Collections;

namespace YamlBeef;

/// @brief Bytes a [YamlObject] field reads and writes as YAML 1.1's `!!binary` (base64):
/// `public YamlBinary icon ~ delete _;`. Reading takes a `!!binary` node or an untagged string of
/// base64 (white space ignored), null for null; writing gives `!!binary` with the base64 on one line. A
/// plain `List<uint8>` stays a sequence of integers.
public class YamlBinary : List<uint8>
{
}
