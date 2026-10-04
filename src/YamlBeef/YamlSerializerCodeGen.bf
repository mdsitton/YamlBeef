using System;
using System.Collections;
using System.Reflection;
using FormatCore.Mapping;
using internal FormatCore;

namespace YamlBeef;

/// [YamlObject]'s part in FormatCore's planning: the levels, the Yaml* field attributes, one place for
/// key names.
public struct YamlMapping : IMappingFormat
{
	public static StringView Prefix => "[YamlObject]";
	public static StringView ConverterAttributeName => "[YamlConverter]";
	public static StringView UseConverterAttributeName => "[YamlUseConverter]";
	public static StringView SupportedTypes => "bool, integers, float, double, String, enums, [YamlObject] types, T? of value types, Lists and Dictionaries (String, integer or enum keys) of any of these";

	[Comptime]
	public static bool IsObjectLevel(Type type) => type.HasCustomAttribute<YamlObjectAttribute>();

	[Comptime]
	public static bool IsObject(Type type) => IsObjectLevel(type) || (!type.IsInterface && type.ImplementsInterface(typeof(IYamlSerializable)));

	[Comptime]
	public static bool IsPolymorphic(Type type) => false;

	[Comptime]
	public static void ReadLevel(Type level, ref LevelOptions options)
	{
		if (level.GetCustomAttribute<YamlObjectAttribute>() case .Ok(let attribute))
			options.mNaming = attribute.Naming;
	}

	[Comptime]
	public static bool IsIgnored(FieldInfo field) => field.HasCustomAttribute<YamlIgnoreAttribute>();

	[Comptime]
	public static void ReadField(FieldInfo field, MemberPlan member)
	{
		if (field.GetCustomAttribute<YamlNameAttribute>() case .Ok(let named))
			member.mName.Set(named.mName);
		for (let alias in field.GetCustomAttributes<YamlAliasAttribute>())
			member.mAliases.Add(new .(alias.mName));
		member.mRequired = field.HasCustomAttribute<YamlRequiredAttribute>();
		if (field.GetCustomAttribute<YamlUseConverterAttribute>() case .Ok(let use))
			member.mUseConverter = use.mConverter;
	}

	[Comptime]
	public static int FormatScalar(Type type) => -1;

	[Comptime]
	public static Type ConverterTarget(TypeDeclaration declaration)
	{
		if (declaration.GetCustomAttribute<YamlConverterAttribute>() case .Ok(let registration))
			return registration.mTarget;
		return null;
	}

	[Comptime]
	public static void AssignRole(MemberPlan member, TypePlan plan, ClaimSet claims)
	{
		let path = member.AppendPath(.. scope .());
		claims.mHint.Set("keys come from [YamlName], [YamlAlias] or the field's name through the Naming");
		claims.Add<YamlMapping>(0, member.mName, path);
		for (let alias in member.mAliases)
			claims.Add<YamlMapping>(0, alias, path);
	}

	[Comptime]
	public static bool Allows(MemberPlan member, ValueSpec spec, String why)
	{
		if (spec.mKind == .Nullable && !spec.mItem.mType.IsValueType)
		{
			why.Append("Nullable needs a value type");
			return false;
		}
		if (spec.mItem != null)
			return Allows(member, spec.mItem, why);
		return true;
	}

	public static bool Overlaps(int placeA, StringView nameA, int placeB, StringView nameB) => placeA == placeB && nameA == nameB;
}

/// The compile-time half of [YamlObject]: signatures in ApplyToType, bodies in the mixin stage
/// (FormatCore.Mapping.MappingDriver), from FormatCore's Planner.
public static class YamlSerializerCodeGen
{
	const String cEntry = "YamlGen_";

