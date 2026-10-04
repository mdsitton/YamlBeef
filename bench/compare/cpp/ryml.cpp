// rapidyaml (biojppm/rapidyaml 0.16.0, the single-header release) harness:
//   bin/ryml <tree|typed|emit|roundtrip|preserve|suite> <input> <min-samples>
//   tree       parse_in_arena (the input copied into the tree's arena, then parsed in place there) with
//              one reused ryml::Parser (its documented usage) into a new ryml::Tree per stream, then the
//              tree destroyed. Every document of a stream is in one tree. Aliases stay references (the
//              check line resolves them on a copy: Tree::resolve)
//   typed      as tree, then every document read into the Deployment structs (cpp/deployment.h) with
//              the tree API and ryml's `>>` conversions (ryml has no reflection-based mapping)
//   emit       emitrs_yaml of the trees parsed (untimed) from the input, into a reused std::string per
//              stream
//   roundtrip  parse + emit
//   preserve   the same as roundtrip: ryml keeps scalar and container styles, but not comments, so
//              `identical` says whether the output equals the input byte for byte
//   suite      the yaml-test-suite protocol (../suite.py): accept/reject only (no event API in the
//              single header's tree parser)
// Errors are turned into C++ exceptions by callbacks set with ryml::set_callbacks (the default ones
// abort). Check: tree prints check-text; typed check-typed; emit, roundtrip and preserve check-text
// of the emitted text parsed again.
#define RYML_SINGLE_HDR_DEFINE_NOW
#include "ryml_all.hpp"
#include <stdexcept>
#include <string>
#include <vector>

extern "C" {
#include "bench.h"
}
#include "deployment.h"

using ryml::csubstr;
using ryml::id_type;
using ryml::Tree;

struct yaml_error : std::runtime_error
{
	using std::runtime_error::runtime_error;
};

static void error_basic(csubstr msg, ryml::ErrorDataBasic const &, void *)
{
	throw yaml_error(std::string(msg.str, msg.len));
}
static void error_parse(csubstr msg, ryml::ErrorDataParse const &, void *)
{
	throw yaml_error(std::string(msg.str, msg.len));
}
static void error_visit(csubstr msg, ryml::ErrorDataVisit const &, void *)
{
	throw yaml_error(std::string(msg.str, msg.len));
}

static inputs_t in;
static ryml::EventHandlerTree *handler;
static ryml::Parser *parser;

static void parse(const bench_doc_t &doc, Tree *t)
{
	ryml::parse_in_arena(parser, csubstr(doc.data, doc.size), t);
}

// ---- check-text ----

static void scalar(csubstr s, bool plain, text_check_t *c)
{
	c->scalars++;
	if (plain && null_text(s.str, s.len))
		c->nulls++;
	else
		c->chars += utf8_chars(s.str, s.len);
}

static bool key_plain(const Tree &t, id_type id)
{
	return !t.is_key_quoted(id) && !t.is_key_literal(id) && !t.is_key_folded(id);
}

static bool val_plain(const Tree &t, id_type id)
{
	return !t.is_val_quoted(id) && !t.is_val_literal(id) && !t.is_val_folded(id);
}

static void walk_value(const Tree &t, id_type id, text_check_t *c)
{
	if (t.is_map(id))
	{
		c->maps++;
		for (id_type ch = t.first_child(id); ch != ryml::NONE; ch = t.next_sibling(ch))
		{
			scalar(t.key(ch), key_plain(t, ch), c);
			walk_value(t, ch, c);
		}
	}
	else if (t.is_seq(id))
	{
		c->seqs++;
		for (id_type ch = t.first_child(id); ch != ryml::NONE; ch = t.next_sibling(ch))
			walk_value(t, ch, c);
	}
	else
		scalar(t.has_val(id) ? t.val(id) : csubstr(), t.has_val(id) && val_plain(t, id), c);
}

static void tree_check(const Tree &parsed, text_check_t *c)
{
	Tree t = parsed; // resolve the references on a copy
	t.resolve();
	id_type root = t.root_id();
	if (t.is_stream(root))
	{
		for (id_type d = t.first_child(root); d != ryml::NONE; d = t.next_sibling(d))
		{
			c->docs++;
			walk_value(t, d, c);
		}
	}
	else
	{
		c->docs++;
		walk_value(t, root, c);
	}
}

static void op_tree(void *)
{
	for (int i = 0; i < in.count; i++)
	{
		Tree t;
		parse(in.docs[i], &t);
	}
}

// ---- typed ----

