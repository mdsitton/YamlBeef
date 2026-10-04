#!/bin/bash
# Builds every comparison harness into bin/ (git-ignored). Run fetch.sh first. C and C++ use -O3
# without -march=native (generic x86-64, like Beef's Release builds); the C and C++ libraries are
# compiled from the pinned sources in deps/ straight into each harness (no install step left behind but
# the binary). Pass harness names to build only those:
#   maxrss libyaml libfyaml ryml yaml-cpp glaze rust go java cs python js perl lua zig beef
set -euo pipefail
C="$(cd "$(dirname "$0")" && pwd)"
D="$C/deps"
B="$C/bin"
L="$C/c/build"
mkdir -p "$B" "$L"

TARGETS=("$@")
want() { [ ${#TARGETS[@]} -eq 0 ] || [[ " ${TARGETS[*]} " == *" $1 "* ]]; }
step() { echo "== $1"; }
CFLAGS="-O3 -DNDEBUG"
CC="${CC:-cc}"
CXX="${CXX:-c++}"

if want maxrss; then
	step "maxrss (peak RSS of a child process, for run.sh)"
	$CC $CFLAGS -std=gnu11 -o "$B/maxrss" "$C/c/maxrss.c"
fi
# ---- C and C++ (libyaml, libfyaml, rapidyaml, yaml-cpp) ----
# libyaml's sources, compiled into the harnesses that use it (libyaml, lyaml): no configure step, the
# version macros its build would generate are passed on the command line
LIBYAML=(-I"$D/libyaml/include" -DYAML_DECLARE_STATIC -DYAML_VERSION_MAJOR=0 -DYAML_VERSION_MINOR=2
	-DYAML_VERSION_PATCH=5 '-DYAML_VERSION_STRING="0.2.5"' "$D"/libyaml/src/*.c)
if want libyaml; then
	step "libyaml (C)"
	$CC $CFLAGS -std=gnu11 -o "$B/libyaml" "$C/c/libyaml.c" "${LIBYAML[@]}"
	strip "$B/libyaml"
fi
if want libfyaml; then
	step "libfyaml (C)"
	# Its CMake build makes the static library (it adds its own -O2 after CMAKE_C_FLAGS); the build tree
	# is removed afterwards
	cmake -S "$D/libfyaml" -B "$L/libfyaml" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF \
		-DENABLE_NETWORK=OFF -DCMAKE_C_FLAGS_RELEASE="$CFLAGS" > /dev/null
	cmake --build "$L/libfyaml" -j 8 --target fyaml_static > /dev/null
	$CC $CFLAGS -std=gnu11 -I"$D/libfyaml/include" -o "$B/libfyaml" "$C/c/libfyaml.c" \
		"$L/libfyaml/libfyaml_static.a" -lpthread -lm
	strip "$B/libfyaml"
	rm -rf "$L/libfyaml"
fi
if want ryml; then
	step "rapidyaml (C++)"
	# The single-header release; the harness defines RYML_SINGLE_HDR_DEFINE_NOW
	$CXX $CFLAGS -std=c++20 -I"$C/c" -I"$D/rapidyaml" -o "$B/ryml" "$C/cpp/ryml.cpp"
	strip "$B/ryml"
fi
if want yaml-cpp; then
	step "yaml-cpp (C++)"
	# Its sources compiled straight into the harness (8 at a time), no CMake step
	mkdir -p "$L/yaml-cpp"
	YAMLCPP=(-std=c++17 -DYAML_CPP_STATIC_DEFINE -I"$D/yaml-cpp/include" -I"$D/yaml-cpp/src")
	for src in "$D"/yaml-cpp/src/*.cpp "$D"/yaml-cpp/src/contrib/*.cpp; do
		echo "$src"
	done | xargs -P 8 -I{} sh -c "$CXX $CFLAGS ${YAMLCPP[*]} -c {} -o $L/yaml-cpp/\$(basename {} .cpp).o"
	$CXX $CFLAGS "${YAMLCPP[@]}" -I"$C/c" -o "$B/yaml-cpp" "$C/cpp/yaml-cpp.cpp" "$L"/yaml-cpp/*.o
	strip "$B/yaml-cpp"
	rm -rf "$L/yaml-cpp"
fi
if want glaze; then
	step "glaze (C++)"
	# Header-only; C++23 (Glaze's minimum)
	$CXX $CFLAGS -std=c++23 -I"$C/c" -I"$D/glaze/include" -o "$B/glaze" "$C/cpp/glaze.cpp"
	strip "$B/glaze"
fi
# ---- Rust ----
if want rust; then
	step "rust (saphyr, saphyr-parser, yaml-rust2, serde_yaml, serde-saphyr)"
	# Built from its directory so rustup picks the pinned toolchain in rust-toolchain.toml; release
	# only, no debug info, one target directory (Cargo.lock pins every crate)
	(cd "$C/rust" && CARGO_PROFILE_RELEASE_DEBUG=0 cargo build -q --release --locked -j 8 --target-dir "$C/rust/target")
	cp "$C/rust/target/release/yamlbench" "$B/rust-yamlbench"
	strip "$B/rust-yamlbench"
fi
# ---- Go ----
if want go; then
	step "go (go.yaml.in/yaml/v4, gopkg.in/yaml.v3, goccy/go-yaml)"
	# Module versions pinned by go.mod/go.sum (-mod=readonly: never updated by the build); no debug info
	(cd "$C/go" && go build -mod=readonly -trimpath -ldflags=-s -o "$B/go-yamlbench" .)
fi
# ---- Java ----
if want java; then
	step "java (SnakeYAML Engine, SnakeYAML, Jackson YAML)"
	# javac against the jars fetch.sh downloaded (the installed Gradle does not run on JDK 27). Two class
	# paths: yamlbench (SnakeYAML Engine 3.2 and SnakeYAML 2.7) and yamlbench-jackson (Jackson 3.2.3 with
	# the SnakeYAML Engine 3.0.1 it is built against); java/src/common is compiled into both.
	J="$D/jars"
	MAIN_CP="$J/snakeyaml-engine-3.2.jar:$J/snakeyaml-2.7.jar"
	JACKSON_JARS=(jackson-dataformat-yaml-3.2.3 jackson-databind-3.2.3 jackson-core-3.2.3 jackson-annotations-2.22
		snakeyaml-engine-3.0.1)
	JACKSON_CP=$(printf "$J/%s.jar:" "${JACKSON_JARS[@]}")
	rm -rf "$C/java/build" "$B/java"
	javac -nowarn -d "$C/java/build/main" -cp "$MAIN_CP" "$C"/java/src/common/*.java "$C"/java/src/main/*.java
	javac -nowarn -d "$C/java/build/jackson" -cp "$JACKSON_CP" "$C"/java/src/common/*.java "$C"/java/src/jackson/*.java
	mkdir -p "$B/java/bin" "$B/java/lib/main" "$B/java/lib/jackson"
	cp -r "$C/java/build/main" "$C/java/build/jackson" "$B/java/"
	cp "$J/snakeyaml-engine-3.2.jar" "$J/snakeyaml-2.7.jar" "$B/java/lib/main/"
	for jar in "${JACKSON_JARS[@]}"; do cp "$J/$jar.jar" "$B/java/lib/jackson/"; done
	printf '#!/bin/sh\nH="$(cd "$(dirname "$0")/.." && pwd)"\nexec java -cp "$H/main:$H/lib/main/*" YamlBench "$@"\n' \
		> "$B/java/bin/yamlbench"
	printf '#!/bin/sh\nH="$(cd "$(dirname "$0")/.." && pwd)"\nexec java -cp "$H/jackson:$H/lib/jackson/*" YamlBenchJackson "$@"\n' \
		> "$B/java/bin/yamlbench-jackson"
	chmod +x "$B/java/bin/yamlbench" "$B/java/bin/yamlbench-jackson"
fi
# ---- C# ----
if want cs; then
	step "c# (YamlDotNet)"
	dotnet build -v q -nologo -c Release -o "$B/yamlbench-cs" "$C/cs/YamlBench.csproj" > /dev/null
fi
# ---- Python ----
if want python; then
	step "python (PyYAML with and without LibYAML, ruamel.yaml)"
	# Wheels from PyPI at the exact versions of python/requirements.txt: PyYAML's manylinux wheel has
	# its C extension built against the LibYAML 0.2.5 it bundles, ruamel.yaml.clib its own LibYAML fork
	[ -x "$C/python/.venv/bin/python" ] || python3 -m venv "$C/python/.venv"
	"$C/python/.venv/bin/pip" install -q --disable-pip-version-check -r "$C/python/requirements.txt"
	"$C/python/.venv/bin/python" -c 'import yaml, sys; sys.exit(0 if yaml.__with_libyaml__ else "PyYAML without LibYAML")'
fi
# ---- JavaScript ----
if want js; then
	step "javascript (js-yaml, yaml)"
	# Pure JavaScript packages at the versions package-lock.json pins (nothing to build)
	(cd "$C/js" && npm ci --silent --no-audit --no-fund --ignore-scripts)
fi
# ---- Perl ----
if want perl; then
	step "perl (YAML::XS, YAML::PP, YAML::PP::LibYAML into perl/local)"
	rm -rf "$L/cpan"
	mkdir -p "$L/cpan"
	# YAML::XS and YAML::LibYAML::API compile the LibYAML 0.2.5 copies they bundle; YAML::PP::LibYAML
	# needs YAML::PP and YAML::LibYAML::API installed first
	for dist in YAML-LibYAML-v0.910.0 YAML-PP-v0.41.0 YAML-LibYAML-API-v0.14.0 YAML-PP-LibYAML-0.005; do
		tar -xzf "$D/cpan/$dist.tar.gz" -C "$L/cpan"
		(cd "$L/cpan/$dist" && PERL5LIB="$C/perl/local/lib/perl5" PERL_MM_USE_DEFAULT=1 \
			perl Makefile.PL INSTALL_BASE="$C/perl/local" > /dev/null && make -s > /dev/null && make -s install > /dev/null)
	done
	rm -rf "$L/cpan"
fi
# ---- Lua ----
if want lua; then
	step "lua (lyaml for LuaJIT and Lua 5.5, against the pinned libyaml, and the harness's monotonic clock)"
	# /usr/include has the Lua 5.5 headers, /usr/include/luajit-2.1 LuaJIT's (Lua 5.1 API). lyaml's
	# compatibility block stops at Lua 5.4, so for 5.5 lua_objlen/lua_strlen are defined as lua_rawlen
	# on the command line (nothing in deps/ is changed). Its Lua modules are copied into rocks/lua.
	for lua in "luajit:/usr/include/luajit-2.1:" "lua5.5:/usr/include:-Dlua_objlen=lua_rawlen -Dlua_strlen=lua_rawlen"; do
		IFS=: read -r name inc compat <<< "$lua"
		mkdir -p "$C/lua/rocks/$name"
		# shellcheck disable=SC2086
		$CC $CFLAGS -std=gnu11 -fPIC -shared -I"$inc" $compat '-DVERSION="6.2.9"' -o "$C/lua/rocks/$name/yaml.so" \
			"$D"/lyaml/ext/yaml/*.c "${LIBYAML[@]}"
		$CC $CFLAGS -std=gnu11 -fPIC -shared -I"$inc" -o "$C/lua/rocks/$name/benchclock.so" "$C/lua/clock.c"
		strip "$C/lua/rocks/$name/"*.so
	done
	rm -rf "$C/lua/rocks/lua"
	mkdir -p "$C/lua/rocks/lua"
	cp -r "$D/lyaml/lib/lyaml" "$C/lua/rocks/lua/"
fi
# ---- Beef ----
if want beef; then
	step "beef (YamlBeef, this repository)"
	# beefbuild exits 0 on a compile error ("ERROR-SOFT"): its output is checked instead
	out=$(cd "$C/beef" && beefbuild -config=Release 2>&1)
	if grep -q 'ERROR' <<< "$out"; then
		grep -A3 'ERROR' <<< "$out"
		exit 1
	fi
	cp "$C/beef/build/Release_Linux64/YamlBeefBench/YamlBeefBench" "$B/beef-yamlbench"
fi
# ---- Zig ----
if want zig; then
	step "zig (zig-yaml)"
	# zig-yaml's src/lib.zig as the `yaml` module of the harness (no build.zig needed)
	ZIG="$D/zig/zig"
	ZC=(--cache-dir "$C/zig/.zig-cache" --global-cache-dir "$C/zig/.zig-cache")
	(cd "$C/zig" && "$ZIG" build-exe -O ReleaseFast -fstrip -femit-bin="$B/zig-yamlbench" "${ZC[@]}" \
		--dep yaml -Mroot=main.zig -Myaml="$D/zig-yaml/src/lib.zig")
fi
