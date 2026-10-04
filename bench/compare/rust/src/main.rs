// Rust YAML benchmark: yamlbench <mode> <input> <min-samples>     (or yamlbench <impl>-suite <listfile>)
//
// Events (one pass over every event, nothing kept; check-events):
//   saphyr-parser-events  saphyr_parser::Parser::new_from_str, next_event() until the stream ends
//                         (scalar values are Cow<str>, borrowed where nothing was unescaped).
//   yaml-rust2-events     yaml_rust2::parser::Parser::new_from_str, next_token() until StreamEnd
//                         (every scalar an owned String).
// Tree (the library's document type, every document of every stream, then dropped):
//   saphyr-tree           saphyr::Yaml::load_from_parser over Parser::new_from_str (the borrowed &str
//                         input; Yaml::load_from_str goes through a char iterator and is slower);
//                         scalars resolved while loading (early_parse, its default), aliases cloned.
//                         Prints check-value.
//   yaml-rust2-tree       yaml_rust2::YamlLoader::load_from_str (Yaml enum: Real kept as text,
//                         aliases cloned). Prints check-value.
// Native (serde's generic value):
//   serde_yaml-native     serde_yaml::Deserializer::from_str, each document into serde_yaml::Value
//                         (the archived crate, over unsafe-libyaml; the legacy baseline).
// Typed (the Deployment model of ../reference.py, typed.rs; deployments.yaml only, else exit 3):
//   serde_yaml-typed      serde_yaml::Deserializer::from_str, each document into a Deployment.
//   serde-saphyr-typed    serde_saphyr::from_multiple::<Deployment> (its own granit-parser).
// Emit (the documents parsed untimed from the input, back to YAML text, one String per stream; MB/s
// of the emitted text), and roundtrip (parse + emit timed together; MB/s of the input):
//   saphyr-emit/-roundtrip       saphyr::YamlEmitter::dump per document (it writes "---" first)
//   yaml-rust2-emit/-roundtrip   yaml_rust2::YamlEmitter::dump per document
//   serde_yaml-emit/-roundtrip   serde_yaml::Serializer over every Value of the stream
// The emit/roundtrip check parses the emitted text again the same way and prints its check line.
// Suite (yaml-test-suite, see ../suite.py): saphyr-suite (saphyr-parser events), yaml-rust2-suite
// (its parser's events), serde_yaml-suite (every document into a Value), serde-saphyr-suite (every
// document into serde::de::IgnoredAny).
//
// An input is a .yaml file, or a .batch file: YAML streams separated by NUL bytes, split before timing;
// one run handles every stream once. Exit 1: parse error; 2: usage; 3: the mode does not apply.
// Timings follow the shared rule (see measure and ../run.sh).
use std::time::Instant;

mod suite;
mod typed;

/// The rule shared by every harness in bench/compare (see ../run.sh): warm up for at least 1 s, then
/// time single runs until at least `min_samples` were taken and at least 60% lie within ±10% of their
/// median, or 10 s / 1000 samples have passed. Returns the median sample in ns.
pub fn measure(min_samples: usize, mut op: impl FnMut()) -> (f64, usize, bool) {
    let warm = Instant::now();
    loop {
        op();
        if warm.elapsed().as_secs_f64() >= 1.0 {
            break;
        }
    }
    let start = Instant::now();
    let mut samples: Vec<f64> = Vec::new();
    loop {
        let t0 = Instant::now();
        op();
        samples.push(t0.elapsed().as_nanos() as f64);
        let mut sorted = samples.clone();
        sorted.sort_by(|a, b| a.partial_cmp(b).unwrap());
        let n = sorted.len();
        let median = if n % 2 == 1 { sorted[n / 2] } else { (sorted[n / 2 - 1] + sorted[n / 2]) / 2.0 };
        if n >= min_samples {
            let within = samples.iter().filter(|&&s| s >= median * 0.9 && s <= median * 1.1).count();
            if within as f64 >= 0.6 * n as f64 {
                return (median, n, true);
            }
        }
        if n >= 1000 || start.elapsed().as_secs_f64() >= 10.0 {
            return (median, n, false);
        }
    }
}

