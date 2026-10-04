#!/usr/bin/env python3
"""The reference check lines run.sh compares every harness with, and the definitions every harness
implements. Computed from PyYAML's LibYAML parser (CParser events, which give scalar values, styles,
anchors and aliases exactly as written) with the counting, the alias expansion and the YAML 1.2 Core
schema resolution done here; the YAML 1.1 line is PyYAML's own safe_load_all (its 1.1 resolver).
Every generated input is written so the two schemas agree (gen-inputs.py checks it); real-world inputs
may differ (Ansible's yes/no), and then a harness matches one or the other.

    reference.py <track> <input-file>      prints every acceptable check line, one per line, each
                                           after a label: "-" (schema-free), "1.2" or "1.1"

Inputs: a .yaml file is one YAML stream (any number of documents); a .batch file is many small YAML
streams separated by NUL bytes (U+0000 cannot occur in YAML text), which every harness splits before
timing and parses one by one; every count and sum below then runs over all of them.

Definitions (every harness prints exactly one of these lines first, before timing, for its form):

  check-events: <docs> <maps> <seqs> <scalars> <aliases> <nulls> <chars>
      Over the parser's events, aliases not expanded. docs = document-start events; maps, seqs =
      mapping/sequence-start events; scalars = scalar events (keys included); aliases = alias events;
      nulls = plain scalars whose value is "", "~", "null", "Null" or "NULL" (whatever their tag);
      chars = Unicode code points of the value of every other scalar (after unescaping/folding).

  check-text: <docs> <maps> <seqs> <scalars> <nulls> <chars>
      The same counts over a tree that keeps every scalar's text (a "representation" tree: libyaml
      document, fy_document, ryml Tree, yaml-cpp Node, yaml.Node, SnakeYAML/PyYAML compose nodes,
      YamlDotNet RepresentationModel, ...), every alias expanded (an alias counts as a full copy of
      the node it refers to; no alias count). A tree that drops the text of null scalars (yaml-cpp's
      Null nodes) counts them in nulls, which is why null text is never in chars.

  check-value: <docs> <maps> <seqs> <keys> <strings> <numbers> <trues> <falses> <nulls> <others>
               <chars> <numsum>
      Over resolved values (native objects, or a tree whose scalars are already typed), aliases
      expanded. keys = mapping entries (counted, but key nodes are not walked: languages whose maps
      only take string keys turn 200 into "200"); every other count is over value nodes (the
      document roots, mapping values, sequence items): maps, seqs, strings, numbers (integers and
      floats alike: JavaScript, LuaJIT and Perl do not tell them apart), trues, falses, nulls, others
      (anything else: timestamps, binary, sets...); chars = code points of every string value;
      numsum = 16 lowercase hex digits, the sum modulo 2^64 of the IEEE-754 bit patterns of every
      number converted to the nearest double and then added to +0.0 (so -0 counts as 0).
      Two lines: "1.2" resolves plain scalars with the YAML 1.2 Core schema (null ~/null/Null/NULL/
      empty, bool true/True/TRUE/false/False/FALSE, int [-+]?[0-9]+ 0o[0-7]+ 0x[0-9a-fA-F]+, float
      [-+]?(\\.[0-9]+|[0-9]+(\\.[0-9]*)?)([eE][-+]?[0-9]+)? and .inf/.nan; quoted and block scalars
      are strings; explicit !!str/!!int/!!float/!!bool/!!null tags honored, other tags are others);
      "1.1" is PyYAML's YAML 1.1 resolution. When the two coincide only one line is printed, labeled
      "1.2+1.1"; run.sh records which one an implementation matched (the "schema" table).

  check-typed: <deployments> <sum of spec.replicas> <containers> <ports> <sum of containerPort>
               <env entries> <code points of every container image> <labels> <paused> <numsum>
      Only for the deployments input (exit 3 otherwise), decoded into the Deployment model below;
      every document is one Deployment. labels counts metadata.labels entries of the Deployment and
      of its pod template; paused counts spec.paused == true; numsum is as above over every
      spec.minReadyRatio.

  The Deployment model (mirrored by every typed harness; absent optional fields are empty):
    Deployment   { apiVersion: str, kind: str, metadata: Metadata, spec: DeploymentSpec }
    Metadata     { name: str, namespace: str, labels: map<str,str>, annotations?: map<str,str> }
    DeploymentSpec { replicas: int, minReadyRatio: float64, paused: bool, revisionHistoryLimit?: int,
                   selector: { matchLabels: map<str,str> },
                   strategy: { type: str, rollingUpdate?: { maxSurge: str, maxUnavailable: str } },
                   template: { metadata: Metadata, spec: PodSpec } }
    PodSpec      { serviceAccountName?: str, nodeSelector?: map<str,str>, containers: [Container],
                   volumes?: [Volume] }
    Container    { name: str, image: str, imagePullPolicy: str, args?: [str],
                   ports?: [{ name: str, containerPort: int, protocol: str }],
                   env?: [{ name: str, value: str }],
                   resources: { limits: { cpu: str, memory: str }, requests: { cpu: str, memory: str } } }
    Volume       { name: str, configMap?: { name: str } }
    (int is a signed 32- or 64-bit integer; every str is a string in the input, quoted where it would
    otherwise resolve to another type.)

Which lines a track accepts (run.sh): events: check-events; tree: check-text or check-value; native:
check-value; typed: check-typed; emit, roundtrip, preserve: any of check-events, check-text,
check-value, computed by parsing the emitted text again with the same implementation (the same form
it uses for its tree), so the output must say what the input said.
"""
import math
import re
import struct
import sys

