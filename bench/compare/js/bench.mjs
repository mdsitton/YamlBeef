// JavaScript YAML benchmark (Node): node bench.mjs <mode> <input> <min-samples>   (node bench.mjs <impl>-suite <listfile>)
// A mode is <impl>-<track>:
//   jsyaml   js-yaml 5.4.2 (a rewrite with an event layer; YAML 1.2 Core schema by default; its default
//            maxDepth of 100 nested collections is kept):
//              events    parseEvents (a flat array of events holding source offsets) and getScalarValue
//                        on every scalar, so every value is decoded
//              tree      parseEvents + eventsToAst: js-yaml's AST (Document, ScalarNode keeping the
//                        scalar's text and style, MappingNode, SequenceNode, AliasNode)
//              native    loadAll into plain objects, arrays, strings, numbers, booleans, null
//              emit      dump of each document's values ("---\n" before each document)
//              roundtrip loadAll + dump
//              suite     parseEvents, written in the test.event format (tags resolved here: !!x, !<...>,
//                        %TAG handles)
//   yaml     yaml (eemeli) 2.9.1 (YAML 1.2 Core schema by default):
//              tree      parseAllDocuments into Document objects (YAMLMap, YAMLSeq, Pair, Scalar with
//                        its resolved value, Alias; comments and styles kept); checked by value
//              native    parseAllDocuments + toJS({ maxAliasCount: -1 }) per document (YAML.parse reads
//                        one document only; toJS's default limit of 100 aliases is lifted for the
//                        anchors input)
//              emit      YAML.stringify of each document's values ("---\n" before each document)
//              roundtrip parseAllDocuments + toJS + stringify
//              preserve  parseAllDocuments + Document.toString, joined (comments, styles, anchors
//                        kept); also prints whether the output equals the input byte for byte
//              suite     the library's own test-suite adapter (dist/test-events.js, which derives the
//                        events from parseAllDocuments's Documents)
//            No event mode: its Lexer/Parser produce a concrete syntax tree of source tokens, not
//            events (implicit empty nodes have no token; resolving them is the Composer's work).
// The UTF-8 input is decoded to a string outside the timing (both libraries take strings). A .batch
// input is many YAML streams separated by NUL bytes, split before timing; one operation processes
// every stream once. Prints the check line (see ../reference.py) first; exits 1 on a parse error, 3
// (n/a) for a mode an implementation lacks (no typed track in JavaScript). Timings follow the shared
// rule (see measure and ../run.sh); the 1 s warm-up also lets the JIT optimize. MB/s is of the input,
// except emit: of the emitted text.
import { readFileSync } from "node:fs";
import process from "node:process";
import { createRequire } from "node:module";
import * as jsyaml from "js-yaml";
import YAML, { parseAllDocuments, isMap, isSeq, isScalar, isAlias, isPair } from "yaml";

const require = createRequire(import.meta.url);

function measure(minSamples, op) {
  const warm = process.hrtime.bigint();
  do op();
  while (process.hrtime.bigint() - warm < 1_000_000_000n);
  const start = process.hrtime.bigint();
  const samples = [];
  for (;;) {
    const t0 = process.hrtime.bigint();
    op();
    samples.push(Number(process.hrtime.bigint() - t0));
    const sorted = [...samples].sort((a, b) => a - b);
    const n = sorted.length;
    const median = n % 2 ? sorted[(n - 1) / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2;
    if (n >= minSamples && samples.filter((s) => s >= median * 0.9 && s <= median * 1.1).length >= 0.6 * n)
      return { median, n, converged: true };
    if (n >= 1000 || process.hrtime.bigint() - start >= 10_000_000_000n) return { median, n, converged: false };
  }
}

const f64 = new Float64Array(1);
const u64 = new BigUint64Array(f64.buffer);
const MASK = (1n << 64n) - 1n;
const NULLS = new Set(["", "~", "null", "Null", "NULL"]);

// Code points: UTF-16 units that are not low surrogates
function chars(s) {
  let n = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c < 0xdc00 || c > 0xdfff) n++;
  }
  return n;
}

// ---- check-value over plain JavaScript values ----
// docs maps seqs keys strings numbers trues falses nulls others chars numsum
function valueTally() {
  return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0n];
}