/// The bit pattern of a double, -0 counted as +0
pub fn bits(d: f64) -> u64 {
    (d + 0.0).to_bits()
}

pub fn is_null_text(s: &str) -> bool {
    matches!(s, "" | "~" | "null" | "Null" | "NULL")
}

/// check-events (see ../reference.py)
#[derive(Default)]
pub struct Events {
    pub docs: u64,
    pub maps: u64,
    pub seqs: u64,
    pub scalars: u64,
    pub aliases: u64,
    pub nulls: u64,
    pub chars: u64,
}

impl Events {
    fn scalar(&mut self, s: &str, plain: bool) {
        self.scalars += 1;
        if plain && is_null_text(s) {
            self.nulls += 1;
        } else {
            self.chars += s.chars().count() as u64;
        }
    }
    fn line(&self) -> String {
        format!(
            "check-events: {} {} {} {} {} {} {}",
            self.docs, self.maps, self.seqs, self.scalars, self.aliases, self.nulls, self.chars
        )
    }
}

/// check-value (see ../reference.py)
#[derive(Default)]
pub struct Values {
    pub docs: u64,
    pub maps: u64,
    pub seqs: u64,
    pub keys: u64,
    pub strings: u64,
    pub numbers: u64,
    pub trues: u64,
    pub falses: u64,
    pub nulls: u64,
    pub others: u64,
    pub chars: u64,
    pub numsum: u64,
}

impl Values {
    fn string(&mut self, s: &str) {
        self.strings += 1;
        self.chars += s.chars().count() as u64;
    }
    fn number(&mut self, d: f64) {
        self.numbers += 1;
        self.numsum = self.numsum.wrapping_add(bits(d));
    }
    fn boolean(&mut self, b: bool) {
        if b {
            self.trues += 1
        } else {
            self.falses += 1
        }
    }
    fn line(&self) -> String {
        format!(
            "check-value: {} {} {} {} {} {} {} {} {} {} {} {:016x}",
            self.docs, self.maps, self.seqs, self.keys, self.strings, self.numbers, self.trues, self.falses,
            self.nulls, self.others, self.chars, self.numsum
        )
    }

    fn saphyr(&mut self, y: &saphyr::Yaml) {
        use saphyr::{Scalar, Yaml};
        match y {
            Yaml::Value(s) => match s {
                Scalar::Null => self.nulls += 1,
                Scalar::Boolean(b) => self.boolean(*b),
                Scalar::Integer(i) => self.number(*i as f64),
                Scalar::FloatingPoint(f) => self.number(f.into_inner()),
                Scalar::String(s) => self.string(s),
            },
            Yaml::Sequence(v) => {
                self.seqs += 1;
                for x in v {
                    self.saphyr(x);
                }
            }
            Yaml::Mapping(m) => {
                self.maps += 1;
                self.keys += m.len() as u64;
                for x in m.values() {
                    self.saphyr(x);
                }
            }
            Yaml::Tagged(_, inner) => match **inner {
                Yaml::Sequence(_) | Yaml::Mapping(_) => self.saphyr(inner),
                _ => self.others += 1,
            },
            Yaml::Representation(..) | Yaml::Alias(_) | Yaml::BadValue => self.others += 1,
        }
    }

    fn yaml_rust2(&mut self, y: &yaml_rust2::Yaml) {
        use yaml_rust2::Yaml;
        match y {
            Yaml::Real(_) => match y.as_f64() {
                Some(f) => self.number(f),
                None => self.others += 1,
            },
            Yaml::Integer(i) => self.number(*i as f64),
            Yaml::String(s) => self.string(s),
            Yaml::Boolean(b) => self.boolean(*b),
            Yaml::Null => self.nulls += 1,
            Yaml::Array(v) => {
                self.seqs += 1;
                for x in v {
                    self.yaml_rust2(x);
                }
            }
            Yaml::Hash(m) => {
                self.maps += 1;
                self.keys += m.len() as u64;
                for x in m.values() {
                    self.yaml_rust2(x);
                }
            }
            Yaml::Alias(_) | Yaml::BadValue => self.others += 1,
        }
    }

