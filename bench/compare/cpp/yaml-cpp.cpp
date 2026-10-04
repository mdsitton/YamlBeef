// yaml-cpp (jbeder/yaml-cpp 0.9.0) harness:
//   bin/yaml-cpp <events|tree|typed|emit|roundtrip|suite> <input> <min-samples>
// The input is read through a std::istream over the input buffer (a streambuf that does not copy it).
//   events     YAML::Parser::HandleNextDocument with an EventHandler that visits every event
//              (yaml-cpp reports null scalars through OnNull, without their text)
//   tree       YAML::LoadAll: every document into a YAML::Node (scalar text kept, plain null scalars
//              as Null nodes, aliases sharing their anchor's node), then released
//   typed      YAML::LoadAll, then every document read into the Deployment structs
//              (cpp/deployment.h) with Node::operator[] and as<T>() (yaml-cpp's documented way)
//   emit       YAML::Emitter << every document (BeginDoc before each) of the nodes loaded (untimed)
//   roundtrip  LoadAll + Emitter
//   suite      the yaml-test-suite protocol (../suite.py) with the event parser, accept/reject only:
//              yaml-cpp's events do not carry the scalar style or the text of nulls that test.event
//              needs
// Check: events prints check-events; tree and emit/roundtrip (the emitted text loaded again) check-text
// (Null nodes counted as nulls); typed check-typed.
#include <yaml-cpp/eventhandler.h>
#include <yaml-cpp/yaml.h>
#include <istream>
#include <streambuf>
#include <string>
#include <vector>

extern "C" {
#include "bench.h"
}
#include "deployment.h"

struct membuf : std::streambuf
{
	membuf(const char *p, size_t n)
	{
		char *b = const_cast<char *>(p);
		setg(b, b, b + n);
	}
};

static inputs_t in;

// ---- events ----

struct Counter : YAML::EventHandler
{
	events_check_t c = {};
	void OnDocumentStart(const YAML::Mark &) override { c.docs++; }
	void OnDocumentEnd() override {}
	void OnNull(const YAML::Mark &, YAML::anchor_t) override
	{
		c.scalars++;
		c.nulls++;
	}
	void OnAlias(const YAML::Mark &, YAML::anchor_t) override { c.aliases++; }
	void OnScalar(const YAML::Mark &, const std::string &tag, YAML::anchor_t, const std::string &value) override
	{
		c.scalars++;
		if (tag == "?" && null_text(value.data(), value.size()))
			c.nulls++;
		else
			c.chars += utf8_chars(value.data(), value.size());
	}
	void OnSequenceStart(const YAML::Mark &, const std::string &, YAML::anchor_t, YAML::EmitterStyle::value) override
	{
		c.seqs++;
	}
	void OnSequenceEnd() override {}
	void OnMapStart(const YAML::Mark &, const std::string &, YAML::anchor_t, YAML::EmitterStyle::value) override
	{
		c.maps++;
	}
	void OnMapEnd() override {}
};

static void events_pass(const char *data, size_t size, Counter &h)
{
	membuf buf(data, size);
	std::istream is(&buf);
	YAML::Parser parser(is);
	while (parser.HandleNextDocument(h))
	{
	}
}

static void op_events(void *ctx)
{
	Counter *h = (Counter *)ctx;
	for (int i = 0; i < in.count; i++)
		events_pass(in.docs[i].data, in.docs[i].size, *h);
}

// ---- tree ----

static std::vector<YAML::Node> load(const char *data, size_t size)
{
	membuf buf(data, size);
	std::istream is(&buf);
	return YAML::LoadAll(is);
}

