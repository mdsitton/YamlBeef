// Java YAML benchmark (SnakeYAML Engine and SnakeYAML): yamlbench <mode> <input> <min-samples>
// SnakeYAML Engine 3.2 (YAML 1.2; LoadSettings with the Core schema, see SCHEMA below):
//   engine-events     - Parse.parseString: every event of every stream visited (scalar values as Strings).
//   engine-tree       - Compose.composeAllFromString: every document into the Node tree (ScalarNode keeps
//                       the text and style; an alias is the anchored Node itself).
//   engine-native     - Load.loadAllFromString: every document into Map/List/String/Integer/Long/
//                       BigInteger/Double/Boolean/null.
//   engine-emit       - Dump.dumpAllToString of the documents Load produced (untimed), default
//                       DumpSettings (block style), one string per stream.
//   engine-roundtrip  - Load + Dump, timed together.
//   engine-suite      - the yaml-test-suite protocol (suite.py) over Parse events.
// SnakeYAML 2.7 (YAML 1.1):
//   snakeyaml-events, -tree (composeAll), -native (loadAll with the default Constructor: timestamps
//   become Dates, "others" in the check), -typed (loadAll with Constructor(Deployment.class): the
//   classes in Bench.java, bound through their public fields), -emit (dumpAll, default DumperOptions),
//   -roundtrip, -suite (parse events).
// Inputs are decoded from UTF-8 into Strings before timing (both libraries read text). Limits: both
// libraries cap aliases to collections at 50 and SnakeYAML nesting at depth 50 by default; the
// benchmark raises them (and the 3 MB code point limit) so the anchors and deep inputs load:
// YAMLBENCH_DEFAULT_LIMITS=1 keeps the defaults. Exits 1 on a parse error, 3 for a mode it lacks.
import java.io.StringReader;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import org.snakeyaml.engine.v2.api.Dump;
import org.snakeyaml.engine.v2.api.DumpSettings;
import org.snakeyaml.engine.v2.api.Load;
import org.snakeyaml.engine.v2.api.LoadSettings;
import org.snakeyaml.engine.v2.api.lowlevel.Compose;
import org.snakeyaml.engine.v2.api.lowlevel.Parse;
import org.snakeyaml.engine.v2.common.Anchor;
import org.snakeyaml.engine.v2.common.FlowStyle;
import org.snakeyaml.engine.v2.common.ScalarStyle;
import org.snakeyaml.engine.v2.schema.CoreSchema;
import org.yaml.snakeyaml.DumperOptions;
import org.yaml.snakeyaml.LoaderOptions;
import org.yaml.snakeyaml.Yaml;
import org.yaml.snakeyaml.constructor.Constructor;

public class YamlBench {
	static final boolean DEFAULT_LIMITS = System.getenv("YAMLBENCH_DEFAULT_LIMITS") != null;
	static final boolean SCHEMA_DEFAULT = System.getenv("YAMLBENCH_ENGINE_DEFAULT_SCHEMA") != null;

	static LoadSettings engineSettings() {
		var b = LoadSettings.builder();
		if (!SCHEMA_DEFAULT)
			b.setSchema(new CoreSchema());
		if (!DEFAULT_LIMITS)
			b.setMaxAliasesForCollections(Integer.MAX_VALUE).setCodePointLimit(Integer.MAX_VALUE);
		return b.build();
	}

	static LoaderOptions snakeOptions() {
		LoaderOptions o = new LoaderOptions();
		if (!DEFAULT_LIMITS) {
			o.setMaxAliasesForCollections(Integer.MAX_VALUE);
			o.setNestingDepthLimit(Integer.MAX_VALUE);
			o.setCodePointLimit(Integer.MAX_VALUE);
		}
		return o;
	}

	static Yaml snake() {
		return new Yaml(snakeOptions());
	}

	// ---- check lines ----

	static void engineEvents(Bench.Counts c, Iterable<org.snakeyaml.engine.v2.events.Event> events) {
		for (var e : events) {
			switch (e.getEventId()) {
				case DocumentStart -> c.docs++;
				case MappingStart -> c.maps++;
				case SequenceStart -> c.seqs++;
				case Scalar -> {
					var s = (org.snakeyaml.engine.v2.events.ScalarEvent) e;
					c.scalar(s.getValue(), s.isPlain());
				}
				case Alias -> c.aliases++;
				default -> {}
			}
		}
	}

