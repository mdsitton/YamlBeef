#!/usr/bin/env python3
"""The correctness track: runs one implementation over the official YAML test suite
(deps/yaml-test-suite, the data branch at data-2022-01-17: 402 cases, 95 of them invalid YAML) and
prints its pass counts.

    suite.py <command...>          prints "<valid accepted> <valid total> <invalid rejected>
                                   <invalid total> <events matched or -> <crashes>" on one line;
                                   with SUITE_DETAIL=1 also every failing case on stderr

The harness protocol (every bench harness has a suite mode): `<command> <listfile>` reads the case
directories listed in <listfile> (one absolute path per line) and, for each in order:

    === <directory>                 before parsing the case's in.yaml (read as bytes)
    <event lines>                   only from implementations with an event API: every event, as it
                                    is produced, in the suite's test.event format (+STR, +DOC ---,
                                    +MAP {} &anchor <tag>, =VAL &a <tag> :plain 'single "double
                                    |literal >folded, =ALI *a, -MAP, -SEQ, -DOC ..., -STR; in values
                                    \\ \\n \\t \\b \\r escaped)
    +++ ok | +++ error              the whole stream parsed, or the implementation reported an error

flushing stdout after each case. A case is parsed with the implementation's lowest-level complete API
(events where it has them, else its tree or composer, else its loader into native values; never a
typed mapping), so that schema and tag-construction rules do not reject valid syntax.

Scoring: a valid case (no `error` file) passes when it is accepted; its events match when they equal
test.event line for line. An invalid case passes when it is rejected (a crash or a hang is never a
pass). A harness that dies or hangs (no +++ line within TIMEOUT seconds, default 10) is restarted
after that case, which counts as a crash.
"""
import os
import subprocess
import sys
import tempfile
import threading
import queue

HERE = os.path.dirname(os.path.abspath(__file__))
SUITE = os.path.join(HERE, "deps", "yaml-test-suite")
TIMEOUT = float(os.environ.get("TIMEOUT", "10"))


def cases():
    out = []
    for name in sorted(os.listdir(SUITE)):
        d = os.path.join(SUITE, name)
        if not os.path.isdir(d) or name.startswith((".", "name", "tags")):
            continue
        if os.path.exists(os.path.join(d, "in.yaml")):
            out.append(d)
        else:
            for sub in sorted(os.listdir(d)):
                s = os.path.join(d, sub)
                if os.path.exists(os.path.join(s, "in.yaml")):
                    out.append(s)
    return out


def run(command, todo):
    """{case: (status, events)} for the cases a run of the harness got through; status is ok, error,
    or crash for the case it died on"""
    results = {}
    while todo:
        with tempfile.NamedTemporaryFile("w", delete=False, suffix=".list") as f:
            f.write("\n".join(todo) + "\n")
            listfile = f.name
        proc = subprocess.Popen(command + [listfile], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                stdin=subprocess.DEVNULL)
        lines = queue.Queue()

        def reader():
            for raw in proc.stdout:
                lines.put(raw.decode("utf-8", "replace").rstrip("\n"))
            lines.put(None)

        threading.Thread(target=reader, daemon=True).start()
        current, events = None, []
        while True:
            try:
                line = lines.get(timeout=TIMEOUT)
            except queue.Empty:
                proc.kill()
                line = None
            if line is None:
                break
            if line.startswith("=== "):
                current, events = line[4:], []
            elif line.startswith("+++ ") and current is not None:
                results[current] = (line[4:].strip(), events)
                current = None
            elif current is not None:
                events.append(line)
        proc.wait()
        os.unlink(listfile)
        if current is not None:
            results[current] = ("crash", events)
        done = set(results)
        rest = [c for c in todo if c not in done]
        if rest and len(rest) == len(todo):  # no progress at all: the harness does not run
            for c in rest:
                results[c] = ("crash", [])
            break
        todo = rest
    return results


def main():
    command = sys.argv[1:]
    all_cases = cases()
    results = run(command, all_cases)
    valid = [c for c in all_cases if not os.path.exists(os.path.join(c, "error"))]
    invalid = [c for c in all_cases if os.path.exists(os.path.join(c, "error"))]
    accepted = [c for c in valid if results.get(c, ("crash",))[0] == "ok"]
    rejected = [c for c in invalid if results.get(c, ("crash",))[0] == "error"]
    crashes = sum(1 for c in all_cases if results.get(c, ("crash",))[0] not in ("ok", "error"))
    has_events = any(results.get(c, ("", []))[1] for c in all_cases)
    matched = []
    if has_events:
        for c in valid:
            status, events = results.get(c, ("crash", []))
            with open(os.path.join(c, "test.event"), encoding="utf-8") as f:
                expected = [l for l in f.read().split("\n") if l != ""]
            if status == "ok" and events == expected:
                matched.append(c)
    if os.environ.get("SUITE_DETAIL"):
        for c in valid:
            if c not in accepted:
                print(f"rejected valid {os.path.relpath(c, SUITE)}: {results.get(c, ('crash',))[0]}", file=sys.stderr)
            elif has_events and c not in matched:
                print(f"events differ {os.path.relpath(c, SUITE)}", file=sys.stderr)
        for c in invalid:
            if c not in rejected:
                print(f"accepted invalid {os.path.relpath(c, SUITE)}: {results.get(c, ('crash',))[0]}", file=sys.stderr)
    print(f"{len(accepted)} {len(valid)} {len(rejected)} {len(invalid)} {len(matched) if has_events else '-'} {crashes}")


if __name__ == "__main__":
    main()
