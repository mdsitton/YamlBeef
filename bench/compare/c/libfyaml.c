// libfyaml (pantoniou/libfyaml 0.9.6) harness:
//   bin/libfyaml <events|tree|emit|roundtrip|preserve|suite> <input> <min-samples>
//   events     fy_parser_parse over every stream, every event visited and freed
//   tree       fy_parse_load_document: every document of every stream into an fy_document (scalar text
//              and style kept, aliases kept as alias nodes), then fy_parse_document_destroy
//   emit       the documents loaded (untimed) from the input, written with one fy_emit_to_string emitter
//              per stream (fy_emit_document for each document; FYECF_DEFAULT: original block/flow
//              modes, unlimited width), then the string freed
//   roundtrip  fy_parser_parse straight into fy_emit_event_from_parser, event by event
//   preserve   as tree + emit, with comment parsing (FYPCF_PARSE_COMMENTS, experimental) and
//              FYECF_OUTPUT_COMMENTS; prints whether the output equals the input byte for byte
//   suite      the yaml-test-suite protocol (../suite.py), with events
// Check: events, emit, roundtrip and preserve print check-events (the emitted text parsed again);
// tree prints check-text (aliases resolved with fy_node_resolve_alias for the count only).
#include "bench.h"
#include <libfyaml.h>

static inputs_t in;

static struct fy_parser *parser_new(const char *data, size_t size, bool comments)
{
	struct fy_parse_cfg cfg;
	memset(&cfg, 0, sizeof cfg);
	cfg.flags = FYPCF_QUIET | (comments ? FYPCF_PARSE_COMMENTS : 0);
	struct fy_parser *fyp = fy_parser_create(&cfg);
	if (!fyp || fy_parser_set_string(fyp, data, size) != 0)
		exit(1);
	return fyp;
}

// ---- events ----

static int events_pass(const char *data, size_t size, events_check_t *c)
{
	struct fy_parser *fyp = parser_new(data, size, false);
	struct fy_event *fye;
	while ((fye = fy_parser_parse(fyp)) != NULL)
	{
		switch (fye->type)
		{
		case FYET_DOCUMENT_START: c->docs++; break;
		case FYET_MAPPING_START: c->maps++; break;
		case FYET_SEQUENCE_START: c->seqs++; break;
		case FYET_ALIAS: c->aliases++; break;
		case FYET_SCALAR:
		{
			size_t len;
			const char *text = fy_token_get_text(fye->scalar.value, &len);
			if (!text)
				text = "", len = 0;
			c->scalars++;
			if (fy_token_scalar_style(fye->scalar.value) == FYSS_PLAIN && null_text(text, len))
				c->nulls++;
			else
				c->chars += utf8_chars(text, len);
			break;
		}
		default: break;
		}
		fy_parser_event_free(fyp, fye);
	}
	int ok = !fy_parser_get_stream_error(fyp);
	fy_parser_destroy(fyp);
	return ok;
}

static void op_events(void *ctx)
{
	events_check_t *c = (events_check_t *)ctx;
	for (int i = 0; i < in.count; i++)
		if (!events_pass(in.docs[i].data, in.docs[i].size, c))
			exit(1);
}

// ---- tree ----

static void walk(struct fy_node *fyn, text_check_t *c)
{
	if (fy_node_is_alias(fyn))
	{
		struct fy_node *target = fy_node_resolve_alias(fyn);
		if (!target)
			exit(1);
		walk(target, c);
		return;
	}
	void *iter = NULL;
	switch (fy_node_get_type(fyn))
	{
	case FYNT_SCALAR:
	{
		size_t len;
		const char *text = fy_node_get_scalar(fyn, &len);
		if (!text)
			text = "", len = 0;
		c->scalars++;
		if (fy_node_get_style(fyn) == FYNS_PLAIN && null_text(text, len))
			c->nulls++;
		else
			c->chars += utf8_chars(text, len);
		break;
	}
	case FYNT_SEQUENCE:
	{
		c->seqs++;
		struct fy_node *item;
		while ((item = fy_node_sequence_iterate(fyn, &iter)) != NULL)
			walk(item, c);
		break;
	}
	case FYNT_MAPPING:
	{
		c->maps++;
		struct fy_node_pair *pair;
		while ((pair = fy_node_mapping_iterate(fyn, &iter)) != NULL)
		{
			struct fy_node *k = fy_node_pair_key(pair), *v = fy_node_pair_value(pair);
			if (k)
				walk(k, c);
			else
			{
				c->scalars++;
				c->nulls++;
			}
			if (v)
				walk(v, c);
			else
			{
				c->scalars++;
				c->nulls++;
			}
		}
		break;
	}
	}
}

// The documents of one stream
typedef struct
{
	struct fy_parser *fyp;
	struct fy_document **docs;
	int count;
} loaded_t;