	[Comptime]
	public static void Emit(Type type, YamlObjectAttribute attribute)
	{
		bool baseIsLevel = MappingDriver.BaseIsLevel<YamlMapping>(type);
		let modifier = scope String();
		let mutating = scope String();
		MappingDriver.Modifiers(type, baseIsLevel, modifier, mutating);
		if (!baseIsLevel)
			Compiler.EmitAddInterface(type, typeof(IYamlSerializable));
		// The unspecialized pass of a generic type: stubs (its specializations get real bodies)
		bool open = MappingDriver.IsOpenType(type);
		if (!open)
			MappingDriver.EmitEntry(type, cEntry, "YamlBeef.YamlSerializerCodeGen.Body", baseIsLevel);
		let code = scope String();
		code.AppendF("public {}Result<void, YamlBeef.YamlParseError> YamlRead(YamlBeef.YamlNode _node, System.ITypedAllocator _alloc = null){}\n{{\n", modifier, mutating);
		if (open)
			code.Append("\treturn .Ok;\n");
		else
			MappingDriver.AppendBody(code, "\t", cEntry, 0);
		code.AppendF("}}\npublic {}void YamlWrite(YamlBeef.YamlWriter _writer)\n{{\n", modifier);
		if (!open)
			MappingDriver.AppendBody(code, "\t", cEntry, 1);
		code.Append("}\n");
		Compiler.EmitTypeBody(type, code);
	}

	/// @brief The body of one generated member of `type`, mixed in when it is compiled.
	/// @param type The [YamlObject] type.
	/// @param part 0: YamlRead, 1: YamlWrite.
	/// @param args Unused.
	/// @return The code.
	[Comptime]
	public static String Body(Type type, int part, String args)
	{
		let plan = Planner<YamlMapping>.Plan(type);
		defer delete plan;
		let e = scope CodeWriter();
		e.mOwner.Set(plan.mOwnerName);
		e.mWrapMember.Set("YamlBeef.YamlBind.AtMember({0}, {1})");
		e.mWrapIndex.Set("YamlBeef.YamlBind.AtIndex({0}, {1})");
		if (plan.mOpen)
		{
			if (part == 0)
				e.mCode.Append("return .Ok;\n");
			return new String(e.mCode);
		}
		YamlObjectAttribute options = default;
		if (type.GetCustomAttribute<YamlObjectAttribute>() case .Ok(let attribute))
			options = attribute;
		if (part == 0)
			EmitRead(e, plan, options);
		else
			EmitWrite(e, plan, options);
		return new String(e.mCode);
	}

	// Reading

	/// One pass over the mapping's entries, each key switched to its field.
	[Comptime]
	static void EmitRead(CodeWriter e, TypePlan plan, YamlObjectAttribute options)
	{
		let code = e.mCode;
		code.Append("\tYamlBeef.YamlNode _map = default;\n\tswitch (YamlBeef.YamlBind.Mapping(_node))\n\t{\n\tcase .Ok(let _m): _map = _m;\n\tcase .Err(let _me): return .Err(_me);\n\t}\n");
		for (int i < plan.mMembers.Count)
		{
			if (plan.mMembers[i].mRequired)
				code.AppendF("\tbool _seen{} = false;\n", i);
		}
		// The entries with merge keys applied
		code.Append("\tYamlBeef.YamlMergedEntries _entries = default;\n\tswitch (YamlBeef.YamlBind.Entries(_map))\n\t{\n\tcase .Ok(let _es): _entries = _es;\n\tcase .Err(let _ee): return .Err(_ee);\n\t}\n\tdefer _entries.Dispose();\n");
		code.Append("\tfor (let _entry in _entries)\n\t{\n\t\tSystem.StringView _key = default;\n\t\tswitch (YamlBeef.YamlBind.KeyText(_entry.Key))\n\t\t{\n\t\tcase .Ok(let _k): _key = _k;\n\t\tcase .Err(let _ke): return .Err(_ke);\n\t\t}\n\t\tlet _value = _entry.Value;\n");
		// The field: by the key's length first, then the names of that length
		let names = scope List<(String name, int member)>();
		defer { for (let n in names) delete n.name; }
		for (int i < plan.mMembers.Count)
		{
			names.Add((new String(plan.mMembers[i].mName), i));
			for (let alias in plan.mMembers[i].mAliases)
				names.Add((new String(alias), i));
		}
		names.Sort(scope (a, b) => a.name.Length <=> b.name.Length);
		code.Append("\t\tint _field = -1;\n\t\tswitch (_key.Length)\n\t\t{\n");
		for (int i = 0; i < names.Count;)
		{
			int length = names[i].name.Length;
			code.AppendF("\t\tcase {}:\n\t\t\t", length);
			bool first = true;
			for (; i < names.Count && names[i].name.Length == length; i++)
			{
				code.AppendF("{}if (_key == {})\n\t\t\t\t_field = {};\n\t\t\t", first ? "" : "else ", Literal.Append(.. scope .(), names[i].name), names[i].member);
				first = false;
			}
			code.Append("\n");
		}
		code.Append("\t\tdefault:\n\t\t}\n\t\tswitch (_field)\n\t\t{\n");
		for (int i < plan.mMembers.Count)
		{
			let member = plan.mMembers[i];
			let name = Literal.Append(.. scope .(), member.mName);
			code.AppendF("\t\tcase {}:\n", i);
			if (member.mRequired)
				code.AppendF("\t\t\t_seen{} = true;\n", i);
			e.mField.Set(member.mField.Name);
			e.mNaming = member.mNaming;
			e.PushMember(name);
			let target = scope $"this.{member.mField.Name}";
			EmitReadValue(e, "\t\t\t", member.mSpec, "_value", target, scope $"{target} = {{0}};");
			e.Pop();
		}
		code.Append("\t\tdefault:\n");
		if (options.Strict)
			code.Append("\t\t\treturn .Err(YamlBeef.YamlBind.Unknown(_entry.Key, _key));\n");
		code.Append("\t\t}\n\t}\n");
		for (int i < plan.mMembers.Count)
		{
			let member = plan.mMembers[i];
			if (member.mRequired)
				code.AppendF("\tif (!_seen{})\n\t\treturn .Err(YamlBeef.YamlBind.Missing(_map, {}));\n", i, Literal.Append(.. scope .(), member.mName));
		}
		code.Append("\treturn .Ok;\n");
	}

