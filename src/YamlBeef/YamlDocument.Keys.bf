using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// Mapping keys as values, for the duplicate check, `!!omap` and merge keys, and integers beyond 64 bits.
/// Both keep what they worked out for a node: an alias is a few bytes and may stand for a megabyte, so
/// what an alias costs must not depend on the length of what it refers to.
extension YamlDocument
{
	/// Longer texts are compared through one copy of each (OneCopy).
	const int cLongKey = 128;

	/// What was worked out for a node's text: found again by the node, good while its text is the same.
	struct KeyText
	{
		public char8* mSource;
		public int mSourceLength;
		public StringView mText;
		public uint32 mHash;

		public bool IsFor(StringView text) => mSource == text.Ptr && mSourceLength == text.Length;
	}

	/// A long text in mLongTexts, by its content.
	struct LongText : IHashable, IEquatable<LongText>
	{
		public StringView mText;
		public uint32 mHash;

		public int GetHashCode() => (int)mHash;
		public bool Equals(LongText other) => mHash == other.mHash && mText == other.mText;
	}

	/// YamlReadConfig.MaxRadixDigits of the read.
	int mMaxRadixDigits;
	/// The seed of the keys' hashes: no document can be prepared so that its keys collide.
	uint64 mKeySeed;
	/// The decimal digits of big integers, by node.
	Dictionary<uint32, KeyText> mBigDigits ~ delete _;
	/// The long keys' one copy (and its hash), by node, and by content.
	Dictionary<uint32, KeyText> mLongKeys ~ delete _;
	Dictionary<LongText, char8*> mLongTexts ~ delete _;

	/// The nodes go: what was kept for them too.
	void ClearKeys()
	{
		mBigDigits?.Clear();
		mLongKeys?.Clear();
		mLongTexts?.Clear();
		mMaxRadixDigits = YamlReadConfig().MaxRadixDigits;
	}

	/// The decimal digits (with a `-`) of the big integer `id`. @return False when it has more digits in
	/// its own radix than MaxRadixDigits: the conversion takes time quadratic in the length.
	internal bool TryBigDigits(uint32 id, YamlResolution resolution, out StringView digits)
	{
		StringView text = mNodes[id].Text;
		digits = default;
		if (mBigDigits != null && mBigDigits.TryGetValue(id, let known) && known.IsFor(text))
		{
			digits = known.mText;
			return true;
		}
		StringView own = text.Substring(resolution.BigDigitsStart);
		if (resolution.BigRadix != 10 && mMaxRadixDigits > 0 && own.Length > mMaxRadixDigits)
			return false;
		let converted = scope String();
		BigDecimal.AppendRadixAsDecimal(converted, own, resolution.BigRadix, resolution.BigNegative);
		KeyText kept = default;
		kept.mSource = text.Ptr;
		kept.mSourceLength = text.Length;
		kept.mText = digits = mText.Copy(converted);
		if (mBigDigits == null)
			mBigDigits = new .();
		mBigDigits[id] = kept;
		return true;
	}

	/// The big integer `id` as a double and as a float, each rounded once: from its digits directly,
	/// whatever their number (a power of two's need no conversion). Too large, it is an infinity.
	internal void BigFloats(uint32 id, YamlResolution resolution, out double value, out float single)
	{
		StringView own = mNodes[id].Text.Substring(resolution.BigDigitsStart);
		if (resolution.BigRadix == 10)
		{
			DecimalParse.ParseDouble(own, out value);
			DecimalParse.ParseFloat32(own, out single);
		}
		else
		{
			// The first 64 bits, the lowest of them set too when a later one is: rounding sees the same
			int digitBits = resolution.BigRadix == 16 ? 4 : resolution.BigRadix == 8 ? 3 : 1;
			uint64 bits = 0;
			int dropped = 0;
			bool rest = false;
			for (let c in own.RawChars)
			{
				if (c == '_')
					continue;
				uint32 digit = Hex.DigitValue(c);
				for (int bit = digitBits - 1; bit >= 0; bit--)
				{
					uint64 set = (digit >> bit) & 1;
					if ((bits >> 63) == 0)
						bits = (bits << 1) | set;
					else
					{
						dropped++;
						rest |= set != 0;
					}
				}
			}
			if (rest)
				bits |= 1;
			value = (double)bits;
			single = (float)bits;
			// (2^1024 is beyond both already)
			for (int left = Math.Min(dropped, 1100); left > 0; left -= 60)
			{
				uint64 power = 1UL << Math.Min(left, 60);
				value *= (double)power;
				single *= (float)power;
			}
		}
		if (resolution.BigNegative)
		{
			value = -value;
			single = -single;
		}
	}