	static void engineText(Bench.Counts c, org.snakeyaml.engine.v2.nodes.Node n) {
		if (n instanceof org.snakeyaml.engine.v2.nodes.ScalarNode s) {
			c.scalar(s.getValue(), s.isPlain());
		} else if (n instanceof org.snakeyaml.engine.v2.nodes.MappingNode m) {
			c.maps++;
			for (var t : m.getValue()) {
				engineText(c, t.getKeyNode());
				engineText(c, t.getValueNode());
			}
		} else if (n instanceof org.snakeyaml.engine.v2.nodes.SequenceNode q) {
			c.seqs++;
			for (var x : q.getValue())
				engineText(c, x);
		}
	}

	static void snakeEvents(Bench.Counts c, Iterable<org.yaml.snakeyaml.events.Event> events) {
		for (var e : events) {
			switch (e.getEventId()) {
				case DocumentStart -> c.docs++;
				case MappingStart -> c.maps++;
				case SequenceStart -> c.seqs++;
				case Scalar -> {
					var s = (org.yaml.snakeyaml.events.ScalarEvent) e;
					c.scalar(s.getValue(), s.isPlain());
				}
				case Alias -> c.aliases++;
				default -> {}
			}
		}
	}

	static void snakeText(Bench.Counts c, org.yaml.snakeyaml.nodes.Node n) {
		if (n instanceof org.yaml.snakeyaml.nodes.ScalarNode s) {
			c.scalar(s.getValue(), s.getScalarStyle() == DumperOptions.ScalarStyle.PLAIN);
		} else if (n instanceof org.yaml.snakeyaml.nodes.MappingNode m) {
			c.maps++;
			for (var t : m.getValue()) {
				snakeText(c, t.getKeyNode());
				snakeText(c, t.getValueNode());
			}
		} else if (n instanceof org.yaml.snakeyaml.nodes.SequenceNode q) {
			c.seqs++;
			for (var x : q.getValue())
				snakeText(c, x);
		}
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

	// ---- loading ----

	static List<List<Object>> engineLoad(List<String> texts) {
		Load load = new Load(engineSettings());
		List<List<Object>> out = new ArrayList<>();
		for (String t : texts) {
			List<Object> docs = new ArrayList<>();
			for (Object d : load.loadAllFromString(t))
				docs.add(d);
			out.add(docs);
		}
		return out;
	}

	static List<List<Object>> snakeLoad(List<String> texts) {
		Yaml yaml = snake();
		List<List<Object>> out = new ArrayList<>();
		for (String t : texts) {
			List<Object> docs = new ArrayList<>();
			for (Object d : yaml.loadAll(t))
				docs.add(d);
			out.add(docs);
		}
		return out;
	}

	static List<String> engineDump(List<List<Object>> streams) {
		var b = DumpSettings.builder();
		if (!SCHEMA_DEFAULT)
			b.setSchema(new CoreSchema());
		Dump dump = new Dump(b.build());
		List<String> out = new ArrayList<>();
		for (List<Object> docs : streams)
			out.add(dump.dumpAllToString(docs.iterator()));
		return out;
	}

	static List<String> snakeDump(List<List<Object>> streams) {
		Yaml yaml = snake();
		List<String> out = new ArrayList<>();
		for (List<Object> docs : streams)
			out.add(yaml.dumpAll(docs.iterator()));
		return out;
	}

	// ---- suite ----

	static void engineSuite(String listFile) throws Exception {
		Parse parse = new Parse(engineSettings());
		for (String dir : Bench.suiteCases(listFile)) {
			System.out.println("=== " + dir);
			StringBuilder out = new StringBuilder();
			String status = "ok";
			try {
				byte[] bytes = java.nio.file.Files.readAllBytes(java.nio.file.Path.of(dir, "in.yaml"));
				for (var e : parse.parseInputStream(new java.io.ByteArrayInputStream(bytes)))
					out.append(engineEvent(e)).append('\n');
			} catch (Throwable t) {
				status = "error";
			}
			System.out.print(out);
			System.out.println("+++ " + status);
			System.out.flush();
		}
	}

	static String props(Optional<Anchor> anchor, Optional<String> tag) {
		String s = "";
		if (anchor.isPresent())
			s += " &" + anchor.get().getValue();
		if (tag.isPresent())
			s += " <" + tag.get() + ">";
		return s;
	}

	static String style(String s) {
		return s;
	}

	static String engineEvent(org.snakeyaml.engine.v2.events.Event e) {
		return switch (e.getEventId()) {
			case StreamStart -> "+STR";
			case StreamEnd -> "-STR";
			case DocumentStart -> ((org.snakeyaml.engine.v2.events.DocumentStartEvent) e).isExplicit() ? "+DOC ---" : "+DOC";
			case DocumentEnd -> ((org.snakeyaml.engine.v2.events.DocumentEndEvent) e).isExplicit() ? "-DOC ..." : "-DOC";
			case MappingStart -> {
				var m = (org.snakeyaml.engine.v2.events.MappingStartEvent) e;
				yield "+MAP" + (m.getFlowStyle() == FlowStyle.FLOW ? " {}" : "") + props(m.getAnchor(), m.getTag());
			}
			case SequenceStart -> {
				var m = (org.snakeyaml.engine.v2.events.SequenceStartEvent) e;
				yield "+SEQ" + (m.getFlowStyle() == FlowStyle.FLOW ? " []" : "") + props(m.getAnchor(), m.getTag());
			}
			case MappingEnd -> "-MAP";
			case SequenceEnd -> "-SEQ";
			case Alias -> "=ALI *" + ((org.snakeyaml.engine.v2.events.AliasEvent) e).getAlias().getValue();
			case Scalar -> {
				var s = (org.snakeyaml.engine.v2.events.ScalarEvent) e;
				String st = switch (s.getScalarStyle()) {
					case PLAIN -> ":";
					case SINGLE_QUOTED -> "'";
					case DOUBLE_QUOTED -> "\"";
					case LITERAL -> "|";
					case FOLDED -> ">";
					default -> ":";
				};
				yield "=VAL" + props(s.getAnchor(), s.getTag()) + " " + st + Bench.escape(s.getValue());
			}
			default -> "# " + e;
		};
	}

	static void snakeSuite(String listFile) throws Exception {
		Yaml yaml = snake();
		for (String dir : Bench.suiteCases(listFile)) {
			System.out.println("=== " + dir);
			StringBuilder out = new StringBuilder();
			String status = "ok";
			try {
				byte[] bytes = java.nio.file.Files.readAllBytes(java.nio.file.Path.of(dir, "in.yaml"));
				var reader = new org.yaml.snakeyaml.reader.UnicodeReader(new java.io.ByteArrayInputStream(bytes));
				for (var e : yaml.parse(reader))
					out.append(snakeEvent(e)).append('\n');
			} catch (Throwable t) {
				status = "error";
			}
			System.out.print(out);
			System.out.println("+++ " + status);
			System.out.flush();
		}
	}

	static String snakeProps(String anchor, String tag) {
		String s = "";
		if (anchor != null)
			s += " &" + anchor;
		if (tag != null)
			s += " <" + tag + ">";
		return s;
	}

	static String snakeEvent(org.yaml.snakeyaml.events.Event e) {
		return switch (e.getEventId()) {
			case StreamStart -> "+STR";
			case StreamEnd -> "-STR";
			case DocumentStart -> ((org.yaml.snakeyaml.events.DocumentStartEvent) e).getExplicit() ? "+DOC ---" : "+DOC";
			case DocumentEnd -> ((org.yaml.snakeyaml.events.DocumentEndEvent) e).getExplicit() ? "-DOC ..." : "-DOC";
			case MappingStart -> {
				var m = (org.yaml.snakeyaml.events.MappingStartEvent) e;
				yield "+MAP" + (m.isFlow() ? " {}" : "") + snakeProps(m.getAnchor(), m.getTag());
			}
			case SequenceStart -> {
				var m = (org.yaml.snakeyaml.events.SequenceStartEvent) e;
				yield "+SEQ" + (m.isFlow() ? " []" : "") + snakeProps(m.getAnchor(), m.getTag());
			}
			case MappingEnd -> "-MAP";
			case SequenceEnd -> "-SEQ";
			case Alias -> "=ALI *" + ((org.yaml.snakeyaml.events.AliasEvent) e).getAnchor();
			case Scalar -> {
				var s = (org.yaml.snakeyaml.events.ScalarEvent) e;
				String st = s.isPlain() ? ":" : s.isSQuoted() ? "'" : s.isDQuoted() ? "\"" : s.isLiteral() ? "|" : ">";
				yield "=VAL" + snakeProps(s.getAnchor(), s.getTag()) + " " + st + Bench.escape(s.getValue());
			}
			default -> "# " + e;
		};
	}

	// ---- main ----

	public static void main(String[] args) throws Exception {
		if (args.length < 2) {
			System.err.println("usage: yamlbench <mode> <input> <min-samples> | yamlbench <impl>-suite <listfile>");
			System.exit(2);
		}
		String mode = args[0];
		if (mode.equals("engine-suite")) {
			engineSuite(args[1]);
			return;
		}
		if (mode.equals("snakeyaml-suite")) {
			snakeSuite(args[1]);
			return;
		}
		String path = args[1];
		int minSamples = Integer.parseInt(args[2]);
		List<byte[]> bytes = Bench.streams(path);
		long total = 0;
		for (byte[] b : bytes)
			total += b.length;
		if (path.endsWith(".batch"))
			total = java.nio.file.Files.size(java.nio.file.Path.of(path));
		List<String> texts = Bench.strings(bytes);
		long size = total;
		Bench.Op op;
		try {
			switch (mode) {
				case "engine-events" -> {
					Parse parse = new Parse(engineSettings());
					Bench.Counts c = new Bench.Counts();
					for (String t : texts)
						engineEvents(c, parse.parseString(t));
					System.out.println(c.events());
					op = () -> {
						for (String t : texts)
							for (var e : parse.parseString(t))
								if (e == null) throw new IllegalStateException();
					};
				}
				case "engine-tree" -> {
					Compose compose = new Compose(engineSettings());
					Bench.Counts c = new Bench.Counts();
					for (String t : texts)
						for (var n : compose.composeAllFromString(t)) {
							c.docs++;
							engineText(c, n);
						}
					System.out.println(c.text());
					op = () -> {
						for (String t : texts)
							for (var n : compose.composeAllFromString(t))
								if (n == null) throw new IllegalStateException();
					};
				}
				case "engine-native" -> {
					System.out.println(valueLine(engineLoad(texts)));
					op = () -> engineLoad(texts);
				}
				case "engine-emit" -> {
					List<List<Object>> loaded = engineLoad(texts);
					List<String> out = engineDump(loaded);
					System.out.println(valueLine(engineLoad(out)));
					size = Bench.utf8Size(out);
					op = () -> engineDump(loaded);
				}
				case "engine-roundtrip" -> {
					System.out.println(valueLine(engineLoad(engineDump(engineLoad(texts)))));
					op = () -> engineDump(engineLoad(texts));
				}
				case "snakeyaml-events" -> {
					Yaml yaml = snake();
					Bench.Counts c = new Bench.Counts();
					for (String t : texts)
						snakeEvents(c, yaml.parse(new StringReader(t)));
					System.out.println(c.events());
					op = () -> {
						for (String t : texts)
							for (var e : yaml.parse(new StringReader(t)))
								if (e == null) throw new IllegalStateException();
					};
				}
				case "snakeyaml-tree" -> {
					Yaml yaml = snake();
					Bench.Counts c = new Bench.Counts();
					for (String t : texts)
						for (var n : yaml.composeAll(new StringReader(t))) {
							c.docs++;
							snakeText(c, n);
						}
					System.out.println(c.text());
					op = () -> {
						for (String t : texts)
							for (var n : yaml.composeAll(new StringReader(t)))
								if (n == null) throw new IllegalStateException();
					};
				}
				case "snakeyaml-native" -> {
					System.out.println(valueLine(snakeLoad(texts)));
					op = () -> snakeLoad(texts);
				}
				case "snakeyaml-typed" -> {
					if (!Bench.isDeployments(path))
						System.exit(3);
					Yaml yaml = new Yaml(new Constructor(Bench.Deployment.class, snakeOptions()));
					Bench.Op load = () -> {
						List<Bench.Deployment> ds = new ArrayList<>();
						for (String t : texts)
							for (Object d : yaml.loadAll(t))
								ds.add((Bench.Deployment) d);
						last = ds;
					};
					load.run();
					System.out.println(Bench.typedLine(last));
					op = load;
				}
				case "snakeyaml-emit" -> {
					List<List<Object>> loaded = snakeLoad(texts);
					List<String> out = snakeDump(loaded);
					System.out.println(valueLine(snakeLoad(out)));
					size = Bench.utf8Size(out);
					op = () -> snakeDump(loaded);
				}
				case "snakeyaml-roundtrip" -> {
					System.out.println(valueLine(snakeLoad(snakeDump(snakeLoad(texts)))));
					op = () -> snakeDump(snakeLoad(texts));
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

	static List<Bench.Deployment> last;
}