static loaded_t load(const char *data, size_t size, bool comments)
{
	loaded_t l = {0};
	int capacity = 8;
	l.docs = (struct fy_document **)malloc(sizeof(void *) * capacity);
	l.fyp = parser_new(data, size, comments);
	struct fy_document *fyd;
	while ((fyd = fy_parse_load_document(l.fyp)) != NULL)
	{
		if (l.count == capacity)
		{
			capacity *= 2;
			l.docs = (struct fy_document **)realloc(l.docs, sizeof(void *) * capacity);
		}
		l.docs[l.count++] = fyd;
	}
	if (fy_parser_get_stream_error(l.fyp))
	{
		fprintf(stderr, "parse error\n");
		exit(1);
	}
	return l;
}

static void unload(loaded_t *l)
{
	for (int i = 0; i < l->count; i++)
		fy_parse_document_destroy(l->fyp, l->docs[i]);
	fy_parser_destroy(l->fyp);
	free(l->docs);
}

static void op_tree(void *ctx)
{
	(void)ctx;
	for (int i = 0; i < in.count; i++)
	{
		loaded_t l = load(in.docs[i].data, in.docs[i].size, false);
		unload(&l);
	}
}

// ---- emitting ----

typedef struct
{
	char *data;
	size_t size;
} string_t;

static loaded_t *loaded;
static string_t *outputs;
static enum fy_emitter_cfg_flags emit_flags = FYECF_DEFAULT;

static void emit_one(const loaded_t *l, string_t *out)
{
	struct fy_emitter *emit = fy_emit_to_string(emit_flags);
	for (int d = 0; d < l->count; d++)
		if (fy_emit_document(emit, l->docs[d]) != 0)
			exit(1);
	free(out->data);
	out->data = fy_emit_to_string_collect(emit, &out->size);
	fy_emitter_destroy(emit);
	if (!out->data)
		exit(1);
}

static void op_emit(void *ctx)
{
	(void)ctx;
	for (int i = 0; i < in.count; i++)
		emit_one(&loaded[i], &outputs[i]);
}

static void op_preserve(void *ctx)
{
	(void)ctx;
	for (int i = 0; i < in.count; i++)
	{
		loaded_t l = load(in.docs[i].data, in.docs[i].size, true);
		emit_one(&l, &outputs[i]);
		unload(&l);
	}
}

static void roundtrip_one(const char *data, size_t size, string_t *out)
{
	struct fy_parser *fyp = parser_new(data, size, false);
	struct fy_emitter *emit = fy_emit_to_string(FYECF_DEFAULT);
	struct fy_event *fye;
	while ((fye = fy_parser_parse(fyp)) != NULL)
		if (fy_emit_event_from_parser(emit, fyp, fye) != 0)
			exit(1);
	if (fy_parser_get_stream_error(fyp))
		exit(1);
	free(out->data);
	out->data = fy_emit_to_string_collect(emit, &out->size);
	fy_emitter_destroy(emit);
	fy_parser_destroy(fyp);
	if (!out->data)
		exit(1);
}

static void op_roundtrip(void *ctx)
{
	(void)ctx;
	for (int i = 0; i < in.count; i++)
		roundtrip_one(in.docs[i].data, in.docs[i].size, &outputs[i]);
}

static long output_bytes(void)
{
	long n = 0;
	for (int i = 0; i < in.count; i++)
		n += outputs[i].size;
	return n;
}

static void check_outputs(void)
{
	events_check_t c = {0};
	const char *dump = getenv("BENCH_DUMP"); // debugging: the emitted text, streams separated by NUL
	if (dump)
	{
		FILE *f = fopen(dump, "wb");
		for (int i = 0; f && i < in.count; i++)
			fwrite(outputs[i].data, 1, outputs[i].size + (i + 1 < in.count), f);
		if (f)
			fclose(f);
	}
	for (int i = 0; i < in.count; i++)
		if (!events_pass(outputs[i].data, outputs[i].size, &c))
		{
			fprintf(stderr, "the emitted text does not parse\n");
			exit(1);
		}
	print_events_check(&c);
}

// ---- suite ----

