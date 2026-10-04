#!/bin/bash
# Runs every YAML implementation on the inputs of each track and prints results.md: per track a table
# of speed (MB/s, higher is better), a table of peak RSS and, for the batch inputs, ns per stream.
# Rows are inputs, columns implementations, grouped by language (the first row names each column's
# language). The tracks are never mixed in one table (there is no overall parse() leaderboard):
#
#   events     syntax only: every parser event (or token-level node) of every document, no objects
#              built (libyaml, libfyaml, yaml-cpp EventHandler, saphyr-parser, SnakeYAML parse, ...)
#   tree       YAML into the library's own document/node representation (libyaml document,
#              fy_document, ryml Tree, yaml-cpp Node, yaml.Node, goccy ast, SnakeYAML compose,
#              YamlDotNet RepresentationModel, PyYAML compose, ruamel.yaml's round-trip CommentedMap,
#              eemeli/yaml Document, ...), then released
#   native     YAML into the language's generic values (dict/list, Map/List, any, JS objects, Perl
#              hashes, Lua tables, serde_yaml::Value)
#   typed      YAML into known structs/classes: the Deployment model of reference.py, on the
#              deployments input only
#   emit       an existing tree/object (parsed outside the timing) back to YAML text: MB/s of output
#   roundtrip  parse + emit, timed together (MB/s of input)
#   preserve   comment- and style-preserving parse + emit (ruamel.yaml round-trip, eemeli/yaml
#              Document, goccy/go-yaml with comments, libfyaml), with a table of whether the output
#              equals the input byte for byte
#   suite      correctness: the official YAML test suite (suite.py), valid cases accepted, invalid
#              ones rejected, and event streams matched where the library has an event API
# Peak RSS (every track's second table) is the memory comparison.
#
# Measurement rule, shared by every harness (c/bench-core.h and its ports in every language):
#   1. Warm up: run the operation for at least 1 s (at least once), for native code and JITs alike.
#   2. Sample: time single operations until at least N samples (default 5) were taken and at least
#      60% of them lie within ±10% of their median ("converged"), or 10 s of measuring or 1000
#      samples have passed ("capped"). Report the median sample.
#   3. Repeat until settled (measure.sh, FormatCore's bench-kit): run each cell in fresh processes
#      until REPEATS of them (default 3) converged in step 2 and lie within ±10% of the converged
#      runs' median, or MAX_RUNS processes (default 9) have run. Report the median of the runs in that
#      band. A cell that never settled reports the median of its converged runs (of all runs if none
#      converged) marked `~`: noise, not a measurement to trust.
#   No quiet machine is assumed: the sampling and the repeats absorb ordinary background load; the load
#   average at the start and the end and the number of `~` cells are printed with the results.
# Warm steady state only: cold start (process start-up, JIT warm-up, first-parse costs) is out of scope.
# One operation processes the input once; a batch input (.batch: YAML streams separated by NUL bytes)
# is split before timing and one operation parses every stream on its own.
#
# Harness contract (every language): `<command> <input> <min-samples>`, where the command prefix below
# names the implementation and track (`<binary> <impl>-<track>`, or `<binary> <track>` for the
# single-library C and C++ binaries). The harness reads the input before timing, runs the operation
# once and prints a check line (check-events / check-text / check-value / check-typed, defined in
# reference.py), then measures and prints "<ms> ms/op <MB/s> MB/s (n=<samples>, converged|capped)".
# Emit, roundtrip and preserve check the emitted text by parsing it again with the same
# implementation; preserve also prints "identical: 1|0". Exit 3 = no such mode (n/a).
# FAIL: the implementation rejected the (valid) input, crashed, or its check line matches none of
# reference.py's lines for the input. DNF: a run did not finish within LIMIT seconds (default 60); it is
# not waited out. n/a: the implementation lacks the mode. Peak RSS: every cell's process runs under
# bin/maxrss (the ru_maxrss wait4 reports, the /usr/bin/time -f %M figure): the whole process at its
# peak, runtime and input included.
#
# Setup: bash fetch.sh && bash build.sh && python/.venv/bin/python gen-inputs.py
# Usage: run.sh [min-samples] [input names...]     (TRACKS='events tree' limits the tracks measured;
#   a full run prints only those, a partial one keeps the others' saved tables)
# A full run prints results.md (save it: bash run.sh > results.md, then python3 plot.py). With ONLY
# (merge.sh), for example ONLY='libyaml.*|PyYAML.*' bash run.sh, only the matching implementations
# are measured and results.md (or the file RESULTS names) is updated in place; inputs not named keep
# their saved rows. YamlBeef's own columns (events, tree, typed, emit, roundtrip, preserve, suite) go in
# the same way: ONLY='YamlBeef.*'.
set -uo pipefail
C="$(cd "$(dirname "$0")" && pwd)"
B="$C/bin"
PY="$C/python/.venv/bin/python"
[ -x "$PY" ] || PY=python3
source "$C/merge.sh"