static void walk(const YAML::Node &n, text_check_t *c)
{
	switch (n.Type())
	{
	case YAML::NodeType::Null:
		c->scalars++;
		c->nulls++;
		break;
	case YAML::NodeType::Scalar:
	{
		const std::string &s = n.Scalar();
		c->scalars++;
		if (n.Tag() == "?" && null_text(s.data(), s.size()))
			c->nulls++;
		else
			c->chars += utf8_chars(s.data(), s.size());
		break;
	}
	case YAML::NodeType::Sequence:
		c->seqs++;
		for (const auto &item : n)
			walk(item, c);
		break;
	case YAML::NodeType::Map:
		c->maps++;
		for (const auto &kv : n)
		{
			walk(kv.first, c);
			walk(kv.second, c);
		}
		break;
	default: break;
	}
}

static void op_tree(void *)
{
	for (int i = 0; i < in.count; i++)
		load(in.docs[i].data, in.docs[i].size);
}

// ---- typed ----

static void read_map(const YAML::Node &n, std::map<std::string, std::string> &out)
{
	if (!n)
		return;
	for (const auto &kv : n)
		out.emplace(kv.first.as<std::string>(), kv.second.as<std::string>());
}

static void read_metadata(const YAML::Node &n, Metadata &m)
{
	if (auto x = n["name"])
		m.name = x.as<std::string>();
	if (auto x = n["namespace"])
		m.namespace_ = x.as<std::string>();
	read_map(n["labels"], m.labels);
	read_map(n["annotations"], m.annotations);
}

static Deployment read_deployment(const YAML::Node &n)
{
	Deployment d;
	d.apiVersion = n["apiVersion"].as<std::string>();
	d.kind = n["kind"].as<std::string>();
	read_metadata(n["metadata"], d.metadata);
	const YAML::Node spec = n["spec"];
	d.spec.replicas = spec["replicas"].as<int64_t>();
	d.spec.minReadyRatio = spec["minReadyRatio"].as<double>();
	d.spec.paused = spec["paused"].as<bool>();
	if (auto x = spec["revisionHistoryLimit"])
		d.spec.revisionHistoryLimit = x.as<int64_t>();
	read_map(spec["selector"]["matchLabels"], d.spec.matchLabels);
	const YAML::Node strategy = spec["strategy"];
	d.spec.strategy.type = strategy["type"].as<std::string>();
	if (auto ru = strategy["rollingUpdate"])
	{
		d.spec.strategy.hasRollingUpdate = true;
		d.spec.strategy.rollingUpdate.maxSurge = ru["maxSurge"].as<std::string>();
		d.spec.strategy.rollingUpdate.maxUnavailable = ru["maxUnavailable"].as<std::string>();
	}
	const YAML::Node tmpl = spec["template"];
	read_metadata(tmpl["metadata"], d.spec.template_.metadata);
	const YAML::Node pod = tmpl["spec"];
	PodSpec &p = d.spec.template_.spec;
	if (auto x = pod["serviceAccountName"])
		p.serviceAccountName = x.as<std::string>();
	read_map(pod["nodeSelector"], p.nodeSelector);
	for (const auto &cn : pod["containers"])
	{
		Container c;
		c.name = cn["name"].as<std::string>();
		c.image = cn["image"].as<std::string>();
		c.imagePullPolicy = cn["imagePullPolicy"].as<std::string>();
		if (auto args = cn["args"])
			for (const auto &a : args)
				c.args.push_back(a.as<std::string>());
		if (auto ports = cn["ports"])
			for (const auto &pn : ports)
				c.ports.push_back({pn["name"].as<std::string>(), pn["containerPort"].as<int64_t>(),
					pn["protocol"].as<std::string>()});
		if (auto env = cn["env"])
			for (const auto &en : env)
				c.env.push_back({en["name"].as<std::string>(), en["value"].as<std::string>()});
		const YAML::Node res = cn["resources"];
		c.resources.limits = {res["limits"]["cpu"].as<std::string>(), res["limits"]["memory"].as<std::string>()};
		c.resources.requests = {res["requests"]["cpu"].as<std::string>(), res["requests"]["memory"].as<std::string>()};
		p.containers.push_back(std::move(c));
	}
	if (auto vols = pod["volumes"])
		for (const auto &vn : vols)
		{
			Volume v;
			v.name = vn["name"].as<std::string>();
			if (auto cm = vn["configMap"])
			{
				v.hasConfigMap = true;
				v.configMapName = cm["name"].as<std::string>();
			}
			p.volumes.push_back(v);
		}
	return d;
}

