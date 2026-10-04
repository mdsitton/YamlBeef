// The yaml-test-suite mode (protocol in ../suite.py): `yamlbench <impl>-suite <listfile>`.
//
// saphyr and yaml-rust2 print their parsers' events in test.event form. Their events carry anchor IDs
// (numbers), not names, and no flow/block or explicit-document-end flags, so those are recovered from
// the source text at the positions the parser reports: the anchor name is the `&name` token found by
// scanning back from the node's content over its properties; a collection is flow when its start
// position holds `[` or `{` (saphyr: when its end event spans a closing bracket); a document end is
// explicit when `...` is at its position. Tags are the parser's resolved handle + suffix. serde_yaml
// and serde-saphyr have no event API: accept/reject only (every document into a Value / IgnoredAny).
use std::borrow::Cow;
use std::collections::HashMap;
use std::io::Write;

fn esc(s: &str) -> String {
    let mut o = String::with_capacity(s.len());
    for c in s.chars() {
        match c {
            '\\' => o.push_str("\\\\"),
            '\n' => o.push_str("\\n"),
            '\t' => o.push_str("\\t"),
            '\u{8}' => o.push_str("\\b"),
            '\r' => o.push_str("\\r"),
            _ => o.push(c),
        }
    }
    o
}

/// The source as chars, for positions given in chars
struct Source {
    chars: Vec<char>,
}

impl Source {
    fn at(&self, i: usize) -> char {
        *self.chars.get(i).unwrap_or(&'\0')
    }
    fn starts_with(&self, i: usize, s: &str) -> bool {
        s.chars().enumerate().all(|(k, c)| self.at(i + k) == c)
    }
    /// The anchor name before the content at `i` (a node known to have one): the nearest token
    /// starting with `&`, scanning back over white space, tags, comments and, for an empty node whose
    /// position is the next token's, indicators
    fn anchor_before(&self, i: usize) -> String {
        let mut j = i;
        for _ in 0..8 {
            while j > 0 && self.at(j - 1).is_whitespace() {
                j -= 1;
            }
            let end = j;
            while j > 0 && !self.at(j - 1).is_whitespace() {
                j -= 1;
            }
            let token: String = self.chars[j..end].iter().collect();
            if let Some(name) = token.strip_prefix('&') {
                return name.trim_end_matches([',', ']', '}']).to_string();
            }
            if j == 0 {
                break;
            }
        }
        "?".to_string()
    }
}

fn props(anchor: Option<&str>, tag: Option<String>) -> String {
    let mut s = String::new();
    if let Some(a) = anchor {
        s.push_str(" &");
        s.push_str(a);
    }
    if let Some(t) = tag {
        s.push_str(" <");
        s.push_str(&t);
        s.push('>');
    }
    s
}

fn saphyr_events(text: &str, out: &mut Vec<String>) -> bool {
    use saphyr_parser::{Event, Parser, ScalarStyle};
    let src = Source { chars: text.chars().collect() };
    let mut names: HashMap<usize, String> = HashMap::new();
    let mut open: Vec<(usize, bool)> = Vec::new();
    let mut parser = Parser::new_from_str(text);
    let tag = |t: Option<Cow<saphyr_parser::Tag>>| t.map(|t| format!("{}{}", t.handle, t.suffix));
    while let Some(r) = parser.next_event() {
        let (e, span) = match r {
            Ok(x) => x,
            Err(_) => return false,
        };
        let (start, end) = (span.start.index(), span.end.index());
        let is_seq = matches!(e, Event::SequenceStart(..));
        let mut anchor = |id: usize| -> Option<String> {
            if id == 0 {
                return None;
            }
            let name = src.anchor_before(start);
            names.insert(id, name.clone());
            Some(name)
        };
        match e {
            Event::Nothing => {}
            Event::StreamStart => out.push("+STR".into()),
            Event::StreamEnd => {
                out.push("-STR".into());
                break;
            }
            Event::DocumentStart(explicit) => out.push(if explicit { "+DOC ---".into() } else { "+DOC".into() }),
            Event::DocumentEnd => {
                out.push(if end > start && src.starts_with(start, "...") { "-DOC ...".into() } else { "-DOC".into() })
            }
            Event::Alias(id) => out.push(format!("=ALI *{}", names.get(&id).cloned().unwrap_or("?".into()))),
            Event::Scalar(v, style, id, t) => {
                let a = anchor(id);
                let mark = match style {
                    ScalarStyle::Plain => ':',
                    ScalarStyle::SingleQuoted => '\'',
                    ScalarStyle::DoubleQuoted => '"',
                    ScalarStyle::Literal => '|',
                    ScalarStyle::Folded => '>',
                };
                out.push(format!("=VAL{} {}{}", props(a.as_deref(), tag(t)), mark, esc(&v)));
            }
            Event::SequenceStart(id, t) | Event::MappingStart(id, t) => {
                let a = anchor(id);
                let kind = if is_seq { "+SEQ" } else { "+MAP" };
                // Provisional flow flag, for the children: an opening bracket, or inside a flow
                // collection (a single-pair mapping in a flow sequence has no bracket)
                let parent_flow = open.last().map(|x| x.1).unwrap_or(false);
                open.push((out.len(), parent_flow || src.at(start) == if is_seq { '[' } else { '{' }));
                out.push(format!("{kind}{}", props(a.as_deref(), tag(t))));
            }
            Event::SequenceEnd | Event::MappingEnd => {
                let seq = e == Event::SequenceEnd;
                out.push(if seq { "-SEQ".into() } else { "-MAP".into() });
                if let Some((i, _)) = open.pop() {
                    // A flow collection's end event spans its closing bracket (or the token before
                    // it); a block collection's is empty
                    let parent_flow = open.last().map(|x| x.1).unwrap_or(false);
                    if end > start || parent_flow {
                        let line = &out[i];
                        out[i] = format!("{} {}{}", &line[..4], if seq { "[]" } else { "{}" }, &line[4..]);
                    }
                }
            }
        }
    }
    true
}

