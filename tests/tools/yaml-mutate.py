#!/usr/bin/env python3
"""Writes mutated copies of YAML inputs for test-yaml-fuzz.sh: deterministic (seeded) byte deletions,
insertions of YAML's special characters, swapped and duplicated lines, tabs for spaces.

Usage: yaml-mutate.py OUT_DIR SEED COUNT INPUT...      (COUNT mutants per input, named <n>-<k>.yaml)
"""
import os
import random
import sys

SPECIALS = [b":", b" ", b"-", b"?", b"#", b"\t", b"\n", b"[", b"]", b"{", b"}", b",", b"'", b'"', b"\\",
            b"&a", b"*a", b"!t", b"|", b">", b"---", b"...", b"%YAML 1.2", b"\xc3\xa9", b"\xff", b"\x00", b"  "]


def mutate(data, rng):
    data = bytearray(data)
    for _ in range(rng.randint(1, 4)):
        kind = rng.randrange(5)
        pos = rng.randrange(len(data) + 1)
        if kind == 0 and data:
            del data[pos:pos + rng.randint(1, 3)]
        elif kind == 1:
            data[pos:pos] = rng.choice(SPECIALS)
        elif kind == 2:
            lines = bytes(data).split(b"\n")
            if len(lines) > 2:
                i, j = rng.randrange(len(lines)), rng.randrange(len(lines))
                lines[i], lines[j] = lines[j], lines[i]
                data = bytearray(b"\n".join(lines))
        elif kind == 3:
            lines = bytes(data).split(b"\n")
            i = rng.randrange(len(lines))
            lines.insert(i, lines[i])
            data = bytearray(b"\n".join(lines))
        else:
            i = bytes(data).find(b"  ", pos)
            if i >= 0:
                data[i:i + 1] = b"\t"
    return bytes(data)


def main():
    out, seed, count = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    rng = random.Random(seed)
    for n, path in enumerate(sys.argv[4:]):
        with open(path, "rb") as f:
            data = f.read()
        for k in range(count):
            with open(os.path.join(out, f"{n}-{k}.yaml"), "wb") as f:
                f.write(mutate(data, rng))


if __name__ == "__main__":
    main()
