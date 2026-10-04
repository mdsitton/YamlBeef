// Java YAML benchmark, Jackson 3.2.3 (jackson-dataformat-yaml, which parses and emits with SnakeYAML
// Engine 3.0.1, the version it is built against; its own class path, see build.sh):
//   yamlbench-jackson <mode> <input> <min-samples>
//   jackson-tree      - ObjectReader.readValues(byte[]) over every document into JsonNode (scalars
//                       resolved by Jackson: integers as Int/Long/BigIntegerNode, floats as DoubleNode).
//   jackson-native    - the same into Object (LinkedHashMap/ArrayList/String/Integer/Long/Double/
//                       Boolean/null).
//   jackson-typed     - the same into the Deployment classes of Bench.java (public fields).
//   jackson-emit      - SequenceWriter.write of every document Object (read untimed) into a String
//                       per stream, default YAMLMapper settings ("---" before every document).
//   jackson-roundtrip - read Objects + write, timed together.
//   jackson-suite     - the yaml-test-suite protocol (suite.py), accept/reject only: readTree of every
//                       document (Jackson has no public YAML event API).
// Jackson reads the UTF-8 bytes itself (decoding inside the timing). By default Jackson does not
// resolve aliases (it reports `*name` as the text of an object id: the alias becomes the string "name"),
// so the benchmark reads through YAMLAnchorReplayingFactory, the library's own alias-expanding parser
// factory; YAMLBENCH_JACKSON_PLAIN=1 uses the plain YAMLFactory. Exits 1 on a parse error, 3 for typed
// on other inputs.
import java.io.StringWriter;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.MappingIterator;
import tools.jackson.databind.ObjectReader;
import tools.jackson.databind.SequenceWriter;
import tools.jackson.dataformat.yaml.YAMLAnchorReplayingFactory;
import tools.jackson.dataformat.yaml.YAMLMapper;

public class YamlBenchJackson {
	static final YAMLMapper MAPPER = System.getenv("YAMLBENCH_JACKSON_PLAIN") != null ? new YAMLMapper()
		: new YAMLMapper(new YAMLAnchorReplayingFactory());

	static void walk(Bench.Values v, JsonNode n) {
		if (n.isObject()) {
			v.maps++;
			v.keys += n.size();
			for (Map.Entry<String, JsonNode> e : n.properties())
				walk(v, e.getValue());
		} else if (n.isArray()) {
			v.seqs++;
			for (JsonNode x : n.values())
				walk(v, x);
		} else if (n.isString()) {
			v.str(n.stringValue());
		} else if (n.isBoolean()) {
			if (n.booleanValue()) v.trues++;
			else v.falses++;
		} else if (n.isNull() || n.isMissingNode()) {
			v.nulls++;
		} else if (n.isIntegralNumber() && n.canConvertToLong()) {
			v.number((double) n.longValue());
		} else if (n.isNumber()) {
			v.number(n.isBigInteger() ? n.bigIntegerValue().doubleValue() : n.doubleValue());
		} else {
			v.others++;
		}
	}

	static <T> List<List<T>> read(List<byte[]> streams, ObjectReader reader) throws Exception {
		List<List<T>> out = new ArrayList<>();
		for (byte[] b : streams) {
			List<T> docs = new ArrayList<>();
			try (MappingIterator<T> it = reader.readValues(b)) {
				while (it.hasNextValue())
					docs.add(it.nextValue());
			}
			out.add(docs);
		}
		return out;
	}

	static List<String> write(List<List<Object>> streams) throws Exception {
		List<String> out = new ArrayList<>();
		for (List<Object> docs : streams) {
			StringWriter w = new StringWriter();
			try (SequenceWriter s = MAPPER.writer().writeValues(w)) {
				for (Object d : docs)
					s.write(d);
			}
			out.add(w.toString());
		}
		return out;
	}

	static List<byte[]> bytes(List<String> texts) {
		List<byte[]> out = new ArrayList<>();
		for (String t : texts)
			out.add(t.getBytes(java.nio.charset.StandardCharsets.UTF_8));
		return out;
	}

	static String treeLine(List<List<JsonNode>> streams) {
		Bench.Values v = new Bench.Values();
		for (List<JsonNode> docs : streams)
			for (JsonNode d : docs) {
				v.docs++;
				walk(v, d);
			}
		return v.line();
	}

	static String valueLine(List<List<Object>> streams) {
		Bench.Values v = new Bench.Values();
		for (List<Object> docs : streams)
			for (Object d : docs) {
				v.docs++;
				v.walk(d);
			}
		return v.line();
	}

	static void suite(String listFile) throws Exception {
		ObjectReader reader = MAPPER.readerFor(JsonNode.class);
		for (String dir : Bench.suiteCases(listFile)) {
			System.out.println("=== " + dir);
			String status = "ok";
			try {
				byte[] b = java.nio.file.Files.readAllBytes(java.nio.file.Path.of(dir, "in.yaml"));
				try (MappingIterator<JsonNode> it = reader.readValues(b)) {
					while (it.hasNextValue())
						it.nextValue();
				}
			} catch (Throwable t) {
				status = "error";
			}
			System.out.println("+++ " + status);
			System.out.flush();
		}
	}

	public static void main(String[] args) throws Exception {
		if (args.length < 2) {
			System.err.println("usage: yamlbench-jackson <mode> <input> <min-samples> | jackson-suite <listfile>");
			System.exit(2);
		}
		String mode = args[0];
		if (mode.equals("jackson-suite")) {
			suite(args[1]);
			return;
		}
		String path = args[1];
		int minSamples = Integer.parseInt(args[2]);
		List<byte[]> streams = Bench.streams(path);
		long size = java.nio.file.Files.size(java.nio.file.Path.of(path));
		ObjectReader tree = MAPPER.readerFor(JsonNode.class);
		ObjectReader object = MAPPER.readerFor(Object.class);
		Bench.Op op;
		try {
			switch (mode) {
				case "jackson-tree" -> {
					System.out.println(treeLine(read(streams, tree)));
					op = () -> read(streams, tree);
				}
				case "jackson-native" -> {
					System.out.println(valueLine(read(streams, object)));
					op = () -> read(streams, object);
				}
				case "jackson-typed" -> {
					if (!Bench.isDeployments(path))
						System.exit(3);
					ObjectReader typed = MAPPER.readerFor(Bench.Deployment.class);
					List<List<Bench.Deployment>> ds = read(streams, typed);
					List<Bench.Deployment> all = new ArrayList<>();
					for (List<Bench.Deployment> l : ds)
						all.addAll(l);
					System.out.println(Bench.typedLine(all));
					op = () -> read(streams, typed);
				}
				case "jackson-emit" -> {
					List<List<Object>> loaded = read(streams, object);
					List<String> out = write(loaded);
					System.out.println(valueLine(read(bytes(out), object)));
					size = Bench.utf8Size(out);
					op = () -> write(loaded);
				}
				case "jackson-roundtrip" -> {
					List<List<Object>> loaded = read(streams, object);
					System.out.println(valueLine(read(bytes(write(loaded)), object)));
					op = () -> write(read(streams, object));
				}
				default -> {
					System.err.println("no such mode: " + mode);
					System.exit(3);
					return;
				}
			}
		} catch (Exception | StackOverflowError e) {
			System.err.println("parse error: " + e);
			System.exit(1);
			return;
		}
		Bench.report(minSamples, size, op);
	}
}
