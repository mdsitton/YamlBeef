#!/bin/bash
# The yaml-test-suite through YamlTester (docs/test-suites.md §7).
# Usage: bash ./test-yaml-suite.sh            (Debug binary)
#        BIN=./build/Release_Linux64/YamlTester/YamlTester bash ./test-yaml-suite.sh
#        MODES="events" bash ./test-yaml-suite.sh
#
# Every case (a directory with in.yaml at depth 1 or 2 under tests/suites/yaml-test-suite, but the
# name/ and tags/ indexes) runs in each mode of MODES (default "events stream1 stream16"):
#   events     the reader's events from memory (`YamlTester -events`)
#   stream1    the same from a Stream read 1 byte at a time through a 16-byte buffer (`-stream 1`)
#   stream16   the same through 16-byte reads (`-stream 16`)
# A valid case must exit 0 and print its test.event byte for byte. An error case (`error` present) must
# exit 1 with the first stderr line equal to tests/errors/<ID>.err (<ID>-<NN>.err for subtests): the
# golden `line:column: Kind: message`, the same in every mode, so streamed and in-memory reads fail
# alike. UPDATE_GOLDEN=1 writes the golden files from the first mode's output: review the diff. The
# events an error case prints before failing are compared with its test.event (informational only:
# they depend on where a parser detects the error, test-suites.md §1.5). Any other exit status (a
# crash) or a timeout is a failure.
#
# Failures are compared with tests/expected-failures.txt (`ID:mode<TAB>reason`): an unlisted failure
# fails the run, and so does a listed case that passes. tests/suites-skip.txt (`ID<TAB>reason`) skips
# cases. Both are expected to stay empty. Details go to test-yaml-suite.log.
#
# Fetch the suite first with tests/fetch-suites.sh.

source "$(dirname "$0")/tools/test-lib.sh"

BIN="${BIN:-./build/Debug_Linux64/YamlTester/YamlTester}"
SUITE="${SUITE:-tests/suites/yaml-test-suite}"
MODES="${MODES:-events stream1 stream16 document-events document-stream16 json collect stream-collect document-collect}"
COMPARE="tests/tools/yaml-json-compare.py"
SKIP="tests/suites-skip.txt"

tl_require_bin "$BIN"
tl_require "$SUITE" "Fetch the suites with: bash tests/fetch-suites.sh"
tl_tmpdir
tl_log_start test-yaml-suite.log "yaml-test-suite" "Binary: $BIN" "Modes: $MODES"
tl_expected_load tests/expected-failures.txt

declare -A skip=()
if [ -f "$SKIP" ]; then
	while IFS=$'\t' read -r id reason; do
		[[ -z "$id" || "$id" == \#* ]] && continue
		skip[$id]="$reason"
	done < "$SKIP"
fi

mode_args() { # mode
	case "$1" in
		events) echo "-events" ;;
		stream1) echo "-stream 1" ;;
		stream16) echo "-stream 16" ;;
		# Duplicate keys are a composition rule, not syntax: the suite's 2JQS has two empty keys
		document-events) echo "-document-events -dup keep" ;;
		document-stream16) echo "-document-events -dup keep -stream 16" ;;
		json) echo "-json" ;;
		# Collect-errors: the first error is the golden one, recovery terminates, and the events stay
		# balanced (YamlTester checks them: exit 5 when they do not, a crash here)
		collect) echo "-collect" ;;
		stream-collect) echo "-collect -stream 1" ;;
		document-collect) echo "-document-events -dup keep -collect" ;;
		*) echo "unknown mode $1" >&2; exit 2 ;;
	esac
}

cases=$(find "$SUITE" -mindepth 2 -maxdepth 3 -name in.yaml -not -path "$SUITE/name/*" -not -path "$SUITE/tags/*" | sort)
total=0
skipped=0
failed=0
crashes=0
timeouts=0
prefix_differs=0
declare -A valid_ok=()
declare -A error_ok=()
for mode in $MODES; do
	valid_ok[$mode]=0
	error_ok[$mode]=0
done
valid_count=0
error_count=0
json_count=0