	/// `Result` of a YamlBind read into `local`, or a return of its error wrapped in the path.
	[Comptime]
	static void EmitResult(CodeWriter e, StringView indent, StringView call, StringView type, StringView local)
	{
		let error = e.Local("er", .. scope .());
		e.mCode.AppendF("{0}{1} {2} = default;\n{0}switch ({3})\n{0}{{\n{0}case .Ok(let _ok): {2} = _ok;\n{0}case .Err(let {4}):\n", indent, type, local, call, error);
		e.Return(scope $"{indent}\t", error);
		e.mCode.AppendF("{}}}\n", indent);
	}

	/// Reads node `node` into `existing` (a field, kept and filled where it can be), or when `existing`
	/// is empty into a new value handed to `assign` (a statement with `{0}`).
	[Comptime]
	static void EmitReadValue(CodeWriter e, StringView indent, ValueSpec spec, StringView node, StringView existing, StringView assign)
	{
		let code = e.mCode;
		let typeName = spec.mType.GetFullName(.. scope .());
		let inner = scope $"{indent}\t";
		code.AppendF("{}{{\n", indent);
		switch (spec.mKind)
		{
		case .Bool:
			let local = e.Local("b", .. scope .());
			EmitResult(e, inner, scope $"YamlBeef.YamlBind.ReadBool({node})", "bool", local);
			e.Assign(inner, assign, local);
		case .Integer:
			let local = e.Local("i", .. scope .());
			if (TypeShapes.IsUInt64(spec.mType))
				EmitResult(e, inner, scope $"YamlBeef.YamlBind.ReadUInt64({node})", "uint64", local);
			else
			{
				let min = scope String();
				let max = scope String();
				IntegerBounds.Range(spec.mType, min, max);
				EmitResult(e, inner, scope $"YamlBeef.YamlBind.ReadInteger({node}, {min}, {max})", "int64", local);
			}
			e.Assign(inner, assign, scope $"({typeName}){local}");
		case .Float:
			let local = e.Local("d", .. scope .());
			EmitResult(e, inner, scope $"YamlBeef.YamlBind.ReadDouble({node})", "double", local);
			e.Assign(inner, assign, scope $"({typeName}){local}");
		case .String:
			let error = e.Local("er", .. scope .());
			if (!existing.IsEmpty)
			{
				code.AppendF("{}if (YamlBeef.YamlBind.ReadString({}, ref {}, _alloc) case .Err(let {}))\n", inner, node, existing, error);
				e.Return(scope $"{inner}\t", error);
			}
			else
			{
				let local = e.Local("s", .. scope .());
				code.AppendF("{0}System.String {1} = null;\n{0}if (YamlBeef.YamlBind.ReadString({2}, ref {1}, _alloc) case .Err(let {3}))\n", inner, local, node, error);
				e.Return(scope $"{inner}\t", error);
				e.Assign(inner, assign, local);
			}
		case .Enum:
			let text = e.Local("t", .. scope .());
			let local = e.Local("e", .. scope .());
			EmitResult(e, inner, scope $"YamlBeef.YamlBind.ReadText({node})", "System.StringView", text);
			code.AppendF("{}{} {} = default;\n", inner, typeName, local);
			let cases = EnumEmit.CaseList(spec.mType, e.mNaming, .. scope .());
			let wrapped = scope String();
			e.Wrap(scope $"YamlBeef.YamlBind.UnknownCase({node}, {text}, {Literal.Append(.. scope .(), cases)})", wrapped);
			EnumEmit.EmitParse(code, inner, spec.mType, e.mNaming, text, local, scope $"{inner}\treturn .Err({wrapped});\n");
			e.Assign(inner, assign, local);
		case .Converter:
			let converterName = spec.mConverter.GetFullName(.. scope .());
			let error = e.Local("er", .. scope .());
			let resolved = e.Local("rn", .. scope .());
			EmitResult(e, inner, scope $"YamlBeef.YamlBind.Resolve({node})", "YamlBeef.YamlNode", resolved);
			if (!existing.IsEmpty)
			{
				code.AppendF("{}if ({}.Read({}, ref {}) case .Err(let {}))\n", inner, converterName, resolved, existing, error);
				e.Return(scope $"{inner}\t", error);
			}
			else
			{
				let local = e.Local("c", .. scope .());
				code.AppendF("{0}{1} {2} = default;\n{0}if ({3}.Read({4}, ref {2}) case .Err(let {5}))\n", inner, typeName, local, converterName, resolved, error);
				e.Return(scope $"{inner}\t", error);
				e.Assign(inner, assign, local);
			}
		case .Nullable:
			code.AppendF("{}if (YamlBeef.YamlBind.IsNull({}))\n", inner, node);
			e.Assign(scope $"{inner}\t", assign, "null");
			code.AppendF("{}else\n", inner);
			EmitReadValue(e, inner, spec.mItem, node, "", assign);
		case .Object:
			EmitReadObject(e, inner, spec, node, existing, assign);
		case .List:
			EmitReadList(e, inner, spec, node, existing, assign);
		case .Dictionary:
			EmitReadDictionary(e, inner, spec, node, existing, assign);
		default:
		}
		code.AppendF("{}}}\n", indent);
	}

