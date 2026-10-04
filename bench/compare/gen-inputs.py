#!/usr/bin/env python3
"""Writes the comparison benchmark inputs into inputs/ (git-ignored). Deterministic (fixed seeds).
Run ./fetch.sh first: the real-world files come from deps/ (pinned: sha256-checked files and
repositories at a commit). Needs PyYAML (python/.venv after build.sh python, or a system one): every
input is checked to parse, and the generated ones to resolve alike under YAML 1.2 Core and YAML 1.1.

Every input is UTF-8 without a BOM, LF line endings. A .yaml input is one YAML stream (one or more
documents). A .batch input is many small YAML streams separated by NUL bytes (U+0000 cannot occur in
YAML text): every harness splits it before timing (outside the timed region, as a service receives
separate files) and parses each stream on its own; one operation parses every stream once. run.sh
reports their MB/s like any other input and their ns per stream in a table of its own.

  input        kind       what                                                          size
  k8s          real       Argo CD v3.5.3's install.yaml: one stream of 59 Kubernetes     1.9 MB
                          manifests (CRDs with long descriptions, Deployments, RBAC)
  openapi      real       Twilio's REST API v2010 OpenAPI 3 description (twilio-oai)     1.5 MB
  helm         real       kube-prometheus-stack's values.yaml (comment-heavy Helm         219 KB
                          values, most of the file is commented-out examples)
  compose      real       docker/awesome-compose's compose files, concatenated into one   ~26 KB
                          stream (one document each)
  ansible      real       geerlingguy/ansible-for-devops's playbooks, task and variable   ~80 KB
                          files, concatenated into one stream (yes/no booleans: YAML 1.1
                          and 1.2 Core resolve them differently)
  workflows    real       actions/starter-workflows's GitHub Actions workflows, one       ~400 KB,
                          stream per file                                                batch
  config       generated  a large block-style configuration: nested mappings, block      ~2 MB
                          sequences of mappings, every scalar style on one line,
                          comments (full-line and trailing), a few small flow collections
  flow         generated  flow-heavy, JSON-like: one document of indented JSON (valid     ~1 MB
                          YAML 1.2), one of one-line YAML flow mappings with plain scalars
  text         generated  block-scalar and text-heavy: literal and folded scalars with    ~1 MB
                          every chomping indicator, explicit indentation, more-indented
                          lines; multi-line plain, single- and double-quoted scalars
  anchors      generated  anchors and aliases on mappings, sequences and scalars (no      ~1 MB
                          merge keys, no anchor defined twice: PyYAML rejects that)
  multidoc     generated  ~2,000 small documents in one stream (--- and ... markers,       ~1 MB
                          comments between documents, scalar and sequence roots)
  deep         generated  deep nesting: block mappings and sequences nested to depth 64,   ~0.5 MB
                          flow collections to depth 32
  small        generated  ~3,000 small files (100 B - 1 KB: service configs, events,       ~1 MB,
                          Kubernetes objects)                                            batch
  deployments  generated  ~900 Kubernetes-Deployment-like documents in one stream: the    ~1.5 MB
                          typed track's input (the model is in reference.py)

Generated scalars stay where every schema agrees: integers within +-2^53, floats with a decimal point
and at most 15 significant digits (exponents written with a sign, as YAML 1.1 requires), booleans as
true/false, nulls as null, ~ or nothing, and plain strings that no schema reads as anything else (no
yes/no/on/off/y/n, timestamps, sexagesimal or 0-prefixed numbers, =, <<); no tags, no merge keys, no
duplicate keys, no NaN or infinity, no U+0000. The real-world inputs are used as published, except
that the three concatenated ones skip files that are not valid YAML or use tags, merge keys or
duplicate keys (listed when this script runs).

Sources and licenses (downloaded by fetch.sh, never redistributed by this repository): Argo CD
(github.com/argoproj/argo-cd, Apache-2.0), twilio-oai (github.com/twilio/twilio-oai, MIT),
prometheus-community/helm-charts (Apache-2.0), docker/awesome-compose (CC0-1.0),
geerlingguy/ansible-for-devops (MIT), actions/starter-workflows (MIT).
"""
import json
import os
import random
import re
import sys

import yaml

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import reference  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "inputs")
DEPS = os.path.join(HERE, "deps")
LOADER = reference.LOADER

WORDS = [w for w in (
    "the of and to in is was that for it with as his be at by had not are but from or have an they which "
    "one you were all her she there would their we him been has when who will more if out so said what up "
    "its about into than them can only other new some could time these two may then do first any my now "
    "such like our over man me even most made after also did many before must through back years where "
    "much your way well down should because each just those people how too little state good very make "
    "world still own see men work long get here between both life being under never day same another know "
    "while last might us great old year come since against go came right used take three").split()]
