// Shared by the Java YAML harnesses (YamlBench: SnakeYAML Engine and SnakeYAML; YamlBenchJackson:
// Jackson YAML, compiled against its own class path): the measurement rule, the inputs, the check
// lines (see ../../reference.py) and the typed track's Deployment model.
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

public final class Bench {
	private Bench() {}

	public interface Op {
		void run() throws Exception;
	}

	/** Warm up for at least 1 s (at least once), then time single runs until at least minSamples were
	 * taken and at least 60% lie within ±10% of their median, or 10 s / 1000 samples have passed.
	 * Returns {median ns, samples, converged 1|0}. */
	public static double[] measure(int minSamples, Op op) throws Exception {
		long warm = System.nanoTime();
		do
			op.run();
		while (System.nanoTime() - warm < 1_000_000_000L);
		long start = System.nanoTime();
		List<Double> samples = new ArrayList<>();
		while (true) {
			long t0 = System.nanoTime();
			op.run();
			samples.add((double) (System.nanoTime() - t0));
			List<Double> sorted = new ArrayList<>(samples);
			Collections.sort(sorted);
			int n = sorted.size();
			double median = n % 2 == 1 ? sorted.get(n / 2) : (sorted.get(n / 2 - 1) + sorted.get(n / 2)) / 2;
			if (n >= minSamples) {
				int within = 0;
				for (double s : samples)
					if (s >= median * 0.9 && s <= median * 1.1)
						within++;
				if (within >= 0.6 * n)
					return new double[] {median, n, 1};
			}
			if (n >= 1000 || System.nanoTime() - start >= 10_000_000_000L)
				return new double[] {median, n, 0};
		}
	}

	/** Measures op and prints the result line; MB/s over `bytes` */
	public static void report(int minSamples, long bytes, Op op) throws Exception {
		System.out.flush();
		double[] m = measure(minSamples, op);
		double ms = m[0] / 1e6;
		System.out.printf("%.3f ms/op %.1f MB/s (n=%d, %s)%n", ms, bytes / 1048576.0 / (ms / 1000.0), (int) m[1],
			m[2] == 1 ? "converged" : "capped");
		System.out.flush();
	}

	/** The input's YAML streams as bytes: the file, or each NUL-separated non-empty part of a .batch */
	public static List<byte[]> streams(String path) throws Exception {
		byte[] file = Files.readAllBytes(Path.of(path));
		List<byte[]> out = new ArrayList<>();
		if (!path.endsWith(".batch")) {
			out.add(file);
			return out;
		}
		int start = 0;
		for (int i = 0; i <= file.length; i++) {
			if (i == file.length || file[i] == 0) {
				if (i > start)
					out.add(java.util.Arrays.copyOfRange(file, start, i));
				start = i + 1;
			}
		}
		return out;
	}

	public static List<String> strings(List<byte[]> streams) {
		List<String> out = new ArrayList<>();
		for (byte[] b : streams)
			out.add(new String(b, StandardCharsets.UTF_8));
		return out;
	}

	public static long utf8Size(List<String> texts) {
		long n = 0;
		for (String s : texts)
			n += s.getBytes(StandardCharsets.UTF_8).length;
		return n;
	}

	public static boolean isDeployments(String path) {
		return Path.of(path).getFileName().toString().startsWith("deployments.");
	}

	public static int codePoints(String s) {
		return s.codePointCount(0, s.length());
	}

	public static boolean isNullText(String s) {
		return s.isEmpty() || s.equals("~") || s.equals("null") || s.equals("Null") || s.equals("NULL");
	}

	public static long bits(double d) {
		return Double.doubleToRawLongBits(d + 0.0);
	}

	/** check-events, or check-text (no aliases) */
	public static final class Counts {
		public long docs, maps, seqs, scalars, aliases, nulls, chars;

		public void scalar(String value, boolean plain) {
			scalars++;
			if (plain && isNullText(value))
				nulls++;
			else
				chars += codePoints(value);
		}

		public String events() {
			return String.format("check-events: %d %d %d %d %d %d %d", docs, maps, seqs, scalars, aliases, nulls, chars);
		}

		public String text() {
			return String.format("check-text: %d %d %d %d %d %d", docs, maps, seqs, scalars, nulls, chars);
		}
	}

	/** check-value over native Java objects (Map, List, String, Number, Boolean, null; anything else is
	 * an "other"); keys counted, not walked */
	public static final class Values {
		public long docs, maps, seqs, keys, strings, numbers, trues, falses, nulls, others, chars, numsum;

		public void number(double d) {
			numbers++;
			numsum += bits(d);
		}

		public void str(String s) {
			strings++;
			chars += codePoints(s);
		}

