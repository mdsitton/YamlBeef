using System;
using System.Collections;
using System.Reflection;
using FormatCore.Mapping;
using internal FormatCore;
using internal FormatCore.Mapping;

namespace YamlBeef;

/// [YamlObject]'s part in FormatCore's planning: the levels, the Yaml* field attributes, one place for
/// key names.
public struct YamlMapping : IMappingFormat
{
	public static StringView Prefix => "[YamlObject]";
	public static StringView ConverterAttributeName => "[YamlConverter]";
	public static StringView UseConverterAttributeName => "[YamlUseConverter]";
	public static StringView SupportedTypes => "bool, integers, float, double, String, enums, YamlTimestamp, YamlBinary, [YamlObject] types, T? of value types, Lists and Dictionaries (String, integer or enum keys) of any of these";

	[Comptime]
	public static bool IsObjectLevel(Type type) => type.HasCustomAttribute<YamlObjectAttribute>();

	[Comptime]
	public static bool IsObject(Type type) => IsObjectLevel(type) || (!type.IsInterface && type.ImplementsInterface(typeof(IYamlSerializable)));

	[Comptime]
	public static bool IsPolymorphic(Type type) => YamlSerializerCodeGen.DiscriminatorOf(type) != null;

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
	public static int FormatScalar(Type type) => type == typeof(YamlTimestamp) ? 0 : (type == typeof(YamlBinary) ? 1 : -1);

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
	/// The generated method of a struct that deletes what it holds (ValueSpec.mRelease).
	const String cRelease = "YamlRelease";

	/// Code being written (FormatCore's CodeWriter): an error stays in the document (YamlBind.Keep), gets
	/// the path to its value there, and leaves the reading loop to the method's one return.
	class Emitter : CodeWriter
	{
		public this()
		{
			mWrapMember.Set("YamlBeef.YamlBind.InMember({0}, {1})");
			mWrapIndex.Set("YamlBeef.YamlBind.InIndex({0}, {1})");
		}

		/// `{ _failed = <document, the path added to its error>; break _Reading; }`. `failed` is an expression
		/// for the document, which holds the error. The method calls itself for nested objects, and in Debug
		/// every error value or `Result` written into it is a part of its stack frame.
		public void Exit(StringView failed, String code)
		{
			code.AppendF("{{ _failed = {}; break _Reading; }}", Wrap(failed, .. scope .()));
		}

		/// Exit on a line of its own.
		public new void Return(StringView indent, StringView failed)
		{
			mCode.AppendF("{}{}\n", indent, Exit(failed, .. scope .()));
		}

		/// `if (!YamlBeef.YamlBind.<call>)`, leaving with the error the call kept.
		public void Check(StringView indent, StringView call)
		{
			mCode.AppendF("{}if (!YamlBeef.YamlBind.{})\n", indent, call);
			Return(scope $"{indent}\t", "_doc");
		}

		/// `if (YamlBeef.YamlBind.Failed(_doc, <call>))`, leaving with its error.
		public void CheckResult(StringView indent, StringView call)
		{
			mCode.AppendF("{}if (YamlBeef.YamlBind.Failed(_doc, {}))\n", indent, call);
			Return(scope $"{indent}\t", "_doc");
		}