NAMES = ("Ada Grace Alan Edsger Barbara Donald Ken Dennis Linus Margaret Radia Frances Leslie John Niklaus "
         "Tony Bjarne Guido Yukihiro James Anders Brendan Rob Robert Sophie Mateo Zoë Søren Ægir José "
         "Łukasz Ðorđe Chloé François Jürgen Björk Иван Мария 太郎 花子 민준 서연 Αθηνά Νίκος").split()
UNICODE = ("café naïve résumé Zürich Straße façade jalapeño São Kraków Ærøskøbing smörgåsbord Ελληνικά "
           "русский українська עברית العربية हिन्दी বাংলা ไทย 日本語の文章 中文字符 한국어 ∑∫√∞≠≤≥ ♠♣♥♦ "
           "☃★☂ 😀😂🥰😎🤖 🎉🚀🌍 𝄞𝔘𝔫𝔦𝔠𝔬𝔡𝔢 𐍈𐌰").split()
TOKENS = ("v1.2.3 api.example.com path/to/file snake_case kebab-case CamelCase x86_64 user@example.com "
          "us-east-1 eu-west-2 sha256 node_modules /var/lib/data /etc/app/config.d http_proxy main.go "
          "index.html 10.0.0.1/24 ubuntu-latest app.kubernetes.io/name 2xx 3.14.1-rc1 a.b.c").split()
KEYS = ("name id type kind version enabled timeout retries replicas image port host path labels "
        "annotations description value values items metadata spec status env args command volumes mounts "
        "level format output input source target region zone tier owner team email url endpoint method "
        "headers body limits requests cpu memory storage schedule priority weight ratio threshold count "
        "max_connections min_idle pool_size cache_ttl log_level feature_flags allowed_origins backoff "
        "selector strategy template containers ports protocol policy rules hosts paths service backend "
        "tls secret config data checksum created updated revision maintainer homepage keywords notes").split()
UNICODE_KEYS = ("größe naïveté 名前 설명 описание τιμή").split()

YAML11_BOOL = re.compile(r"(y|Y|yes|Yes|YES|n|N|no|No|NO|on|On|ON|off|Off|OFF)$")
INDICATORS = set("-?:,[]{}#&*!|>'\"%@`")
RESOLVER = yaml.resolver.Resolver()


def plain_ok(s):
    """Whether s can be written as a plain scalar (block and flow context) that every schema reads as
    this very string"""
    if not s or s[0] in INDICATORS or s[0] == " " or s[-1] == " " or s[-1] == ":":
        return False
    if ": " in s or " #" in s or "\t" in s or "\n" in s or any(c in s for c in ",[]{}#:"):
        return False
    if s.startswith(("- ", "? ", "--- ", "... ")) or s in ("---", "..."):
        return False
    if reference.resolve(s)[0] != "string" or YAML11_BOOL.match(s):
        return False
    return RESOLVER.resolve(yaml.ScalarNode, s, (True, False)) == "tag:yaml.org,2002:str"


def dq(s, rnd):
    """s as a double-quoted scalar, some non-ASCII written as escapes"""
    out = []
    for ch in s:
        o = ord(ch)
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\t":
            out.append("\\t")
        elif o > 0x7F and rnd.random() < 0.15:
            out.append(f"\\u{o:04x}" if o <= 0xFFFF else f"\\U{o:08x}")
        else:
            out.append(ch)
    return '"' + "".join(out) + '"'


def sq(s):
    return "'" + s.replace("'", "''") + "'"