load=$(cut -d' ' -f1 /proc/loadavg)
started=$(date +%s)
merge_into "${RESULTS:-$C/results.md}" "$@"
# Cells not measured (inputs not named) come from the saved results, "?" when there are none
[ -f "$RESULTS_FILE" ] || RESULTS_FILE=/dev/null
N="${1:-5}"
shift || true
REPEATS="${REPEATS:-3}"
MAX_RUNS="${MAX_RUNS:-9}"
if [ "$MAX_RUNS" -lt "$REPEATS" ]; then MAX_RUNS=$REPEATS; fi
# settle and harness_result (step 3), with REPEATS and MAX_RUNS above and a ±10% tolerance
source "$C/measure.sh"
# Cells that never settled (step 3), counted as the tables are printed
unsettled=0
LIMIT="${LIMIT:-60}"
ALL_TRACKS="events tree native typed emit roundtrip preserve suite"
TRACKS="${TRACKS:-$ALL_TRACKS}"

all_inputs=(k8s openapi helm compose ansible workflows config flow text anchors multidoc deep small deployments)
typed_inputs=(deployments)
emit_inputs=(k8s openapi helm compose ansible workflows config flow text anchors multidoc)
preserve_inputs=(k8s openapi helm compose ansible workflows config text anchors)
batch_inputs=(workflows small)
if [ $# -gt 0 ]; then
	requested=" $* "
else
	requested=" ${all_inputs[*]} "
fi

input_path() { # name
	if [ -f "$C/inputs/$1.batch" ]; then echo "$C/inputs/$1.batch"; else echo "$C/inputs/$1.yaml"; fi
}

# The implementations of each track: name|language|command prefix (the harness takes <input>
# <min-samples> after it; suite.py appends the case list to a suite command). Grouped by language.
PB="$PY $C/python/bench.py"
JS="node $C/js/bench.mjs"
PL="perl $C/perl/bench.pl"
LUA="$C/lua/bench.lua"
RS="$B/rust-yamlbench"
GO="$B/go-yamlbench"
JV="$B/java/bin/yamlbench"
JJ="$B/java/bin/yamlbench-jackson"
CS="$B/yamlbench-cs/YamlBench"
ZG="$B/zig-yamlbench"
BF="$B/beef-yamlbench"
EVENTS=(
	"libyaml|C|$B/libyaml events"
	"libfyaml|C|$B/libfyaml events"
	"yaml-cpp EventHandler|C++|$B/yaml-cpp events"
	"saphyr-parser|Rust|$RS saphyr-parser-events"
	"yaml-rust2 Parser|Rust|$RS yaml-rust2-events"
	"SnakeYAML Engine parse|Java|$JV engine-events"
	"SnakeYAML parse|Java|$JV snakeyaml-events"
	"YamlDotNet Parser|C#|$CS yamldotnet-events"
	"PyYAML CParser|Python|$PB pyyaml-c-events"
	"PyYAML Parser|Python|$PB pyyaml-events"
	"ruamel.yaml parse|Python|$PB ruamel-events"
	"js-yaml parseEvents|JavaScript|$JS jsyaml-events"
	"YAML::PP Parser|Perl|$PL yamlpp-events"
	"lyaml (LuaJIT)|Lua|luajit $LUA lyaml-events"
	"lyaml (Lua 5.5)|Lua|lua5.5 $LUA lyaml-events"
	"YamlBeef YamlReader|Beef|$BF yamlbeef-events"
)
TREE=(
	"libyaml document|C|$B/libyaml tree"
	"libfyaml fy_document|C|$B/libfyaml tree"
	"rapidyaml Tree|C++|$B/ryml tree"
	"yaml-cpp Node|C++|$B/yaml-cpp tree"
	"saphyr Yaml|Rust|$RS saphyr-tree"
	"yaml-rust2 Yaml|Rust|$RS yaml-rust2-tree"
	"yaml.v4 Node|Go|$GO yamlv4-tree"
	"yaml.v3 Node|Go|$GO yamlv3-tree"
	"goccy ast|Go|$GO goccy-tree"
	"SnakeYAML Engine compose|Java|$JV engine-tree"
	"SnakeYAML compose|Java|$JV snakeyaml-tree"
	"Jackson JsonNode|Java|$JJ jackson-tree"
	"YamlDotNet YamlStream|C#|$CS yamldotnet-tree"
	"PyYAML compose (C)|Python|$PB pyyaml-c-tree"
	"PyYAML compose|Python|$PB pyyaml-tree"
	"ruamel.yaml round-trip|Python|$PB ruamel-rt-tree"
	"js-yaml AST|JavaScript|$JS jsyaml-tree"
	"yaml Document|JavaScript|$JS yaml-tree"
	"zig-yaml|Zig|$ZG tree"
	"YamlBeef YamlDocument|Beef|$BF yamlbeef-tree"
)
NATIVE=(
	"glaze generic|C++|$B/glaze native"
	"serde_yaml Value|Rust|$RS serde_yaml-native"
	"yaml.v4 any|Go|$GO yamlv4-native"
	"yaml.v3 any|Go|$GO yamlv3-native"
	"goccy any|Go|$GO goccy-native"
	"SnakeYAML Engine load|Java|$JV engine-native"
	"SnakeYAML load|Java|$JV snakeyaml-native"
	"Jackson Object|Java|$JJ jackson-native"
	"YamlDotNet object|C#|$CS yamldotnet-native"
	"PyYAML CSafeLoader|Python|$PB pyyaml-c-native"
	"PyYAML SafeLoader|Python|$PB pyyaml-native"
	"ruamel.yaml safe|Python|$PB ruamel-safe-native"
	"js-yaml|JavaScript|$JS jsyaml-native"
	"yaml toJS|JavaScript|$JS yaml-native"
	"YAML::XS|Perl|$PL yamlxs-native"
	"YAML::PP|Perl|$PL yamlpp-native"
	"YAML::PP::LibYAML|Perl|$PL yamlpp-libyaml-native"
	"lyaml (LuaJIT)|Lua|luajit $LUA lyaml-native"
	"lyaml (Lua 5.5)|Lua|lua5.5 $LUA lyaml-native"
)
TYPED=(
	"rapidyaml|C++|$B/ryml typed"
	"yaml-cpp convert|C++|$B/yaml-cpp typed"
	"glaze|C++|$B/glaze typed"
	"serde_yaml|Rust|$RS serde_yaml-typed"
	"serde-saphyr|Rust|$RS serde-saphyr-typed"
	"yaml.v4|Go|$GO yamlv4-typed"
	"yaml.v3|Go|$GO yamlv3-typed"
	"goccy|Go|$GO goccy-typed"
	"SnakeYAML|Java|$JV snakeyaml-typed"
	"Jackson databind|Java|$JJ jackson-typed"
	"YamlDotNet|C#|$CS yamldotnet-typed"
	"YamlBeef [YamlObject]|Beef|$BF yamlbeef-typed"
)
# emit and roundtrip share their implementations (and names)
EMITTERS=(
	"libyaml|C|$B/libyaml %"
	"libfyaml|C|$B/libfyaml %"
	"rapidyaml|C++|$B/ryml %"
	"yaml-cpp|C++|$B/yaml-cpp %"
	"glaze|C++|$B/glaze %"
	"saphyr|Rust|$RS saphyr-%"
	"yaml-rust2|Rust|$RS yaml-rust2-%"
	"serde_yaml|Rust|$RS serde_yaml-%"
	"yaml.v4|Go|$GO yamlv4-%"
	"yaml.v3|Go|$GO yamlv3-%"
	"goccy|Go|$GO goccy-%"
	"SnakeYAML Engine|Java|$JV engine-%"
	"SnakeYAML|Java|$JV snakeyaml-%"
	"Jackson|Java|$JJ jackson-%"
	"YamlDotNet|C#|$CS yamldotnet-%"
	"PyYAML (C)|Python|$PB pyyaml-c-%"
	"PyYAML|Python|$PB pyyaml-%"
	"ruamel.yaml safe|Python|$PB ruamel-safe-%"
	"js-yaml|JavaScript|$JS jsyaml-%"
	"yaml|JavaScript|$JS yaml-%"
	"YAML::XS|Perl|$PL yamlxs-%"
	"YAML::PP|Perl|$PL yamlpp-%"
	"YAML::PP::LibYAML|Perl|$PL yamlpp-libyaml-%"
	"lyaml (LuaJIT)|Lua|luajit $LUA lyaml-%"
	"lyaml (Lua 5.5)|Lua|lua5.5 $LUA lyaml-%"
	"YamlBeef|Beef|$BF yamlbeef-%"
)
EMIT=("${EMITTERS[@]//\%/emit}")
ROUNDTRIP=("${EMITTERS[@]//\%/roundtrip}")
PRESERVE=(
	"libfyaml|C|$B/libfyaml preserve"
	"rapidyaml (styles, no comments)|C++|$B/ryml preserve"
	"goccy|Go|$GO goccy-preserve"
	"ruamel.yaml round-trip|Python|$PB ruamel-rt-preserve"
	"yaml Document|JavaScript|$JS yaml-preserve"
	"YamlBeef PreserveStyle|Beef|$BF yamlbeef-preserve"
)
SUITE=(
	"libyaml|C|$B/libyaml suite"
	"libfyaml|C|$B/libfyaml suite"
	"rapidyaml|C++|$B/ryml suite"
	"yaml-cpp|C++|$B/yaml-cpp suite"
	"glaze|C++|$B/glaze suite"
	"saphyr|Rust|$RS saphyr-suite"
	"yaml-rust2|Rust|$RS yaml-rust2-suite"
	"serde_yaml|Rust|$RS serde_yaml-suite"
	"serde-saphyr|Rust|$RS serde-saphyr-suite"
	"yaml.v4|Go|$GO yamlv4-suite"
	"yaml.v3|Go|$GO yamlv3-suite"
	"goccy|Go|$GO goccy-suite"
	"SnakeYAML Engine|Java|$JV engine-suite"
	"SnakeYAML|Java|$JV snakeyaml-suite"
	"Jackson|Java|$JJ jackson-suite"
	"YamlDotNet|C#|$CS yamldotnet-suite"
	"PyYAML (C)|Python|$PB pyyaml-c-suite"
	"PyYAML|Python|$PB pyyaml-suite"
	"ruamel.yaml|Python|$PB ruamel-rt-suite"
	"js-yaml|JavaScript|$JS jsyaml-suite"
	"yaml|JavaScript|$JS yaml-suite"
	"YAML::XS|Perl|$PL yamlxs-suite"
	"YAML::PP|Perl|$PL yamlpp-suite"
	"lyaml|Lua|luajit $LUA lyaml-suite"
	"zig-yaml|Zig|$ZG suite"
	"YamlBeef|Beef|$BF suite"
)

# The reference check lines of an input for a track ("<label> <line>" each; see reference.py)
declare -A reference
reference_lines() { # track name
	local key="$1 $2"
	if [ -z "${reference[$key]+set}" ]; then
		reference[$key]=$("$PY" "$C/reference.py" "$1" "$(input_path "$2")")
	fi
	echo "${reference[$key]}"
}

# Whether YAML 1.1 and 1.2 Core resolve an input differently (reference.py prints two value lines)
schema_split() { # name
	reference_lines native "$1" | grep -q '^1\.1 '
}

# One run of a cell in a fresh process, checked against the reference lines: settle's "<MB/s>
# <converged 0|1> <ms/op> <peak RSS KiB> <schema> <identical>" (schema: 2 = matched the YAML 1.2 Core
# line, 1 = the YAML 1.1 line, 3 = the line both give, 0 = a schema-free line; identical: 1|0 for
# preserve, -1 elsewhere), or FAIL / DNF / n/a
run_once() { # reference-lines path command...
	local refs="$1" path="$2" out status check label line schema=0 matched="" ident
	shift 2
	out=$("$B/maxrss" timeout "$LIMIT" "$@" "$path" "$N" 2>&1)
	status=$?
	if [ $status -eq 124 ]; then echo DNF; return; fi
	if [ $status -eq 3 ]; then echo "n/a"; return; fi
	if [ $status -ne 0 ]; then echo FAIL; return; fi
	check=$(grep -m1 '^check-' <<< "$out")
	while read -r label line; do
		if [ -n "$check" ] && [ "$line" = "$check" ]; then
			matched=1
			case $label in
			1.2) schema=2 ;;
			1.1) schema=1 ;;
			1.2+1.1) schema=3 ;;
			esac
		fi
	done <<< "$refs"
	if [ -z "$matched" ]; then echo FAIL; return; fi
	ident=$(grep -m1 -oE '^identical: [01]' <<< "$out" | awk '{print $2}')
	local result
	result=$(harness_result "$out")
	if [ "$result" = FAIL ]; then echo FAIL; return; fi
	echo "$result $schema ${ident:--1}"
}