	[Comptime]
	static void EmitReadObject(CodeWriter e, StringView indent, ValueSpec spec, StringView node, StringView existing, StringView assign)
	{
		let code = e.mCode;
		let typeName = spec.mType.GetFullName(.. scope .());
		let error = e.Local("er", .. scope .());
		if (spec.mType.IsValueType)
		{
			if (!existing.IsEmpty)
			{
				code.AppendF("{}if ({}.YamlRead({}, _alloc) case .Err(let {}))\n", indent, existing, node, error);
				e.Return(scope $"{indent}\t", error);
			}
			else
			{
				let local = e.Local("o", .. scope .());
				code.AppendF("{0}{1} {2} = default;\n{0}if ({2}.YamlRead({3}, _alloc) case .Err(let {4}))\n", indent, typeName, local, node, error);
				e.Return(scope $"{indent}\t", error);
				e.Assign(indent, assign, local);
			}
			return;
		}
		code.AppendF("{}if (YamlBeef.YamlBind.IsNull({}))\n{}{{\n", indent, node, indent);
		if (!existing.IsEmpty)
			Ownership.EmitDeleteOwned(code, scope $"{indent}\t", spec, existing);
		e.Assign(scope $"{indent}\t", assign, "null");
		code.AppendF("{}}}\n{}else\n{}{{\n", indent, indent, indent);
		let inner = scope $"{indent}\t";
		if (!existing.IsEmpty)
		{
			code.AppendF("{0}if ({1} == null)\n{0}\t{1} = {2};\n{0}if ({1}.YamlRead({3}, _alloc) case .Err(let {4}))\n", inner, existing, Ownership.NewExpr(.. scope .(), typeName), node, error);
			e.Return(scope $"{inner}\t", error);
		}
		else
		{
			// Handed over before it is read, so it is owned even if reading fails
			let local = e.Local("o", .. scope .());
			code.AppendF("{}let {} = {};\n", inner, local, Ownership.NewExpr(.. scope .(), typeName));
			e.Assign(inner, assign, local);
			code.AppendF("{}if ({}.YamlRead({}, _alloc) case .Err(let {}))\n", inner, local, node, error);
			e.Return(scope $"{inner}\t", error);
		}
		code.AppendF("{}}}\n", indent);
	}

