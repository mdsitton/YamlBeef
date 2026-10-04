// Glaze (stephenberry/glaze v9.0.0, its YAML reader and writer: glaze/yaml.hpp) harness:
//   bin/glaze <native|typed|emit|roundtrip|suite> <input> <min-samples>
// Glaze's YAML reader reads one document: it stops at the next document's `---` and reports in
// error_ctx::count how far it read. A stream is read as Glaze's own tests read one, one document at a
// time, resuming at that offset (read_stream below; `...` lines between documents are stepped over,
// and a remainder of blank and comment lines ends the stream). The
// documents Glaze cannot read (no merge keys, limited anchors on block collections, custom tags; its
// docs/yaml.md) make the input FAIL.
//   native     every document read into glz::generic (Glaze's generic value: null, double, string,
//              bool, array, ordered map), then released
//   typed      every document read into the Deployment structs through glz::meta (the model of
//              ../reference.py; copied into cpp/deployment.h's structs for the check, untimed)
//   emit       glz::write_yaml of every document of the values read (untimed), each after a `---`
//   roundtrip  read + write_yaml
//   suite      the yaml-test-suite protocol (../suite.py), accept/reject only: Glaze has no event API,
//              and its lowest-level complete API is the generic reader
// Check: native prints check-value (the YAML 1.2 Core line); typed check-typed; emit and roundtrip
// check-value of the emitted text read again.
#include "glaze/yaml.hpp"

#include <optional>
#include <string>
#include <string_view>
#include <vector>

extern "C" {
#include "bench.h"
}
#include "deployment.h"

static inputs_t in;

// ---- reading a stream ----

static bool at_line(std::string_view s, std::string_view marker)
{
	return s.substr(0, 3) == marker && (s.size() == 3 || s[3] == '\n' || s[3] == '\r' || s[3] == ' ' || s[3] == '\t');
}

// Whether only blank lines and comments are left
static bool blank(std::string_view s)
{
	bool comment = false;
	for (char c : s)
	{
		if (c == '\n' || c == '\r')
			comment = false;
		else if (comment || c == ' ' || c == '\t')
			continue;
		else if (c == '#')
			comment = true;
		else
			return false;
	}
	return true;
}

// Reads every document of a stream with `read(value, text)` into `out`; false on an error
template <class T, class Read>
static bool read_stream(const char *data, size_t size, std::vector<T> &out, Read read)
{
	std::string_view rest(data, size);
	while (true)
	{
		while (at_line(rest, "..."))
		{
			size_t nl = rest.find('\n');
			rest.remove_prefix(nl == std::string_view::npos ? rest.size() : nl + 1);
		}
		if (blank(rest))
			return true; // no further document (a stream of only comments has none)
		T &value = out.emplace_back();
		glz::error_ctx ec = read(value, rest);
		if (ec)
			return false;
		if (ec.count >= rest.size())
			return true;
		if (ec.count == 0)
			return false; // no progress: nothing a reader of one document can take
		rest.remove_prefix(ec.count);
	}
}

static bool read_values(const char *data, size_t size, std::vector<glz::generic> &out)
{
	return read_stream(data, size, out, [](glz::generic &v, std::string_view text) { return glz::read_yaml(v, text); });
}

// ---- native ----

static void count_value(const glz::generic &v, value_check_t *c)
{
	if (v.is_null())
		c->nulls++;
	else if (auto *b = v.get_if<bool>())
		*b ? c->trues++ : c->falses++;
	else if (auto *d = v.get_if<double>())
	{
		c->numbers++;
		c->numsum += num_bits(*d);
	}
	else if (auto *s = v.get_if<std::string>())
	{
		c->strings++;
		c->chars += utf8_chars(s->data(), s->size());
	}
	else if (auto *a = v.get_if<glz::generic::array_t>())
	{
		c->seqs++;
		for (const glz::generic &item : *a)
			count_value(item, c);
	}
	else if (auto *o = v.get_if<glz::generic::object_t>())
	{
		c->maps++;
		for (const auto &[key, value] : *o)
		{
			c->keys++;
			count_value(value, c);
		}
	}
	else
		c->others++;
}

static bool value_check(const char *data, size_t size, value_check_t *c)
{
	std::vector<glz::generic> docs;
	if (!read_values(data, size, docs))
		return false;
	for (const glz::generic &d : docs)
	{
		c->docs++;
		count_value(d, c);
	}
	return true;
}

static void op_native(void *)
{
	for (int i = 0; i < in.count; i++)
	{
		std::vector<glz::generic> docs;
		if (!read_values(in.docs[i].data, in.docs[i].size, docs))
			exit(1);
	}
}

