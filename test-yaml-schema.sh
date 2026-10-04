#!/bin/bash
# yaml-test-schema (docs/test-suites.md §4.1, §7.6) through `YamlTester -schema-test`.
# Usage: bash ./test-yaml-schema.sh            (Debug binary)
#        BIN=./build/Release_Linux64/YamlTester/YamlTester bash ./test-yaml-schema.sh
#
# For each schema (core, json, failsafe, yaml11), every entry of tests/suites/yaml-test-schema/data/
# schema-<schema>.yaml is read as a document under that schema: a valid entry must resolve to its type
# and loaded value, an `error` entry to YamlValueType.Invalid. The counts of valid and error entries must
# be the data's (so a changed or missing file cannot pass), and the mismatches must be exactly those of
# tests/schema-expected.txt (`schema<TAB>input<TAB>reason`): an unlisted mismatch fails, and so does a
# listed entry that passes. Details go to test-yaml-schema.log.

source "$(dirname "$0")/tools/test-lib.sh"

BIN="${BIN:-./build/Debug_Linux64/YamlTester/YamlTester}"
DATA="${DATA:-tests/suites/yaml-test-schema/data}"
EXPECTED="tests/schema-expected.txt"

tl_require_bin "$BIN"
tl_require "$DATA" "Fetch the suites with: bash tests/fetch-suites.sh"
tl_tmpdir
tl_log_start test-yaml-schema.log "yaml-test-schema" "Binary: $BIN"

declare -A counts=([core]="valid 245 errors 42" [json]="valid 203 errors 84" [failsafe]="valid 191 errors 96" [yaml11]="valid 272 errors 15")
failed=0
for schema in core json failsafe yaml11; do
	tl_run "$BIN" -schema-test "$schema" "$DATA/schema-$schema.yaml"
	tl_log "$schema (exit $TL_STATUS)" "$TL_TMP/out" "$TL_TMP/err"
	if [ "$TL_CLASS" = crash ] || [ "$TL_CLASS" = timeout ]; then
		echo "FAIL $schema: $TL_CLASS (exit $TL_STATUS)"
		failed=$((failed + 1))
		continue
	fi
	summary=$(tail -1 "$TL_TMP/out")
	if [[ "$summary" != "${counts[$schema]} mismatches "* ]]; then
		echo "FAIL $schema: expected ${counts[$schema]}, got: $summary"
		failed=$((failed + 1))
	fi
	# The mismatches, as inputs, against the expected list
	head -n -1 "$TL_TMP/out" | sed 's/: \(expected\|read error\).*//' | sort > "$TL_TMP/actual"
	{ grep -v '^#' "$EXPECTED" 2>/dev/null | awk -F'\t' -v s="$schema" '$1 == s { print $2 }'; } | sort > "$TL_TMP/expected"
	while IFS= read -r input; do
		echo "FAIL $schema: $input: $(grep -F -- "$input: " "$TL_TMP/out" | head -1 | sed 's/^[^:]*: //')"
		failed=$((failed + 1))
	done < <(comm -23 "$TL_TMP/actual" "$TL_TMP/expected")
	while IFS= read -r input; do
		echo "FAIL $schema: $input is listed in $EXPECTED but passes"
		failed=$((failed + 1))
	done < <(comm -13 "$TL_TMP/actual" "$TL_TMP/expected")
	echo "$schema: $summary ($(wc -l < "$TL_TMP/expected") expected)"
done
tl_finish $failed
