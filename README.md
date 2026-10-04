# YamlBeef

A YAML 1.2 parser and emitter for the [Beef](https://www.beeflang.org/) programming language, for
configuration and data files: fully checked, fast, with located errors and a style-preserving mode for
hand-edited configs. The fifth format library after [TomlBeef](https://github.com/mdsitton/TomlBeef),
KdlBeef, XmlBeef and JsonBeef, built on their shared core,
[FormatCore](https://github.com/mdsitton/FormatCore).

**Status: phase 1 of 7.** The event reader (`YamlReader`) passes the whole yaml-test-suite (402/402,
from memory and from streams); documents, schemas, the emitter and typed mapping come next. The plan,
requirements, design and research are in `docs/`:

- [`docs/plan.md`](docs/plan.md) — requirements, design, phases, open questions
- [`docs/architecture.md`](docs/architecture.md) — how the reader works
- [`docs/status.md`](docs/status.md) — the verification baseline and open items
- [`docs/spec-reference.md`](docs/spec-reference.md) — YAML 1.2.2 rule by rule, with edge cases
- [`docs/test-suites.md`](docs/test-suites.md) — the YAML test suite and corpora
- [`docs/implementation-survey.md`](docs/implementation-survey.md) — existing implementations and the FormatCore fit
- [`bench/compare/`](bench/compare/) — benchmark of the existing implementations

## License

MIT (see `LICENSE`).
