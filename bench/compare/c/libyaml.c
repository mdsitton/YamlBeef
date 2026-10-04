// libyaml (yaml/libyaml 0.2.5) harness: bin/libyaml <events|tree|emit|roundtrip|suite> <input> <min-samples>
//   events     yaml_parser_parse over every stream, every event visited and deleted
//   tree       yaml_parser_load: every document of every stream into a yaml_document_t (scalar text and
//              style kept, aliases resolved to the shared node), then yaml_document_delete
//   emit       libyaml has no tree that can be dumped more than once (yaml_emitter_dump destroys the
//              document it writes), so emit replays the input's events, recorded once outside the
//              timing: each run builds every event with yaml_*_event_initialize (with the style, tags,
//              anchors and implicit flags the parser reported) and feeds it to yaml_emitter_emit, into
//              a growing memory buffer (UTF-8 output, unicode on)
//   roundtrip  yaml_parser_parse straight into yaml_emitter_emit, event by event
//   suite      the yaml-test-suite protocol (../suite.py), with events
// Check: events, emit and roundtrip print check-events (emit/roundtrip over the emitted text parsed
// again); tree prints check-text.
#include "bench.h"
#include <yaml.h>

static inputs_t in;

// ---- events ----

static int events_pass(const char *data, size_t size, events_check_t *c)
{
	yaml_parser_t parser;
	yaml_event_t event;
	yaml_parser_initialize(&parser);
	yaml_parser_set_input_string(&parser, (const unsigned char *)data, size);
	int ok = 1;
	for (;;)
	{
		if (!yaml_parser_parse(&parser, &event))
		{
			ok = 0;
			break;
		}
		yaml_event_type_t type = event.type;
		switch (type)
		{
		case YAML_DOCUMENT_START_EVENT: c->docs++; break;
		case YAML_MAPPING_START_EVENT: c->maps++; break;
		case YAML_SEQUENCE_START_EVENT: c->seqs++; break;
		case YAML_ALIAS_EVENT: c->aliases++; break;
		case YAML_SCALAR_EVENT:
			c->scalars++;
			if (event.data.scalar.style == YAML_PLAIN_SCALAR_STYLE &&
				null_text((const char *)event.data.scalar.value, event.data.scalar.length))
				c->nulls++;
			else
				c->chars += utf8_chars((const char *)event.data.scalar.value, event.data.scalar.length);
			break;
		default: break;
		}
		yaml_event_delete(&event);
		if (type == YAML_STREAM_END_EVENT)
			break;
	}
	yaml_parser_delete(&parser);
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

static void walk(yaml_document_t *doc, yaml_node_t *node, text_check_t *c)
{
	switch (node->type)
	{
	case YAML_SCALAR_NODE:
		c->scalars++;
		if (node->data.scalar.style == YAML_PLAIN_SCALAR_STYLE &&
			null_text((const char *)node->data.scalar.value, node->data.scalar.length))
			c->nulls++;
		else
			c->chars += utf8_chars((const char *)node->data.scalar.value, node->data.scalar.length);
		break;
	case YAML_SEQUENCE_NODE:
		c->seqs++;
		for (yaml_node_item_t *it = node->data.sequence.items.start; it < node->data.sequence.items.top; it++)
			walk(doc, yaml_document_get_node(doc, *it), c);
		break;
	case YAML_MAPPING_NODE:
		c->maps++;
		for (yaml_node_pair_t *p = node->data.mapping.pairs.start; p < node->data.mapping.pairs.top; p++)
		{
			walk(doc, yaml_document_get_node(doc, p->key), c);
			walk(doc, yaml_document_get_node(doc, p->value), c);
		}
		break;
	default: break;
	}
}

// Loads every document of a stream; with c, walks each before deleting it. Returns 0 on an error.
static int tree_pass(const char *data, size_t size, text_check_t *c)
{
	yaml_parser_t parser;
	yaml_document_t doc;
	yaml_parser_initialize(&parser);
	yaml_parser_set_input_string(&parser, (const unsigned char *)data, size);
	int ok = 1;
	for (;;)
	{
		if (!yaml_parser_load(&parser, &doc))
		{
			ok = 0;
			break;
		}
		yaml_node_t *root = yaml_document_get_root_node(&doc);
		if (!root)
		{
			yaml_document_delete(&doc);
			break;
		}
		if (c)
		{
			c->docs++;
			walk(&doc, root, c);
		}
		yaml_document_delete(&doc);
	}
	yaml_parser_delete(&parser);
	return ok;
}

static void op_tree(void *ctx)
{
	(void)ctx;
	for (int i = 0; i < in.count; i++)
		if (!tree_pass(in.docs[i].data, in.docs[i].size, NULL))
			exit(1);
}

// ---- emitting ----

typedef struct
{
	char *data;
	size_t size, capacity;
} buffer_t;

static int write_handler(void *ctx, unsigned char *bytes, size_t size)
{
	buffer_t *b = (buffer_t *)ctx;
	if (b->size + size > b->capacity)
	{
		while (b->size + size > b->capacity)
			b->capacity = b->capacity ? b->capacity * 2 : 65536;
		b->data = (char *)realloc(b->data, b->capacity + 1);
	}
	memcpy(b->data + b->size, bytes, size);
	b->size += size;
	return 1;
}

static void emitter_open(yaml_emitter_t *e, buffer_t *out)
{
	yaml_emitter_initialize(e);
	yaml_emitter_set_unicode(e, 1);
	yaml_emitter_set_output(e, write_handler, out);
}

// One recorded event: what yaml_*_event_initialize needs to build it again
typedef struct
{
	yaml_event_type_t type;
	char *anchor, *tag, *value;
	size_t length;
	int implicit, quoted_implicit, style;
} rec_t;

typedef struct
{
	rec_t *events;
	int count;
} recording_t;

static char *dup_or_null(const unsigned char *s)
{
	return s ? strdup((const char *)s) : NULL;
}

static recording_t record(const char *data, size_t size)
{
	recording_t r = {0};
	int capacity = 1024;
	r.events = (rec_t *)malloc(sizeof(rec_t) * capacity);
	yaml_parser_t parser;
	yaml_event_t ev;
	yaml_parser_initialize(&parser);
	yaml_parser_set_input_string(&parser, (const unsigned char *)data, size);
	for (;;)
	{
		if (!yaml_parser_parse(&parser, &ev))
			exit(1);
		if (r.count == capacity)
		{
			capacity *= 2;
			r.events = (rec_t *)realloc(r.events, sizeof(rec_t) * capacity);
		}
		rec_t *e = &r.events[r.count++];
		memset(e, 0, sizeof *e);
		e->type = ev.type;
		switch (ev.type)
		{
		case YAML_DOCUMENT_START_EVENT: e->implicit = ev.data.document_start.implicit; break;
		case YAML_DOCUMENT_END_EVENT: e->implicit = ev.data.document_end.implicit; break;
		case YAML_ALIAS_EVENT: e->anchor = dup_or_null(ev.data.alias.anchor); break;
		case YAML_SCALAR_EVENT:
			e->anchor = dup_or_null(ev.data.scalar.anchor);
			e->tag = dup_or_null(ev.data.scalar.tag);
			e->length = ev.data.scalar.length;
			e->value = (char *)malloc(e->length + 1);
			memcpy(e->value, ev.data.scalar.value, e->length + 1);
			e->implicit = ev.data.scalar.plain_implicit;
			e->quoted_implicit = ev.data.scalar.quoted_implicit;
			e->style = ev.data.scalar.style;
			break;
		case YAML_SEQUENCE_START_EVENT:
			e->anchor = dup_or_null(ev.data.sequence_start.anchor);
			e->tag = dup_or_null(ev.data.sequence_start.tag);
			e->implicit = ev.data.sequence_start.implicit;
			e->style = ev.data.sequence_start.style;
			break;
		case YAML_MAPPING_START_EVENT:
			e->anchor = dup_or_null(ev.data.mapping_start.anchor);
			e->tag = dup_or_null(ev.data.mapping_start.tag);
			e->implicit = ev.data.mapping_start.implicit;
			e->style = ev.data.mapping_start.style;
			break;
		default: break;
		}
		yaml_event_type_t type = ev.type;
		yaml_event_delete(&ev);
		if (type == YAML_STREAM_END_EVENT)
			break;
	}
	yaml_parser_delete(&parser);
	return r;
}

static void build(const rec_t *r, yaml_event_t *ev)
{
	switch (r->type)
	{
	case YAML_STREAM_START_EVENT: yaml_stream_start_event_initialize(ev, YAML_UTF8_ENCODING); break;
	case YAML_STREAM_END_EVENT: yaml_stream_end_event_initialize(ev); break;
	case YAML_DOCUMENT_START_EVENT: yaml_document_start_event_initialize(ev, NULL, NULL, NULL, r->implicit); break;
	case YAML_DOCUMENT_END_EVENT: yaml_document_end_event_initialize(ev, r->implicit); break;
	case YAML_ALIAS_EVENT: yaml_alias_event_initialize(ev, (yaml_char_t *)r->anchor); break;
	case YAML_SCALAR_EVENT:
		yaml_scalar_event_initialize(ev, (yaml_char_t *)r->anchor, (yaml_char_t *)r->tag, (yaml_char_t *)r->value,
			(int)r->length, r->implicit, r->quoted_implicit, (yaml_scalar_style_t)r->style);
		break;
	case YAML_SEQUENCE_START_EVENT:
		yaml_sequence_start_event_initialize(ev, (yaml_char_t *)r->anchor, (yaml_char_t *)r->tag, r->implicit,
			(yaml_sequence_style_t)r->style);
		break;
	case YAML_MAPPING_START_EVENT:
		yaml_mapping_start_event_initialize(ev, (yaml_char_t *)r->anchor, (yaml_char_t *)r->tag, r->implicit,
			(yaml_mapping_style_t)r->style);
		break;
	case YAML_SEQUENCE_END_EVENT: yaml_sequence_end_event_initialize(ev); break;
	case YAML_MAPPING_END_EVENT: yaml_mapping_end_event_initialize(ev); break;
	default: exit(1);
	}
}

static recording_t *recordings;
static buffer_t *outputs;

static void emit_one(const recording_t *r, buffer_t *out)
{
	yaml_emitter_t emitter;
	yaml_event_t ev;
	out->size = 0;
	emitter_open(&emitter, out);
	for (int j = 0; j < r->count; j++)
	{
		build(&r->events[j], &ev);
		if (!yaml_emitter_emit(&emitter, &ev))
		{
			fprintf(stderr, "emitter error: %s\n", emitter.problem ? emitter.problem : "?");
			exit(1);
		}
	}
	yaml_emitter_delete(&emitter);
}

static void op_emit(void *ctx)
{
	(void)ctx;
	for (int i = 0; i < in.count; i++)
		emit_one(&recordings[i], &outputs[i]);
}

static void roundtrip_one(const char *data, size_t size, buffer_t *out)
{
	yaml_parser_t parser;
	yaml_emitter_t emitter;
	yaml_event_t ev;
	out->size = 0;
	yaml_parser_initialize(&parser);
	yaml_parser_set_input_string(&parser, (const unsigned char *)data, size);
	emitter_open(&emitter, out);
	for (;;)
	{
		if (!yaml_parser_parse(&parser, &ev))
			exit(1);
		yaml_event_type_t type = ev.type;
		if (!yaml_emitter_emit(&emitter, &ev))
		{
			fprintf(stderr, "emitter error: %s\n", emitter.problem ? emitter.problem : "?");
			exit(1);
		}
		if (type == YAML_STREAM_END_EVENT)
			break;
	}
	yaml_emitter_delete(&emitter);
	yaml_parser_delete(&parser);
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
	for (int i = 0; i < in.count; i++)
		if (!events_pass(outputs[i].data, outputs[i].size, &c))
		{
			fprintf(stderr, "the emitted text does not parse\n");
			exit(1);
		}
	print_events_check(&c);
}

// ---- suite ----

static void print_props(const yaml_char_t *anchor, const yaml_char_t *tag)
{
	if (anchor)
		printf(" &%s", anchor);
	if (tag)
		printf(" <%s>", tag);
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
		yaml_parser_t parser;
		yaml_event_t ev;
		yaml_parser_initialize(&parser);
		yaml_parser_set_input_string(&parser, (const unsigned char *)data, size);
		int ok = 1;
		for (;;)
		{
			if (!yaml_parser_parse(&parser, &ev))
			{
				ok = 0;
				break;
			}
			yaml_event_type_t type = ev.type;
			switch (type)
			{
			case YAML_STREAM_START_EVENT: puts("+STR"); break;
			case YAML_STREAM_END_EVENT: puts("-STR"); break;
			case YAML_DOCUMENT_START_EVENT: puts(ev.data.document_start.implicit ? "+DOC" : "+DOC ---"); break;
			case YAML_DOCUMENT_END_EVENT: puts(ev.data.document_end.implicit ? "-DOC" : "-DOC ..."); break;
			case YAML_MAPPING_START_EVENT:
				printf("+MAP%s", ev.data.mapping_start.style == YAML_FLOW_MAPPING_STYLE ? " {}" : "");
				print_props(ev.data.mapping_start.anchor, ev.data.mapping_start.tag);
				putchar('\n');
				break;
			case YAML_SEQUENCE_START_EVENT:
				printf("+SEQ%s", ev.data.sequence_start.style == YAML_FLOW_SEQUENCE_STYLE ? " []" : "");
				print_props(ev.data.sequence_start.anchor, ev.data.sequence_start.tag);
				putchar('\n');
				break;
			case YAML_MAPPING_END_EVENT: puts("-MAP"); break;
			case YAML_SEQUENCE_END_EVENT: puts("-SEQ"); break;
			case YAML_ALIAS_EVENT: printf("=ALI *%s\n", ev.data.alias.anchor); break;
			case YAML_SCALAR_EVENT:
			{
				fputs("=VAL", stdout);
				print_props(ev.data.scalar.anchor, ev.data.scalar.tag);
				char style = ':';
				switch (ev.data.scalar.style)
				{
				case YAML_SINGLE_QUOTED_SCALAR_STYLE: style = '\''; break;
				case YAML_DOUBLE_QUOTED_SCALAR_STYLE: style = '"'; break;
				case YAML_LITERAL_SCALAR_STYLE: style = '|'; break;
				case YAML_FOLDED_SCALAR_STYLE: style = '>'; break;
				default: break;
				}
				printf(" %c", style);
				suite_escaped(stdout, (const char *)ev.data.scalar.value, ev.data.scalar.length);
				putchar('\n');
				break;
			}
			default: break;
			}
			yaml_event_delete(&ev);
			if (type == YAML_STREAM_END_EVENT)
				break;
		}
		yaml_parser_delete(&parser);
		free(data);
		puts(ok ? "+++ ok" : "+++ error");
		fflush(stdout);
	}
	return 0;
}

int main(int argc, char **argv)
{
	const char *modes = "events|tree|emit|roundtrip|suite";
	if (argc >= 3 && strcmp(argv[1], "suite") == 0)
		return suite(argv[2]);
	if (argc < 4)
		return usage(argv[0], modes);
	const char *mode = argv[1];
	int n = atoi(argv[3]);
	in = read_inputs(argv[2]);
	outputs = (buffer_t *)calloc(in.count, sizeof(buffer_t));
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
			if (!tree_pass(in.docs[i].data, in.docs[i].size, &c))
				return 1;
		print_text_check(&c);
		m = measure(op_tree, NULL, n);
	}
	else if (strcmp(mode, "emit") == 0)
	{
		recordings = (recording_t *)malloc(sizeof(recording_t) * in.count);
		for (int i = 0; i < in.count; i++)
			recordings[i] = record(in.docs[i].data, in.docs[i].size);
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
	else if (strcmp(mode, "typed") == 0 || strcmp(mode, "native") == 0 || strcmp(mode, "preserve") == 0)
		return 3;
	else
		return usage(argv[0], modes);
	print_result(m, bytes);
	return 0;
}
