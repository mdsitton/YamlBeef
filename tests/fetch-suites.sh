#!/bin/bash
# Fetches the third-party YAML test suite, reference data and real-world corpora at pinned versions
# into tests/suites/ (git-ignored). See docs/test-suites.md for what each one is, how the runner
# classifies its cases and why they are fetched rather than vendored (the spec text may not be
# modified, the corpora carry their own licenses, and none of them is needed to build YamlBeef).
#
#   tests/suites/yaml-test-suite/      yaml/yaml-test-suite data release data-2022-01-17 (one
#                                      directory per case: in.yaml, test.event, in.json, out.yaml,
#                                      emit.yaml, error; name/ and tags/ are symlink indexes).
#   tests/suites/yaml-test-suite-src/  yaml/yaml-test-suite main: License, ReadMe.md, src/*.yaml (the
#                                      source the release is generated from: `from:` provenance, the
#                                      skipped ZYU8 cases) and doc/tag-usage.md.
#   tests/suites/yaml-spec/            yaml/yaml-spec: spec/1.2.2/spec.md (the examples the suite
#                                      lacks, chapter 10 schema tables).
#   tests/suites/yaml-test-schema/     perlpunk/yaml-test-schema: how 287 scalars resolve (and dump) under
#                                      the failsafe, JSON, Core and YAML 1.1 schemas.
#   tests/suites/corpora/<name>/       Real-world YAML for well-formedness and style-preserving round trips
#                                      (sparse checkouts of only the YAML files and the license):
#                                      k8s-examples, k8s-website-examples (CC BY 4.0), starter-workflows,
#                                      awesome-compose, schemastore-tests, digitalocean-openapi,
#                                      prometheus-config, mkdocs-material, jekyll. CORPORA=0 skips them.
#
# Git checkouts are pinned by commit hash (blobless, sparse, depth 1). Each directory gets a .pinned
# stamp, and a directory whose stamp matches is left alone, so rerunning the script is cheap. Bump a
# pin deliberately and rerun the test scripts.
set -euo pipefail

YTS_REPO="https://github.com/yaml/yaml-test-suite.git"
YTS_DATA_COMMIT="6e6c296ae9c9d2d5c4134b4b64d01b29ac19ff6f"   # tag data-2022-01-17 (from main 45db50ae, v2022-01-17)
YTS_SRC_COMMIT="da267a5c4782e7361e82889e76c0dc7df0e1e870"    # main, 2025-12-25 (src/ unchanged since 2022-01-17)

YAML_SPEC_REPO="https://github.com/yaml/yaml-spec.git"
YAML_SPEC_COMMIT="1b1a1be43bd6e0cfec45caf0e40af3b5d2bb7f8a"  # main, 2023-05-23

SCHEMA_REPO="https://github.com/perlpunk/yaml-test-schema.git"
SCHEMA_COMMIT="0276b888c6cdaf8e634a5ee79ffd17737d41df2b"     # master, 2024-11-23

# Corpora: name repo commit (date) license; sparse patterns below.
K8S_EXAMPLES_REPO="https://github.com/kubernetes/examples.git"
K8S_EXAMPLES_COMMIT="d6b8cd27eacb51e651a1aa6f7c190a28713eff6e"       # 2026-03-03, Apache-2.0
K8S_WEBSITE_REPO="https://github.com/kubernetes/website.git"
K8S_WEBSITE_COMMIT="77db41e9c776b614fdb31de4cc6c8e9a70673817"        # 2026-10-03, CC BY 4.0
STARTER_WORKFLOWS_REPO="https://github.com/actions/starter-workflows.git"
STARTER_WORKFLOWS_COMMIT="e3c451d60f119b71caebf13c98ac45da6e15b4b7"  # 2026-08-03, MIT
AWESOME_COMPOSE_REPO="https://github.com/docker/awesome-compose.git"
AWESOME_COMPOSE_COMMIT="30f4b7f6a6c3b0c0ecf4d4efb0de203c48d11562"    # 2026-06-15, CC0-1.0
SCHEMASTORE_REPO="https://github.com/SchemaStore/schemastore.git"
SCHEMASTORE_COMMIT="de76181a2ab215431d3e9314bc14f83cc3b01ad2"        # 2026-10-03, Apache-2.0
DO_OPENAPI_REPO="https://github.com/digitalocean/openapi.git"
DO_OPENAPI_COMMIT="4a87b3bd8e541f72450c426cf4ba197724b0e479"         # 2026-10-03, Apache-2.0
PROMETHEUS_REPO="https://github.com/prometheus/prometheus.git"
PROMETHEUS_COMMIT="961c9ba40923ca4d7adf4a7a9167e56d0406df83"         # 2026-10-03, Apache-2.0
MKDOCS_MATERIAL_REPO="https://github.com/squidfunk/mkdocs-material.git"
MKDOCS_MATERIAL_COMMIT="6d3dc570d51064a3f55d189bd22c2390b07d46fe"    # 2026-10-02, MIT
JEKYLL_REPO="https://github.com/jekyll/jekyll.git"
JEKYLL_COMMIT="541d8b2ee75c8907de4744d4b87a7a6f1f997cae"             # 2026-09-17, MIT

SUITES="$(cd "$(dirname "$0")" && pwd)/suites"
mkdir -p "$SUITES"

# is_current <dir> <pin>: true when <dir> was fully populated from <pin> by an earlier run.
is_current() {
	[ -f "$1/.pinned" ] && [ "$(cat "$1/.pinned")" = "$2" ]
}