import yaml

try:
    LOADER = yaml.CSafeLoader
except AttributeError:  # PyYAML built without LibYAML: the pure-Python parser gives the same events
    LOADER = yaml.SafeLoader

MASK = (1 << 64) - 1
NULLS = ("", "~", "null", "Null", "NULL")
CORE = "tag:yaml.org,2002:"
INT = re.compile(r"[-+]?[0-9]+$|0o[0-7]+$|0x[0-9a-fA-F]+$")
FLOAT = re.compile(r"[-+]?(\.[0-9]+|[0-9]+(\.[0-9]*)?)([eE][-+]?[0-9]+)?$")
INF = re.compile(r"[-+]?\.(inf|Inf|INF)$")
NAN = re.compile(r"\.(nan|NaN|NAN)$")


def bits(value):
    """The bit pattern of the nearest double to a number, -0 counted as +0"""
    return struct.unpack("<Q", struct.pack("<d", float(value) + 0.0))[0]


def streams(path):
    """The input's YAML streams: the file, or each NUL-separated part of a .batch file"""
    with open(path, "rb") as f:
        data = f.read()
    parts = data.split(b"\0") if path.endswith(".batch") else [data]
    return [p.decode("utf-8") for p in parts if p.strip(b"\0")]


def plain(event):
    return event.style in (None, "") and event.implicit[0]


def core_scalar(event):
    """(kind, number) of a scalar under the YAML 1.2 Core schema: kind is string, number, true, false,
    null or other"""
    tag, value = event.tag, event.value
    if tag is not None and tag != "!":
        if not tag.startswith(CORE):
            return "other", None
        tag = tag[len(CORE):]
        if tag == "str":
            return "string", None
        if tag in ("int", "float", "bool", "null"):
            kind, number = resolve(value)
            if kind in ("string",):
                raise ValueError(f"!!{tag} {value!r} does not resolve")
            return kind, number
        return "other", None
    if not plain(event):
        return "string", None
    return resolve(value)


def resolve(value):
    if value in NULLS:
        return "null", None
    if value in ("true", "True", "TRUE"):
        return "true", None
    if value in ("false", "False", "FALSE"):
        return "false", None
    if INT.match(value):
        if value.startswith("0o"):
            return "number", int(value[2:], 8)
        if value.startswith("0x"):
            return "number", int(value[2:], 16)
        return "number", int(value)
    if FLOAT.match(value):
        return "number", float(value)
    if INF.match(value):
        return "number", float("-inf") if value.startswith("-") else float("inf")
    if NAN.match(value):
        return "number", float("nan")
    return "string", None


class Events:
    def __init__(self):
        self.docs = self.maps = self.seqs = self.scalars = self.aliases = self.nulls = self.chars = 0

    def add(self, text):
        for e in yaml.parse(text, Loader=LOADER):
            if isinstance(e, yaml.DocumentStartEvent):
                self.docs += 1
            elif isinstance(e, yaml.MappingStartEvent):
                self.maps += 1
            elif isinstance(e, yaml.SequenceStartEvent):
                self.seqs += 1
            elif isinstance(e, yaml.ScalarEvent):
                self.scalars += 1
                if plain(e) and e.value in NULLS:
                    self.nulls += 1
                else:
                    self.chars += len(e.value)
            elif isinstance(e, yaml.AliasEvent):
                self.aliases += 1

    def line(self):
        return (f"check-events: {self.docs} {self.maps} {self.seqs} {self.scalars} {self.aliases} {self.nulls} "
                f"{self.chars}")


def tally_tree(text, size, leaf, key_walked):
    """Counts over the node tree of one stream, aliases expanded, from its events: every node's tally
    is a list of `size` integers (index 0 unused for docs); a completed anchored node's tally is kept
    for its aliases. leaf(event) gives a scalar's tally; maps add to index 1, seqs to 2; with
    key_walked False a mapping key's tally is dropped and index 3 (keys) counts the entries."""
    total = [0] * size
    stack = []  # [kind, anchor, tally, items so far]
    anchors = {}

    def finish(node_tally, anchor):
        if anchor is not None:
            anchors[anchor] = list(node_tally)
        if not stack:
            for i in range(size):
                total[i] += node_tally[i]
            return
        parent = stack[-1]
        is_key = parent[0] == "map" and parent[3] % 2 == 0
        parent[3] += 1
        if is_key and not key_walked:
            parent[2][3] += 1
            return
        for i in range(size):
            parent[2][i] += node_tally[i]

    for e in yaml.parse(text, Loader=LOADER):
        if isinstance(e, yaml.DocumentStartEvent):
            total[0] += 1
        elif isinstance(e, yaml.MappingStartEvent):
            t = [0] * size
            t[1] = 1
            stack.append(["map", e.anchor, t, 0])
        elif isinstance(e, yaml.SequenceStartEvent):
            t = [0] * size
            t[2] = 1
            stack.append(["seq", e.anchor, t, 0])
        elif isinstance(e, (yaml.MappingEndEvent, yaml.SequenceEndEvent)):
            _, anchor, t, _ = stack.pop()
            finish(t, anchor)
        elif isinstance(e, yaml.ScalarEvent):
            finish(leaf(e), e.anchor)
        elif isinstance(e, yaml.AliasEvent):
            finish(anchors[e.anchor], None)
    return total


