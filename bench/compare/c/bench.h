// Shared input handling, check lines and suite helpers for the C and C++ harnesses of the YAML
// comparison (see ../run.sh for the harness contract and ../reference.py for the check lines). The
// measurement (measure, print_result) and the padded copies are FormatCore's bench-core.h, vendored by
// FormatCore's tools/sync.sh.
// An input is one YAML stream (a .yaml file), or a batch (a .batch file): YAML streams separated by
// NUL bytes, split before timing, each its own padded buffer; one operation processes every stream
// once. MB/s is over the file's size.
#pragma once
#include "bench-core.h"

// ---- Inputs ----

typedef struct
{
	bench_doc_t *docs; // the streams
	int count;
	long total; // the file's size
} inputs_t;

static inputs_t read_inputs(const char *path)
{
	inputs_t in = {0};
	long size;
	char *file = bench_read_file(path, &size);
	in.total = size;
	int capacity = 16;
	in.docs = (bench_doc_t *)malloc(sizeof(bench_doc_t) * capacity);
	if (!bench_ends_with(path, ".batch"))
	{
		in.docs[0].data = file;
		in.docs[0].size = size;
		in.count = 1;
		return in;
	}
	const char *p = file, *end = file + size;
	while (p < end)
	{
		const char *nul = (const char *)memchr(p, '\0', end - p);
		const char *stop = nul ? nul : end;
		if (stop > p)
		{
			if (in.count == capacity)
			{
				capacity *= 2;
				in.docs = (bench_doc_t *)realloc(in.docs, sizeof(bench_doc_t) * capacity);
			}
			in.docs[in.count].data = bench_copy_padded(p, stop - p);
			in.docs[in.count].size = stop - p;
			in.count++;
		}
		p = stop + 1;
	}
	free(file);
	return in;
}

// Whether the input is the typed track's (deployments.yaml)
static bool is_deployments(const char *path)
{
	const char *base = strrchr(path, '/');
	base = base ? base + 1 : path;
	return strcmp(base, "deployments.yaml") == 0;
}

// ---- Check lines (see ../reference.py) ----

// A plain scalar whose text is a YAML null ("", ~, null, Null, NULL)
static bool null_text(const char *s, size_t len)
{
	switch (len)
	{
	case 0:
		return true;
	case 1:
		return s[0] == '~';
	case 4:
		return memcmp(s, "null", 4) == 0 || memcmp(s, "Null", 4) == 0 || memcmp(s, "NULL", 4) == 0;
	}
	return false;
}

typedef struct
{
	long docs, maps, seqs, scalars, aliases, nulls, chars;
} events_check_t;

static void print_events_check(const events_check_t *c)
{
	printf("check-events: %ld %ld %ld %ld %ld %ld %ld\n", c->docs, c->maps, c->seqs, c->scalars, c->aliases, c->nulls,
		c->chars);
	fflush(stdout);
}

typedef struct
{
	long docs, maps, seqs, scalars, nulls, chars;
} text_check_t;

static void text_add(text_check_t *a, const text_check_t *b)
{
	a->maps += b->maps;
	a->seqs += b->seqs;
	a->scalars += b->scalars;
	a->nulls += b->nulls;
	a->chars += b->chars;
}

static void print_text_check(const text_check_t *c)
{
	printf("check-text: %ld %ld %ld %ld %ld %ld\n", c->docs, c->maps, c->seqs, c->scalars, c->nulls, c->chars);
	fflush(stdout);
}

// The bit pattern of a double, -0 counted as +0
static uint64_t num_bits(double d)
{
	d += 0.0;
	uint64_t u;
	memcpy(&u, &d, sizeof u);
	return u;
}

typedef struct
{
	long docs, maps, seqs, keys, strings, numbers, trues, falses, nulls, others, chars;
	uint64_t numsum; // wrapping sum of num_bits
} value_check_t;

static void print_value_check(const value_check_t *c)
{
	printf("check-value: %ld %ld %ld %ld %ld %ld %ld %ld %ld %ld %ld %016llx\n", c->docs, c->maps, c->seqs, c->keys,
		c->strings, c->numbers, c->trues, c->falses, c->nulls, c->others, c->chars, (unsigned long long)c->numsum);
	fflush(stdout);
}

// ---- The suite protocol (see ../suite.py) ----

// Appends a scalar value in test.event's escaped form to `out` (a FILE)
static void suite_escaped(FILE *out, const char *s, size_t len)
{
	for (size_t i = 0; i < len; i++)
	{
		char c = s[i];
		switch (c)
		{
		case '\\': fputs("\\\\", out); break;
		case '\n': fputs("\\n", out); break;
		case '\t': fputs("\\t", out); break;
		case '\b': fputs("\\b", out); break;
		case '\r': fputs("\\r", out); break;
		default: fputc(c, out);
		}
	}
}

// The case directories of a list file (one per line); returns the count and sets *dirs
static int suite_cases(const char *listfile, char ***dirs)
{
	long size;
	char *text = bench_read_file(listfile, &size);
	int count = 0, capacity = 64;
	*dirs = (char **)malloc(sizeof(char *) * capacity);
	char *p = text;
	while (*p)
	{
		char *nl = strchr(p, '\n');
		if (nl)
			*nl = 0;
		if (*p)
		{
			if (count == capacity)
			{
				capacity *= 2;
				*dirs = (char **)realloc(*dirs, sizeof(char *) * capacity);
			}
			(*dirs)[count++] = p;
		}
		if (!nl)
			break;
		p = nl + 1;
	}
	return count;
}

// The in.yaml of a case directory (padded); sets *size
static char *suite_read(const char *dir, long *size)
{
	char path[4096];
	snprintf(path, sizeof path, "%s/in.yaml", dir);
	return bench_read_file(path, size);
}

static int usage(const char *name, const char *modes)
{
	fprintf(stderr, "usage: %s <%s> <input> <min-samples>\n", name, modes);
	return 2;
}