# One cell (step 3, measure.sh's settle): "<MB/s> <ms/op> <peak RSS KiB> <schema> <identical> [~]",
# each the median over the runs that settled (`~`: the cell never settled), or FAIL / DNF / n/a
cell() { # reference-lines path command...
	settle run_once "$@"
}

# Streams in an input (the NUL-separated parts of a batch)
stream_count() { # name
	local path
	path=$(input_path "$1")
	if [[ "$path" == *.batch ]]; then
		tr -cd '\0' < "$path" | wc -c | awk '{print $1 + 1}'
	else
		echo 1
	fi
}

# The tables of a track. Measured cells are formatted per table; cells not measured in a partial run
# come from the saved results.md.
track_tables() { # track title implementations...
	local track="$1" title="$2" header="| input |" rule="|---|" langs="| *language* |" impl name lib
	shift 2
	local inputs=("${all_inputs[@]}")
	case $track in
	typed) inputs=("${typed_inputs[@]}") ;;
	emit | roundtrip) inputs=("${emit_inputs[@]}") ;;
	preserve) inputs=("${preserve_inputs[@]}") ;;
	esac
	for impl in "$@"; do
		IFS='|' read -r name lib _ <<< "$impl"
		header+=" $name |"
		rule+="---:|"
		langs+=" $lib |"
	done
	declare -A results
	for input in "${inputs[@]}"; do
		for impl in "$@"; do
			IFS='|' read -r name lib cmd <<< "$impl"
			if selected "$name" && [[ "$requested" == *" $input "* ]] && [[ " $TRACKS " == *" $track "* ]]; then
				echo "[$(date +%T)] $track $input $name" >&2
				# Word splitting of the command prefix is intended
				# shellcheck disable=SC2086
				results["$input|$name"]=$(cell "$(reference_lines "$track" "$input")" "$(input_path "$input")" $cmd)
			fi
		done
	done
	local kinds="speed rss"
	case $track in
	events | tree | native) kinds+=" perdoc" ;;
	esac
	case $track in
	tree | native) kinds+=" schema" ;;
	preserve) kinds+=" identical" ;;
	esac
	local kind
	for kind in $kinds; do
		local heading
		case $kind in
		speed) heading="$title: MB/s" ;;
		rss) heading="$title: peak RSS (MiB)" ;;
		perdoc) heading="$title: ns per stream (batch inputs)" ;;
		schema) heading="$title: schema matched (inputs where YAML 1.1 and 1.2 Core differ)" ;;
		identical) heading="$title: output identical to the input" ;;
		esac
		[ "$track" = emit ] && [ $kind = speed ] && heading="$title: MB/s of output"
		echo "### $heading"
		echo
		echo "$header"
		echo "$rule"
		echo "$langs"
		for input in "${inputs[@]}"; do
			if [ $kind = perdoc ] && [[ " ${batch_inputs[*]} " != *" $input "* ]]; then continue; fi
			if [ $kind = schema ] && ! schema_split "$input"; then continue; fi
			local line="| $input |" docs
			docs=$(stream_count "$input")
			for impl in "$@"; do
				IFS='|' read -r name lib _ <<< "$impl"
				local key="$input|$name"
				if [ -z "${results[$key]+set}" ]; then
					line+=" $(saved_table_cell "### $heading" "$input" "$name") |"
					continue
				fi
				local v="${results[$key]}"
				if [[ "$v" != [0-9]* ]]; then
					line+=" $v |"
					continue
				fi
				read -r mbps ms rss schema ident mark <<< "$v"
				case $kind in
				speed)
					line+=" $(awk -v v="$mbps" 'BEGIN { printf (v < 10 ? "%.2f" : "%.1f"), v }')$mark |"
					if [ -n "$mark" ]; then unsettled=$((unsettled + 1)); fi
					;;
				rss) line+=" $(awk -v k="$rss" 'BEGIN { printf "%.1f", k / 1024 }') |" ;;
				perdoc) line+=" $(awk -v ms="$ms" -v d="$docs" 'BEGIN { printf "%.0f", ms * 1e6 / d }')$mark |" ;;
				schema)
					case ${schema%.*} in
					2) line+=" 1.2 Core |" ;;
					1) line+=" 1.1 |" ;;
					*) line+=" text |" ;;
					esac
					;;
				identical)
					case ${ident%.*} in
					1) line+=" yes |" ;;
					0) line+=" no |" ;;
					*) line+=" ? |" ;;
					esac
					;;
				esac
			done
			echo "$line"
		done
		echo
	done
}

