"""Python YAML benchmark: bench.py <mode> <input> <min-samples>   (bench.py <impl>-suite <listfile>)

Implementations (<impl>) and the tracks (<track>) each has; a mode is <impl>-<track>:
  pyyaml-c     PyYAML 6.0.3 over LibYAML (the C extension yaml._yaml, built against the LibYAML 0.2.5
               the PyPI wheel bundles): events = yaml.parse with CSafeLoader (CParser), tree =
               yaml.compose_all (CParser + PyYAML's Python composer: Node objects keeping the text),
               native = yaml.load_all with CSafeLoader, emit = yaml.dump_all with CSafeDumper
               (allow_unicode=True; PyYAML's Python representer and serializer over LibYAML's
               emitter), roundtrip = native + emit, suite = events. YAML 1.1 resolution.
  pyyaml       The same with the pure-Python SafeLoader / SafeDumper (Python reader, scanner, parser).
  ruamel-safe  ruamel.yaml 0.19.1 YAML(typ='safe'): its C parser and emitter from ruamel.yaml.clib
               0.2.15 (a fork of LibYAML 0.2.x) with its Python composer, constructor and
               representer: native = load_all, emit = dump_all, roundtrip. YAML 1.2 resolution.
  ruamel-rt    ruamel.yaml YAML() (round-trip, pure Python): tree = load_all into CommentedMap /
               CommentedSeq / styled scalar types (comments and styles kept; checked by value,
               YAML 1.2), preserve = load_all + dump_all with preserve_quotes = True (its documented
               round-trip setting; default width and indentation, which no setting can take from the
               input) and also prints whether the output equals the input byte for byte, suite =
               events of YAML().parse.
  ruamel       events = YAML().parse (the round-trip parser, pure Python).

Python's YAML loaders take str: the harness decodes the UTF-8 input outside the timing. A .batch
input is many YAML streams separated by NUL bytes, split before timing; one operation processes
every stream once. Prints the check line (see ../reference.py) first; exits 1 on a parse error, 3
(n/a) for a mode an implementation lacks (there is no typed track in Python). Timings follow the
shared rule (see measure and ../run.sh). MB/s is of the input, except emit: of the emitted text.
"""
import io
import os
import struct
import sys
import time

import yaml
from ruamel.yaml import YAML
from ruamel.yaml.scalarbool import ScalarBoolean

MASK = (1 << 64) - 1
NULLS = ("", "~", "null", "Null", "NULL")
sys.setrecursionlimit(20000)