# sparse_checkout <name> <repo> <commit> <pattern>...: a blobless, sparse, depth-1 checkout of
# <commit> into $SUITES/<name> containing only the paths matching the gitignore-style patterns.
sparse_checkout() {
	local name="$1" repo="$2" commit="$3"
	shift 3
	local dir="$SUITES/$name"
	if is_current "$dir" "$commit" && [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" = "$commit" ]; then
		echo "$name already at $commit"
		return
	fi
	rm -rf "$dir"
	git init -q "$dir"
	git -C "$dir" remote add origin "$repo"
	git -C "$dir" config core.sparseCheckout true
	printf '%s\n' "$@" > "$dir/.git/info/sparse-checkout"
	git -C "$dir" fetch -q --depth 1 --filter=blob:none origin "$commit"
	git -C "$dir" -c advice.detachedHead=false checkout -q FETCH_HEAD
	echo "$commit" > "$dir/.pinned"
	echo "$name at $commit: $(find "$dir" -type f -not -path '*/.git/*' -not -name .pinned | wc -l) files," \
		"$(du -sh --exclude=.git "$dir" | cut -f1)"
}

# The test suite's data release: every case directory plus the name/ and tags/ symlink indexes.
sparse_checkout yaml-test-suite "$YTS_REPO" "$YTS_DATA_COMMIT" '/*'

# The suite's source (the data branch has no license file).
sparse_checkout yaml-test-suite-src "$YTS_REPO" "$YTS_SRC_COMMIT" \
	'/License' '/ReadMe.md' '/src/' '/doc/'

# The YAML 1.2.2 specification text ("may be freely copied, provided it is not modified").
sparse_checkout yaml-spec "$YAML_SPEC_REPO" "$YAML_SPEC_COMMIT" \
	'/ReadMe.md' '/spec/1.2.2/spec.md' '/spec/1.2.2/ext/'

# Schema resolution data (MIT): the master file and the per-schema files generated from it.
sparse_checkout yaml-test-schema "$SCHEMA_REPO" "$SCHEMA_COMMIT" \
	'/LICENSE' '/README.md' '/yaml-schema.yaml' '/data/'

# Real-world corpora: only the YAML files and the license of each repository. (Non-cone patterns:
# `**/` also matches no directory.)
if [ "${CORPORA:-1}" = "1" ]; then
	mkdir -p "$SUITES/corpora"
	sparse_checkout corpora/k8s-examples "$K8S_EXAMPLES_REPO" "$K8S_EXAMPLES_COMMIT" \
		'/LICENSE' '*.yaml' '*.yml'
	sparse_checkout corpora/k8s-website-examples "$K8S_WEBSITE_REPO" "$K8S_WEBSITE_COMMIT" \
		'/LICENSE' '/content/en/examples/**/*.yaml' '/content/en/examples/**/*.yml'
	sparse_checkout corpora/starter-workflows "$STARTER_WORKFLOWS_REPO" "$STARTER_WORKFLOWS_COMMIT" \
		'/LICENSE' '*.yml' '*.yaml'
	sparse_checkout corpora/awesome-compose "$AWESOME_COMPOSE_REPO" "$AWESOME_COMPOSE_COMMIT" \
		'/LICENSE' '*.yml' '*.yaml'
	sparse_checkout corpora/schemastore-tests "$SCHEMASTORE_REPO" "$SCHEMASTORE_COMMIT" \
		'/LICENSE*' '/src/test/**/*.yaml' '/src/test/**/*.yml' \
		'/src/negative_test/**/*.yaml' '/src/negative_test/**/*.yml'
	sparse_checkout corpora/digitalocean-openapi "$DO_OPENAPI_REPO" "$DO_OPENAPI_COMMIT" \
		'/LICENSE*' '*.yaml' '*.yml'
	sparse_checkout corpora/prometheus-config "$PROMETHEUS_REPO" "$PROMETHEUS_COMMIT" \
		'/LICENSE*' '/config/testdata/*.yml' '/config/testdata/*.yaml' '/documentation/examples/*.yml'
	sparse_checkout corpora/mkdocs-material "$MKDOCS_MATERIAL_REPO" "$MKDOCS_MATERIAL_COMMIT" \
		'/LICENSE*' '*.yml' '*.yaml'
	sparse_checkout corpora/jekyll "$JEKYLL_REPO" "$JEKYLL_COMMIT" \
		'/LICENSE*' '*.yml' '*.yaml'
fi

# A summary of the suite, recomputed from the files (docs/test-suites.md §1.3 has the same numbers).
DIR="$SUITES/yaml-test-suite"
cases=0 errors=0 json=0 out=0 emit=0
while IFS= read -r -d '' input; do
	case_dir="$(dirname "$input")"
	cases=$((cases + 1))
	if [ -e "$case_dir/error" ]; then
		errors=$((errors + 1))
	else
		[ -e "$case_dir/in.json" ] && json=$((json + 1))
		[ -e "$case_dir/out.yaml" ] && out=$((out + 1))
		[ -e "$case_dir/emit.yaml" ] && emit=$((emit + 1))
	fi
done < <(find "$DIR" -path "$DIR/.git" -prune -o -path "$DIR/name" -prune -o -path "$DIR/tags" -prune \
	-o -name in.yaml -print0)
echo "yaml-test-suite: $cases cases, $errors error cases; of the $((cases - errors)) valid ones" \
	"$json have in.json, $out out.yaml, $emit emit.yaml"