		/// Leaves with `error`, an expression for a YamlParseError.
		public void Raise(StringView indent, StringView error)
		{
			Return(indent, scope $"YamlBeef.YamlBind.Keep(_doc, {error})");
		}
	}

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
		if (type.IsValueType)
		{
			// A struct has no destructor: what a read made in it is deleted by this, which reads call for the
			// items and values they replace, and the owner of a struct (or of a List of them) calls
			code.AppendF("public void {}()\n{{\n", cRelease);
			if (!open)
				MappingDriver.AppendBody(code, "\t", cEntry, 2);
			code.Append("}\n");
		}
		Compiler.EmitTypeBody(type, code);
	}

	/// @brief The body of one generated member of `type`, mixed in when it is compiled.
	/// @param type The [YamlObject] type.
	/// @param part 0: YamlRead, 1: YamlWrite, 2: YamlRelease (structs).
	/// @param args Unused.
	/// @return The code.
	[Comptime]
	public static String Body(Type type, int part, String args)
	{
		let plan = Planner<YamlMapping>.Plan(type);
		defer delete plan;
		let e = scope Emitter();
		e.mOwner.Set(plan.mOwnerName);
		if (plan.mOpen)
		{
			if (part == 0)
				e.mCode.Append("return .Ok;\n");
			return new String(e.mCode);
		}
		YamlObjectAttribute options = default;
		if (type.GetCustomAttribute<YamlObjectAttribute>() case .Ok(let attribute))
			options = attribute;
		for (let member in plan.mMembers)
			SetReleases(member.mSpec);
		switch (part)
		{
		case 0: EmitRead(e, plan, options);
		case 1: EmitWrite(e, plan, options);
		default: EmitRelease(e, plan);
		}
		return new String(e.mCode);
	}

	/// Notes the release method of each struct in `spec` that holds something.
	[Comptime]
	static void SetReleases(ValueSpec spec)
	{
		if (spec.mKind == .Object && spec.mType.IsValueType && Owns(spec.mType, false))
			spec.mRelease = new .(cRelease);
		if (spec.mItem != null)
			SetReleases(spec.mItem);
	}

	/// Whether a value of `type` holds what a read creates, to delete when it is replaced: a class, a String
	/// or a container, or a [YamlObject] struct (or `T?` of one) with a field that does (not one a
	/// converter reads).
	[Comptime]
	static bool Owns(Type type, bool converted)
	{
		if (!type.IsValueType)
			return true;
		let value = TypeShapes.NullableValue(type);
		if (value != null)
			return Owns(value, converted);
		if (converted || !type.HasCustomAttribute<YamlObjectAttribute>() || HasRegisteredConverter(type))
			return false;
		for (let field in type.GetFields())
		{
			if (field.DeclaringType != type || field.IsStatic || field.IsConst || !field.IsPublic || field.HasCustomAttribute<YamlIgnoreAttribute>())
				continue;
			if (Owns(field.FieldType, field.HasCustomAttribute<YamlUseConverterAttribute>()))
				return true;
		}
		return false;
	}

	/// Whether a converter the user's project can see is registered for `type` (two of them stop the build
	/// where the type is planned).
	[Comptime]
	static bool HasRegisteredConverter(Type type)
	{
		for (let declaration in Type.TypeDeclarations)
		{
			if (Registry.IsVisible(declaration) && YamlMapping.ConverterTarget(declaration) == type)
				return true;
		}
		return false;
	}

	/// A struct's YamlRelease: deletes what its fields hold.
	[Comptime]
	static void EmitRelease(Emitter e, TypePlan plan)
	{
		let code = scope String();
		for (let member in plan.mMembers)
			Ownership.EmitDeleteOwned(code, "\t", member.mSpec, scope $"this.{member.mField.Name}");
		// (_alloc is what the emitters test; there is no allocator to leave it to)
		if (!code.IsEmpty)
			e.mCode..Append("\tSystem.ITypedAllocator _alloc = null;\n")..Append(code);
	}

	// Polymorphism

	/// The Discriminator of a class (its own or the nearest base's), or null.
	[Comptime]
	public static String DiscriminatorOf(Type type)
	{
		for (Type level = type; level != null && !level.IsValueType; level = level.BaseType)
		{
			if (level.GetCustomAttribute<YamlObjectAttribute>() case .Ok(let attribute) && attribute.Discriminator != null)
				return attribute.Discriminator;
		}
		return null;
	}

	/// A [YamlObject] class's name for the discriminator: its TypeName, or its name through its Naming.
	[Comptime]
	static void TypeNameOf(Type type, String name)
	{
		if (type.GetCustomAttribute<YamlObjectAttribute>() case .Ok(let attribute))
		{
			if (attribute.TypeName != null)
				name.Append(attribute.TypeName);
			else
				Naming.Apply(type.GetName(.. scope .()), attribute.Naming, name);
		}
		else
			name.Append(type.GetName(.. scope .()));
	}

	/// The classes a field of class `type` can hold: `type` unless abstract, and every concrete
	/// [YamlObject] class deriving from it that the user's project can see (the mixin stage only).
	[Comptime]
	static void SubTypes(Type type, List<Type> types)
	{
		if (!type.IsAbstract && type.HasCustomAttribute<YamlObjectAttribute>())
			types.Add(type);
		for (let declaration in Type.TypeDeclarations)
		{
			if (!Registry.IsVisible(declaration) || !declaration.HasCustomAttribute<YamlObjectAttribute>())
				continue;
			let candidate = declaration.ResolvedType;
			if (candidate == null || candidate == type || candidate.IsValueType || candidate.IsInterface || candidate.IsAbstract || candidate.IsGenericParam)
				continue;
			if (candidate.IsSubtypeOf(type))
				types.Add(candidate);
		}
	}

	/// Reads the mapping `node` (resolved) as the class its discriminator names, handed to `assign`.
	[Comptime]
	static void EmitDispatch(Emitter e, StringView indent, ValueSpec spec, StringView node, StringView assign)
	{
		let code = e.mCode;
		let baseType = spec.mType;
		let baseName = baseType.GetFullName(.. scope .());
		let discriminator = DiscriminatorOf(baseType);
		bool tags = discriminator == "!";
		let types = scope List<Type>();
		SubTypes(baseType, types);
		if (types.IsEmpty)
			MappingError.Fail(YamlMapping.Prefix, e.mOwner, e.mField, scope $"found no concrete [YamlObject] class for {baseName}: mark its subclasses [YamlObject]");
		let names = scope List<String>();
		defer { ClearAndDeleteItems!(names); }
		for (let type in types)
		{
			let name = TypeNameOf(type, .. new .());
			for (let other in names)
			{
				if (other == name)
					MappingError.Fail(YamlMapping.Prefix, e.mOwner, e.mField, scope $"two classes {baseName} can hold have the type name \"{name}\"; give one another TypeName");
			}
			names.Add(name);
		}
		// The names for messages, sorted (the order the declarations come in can vary)
		let sorted = scope List<StringView>();
		for (let name in names)
			sorted.Add(name);
		sorted.Sort(scope (a, b) => a.CompareTo(b));
		let expected = scope String();
		for (let name in sorted)
		{
			if (!expected.IsEmpty)
				expected.Append(", ");
			if (tags)
				expected.Append('!');
			expected.Append(name);
		}
		let typeName = e.Local("tn", .. scope .());
		code.AppendF("{}System.StringView {};\n", indent, typeName);
		e.Check(indent, scope $"GetTypeName({node}, {Literal.Append(.. scope .(), discriminator)}, out {typeName})");
		for (int i < types.Count)
		{
			// No name: the base class itself, when it can be created
			let test = types[i] == baseType ? scope $"{typeName}.IsEmpty || {typeName} == {Literal.Append(.. scope .(), names[i])}" : scope $"{typeName} == {Literal.Append(.. scope .(), names[i])}";
			code.AppendF("{}{}if ({})\n{}{{\n", indent, i > 0 ? "else " : "", test, indent);
			let inner = scope $"{indent}\t";
			let local = e.Local("po", .. scope .());
			code.AppendF("{}let {} = {};\n", inner, local, Ownership.NewExpr(.. scope .(), types[i].GetFullName(.. scope .())));
			e.Assign(inner, assign, local);
			e.CheckResult(inner, scope $"{local}.YamlRead({node}, _alloc)");
			code.AppendF("{}}}\n", indent);
		}
		code.AppendF("{}else\n", indent);
		e.Raise(scope $"{indent}\t", scope $"YamlBeef.YamlBind.UnknownType({node}, {Literal.Append(.. scope .(), discriminator)}, {typeName}, {Literal.Append(.. scope .(), expected)})");
	}

	// Reading

	/// One pass over the mapping's entries, each key switched to its field.
	[Comptime]
	static void EmitRead(Emitter e, TypePlan plan, YamlObjectAttribute options)
	{
		let code = e.mCode;
		code.Append("\tlet _doc = YamlBeef.YamlBind.DocumentOf(_node);\n\tYamlBeef.YamlNode _map;\n\tif (!YamlBeef.YamlBind.BeginObject(_node, out _map))\n\t\treturn YamlBeef.YamlBind.Fail(_doc);\n");
		// One way out: an error sets _failed (to the document, which holds it) and leaves the loop, which runs
		// once
		code.Append("\tYamlBeef.YamlDocument _failed = null;\n\tYamlBeef.YamlMergedEntries _entries = default;\n\t_Reading: while (true)\n\t{\n");
		// A class named by a discriminator: its key's value, or the mapping's tag, must name it
		let discriminator = plan.mType.IsValueType ? null : DiscriminatorOf(plan.mType);
		let ownName = scope String();
		if (discriminator != null)
		{
			TypeNameOf(plan.mType, ownName);
			if (discriminator == "!")
				e.CheckResult("\t", scope $"YamlBeef.YamlBind.CheckTag(_map, {Literal.Append(.. scope .(), ownName)})");
		}
		for (int i < plan.mMembers.Count)
		{
			if (plan.mMembers[i].mRequired)
				code.AppendF("\tbool _seen{} = false;\n", i);
		}
		// The entries with merge keys applied
		e.Check("\t", "GetEntries(_map, out _entries)");
		code.Append("\tfor (let _entry in _entries)\n\t{\n\t\tSystem.StringView _key;\n");
		e.Check("\t\t", "GetKeyText(_entry.Key, out _key)");
		code.Append("\t\tlet _value = _entry.Value;\n");
		// The field: by the key's length first, then the names of that length
		let names = scope List<(String name, int member)>();
		defer { for (let n in names) delete n.name; }
		for (int i < plan.mMembers.Count)
		{
			names.Add((new String(plan.mMembers[i].mName), i));
			for (let alias in plan.mMembers[i].mAliases)
				names.Add((new String(alias), i));
		}
		bool discriminatorKey = discriminator != null && discriminator != "!";
		if (discriminatorKey)
		{
			for (let name in names)
			{
				if (name.name == discriminator)
					MappingError.Fail(YamlMapping.Prefix, plan.mOwnerName, plan.mMembers[name.member].mField.Name, scope $"the key `{discriminator}` is the Discriminator, which names the mapping's type");
			}
			names.Add((new String(discriminator), -2));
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
		if (discriminatorKey)
		{
			let key = Literal.Append(.. scope .(), discriminator);
			code.Append("\t\tcase -2:\n");
			e.PushMember(key);
			e.CheckResult("\t\t\t", scope $"YamlBeef.YamlBind.CheckTypeName(_value, {key}, {Literal.Append(.. scope .(), ownName)})");
			e.Pop();
		}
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
			e.Raise("\t\t\t", "YamlBeef.YamlBind.Unknown(_entry.Key, _key)");
		code.Append("\t\t}\n\t}\n");
		for (int i < plan.mMembers.Count)
		{
			let member = plan.mMembers[i];
			if (!member.mRequired)
				continue;
			code.AppendF("\tif (!_seen{})\n", i);
			e.Raise("\t\t", scope $"YamlBeef.YamlBind.Missing(_map, {Literal.Append(.. scope .(), member.mName)})");
		}
		code.Append("\tbreak;\n\t}\n\t_entries.Dispose();\n\tYamlBeef.YamlBind.EndObject(_doc);\n\tif (_failed != null)\n\t\treturn YamlBeef.YamlBind.Fail(_failed);\n\treturn .Ok;\n");
	}

	/// Declares `local` and fills it with a YamlBind call that gives its value in `out {0}`.
	[Comptime]
	static void EmitGet(Emitter e, StringView indent, StringView call, StringView type, StringView local)
	{
		e.mCode.AppendF("{}{} {};\n", indent, type, local);
		e.Check(indent, scope String(call)..Replace("{0}", scope $"out {local}"));
	}

	/// Reads node `node` into `existing` (a field, kept and filled where it can be), or when `existing`
	/// is empty into a new value handed to `assign` (a statement with `{0}`).
	[Comptime]
	static void EmitReadValue(Emitter e, StringView indent, ValueSpec spec, StringView node, StringView existing, StringView assign)
	{
		let code = e.mCode;
		let typeName = spec.mType.GetFullName(.. scope .());
		let inner = scope $"{indent}\t";
		code.AppendF("{}{{\n", indent);
		switch (spec.mKind)
		{
		case .Bool:
			let local = e.Local("b", .. scope .());
			EmitGet(e, inner, scope $"GetBool({node}, {{0}})", "bool", local);
			e.Assign(inner, assign, local);
		case .Integer:
			let local = e.Local("i", .. scope .());
			if (TypeShapes.IsUInt64(spec.mType))
				EmitGet(e, inner, scope $"GetUInt64({node}, {{0}})", "uint64", local);
			else
			{
				let min = scope String();
				let max = scope String();
				IntegerBounds.Range(spec.mType, min, max);
				EmitGet(e, inner, scope $"GetInteger({node}, {min}, {max}, {{0}})", "int64", local);
			}
			e.Assign(inner, assign, scope $"({typeName}){local}");
		case .Float:
			let local = e.Local("d", .. scope .());
			bool single = spec.mType == typeof(float);
			EmitGet(e, inner, scope $"{single ? "GetFloat" : "GetDouble"}({node}, {{0}})", single ? "float" : "double", local);
			e.Assign(inner, assign, local);
		case .String:
			EmitReadOwned(e, inner, "GetString", "System.String", node, existing, assign);
		case .Enum:
			let text = e.Local("t", .. scope .());
			let local = e.Local("e", .. scope .());
			EmitGet(e, inner, scope $"GetText({node}, {{0}})", "System.StringView", text);
			code.AppendF("{}{} {} = default;\n", inner, typeName, local);
			EmitParseEnum(e, inner, spec.mType, node, text, local);
			e.Assign(inner, assign, local);
		case .Converter:
			let converterName = spec.mConverter.GetFullName(.. scope .());
			let resolved = e.Local("rn", .. scope .());
			EmitGet(e, inner, scope $"GetNode({node}, {{0}})", "YamlBeef.YamlNode", resolved);
			if (!existing.IsEmpty)
				e.CheckResult(inner, scope $"{converterName}.Read({resolved}, ref {existing})");
			else
			{
				let local = e.Local("c", .. scope .());
				code.AppendF("{}{} {} = default;\n", inner, typeName, local);
				e.CheckResult(inner, scope $"{converterName}.Read({resolved}, ref {local})");
				e.Assign(inner, assign, local);
			}
		case .FormatScalar:
			if (spec.mFormatTag == 1)
			{
				// YamlBinary: filled like a String (a container owns its items: FormatCore 0.1.4)
				EmitReadOwned(e, inner, "GetBinary", "YamlBeef.YamlBinary", node, existing, assign);
			}
			else
			{
				let local = e.Local("ts", .. scope .());
				EmitGet(e, inner, scope $"GetTimestamp({node}, {{0}})", "YamlBeef.YamlTimestamp", local);
				e.Assign(inner, assign, local);
			}
		case .Nullable:
			if (!existing.IsEmpty && spec.NeedsDelete)
			{
				// A struct that holds something: its old value goes first (the new one is always another)
				Ownership.EmitDeleteOwned(code, inner, spec, existing);
				e.Assign(inner, assign, "null");
			}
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

	/// Reads a String or YamlBinary with `getter`, which fills or creates it by reference.
	[Comptime]
	static void EmitReadOwned(Emitter e, StringView indent, StringView getter, StringView type, StringView node, StringView existing, StringView assign)
	{
		if (!existing.IsEmpty)
		{
			e.Check(indent, scope $"{getter}({node}, ref {existing}, _alloc)");
			return;
		}
		let local = e.Local("s", .. scope .());
		e.mCode.AppendF("{}{} {} = null;\n", indent, type, local);
		e.Check(indent, scope $"{getter}({node}, ref {local}, _alloc)");
		e.Assign(indent, assign, local);
	}

	/// Sets `local` to the case `text` names, or leaves with the error at `node`.
	[Comptime]
	static void EmitParseEnum(Emitter e, StringView indent, Type type, StringView node, StringView text, StringView local)
	{
		let cases = EnumEmit.CaseList(type, e.mNaming, .. scope .());
		let exit = e.Exit(scope $"YamlBeef.YamlBind.Keep(_doc, YamlBeef.YamlBind.UnknownCase({node}, {text}, {Literal.Append(.. scope .(), cases)}))", .. scope .());
		EnumEmit.EmitParse(e.mCode, indent, type, e.mNaming, text, local, scope $"{indent}\t{exit}\n");
	}

	[Comptime]
	static void EmitReadObject(Emitter e, StringView indent, ValueSpec spec, StringView node, StringView existing, StringView assign)
	{
		let code = e.mCode;
		let typeName = spec.mType.GetFullName(.. scope .());
		if (spec.mType.IsValueType)
		{
			if (!existing.IsEmpty)
				e.CheckResult(indent, scope $"{existing}.YamlRead({node}, _alloc)");
			else
			{
				// (Handed over on an error too, so that what it read has an owner)
				let local = e.Local("o", .. scope .());
				code.AppendF("{0}{1} {2} = .();\n{0}if (YamlBeef.YamlBind.Failed(_doc, {2}.YamlRead({3}, _alloc)))\n{0}{{\n", indent, typeName, local, node);
				e.Assign(scope $"{indent}\t", assign, local);
				e.Return(scope $"{indent}\t", "_doc");
				code.AppendF("{}}}\n", indent);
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
		if (spec.mPolymorphic)
		{
			// The class the mapping names: a new object (an existing one may be of another class)
			let mapping = e.Local("mp", .. scope .());
			EmitGet(e, inner, scope $"GetMapping({node}, {{0}})", "YamlBeef.YamlNode", mapping);
			if (!existing.IsEmpty)
			{
				Ownership.EmitDeleteOwned(code, inner, spec, existing);
				e.Assign(inner, assign, "null");
			}
			EmitDispatch(e, inner, spec, mapping, assign);
		}
		else if (!existing.IsEmpty)
		{
			code.AppendF("{0}if ({1} == null)\n{0}\t{1} = {2};\n", inner, existing, Ownership.NewExpr(.. scope .(), typeName));
			e.CheckResult(inner, scope $"{existing}.YamlRead({node}, _alloc)");
		}
		else
		{
			// Handed over before it is read, so it is owned even if reading fails
			let local = e.Local("o", .. scope .());
			code.AppendF("{}let {} = {};\n", inner, local, Ownership.NewExpr(.. scope .(), typeName));
			e.Assign(inner, assign, local);
			e.CheckResult(inner, scope $"{local}.YamlRead({node}, _alloc)");
		}
		code.AppendF("{}}}\n", indent);
	}

	/// The container `existing` emptied (its items deleted) or created, in `local`, and the collection
	/// node in `collection`; or a new one handed to `assign`. A null node sets it to null.
	[Comptime]
	static void EmitContainerStart(Emitter e, StringView indent, ValueSpec spec, StringView node, StringView existing, StringView assign, bool mapping,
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
		EmitGet(e, inner, scope $"{mapping ? "GetMapping" : "GetSequence"}({node}, {{0}})", "YamlBeef.YamlNode", collection);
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
	static void EmitReadList(Emitter e, StringView indent, ValueSpec spec, StringView node, StringView existing, StringView assign)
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
	static void EmitReadDictionary(Emitter e, StringView indent, ValueSpec spec, StringView node, StringView existing, StringView assign)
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
		EmitGet(e, inner, scope $"GetEntries({mapping}, {{0}})", "YamlBeef.YamlMergedEntries", entries);
		code.AppendF("{0}defer {1}.Dispose();\n{0}for (let {2} in {1})\n{0}{{\n", inner, entries, entry);
		EmitGet(e, body, scope $"GetKeyText({entry}.Key, {{0}})", "System.StringView", keyText);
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
					EmitGet(e, body, scope $"GetKeyUInt64({entry}.Key, {keyText}, {{0}})", "uint64", number);
				else
				{
					let min = scope String();
					let max = scope String();
					IntegerBounds.Range(spec.mKeyType, min, max);
					EmitGet(e, body, scope $"GetKeyInteger({entry}.Key, {keyText}, {min}, {max}, {{0}})", "int64", number);
				}
				code.AppendF("{}{} {} = ({}){};\n", body, keyName, key, keyName, number);
			}
			else
			{
				code.AppendF("{}{} {} = default;\n", body, keyName, key);
				EmitParseEnum(e, body, spec.mKeyType, scope $"{entry}.Key", keyText, key);
			}
			code.AppendF("{0}if ({1}.TryAdd({2}, ?, let {3}))\n{0}\t{4} = {3};\n{0}else\n{0}{{\n{0}\t{4} = {3};\n", body, map, key, added, valuePtr);
		}
		// A repeated key: read over the earlier value
		Ownership.EmitDeleteOwned(code, scope $"{body}\t", spec.mItem, scope $"(*{valuePtr})");
		code.AppendF("{0}}}\n{0}*{1} = default;\n", body, valuePtr);
		EmitReadValue(e, body, spec.mItem, scope $"{entry}.Value", "", scope $"*{valuePtr} = {{0}};");
		e.Pop();
		code.AppendF("{}}}\n{}}}\n", inner, indent);
	}

	// Writing

	[Comptime]
	static void EmitWrite(Emitter e, TypePlan plan, YamlObjectAttribute options)
	{
		let code = e.mCode;
		// A class named by a discriminator: the tag, or the key first
		let discriminator = plan.mType.IsValueType ? null : DiscriminatorOf(plan.mType);
		let ownName = scope String();
		if (discriminator != null)
			TypeNameOf(plan.mType, ownName);
		if (discriminator == "!")
			code.AppendF("\t_writer.StartMapping(.Block, default, {});\n", Literal.Append(.. scope .(), scope $"!{ownName}"));
		else
			code.Append("\t_writer.StartMapping();\n");
		if (discriminator != null && discriminator != "!")
			code.AppendF("\t_writer.Scalar({}, .Auto);\n\t_writer.Scalar({}, .Auto);\n", Literal.Append(.. scope .(), discriminator), Literal.Append(.. scope .(), ownName));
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

	/// The statement for the enum value `value` that is none of its cases.
	[Comptime]
	static void InvalidEnum(Type type, StringView value, String code)
	{
		code.AppendF("YamlBeef.YamlBind.InvalidEnum(_writer, {}, (int64){});", Literal.Append(.. scope .(), type.GetFullName(.. scope .())), value);
	}

	[Comptime]
	static void EmitWriteValue(Emitter e, StringView indent, ValueSpec spec, StringView value)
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
			EnumEmit.EmitFormat(code, indent, spec.mType, e.mNaming, value, "_writer.Scalar({0}, .Auto);", scope $"{inner}{InvalidEnum(spec.mType, value, .. scope .())}\n");
		case .FormatScalar:
			code.AppendF("{}YamlBeef.YamlBind.{}(_writer, {});\n", indent, spec.mFormatTag == 1 ? "WriteBinary" : "WriteTimestamp", value);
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
				EnumEmit.EmitFormat(code, body, spec.mKeyType, e.mNaming, scope $"{entry}.key", "_writer.Scalar({0}, .Auto);", scope $"{body}\t{InvalidEnum(spec.mKeyType, scope $"{entry}.key", .. scope .())}\n{body}\tcontinue;\n");
			}
			EmitWriteValue(e, body, spec.mItem, scope $"{entry}.value");
			code.AppendF("{0}\t}}\n{0}\t_writer.EndMapping();\n{0}}}\n", indent);
		default:
		}
	}
}