    fn serde_yaml(&mut self, v: &serde_yaml::Value) {
        use serde_yaml::Value;
        match v {
            Value::Null => self.nulls += 1,
            Value::Bool(b) => self.boolean(*b),
            Value::Number(n) => match n.as_f64() {
                Some(f) => self.number(f),
                None => self.others += 1,
            },
            Value::String(s) => self.string(s),
            Value::Sequence(s) => {
                self.seqs += 1;
                for x in s {
                    self.serde_yaml(x);
                }
            }
            Value::Mapping(m) => {
                self.maps += 1;
                self.keys += m.len() as u64;
                for (_, x) in m {
                    self.serde_yaml(x);
                }
            }
            Value::Tagged(t) => match t.value {
                Value::Sequence(_) | Value::Mapping(_) => self.serde_yaml(&t.value),
                _ => self.others += 1,
            },
        }
    }
}

/// Exit 1 with the library's message (a parse error)
pub fn fail(e: impl std::fmt::Display) -> ! {
    eprintln!("parse error: {e}");
    std::process::exit(1)
}

fn na() -> ! {
    std::process::exit(3)
}

// ---- The operations ----

fn saphyr_parser_events(s: &str, ev: Option<&mut Events>) -> usize {
    use saphyr_parser::{Event, Parser, ScalarStyle};
    let mut parser = Parser::new_from_str(s);
    let mut touched = 0usize;
    let mut ev = ev;
    while let Some(r) = parser.next_event() {
        let (e, _) = r.unwrap_or_else(|e| fail(e));
        match e {
            Event::StreamEnd => break,
            Event::Scalar(v, style, _, _) => {
                touched += v.len();
                if let Some(t) = ev.as_deref_mut() {
                    t.scalar(&v, style == ScalarStyle::Plain);
                }
            }
            _ => {
                touched += 1;
                if let Some(t) = ev.as_deref_mut() {
                    match e {
                        Event::DocumentStart(_) => t.docs += 1,
                        Event::MappingStart(..) => t.maps += 1,
                        Event::SequenceStart(..) => t.seqs += 1,
                        Event::Alias(_) => t.aliases += 1,
                        _ => {}
                    }
                }
            }
        }
    }
    touched
}

fn yaml_rust2_events(s: &str, ev: Option<&mut Events>) -> usize {
    use yaml_rust2::parser::{Event, Parser};
    use yaml_rust2::scanner::TScalarStyle;
    let mut parser = Parser::new_from_str(s);
    let mut touched = 0usize;
    let mut ev = ev;
    loop {
        let (e, _) = parser.next_token().unwrap_or_else(|e| fail(e));
        match e {
            Event::StreamEnd => break,
            Event::Scalar(v, style, _, _) => {
                touched += v.len();
                if let Some(t) = ev.as_deref_mut() {
                    t.scalar(&v, style == TScalarStyle::Plain);
                }
            }
            _ => {
                touched += 1;
                if let Some(t) = ev.as_deref_mut() {
                    match e {
                        Event::DocumentStart => t.docs += 1,
                        Event::MappingStart(..) => t.maps += 1,
                        Event::SequenceStart(..) => t.seqs += 1,
                        Event::Alias(_) => t.aliases += 1,
                        _ => {}
                    }
                }
            }
        }
    }
    touched
}

fn saphyr_load(s: &str) -> Vec<saphyr::Yaml<'_>> {
    use saphyr::LoadableYamlNode;
    let mut parser = saphyr_parser::Parser::new_from_str(s);
    saphyr::Yaml::load_from_parser(&mut parser).unwrap_or_else(|e| fail(e))
}

fn yaml_rust2_load(s: &str) -> Vec<yaml_rust2::Yaml> {
    yaml_rust2::YamlLoader::load_from_str(s).unwrap_or_else(|e| fail(e))
}