# The correctness table: one row per implementation
suite_table() {
	echo "### Test suite: cases passed"
	echo
	echo "| implementation | language | valid accepted | invalid rejected | event streams matched | crashes |"
	echo "|---|---|---:|---:|---:|---:|"
	local impl name lib cmd out
	for impl in "${SUITE[@]}"; do
		IFS='|' read -r name lib cmd <<< "$impl"
		if selected "$name" && [[ " $TRACKS " == *" suite "* ]]; then
			echo "[$(date +%T)] suite $name" >&2
			# shellcheck disable=SC2086
			out=$("$PY" "$C/suite.py" $cmd 2> /dev/null)
			read -r va vt ir it em cr <<< "$out"
			if [ -z "${vt:-}" ] || [ "$cr" -ge $((vt + it)) ]; then
				echo "| $name | $lib | n/a | n/a | n/a | n/a |"
				continue
			fi
			local events="$em / $va"
			[ "$em" = "-" ] && events="no event API"
			echo "| $name | $lib | $va / $vt | $ir / $it | $events | $cr |"
		else
			local row
			row=$(saved_row "$name" | grep -F "| $lib |")
			if [ -n "$row" ]; then echo "$row"; else echo "| $name | $lib | ? | ? | ? | ? |"; fi
		fi
	done
	echo
}