static id_type child(const Tree &t, id_type id, const char *key)
{
	return t.find_child(id, csubstr(key, strlen(key)));
}

static id_type need(const Tree &t, id_type id, const char *key)
{
	id_type ch = child(t, id, key);
	if (ch == ryml::NONE)
		throw yaml_error(std::string("missing ") + key);
	return ch;
}

static std::string str(const Tree &t, id_type id)
{
	csubstr v = t.val(id);
	return std::string(v.str, v.len);
}

template<class T> static T num(const Tree &t, id_type id)
{
	T x;
	t.cref(id).load(&x);
	return x;
}

static void read_map(const Tree &t, id_type id, std::map<std::string, std::string> &out)
{
	if (id == ryml::NONE)
		return;
	for (id_type ch = t.first_child(id); ch != ryml::NONE; ch = t.next_sibling(ch))
		out.emplace(std::string(t.key(ch).str, t.key(ch).len), str(t, ch));
}

static void read_metadata(const Tree &t, id_type id, Metadata &m)
{
	id_type ch;
	if ((ch = child(t, id, "name")) != ryml::NONE)
		m.name = str(t, ch);
	if ((ch = child(t, id, "namespace")) != ryml::NONE)
		m.namespace_ = str(t, ch);
	read_map(t, child(t, id, "labels"), m.labels);
	read_map(t, child(t, id, "annotations"), m.annotations);
}

static void read_resources(const Tree &t, id_type id, ResourceList &r)
{
	r.cpu = str(t, need(t, id, "cpu"));
	r.memory = str(t, need(t, id, "memory"));
}

static Container read_container(const Tree &t, id_type id)
{
	Container c;
	c.name = str(t, need(t, id, "name"));
	c.image = str(t, need(t, id, "image"));
	c.imagePullPolicy = str(t, need(t, id, "imagePullPolicy"));
	id_type ch;
	if ((ch = child(t, id, "args")) != ryml::NONE)
		for (id_type a = t.first_child(ch); a != ryml::NONE; a = t.next_sibling(a))
			c.args.push_back(str(t, a));
	if ((ch = child(t, id, "ports")) != ryml::NONE)
		for (id_type p = t.first_child(ch); p != ryml::NONE; p = t.next_sibling(p))
			c.ports.push_back({str(t, need(t, p, "name")), num<int64_t>(t, need(t, p, "containerPort")),
				str(t, need(t, p, "protocol"))});
	if ((ch = child(t, id, "env")) != ryml::NONE)
		for (id_type e = t.first_child(ch); e != ryml::NONE; e = t.next_sibling(e))
			c.env.push_back({str(t, need(t, e, "name")), str(t, need(t, e, "value"))});
	id_type res = need(t, id, "resources");
	read_resources(t, need(t, res, "limits"), c.resources.limits);
	read_resources(t, need(t, res, "requests"), c.resources.requests);
	return c;
}

static Deployment read_deployment(const Tree &t, id_type id)
{
	Deployment d;
	d.apiVersion = str(t, need(t, id, "apiVersion"));
	d.kind = str(t, need(t, id, "kind"));
	read_metadata(t, need(t, id, "metadata"), d.metadata);
	id_type spec = need(t, id, "spec"), ch;
	d.spec.replicas = num<int64_t>(t, need(t, spec, "replicas"));
	d.spec.minReadyRatio = num<double>(t, need(t, spec, "minReadyRatio"));
	d.spec.paused = num<bool>(t, need(t, spec, "paused"));
	if ((ch = child(t, spec, "revisionHistoryLimit")) != ryml::NONE)
		d.spec.revisionHistoryLimit = num<int64_t>(t, ch);
	read_map(t, need(t, need(t, spec, "selector"), "matchLabels"), d.spec.matchLabels);
	id_type strategy = need(t, spec, "strategy");
	d.spec.strategy.type = str(t, need(t, strategy, "type"));
	if ((ch = child(t, strategy, "rollingUpdate")) != ryml::NONE)
	{
		d.spec.strategy.hasRollingUpdate = true;
		d.spec.strategy.rollingUpdate.maxSurge = str(t, need(t, ch, "maxSurge"));
		d.spec.strategy.rollingUpdate.maxUnavailable = str(t, need(t, ch, "maxUnavailable"));
	}
	id_type tmpl = need(t, spec, "template");
	read_metadata(t, need(t, tmpl, "metadata"), d.spec.template_.metadata);
	id_type pod = need(t, tmpl, "spec");
	PodSpec &p = d.spec.template_.spec;
	if ((ch = child(t, pod, "serviceAccountName")) != ryml::NONE)
		p.serviceAccountName = str(t, ch);
	read_map(t, child(t, pod, "nodeSelector"), p.nodeSelector);
	id_type cs = need(t, pod, "containers");
	for (id_type c = t.first_child(cs); c != ryml::NONE; c = t.next_sibling(c))
		p.containers.push_back(read_container(t, c));
	if ((ch = child(t, pod, "volumes")) != ryml::NONE)
		for (id_type v = t.first_child(ch); v != ryml::NONE; v = t.next_sibling(v))
		{
			Volume vol;
			vol.name = str(t, need(t, v, "name"));
			id_type cm = child(t, v, "configMap");
			if (cm != ryml::NONE)
			{
				vol.hasConfigMap = true;
				vol.configMapName = str(t, need(t, cm, "name"));
			}
			p.volumes.push_back(vol);
		}
	return d;
}