class Gen:
    def __init__(self, seed):
        self.rnd = random.Random(seed)

    # ---- scalars ----
    def word(self):
        r = self.rnd.random()
        if r < 0.70:
            return self.rnd.choice(WORDS)
        if r < 0.80:
            return self.rnd.choice(NAMES)
        if r < 0.88:
            return self.rnd.choice(UNICODE)
        return self.rnd.choice(TOKENS)

    def words(self, lo, hi):
        return " ".join(self.word() for _ in range(self.rnd.randint(lo, hi)))

    def plain_string(self, lo=1, hi=6):
        while True:
            s = self.words(lo, hi)
            if plain_ok(s):
                return s

    def any_text(self, lo=1, hi=10):
        """Text for quoted scalars: words with punctuation that needs quoting"""
        parts = []
        for _ in range(self.rnd.randint(lo, hi)):
            w = self.word()
            r = self.rnd.random()
            if r < 0.05:
                w += ":"
            elif r < 0.08:
                w = "#" + w
            elif r < 0.10:
                w = "'" + w + "'"
            elif r < 0.12:
                w = '"' + w + '"'
            elif r < 0.14:
                w += ","
            elif r < 0.15:
                w = "[" + w + "]"
            elif r < 0.16:
                w += "\\"
            parts.append(w)
        return " ".join(parts)

    def integer(self):
        r = self.rnd.random()
        if r < 0.6:
            return str(self.rnd.randint(0, 1000))
        if r < 0.9:
            return str(self.rnd.randint(-2_000_000_000, 2_000_000_000))
        return str(self.rnd.randint(-(2 ** 53) + 1, 2 ** 53 - 1))

    def floating(self):
        r = self.rnd.random()
        if r < 0.7:
            return f"{self.rnd.uniform(-10000, 10000):.{self.rnd.randint(1, 6)}f}"
        if r < 0.85:
            return f"{self.rnd.uniform(0, 1):.{self.rnd.randint(2, 15)}f}"
        return f"{self.rnd.uniform(1, 10):.{self.rnd.randint(1, 8)}f}e{self.rnd.choice('+-')}{self.rnd.randint(1, 30):02d}"

    def string_scalar(self, flow=False):
        r = self.rnd.random()
        if r < 0.6:
            return self.plain_string()
        if r < 0.75:
            return sq(self.any_text())
        if r < 0.9:
            return dq(self.any_text(), self.rnd)
        if r < 0.95:  # strings that would resolve to something else unquoted
            v = self.rnd.choice([self.integer(), self.floating(), "true", "false", "null", "yes", "no", "on",
                                 "off", "~", "2001-12-14", "1:30", "0777", "1_000", "", "=", "<<"])
            return dq(v, self.rnd) if self.rnd.random() < 0.5 else sq(v)
        s = self.any_text() + "\n" + self.any_text() + "\t" + self.word()
        return dq(s, self.rnd)

    def scalar(self, flow=False):
        r = self.rnd.random()
        if r < 0.45:
            return self.string_scalar(flow)
        if r < 0.65:
            return self.integer()
        if r < 0.78:
            return self.floating()
        if r < 0.90:
            return self.rnd.choice(("true", "false"))
        return self.rnd.choice(("null", "~", "null")) if flow else self.rnd.choice(("null", "~", ""))

    def key(self):
        r = self.rnd.random()
        if r < 0.80:
            k = self.rnd.choice(KEYS)
            if self.rnd.random() < 0.3:
                k += "_" + self.rnd.choice(KEYS)
            return k
        if r < 0.88:
            return self.rnd.choice(UNICODE_KEYS)
        if r < 0.94:
            return dq(self.rnd.choice(KEYS) + " " + self.rnd.choice(KEYS) + ": x", self.rnd)
        return sq(self.rnd.choice(KEYS) + "-" + self.rnd.choice(TOKENS))

    def comment(self):
        return "# " + self.words(2, 10)


# ---- A small block-style emitter over hinted nodes ----
# ("map", [(key, node) | ("#", comment)]), ("seq", [node | ("#", comment)]), ("flow", text),
# ("scalar", text[, trailing comment]), ("block", header, [lines]), ("mplain", [lines]),
# ("anchor", name, node), ("alias", name)

def render(node, ind, out, rnd, compact_seq=False):
    """Appends the lines of a block collection at indentation ind"""
    kind = node[0]
    pad = " " * ind
    if kind == "map":
        for k, v in node[1]:
            if k == "#":
                out.append(pad + v)
                continue
            value(pad + k + ":", v, ind, out, rnd)
    elif kind == "seq":
        for item in node[1]:
            if isinstance(item, tuple) and item[0] == "#":
                out.append(pad + item[1])
                continue
            if item[0] in ("map", "seq") and item[1] and not (item[1][0][0] == "#"):
                sub = []
                render(item, ind + 2, sub, rnd)
                sub[0] = pad + "- " + sub[0][ind + 2:]
                out.extend(sub)
            else:
                value(pad + "-", item, ind, out, rnd)