static void print_token(const char *prefix, struct fy_token *t)
{
	if (!t)
		return;
	size_t len;
	const char *text = fy_token_get_text(t, &len);
	if (text)
		printf("%s%.*s", prefix, (int)len, text);
}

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
		struct fy_parser *fyp = parser_new(data, size, false);
		struct fy_event *fye;
		while ((fye = fy_parser_parse(fyp)) != NULL)
		{
			switch (fye->type)
			{
			case FYET_STREAM_START: puts("+STR"); break;
			case FYET_STREAM_END: puts("-STR"); break;
			case FYET_DOCUMENT_START: puts(fy_document_event_is_implicit(fye) ? "+DOC" : "+DOC ---"); break;
			case FYET_DOCUMENT_END: puts(fy_document_event_is_implicit(fye) ? "-DOC" : "-DOC ..."); break;
			case FYET_MAPPING_START:
				printf("+MAP%s", fy_event_get_node_style(fye) == FYNS_FLOW ? " {}" : "");
				print_token(" &", fye->mapping_start.anchor);
				if (fye->mapping_start.tag)
				{
					print_token(" <", fye->mapping_start.tag);
					putchar('>');
				}
				putchar('\n');
				break;
			case FYET_SEQUENCE_START:
				printf("+SEQ%s", fy_event_get_node_style(fye) == FYNS_FLOW ? " []" : "");
				print_token(" &", fye->sequence_start.anchor);
				if (fye->sequence_start.tag)
				{
					print_token(" <", fye->sequence_start.tag);
					putchar('>');
				}
				putchar('\n');
				break;
			case FYET_MAPPING_END: puts("-MAP"); break;
			case FYET_SEQUENCE_END: puts("-SEQ"); break;
			case FYET_ALIAS:
				print_token("=ALI *", fye->alias.anchor);
				putchar('\n');
				break;
			case FYET_SCALAR:
			{
				fputs("=VAL", stdout);
				print_token(" &", fye->scalar.anchor);
				if (fye->scalar.tag)
				{
					print_token(" <", fye->scalar.tag);
					putchar('>');
				}
				char style = ':';
				switch (fy_token_scalar_style(fye->scalar.value))
				{
				case FYSS_SINGLE_QUOTED: style = '\''; break;
				case FYSS_DOUBLE_QUOTED: style = '"'; break;
				case FYSS_LITERAL: style = '|'; break;
				case FYSS_FOLDED: style = '>'; break;
				default: break;
				}
				printf(" %c", style);
				size_t len;
				const char *text = fy_token_get_text(fye->scalar.value, &len);
				if (text)
					suite_escaped(stdout, text, len);
				putchar('\n');
				break;
			}
			default: break;
			}
			fy_parser_event_free(fyp, fye);
		}
		int ok = !fy_parser_get_stream_error(fyp);
		fy_parser_destroy(fyp);
		free(data);
		puts(ok ? "+++ ok" : "+++ error");
		fflush(stdout);
	}
	return 0;
}

int main(int argc, char **argv)
{
	const char *modes = "events|tree|emit|roundtrip|preserve|suite";
	if (argc >= 3 && strcmp(argv[1], "suite") == 0)
		return suite(argv[2]);
	if (argc < 4)
		return usage(argv[0], modes);
	const char *mode = argv[1];
	int n = atoi(argv[3]);
	in = read_inputs(argv[2]);
	outputs = (string_t *)calloc(in.count, sizeof(string_t));
	measurement_t m;
	long bytes = in.total;
	if (strcmp(mode, "events") == 0)
	{
		events_check_t c = {0};
		op_events(&c);
		print_events_check(&c);
		events_check_t scratch;
		m = measure(op_events, &scratch, n);
	}
	else if (strcmp(mode, "tree") == 0)
	{
		text_check_t c = {0};
		for (int i = 0; i < in.count; i++)
		{
			loaded_t l = load(in.docs[i].data, in.docs[i].size, false);
			for (int d = 0; d < l.count; d++)
			{
				c.docs++;
				struct fy_node *root = fy_document_root(l.docs[d]);
				if (root)
					walk(root, &c);
				else
				{
					c.scalars++;
					c.nulls++;
				}
			}
			unload(&l);
		}
		print_text_check(&c);
		m = measure(op_tree, NULL, n);
	}
	else if (strcmp(mode, "emit") == 0)
	{
		loaded = (loaded_t *)malloc(sizeof(loaded_t) * in.count);
		for (int i = 0; i < in.count; i++)
			loaded[i] = load(in.docs[i].data, in.docs[i].size, false);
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
	else if (strcmp(mode, "preserve") == 0)
	{
		emit_flags = (enum fy_emitter_cfg_flags)(FYECF_DEFAULT | FYECF_OUTPUT_COMMENTS);
		op_preserve(NULL);
		check_outputs();
		int identical = 1;
		for (int i = 0; i < in.count; i++)
			identical &= outputs[i].size == in.docs[i].size && memcmp(outputs[i].data, in.docs[i].data, outputs[i].size) == 0;
		printf("identical: %d\n", identical);
		m = measure(op_preserve, NULL, n);
	}
	else if (strcmp(mode, "typed") == 0 || strcmp(mode, "native") == 0)
		return 3;
	else
		return usage(argv[0], modes);
	print_result(m, bytes);
	return 0;
}
