#!/bin/bash
# The real-world corpora through YamlTester (docs/test-suites.md §5, §7.8).
# Usage: bash ./test-yaml-corpus.sh [DIR...]     (default: tests/suites/corpora; Debug binary)
#        BIN=./build/Release_Linux64/YamlTester/YamlTester bash ./test-yaml-corpus.sh
#
# For every *.yaml / *.yml file:
#   events     `-events` accepts it, unless tests/corpus-expected.txt lists it `reject` (then exit 1)
#   stream     `-stream 16` prints the same events (or the same error) as from memory
#   collect    `-collect` prints the same events as without it (a rejected file: the same first error)
#   document   `-document-events -dup keep` prints the same events as the reader (the document keeps
#              everything); with the default `-dup error` it is accepted unless listed `dup` or `reject`
#   json       `-json` exits 0, or 4 for a document JSON cannot hold (a collection key, a cyclic alias), or
#              1 with InvalidValue for a file listed `invalid` (data its tag rejects: `!!binary` not base64)
#   preserve   `-emit -preserve` (read with PreserveStyle, written back) is the file byte for byte
#   emit       `-emit` reads back to the same events but for the styles the emitter may change
#              (tests/tools/yaml-events-normalize.py style)
#   narrow     `-emit -width 20` (lines folded) the same
#   canonical  `-emit -canonical` reads back to the same data and tags, and the same `-json`
# PreserveStyle's edits are checked by test-yaml-edits.sh. Paths in the expected list are
# relative to the corpus directory; quote them (some sources have spaces in file names). Details go to
# test-yaml-corpus.log.

source "$(dirname "$0")/tools/test-lib.sh"

BIN="${BIN:-./build/Debug_Linux64/YamlTester/YamlTester}"
ROOT="tests/suites/corpora"
EXPECTED="tests/corpus-expected.txt"
NORMALIZE="tests/tools/yaml-events-normalize.py"

tl_require_bin "$BIN"
tl_require "$ROOT" "Fetch the corpora with: bash tests/fetch-suites.sh"
tl_tmpdir
tl_log_start test-yaml-corpus.log "corpora" "Binary: $BIN"