def value(head, v, ind, out, rnd):
    """Appends `head` followed by node v (a mapping value or a sequence item) at indentation ind"""
    kind = v[0]
    if kind == "anchor":
        inner = v[2]
        if inner[0] in ("map", "seq"):
            if not inner[1]:
                out.append(f"{head} &{v[1]} " + ("{}" if inner[0] == "map" else "[]"))
                return
            out.append(f"{head} &{v[1]}")
            render(inner, ind + 2, out, rnd)
        else:
            sub = []
            value(head + f" &{v[1]}", inner, ind, sub, rnd)
            out.extend(sub)
        return
    if kind == "alias":
        out.append(f"{head} *{v[1]}")
    elif kind == "scalar":
        text = v[1]
        line = f"{head} {text}" if text != "" else head
        if len(v) > 2 and v[2]:
            line += ("  " if text != "" else " ") + v[2]
        out.append(line)
    elif kind == "flow":
        out.append(f"{head} {v[1]}")
    elif kind == "block":
        out.append(f"{head} {v[1]}")
        for line in v[2]:
            out.append((" " * (ind + 2) + line) if line else "")
    elif kind == "mplain":
        out.append(f"{head} {v[1][0]}")
        for line in v[1][1:]:
            out.append(" " * (ind + 2) + line)
    elif kind == "map":
        if not v[1]:
            out.append(head + " {}")
            return
        out.append(head)
        render(v, ind + 2, out, rnd)
    elif kind == "seq":
        if not v[1]:
            out.append(head + " []")
            return
        out.append(head)
        # A sequence under a mapping key may sit at the key's own indentation
        render(v, ind if head.endswith(":") and rnd.random() < 0.5 else ind + 2, out, rnd)


def document(node, rnd):
    out = []
    if node[0] in ("map", "seq"):
        render(node, 0, out, rnd)
    else:
        value("---", node, 0, out, rnd)
        return "\n".join(out) + "\n"
    return "\n".join(out) + "\n"


def flow_text(g, depth):
    """A one-line flow collection with plain and quoted scalars"""
    if depth <= 0 or g.rnd.random() < 0.4:
        return g.scalar(flow=True) if g.rnd.random() < 0.8 else g.plain_string(1, 3)
    if g.rnd.random() < 0.5:
        return "[" + ", ".join(flow_text(g, depth - 1) for _ in range(g.rnd.randint(0, 4))) + "]"
    keys = []
    for _ in range(g.rnd.randint(0, 4)):
        k = g.rnd.choice(KEYS)
        if k not in keys:
            keys.append(k)
    return "{" + ", ".join(f"{k}: {flow_text(g, depth - 1)}" for k in keys) + "}"


# ---- generated inputs ----

def gen_map(g, depth, max_depth, width=(2, 8), comments=True):
    items, used = [], set()
    for _ in range(g.rnd.randint(*width)):
        k = g.key()
        if k in used:
            continue
        used.add(k)
        if comments and g.rnd.random() < 0.08:
            items.append(("#", g.comment()))
        items.append((k, gen_value(g, depth + 1, max_depth, comments)))
    return ("map", items)


def gen_value(g, depth, max_depth, comments=True):
    r = g.rnd.random()
    if depth < max_depth and r < 0.30:
        return gen_map(g, depth, max_depth, comments=comments)
    if depth < max_depth and r < 0.40:
        return ("seq", [gen_map(g, depth + 1, max_depth, (1, 5), comments) for _ in range(g.rnd.randint(1, 4))])
    if r < 0.47:
        return ("seq", [("scalar", g.scalar()) for _ in range(g.rnd.randint(1, 6))])
    if r < 0.50:
        return ("flow", flow_text(g, 2))
    s = g.scalar()
    trailing = g.comment() if comments and g.rnd.random() < 0.06 and s != "" else None
    return ("scalar", s, trailing)


def config(size):
    g = Gen(101)
    out = ["# Generated configuration for the YAML comparison benchmark", ""]
    n = 0
    total = 0
    while total < size:
        n += 1
        section = gen_map(g, 0, 6, (4, 12))
        lines = []
        render(("map", [(f"section_{n}", section)]), 0, lines, g.rnd)
        if g.rnd.random() < 0.5:
            lines.insert(0, g.comment())
        text = "\n".join(lines) + "\n\n"
        out.append(text)
        total += len(text.encode())
    return "\n".join(out)


def json_value(g, depth):
    r = g.rnd.random()
    if depth < 4 and r < 0.25:
        return {f"{g.rnd.choice(KEYS)}_{i}": json_value(g, depth + 1) for i in range(g.rnd.randint(1, 6))}
    if depth < 4 and r < 0.35:
        return [json_value(g, depth + 1) for _ in range(g.rnd.randint(0, 5))]
    r = g.rnd.random()
    if r < 0.4:
        return g.any_text(1, 6) if g.rnd.random() < 0.5 else g.words(1, 5)
    if r < 0.6:
        return int(g.integer())
    if r < 0.8:
        while True:
            x = round(g.rnd.uniform(-100000, 100000), g.rnd.randint(1, 6))
            if "e" not in repr(x) and "." in repr(x):
                return x
    if r < 0.9:
        return g.rnd.random() < 0.5
    return None