def text_leaf(e):
    t = [0] * 6  # docs maps seqs scalars nulls chars
    t[3] = 1
    if plain(e) and e.value in NULLS:
        t[4] = 1
    else:
        t[5] = len(e.value)
    return t


# check-value indexes: 0 docs, 1 maps, 2 seqs, 3 keys, 4 strings, 5 numbers, 6 trues, 7 falses, 8 nulls,
# 9 others, 10 chars, 11 numsum
KIND_INDEX = {"string": 4, "number": 5, "true": 6, "false": 7, "null": 8, "other": 9}


def core_leaf(e):
    t = [0] * 12
    kind, number = core_scalar(e)
    t[KIND_INDEX[kind]] = 1
    if kind == "string":
        t[10] = len(e.value)
    elif kind == "number":
        t[11] = bits(number)
    return t


class Values:
    """check-value over native objects (the YAML 1.1 line: PyYAML's safe_load_all)"""

    def __init__(self):
        self.t = [0] * 12

    def walk(self, v):
        t = self.t
        if isinstance(v, dict):
            t[1] += 1
            t[3] += len(v)
            for x in v.values():
                self.walk(x)
        elif isinstance(v, list):
            t[2] += 1
            for x in v:
                self.walk(x)
        elif isinstance(v, str):
            t[4] += 1
            t[10] += len(v)
        elif v is True:
            t[6] += 1
        elif v is False:
            t[7] += 1
        elif v is None:
            t[8] += 1
        elif isinstance(v, (int, float)):
            t[5] += 1
            t[11] = (t[11] + bits(v)) & MASK
        else:
            t[9] += 1


def value_line(t):
    return "check-value: " + " ".join(str(x) for x in t[:11]) + f" {t[11] & MASK:016x}"


def text_line(t):
    return "check-text: " + " ".join(str(x) for x in t)


def typed_line(texts):
    deployments = []
    for text in texts:
        deployments += [d for d in yaml.load_all(text, Loader=LOADER)]
    containers = [c for d in deployments for c in d["spec"]["template"]["spec"]["containers"]]
    ports = [p for c in containers for p in c.get("ports") or []]
    numsum = 0
    for d in deployments:
        numsum = (numsum + bits(d["spec"]["minReadyRatio"])) & MASK
    return "check-typed: " + " ".join(str(x) for x in (
        len(deployments), sum(d["spec"]["replicas"] for d in deployments), len(containers), len(ports),
        sum(p["containerPort"] for p in ports), sum(len(c.get("env") or []) for c in containers),
        sum(len(c["image"]) for c in containers),
        sum(len(d["metadata"].get("labels") or {}) + len(d["spec"]["template"]["metadata"].get("labels") or {})
            for d in deployments),
        sum(1 for d in deployments if d["spec"]["paused"] is True), f"{numsum:016x}"))


def lines(track, path):
    """The acceptable (label, line) pairs of a track for an input"""
    texts = streams(path)
    if track == "typed":
        if not path.rsplit("/", 1)[-1].startswith("deployments."):
            return None
        return [("-", typed_line(texts))]
    out = []
    if track in ("events", "emit", "roundtrip", "preserve"):
        ev = Events()
        for text in texts:
            ev.add(text)
        out.append(("-", ev.line()))
    if track in ("tree", "emit", "roundtrip", "preserve"):
        t = [0] * 6
        for text in texts:
            for i, x in enumerate(tally_tree(text, 6, text_leaf, True)):
                t[i] += x
        out.append(("-", text_line(t)))
    if track in ("tree", "native", "emit", "roundtrip", "preserve"):
        core = [0] * 12
        old = Values()
        for text in texts:
            for i, x in enumerate(tally_tree(text, 12, core_leaf, False)):
                core[i] = (core[i] + x) & MASK if i == 11 else core[i] + x
            for doc in yaml.load_all(text, Loader=LOADER):
                old.t[0] += 1
                old.walk(doc)
        a, b = value_line(core), value_line(old.t)
        if a == b:
            out.append(("1.2+1.1", a))
        else:
            out.append(("1.2", a))
            out.append(("1.1", b))
    return out


def main():
    track, path = sys.argv[1], sys.argv[2]
    result = lines(track, path)
    if result is None:
        sys.exit(3)
    for label, line in result:
        print(f"{label} {line}")


if __name__ == "__main__":
    main()