	/// The one copy every equal long key text of the document has, and its hash.
	StringView OneCopy(uint32 id, StringView text, out uint32 hash)
	{
		if (mLongKeys == null)
		{
			mLongKeys = new .();
			mLongTexts = new .();
		}
		if (mLongKeys.TryGetValue(id, let known) && known.IsFor(text))
		{
			hash = known.mHash;
			return known.mText;
		}
		hash = ByteHash.Hash(text, mKeySeed);
		LongText entry;
		entry.mText = text;
		entry.mHash = hash;
		if (mLongTexts.TryAdd(entry, let addedText, let copy))
			*copy = text.Ptr;
		KeyText kept;
		kept.mSource = text.Ptr;
		kept.mSourceLength = text.Length;
		kept.mText = .(*copy, text.Length);
		kept.mHash = hash;
		mLongKeys[id] = kept;
		return kept.mText;
	}

	/// The key `id` (a scalar, a collection or an alias) as a value.
	YamlKeyValue KeyValue(uint32 id)
	{
		uint32 target = Follow(id);
		ref YamlNodeRecord record = ref mNodes[target];
		YamlKeyValue key = default;
		if (record.mKind != .Scalar)
		{
			key.mKind = .Node;
			key.mBits = target;
			return Hashed(key, target);
		}
		YamlResolution resolution = Resolution(target);
		switch (resolution.mType)
		{
		case .Null:
			key.mKind = .Null;
		case .Bool:
			key.mKind = .Bool;
			key.mBits = resolution.mBits;
		case .Int:
			switch (resolution.mIntKind)
			{
			case .Int64:
				key.mKind = .Int;
				key.mBits = resolution.mBits;
			case .UInt64:
				key.mKind = .UInt;
				key.mBits = resolution.mBits;
			case .Big:
				key.mKind = .BigInt;
				if (!TryBigDigits(target, resolution, out key.mText))
				{
					// Too long to convert (an error of the read, Attach): equal as it is written
					key.mKind = .LongInt;
					key.mText = record.Text;
				}
			}
		case .Float:
			key.mKind = .Float;
			double value = FloatBits.FromBits(resolution.mBits);
			// Equal values are equal keys: -0.0 is 0.0, and every NaN is .nan
			if (value == 0)
				value = 0;
			key.mBits = value.IsNaN ? 0x7FF8000000000000UL : FloatBits.ToBits(value);
		case .String:
			StringView tag = record.mTag != 0 ? mNames[record.mTag] : default;
			if (tag.IsEmpty || tag == "!" || tag == "tag:yaml.org,2002:str")
				key.mKind = .String;
			else
			{
				key.mKind = .Tagged;
				key.mBits = record.mTag;
			}
			key.mText = record.Text;
		default:
			key.mKind = .Tagged;
			key.mBits = record.mTag;
			key.mText = record.Text;
		}
		return Hashed(key, target);
	}

	/// `key` (of node `target`) with its hash, and a long text as its one copy.
	[Inline]
	YamlKeyValue Hashed(YamlKeyValue value, uint32 target)
	{
		var key = value;
		uint64 seed = mKeySeed ^ key.mBits ^ ((uint64)key.mKind << 56);
		if (key.mText.IsEmpty)
			key.mHash = (uint32)(ByteHash.SplitMix(seed) >> 32);
		else if (key.mText.Length <= cLongKey)
			key.mHash = ByteHash.Hash(key.mText, seed);
		else
		{
			key.mText = OneCopy(target, key.mText, let textHash);
			key.mHash = (uint32)(ByteHash.SplitMix(seed ^ textHash) >> 32);
			key.mOneCopy = true;
		}
		return key;
	}
}