def flow(size):
    g = Gen(202)
    records = []
    total = 0
    while total < size // 2:
        rec = {"id": len(records) + 1, "name": g.words(1, 3), "tags": [g.word() for _ in range(g.rnd.randint(0, 4))],
               "data": json_value(g, 1)}
        records.append(rec)
        total += len(json.dumps(rec, ensure_ascii=False)) + 4
    doc1 = json.dumps({"records": records}, indent=2, ensure_ascii=g.rnd.random() < 0.0) + "\n"
    lines = ["---"]
    total = 0
    while total < size // 2:
        line = "- " + flow_text(g, 3)
        if not line.startswith("- [") and not line.startswith("- {"):
            line = "- {" + f"id: {len(lines)}, value: " + line[2:] + "}"
        lines.append(line)
        total += len(line.encode()) + 1
    return "---\n" + doc1 + "\n".join(lines) + "\n"


def text_input(size):
    g = Gen(303)
    out = []
    total = 0
    n = 0
    while total < size:
        n += 1
        entry = [("title", ("scalar", g.string_scalar())), ("id", ("scalar", str(n)))]
        for _ in range(g.rnd.randint(2, 5)):
            r = g.rnd.random()
            key = g.rnd.choice(("body", "summary", "notes", "script", "description", "message", "detail"))
            key = f"{key}_{len(entry)}"
            if r < 0.55:
                indicator = g.rnd.choice(("|", ">")) + g.rnd.choice(("", "-", "+"))
                body = []
                more = False
                for p in range(g.rnd.randint(1, 4)):
                    for _ in range(g.rnd.randint(1, 5)):
                        line = g.words(3, 14)
                        if g.rnd.random() < 0.1:
                            line = "  " + line  # more-indented
                            if not body:
                                more = True
                        if g.rnd.random() < 0.05:
                            line = line.replace(" ", "\t", 1)
                        body.append(line)
                    body.append("")
                body.pop()
                if indicator.endswith("+"):
                    body += [""] * g.rnd.randint(0, 2)
                header = indicator
                if more:
                    header = indicator[0] + "2" + indicator[1:]
                entry.append((key, ("block", header, body)))
            elif r < 0.75:
                lines = [g.plain_string(2, 8) for _ in range(g.rnd.randint(2, 5))]
                lines = [l for l in lines if not l.startswith(("- ", "? "))] or [g.plain_string(1, 1)]
                entry.append((key, ("mplain", lines)))
            elif r < 0.88:
                parts = [g.any_text(2, 8).replace("\\", "/") for _ in range(g.rnd.randint(2, 4))]
                text = dq(parts[0], g.rnd)[:-1]
                lines = [text] + [p.replace('"', "'") for p in parts[1:]]
                lines[-1] += '"'
                if g.rnd.random() < 0.5:  # an escaped line break joins without a space
                    lines[0] += "\\"
                entry.append((key, ("mplain", lines)))
            else:
                parts = [g.any_text(2, 8).replace("'", "") for _ in range(g.rnd.randint(2, 4))]
                lines = ["'" + parts[0]] + parts[1:]
                lines[-1] += "'"
                entry.append((key, ("mplain", lines)))
        node = ("seq", [("map", entry)])
        lines = []
        render(node, 0, lines, g.rnd)
        text = "\n".join(lines) + "\n"
        out.append(text)
        total += len(text.encode())
    return "".join(out)


def anchors(size):
    g = Gen(404)
    docs = []
    total = 0
    while total < size:
        defs, names = [], []
        for i in range(g.rnd.randint(3, 8)):
            name = f"{g.rnd.choice(KEYS)}{i}"
            r = g.rnd.random()
            if r < 0.5:
                node = gen_map(g, 0, 2, (2, 6), comments=False)
            elif r < 0.75:
                node = ("seq", [("scalar", g.scalar()) for _ in range(g.rnd.randint(1, 5))])
            else:
                node = ("scalar", g.string_scalar())
            names.append(name)
            defs.append((f"def_{i}", ("anchor", name, node)))
        items = [("definitions", ("map", defs))]
        for j in range(g.rnd.randint(10, 40)):
            entry = [("name", ("scalar", g.plain_string(1, 3)))]
            for k in range(g.rnd.randint(1, 5)):
                key = f"{g.rnd.choice(KEYS)}_{k}"
                r = g.rnd.random()
                if r < 0.5:
                    entry.append((key, ("alias", g.rnd.choice(names))))
                elif r < 0.7:
                    entry.append((key, ("seq", [("alias", g.rnd.choice(names)) for _ in range(g.rnd.randint(1, 3))]
                                        + [("scalar", g.scalar())])))
                elif r < 0.85:
                    name = f"local{j}_{k}"
                    entry.append((key, ("anchor", name, gen_map(g, 0, 1, (1, 4), comments=False))))
                    entry.append((key + "_again", ("alias", name)))
                else:
                    name = f"text{j}_{k}"
                    entry.append((key, ("anchor", name, ("scalar", g.string_scalar()))))
                    entry.append((key + "_ref", ("alias", name)))
            items.append((f"entry_{j}", ("map", entry)))
        doc = "---\n" + document(("map", items), g.rnd)
        docs.append(doc)
        total += len(doc.encode())
    return "".join(docs)


