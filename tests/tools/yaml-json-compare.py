#!/usr/bin/env python3
"""Compare two files as JSON sequences (docs/test-suites.md §7.4).

Usage: yaml-json-compare.py EXPECTED ACTUAL

Each file holds zero or more JSON texts, one after another (yaml-test-suite's in.json: one per document,
pretty-printed and concatenated; YamlTester -json: one per line). They are equal when they hold as many
texts and each pair is equal under Python equality: objects unordered, numbers by value (decimals, so
64-bit integers are not rounded through a double), strings exactly. Exit 0 when equal, 1 (with the
first difference on stderr) when not, 2 when a file is not a JSON sequence.
"""
import decimal
import json
import sys


def read_sequence(path):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    decoder = json.JSONDecoder(parse_float=decimal.Decimal, parse_int=decimal.Decimal)
    values = []
    pos = 0
    while True:
        while pos < len(text) and text[pos] in " \t\r\n":
            pos += 1
        if pos == len(text):
            return values
        value, pos = decoder.raw_decode(text, pos)
        values.append(value)


def main():
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        expected = read_sequence(sys.argv[1])
        actual = read_sequence(sys.argv[2])
    except (ValueError, OSError) as error:
        print(f"not a JSON sequence: {error}", file=sys.stderr)
        return 2
    if len(expected) != len(actual):
        print(f"{len(expected)} documents expected, {len(actual)} written", file=sys.stderr)
        return 1
    for index, (e, a) in enumerate(zip(expected, actual)):
        if e != a:
            print(f"document {index + 1}: expected {json.dumps(e, default=str)}, got {json.dumps(a, default=str)}",
                  file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
