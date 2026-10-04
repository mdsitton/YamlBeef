#!/usr/bin/env python3
"""Normalizes yaml-test-suite event text for the emitter checks (docs/test-suites.md §7.5).

Usage: yaml-events-normalize.py style|full FILE      (prints the normalized events)

style  what the emitter may change while keeping each node's style: `+DOC ---` and `-DOC ...` lose
       their markers; plain, single- and double-quoted scalars are one class (the emitter quotes a plain
       scalar that cannot stay plain, and may unquote one that can); anchors are renumbered in order of
       appearance.
full   only the data and tags: also every scalar style and the flow markers `{}` `[]`.
"""
import re
import sys


def normalize(lines, full):
    anchors = {}

    def anchor(name):
        if name not in anchors:
            anchors[name] = "a%d" % (len(anchors) + 1)
        return anchors[name]

    out = []
    for line in lines:
        line = line.rstrip("\n")
        if line.startswith("+DOC"):
            line = "+DOC"
        elif line.startswith("-DOC"):
            line = "-DOC"
        elif line.startswith("+MAP") or line.startswith("+SEQ"):
            if full:
                line = line.replace(" {}", "").replace(" []", "")
            line = re.sub(r" &(\S+)", lambda m: " &" + anchor(m.group(1)), line)
        elif line.startswith("=ALI"):
            line = "=ALI *" + anchor(line[6:])
        elif line.startswith("=VAL"):
            # =VAL [&anchor] [<tag>] <style><value>
            m = re.match(r"=VAL( &\S+)?( <[^>]*>)? ([:'\"|>])(.*)$", line)
            if m:
                props = ""
                if m.group(1):
                    props += " &" + anchor(m.group(1)[2:])
                if m.group(2):
                    props += m.group(2)
                style = m.group(3)
                if full or style in ":'\"":
                    style = ":"
                line = "=VAL" + props + " " + style + m.group(4)
        out.append(line)
    return out


def main():
    full = sys.argv[1] == "full"
    with open(sys.argv[2], encoding="utf-8", errors="surrogateescape") as f:
        lines = f.readlines()
    text = "".join(l + "\n" for l in normalize(lines, full))
    sys.stdout.buffer.write(text.encode("utf-8", "surrogateescape"))


if __name__ == "__main__":
    main()