def multidoc(size):
    g = Gen(505)
    out = []
    total = 0
    while total < size:
        r = g.rnd.random()
        parts = []
        if g.rnd.random() < 0.1:
            parts.append(g.comment() + "\n")
        if r < 0.75:
            body = document(gen_map(g, 0, 2, (1, 6)), g.rnd)
            parts.append("---\n" + body)
        elif r < 0.85:
            body = document(("seq", [("scalar", g.scalar()) for _ in range(g.rnd.randint(1, 5))]), g.rnd)
            parts.append("---\n" + body)
        elif r < 0.95:
            parts.append(f"--- {g.string_scalar()}\n")
        else:
            parts.append(f"--- {flow_text(g, 2)}\n")
        if g.rnd.random() < 0.2:
            parts.append("...\n")
        text = "".join(parts)
        out.append(text)
        total += len(text.encode())
    return "".join(out)


def deep(size):
    g = Gen(606)
    out = []
    total = 0
    n = 0
    while total < size:
        n += 1
        depth = g.rnd.randint(16, 64)
        node = ("scalar", g.scalar())
        for d in range(depth):
            if g.rnd.random() < 0.5:
                extra = [(f"x_{g.rnd.choice(KEYS)}_{d}", ("scalar", g.scalar()))] if g.rnd.random() < 0.5 else []
                node = ("map", [(f"level_{d}", node)] + extra)
            else:
                extra = [("scalar", g.scalar())] if g.rnd.random() < 0.5 else []
                node = ("seq", [node] + extra)
        fdepth = g.rnd.randint(8, 32)
        ftext = g.scalar(flow=True) or "x"
        for d in range(fdepth):
            ftext = f"[{ftext}, {g.integer()}]" if g.rnd.random() < 0.5 else f"{{k{d}: {ftext}}}"
        lines = []
        render(("seq", [("map", [("tree", node), ("flow", ("flow", ftext))])]), 0, lines, g.rnd)
        text = "\n".join(lines) + "\n"
        out.append(text)
        total += len(text.encode())
    return "".join(out)


def small(size):
    g = Gen(707)
    out = []
    total = 0
    while total < size:
        r = g.rnd.random()
        if r < 0.4:
            text = document(gen_map(g, 0, 3, (2, 6)), g.rnd)
        elif r < 0.7:
            text = document(("map", [("event", ("scalar", g.plain_string(1, 2))),
                                     ("at", ("scalar", g.integer())),
                                     ("user", ("map", [("id", ("scalar", g.integer())),
                                                       ("name", ("scalar", g.string_scalar()))])),
                                     ("tags", ("flow", "[" + ", ".join(g.word() for _ in range(3)) + "]"))]), g.rnd)
        else:
            text = deployment(g, 0)
        if len(text) > 1024:
            continue
        out.append(text)
        total += len(text.encode()) + 1
    return "\0".join(out)


def labels(g, app):
    items = [("app", ("scalar", app)), ("tier", ("scalar", g.rnd.choice(("frontend", "backend", "cache", "batch"))))]
    if g.rnd.random() < 0.6:
        items.append(("app.kubernetes.io/version", ("scalar", dq(f"{g.rnd.randint(0, 9)}.{g.rnd.randint(0, 20)}", g.rnd))))
    if g.rnd.random() < 0.4:
        items.append(("team", ("scalar", g.rnd.choice(("platform", "payments", "search", "growth")))))
    return ("map", items)