fn serde_yaml_load(s: &str) -> Vec<serde_yaml::Value> {
    use serde::Deserialize;
    let mut out = Vec::new();
    for doc in serde_yaml::Deserializer::from_str(s) {
        out.push(serde_yaml::Value::deserialize(doc).unwrap_or_else(|e| fail(e)));
    }
    out
}

fn saphyr_emit(docs: &[saphyr::Yaml]) -> String {
    let mut out = String::new();
    for d in docs {
        let mut emitter = saphyr::YamlEmitter::new(&mut out);
        emitter.dump(d).unwrap_or_else(|e| fail(e));
        out.push('\n');
    }
    out
}

fn yaml_rust2_emit(docs: &[yaml_rust2::Yaml]) -> String {
    let mut out = String::new();
    for d in docs {
        let mut emitter = yaml_rust2::YamlEmitter::new(&mut out);
        emitter.dump(d).unwrap_or_else(|e| fail(e));
        out.push('\n');
    }
    out
}

fn serde_yaml_emit(docs: &[serde_yaml::Value]) -> String {
    use serde::Serialize;
    let mut buf = Vec::new();
    {
        let mut ser = serde_yaml::Serializer::new(&mut buf);
        for d in docs {
            d.serialize(&mut ser).unwrap_or_else(|e| fail(e));
        }
    }
    String::from_utf8(buf).unwrap()
}

fn serde_yaml_typed(s: &str) -> Vec<typed::Deployment> {
    use serde::Deserialize;
    let mut out = Vec::new();
    for doc in serde_yaml::Deserializer::from_str(s) {
        out.push(typed::Deployment::deserialize(doc).unwrap_or_else(|e| fail(e)));
    }
    out
}

fn serde_saphyr_typed(s: &str) -> Vec<typed::Deployment> {
    serde_saphyr::from_multiple::<typed::Deployment>(s).unwrap_or_else(|e| fail(e))
}

// ---- Checks ----

fn values_of<T>(streams: &[Vec<T>], walk: impl Fn(&mut Values, &T)) -> String {
    let mut t = Values::default();
    for docs in streams {
        for d in docs {
            t.docs += 1;
            walk(&mut t, d);
        }
    }
    t.line()
}

fn saphyr_check(texts: &[&str]) -> String {
    let streams: Vec<_> = texts.iter().map(|s| saphyr_load(s)).collect();
    values_of(&streams, |t, d| t.saphyr(d))
}

fn yaml_rust2_check(texts: &[&str]) -> String {
    let streams: Vec<_> = texts.iter().map(|s| yaml_rust2_load(s)).collect();
    values_of(&streams, |t, d| t.yaml_rust2(d))
}

fn serde_yaml_check(texts: &[&str]) -> String {
    let streams: Vec<_> = texts.iter().map(|s| serde_yaml_load(s)).collect();
    values_of(&streams, |t, d| t.serde_yaml(d))
}

fn print_result(m: (f64, usize, bool), bytes: usize) {
    let (ns, n, converged) = m;
    let ms = ns / 1e6;
    println!(
        "{:.3} ms/op {:.1} MB/s (n={}, {})",
        ms,
        bytes as f64 / 1048576.0 / (ms / 1000.0),
        n,
        if converged { "converged" } else { "capped" }
    );
}