static std::vector<Deployment> typed_pass()
{
	std::vector<Deployment> out;
	for (int i = 0; i < in.count; i++)
		for (const YAML::Node &doc : load(in.docs[i].data, in.docs[i].size))
			out.push_back(read_deployment(doc));
	return out;
}

static void op_typed(void *)
{
	if (typed_pass().empty())
		exit(1);
}

// ---- emitting ----

static std::vector<std::vector<YAML::Node>> loaded;
static std::vector<std::string> outputs;

static void emit_one(const std::vector<YAML::Node> &docs, std::string &out)
{
	YAML::Emitter e;
	for (const YAML::Node &d : docs)
		e << YAML::BeginDoc << d;
	if (!e.good())
	{
		fprintf(stderr, "emitter error: %s\n", e.GetLastError().c_str());
		exit(1);
	}
	out.assign(e.c_str(), e.size());
}

static void op_emit(void *)
{
	for (int i = 0; i < in.count; i++)
		emit_one(loaded[i], outputs[i]);
}

static void op_roundtrip(void *)
{
	for (int i = 0; i < in.count; i++)
		emit_one(load(in.docs[i].data, in.docs[i].size), outputs[i]);
}

static long output_bytes()
{
	long n = 0;
	for (auto &s : outputs)
		n += (long)s.size();
	return n;
}

static void tree_check(const char *data, size_t size, text_check_t *c)
{
	for (const YAML::Node &d : load(data, size))
	{
		c->docs++;
		walk(d, c);
	}
}

static void check_outputs()
{
	text_check_t c = {};
	for (auto &s : outputs)
		tree_check(s.data(), s.size(), &c);
	print_text_check(&c);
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
		bool ok = true;
		try
		{
			Counter h;
			events_pass(data, size, h);
		}
		catch (const YAML::Exception &)
		{
			ok = false;
		}
		free(data);
		puts(ok ? "+++ ok" : "+++ error");
		fflush(stdout);
	}
	return 0;
}

int main(int argc, char **argv)
{
	const char *modes = "events|tree|typed|emit|roundtrip|suite";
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
	try
	{
		if (strcmp(mode, "events") == 0)
		{
			Counter h, scratch;
			op_events(&h);
			print_events_check(&h.c);
			m = measure(op_events, &scratch, n);
		}
		else if (strcmp(mode, "tree") == 0)
		{
			text_check_t c = {};
			for (int i = 0; i < in.count; i++)
				tree_check(in.docs[i].data, in.docs[i].size, &c);
			print_text_check(&c);
			m = measure(op_tree, NULL, n);
		}
		else if (strcmp(mode, "typed") == 0)
		{
			if (!is_deployments(argv[2]))
				return 3;
			print_typed_check(typed_pass());
			m = measure(op_typed, NULL, n);
		}
		else if (strcmp(mode, "emit") == 0)
		{
			for (int i = 0; i < in.count; i++)
				loaded.push_back(load(in.docs[i].data, in.docs[i].size));
			op_emit(NULL);
			check_outputs();
			bytes = output_bytes();
			m = measure(op_emit, NULL, n);
		}
		else if (strcmp(mode, "roundtrip") == 0)
		{
			op_roundtrip(NULL);
			check_outputs();
			m = measure(op_roundtrip, NULL, n);
		}
		else if (strcmp(mode, "native") == 0 || strcmp(mode, "preserve") == 0)
			return 3;
		else
			return usage(argv[0], modes);
	}
	catch (const YAML::Exception &e)
	{
		fprintf(stderr, "error: %s\n", e.what());
		return 1;
	}
	print_result(m, bytes);
	return 0;
}