static std::vector<Deployment> typed_pass()
{
	std::vector<Deployment> out;
	for (int i = 0; i < in.count; i++)
	{
		Tree t;
		parse(in.docs[i], &t);
		id_type root = t.root_id();
		if (t.is_stream(root))
			for (id_type d = t.first_child(root); d != ryml::NONE; d = t.next_sibling(d))
				out.push_back(read_deployment(t, d));
		else
			out.push_back(read_deployment(t, root));
	}
	return out;
}

static void op_typed(void *)
{
	std::vector<Deployment> ds = typed_pass();
	if (ds.empty())
		exit(1);
}

// ---- emitting ----

static std::vector<Tree> trees;
static std::vector<std::string> outputs;

static void op_emit(void *)
{
	for (int i = 0; i < in.count; i++)
		ryml::emitrs_yaml(trees[i], &outputs[i]);
}

static void op_roundtrip(void *)
{
	for (int i = 0; i < in.count; i++)
	{
		Tree t;
		parse(in.docs[i], &t);
		ryml::emitrs_yaml(t, &outputs[i]);
	}
}

static long output_bytes()
{
	long n = 0;
	for (auto &s : outputs)
		n += (long)s.size();
	return n;
}

static void check_outputs()
{
	text_check_t c = {};
	if (const char *dump = getenv("BENCH_DUMP")) // debugging: the emitted text, streams separated by NUL
		if (FILE *f = fopen(dump, "wb"))
		{
			for (size_t i = 0; i < outputs.size(); i++)
				fwrite(outputs[i].c_str(), 1, outputs[i].size() + (i + 1 < outputs.size()), f);
			fclose(f);
		}
	for (auto &s : outputs)
	{
		Tree t;
		bench_doc_t d = {(char *)s.data(), s.size()};
		parse(d, &t);
		tree_check(t, &c);
	}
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
			Tree t;
			bench_doc_t d = {data, (size_t)size};
			parse(d, &t);
		}
		catch (const yaml_error &)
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
	ryml::Callbacks cb;
	cb.set_error_basic(error_basic).set_error_parse(error_parse).set_error_visit(error_visit);
	ryml::set_callbacks(cb);
	handler = new ryml::EventHandlerTree();
	parser = new ryml::Parser(handler);
	const char *modes = "tree|typed|emit|roundtrip|preserve|suite";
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
		if (strcmp(mode, "tree") == 0)
		{
			text_check_t c = {};
			for (int i = 0; i < in.count; i++)
			{
				Tree t;
				parse(in.docs[i], &t);
				tree_check(t, &c);
			}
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
			trees.resize(in.count);
			for (int i = 0; i < in.count; i++)
				parse(in.docs[i], &trees[i]);
			op_emit(NULL);
			check_outputs();
			bytes = output_bytes();
			m = measure(op_emit, NULL, n);
		}
		else if (strcmp(mode, "roundtrip") == 0 || strcmp(mode, "preserve") == 0)
		{
			op_roundtrip(NULL);
			check_outputs();
			if (strcmp(mode, "preserve") == 0)
			{
				int identical = 1;
				for (int i = 0; i < in.count; i++)
					identical &= outputs[i].size() == in.docs[i].size &&
						memcmp(outputs[i].data(), in.docs[i].data, in.docs[i].size) == 0;
				printf("identical: %d\n", identical);
			}
			m = measure(op_roundtrip, NULL, n);
		}
		else if (strcmp(mode, "events") == 0 || strcmp(mode, "native") == 0)
			return 3;
		else
			return usage(argv[0], modes);
	}
	catch (const yaml_error &e)
	{
		printf("error: %s\n", e.what());
		return 1;
	}
	print_result(m, bytes);
	return 0;
}
