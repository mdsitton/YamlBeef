#!/bin/bash
# PreserveStyle's edits on real documents: `YamlTester -mutate SEED FILE` reads FILE with PreserveStyle,
# makes a few edits chosen by SEED (scalars set in every style, entries added, inserted, removed, kinds
# and collection styles changed, keys renamed, anchors, tags, aliases, comments), writes it and reads the
# output back, which must hold what the edited documents hold. Every valid yaml-test-suite case and every
# 20th corpus file, with seeds 1 to SEEDS (default 8).
# Usage: bash ./test-yaml-edits.sh      (Debug binary; BIN= for Release; SEEDS=N)
# Details go to test-yaml-edits.log.

source "$(dirname "$0")/tools/test-lib.sh"

BIN="${BIN:-./build/Debug_Linux64/YamlTester/YamlTester}"
SEEDS="${SEEDS:-8}"
SUITE="tests/suites/yaml-test-suite"
CORPORA="tests/suites/corpora"

tl_require_bin "$BIN"
tl_require "$SUITE" "Fetch the suites with: bash tests/fetch-suites.sh"
tl_tmpdir
tl_log_start test-yaml-edits.log "PreserveStyle edits" "Binary: $BIN" "Seeds: 1 to $SEEDS"

files=()
while IFS= read -r input; do
	[ -f "$(dirname "$input")/error" ] || files+=("$input")
done < <(find "$SUITE" -mindepth 2 -maxdepth 3 -name in.yaml -not -path "$SUITE/name/*" -not -path "$SUITE/tags/*" | sort)
while IFS= read -r input; do
	files+=("$input")
done < <(find "$CORPORA" -type f \( -name '*.yaml' -o -name '*.yml' \) | sort | awk 'NR % 20 == 1')

total=0
failed=0
for file in "${files[@]}"; do
	for ((seed = 1; seed <= SEEDS; seed++)); do
		total=$((total + 1))
		tl_run "$BIN" -mutate "$seed" "$file"
		# A file the reader rejects (the corpora's two invalid ones) has nothing to edit
		if [ "$TL_CLASS" = accepted ] || { [ "$TL_CLASS" = rejected ] && ! grep -q "^differs\|does not read back" "$TL_TMP/out"; }; then
			continue
		fi
		failed=$((failed + 1))
		echo "FAIL $file seed $seed: $TL_CLASS (exit $TL_STATUS) $(head -1 "$TL_TMP/out")"
		tl_log "$file seed $seed: $TL_CLASS (exit $TL_STATUS)" "$TL_TMP/out" "$TL_TMP/err"
	done
done
echo "edits: $total runs over ${#files[@]} files, failed: $failed"
tl_finish $failed