def deployment(g, i):
    app = f"{g.rnd.choice(KEYS)}-{g.rnd.choice(KEYS)}-{i}"
    meta = [("name", ("scalar", app)), ("namespace", ("scalar", g.rnd.choice(("default", "prod", "staging", "kube-system")))),
            ("labels", labels(g, app))]
    if g.rnd.random() < 0.5:
        meta.append(("annotations", ("map", [("deployment.kubernetes.io/revision", ("scalar", dq(str(g.rnd.randint(1, 50)), g.rnd))),
                                             ("description", ("scalar", g.string_scalar() if False else dq(g.any_text(3, 12), g.rnd)))])))
    containers = []
    for c in range(g.rnd.randint(1, 3)):
        cont = [("name", ("scalar", f"{app}-c{c}")),
                ("image", ("scalar", f"registry.example.com/{g.rnd.choice(KEYS)}/{g.rnd.choice(KEYS)}:{g.rnd.randint(1, 9)}.{g.rnd.randint(0, 30)}.{g.rnd.randint(0, 99)}")),
                ("imagePullPolicy", ("scalar", g.rnd.choice(("IfNotPresent", "Always"))))]
        if g.rnd.random() < 0.5:
            cont.append(("args", ("seq", [("scalar", dq("--" + g.rnd.choice(KEYS) + "=" + g.word(), g.rnd)) for _ in range(g.rnd.randint(1, 4))])))
        if g.rnd.random() < 0.8:
            cont.append(("ports", ("seq", [("map", [("name", ("scalar", g.rnd.choice(("http", "grpc", "metrics", "admin")) + str(p))),
                                                    ("containerPort", ("scalar", str(g.rnd.randint(1024, 65535)))),
                                                    ("protocol", ("scalar", g.rnd.choice(("TCP", "UDP"))))])
                                           for p in range(g.rnd.randint(1, 3))])))
        if g.rnd.random() < 0.7:
            cont.append(("env", ("seq", [("map", [("name", ("scalar", g.rnd.choice(KEYS).upper() + f"_{e}")),
                                                  ("value", ("scalar", dq(g.rnd.choice((g.integer(), g.word(), "true", g.words(1, 4))), g.rnd)))])
                                         for e in range(g.rnd.randint(1, 6))])))
        cont.append(("resources", ("map", [
            ("limits", ("map", [("cpu", ("scalar", dq(str(g.rnd.choice((1, 2, 4))), g.rnd))), ("memory", ("scalar", f"{g.rnd.choice((256, 512, 1024))}Mi"))])),
            ("requests", ("map", [("cpu", ("scalar", f"{g.rnd.choice((100, 250, 500))}m")), ("memory", ("scalar", f"{g.rnd.choice((64, 128, 256))}Mi"))]))])))
        containers.append(("map", cont))
    pod = []
    if g.rnd.random() < 0.5:
        pod.append(("serviceAccountName", ("scalar", app + "-sa")))
    if g.rnd.random() < 0.3:
        pod.append(("nodeSelector", ("map", [("kubernetes.io/os", ("scalar", "linux")), ("pool", ("scalar", g.rnd.choice(("general", "highmem"))))])))
    pod.append(("containers", ("seq", containers)))
    if g.rnd.random() < 0.5:
        pod.append(("volumes", ("seq", [("map", [("name", ("scalar", f"vol{v}"))] + ([("configMap", ("map", [("name", ("scalar", f"{app}-config"))]))] if g.rnd.random() < 0.7 else []))
                                        for v in range(g.rnd.randint(1, 3))])))
    strategy = [("type", ("scalar", g.rnd.choice(("RollingUpdate", "Recreate"))))]
    if strategy[0][1][1] == "RollingUpdate":
        strategy.append(("rollingUpdate", ("map", [("maxSurge", ("scalar", dq("25%", g.rnd))), ("maxUnavailable", ("scalar", dq(str(g.rnd.randint(0, 2)), g.rnd)))])))
    spec = [("replicas", ("scalar", str(g.rnd.randint(1, 20)))),
            ("minReadyRatio", ("scalar", f"{g.rnd.uniform(0, 1):.{g.rnd.randint(1, 4)}f}")),
            ("paused", ("scalar", "true" if g.rnd.random() < 0.1 else "false"))]
    if g.rnd.random() < 0.5:
        spec.append(("revisionHistoryLimit", ("scalar", str(g.rnd.randint(1, 10)))))
    spec += [("selector", ("map", [("matchLabels", ("map", [("app", ("scalar", app))]))])),
             ("strategy", ("map", strategy)),
             ("template", ("map", [("metadata", ("map", [("labels", labels(g, app))])), ("spec", ("map", pod))]))]
    doc = ("map", [("apiVersion", ("scalar", "apps/v1")), ("kind", ("scalar", "Deployment")),
                   ("metadata", ("map", meta)), ("spec", ("map", spec))])
    return document(doc, g.rnd)


def deployments(size):
    g = Gen(808)
    out = []
    total = 0
    i = 0
    while total < size:
        text = "---\n" + deployment(g, i)
        i += 1
        out.append(text)
        total += len(text.encode())
    return "".join(out)


# ---- real-world inputs ----