function addNumber(t, x) {
  f64[0] = Number(x) + 0.0;
  t[11] = (t[11] + u64[0]) & MASK;
}

function walkValue(v, t) {
  if (v === null || v === undefined) t[8]++;
  else if (Array.isArray(v)) {
    t[2]++;
    for (const x of v) walkValue(x, t);
  } else if (v instanceof Map) {
    t[1]++;
    t[3] += v.size;
    for (const x of v.values()) walkValue(x, t);
  } else if (typeof v === "string") {
    t[4]++;
    t[10] += chars(v);
  } else if (typeof v === "number" || typeof v === "bigint") {
    t[5]++;
    addNumber(t, v);
  } else if (v === true) t[6]++;
  else if (v === false) t[7]++;
  else if (typeof v === "object" && Object.getPrototypeOf(v) === Object.prototype) {
    t[1]++;
    for (const k in v) {
      t[3]++;
      walkValue(v[k], t);
    }
  } else t[9]++;
}

function valueLine(t) {
  return `check-value: ${t.slice(0, 11).join(" ")} ${t[11].toString(16).padStart(16, "0")}`;
}

function valuesCheck(docs) {
  const t = valueTally();
  t[0] = docs.length;
  for (const d of docs) walkValue(d, t);
  return valueLine(t);
}

// ---- js-yaml events and AST ----
const E = jsyaml.EVENT_ID;
const PLAIN = jsyaml.SCALAR_STYLE.PLAIN;

function jsyamlEventsLine(texts) {
  const c = [0, 0, 0, 0, 0, 0, 0]; // docs maps seqs scalars aliases nulls chars
  for (const text of texts) {
    for (const e of jsyaml.parseEvents(text, {})) {
      if (e.type === E.DOCUMENT) c[0]++;
      else if (e.type === E.MAPPING) c[1]++;
      else if (e.type === E.SEQUENCE) c[2]++;
      else if (e.type === E.ALIAS) c[4]++;
      else if (e.type === E.SCALAR) {
        c[3]++;
        const value = jsyaml.getScalarValue(text, e);
        if (e.style === PLAIN && e.tagStart < 0 && NULLS.has(value)) c[5]++;
        else c[6] += chars(value);
      }
    }
  }
  return "check-events: " + c.join(" ");
}

function jsyamlTextLine(docLists) {
  const c = [0, 0, 0, 0, 0, 0]; // docs maps seqs scalars nulls chars
  for (const docs of docLists) {
    for (const doc of docs) {
      c[0]++;
      const anchors = new Map();
      const walk = (n) => {
        if (n === null) {
          c[3]++;
          c[4]++;
          return;
        }
        if (n.kind === "alias") {
          walk(anchors.get(n.anchor));
          return;
        }
        if (n.anchor !== undefined) anchors.set(n.anchor, n);
        if (n.kind === "mapping") {
          c[1]++;
          for (const { key, value } of n.items) {
            walk(key);
            walk(value);
          }
        } else if (n.kind === "sequence") {
          c[2]++;
          for (const x of n.items) walk(x);
        } else {
          c[3]++;
          if (n.style === PLAIN && !n.tagged && NULLS.has(n.value)) c[4]++;
          else c[5] += chars(n.value);
        }
      };
      walk(doc.contents);
    }
  }
  return "check-text: " + c.join(" ");
}

// ---- yaml (eemeli) Document nodes, by value ----
function yamlDocsLine(docLists) {
  const t = valueTally();
  for (const docs of docLists) {
    for (const doc of docs) {
      t[0]++;
      const walk = (n) => {
        if (isAlias(n)) n = n.resolve(doc);
        if (n === null || n === undefined) t[8]++;
        else if (isMap(n)) {
          t[1]++;
          t[3] += n.items.length;
          for (const p of n.items) walk(p.value);
        } else if (isSeq(n)) {
          t[2]++;
          for (const x of n.items) walk(x);
        } else if (isScalar(n)) walkValue(n.value, t);
        else t[9]++;
      };
      walk(doc.contents);
    }
  }
  return valueLine(t);
}