for input in $cases; do
	dir=$(dirname "$input")
	id=${dir#"$SUITE"/}
	golden="tests/errors/${id//\//-}.err"
	if [ -n "${skip[$id]+x}" ]; then
		skipped=$((skipped + 1))
		continue
	fi
	total=$((total + 1))
	is_error=0
	if [ -f "$dir/error" ]; then
		is_error=1
		error_count=$((error_count + 1))
	else
		valid_count=$((valid_count + 1))
		[ -f "$dir/in.json" ] && json_count=$((json_count + 1))
	fi
	first_mode=1
	for mode in $MODES; do
		# JSON: only the valid cases with an in.json (the others hold null or collection keys)
		if [ "$mode" = json ] && [ $is_error -eq 0 ] && [ ! -f "$dir/in.json" ]; then
			continue
		fi
		# shellcheck disable=SC2046
		tl_run "$BIN" $(mode_args "$mode") "$input"
		ok=0
		why=""
		case "$TL_CLASS" in
			timeout) timeouts=$((timeouts + 1)); why="timeout" ;;
			crash) crashes=$((crashes + 1)); why="crash (exit $TL_STATUS)" ;;
		esac
		if [ -z "$why" ]; then
			if [ $is_error -eq 0 ]; then
				if [ "$TL_CLASS" != accepted ]; then
					why="rejected a valid case (exit $TL_STATUS): $(head -1 "$TL_TMP/err")"
				elif [ "$mode" = json ]; then
					if python3 "$COMPARE" "$dir/in.json" "$TL_TMP/out" 2> "$TL_TMP/diff"; then
						ok=1
						valid_ok[$mode]=$((${valid_ok[$mode]} + 1))
					else
						why="JSON differs: $(head -1 "$TL_TMP/diff")"
						cp "$TL_TMP/out" "$TL_TMP/err"
					fi
				elif ! cmp -s "$TL_TMP/out" "$dir/test.event"; then
					why="events differ"
				else
					ok=1
					valid_ok[$mode]=$((${valid_ok[$mode]} + 1))
				fi
			else
				if [ "$TL_CLASS" != rejected ]; then
					why="accepted an error case"
				elif [ -n "${UPDATE_GOLDEN:-}" ] && [ $first_mode -eq 0 ]; then
					# Golden files come from the first mode; the others must match them
					if head -1 "$TL_TMP/err" | cmp -s - "$golden"; then ok=1; else why="error differs from the first mode's"; fi
				elif ! tl_golden "$golden" "$TL_TMP/err"; then
					if [ -f "$golden" ]; then why="error differs from $golden"; else why="no golden file $golden"; fi
				else
					ok=1
				fi
				if [ $ok -eq 1 ]; then
					error_ok[$mode]=$((${error_ok[$mode]} + 1))
				fi
				if [ "$mode" = events ]; then
					lines=$(wc -l < "$TL_TMP/out")
					if ! head -n "$lines" "$dir/test.event" | cmp -s - "$TL_TMP/out"; then
						prefix_differs=$((prefix_differs + 1))
						tl_log "$id: events before the error differ from test.event's (informational)" "$TL_TMP/out"
					fi
				fi
			fi
		fi
		first_mode=0
		key="$id:$mode"
		if [ $ok -eq 0 ]; then
			tl_fail "$key"
			if ! tl_is_expected "$key"; then
				failed=$((failed + 1))
				echo "FAIL $key: $why"
			fi
			if [ "$why" = "events differ" ]; then
				diff "$dir/test.event" "$TL_TMP/out" > "$TL_TMP/diff"
				tl_log "$key: $why" "$TL_TMP/diff"
			else
				tl_log "$key: $why" "$TL_TMP/err"
			fi
		fi
	done
done

echo "cases: $total ($valid_count valid, $error_count error), skipped: $skipped"
for mode in $MODES; do
	if [ "$mode" = json ]; then
		echo "$mode: valid JSON ${valid_ok[$mode]}/$json_count, errors with golden message ${error_ok[$mode]}/$error_count"
	else
		echo "$mode: valid events ${valid_ok[$mode]}/$valid_count, errors with golden message ${error_ok[$mode]}/$error_count"
	fi
done
echo "crashes: $crashes, timeouts: $timeouts"
echo "error cases whose events before the error differ from test.event's (informational): $prefix_differs/$error_count"
tl_log "summary" "cases: $total, failed: $failed, crashes: $crashes, timeouts: $timeouts, prefix differs: $prefix_differs"
verdict=0
tl_expected_verdict "# Expected failures (ID:mode<TAB>reason)" || verdict=1
if [ $failed -ne 0 ] || [ $verdict -ne 0 ]; then
	tl_finish 1
fi
tl_finish 0