	/// The container `existing` emptied (its items deleted) or created, in `local`, and the collection
	/// node in `collection`; or a new one handed to `assign`. A null node sets it to null.
	[Comptime]
	static void EmitContainerStart(CodeWriter e, StringView indent, ValueSpec spec, StringView node, StringView existing, StringView assign, bool mapping,
		StringView local, StringView collection)
	{
		let code = e.mCode;
		let typeName = spec.mType.GetFullName(.. scope .());
		code.AppendF("{}if (YamlBeef.YamlBind.IsNull({}))\n{}{{\n", indent, node, indent);
		if (!existing.IsEmpty)
			Ownership.EmitDeleteOwned(code, scope $"{indent}\t", spec, existing);
		e.Assign(scope $"{indent}\t", assign, "null");
		code.AppendF("{}}}\n{}else\n{}{{\n", indent, indent, indent);
		let inner = scope $"{indent}\t";
		EmitResult(e, inner, scope $"YamlBeef.YamlBind.{mapping ? "Mapping" : "Sequence"}({node})", "YamlBeef.YamlNode", collection);
		if (!existing.IsEmpty)
		{
			code.AppendF("{0}if ({1} == null)\n{0}\t{1} = {2};\n{0}else\n{0}{{\n", inner, existing, Ownership.NewExpr(.. scope .(), typeName));
			Ownership.EmitClearItems(code, scope $"{inner}\t", spec, existing);
			code.AppendF("{0}\t{1}.Clear();\n{0}}}\n{0}let {2} = {1};\n", inner, existing, local);
		}
		else
		{
			code.AppendF("{}let {} = {};\n", inner, local, Ownership.NewExpr(.. scope .(), typeName));
			e.Assign(inner, assign, local);
		}
	}

	[Comptime]
	static void EmitReadList(CodeWriter e, StringView indent, ValueSpec spec, StringView node, StringView existing, StringView assign)
	{
		let code = e.mCode;
		let list = e.Local("l", .. scope .());
		let sequence = e.Local("sq", .. scope .());
		EmitContainerStart(e, indent, spec, node, existing, assign, false, list, sequence);
		let inner = scope $"{indent}\t";
		let index = e.Local("n", .. scope .());
		let item = e.Local("in", .. scope .());
		code.AppendF("{0}int {1} = -1;\n{0}for (let {3} in {2}.Children)\n{0}{{\n{0}\t{1}++;\n", inner, index, sequence, item);
		e.PushIndex(index);
		EmitReadValue(e, scope $"{inner}\t", spec.mItem, item, "", scope $"{list}.Add({{0}});");
		e.Pop();
		code.AppendF("{}}}\n{}}}\n", inner, indent);
	}