		public void walk(Object v) {
			if (v instanceof Map<?, ?> m) {
				maps++;
				keys += m.size();
				for (Object x : m.values())
					walk(x);
			} else if (v instanceof List<?> l) {
				seqs++;
				for (Object x : l)
					walk(x);
			} else if (v instanceof String s) {
				str(s);
			} else if (v instanceof Boolean b) {
				if (b) trues++;
				else falses++;
			} else if (v == null) {
				nulls++;
			} else if (v instanceof Integer || v instanceof Long || v instanceof Short || v instanceof Byte) {
				number((double) ((Number) v).longValue());
			} else if (v instanceof Number n) {
				number(n.doubleValue()); // Double, BigInteger (correctly rounded), BigDecimal
			} else {
				others++;
			}
		}

		public String line() {
			return String.format("check-value: %d %d %d %d %d %d %d %d %d %d %d %016x", docs, maps, seqs, keys, strings,
				numbers, trues, falses, nulls, others, chars, numsum);
		}
	}

	/** One test.event value: \ \n \t \b \r escaped */
	public static String escape(String s) {
		StringBuilder b = new StringBuilder(s.length());
		for (int i = 0; i < s.length(); i++) {
			char c = s.charAt(i);
			switch (c) {
				case '\\' -> b.append("\\\\");
				case '\n' -> b.append("\\n");
				case '\t' -> b.append("\\t");
				case '\b' -> b.append("\\b");
				case '\r' -> b.append("\\r");
				default -> b.append(c);
			}
		}
		return b.toString();
	}

	/** The case directories of a suite list file */
	public static List<String> suiteCases(String listFile) throws Exception {
		List<String> out = new ArrayList<>();
		for (String line : Files.readAllLines(Path.of(listFile)))
			if (!line.isBlank())
				out.add(line.trim());
		return out;
	}

	// ---- The typed track's model (reference.py) ----

	public static class Deployment {
		public String apiVersion = "";
		public String kind = "";
		public Metadata metadata = new Metadata();
		public DeploymentSpec spec = new DeploymentSpec();
	}

	public static class Metadata {
		public String name = "";
		public String namespace = "";
		public Map<String, String> labels = new HashMap<>();
		public Map<String, String> annotations = new HashMap<>();
	}

	public static class DeploymentSpec {
		public long replicas;
		public double minReadyRatio;
		public boolean paused;
		public long revisionHistoryLimit;
		public LabelSelector selector = new LabelSelector();
		public Strategy strategy = new Strategy();
		public PodTemplate template = new PodTemplate();
	}

	public static class LabelSelector {
		public Map<String, String> matchLabels = new HashMap<>();
	}

	public static class Strategy {
		public String type = "";
		public RollingUpdate rollingUpdate;
	}

	public static class RollingUpdate {
		public String maxSurge = "";
		public String maxUnavailable = "";
	}

	public static class PodTemplate {
		public Metadata metadata = new Metadata();
		public PodSpec spec = new PodSpec();
	}

	public static class PodSpec {
		public String serviceAccountName = "";
		public Map<String, String> nodeSelector = new HashMap<>();
		public List<Container> containers = new ArrayList<>();
		public List<Volume> volumes = new ArrayList<>();
	}

	public static class Container {
		public String name = "";
		public String image = "";
		public String imagePullPolicy = "";
		public List<String> args = new ArrayList<>();
		public List<ContainerPort> ports = new ArrayList<>();
		public List<EnvVar> env = new ArrayList<>();
		public Resources resources = new Resources();
	}

	public static class ContainerPort {
		public String name = "";
		public long containerPort;
		public String protocol = "";
	}

	public static class EnvVar {
		public String name = "";
		public String value = "";
	}

	public static class Resources {
		public ResourceList limits = new ResourceList();
		public ResourceList requests = new ResourceList();
	}

	public static class ResourceList {
		public String cpu = "";
		public String memory = "";
	}

	public static class Volume {
		public String name = "";
		public ConfigMapRef configMap;
	}

	public static class ConfigMapRef {
		public String name = "";
	}

	public static String typedLine(List<Deployment> ds) {
		long replicas = 0, containers = 0, ports = 0, portSum = 0, env = 0, imageChars = 0, labels = 0, paused = 0;
		long numsum = 0;
		for (Deployment d : ds) {
			replicas += d.spec.replicas;
			for (Container c : d.spec.template.spec.containers) {
				containers++;
				for (ContainerPort p : c.ports) {
					ports++;
					portSum += p.containerPort;
				}
				env += c.env.size();
				imageChars += codePoints(c.image);
			}
			labels += d.metadata.labels.size() + d.spec.template.metadata.labels.size();
			if (d.spec.paused)
				paused++;
			numsum += bits(d.spec.minReadyRatio);
		}
		return String.format("check-typed: %d %d %d %d %d %d %d %d %d %016x", ds.size(), replicas, containers, ports,
			portSum, env, imageChars, labels, paused, numsum);
	}
}
