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
#   json       `-json` exits 0, or 4 for a document JSON cannot hold (a collection key, a cyclic alias)
# Later phases add the data and byte-exact round trips (§7.8 steps 2-3). Paths in the expected list are
# relative to the corpus directory; quote them (some sources have spaces in file names). Details go to
# test-yaml-corpus.log.

source "$(dirname "$0")/tools/test-lib.sh"

BIN="${BIN:-./build/Debug_Linux64/YamlTester/YamlTester}"
ROOT="tests/suites/corpora"
EXPECTED="tests/corpus-expected.txt"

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
	tl_run "$BIN" -document-events "$file"
	if [ "$what" = dup ]; then
		if grep -q DuplicateKey "$TL_TMP/err"; then duplicates=$((duplicates + 1)); else fail "$rel" "document: expected a DuplicateKey error, got $TL_CLASS"; fi
		continue
	elif [ "$TL_CLASS" != accepted ]; then
		fail "$rel" "document (-dup error): $TL_CLASS (exit $TL_STATUS)"
	fi

	tl_run "$BIN" -json "$file"
	if [ "$TL_STATUS" -eq 4 ]; then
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
echo "files: $files, rejected as expected: $rejected, duplicate keys as expected: $duplicates, not JSON (collection keys, cycles): $not_json"
tl_finish $failed