notes() {
	if [ -f "$C/notes.md" ]; then
		cat "$C/notes.md"
	fi
}

cpu=$(grep -m1 'model name' /proc/cpuinfo | sed 's/.*: //')
if [ -n "${ONLY:-}" ]; then
	saved_preamble
	echo
	echo "Partial rerun on $(date +%F) (ONLY='$ONLY', inputs: $(echo $requested); tracks: $TRACKS; load average $load at"
	echo "the start; N=$N, REPEATS=$REPEATS, MAX_RUNS=$MAX_RUNS, LIMIT=$LIMIT s)."
else
	echo "# YAML implementations compared"
	echo
	echo "Produced by run.sh on $(date +%F) ($cpu, Linux x86-64, single thread; load average $load at the start;"
	echo "N=$N samples minimum, REPEATS=$REPEATS settled processes per cell out of at most MAX_RUNS=$MAX_RUNS,"
	echo "LIMIT=$LIMIT s). Pinned versions in fetch.sh and the harness manifests; inputs from gen-inputs.py; check"
	echo "lines from reference.py; the test suite through suite.py. MB/s of input (emit: of output), higher is better;"
	echo "peak RSS of the whole process (bin/maxrss); ns per stream for the batch inputs. FAIL = rejected valid"
	echo "input, crashed, or a check line that matches none of reference.py's; DNF = past the time limit; n/a = the"
	echo "implementation has no such mode; \`~\` = the cell never settled (run.sh's step 3): noise, not a figure to"
	echo "trust. Warm steady state only (cold start is out of scope). The tracks are separate comparisons: never"
	echo "compare cells across tracks."