	[Comptime]
	static void EmitReadDictionary(CodeWriter e, StringView indent, ValueSpec spec, StringView node, StringView existing, StringView assign)
	{
		let code = e.mCode;
		let map = e.Local("m", .. scope .());
		let mapping = e.Local("mn", .. scope .());
		EmitContainerStart(e, indent, spec, node, existing, assign, true, map, mapping);
		let inner = scope $"{indent}\t";
		let body = scope $"{inner}\t";
		let entry = e.Local("kv", .. scope .());
		let keyText = e.Local("kt", .. scope .());
		let valuePtr = e.Local("vp", .. scope .());
		let valueName = spec.mItem.mType.GetFullName(.. scope .());
		let keyName = spec.mKeyType.GetFullName(.. scope .());
		// The entries with merge keys applied
		let entries = e.Local("es", .. scope .());
		EmitResult(e, inner, scope $"YamlBeef.YamlBind.Entries({mapping})", "YamlBeef.YamlMergedEntries", entries);
		code.AppendF("{0}defer {1}.Dispose();\n{0}for (let {2} in {1})\n{0}{{\n", inner, entries, entry);
		EmitResult(e, body, scope $"YamlBeef.YamlBind.KeyText({entry}.Key)", "System.StringView", keyText);
		code.AppendF("{}{}* {} = null;\n", body, valueName, valuePtr);
		let added = e.Local("ap", .. scope .());
		e.PushMember(keyText);
		if (spec.mKeyKind == .String)
		{
			let addedKey = e.Local("kp", .. scope .());
			code.AppendF("{0}if ({1}.TryAddAlt({2}, let {3}, let {4}))\n{0}{{\n{0}\t*{3} = {5};\n{0}\t{6} = {4};\n{0}}}\n{0}else\n{0}{{\n{0}\t{6} = {4};\n",
				body, map, keyText, addedKey, added, Ownership.NewExpr(.. scope .(), "System.String", keyText), valuePtr);
		}
		else
		{
			let key = e.Local("k", .. scope .());
			if (spec.mKeyKind == .Integer)
			{
				let number = e.Local("i", .. scope .());
				if (TypeShapes.IsUInt64(spec.mKeyType))
					EmitResult(e, body, scope $"YamlBeef.YamlBind.ParseKeyUInt64({entry}.Key, {keyText})", "uint64", number);
				else
				{
					let min = scope String();
					let max = scope String();
					IntegerBounds.Range(spec.mKeyType, min, max);
					EmitResult(e, body, scope $"YamlBeef.YamlBind.ParseKeyInteger({entry}.Key, {keyText}, {min}, {max})", "int64", number);
				}
				code.AppendF("{}{} {} = ({}){};\n", body, keyName, key, keyName, number);
			}
			else
			{
				code.AppendF("{}{} {} = default;\n", body, keyName, key);
				let cases = EnumEmit.CaseList(spec.mKeyType, e.mNaming, .. scope .());
				let fail = scope String();
				let wrapped = scope String();
				e.Wrap(scope $"YamlBeef.YamlBind.UnknownCase({entry}.Key, {keyText}, {Literal.Append(.. scope .(), cases)})", wrapped);
				fail.AppendF("{}\treturn .Err({});\n", body, wrapped);
				EnumEmit.EmitParse(code, body, spec.mKeyType, e.mNaming, keyText, key, fail);
			}
			code.AppendF("{0}if ({1}.TryAdd({2}, ?, let {3}))\n{0}\t{4} = {3};\n{0}else\n{0}{{\n{0}\t{4} = {3};\n", body, map, key, added, valuePtr);
		}
		// A repeated key: read over the earlier value
		if (spec.mItem.NeedsDelete)
		{
			code.AppendF("{}\tif (_alloc == null && *{} != null)\n{}\t{{\n", body, valuePtr, body);
			Ownership.EmitDelete(code, scope $"{body}\t\t", spec.mItem, scope $"(*{valuePtr})");
			code.AppendF("{}\t}}\n", body);
		}
		code.AppendF("{0}}}\n{0}*{1} = default;\n", body, valuePtr);
		EmitReadValue(e, body, spec.mItem, scope $"{entry}.Value", "", scope $"*{valuePtr} = {{0}};");
		e.Pop();
		code.AppendF("{}}}\n{}}}\n", inner, indent);
	}

	// Writing

	[Comptime]
	static void EmitWrite(CodeWriter e, TypePlan plan, YamlObjectAttribute options)
	{
		let code = e.mCode;
		code.Append("\t_writer.StartMapping();\n");
		for (let member in plan.mMembers)
		{
			let name = Literal.Append(.. scope .(), member.mName);
			e.mNaming = member.mNaming;
			let value = scope $"this.{member.mField.Name}";
			StringView indent = "\t";
			bool omit = options.OmitNulls && member.mSpec.CanBeNull;
			if (omit)
			{
				let test = scope String();
				if (member.mSpec.mKind == .Nullable)
					test.AppendF("{}.HasValue", value);
				else
					test.AppendF("{} != null", value);
				code.AppendF("\tif ({})\n\t{{\n", test);
				indent = "\t\t";
			}
			code.AppendF("{}_writer.Scalar({}, .Auto);\n", indent, name);
			EmitWriteValue(e, indent, member.mSpec, value);
			if (omit)
				code.Append("\t}\n");
		}
		code.Append("\t_writer.EndMapping();\n");
	}