function yamlParse(text) {
  const docs = parseAllDocuments(text);
  for (const d of docs) if (d.errors.length) throw d.errors[0];
  return docs;
}

function stringifyAll(docs, dump) {
  let s = "";
  for (const d of docs) s += "---\n" + dump(d);
  return s;
}

// ---- suite (test.event format) ----
function esc(s) {
  return s.replace(/\\/g, "\\\\").replace(/\n/g, "\\n").replace(/\t/g, "\\t").replace(/\x08/g, "\\b").replace(/\r/g, "\\r");
}

function jsyamlSuiteEvents(text, out) {
  const events = jsyaml.parseEvents(text, {}); // throws on an error before anything is written
  out.push("+STR");
  const stack = [];
  let handles = null;
  const tagOf = (e) => {
    if (e.tagStart < 0) return "";
    let raw = text.slice(e.tagStart, e.tagEnd);
    let tag;
    if (raw.startsWith("!<")) tag = raw.slice(2, -1);
    else {
      const m = /^(!(?:[0-9A-Za-z-]*!)?)(.*)$/.exec(raw);
      const handle = m[1];
      const suffix = decodeURIComponent(m[2]);
      if (handles.has(handle)) tag = handles.get(handle) + suffix;
      else if (handle === "!!") tag = "tag:yaml.org,2002:" + suffix;
      else tag = raw === "!" ? "!" : handle + suffix;
    }
    return ` <${tag}>`;
  };
  const anchorOf = (e) => (e.anchorStart >= 0 ? " &" + text.slice(e.anchorStart, e.anchorEnd) : "");
  const STYLE = { 1: ":", 2: "'", 3: '"', 4: "|", 5: ">" };
  for (const e of events) {
    switch (e.type) {
      case E.DOCUMENT:
        handles = new Map();
        for (const d of e.directives) if (d.kind === "tag") handles.set(d.handle, d.prefix);
        out.push(e.explicitStart ? "+DOC ---" : "+DOC");
        stack.push(e.explicitEnd ? "-DOC ..." : "-DOC");
        break;
      case E.MAPPING:
        out.push("+MAP" + (e.style === 2 ? " {}" : "") + anchorOf(e) + tagOf(e));
        stack.push("-MAP");
        break;
      case E.SEQUENCE:
        out.push("+SEQ" + (e.style === 2 ? " []" : "") + anchorOf(e) + tagOf(e));
        stack.push("-SEQ");
        break;
      case E.SCALAR:
        out.push("=VAL" + anchorOf(e) + tagOf(e) + " " + STYLE[e.style] + esc(jsyaml.getScalarValue(text, e)));
        break;
      case E.ALIAS:
        out.push("=ALI *" + text.slice(e.anchorStart, e.anchorEnd));
        break;
      case E.POP:
        out.push(stack.pop());
        break;
    }
  }
  out.push("-STR");
}

function suite(impl, listfile) {
  const dirs = readFileSync(listfile, "utf8").split("\n").filter((l) => l.trim());
  let testEvents = null;
  if (impl === "yaml") testEvents = require(require.resolve("yaml").replace(/index\.js$/, "test-events.js")).testEvents;
  for (const d of dirs) {
    const lines = [`=== ${d}`];
    let status = "ok";
    try {
      const text = new TextDecoder("utf-8", { fatal: true }).decode(readFileSync(d + "/in.yaml"));
      if (impl === "jsyaml") {
        const out = [];
        try {
          jsyamlSuiteEvents(text, out);
        } finally {
          lines.push(...out);
        }
      } else {
        const { events, error } = testEvents(text);
        lines.push(...events);
        if (error) status = "error";
      }
    } catch {
      status = "error";
    }
    lines.push(`+++ ${status}`);
    process.stdout.write(lines.join("\n") + "\n");
  }
}

const TRACKS = {
  jsyaml: ["events", "tree", "native", "emit", "roundtrip", "suite"],
  yaml: ["tree", "native", "emit", "roundtrip", "preserve", "suite"],
};