// ---- typed: the Deployment model as Glaze reflects it ----

namespace gz
{
struct Metadata
{
	std::string name, namespace_;
	std::map<std::string, std::string> labels, annotations;
};
struct ContainerPort
{
	std::string name;
	int64_t containerPort = 0;
	std::string protocol;
};
struct EnvVar
{
	std::string name, value;
};
struct ResourceList
{
	std::string cpu, memory;
};
struct Resources
{
	ResourceList limits, requests;
};
struct Container
{
	std::string name, image, imagePullPolicy;
	std::vector<std::string> args;
	std::vector<ContainerPort> ports;
	std::vector<EnvVar> env;
	Resources resources;
};
struct ConfigMapRef
{
	std::string name;
};
struct Volume
{
	std::string name;
	std::optional<ConfigMapRef> configMap;
};
struct PodSpec
{
	std::string serviceAccountName;
	std::map<std::string, std::string> nodeSelector;
	std::vector<Container> containers;
	std::vector<Volume> volumes;
};
struct PodTemplate
{
	Metadata metadata;
	PodSpec spec;
};
struct Selector
{
	std::map<std::string, std::string> matchLabels;
};
struct RollingUpdate
{
	std::string maxSurge, maxUnavailable;
};
struct Strategy
{
	std::string type;
	std::optional<RollingUpdate> rollingUpdate;
};
struct DeploymentSpec
{
	int64_t replicas = 0;
	double minReadyRatio = 0;
	bool paused = false;
	int64_t revisionHistoryLimit = 0;
	Selector selector;
	Strategy strategy;
	PodTemplate template_;
};
struct Deployment
{
	std::string apiVersion, kind;
	Metadata metadata;
	DeploymentSpec spec;
};
}

// The two members whose YAML names are C++ keywords; every other name is reflected as it is
template <>
struct glz::meta<gz::Metadata>
{
	using T = gz::Metadata;
	static constexpr auto value = object("name", &T::name, "namespace", &T::namespace_, "labels", &T::labels,
		"annotations", &T::annotations);
};
template <>
struct glz::meta<gz::DeploymentSpec>
{
	using T = gz::DeploymentSpec;
	static constexpr auto value = object("replicas", &T::replicas, "minReadyRatio", &T::minReadyRatio, "paused",
		&T::paused, "revisionHistoryLimit", &T::revisionHistoryLimit, "selector", &T::selector, "strategy",
		&T::strategy, "template", &T::template_);
};

static bool read_deployments(const char *data, size_t size, std::vector<gz::Deployment> &out)
{
	return read_stream(data, size, out, [](gz::Deployment &d, std::string_view text) { return glz::read_yaml(d, text); });
}

static std::vector<gz::Deployment> typed_pass()
{
	std::vector<gz::Deployment> out;
	for (int i = 0; i < in.count; i++)
		if (!read_deployments(in.docs[i].data, in.docs[i].size, out))
			exit(1);
	return out;
}

static void op_typed(void *)
{
	if (typed_pass().empty())
		exit(1);
}

static Metadata to_check(const gz::Metadata &m)
{
	return {m.name, m.namespace_, m.labels, m.annotations};
}

// Glaze's structs copied into cpp/deployment.h's for its check line (untimed)
static std::vector<Deployment> to_check(const std::vector<gz::Deployment> &ds)
{
	std::vector<Deployment> out;
	for (const gz::Deployment &g : ds)
	{
		Deployment d;
		d.apiVersion = g.apiVersion;
		d.kind = g.kind;
		d.metadata = to_check(g.metadata);
		d.spec.replicas = g.spec.replicas;
		d.spec.minReadyRatio = g.spec.minReadyRatio;
		d.spec.paused = g.spec.paused;
		d.spec.revisionHistoryLimit = g.spec.revisionHistoryLimit;
		d.spec.matchLabels = g.spec.selector.matchLabels;
		d.spec.strategy.type = g.spec.strategy.type;
		if (g.spec.strategy.rollingUpdate)
		{
			d.spec.strategy.hasRollingUpdate = true;
			d.spec.strategy.rollingUpdate = {g.spec.strategy.rollingUpdate->maxSurge,
				g.spec.strategy.rollingUpdate->maxUnavailable};
		}
		d.spec.template_.metadata = to_check(g.spec.template_.metadata);
		const gz::PodSpec &gp = g.spec.template_.spec;
		PodSpec &p = d.spec.template_.spec;
		p.serviceAccountName = gp.serviceAccountName;
		p.nodeSelector = gp.nodeSelector;
		for (const gz::Container &gc : gp.containers)
		{
			Container c;
			c.name = gc.name;
			c.image = gc.image;
			c.imagePullPolicy = gc.imagePullPolicy;
			c.args = gc.args;
			for (const gz::ContainerPort &port : gc.ports)
				c.ports.push_back({port.name, port.containerPort, port.protocol});
			for (const gz::EnvVar &e : gc.env)
				c.env.push_back({e.name, e.value});
			c.resources.limits = {gc.resources.limits.cpu, gc.resources.limits.memory};
			c.resources.requests = {gc.resources.requests.cpu, gc.resources.requests.memory};
			p.containers.push_back(std::move(c));
		}
		for (const gz::Volume &gv : gp.volumes)
		{
			Volume v;
			v.name = gv.name;
			if (gv.configMap)
			{
				v.hasConfigMap = true;
				v.configMapName = gv.configMap->name;
			}
			p.volumes.push_back(v);
		}
		out.push_back(std::move(d));
	}
	return out;
}