def problems(text):
    """Why a file cannot be a benchmark input (None if it can): invalid YAML, tags, merge keys,
    duplicate keys"""
    try:
        for e in yaml.parse(text, Loader=LOADER):
            if getattr(e, "tag", None) not in (None, "!"):
                return f"tag {e.tag}"
        for node in yaml.compose_all(text, Loader=LOADER):
            stack = [node] if node is not None else []
            while stack:
                n = stack.pop()
                if isinstance(n, yaml.MappingNode):
                    seen = set()
                    for k, v in n.value:
                        if not isinstance(k, yaml.ScalarNode):
                            return "a collection as a mapping key"
                        if True:
                            if k.value == "<<" and k.style in (None, ""):
                                return "merge key"
                            if k.value in seen:
                                return f"duplicate key {k.value!r}"
                            seen.add(k.value)
                        stack += [k, v]
                elif isinstance(n, yaml.SequenceNode):
                    stack += n.value
    except yaml.YAMLError as e:
        return "invalid: " + str(e).splitlines()[0]
    return None


def normalize(data):
    text = data.decode("utf-8-sig").replace("\r\n", "\n")
    return text if text.endswith("\n") else text + "\n"


def collect(repo, accept):
    root = os.path.join(DEPS, repo)
    files = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if not d.startswith("."))
        for f in sorted(filenames):
            if f.endswith((".yml", ".yaml")) and accept(os.path.join(dirpath, f)):
                files.append(os.path.join(dirpath, f))
    good, skipped = [], []
    for path in sorted(files):
        with open(path, "rb") as fh:
            text = normalize(fh.read())
        why = problems(text)
        if why:
            skipped.append(f"{os.path.relpath(path, root)} ({why})")
        else:
            good.append(text)
    if skipped:
        print(f"  {repo}: skipped {len(skipped)} of {len(files)}: " + "; ".join(skipped))
    return good


def stream_of(texts):
    """One stream holding every file's documents: a file that does not start with --- gets one"""
    out = []
    for t in texts:
        lines = [l for l in t.split("\n") if l.strip() and not l.lstrip().startswith("#")]
        first = lines[0] if lines else ""
        out.append(t if first.startswith("---") else "---\n" + t)
    return "".join(out)


def main():
    os.makedirs(OUT, exist_ok=True)
    corpus = os.path.join(DEPS, "corpus")
    inputs = {}
    for name, f in (("k8s", "argo-cd-install.yaml"), ("openapi", "twilio_api_v2010.yaml"),
                    ("helm", "kube-prometheus-stack-values.yaml")):
        with open(os.path.join(corpus, f), "rb") as fh:
            inputs[name + ".yaml"] = normalize(fh.read())
    inputs["compose.yaml"] = stream_of(collect("awesome-compose", lambda p: re.search(r"(docker-)?compose\.ya?ml$", p)))
    inputs["ansible.yaml"] = stream_of(collect("ansible-for-devops", lambda p: True))
    inputs["workflows.batch"] = "\0".join(collect("starter-workflows", lambda p: True))
    inputs["config.yaml"] = config(2_000_000)
    inputs["flow.yaml"] = flow(1_000_000)
    inputs["text.yaml"] = text_input(1_000_000)
    inputs["anchors.yaml"] = anchors(1_000_000)
    inputs["multidoc.yaml"] = multidoc(1_000_000)
    inputs["deep.yaml"] = deep(500_000)
    inputs["small.batch"] = small(1_000_000)
    inputs["deployments.yaml"] = deployments(1_500_000)
    generated = ("config", "flow", "text", "anchors", "multidoc", "deep", "small", "deployments")
    for name, text in inputs.items():
        path = os.path.join(OUT, name)
        with open(path, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(text)
        streams = text.split("\0") if name.endswith(".batch") else [text]
        for s in streams:
            why = problems(s)
            if why:
                sys.exit(f"{name}: {why}")
        values = reference.lines("native", path)
        if name.split(".")[0] in generated and len(values) != 1:
            sys.exit(f"{name}: YAML 1.1 and 1.2 Core resolve it differently:\n{values}")
        docs = sum(1 for s in streams for _ in yaml.parse(s, Loader=LOADER) if isinstance(_, yaml.DocumentStartEvent))
        extra = f", {len(streams)} streams" if name.endswith(".batch") else ""
        schemas = "" if len(values) == 1 else " (YAML 1.1 and 1.2 Core differ)"
        print(f"{name:18} {len(text.encode()):>9} bytes, {docs} documents{extra}{schemas}")
    reference.lines("typed", os.path.join(OUT, "deployments.yaml"))


if __name__ == "__main__":
    main()
