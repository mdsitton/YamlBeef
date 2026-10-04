#!/bin/bash
# Fetches everything the YAML comparison benchmark builds against into deps/ (git-ignored), each pinned
# so runs are comparable:
#   - git clones (shallow, one commit) of the C, C++ and Lua implementations and of zig-yaml, pinned to
#     a release tag's commit;
#   - rapidyaml's single-header release, the Zig compiler, Java jars from Maven Central and Perl
#     distributions from CPAN, each verified by sha256;
#   - the official YAML test suite (yaml/yaml-test-suite, its data branch at a release tag) for the
#     correctness track (suite.py);
#   - the real-world YAML corpus gen-inputs.py turns into inputs/: single files verified by sha256 and
#     three repositories of small files pinned to a commit.
# Libraries that come from a package registry are pinned where the language pins them: Cargo.lock
# (rust/), go.sum (go/), exact NuGet versions (cs/YamlBench.csproj), exact pip versions
# (python/requirements.txt), package-lock.json (js/).
set -euo pipefail
C="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$C/deps"
fetch() { # name url commit
	local dir="$C/deps/$1"
	if [ ! -d "$dir/.git" ]; then
		git init -q "$dir"
		git -C "$dir" remote add origin "$2"
	fi
	if [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" != "$3" ]; then
		git -C "$dir" fetch -q --depth 1 origin "$3"
		git -C "$dir" checkout -q --detach FETCH_HEAD
	fi
	echo "$1 $(git -C "$dir" rev-parse --short HEAD)"
}
download() { # file url sha256
	local target="$C/deps/$1"
	if [ ! -f "$target" ] || ! echo "$3  $target" | sha256sum -c --quiet - 2> /dev/null; then
		mkdir -p "$(dirname "$target")"
		curl -fsSL -o "$target.part" "$2"
		echo "$3  $target.part" | sha256sum -c --quiet -
		mv "$target.part" "$target"
	fi
}

# Implementations built from source, pinned 2026-10-03 (the newest stable release of each)
fetch libyaml  https://github.com/yaml/libyaml.git       2c891fc7a770e8ba2fec34fc6b545c672beb37e6 # 0.2.5 (2020; still the newest release)
fetch libfyaml https://github.com/pantoniou/libfyaml.git 1ed9bae3b1e5fc57e31a14a2ea12810fdf423473 # v0.9.6 (v1.0.0-beta2 is a prerelease)
fetch yaml-cpp https://github.com/jbeder/yaml-cpp.git    56e3bb550c91fd7005566f19c079cb7a503223cf # yaml-cpp-0.9.0
fetch glaze    https://github.com/stephenberry/glaze.git d78832c82289c61a9315bfbc35332cec9f4e93ca # v9.0.0 (header-only; YAML in glaze/yaml.hpp)
fetch lyaml    https://github.com/gvvaughan/lyaml.git    cdc8a08e752940b65749272bef8a25e3949a042b # v6.2.9
fetch zig-yaml https://github.com/kubkon/zig-yaml.git    e5cf8ac3de410749fef57a3f3864100104043042 # main 2026-09-05 (0.3.0-dev: the 0.2.0 release does not build with Zig 0.16)

# rapidyaml's amalgamated single header (c4core included), as published with the v0.16.0 release
download rapidyaml/ryml_all.hpp \
	https://github.com/biojppm/rapidyaml/releases/download/v0.16.0/rapidyaml.v0.16.0.singlehdr.hpp \
	0d0b8076174cf62f034406b03529fda542ebc9a17506d3bd6d949aedc4bfa6ab
echo "rapidyaml v0.16.0 (single header)"

# Zig itself, verified against the published checksum
ZIG_VERSION=0.16.0
ZIG_SHA256=70e49664a74374b48b51e6f3fdfbf437f6395d42509050588bd49abe52ba3d00
if [ ! -x "$C/deps/zig/zig" ]; then
	tarball="$C/deps/zig-$ZIG_VERSION.tar.xz"
	curl -fsSL -o "$tarball" "https://ziglang.org/download/$ZIG_VERSION/zig-x86_64-linux-$ZIG_VERSION.tar.xz"
	echo "$ZIG_SHA256  $tarball" | sha256sum -c --quiet -
	mkdir -p "$C/deps/zig"
	tar -xJf "$tarball" -C "$C/deps/zig" --strip-components=1
	rm "$tarball"
fi
echo "zig $("$C/deps/zig/zig" version)"

# Java libraries from Maven Central (the newest on 2026-10-03; sha1 cross-checked with Maven's). The
# Java harness is compiled with javac against these jars: the installed Gradle does not run on JDK 27.
# jackson-dataformat-yaml 3.2.3 is built against snakeyaml-engine 3.0.1 (its own class path).
MAVEN=https://repo1.maven.org/maven2
while read -r path sha; do
	download "jars/${path##*/}" "$MAVEN/$path" "$sha"
done << 'LIST'
org/snakeyaml/snakeyaml-engine/3.2/snakeyaml-engine-3.2.jar 88d816316a19c6e7c48b04dc7374522ad436fa51ab105407e95b991f86d21167
org/snakeyaml/snakeyaml-engine/3.0.1/snakeyaml-engine-3.0.1.jar 0b638c8806112215e02e58e95cbd9e9a69d4bd540991f47553d053919994cc94
org/yaml/snakeyaml/2.7/snakeyaml-2.7.jar 2e194eba45a67dee19a4e272f4a04b18de8054e9f598b094382f6dae0b0e4b5e
tools/jackson/dataformat/jackson-dataformat-yaml/3.2.3/jackson-dataformat-yaml-3.2.3.jar 260dd15f1a044dc00cbefd6f01198403fe45ff4ae5fc37895a7842cab6c583d0
tools/jackson/core/jackson-core/3.2.3/jackson-core-3.2.3.jar a0c17e7e665a5e95c82f5fb45c0fec2ae3dc556c80f0016452c9c84cd23f3817
tools/jackson/core/jackson-databind/3.2.3/jackson-databind-3.2.3.jar 235b72436af983857e44efa42449f4f0a2c571e69d6c5d9dd1253ae7d192dcf2
com/fasterxml/jackson/core/jackson-annotations/2.22/jackson-annotations-2.22.jar 21ddb598807d3a51a876704eb979d9296e1c6a6f47ab1826ff88c6d6a127a2d0
LIST
echo "jars: $(ls "$C/deps/jars" | wc -l) verified"

# Perl distributions from CPAN (build.sh perl installs them into perl/local)
CPAN=https://cpan.metacpan.org/authors/id
while read -r path sha; do
	download "cpan/${path##*/}" "$CPAN/$path" "$sha"
done << 'LIST'
T/TI/TINITA/YAML-LibYAML-v0.910.0.tar.gz 04310e9840b918383a5b9ae9ca4b3bde1b2771ec786c758bd2fffd79d409332b
T/TI/TINITA/YAML-PP-v0.41.0.tar.gz 3ddfb2bdd2e7ef2d949dbd8ffb51439164c84d22bff615e47dbd8ea48ba75cae
T/TI/TINITA/YAML-LibYAML-API-v0.14.0.tar.gz 31a0fedd77d824dab38983be9a3b426863f8aab13013beb95c4ecf80959733e1
T/TI/TINITA/YAML-PP-LibYAML-0.005.tar.gz c46fb01eaa233f59f831b586190506d347394e35496a84f773216dbdd038b6c8
LIST
echo "cpan: $(ls "$C/deps/cpan" | wc -l) verified"

# The official YAML test suite, data branch at the newest release tag (data-2022-01-17): one directory
# per case (in.yaml, test.event, error for invalid input), MIT
fetch yaml-test-suite https://github.com/yaml/yaml-test-suite.git 6e6c296ae9c9d2d5c4134b4b64d01b29ac19ff6f

# The real-world corpus (see gen-inputs.py for what each input is made of, and the licenses)
download corpus/argo-cd-install.yaml \
	https://raw.githubusercontent.com/argoproj/argo-cd/c9c369efcc5b2a0bd720803f8d14a1c3eaddf579/manifests/install.yaml \
	7efe2d6bbc03f63623640f1e4198f16c84009d510fb810ef71e56df1b7614ba9 # Argo CD v3.5.3, Apache-2.0
download corpus/twilio_api_v2010.yaml \
	https://raw.githubusercontent.com/twilio/twilio-oai/218b7821602a93ae63e83e20ab5e8637e870250f/spec/yaml/twilio_api_v2010.yaml \
	17f3d5406cd82374c14bb2109dbbfaebb84154085974dbb03f86652b70c941ef # twilio-oai, MIT
download corpus/kube-prometheus-stack-values.yaml \
	https://raw.githubusercontent.com/prometheus-community/helm-charts/ab41ba85f05b872f075f98ca1436d06fda68fc6a/charts/kube-prometheus-stack/values.yaml \
	4e183f4123597e3f96dbcf0bf184b0e44c2c7b450663bb3255d414f63565f61d # prometheus-community/helm-charts, Apache-2.0
echo "corpus: $(ls "$C/deps/corpus" | wc -l) files verified"
fetch starter-workflows   https://github.com/actions/starter-workflows.git      e3c451d60f119b71caebf13c98ac45da6e15b4b7 # MIT
fetch awesome-compose     https://github.com/docker/awesome-compose.git         30f4b7f6a6c3b0c0ecf4d4efb0de203c48d11562 # CC0-1.0
fetch ansible-for-devops  https://github.com/geerlingguy/ansible-for-devops.git 86e1bf80098239cd995d54217585e8d61117d2e7 # MIT