// ---- emitting ----

static std::vector<std::vector<glz::generic>> loaded;
static std::vector<std::string> outputs;

static void emit_one(const std::vector<glz::generic> &docs, std::string &out)
{
	out.clear();
	std::string doc;
	for (const glz::generic &d : docs)
	{
		if (glz::write_yaml(d, doc))
		{
			fprintf(stderr, "write_yaml failed\n");
			exit(1);
		}
		out += "---\n";
		out += doc;
		if (!doc.empty() && doc.back() != '\n')
			out += '\n';
	}
}

static void op_emit(void *)
{
	for (int i = 0; i < in.count; i++)
		emit_one(loaded[i], outputs[i]);
}

static void op_roundtrip(void *)
{
	for (int i = 0; i < in.count; i++)
	{
		std::vector<glz::generic> docs;
		if (!read_values(in.docs[i].data, in.docs[i].size, docs))
			exit(1);
		emit_one(docs, outputs[i]);
	}
}

static long output_bytes()
{
	long n = 0;
	for (auto &s : outputs)
		n += (long)s.size();
	return n;
}

static bool check_outputs()
{
	value_check_t c = {};
	for (auto &s : outputs)
		if (!value_check(s.data(), s.size(), &c))
		{
			fprintf(stderr, "the emitted text does not read back\n");
			return false;
		}
	print_value_check(&c);
	return true;
}

// ---- suite ----

static int suite(const char *listfile)
{
	char **dirs;
	int n = suite_cases(listfile, &dirs);
	for (int i = 0; i < n; i++)
	{
		printf("=== %s\n", dirs[i]);
		fflush(stdout);
		long size;
		char *data = suite_read(dirs[i], &size);
		std::vector<glz::generic> docs;
		bool ok = read_values(data, (size_t)size, docs);
		free(data);
		puts(ok ? "+++ ok" : "+++ error");
		fflush(stdout);
	}
	return 0;
}

int main(int argc, char **argv)
{
	const char *modes = "native|typed|emit|roundtrip|suite";
	if (argc >= 3 && strcmp(argv[1], "suite") == 0)
		return suite(argv[2]);
	if (argc < 4)
		return usage(argv[0], modes);
	const char *mode = argv[1];
	int n = atoi(argv[3]);
	in = read_inputs(argv[2]);
	outputs.resize(in.count);
	measurement_t m;
	long bytes = in.total;
	if (strcmp(mode, "native") == 0)
	{
		value_check_t c = {};
		for (int i = 0; i < in.count; i++)
			if (!value_check(in.docs[i].data, in.docs[i].size, &c))
			{
				fprintf(stderr, "read_yaml failed\n");
				return 1;
			}
		print_value_check(&c);
		m = measure(op_native, NULL, n);
	}
	else if (strcmp(mode, "typed") == 0)
	{
		if (!is_deployments(argv[2]))
			return 3;
		print_typed_check(to_check(typed_pass()));
		m = measure(op_typed, NULL, n);
	}
	else if (strcmp(mode, "emit") == 0)
	{
		for (int i = 0; i < in.count; i++)
		{
			loaded.emplace_back();
			if (!read_values(in.docs[i].data, in.docs[i].size, loaded.back()))
				return 1;
		}
		op_emit(NULL);
		if (!check_outputs())
			return 1;
		bytes = output_bytes();
		m = measure(op_emit, NULL, n);
	}
	else if (strcmp(mode, "roundtrip") == 0)
	{
		op_roundtrip(NULL);
		if (!check_outputs())
			return 1;
		m = measure(op_roundtrip, NULL, n);
	}
	else if (strcmp(mode, "events") == 0 || strcmp(mode, "tree") == 0 || strcmp(mode, "preserve") == 0)
		return 3;
	else
		return usage(argv[0], modes);
	print_result(m, bytes);
	return 0;
}
