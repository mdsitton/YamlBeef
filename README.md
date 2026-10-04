# YamlBeef

A YAML 1.2 parser and emitter for the [Beef](https://www.beeflang.org/) programming language, for
configuration and data files: fully checked, fast, with located errors and a style-preserving mode for
hand-edited configs. The fifth format library after [TomlBeef](https://github.com/mdsitton/TomlBeef),
KdlBeef, XmlBeef and JsonBeef, built on their shared core,
[FormatCore](https://github.com/mdsitton/FormatCore).

**Status: planning.** Nothing parses YAML yet. The plan, requirements and research are in `docs/`:

- [`docs/plan.md`](docs/plan.md) — requirements, design, phases, open questions
- [`docs/spec-reference.md`](docs/spec-reference.md) — YAML 1.2.2 rule by rule, with edge cases
- [`docs/test-suites.md`](docs/test-suites.md) — the YAML test suite and corpora
- [`docs/implementation-survey.md`](docs/implementation-survey.md) — existing implementations and the FormatCore fit
- [`bench/compare/`](bench/compare/) — benchmark of the existing implementations

## License

MIT (see `LICENSE`).