/// Emit and roundtrip for one library: parse (untimed for emit), emit, check the emitted text with
/// `check`, then time
fn emit_modes<'a, T>(
    texts: &[&'a str],
    roundtrip: bool,
    n: usize,
    load: impl Fn(&'a str) -> Vec<T>,
    emit: impl Fn(&[T]) -> String,
    check: impl Fn(&[&str]) -> String,
) {
    let size: usize = texts.iter().map(|s| s.len()).sum();
    let outs: Vec<String> = texts.iter().map(|s| emit(&load(s))).collect();
    let refs: Vec<&str> = outs.iter().map(|s| s.as_str()).collect();
    println!("{}", check(&refs));
    let out_size: usize = outs.iter().map(|s| s.len()).sum();
    drop(refs);
    drop(outs);
    if roundtrip {
        let m = measure(n, || {
            for s in texts {
                std::hint::black_box(emit(&load(s)));
            }
        });
        print_result(m, size);
    } else {
        let parsed: Vec<Vec<T>> = texts.iter().map(|s| load(s)).collect();
        let m = measure(n, || {
            for d in &parsed {
                std::hint::black_box(emit(d));
            }
        });
        print_result(m, out_size);
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() >= 3 && args[1].ends_with("-suite") {
        suite::run(&args[1][..args[1].len() - "-suite".len()], &args[2]);
        return;
    }
    if args.len() != 4 {
        eprintln!("usage: yamlbench <mode> <input> <min-samples>");
        std::process::exit(2);
    }
    let mode = args[1].as_str();
    let path = args[2].as_str();
    let n: usize = args[3].parse().unwrap_or(5);
    let data = std::fs::read(path).unwrap_or_else(|e| {
        eprintln!("cannot read {path}: {e}");
        std::process::exit(2)
    });
    let text = String::from_utf8(data).unwrap_or_else(|e| fail(e));
    let texts: Vec<&str> = if path.ends_with(".batch") {
        text.split('\0').filter(|s| !s.is_empty()).collect()
    } else {
        vec![text.as_str()]
    };
    let size: usize = texts.iter().map(|s| s.len()).sum();
    let is_deployments = std::path::Path::new(path)
        .file_name()
        .map(|f| f.to_string_lossy().starts_with("deployments."))
        .unwrap_or(false);

    match mode {
        "saphyr-parser-events" | "yaml-rust2-events" => {
            let f = if mode == "saphyr-parser-events" { saphyr_parser_events } else { yaml_rust2_events };
            let mut t = Events::default();
            for s in &texts {
                f(s, Some(&mut t));
            }
            println!("{}", t.line());
            let m = measure(n, || {
                for s in &texts {
                    std::hint::black_box(f(s, None));
                }
            });
            print_result(m, size);
        }
        "saphyr-tree" => {
            println!("{}", saphyr_check(&texts));
            let m = measure(n, || {
                for s in &texts {
                    std::hint::black_box(saphyr_load(s));
                }
            });
            print_result(m, size);
        }
        "yaml-rust2-tree" => {
            println!("{}", yaml_rust2_check(&texts));
            let m = measure(n, || {
                for s in &texts {
                    std::hint::black_box(yaml_rust2_load(s));
                }
            });
            print_result(m, size);
        }
        "serde_yaml-native" => {
            println!("{}", serde_yaml_check(&texts));
            let m = measure(n, || {
                for s in &texts {
                    std::hint::black_box(serde_yaml_load(s));
                }
            });
            print_result(m, size);
        }
        "serde_yaml-typed" | "serde-saphyr-typed" => {
            if !is_deployments {
                na();
            }
            let f = if mode == "serde_yaml-typed" { serde_yaml_typed } else { serde_saphyr_typed };
            let mut all = Vec::new();
            for s in &texts {
                all.extend(f(s));
            }
            println!("{}", typed::check_line(&all));
            drop(all);
            let m = measure(n, || {
                for s in &texts {
                    std::hint::black_box(f(s));
                }
            });
            print_result(m, size);
        }
        "saphyr-emit" | "saphyr-roundtrip" => {
            emit_modes(&texts, mode.ends_with("roundtrip"), n, saphyr_load, saphyr_emit, saphyr_check)
        }
        "yaml-rust2-emit" | "yaml-rust2-roundtrip" => emit_modes(
            &texts,
            mode.ends_with("roundtrip"),
            n,
            yaml_rust2_load,
            yaml_rust2_emit,
            yaml_rust2_check,
        ),
        "serde_yaml-emit" | "serde_yaml-roundtrip" => emit_modes(
            &texts,
            mode.ends_with("roundtrip"),
            n,
            serde_yaml_load,
            serde_yaml_emit,
            serde_yaml_check,
        ),
        _ => na(),
    }
}