declare -A expect=()
while IFS=$'\t' read -r path what; do
	[[ -z "$path" || "$path" == \#* ]] && continue
	expect[$path]="$what"
done < "$EXPECTED"

dirs=("$@")
[ ${#dirs[@]} -eq 0 ] && dirs=("$ROOT")

files=0
failed=0
rejected=0
duplicates=0
invalid=0
not_json=0
declare -A seen=()
fail() { # file reason [log-file]
	failed=$((failed + 1))
	echo "FAIL $1: $2"
	tl_log "$1: $2" "${3:-$TL_TMP/err}"
}

while IFS= read -r -d '' file; do
	files=$((files + 1))
	rel=${file#"$ROOT"/}
	what="${expect[$rel]:-}"
	[ -n "$what" ] && seen[$rel]=1

	tl_run "$BIN" -events "$file"
	cp "$TL_TMP/out" "$TL_TMP/events"
	head -1 "$TL_TMP/err" > "$TL_TMP/events-err"
	if [ "$what" = reject ]; then
		if [ "$TL_CLASS" = rejected ]; then rejected=$((rejected + 1)); else fail "$rel" "events: expected a rejection, got $TL_CLASS"; continue; fi
	elif [ "$TL_CLASS" != accepted ]; then
		fail "$rel" "events: $TL_CLASS (exit $TL_STATUS)"
		continue
	fi

	tl_run "$BIN" -stream 16 "$file"
	if ! cmp -s "$TL_TMP/out" "$TL_TMP/events" || ! head -1 "$TL_TMP/err" | cmp -s - "$TL_TMP/events-err"; then
		fail "$rel" "stream: differs from memory"
	fi
	tl_run "$BIN" -collect "$file"
	if [ "$what" = reject ]; then
		if [ "$TL_CLASS" != rejected ] || ! head -1 "$TL_TMP/err" | cmp -s - "$TL_TMP/events-err"; then
			fail "$rel" "collect: $TL_CLASS, or its first error differs from the plain read's"
		fi
		continue
	elif [ "$TL_CLASS" != accepted ] || ! cmp -s "$TL_TMP/out" "$TL_TMP/events"; then
		fail "$rel" "collect: $TL_CLASS, or its events differ from the plain read's"
	fi

	tl_run "$BIN" -document-events -dup keep "$file"
	if [ "$TL_CLASS" != accepted ] || ! cmp -s "$TL_TMP/out" "$TL_TMP/events"; then
		fail "$rel" "document: $TL_CLASS, or its events differ from the reader's"
	fi

	# Writing: -emit -preserve gives the file back byte for byte; -emit reads back to the same events but
	# for the styles the emitter may change, -emit -canonical to the same data, tags and JSON
	tl_run "$BIN" -emit -preserve -dup keep "$file"
	if [ "$TL_CLASS" != accepted ] || ! cmp -s "$file" "$TL_TMP/out"; then
		cmp "$file" "$TL_TMP/out" > "$TL_TMP/diff" 2>&1
		fail "$rel" "preserve: $TL_CLASS, or the output is not the file byte for byte" "$TL_TMP/diff"
	fi
	python3 "$NORMALIZE" style "$TL_TMP/events" > "$TL_TMP/events-style"
	python3 "$NORMALIZE" full "$TL_TMP/events" > "$TL_TMP/events-full"
	tl_run "$BIN" -emit "$file"
	cp "$TL_TMP/out" "$TL_TMP/written.yaml"
	tl_run "$BIN" -events "$TL_TMP/written.yaml"
	python3 "$NORMALIZE" style "$TL_TMP/out" > "$TL_TMP/got"
	if [ "$TL_CLASS" != accepted ] || ! cmp -s "$TL_TMP/events-style" "$TL_TMP/got"; then
		diff "$TL_TMP/events-style" "$TL_TMP/got" > "$TL_TMP/diff"
		fail "$rel" "emit: $TL_CLASS, or the output's events differ" "$TL_TMP/diff"
	fi
	tl_run "$BIN" -emit -width 20 "$file"
	cp "$TL_TMP/out" "$TL_TMP/written.yaml"
	tl_run "$BIN" -events "$TL_TMP/written.yaml"
	python3 "$NORMALIZE" style "$TL_TMP/out" > "$TL_TMP/got"
	if [ "$TL_CLASS" != accepted ] || ! cmp -s "$TL_TMP/events-style" "$TL_TMP/got"; then
		diff "$TL_TMP/events-style" "$TL_TMP/got" > "$TL_TMP/diff"
		fail "$rel" "narrow: $TL_CLASS, or the output's events differ" "$TL_TMP/diff"
	fi
	tl_run "$BIN" -emit -canonical -dup keep "$file"
	cp "$TL_TMP/out" "$TL_TMP/written.yaml"
	tl_run "$BIN" -events "$TL_TMP/written.yaml"
	python3 "$NORMALIZE" full "$TL_TMP/out" > "$TL_TMP/got"
	if [ "$TL_CLASS" != accepted ] || ! cmp -s "$TL_TMP/events-full" "$TL_TMP/got"; then
		diff "$TL_TMP/events-full" "$TL_TMP/got" > "$TL_TMP/diff"
		fail "$rel" "canonical: $TL_CLASS, or the output's events differ" "$TL_TMP/diff"
	else
		tl_run "$BIN" -json -dup keep "$file"
		cp "$TL_TMP/out" "$TL_TMP/json-in"
		status=$TL_STATUS
		tl_run "$BIN" -json -dup keep "$TL_TMP/written.yaml"
		if [ "$status" != "$TL_STATUS" ] || ! cmp -s "$TL_TMP/json-in" "$TL_TMP/out"; then
			fail "$rel" "canonical: the output's JSON differs" "$TL_TMP/out"
		fi
	fi
	tl_run "$BIN" -document-events "$file"
	if [ "$what" = dup ]; then
		if grep -q DuplicateKey "$TL_TMP/err"; then duplicates=$((duplicates + 1)); else fail "$rel" "document: expected a DuplicateKey error, got $TL_CLASS"; fi
		continue
	elif [ "$TL_CLASS" != accepted ]; then
		fail "$rel" "document (-dup error): $TL_CLASS (exit $TL_STATUS)"
	fi

	tl_run "$BIN" -json "$file"
	if [ "$what" = invalid ]; then
		if [ "$TL_CLASS" = rejected ] && grep -q InvalidValue "$TL_TMP/err"; then invalid=$((invalid + 1)); else fail "$rel" "json: expected an InvalidValue error, got $TL_CLASS"; fi
	elif [ "$TL_STATUS" -eq 4 ]; then
		not_json=$((not_json + 1))
		tl_log "$rel: not representable as JSON (informational)" "$TL_TMP/err"
	elif [ "$TL_CLASS" != accepted ]; then
		fail "$rel" "json: $TL_CLASS (exit $TL_STATUS)"
	fi
done < <(find "${dirs[@]}" -type f \( -name '*.yaml' -o -name '*.yml' \) -print0 | sort -z)

if [ ${#dirs[@]} -eq 1 ] && [ "${dirs[0]}" = "$ROOT" ]; then
	for rel in "${!expect[@]}"; do
		if [ -z "${seen[$rel]+x}" ]; then
			fail "$rel" "listed in $EXPECTED but not found" /dev/null
		fi
	done
fi
echo "files: $files, rejected as expected: $rejected, duplicate keys as expected: $duplicates, invalid for a tag as expected: $invalid, not JSON (collection keys, cycles): $not_json"
tl_finish $failed
