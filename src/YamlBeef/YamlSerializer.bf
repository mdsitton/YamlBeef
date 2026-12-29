using System;
using System.Collections;
using System.IO;
using FormatCore;
using internal FormatCore;
using internal YamlBeef;

namespace YamlBeef;

/// @brief Typed reading and writing: [YamlObject] types (or any IYamlSerializable) from and to YAML.
/// Reading goes through a YamlDocument, so the document's rules apply (its schema resolves the
/// scalars, duplicate keys are rejected, the limits hold); aliases are copied, within
/// YamlReadConfig.MaxAliasExpansion. Errors carry the source's name, the line and column and the path to
/// the value (`app.yaml:3:14: /spec/replicas: ...`).
public static class YamlSerializer
{
	/// The error of a source without a document.
	static YamlParseError NoDocument(StringView source)
	{
		var error = YamlParseError(.TypeMismatch, "Expected a mapping, found no document", 0, 0, 0, 0);
		if (!source.IsEmpty)
			error.SetSource(source);
		return error;
	}

	/// An error made independent of the scoped document or stream about to be destroyed: with CollectErrors
	/// its message and source name view the document's own diagnostics.
	static Result<void, YamlParseError> Detached(Result<void, YamlParseError> result)
	{
		if (result case .Err(var error))
		{
			error.Detach();
			return .Err(error);
		}
		return .Ok;
	}

	/// @brief Fill `target` from the only document of `text`.
	/// @param text The YAML text.
	/// @param target The object to fill (keys that are not there leave their fields as they are).
	/// @param config The reading config.
	/// @param allocator Allocates what is read into the object (null: the heap, owned by the object).
	/// @return .Ok, or the error.
	public static Result<void, YamlParseError> Read<T>(StringView text, T target, YamlReadConfig config = .(), ITypedAllocator allocator = null)
		where T : class, IYamlSerializable
	{
		let document = scope YamlDocument();
		Try!(Detached(document.Read(text, config)));
		if (!document.Root.IsValid)
			return .Err(NoDocument(document.SourceName));
		return Read(document.Root, target, allocator);
	}

	/// @brief Fill the struct `target` from the only document of `text` (see the class overload).
	public static Result<void, YamlParseError> Read<T>(StringView text, ref T target, YamlReadConfig config = .(), ITypedAllocator allocator = null)
		where T : struct, IYamlSerializable
	{
		let document = scope YamlDocument();
		Try!(Detached(document.Read(text, config)));
		if (!document.Root.IsValid)
			return .Err(NoDocument(document.SourceName));
		return Read(document.Root, ref target, allocator);
	}

	/// @brief Fill `target` from a node of a document read before.
	/// @param node The node (a mapping, or an alias of one).
	/// @param target The object to fill.
	/// @param allocator Allocates what is read into the object (null: the heap).
	/// @return .Ok, or the error.
	public static Result<void, YamlParseError> Read<T>(YamlNode node, T target, ITypedAllocator allocator = null) where T : class, IYamlSerializable
	{
		if (!node.IsValid)
			return .Err(NoDocument(default));
		node.mDocument.StartTypedRead();
		if (target.YamlRead(node, allocator) case .Err(let error))
			return .Err(node.mDocument.WithSource(error));
		return .Ok;
	}

	/// @brief Fill the struct `target` from a node (see the class overload).
	public static Result<void, YamlParseError> Read<T>(YamlNode node, ref T target, ITypedAllocator allocator = null) where T : struct, IYamlSerializable
	{
		if (!node.IsValid)
			return .Err(NoDocument(default));
		node.mDocument.StartTypedRead();
		if (target.YamlRead(node, allocator) case .Err(let error))
			return .Err(node.mDocument.WithSource(error));
		return .Ok;
	}

	/// @brief Read every document of `text` as a new T (a stream of Kubernetes manifests, say).
	/// @param text The YAML text.
	/// @param output The list the objects are added to (they are the caller's to delete, or the
	/// allocator's).
	/// @param config The reading config.
	/// @param allocator Allocates the objects and what is read into them (null: the heap).
	/// @return .Ok, or the first error (the objects read before it are in `output`).
	public static Result<void, YamlParseError> ReadAll<T>(StringView text, List<T> output, YamlReadConfig config = .(), ITypedAllocator allocator = null)
		where T : class, IYamlSerializable, new
	{
		let stream = scope YamlStream();
		Try!(Detached(stream.Read(text, config)));
		for (let document in stream.Documents)
		{
			let item = (allocator != null) ? new:allocator T() : new T();
			output.Add(item);
			Try!(Read(document.Root, item, allocator));
		}
		return .Ok;
	}

	/// @brief Fill `target` from a file's only document.
	/// @param path The file.
	/// @param target The object to fill.
	/// @param config The reading config (the path is the source name when it has none).
	/// @param allocator Allocates what is read into the object (null: the heap).
	/// @return .Ok, or the error.
	public static Result<void, YamlParseError> ReadFile<T>(StringView path, T target, YamlReadConfig config = .(), ITypedAllocator allocator = null)
		where T : class, IYamlSerializable
	{
		let document = scope YamlDocument();
		Try!(Detached(document.ReadFile(path, config)));
		if (!document.Root.IsValid)
			return .Err(NoDocument(document.SourceName));
		return Read(document.Root, target, allocator);
	}

	/// @brief Append `value` as a YAML document.
	/// @param value The object.
	/// @param output The string to append to.
	/// @param options The layout.
	/// @return .Ok, or the writer's error (invalid UTF-8 in a String, say).
	public static Result<void, YamlParseError> Write<T>(T value, String output, YamlWriteOptions options = .()) where T : IYamlSerializable
	{
		let writer = scope YamlWriter(output, options);
		writer.StartDocument();
		value.YamlWrite(writer);
		writer.EndDocument();
		return writer.Finish();
	}

	/// @brief Write `value` to a file as a YAML document.
	/// @param value The object.
	/// @param path The file.
	/// @param options The layout.
	/// @return .Ok, or the writer's or the file's error.
	public static Result<void, YamlParseError> WriteFile<T>(T value, StringView path, YamlWriteOptions options = .()) where T : IYamlSerializable
	{
		let text = scope String();
		Try!(Write(value, text, options));
		if (File.WriteAllText(path, text) case .Err)
			return .Err(YamlParseError(.IoError, scope $"Writing {path} failed", 0, 0, 0, 0));
		return .Ok;
	}
}