def measure(min_samples, op):
    warm = time.perf_counter_ns()
    while True:
        op()
        if time.perf_counter_ns() - warm >= 1_000_000_000:
            break
    start = time.perf_counter_ns()
    samples = []
    while True:
        t0 = time.perf_counter_ns()
        op()
        samples.append(time.perf_counter_ns() - t0)
        ordered = sorted(samples)
        n = len(ordered)
        median = ordered[n // 2] if n % 2 else (ordered[n // 2 - 1] + ordered[n // 2]) / 2
        if n >= min_samples and sum(median * 0.9 <= s <= median * 1.1 for s in samples) >= 0.6 * n:
            return median, n, True
        if n >= 1000 or time.perf_counter_ns() - start >= 10_000_000_000:
            return median, n, False


def bits(value):
    return struct.unpack("<Q", struct.pack("<d", float(value) + 0.0))[0]


def plain(style, implicit=(True,)):
    return style in (None, "") and implicit[0]


def scalar_value(e):
    """A scalar event's value. ruamel.yaml's round-trip parser marks the line breaks it folded in a
    folded scalar with U+0007 (its constructor turns them into fold positions and drops them): those
    are removed here, as the constructor would"""
    return e.value.replace("\a", "") if e.style == ">" else e.value


# ---- check lines (definitions in ../reference.py) ----

def events_line(events_of, texts):
    docs = maps = seqs = scalars = aliases = nulls = chars = 0
    for text in texts:
        for e in events_of(text):
            name = type(e).__name__
            if name == "DocumentStartEvent":
                docs += 1
            elif name == "MappingStartEvent":
                maps += 1
            elif name == "SequenceStartEvent":
                seqs += 1
            elif name == "ScalarEvent":
                scalars += 1
                if plain(e.style, e.implicit) and e.value in NULLS:
                    nulls += 1
                else:
                    chars += len(scalar_value(e))
            elif name == "AliasEvent":
                aliases += 1
    return f"check-events: {docs} {maps} {seqs} {scalars} {aliases} {nulls} {chars}"


def text_line(docs):
    """Over PyYAML Node trees: shared (aliased) nodes are walked again, which expands aliases"""
    t = [len(docs), 0, 0, 0, 0, 0]  # docs maps seqs scalars nulls chars

    def walk(n):
        if isinstance(n, yaml.MappingNode):
            t[1] += 1
            for k, v in n.value:
                walk(k)
                walk(v)
        elif isinstance(n, yaml.SequenceNode):
            t[2] += 1
            for v in n.value:
                walk(v)
        else:
            t[3] += 1
            if plain(n.style) and n.value in NULLS:
                t[4] += 1
            else:
                t[5] += len(n.value)

    for d in docs:
        walk(d)
    return "check-text: " + " ".join(str(x) for x in t)


def value_line(docs):
    """Over native values (dict, list, str, int, float, bool, None; ruamel's Commented* and styled
    scalar subclasses alike); shared objects are walked again, which expands aliases"""
    t = [len(docs)] + [0] * 11

    def walk(v):
        if isinstance(v, dict):
            t[1] += 1
            t[3] += len(v)
            for x in v.values():
                walk(x)
        elif isinstance(v, list):
            t[2] += 1
            for x in v:
                walk(x)
        elif isinstance(v, str):
            t[4] += 1
            t[10] += len(v)
        elif isinstance(v, (bool, ScalarBoolean)):
            if v:
                t[6] += 1
            else:
                t[7] += 1
        elif v is None:
            t[8] += 1
        elif isinstance(v, (int, float)):
            t[5] += 1
            t[11] = (t[11] + bits(v)) & MASK
        else:
            t[9] += 1

    for d in docs:
        walk(d)
    return "check-value: " + " ".join(str(x) for x in t[:11]) + f" {t[11]:016x}"


# ---- suite (test.event format) ----

def esc(s):
    return s.replace("\\", "\\\\").replace("\n", "\\n").replace("\t", "\\t").replace("\b", "\\b").replace("\r", "\\r")


def props(e):
    s = ""
    if getattr(e, "anchor", None):
        s += " &" + e.anchor
    tag = getattr(e, "tag", None)
    if tag:
        s += " <" + tag + ">"
    return s


STYLES = {None: ":", "": ":", "'": "'", '"': '"', "|": "|", ">": ">"}


def event_text(e):
    name = type(e).__name__
    if name == "StreamStartEvent":
        return "+STR"
    if name == "StreamEndEvent":
        return "-STR"
    if name == "DocumentStartEvent":
        return "+DOC" + (" ---" if e.explicit else "")
    if name == "DocumentEndEvent":
        return "-DOC" + (" ..." if e.explicit else "")
    if name == "MappingStartEvent":
        return "+MAP" + (" {}" if e.flow_style else "") + props(e)
    if name == "SequenceStartEvent":
        return "+SEQ" + (" []" if e.flow_style else "") + props(e)
    if name == "MappingEndEvent":
        return "-MAP"
    if name == "SequenceEndEvent":
        return "-SEQ"
    if name == "AliasEvent":
        return "=ALI *" + e.anchor
    if name == "ScalarEvent":
        return "=VAL" + props(e) + " " + STYLES.get(e.style, ":") + esc(scalar_value(e))
    return None  # ruamel's comment events


def suite(events_of, listfile):
    with open(listfile) as f:
        dirs = [l.strip() for l in f if l.strip()]
    out = sys.stdout
    for d in dirs:
        out.write(f"=== {d}\n")
        out.flush()
        try:
            with open(d + "/in.yaml", "rb") as f:
                data = f.read()
            text = data.decode("utf-8")
            for e in events_of(text):
                line = event_text(e)
                if line is not None:
                    out.write(line + "\n")
            out.write("+++ ok\n")
        except Exception:  # every reader, scanner, parser or decoding error is a rejection
            out.write("+++ error\n")
        out.flush()


# ---- implementations ----

def pyyaml(loader, dumper):
    def events(text):
        return yaml.parse(text, Loader=loader)

    return {
        "events": events,
        "tree": lambda text: list(yaml.compose_all(text, Loader=loader)),
        "native": lambda text: list(yaml.load_all(text, Loader=loader)),
        "dump": lambda docs: yaml.dump_all(docs, Dumper=dumper, allow_unicode=True),
    }


def ruamel(typ):
    y = YAML(typ=typ) if typ else YAML()

    def dump(docs):
        s = io.StringIO()
        y.dump_all(docs, s)
        return s.getvalue()

    def events(text):
        return y.parse(text)

    return {"events": events, "native": lambda text: list(y.load_all(text)), "dump": dump, "yaml": y}


IMPLS = {
    "pyyaml-c": (lambda: pyyaml(yaml.CSafeLoader, yaml.CSafeDumper), ("events", "tree", "native", "emit", "roundtrip", "suite")),
    "pyyaml": (lambda: pyyaml(yaml.SafeLoader, yaml.SafeDumper), ("events", "tree", "native", "emit", "roundtrip", "suite")),
    "ruamel-safe": (lambda: ruamel("safe"), ("native", "emit", "roundtrip")),
    "ruamel-rt": (lambda: ruamel(None), ("tree", "preserve", "suite")),
    "ruamel": (lambda: ruamel(None), ("events",)),
}


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    impl, _, track = mode.rpartition("-")
    if impl not in IMPLS or len(sys.argv) < 3:
        print("usage: bench.py <" + "|".join(f"{i}-{t}" for i, (_, ts) in IMPLS.items() for t in ts)
              + "> <input> <min-samples>", file=sys.stderr)
        sys.exit(2)
    make, tracks = IMPLS[impl]
    if track not in tracks:
        sys.exit(3)
    api = make()
    if track == "preserve":
        api["yaml"].preserve_quotes = True  # ruamel.yaml's documented setting for round trips
    if track == "suite":
        suite(api["events"], sys.argv[2])
        return
    path, min_samples = sys.argv[2], int(sys.argv[3])
    with open(path, "rb") as f:
        data = f.read()
    parts = data.split(b"\0") if path.endswith(".batch") else [data]
    texts = [p.decode("utf-8") for p in parts if p.strip(b"\0")]
    total = len(data)

    try:
        if track == "events":
            events = api["events"]

            def op():
                for text in texts:
                    for _ in events(text):
                        pass

            check = events_line(events, texts)
        elif track == "tree":
            load = api["tree"] if impl.startswith("pyyaml") else api["native"]
            op = lambda: [load(text) for text in texts]  # noqa: E731
            docs = [d for text in texts for d in load(text)]
            check = text_line(docs) if impl.startswith("pyyaml") else value_line(docs)
        elif track == "native":
            load = api["native"]
            op = lambda: [load(text) for text in texts]  # noqa: E731
            check = value_line([d for text in texts for d in load(text)])
        else:  # emit, roundtrip, preserve
            load, dump = api["native"], api["dump"]
            parsed = [load(text) for text in texts]
            if track == "emit":
                op = lambda: [dump(docs) for docs in parsed]  # noqa: E731
            else:
                op = lambda: [dump(load(text)) for text in texts]  # noqa: E731
            outputs = [dump(docs) for docs in parsed]
            check = value_line([d for out in outputs for d in load(out)])
            if track == "emit":
                total = sum(len(out.encode("utf-8")) for out in outputs)
            if track == "preserve":
                identical = all(out == text for out, text in zip(outputs, texts))
    except Exception as e:
        print(f"parse error: {type(e).__name__}: {e}", file=sys.stderr)
        sys.exit(1)
    print(check, flush=True)
    if track == "preserve":
        print(f"identical: {1 if identical else 0}", flush=True)
    if os.environ.get("CHECK_ONLY"):  # development: the check line only, nothing timed
        return
    median, n, converged = measure(min_samples, op)
    ms = median / 1e6
    print(f"{ms:.3f} ms/op {total / 1048576 / (ms / 1000):.1f} MB/s (n={n}, {'converged' if converged else 'capped'})",
          flush=True)


if __name__ == "__main__":
    main()