fi
echo
# A partial rerun prints every track (those not in TRACKS from the saved results), so none is dropped
printed_tracks="$TRACKS"
if [ -n "${ONLY:-}" ]; then printed_tracks="$ALL_TRACKS"; fi
for track in $printed_tracks; do
	case $track in
	events)
		echo "## 1. Events: syntax only, every event, no objects"
		echo
		track_tables events "Events" "${EVENTS[@]}"
		;;
	tree)
		echo "## 2. Tree: YAML into the library's document/node representation"
		echo
		track_tables tree "Tree" "${TREE[@]}"
		;;
	native)
		echo "## 3. Native: YAML into the language's generic values"
		echo
		track_tables native "Native" "${NATIVE[@]}"
		;;
	typed)
		echo "## 4. Typed: YAML into known structs (the Deployment model)"
		echo
		track_tables typed "Typed" "${TYPED[@]}"
		;;
	emit)
		echo "## 5. Emit: an existing tree/object to YAML text"
		echo
		track_tables emit "Emit" "${EMIT[@]}"
		;;
	roundtrip)
		echo "## 6a. Round trip: parse + emit"
		echo
		track_tables roundtrip "Round trip" "${ROUNDTRIP[@]}"
		;;
	preserve)
		echo "## 6b. Preserving round trip: comments and styles kept"
		echo
		track_tables preserve "Preserving round trip" "${PRESERVE[@]}"
		;;
	suite)
		echo "## 8. Correctness: the YAML test suite (data-2022-01-17)"
		echo
		suite_table
		;;
	esac
done
echo "Load average $(cut -d' ' -f1 /proc/loadavg) at the end; $unsettled measured cells never settled (\`~\`); run time" \
	"$((($(date +%s) - started) / 60)) min."
echo
notes
exit 0