const [mode, path, minArg] = process.argv.slice(2);
const dash = (mode || "").indexOf("-");
const impl = mode ? mode.slice(0, dash) : "";
const track = mode ? mode.slice(dash + 1) : "";
if (!TRACKS[impl] || !path) {
  console.error("usage: node bench.mjs <jsyaml|yaml>-<track> <input> <min-samples>");
  process.exit(2);
}
if (!TRACKS[impl].includes(track)) process.exit(3);
if (track === "suite") {
  suite(impl, path);
  process.exit(0);
}
const data = readFileSync(path);
const decoder = new TextDecoder("utf-8", { fatal: true });
let parts = [data];
if (path.endsWith(".batch")) {
  parts = [];
  let start = 0;
  for (;;) {
    const i = data.indexOf(0, start);
    parts.push(data.subarray(start, i < 0 ? data.length : i));
    if (i < 0) break;
    start = i + 1;
  }
}
const texts = parts.filter((p) => p.some((b) => b !== 0)).map((p) => decoder.decode(p));
let total = data.length;

const jsyamlDump = (d) => jsyaml.dump(d);
const yamlDump = (d) => YAML.stringify(d);
const yamlNative = (text) => yamlParse(text).map((d) => d.toJS({ maxAliasCount: -1 }));

let op, check, identical;
try {
  if (impl === "jsyaml") {
    const load = (text) => jsyaml.loadAll(text);
    if (track === "events") {
      op = () => {
        for (const text of texts) {
          for (const e of jsyaml.parseEvents(text, {})) if (e.type === E.SCALAR) jsyaml.getScalarValue(text, e);
        }
      };
      check = jsyamlEventsLine(texts);
    } else if (track === "tree") {
      const ast = (text) => jsyaml.eventsToAst(jsyaml.parseEvents(text, {}), { source: text, schema: jsyaml.CORE_SCHEMA });
      op = () => texts.map(ast);
      check = jsyamlTextLine(texts.map(ast));
    } else if (track === "native") {
      op = () => texts.map(load);
      check = valuesCheck(texts.flatMap(load));
    } else {
      const parsed = texts.map(load);
      op = track === "emit" ? () => parsed.map((docs) => stringifyAll(docs, jsyamlDump))
        : () => texts.map((text) => stringifyAll(load(text), jsyamlDump));
      const outputs = parsed.map((docs) => stringifyAll(docs, jsyamlDump));
      check = valuesCheck(outputs.flatMap(load));
      if (track === "emit") total = outputs.reduce((n, s) => n + Buffer.byteLength(s), 0);
    }
  } else {
    if (track === "tree") {
      op = () => texts.map(yamlParse);
      check = yamlDocsLine(texts.map(yamlParse));
    } else if (track === "native") {
      op = () => texts.map(yamlNative);
      check = valuesCheck(texts.flatMap(yamlNative));
    } else if (track === "preserve") {
      const write = (docs) => docs.map((d) => d.toString()).join("");
      op = () => texts.map((text) => write(yamlParse(text)));
      const outputs = texts.map((text) => write(yamlParse(text)));
      check = yamlDocsLine(outputs.map(yamlParse));
      identical = outputs.every((s, i) => s === texts[i]);
    } else {
      const parsed = texts.map(yamlNative);
      op = track === "emit" ? () => parsed.map((docs) => stringifyAll(docs, yamlDump))
        : () => texts.map((text) => stringifyAll(yamlNative(text), yamlDump));
      const outputs = parsed.map((docs) => stringifyAll(docs, yamlDump));
      check = valuesCheck(outputs.flatMap(yamlNative));
      if (track === "emit") total = outputs.reduce((n, s) => n + Buffer.byteLength(s), 0);
    }
  }
} catch (e) {
  console.error(`parse error: ${e && e.message ? e.message.split("\n")[0] : e}`);
  process.exit(1);
}
console.log(check);
if (track === "preserve") console.log(`identical: ${identical ? 1 : 0}`);
if (process.env.CHECK_ONLY) process.exit(0); // development: the check line only, nothing timed
const { median, n, converged } = measure(Number(minArg), op);
const ms = median / 1e6;
console.log(`${ms.toFixed(3)} ms/op ${(total / 1048576 / (ms / 1000)).toFixed(1)} MB/s (n=${n}, ${converged ? "converged" : "capped"})`);