	[Comptime]
	static void EmitWriteValue(CodeWriter e, StringView indent, ValueSpec spec, StringView value)
	{
		let code = e.mCode;
		let inner = scope $"{indent}\t";
		switch (spec.mKind)
		{
		case .Bool:
			code.AppendF("{}_writer.Scalar({} ? \"true\" : \"false\", .Plain);\n", indent, value);
		case .Integer:
			if (TypeShapes.IsUInt64(spec.mType))
				code.AppendF("{}YamlBeef.YamlBind.WriteUInt64(_writer, (uint64){});\n", indent, value);
			else
				code.AppendF("{}YamlBeef.YamlBind.WriteInteger(_writer, (int64){});\n", indent, value);
		case .Float:
			if (spec.mType == typeof(float))
				code.AppendF("{}YamlBeef.YamlBind.WriteFloat(_writer, {});\n", indent, value);
			else
				code.AppendF("{}YamlBeef.YamlBind.WriteDouble(_writer, (double){});\n", indent, value);
		case .String:
			code.AppendF("{}YamlBeef.YamlBind.WriteString(_writer, {});\n", indent, value);
		case .Enum:
			EnumEmit.EmitFormat(code, indent, spec.mType, e.mNaming, value, "_writer.Scalar({0}, .Auto);", scope $"{inner}YamlBeef.YamlBind.WriteInteger(_writer, (int64){value});\n");
		case .Converter:
			code.AppendF("{}{}.Write({}, _writer);\n", indent, spec.mConverter.GetFullName(.. scope .()), value);
		case .Nullable:
			let local = e.Local("nv", .. scope .());
			code.AppendF("{0}if ({1}.HasValue)\n{0}{{\n{0}\tlet {2} = {1}.Value;\n", indent, value, local);
			EmitWriteValue(e, inner, spec.mItem, local);
			code.AppendF("{0}}}\n{0}else\n{0}\tYamlBeef.YamlBind.WriteNull(_writer);\n", indent);
		case .Object:
			if (spec.mType.IsValueType)
				code.AppendF("{}{}.YamlWrite(_writer);\n", indent, value);
			else
				code.AppendF("{0}if ({1} == null)\n{0}\tYamlBeef.YamlBind.WriteNull(_writer);\n{0}else\n{0}\t{1}.YamlWrite(_writer);\n", indent, value);
		case .List:
			let item = e.Local("e", .. scope .());
			code.AppendF("{0}if ({1} == null)\n{0}\tYamlBeef.YamlBind.WriteNull(_writer);\n{0}else\n{0}{{\n{0}\t_writer.StartSequence();\n{0}\tfor (let {2} in {1})\n{0}\t{{\n", indent, value, item);
			EmitWriteValue(e, scope $"{inner}\t", spec.mItem, item);
			code.AppendF("{0}\t}}\n{0}\t_writer.EndSequence();\n{0}}}\n", indent);
		case .Dictionary:
			let entry = e.Local("kv", .. scope .());
			let body = scope $"{inner}\t";
			code.AppendF("{0}if ({1} == null)\n{0}\tYamlBeef.YamlBind.WriteNull(_writer);\n{0}else\n{0}{{\n{0}\t_writer.StartMapping();\n{0}\tfor (let {2} in {1})\n{0}\t{{\n", indent, value, entry);
			switch (spec.mKeyKind)
			{
			case .String:
				code.AppendF("{0}if ({1}.key == null)\n{0}\tcontinue;\n{0}_writer.Scalar({1}.key, .Auto);\n", body, entry);
			case .Integer:
				code.AppendF("{0}_writer.Scalar(scope System.String()..Append({1}.key), .Plain);\n", body, entry);
			default:
				EnumEmit.EmitFormat(code, body, spec.mKeyType, e.mNaming, scope $"{entry}.key", "_writer.Scalar({0}, .Auto);", scope $"{body}\tcontinue;\n");
			}
			EmitWriteValue(e, body, spec.mItem, scope $"{entry}.value");
			code.AppendF("{0}\t}}\n{0}\t_writer.EndMapping();\n{0}}}\n", indent);
		default:
		}
	}
}