fn yaml_rust2_events(text: &str, out: &mut Vec<String>) -> bool {
    use yaml_rust2::parser::{Event, Parser};
    use yaml_rust2::scanner::TScalarStyle;
    let src = Source { chars: text.chars().collect() };
    let mut names: HashMap<usize, String> = HashMap::new();
    let mut flows: Vec<bool> = Vec::new();
    let mut parser = Parser::new_from_str(text);
    let tag = |t: Option<yaml_rust2::parser::Tag>| t.map(|t| format!("{}{}", t.handle, t.suffix));
    loop {
        let (e, mark) = match parser.next_token() {
            Ok(x) => x,
            Err(_) => return false,
        };
        let start = mark.index();
        let is_seq = matches!(e, Event::SequenceStart(..));
        let mut anchor = |id: usize| -> Option<String> {
            if id == 0 {
                return None;
            }
            let name = src.anchor_before(start);
            names.insert(id, name.clone());
            Some(name)
        };
        match e {
            Event::Nothing => {}
            Event::StreamStart => out.push("+STR".into()),
            Event::StreamEnd => {
                out.push("-STR".into());
                break;
            }
            Event::DocumentStart => {
                out.push(if src.starts_with(start, "---") { "+DOC ---".into() } else { "+DOC".into() })
            }
            Event::DocumentEnd => out.push(if src.starts_with(start, "...") { "-DOC ...".into() } else { "-DOC".into() }),
            Event::Alias(id) => out.push(format!("=ALI *{}", names.get(&id).cloned().unwrap_or("?".into()))),
            Event::Scalar(v, style, id, t) => {
                let a = anchor(id);
                let m = match style {
                    TScalarStyle::Plain => ':',
                    TScalarStyle::SingleQuoted => '\'',
                    TScalarStyle::DoubleQuoted => '"',
                    TScalarStyle::Literal => '|',
                    TScalarStyle::Folded => '>',
                };
                out.push(format!("=VAL{} {}{}", props(a.as_deref(), tag(t)), m, esc(&v)));
            }
            Event::SequenceStart(id, t) | Event::MappingStart(id, t) => {
                let seq = is_seq;
                let a = anchor(id);
                let parent_flow = flows.last().copied().unwrap_or(false);
                let flow = parent_flow || if seq { src.at(start) == '[' } else { src.at(start) == '{' };
                flows.push(flow);
                let kind = if seq { "+SEQ" } else { "+MAP" };
                let marker = if !flow { "" } else if seq { " []" } else { " {}" };
                out.push(format!("{kind}{marker}{}", props(a.as_deref(), tag(t))));
            }
            Event::SequenceEnd => {
                flows.pop();
                out.push("-SEQ".into())
            }
            Event::MappingEnd => {
                flows.pop();
                out.push("-MAP".into())
            }
        }
    }
    true
}

fn serde_yaml_accepts(text: &str) -> bool {
    use serde::Deserialize;
    for doc in serde_yaml::Deserializer::from_str(text) {
        if serde_yaml::Value::deserialize(doc).is_err() {
            return false;
        }
    }
    true
}

fn serde_saphyr_accepts(text: &str) -> bool {
    serde_saphyr::from_multiple::<serde::de::IgnoredAny>(text).is_ok()
}

pub fn run(implementation: &str, listfile: &str) {
    let list = std::fs::read_to_string(listfile).unwrap_or_else(|e| crate::fail(e));
    let stdout = std::io::stdout();
    std::panic::set_hook(Box::new(|_| {}));
    for dir in list.lines().filter(|l| !l.is_empty()) {
        let mut o = stdout.lock();
        writeln!(o, "=== {dir}").unwrap();
        o.flush().unwrap();
        drop(o);
        let bytes = std::fs::read(format!("{dir}/in.yaml")).unwrap_or_default();
        let (ok, events) = match String::from_utf8(bytes) {
            Err(_) => (false, Vec::new()),
            Ok(text) => {
                let r = std::panic::catch_unwind(|| {
                    let mut events = Vec::new();
                    let ok = match implementation {
                        "saphyr" => saphyr_events(&text, &mut events),
                        "yaml-rust2" => yaml_rust2_events(&text, &mut events),
                        "serde_yaml" => serde_yaml_accepts(&text),
                        "serde-saphyr" => serde_saphyr_accepts(&text),
                        _ => std::process::exit(3),
                    };
                    (ok, events)
                });
                r.unwrap_or((false, Vec::new()))
            }
        };
        let mut o = stdout.lock();
        for e in &events {
            writeln!(o, "{e}").unwrap();
        }
        writeln!(o, "+++ {}", if ok { "ok" } else { "error" }).unwrap();
        o.flush().unwrap();
    }
}
