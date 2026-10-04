#!/bin/bash
# Collect-errors and streams against mutated inputs (tests/tools/yaml-mutate.py: deletions, YAML's special
# characters inserted, lines swapped and duplicated, tabs). Every mutant of the suite's inputs and of a
# corpus sample must, through YamlTester:
#   - exit 0 or 1 (never a crash, a timeout, or exit 5: collect-errors left the events unbalanced);
#   - print the same events and errors from memory as through 1-byte stream reads, with -collect (but
#     that UTF-16/32 encoding errors, found up front in memory, may follow events in a stream);
#   - report as its first -collect error the error a plain read stops at.
# Usage: bash ./test-yaml-fuzz.sh [seed] [mutants per input]     (Debug binary; BIN= for Release)
# Details go to test-yaml-fuzz.log.

source "$(dirname "$0")/tools/test-lib.sh"

BIN="${BIN:-./build/Debug_Linux64/YamlTester/YamlTester}"
SEED="${1:-1}"
COUNT="${2:-3}"
SUITE="tests/suites/yaml-test-suite"
CORPORA="tests/suites/corpora"

tl_require_bin "$BIN"
tl_require "$SUITE" "Fetch the suites with: bash tests/fetch-suites.sh"
tl_tmpdir
tl_log_start test-yaml-fuzz.log "mutated inputs" "Binary: $BIN" "Seed: $SEED, $COUNT mutants per input"

inputs=$(find "$SUITE" -mindepth 2 -maxdepth 3 -name in.yaml -not -path "$SUITE/name/*" -not -path "$SUITE/tags/*" | sort)
# A fixed corpus sample: every 50th file
inputs+=" $(find "$CORPORA" -type f \( -name '*.yaml' -o -name '*.yml' \) -size -64k | sort | awk 'NR % 50 == 1' | tr '\n' ' ')"
mkdir -p "$TL_TMP/m"
# shellcheck disable=SC2086
python3 tests/tools/yaml-mutate.py "$TL_TMP/m" "$SEED" "$COUNT" $inputs

total=0
failed=0
for file in "$TL_TMP"/m/*.yaml; do
	total=$((total + 1))
	tl_run "$BIN" -collect "$file"
	if [ "$TL_CLASS" != accepted ] && [ "$TL_CLASS" != rejected ]; then
		failed=$((failed + 1))
		cp "$file" "$TL_TMP/failed-$total.yaml"
		echo "FAIL $(basename "$file"): $TL_CLASS (exit $TL_STATUS) $(tail -1 "$TL_TMP/err")"
		tl_log "$(basename "$file"): $TL_CLASS (exit $TL_STATUS)" "$file" "$TL_TMP/err"
		continue
	fi
	cat "$TL_TMP/out" "$TL_TMP/err" > "$TL_TMP/memory"
	head -1 "$TL_TMP/err" > "$TL_TMP/first"
	cp "$TL_TMP/err" "$TL_TMP/memory-err"
	tl_run "$BIN" -collect -stream 1 "$file"
	cat "$TL_TMP/out" "$TL_TMP/err" > "$TL_TMP/stream"
	# UTF-16 and UTF-32 are decoded up front from memory and as they are read from a stream: an
	# encoding error comes before every event, or after those before it. The errors must still agree.
	if grep -q ': InvalidEncoding: ' "$TL_TMP/err" && cmp -s "$TL_TMP/err" "$TL_TMP/memory-err"; then
		:
	elif ! cmp -s "$TL_TMP/memory" "$TL_TMP/stream"; then
		failed=$((failed + 1))
		echo "FAIL $(basename "$file"): the stream read differs from memory"
		tl_log "$(basename "$file"): stream differs" "$file" "$TL_TMP/memory" "$TL_TMP/stream"
		continue
	fi
	tl_run "$BIN" "$file"
	if ! head -1 "$TL_TMP/err" | cmp -s - "$TL_TMP/first"; then
		failed=$((failed + 1))
		echo "FAIL $(basename "$file"): the first collected error differs from the plain read's"
		tl_log "$(basename "$file"): first error differs" "$file" "$TL_TMP/first" "$TL_TMP/err"
	fi
done
echo "mutants: $total, failed: $failed"
tl_finish $failed
