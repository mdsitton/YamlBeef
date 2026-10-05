# YamlBeef

A YAML 1.2 parser and emitter for the [Beef](https://www.beeflang.org/) programming language, for
configuration and data files: fully checked, fast, with located errors and a style-preserving mode for
hand-edited configs. The fifth format library after [TomlBeef](https://github.com/mdsitton/TomlBeef),
KdlBeef, XmlBeef and JsonBeef, built on their shared core,
[FormatCore](https://github.com/mdsitton/FormatCore).

**Status: all seven phases of the plan are done.** The event reader (`YamlReader`) and documents (`YamlDocument`, `YamlStream`:
Core, JSON, failsafe and YAML 1.1 schemas, aliases as references, duplicate keys checked, JSON output)
pass the whole yaml-test-suite (402/402, from memory and from streams). They read UTF-8, UTF-16 and
UTF-32, give nodes their line and column, limit what hostile input can cost
(`YamlReadConfig.Untrusted`), and can report every error rather than the first (`CollectErrors`).
`YamlWriter` writes YAML (plain where it stays the same value, quoted where a YAML 1.1 reader would
retype it). A document read with `PreserveStyle` writes back byte for byte, comments and layout
included, with only what was edited written anew. `[YamlObject]` maps classes and structs to YAML and
back (`YamlSerializer.Read`, `Write`), with located errors and paths (`/spec/replicas`), and class
hierarchies named by a key or a tag (`Discriminator`).
Events run at 3–4× libyaml on real-world files and documents faster than rapidyaml's tree on most inputs
(`docs/status.md`, "Speed").
Merge keys (`<<`) apply by default; a lenient mode and YAML 1.1's timestamps and binary data are
there for the files that need them. Open items and the defaults awaiting confirmation are in
`docs/status.md`. The plan, requirements, design and research are in `docs/`:

- [`docs/plan.md`](docs/plan.md) — requirements, design, phases, open questions
- [`docs/architecture.md`](docs/architecture.md) — how the reader works
- [`docs/status.md`](docs/status.md) — the verification baseline and open items
- [`docs/spec-reference.md`](docs/spec-reference.md) — YAML 1.2.2 rule by rule, with edge cases
- [`docs/test-suites.md`](docs/test-suites.md) — the YAML test suite and corpora
- [`docs/implementation-survey.md`](docs/implementation-survey.md) — existing implementations and the FormatCore fit
- [`bench/compare/`](bench/compare/) — benchmark of the existing implementations

## License

MIT (see `LICENSE`).
