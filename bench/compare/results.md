# YAML implementations compared

Produced by run.sh on 2026-10-03 (AMD Ryzen 9 5900X 12-Core Processor, Linux x86-64, single thread; load average 10.52 at the start;
N=5 samples minimum, REPEATS=3 settled processes per cell out of at most MAX_RUNS=9,
LIMIT=60 s). Pinned versions in fetch.sh and the harness manifests; inputs from gen-inputs.py; check
lines from reference.py; the test suite through suite.py. MB/s of input (emit: of output), higher is better;
peak RSS of the whole process (bin/maxrss); ns per stream for the batch inputs. FAIL = rejected valid
input, crashed, or a check line that matches none of reference.py's; DNF = past the time limit; n/a = the
implementation has no such mode; `~` = the cell never settled (run.sh's step 3): noise, not a figure to
trust. Warm steady state only (cold start is out of scope). The tracks are separate comparisons: never
compare cells across tracks.

Partial rerun on 2026-10-03 (ONLY='SnakeYAML parse', inputs: k8s; tracks: events; load average 6.52 at
the start; N=5, REPEATS=3, MAX_RUNS=9, LIMIT=60 s).

Partial rerun on 2026-10-03 (ONLY='ruamel.yaml parse|YAML::PP Parser', inputs: k8s openapi config flow anchors multidoc small deployments; tracks: events; load average 6.92 at
the start; N=5, REPEATS=3, MAX_RUNS=9, LIMIT=60 s).

Partial rerun on 2026-10-03 (ONLY='ruamel.yaml round-trip|PyYAML compose', inputs: k8s openapi config flow anchors multidoc small deployments; tracks: tree; load average 6.57 at
the start; N=5, REPEATS=3, MAX_RUNS=9, LIMIT=60 s).

Partial rerun on 2026-10-03 (ONLY='glaze.*', inputs: k8s openapi helm compose ansible workflows config flow text anchors multidoc deep small deployments; tracks: events tree native typed emit roundtrip preserve suite; load average 6.29 at
the start; N=5, REPEATS=3, MAX_RUNS=9, LIMIT=60 s).

Partial rerun on 2026-10-03 (ONLY='glaze.*', inputs: k8s openapi helm compose ansible workflows config flow text anchors multidoc deep small deployments; tracks: events tree native typed emit roundtrip preserve suite; load average 16.69 at
the start; N=5, REPEATS=3, MAX_RUNS=9, LIMIT=60 s).

Partial rerun on 2026-10-03 (ONLY='glaze.*', inputs: k8s openapi helm compose ansible workflows config flow text anchors multidoc deep small deployments; tracks: native typed emit roundtrip; load average 29.70 at
the start; N=5, REPEATS=3, MAX_RUNS=9, LIMIT=60 s).

Partial rerun on 2026-10-04 (ONLY='YamlBeef.*', inputs: k8s openapi helm compose ansible workflows config flow text anchors multidoc deep small deployments; tracks: events tree native typed emit roundtrip preserve suite; load average 17.54 at
the start; N=5, REPEATS=3, MAX_RUNS=9, LIMIT=60 s).

Partial rerun on 2026-10-04 (ONLY='YamlBeef.*', inputs: k8s openapi helm compose ansible workflows config flow text anchors multidoc deep small deployments; tracks: emit roundtrip preserve; load average 19.37 at
the start; N=5, REPEATS=3, MAX_RUNS=9, LIMIT=60 s).

Partial rerun on 2026-10-04 (ONLY='YamlBeef.*', inputs: k8s openapi helm compose ansible workflows config flow text anchors multidoc deep small deployments; tracks: typed; load average 35.59 at
the start; N=5, REPEATS=3, MAX_RUNS=9, LIMIT=60 s).

Partial rerun on 2026-10-04 (ONLY='YamlBeef.*', inputs: k8s openapi helm compose ansible workflows config flow text anchors multidoc deep small deployments; tracks: typed; load average 32.80 at
the start; N=5, REPEATS=3, MAX_RUNS=9, LIMIT=60 s).

Partial rerun on 2026-10-04 (ONLY='YamlBeef.*', inputs: k8s openapi helm compose ansible workflows config flow text anchors multidoc deep small deployments; tracks: typed emit roundtrip preserve; load average 13.14 at
the start; N=5, REPEATS=3, MAX_RUNS=9, LIMIT=60 s).

## 1. Events: syntax only, every event, no objects

### Events: MB/s

| input | libyaml | libfyaml | yaml-cpp EventHandler | saphyr-parser | yaml-rust2 Parser | SnakeYAML Engine parse | SnakeYAML parse | YamlDotNet Parser | PyYAML CParser | PyYAML Parser | ruamel.yaml parse | js-yaml parseEvents | YAML::PP Parser | lyaml (LuaJIT) | lyaml (Lua 5.5) | YamlBeef YamlReader |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C | C | C++ | Rust | Rust | Java | Java | C# | Python | Python | Python | JavaScript | Perl | Lua | Lua | Beef |
| k8s | 108.3 | 85.5 | 16.5 | 72.8 | 91.9 | 60.0 | 65.3 | 48.7 | 24.0 | 0.85 | 0.70~ | 61.7 | 1.00 | 22.9 | 18.8 | 473.3 |
| openapi | 82.0 | 85.8 | 12.6 | 75.8 | 80.4 | 49.6 | 51.4 | 35.4 | 19.4 | 1.00 | 0.50~ | 47.8 | 0.70 | 15.6 | 12.7 | 317.4 |
| helm | 155.6 | 190.6 | 24.9 | 201.4 | 183.0 | 91.9 | 102.1 | 73.8 | 46.6 | 1.60 | 1.10 | 128.5 | 1.30 | 33.4 | 35.6 | 671.4 |
| compose | 67.1 | 56.2 | 11.2 | 51.4 | 56.0 | 33.8 | 35.0 | 26.4 | 11.2 | 0.70 | 0.40 | 37.4 | 0.40 | 7.90 | 8.50 | 225.9 |
| ansible | 65.3 | 54.6 | 11.6 | 51.4 | 55.7 | 34.0 | 34.8 | 26.5 | 12.0 | 0.70 | 0.40 | 40.0 | 0.40 | 8.10 | 8.70 | 196.5 |
| workflows | 98.9 | 90.8 | 17.3 | 105.5 | 104.0 | 52.3 | 56.2 | 46.5 | 24.4 | 1.20 | 0.70 | 70.9 | 0.80 | 16.6 | 15.7 | 385.5 |
| config | 72.8 | FAIL | 12.3 | 59.4 | 65.1 | 36.2 | 36.1 | 31.9 | 15.5 | 0.80 | 0.50~ | 48.0 | 0.50~ | 14.4 | 12.5 | 185.7 |
| flow | 59.7 | 51.4 | 12.7 | 42.5 | 46.7 | 25.6 | 25.9 | 24.8 | 10.8 | 0.60 | 0.40~ | 46.4 | 0.30~ | 9.60 | 8.00 | 137.3 |
| text | 124.3 | 81.4 | FAIL | 166.9 | 150.3 | 66.7 | 72.1 | 75.2 | 50.9 | 2.00 | 1.50 | 82.9 | 1.60 | 29.3 | 26.5 | 323.9 |
| anchors | 63.4 | FAIL | 10.7 | 44.0 | 49.6 | 29.2 | 32.3 | 24.9 | 12.1 | 0.70 | 0.40~ | 34.7 | 0.30~ | 10.4 | 9.10 | 145.3 |
| multidoc | 60.9 | FAIL | 11.6 | 49.3 | 53.3 | 30.7 | 31.2 | 26.4 | 12.6 | 0.70 | 0.40 | 37.6 | 0.40~ | 10.4 | 9.00 | 137.5 |
| deep | 83.8 | FAIL | 16.7 | 72.3 | 77.3 | 38.8 | 40.6 | 38.8 | 15.2 | 0.80 | 0.50 | 54.0 | 0.70 | 12.9 | 11.2 | 168.0 |
| small | 40.3 | FAIL | 8.70 | 36.4 | 39.0 | 23.2 | 22.3 | 17.4 | 7.60 | 0.55 | 0.30~ | 28.5 | 0.20~ | 5.90 | 6.20 | 122.8 |
| deployments | 64.3 | 53.3 | 10.7 | 43.9 | 46.4 | 30.3 | 32.5 | 21.9 | 9.80 | 0.60 | 0.30~ | 30.0 | 0.30~ | 9.60 | 7.70 | 197.1 |

### Events: peak RSS (MiB)

| input | libyaml | libfyaml | yaml-cpp EventHandler | saphyr-parser | yaml-rust2 Parser | SnakeYAML Engine parse | SnakeYAML parse | YamlDotNet Parser | PyYAML CParser | PyYAML Parser | ruamel.yaml parse | js-yaml parseEvents | YAML::PP Parser | lyaml (LuaJIT) | lyaml (Lua 5.5) | YamlBeef YamlReader |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C | C | C++ | Rust | Rust | Java | Java | C# | Python | Python | Python | JavaScript | Perl | Lua | Lua | Beef |
| k8s | 3.9 | 4.5 | 7.5 | 5.1 | 5.3 | 585.6 | 599.2 | 70.0 | 22.6 | 22.3 | 22.2 | 205.0 | 101.1 | 9.2 | 5.5 | 6.6 |
| openapi | 3.6 | 4.1 | 6.7 | 4.8 | 4.7 | 575.1 | 593.7 | 72.0 | 21.2 | 21.2 | 21.1 | 217.2 | 113.6 | 8.5 | 4.7 | 5.9 |
| helm | 2.5 | 2.8 | 5.1 | 3.5 | 3.6 | 277.5 | 272.6 | 60.5 | 17.7 | 17.4 | 17.4 | 105.1 | 22.7 | 8.6 | 7.7 | 3.2 |
| compose | 2.3 | 2.6 | 4.7 | 3.2 | 3.3 | 395.9 | 279.0 | 59.1 | 17.1 | 17.0 | 16.9 | 93.1 | 17.3 | 8.8 | 7.6 | 2.8 |
| ansible | 2.3 | 2.8 | 5.1 | 3.4 | 3.5 | 285.1 | 290.9 | 60.3 | 17.3 | 17.1 | 16.9 | 125.5 | 22.7 | 8.3 | 6.6 | 3.1 |
| workflows | 2.6 | 3.1 | 5.3 | 3.7 | 3.8 | 297.8 | 311.7 | 63.4 | 18.2 | 18.0 | 18.2 | 72.5 | 16.2 | 12.9 | 5.5 | 3.6 |
| config | 4.2 | FAIL | 8.4 | 5.2 | 5.2 | 519.9 | 385.8 | 69.4 | 29.8 | 33.6 | 33.6 | 240.1 | 188.7 | 9.6 | 5.1 | 6.8 |
| flow | 3.4 | 4.0 | 18.7 | 21.4 | 16.5 | 560.0 | 391.1 | 66.7 | 26.2 | 27.8 | 27.9 | 251.2 | 253.5 | 8.3 | 4.7 | 5.5 |
| text | 3.2 | 3.8 | FAIL | 4.3 | 4.7 | 294.7 | 386.1 | 68.3 | 22.9 | 24.8 | 25.0 | 166.6 | 60.6 | 7.3 | 5.2 | 4.7 |
| anchors | 3.2 | FAIL | 7.0 | 4.3 | 4.5 | 528.0 | 523.8 | 64.4 | 22.8 | 25.2 | 25.1 | 240.8 | 134.9 | 6.7 | 4.5 | 4.9 |
| multidoc | 3.2 | FAIL | 6.8 | 4.1 | 4.2 | 443.7 | 399.0 | 63.7 | 22.7 | 24.8 | 25.0 | 232.8 | 126.0 | 6.5 | 4.6 | 4.7 |
| deep | 2.7 | FAIL | 5.6 | 3.8 | 3.8 | 331.4 | 336.2 | 62.9 | 19.9 | 21.2 | 21.2 | 187.9 | 46.9 | 6.7 | 5.2 | 3.8 |
| small | 4.1 | FAIL | 6.2 | 4.4 | 4.4 | 598.4 | 597.8 | 86.7 | 22.2 | 21.3 | 24.2 | 74.7 | 18.4 | 19.9 | 8.8 | 4.9 |
| deployments | 3.6 | 4.1 | 7.0 | 4.8 | 4.8 | 398.9 | 391.7 | 67.3 | 26.6 | 29.7 | 29.6 | 259.8 | 195.5 | 8.4 | 4.7 | 5.8 |

### Events: ns per stream (batch inputs)

| input | libyaml | libfyaml | yaml-cpp EventHandler | saphyr-parser | yaml-rust2 Parser | SnakeYAML Engine parse | SnakeYAML parse | YamlDotNet Parser | PyYAML CParser | PyYAML Parser | ruamel.yaml parse | js-yaml parseEvents | YAML::PP Parser | lyaml (LuaJIT) | lyaml (Lua 5.5) | YamlBeef YamlReader |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C | C | C++ | Rust | Rust | Java | Java | C# | Python | Python | Python | JavaScript | Perl | Lua | Lua | Beef |
| workflows | 21647 | 23595 | 124069 | 20295 | 20578 | 40954 | 38133 | 46092 | 87757 | 1848873 | 3141509 | 30220 | 2653173 | 128740 | 136225 | 5555 |
| small | 6060 | FAIL | 28185 | 6669 | 6236 | 10524 | 10947 | 14053 | 32150 | 446299 | 828888~ | 8559 | 1012765~ | 41023 | 39578 | 1987 |

## 2. Tree: YAML into the library's document/node representation

### Tree: MB/s

| input | libyaml document | libfyaml fy_document | rapidyaml Tree | yaml-cpp Node | saphyr Yaml | yaml-rust2 Yaml | yaml.v4 Node | yaml.v3 Node | goccy ast | SnakeYAML Engine compose | SnakeYAML compose | Jackson JsonNode | YamlDotNet YamlStream | PyYAML compose (C) | PyYAML compose | ruamel.yaml round-trip | js-yaml AST | yaml Document | zig-yaml | YamlBeef YamlDocument |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C | C | C++ | C++ | Rust | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Zig | Beef |
| k8s | 98.4 | 76.1 | 187.6 | 14.6 | 73.1 | 78.5 | 34.7 | 31.8 | 16.5 | 40.6 | 41.0 | 47.6 | 39.7 | 9.60 | 0.90 | 0.50~ | 50.1 | 7.40 | FAIL | 291.5 |
| openapi | 71.3 | 52.6 | 143.2 | 10.5 | 54.3 | 56.1 | 20.5 | 18.6 | 12.5 | 33.4 | 36.3 | 41.3 | 31.6 | 8.00 | 0.75 | 0.40~ | 41.8 | 5.50 | FAIL | 204.0 |
| helm | 133.4 | 95.0 | 379.5 | 21.2 | FAIL | 133.2 | 27.1 | 26.6 | 16.6 | 68.9 | 81.2 | FAIL | 66.4 | 35.9 | 1.50 | 0.80 | 108.7 | 8.30 | FAIL | 448.1 |
| compose | 47.4 | 31.9 | 85.2 | 8.40 | FAIL | 35.9 | 12.1 | 19.5 | 7.00 | 21.2 | 21.6 | 26.0 | 22.2 | 8.70 | 0.55 | 0.30 | 30.7 | 3.20 | FAIL | 161.4 |
| ansible | 45.7 | 33.7 | 100.4 | 8.90 | FAIL | 37.2 | 12.6 | 19.0 | FAIL | 21.7 | 23.9 | FAIL | 22.7 | 9.00 | 0.60 | 0.30 | 34.4 | 3.40 | FAIL | 95.3 |
| workflows | 80.9 | 62.2 | 344.9 | 14.0 | FAIL | 73.4 | 27.5 | 18.8 | FAIL | 39.6 | 45.3 | 46.3 | 40.8 | 16.9 | 1.00 | 0.50 | 62.2 | 6.40 | FAIL | 177.1 |
| config | 65.4 | FAIL | 144.0 | 10.8 | FAIL | 47.4 | 22.8 | 21.3 | FAIL | 26.1 | 27.2 | FAIL | 31.5 | 6.90 | 0.70~ | 0.30~ | 34.4 | 4.30 | FAIL | 155.9 |
| flow | 48.1 | 34.1 | 97.5 | 9.40 | 24.9 | 31.3 | 12.8 | 13.4 | 7.80 | 16.7 | 17.4 | FAIL | 19.2 | 4.40 | 0.40~ | 0.20~ | 30.4 | 2.60 | FAIL | 125.6 |
| text | 119.8 | 122.6 | 270.6 | FAIL | 130.2 | 118.7 | 47.8 | 49.8 | 12.7 | 55.8 | 62.1 | FAIL | 71.1 | 38.0 | 1.80 | 1.20 | 76.2 | 19.3 | FAIL | 331.5 |
| anchors | 45.5 | FAIL | 159.4 | 8.40 | FAIL | 19.8 | 16.1 | 13.3 | FAIL | 19.1 | 21.1 | FAIL | 21.6 | 5.60 | 0.50 | 0.30~ | 24.9 | 3.00 | FAIL | 112.5 |
| multidoc | 46.4 | FAIL | 94.8 | FAIL | FAIL | 37.5 | 13.2 | 12.4 | FAIL | 20.4 | 21.3 | FAIL | 23.8 | 6.20 | 0.60 | 0.30~ | 28.1 | 3.40 | FAIL | 118.5 |
| deep | 68.8 | FAIL | 97.6 | 12.9 | FAIL | 53.7 | 19.0 | 16.7 | FAIL | 27.4 | 28.5 | FAIL | 33.8 | 10.7 | 0.70 | 0.40 | 44.0 | 4.90 | FAIL | 208.1 |
| small | 37.8 | FAIL | 138.6 | 7.30 | FAIL | 30.7 | 11.8 | 11.5 | FAIL | 15.3 | 16.1 | FAIL | 17.1 | 3.90 | 0.30~ | 0.20~ | 21.8 | 2.50 | FAIL | 92.4 |
| deployments | 42.4 | 30.3 | 102.8 | 8.10 | 24.4 | 33.5 | 15.1 | 13.6 | 8.00 | 20.4 | 21.2 | 26.2 | 21.1 | 3.40 | 0.40~ | 0.20~ | 22.8 | 3.00 | FAIL | 136.4 |

### Tree: peak RSS (MiB)

| input | libyaml document | libfyaml fy_document | rapidyaml Tree | yaml-cpp Node | saphyr Yaml | yaml-rust2 Yaml | yaml.v4 Node | yaml.v3 Node | goccy ast | SnakeYAML Engine compose | SnakeYAML compose | Jackson JsonNode | YamlDotNet YamlStream | PyYAML compose (C) | PyYAML compose | ruamel.yaml round-trip | js-yaml AST | yaml Document | zig-yaml | YamlBeef YamlDocument |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C | C | C++ | C++ | Rust | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Zig | Beef |
| k8s | 14.4 | 32.6 | 27.7 | 36.6 | 22.0 | 14.9 | 37.8 | 36.3 | 90.7 | 635.0 | 776.2 | 641.4 | 216.0 | 67.5 | 94.2 | 97.4 | 271.3 | 332.9 | FAIL | 23.2 |
| openapi | 21.9 | 32.6 | 26.4 | 37.9 | 21.3 | 14.1 | 38.9 | 39.1 | 104.7 | 750.7 | 733.4 | 620.5 | 239.0 | 68.9 | 97.6 | 101.2 | 275.8 | 316.6 | FAIL | 16.8 |
| helm | 3.0 | 4.5 | 5.5 | 6.6 | FAIL | 4.0 | 14.2 | 12.2 | 18.5 | 627.8 | 578.2 | FAIL | 71.4 | 20.0 | 22.0 | 25.9 | 134.6 | 181.8 | FAIL | 4.0 |
| compose | 2.3 | 3.6 | 5.0 | 5.7 | FAIL | 3.6 | 13.9 | 12.7 | 14.3 | 419.6 | 419.3 | 614.4 | 59.9 | 18.4 | 18.8 | 18.6 | 94.2 | 167.8 | FAIL | 3.3 |
| ansible | 2.5 | 5.5 | 5.7 | 7.4 | FAIL | 4.1 | 13.7 | 14.4 | FAIL | 455.1 | 385.6 | FAIL | 84.4 | 22.0 | 23.7 | 21.8 | 96.1 | 178.5 | FAIL | 4.2 |
| workflows | 2.6 | 3.1 | 5.1 | 5.3 | FAIL | 5.6 | 14.2 | 14.6 | FAIL | 578.6 | 379.4 | 697.3 | 68.2 | 27.9 | 33.1 | 32.9 | 198.0 | 186.4 | FAIL | 3.8 |
| config | 23.1 | FAIL | 28.0 | 52.7 | FAIL | 17.1 | 49.0 | 49.4 | FAIL | 790.0 | 769.5 | FAIL | 245.0 | 94.5 | 147.0 | 162.2 | 303.2 | 380.2 | FAIL | 17.8 |
| flow | 16.0 | 49.2 | 44.0 | 55.5 | 37.6 | 29.5 | 112.2 | 50.2 | 143.8 | 773.2 | 765.3 | FAIL | 250.0 | 97.9 | 154.5 | 127.7 | 298.3 | 478.7 | FAIL | 18.8 |
| text | 6.9 | 8.6 | 9.5 | FAIL | 7.8 | 7.2 | 18.3 | 17.8 | 44.3 | 454.3 | 758.0 | FAIL | 157.0 | 35.6 | 44.5 | 43.3 | 231.8 | 241.8 | FAIL | 8.1 |
| anchors | 3.2 | FAIL | 55.1 | 35.0 | FAIL | 40.0 | 36.9 | 38.0 | FAIL | 510.6 | 418.9 | FAIL | 219.2 | 65.7 | 97.5 | 69.8 | 288.1 | 345.2 | FAIL | 15.4 |
| multidoc | 3.2 | FAIL | 24.9 | FAIL | FAIL | 12.0 | 35.7 | 34.6 | FAIL | 472.1 | 391.6 | FAIL | 207.0 | 65.6 | 97.4 | 70.1 | 283.5 | 257.4 | FAIL | 22.2 |
| deep | 7.5 | FAIL | 14.6 | 17.2 | FAIL | 8.1 | 20.3 | 20.2 | FAIL | 638.2 | 635.0 | FAIL | 201.9 | 38.2 | 50.0 | 59.7 | 232.0 | 257.0 | FAIL | 6.8 |
| small | 4.1 | FAIL | 6.2 | 6.3 | FAIL | 16.3 | 20.8 | 14.9 | FAIL | 623.0 | 624.2 | FAIL | 86.5 | 82.7 | 107.5 | 81.3 | 277.3 | 322.2 | FAIL | 4.9 |
| deployments | 3.6 | 60.1 | 44.5 | 65.8 | 34.8 | 22.6 | 57.4 | 57.2 | 148.1 | 604.7 | 457.7 | 641.3 | 294.7 | 114.9 | 177.0 | 117.7 | 369.2 | 356.9 | FAIL | 23.3 |

### Tree: ns per stream (batch inputs)

| input | libyaml document | libfyaml fy_document | rapidyaml Tree | yaml-cpp Node | saphyr Yaml | yaml-rust2 Yaml | yaml.v4 Node | yaml.v3 Node | goccy ast | SnakeYAML Engine compose | SnakeYAML compose | Jackson JsonNode | YamlDotNet YamlStream | PyYAML compose (C) | PyYAML compose | ruamel.yaml round-trip | js-yaml AST | yaml Document | zig-yaml | YamlBeef YamlDocument |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C | C | C++ | C++ | Rust | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Zig | Beef |
| workflows | 26457 | 34457 | 6208 | 153012 | FAIL | 29173 | 77896 | 114012 | FAIL | 54127 | 47254 | 46225 | 52474 | 126555 | 2136919 | 4176087 | 34422 | 336595 | FAIL | 12092 |
| small | 6452 | FAIL | 1760 | 33439 | FAIL | 7910 | 20537 | 21142 | FAIL | 15913 | 15109 | FAIL | 14303 | 62123 | 838040~ | 1544440~ | 11196 | 99199 | FAIL | 2640 |

### Tree: schema matched (inputs where YAML 1.1 and 1.2 Core differ)

| input | libyaml document | libfyaml fy_document | rapidyaml Tree | yaml-cpp Node | saphyr Yaml | yaml-rust2 Yaml | yaml.v4 Node | yaml.v3 Node | goccy ast | SnakeYAML Engine compose | SnakeYAML compose | Jackson JsonNode | YamlDotNet YamlStream | PyYAML compose (C) | PyYAML compose | ruamel.yaml round-trip | js-yaml AST | yaml Document | zig-yaml | YamlBeef YamlDocument |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C | C | C++ | C++ | Rust | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Zig | Beef |
| ansible | text | text | text | text | FAIL | 1.2 Core | text | text | FAIL | text | text | FAIL | text | text | text | 1.2 Core | text | 1.2 Core | FAIL | text |

## 3. Native: YAML into the language's generic values

### Native: MB/s

| input | glaze generic | serde_yaml Value | yaml.v4 any | yaml.v3 any | goccy any | SnakeYAML Engine load | SnakeYAML load | Jackson Object | YamlDotNet object | PyYAML CSafeLoader | PyYAML SafeLoader | ruamel.yaml safe | js-yaml | yaml toJS | YAML::XS | YAML::PP | YAML::PP::LibYAML | lyaml (LuaJIT) | lyaml (Lua 5.5) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C++ | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Perl | Perl | Perl | Lua | Lua |
| k8s | 121.6 | 52.5 | 23.9 | 23.2 | 12.7 | 32.3 | 32.2 | 53.1 | 23.3 | 10.1 | 0.90 | 5.40 | 53.6 | 6.90 | 72.6 | 0.70~ | 4.20 | 8.40 | 6.00 |
| openapi | 100.2 | 36.3 | 20.6 | 20.7 | 10.4 | 23.2 | 24.7 | 41.5 | 16.9 | 7.40 | 0.80 | 3.90 | 40.8 | 5.00 | 50.0 | 0.50~ | 3.20 | 6.10 | 4.30 |
| helm | 301.6 | 73.2 | 23.4 | 37.1 | 23.6 | 55.9 | 59.5 | FAIL | 21.3 | 21.0 | 1.30 | 9.90 | 98.9 | 7.30 | 103.6 | 0.95 | 7.40 | 13.9 | 11.6 |
| compose | 87.0 | 24.3 | 15.4 | 11.8 | 8.90 | 17.8 | 18.6 | 26.1 | 2.80 | 5.40 | 0.50 | 2.50 | 28.3 | 3.20 | 39.1 | 0.30 | 2.10 | FAIL | FAIL |
| ansible | 78.0 | FAIL | FAIL | FAIL | FAIL | 18.6 | 19.4 | FAIL | FAIL | 5.80 | 0.60 | 2.80 | 29.9 | 3.30 | FAIL | 0.30 | 2.20 | 3.50 | 2.90 |
| workflows | FAIL | 46.2 | 15.8 | 16.0 | FAIL | 34.8 | 38.2 | 46.0 | FAIL | 12.0 | 1.00 | 4.90 | 56.1 | 6.20 | 69.4 | 0.60 | 4.30 | 7.10 | 6.00 |
| config | FAIL | 35.0 | 16.8 | 17.1 | FAIL | 19.4 | 19.4 | FAIL | FAIL | 5.90 | 0.70~ | 2.40 | 24.3 | 4.00 | 40.9 | 0.40~ | 3.00 | 6.00 | 4.60 |
| flow | 51.4 | 26.9 | 10.1 | 10.0 | 6.80 | 13.2 | 13.9 | FAIL | FAIL | 4.10 | 0.50~ | 1.80 | 27.1 | 2.30 | 23.0 | 0.20~ | 1.90 | 4.10 | 3.30 |
| text | 164.3 | 64.3 | 42.4 | 30.2 | 12.8 | 49.3 | 53.7 | FAIL | 14.6 | 28.6 | 1.80 | 15.8 | 73.2 | 18.6 | 86.0 | 1.30 | 14.5 | 24.4 | 18.4 |
| anchors | 7.30 | 14.2 | 5.60 | 6.50 | FAIL | 16.5 | 17.4 | FAIL | FAIL | 5.90 | 0.60 | 2.70 | 21.1 | 2.50 | 33.1 | 0.30~ | 2.10 | 4.10 | 3.10 |
| multidoc | FAIL | 26.9 | 9.30 | 11.2 | FAIL | 18.0 | 17.8 | FAIL | FAIL | 5.70 | 0.60 | 2.40 | 26.4 | 3.20 | 33.6 | 0.30~ | 2.30 | 4.30 | 3.40 |
| deep | FAIL | 39.8 | 14.1 | 13.1 | FAIL | 20.0 | 21.3 | FAIL | FAIL | 6.70 | 0.70 | 3.30 | 40.3 | 4.80 | 48.7 | 0.50 | 2.70 | 5.60 | 4.50 |
| small | FAIL | 21.9 | 8.00 | 8.20 | FAIL | 12.9 | 13.7 | FAIL | FAIL | 3.80 | 0.50 | 1.10 | 18.9 | 2.40 | 27.2 | 0.20~ | 1.30 | 1.80 | 1.80 |
| deployments | 43.8 | 19.7 | 8.50 | 8.10 | 4.60 | 10.8 | 13.5 | 25.8 | FAIL | 4.20 | 0.40~ | 1.60 | 13.7 | 1.60 | 11.8 | 0.20~ | 1.30 | 3.10 | 2.40 |

### Native: peak RSS (MiB)

| input | glaze generic | serde_yaml Value | yaml.v4 any | yaml.v3 any | goccy any | SnakeYAML Engine load | SnakeYAML load | Jackson Object | YamlDotNet object | PyYAML CSafeLoader | PyYAML SafeLoader | ruamel.yaml safe | js-yaml | yaml toJS | YAML::XS | YAML::PP | YAML::PP::LibYAML | lyaml (LuaJIT) | lyaml (Lua 5.5) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C++ | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Perl | Perl | Perl | Lua | Lua |
| k8s | 11.7 | 22.4 | 41.2 | 39.2 | 102.4 | 661.4 | 804.1 | 641.5 | 153.0 | 47.4 | 55.4 | 48.3 | 214.5 | 285.2 | 20.9 | 108.6 | 103.0 | 14.1 | 10.3 |
| openapi | 11.3 | 28.9 | 47.3 | 47.0 | 102.4 | 790.6 | 784.1 | 615.8 | 191.9 | 52.8 | 65.9 | 54.0 | 218.1 | 329.7 | 20.2 | 120.3 | 100.8 | 12.8 | 11.0 |
| helm | 5.2 | 4.7 | 12.6 | 14.5 | 19.1 | 571.7 | 521.9 | FAIL | 57.6 | 19.8 | 20.5 | 22.8 | 104.9 | 175.2 | 10.8 | 23.3 | 20.3 | 7.6 | 4.0 |
| compose | 5.0 | 4.2 | 13.6 | 13.8 | 14.8 | 426.4 | 426.1 | 615.1 | 56.6 | 17.3 | 17.1 | 19.6 | 95.2 | 163.6 | 10.4 | 17.7 | 17.7 | FAIL | FAIL |
| ansible | 5.2 | FAIL | FAIL | FAIL | FAIL | 583.6 | 507.0 | FAIL | FAIL | 17.9 | 17.4 | 20.8 | 127.4 | 171.2 | FAIL | 23.3 | 22.4 | 6.5 | 3.6 |
| workflows | FAIL | 6.0 | 14.4 | 14.5 | FAIL | 636.2 | 619.2 | 664.6 | FAIL | 19.4 | 19.0 | 23.7 | 98.5 | 139.0 | 12.1 | 17.1 | 17.4 | 8.3 | 6.7 |
| config | FAIL | 34.1 | 61.3 | 58.7 | FAIL | 795.1 | 777.6 | FAIL | FAIL | 77.2 | 101.9 | 81.1 | 272.4 | 397.8 | 22.6 | 197.8 | 136.5 | 18.9 | 15.2 |
| flow | 12.7 | 29.2 | 120.4 | 43.2 | 156.3 | 781.3 | 826.9 | FAIL | FAIL | 55.3 | 69.8 | 57.6 | 265.9 | 406.7 | 23.9 | 266.6 | 150.3 | 17.0 | 13.9 |
| text | 7.4 | 8.7 | 18.6 | 18.3 | 38.4 | 396.0 | 723.5 | FAIL | 120.2 | 30.4 | 33.9 | 38.9 | 180.2 | 227.7 | 13.0 | 61.1 | 32.0 | 9.4 | 7.4 |
| anchors | 23.9 | 41.4 | 40.4 | 40.4 | FAIL | 652.8 | 638.4 | FAIL | FAIL | 28.9 | 30.5 | 32.1 | 253.4 | 289.5 | 18.3 | 141.3 | 101.9 | 13.5 | 11.1 |
| multidoc | FAIL | 12.6 | 18.6 | 18.7 | FAIL | 650.1 | 654.0 | FAIL | FAIL | 28.6 | 29.2 | 36.7 | 246.9 | 266.7 | 17.7 | 133.7 | 96.0 | 13.5 | 10.9 |
| deep | FAIL | 15.0 | 24.9 | 24.8 | FAIL | 345.3 | 780.3 | FAIL | FAIL | 33.1 | 38.4 | 36.0 | 192.6 | 249.9 | 14.5 | 50.7 | 52.2 | 9.5 | 6.6 |
| small | FAIL | 17.6 | 14.5 | 14.8 | FAIL | 631.2 | 629.9 | FAIL | FAIL | 28.9 | 27.2 | 40.9 | 198.6 | 199.0 | 20.4 | 26.7 | 26.9 | 13.9 | 8.6 |
| deployments | 14.5 | 23.3 | 32.3 | 31.5 | 149.7 | 639.2 | 625.7 | 639.7 | FAIL | 36.2 | 40.1 | 45.1 | 267.4 | 253.1 | 27.7 | 209.5 | 178.1 | 17.9 | 14.6 |

### Native: ns per stream (batch inputs)

| input | glaze generic | serde_yaml Value | yaml.v4 any | yaml.v3 any | goccy any | SnakeYAML Engine load | SnakeYAML load | Jackson Object | YamlDotNet object | PyYAML CSafeLoader | PyYAML SafeLoader | ruamel.yaml safe | js-yaml | yaml toJS | YAML::XS | YAML::PP | YAML::PP::LibYAML | lyaml (LuaJIT) | lyaml (Lua 5.5) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C++ | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Perl | Perl | Perl | Lua | Lua |
| workflows | FAIL | 46306 | 135879 | 134139 | FAIL | 61468 | 56046 | 46514 | FAIL | 179156 | 2179844 | 441468 | 38139 | 348046 | 30850 | 3438260 | 502428 | 299896 | 359277 |
| small | FAIL | 11103 | 30438 | 29727 | FAIL | 18844 | 17823 | FAIL | FAIL | 63833 | 538657 | 218458 | 12918 | 103159 | 8960 | 1097209~ | 187795 | 137209 | 132286 |

### Native: schema matched (inputs where YAML 1.1 and 1.2 Core differ)

| input | glaze generic | serde_yaml Value | yaml.v4 any | yaml.v3 any | goccy any | SnakeYAML Engine load | SnakeYAML load | Jackson Object | YamlDotNet object | PyYAML CSafeLoader | PyYAML SafeLoader | ruamel.yaml safe | js-yaml | yaml toJS | YAML::XS | YAML::PP | YAML::PP::LibYAML | lyaml (LuaJIT) | lyaml (Lua 5.5) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C++ | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Perl | Perl | Perl | Lua | Lua |
| ansible | 1.2 Core | FAIL | FAIL | FAIL | FAIL | 1.2 Core | 1.1 | FAIL | FAIL | 1.1 | 1.1 | 1.2 Core | 1.2 Core | 1.2 Core | FAIL | 1.2 Core | 1.2 Core | 1.1 | 1.1 |

## 4. Typed: YAML into known structs (the Deployment model)

### Typed: MB/s

| input | rapidyaml | yaml-cpp convert | glaze | serde_yaml | serde-saphyr | yaml.v4 | yaml.v3 | goccy | SnakeYAML | Jackson databind | YamlDotNet | YamlBeef [YamlObject] |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C++ | C++ | C++ | Rust | Rust | Go | Go | Go | Java | Java | C# | Beef |
| deployments | 119.7 | 7.40 | 77.0 | 31.6 | 14.6 | 12.6 | 12.0 | 6.10 | 15.7 | 24.5 | 8.90 | 85.6 |

### Typed: peak RSS (MiB)

| input | rapidyaml | yaml-cpp convert | glaze | serde_yaml | serde-saphyr | yaml.v4 | yaml.v3 | goccy | SnakeYAML | Jackson databind | YamlDotNet | YamlBeef [YamlObject] |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C++ | C++ | C++ | Rust | Rust | Go | Go | Go | Java | Java | C# | Beef |
| deployments | 45.1 | 68.1 | 12.0 | 10.0 | 10.5 | 17.1 | 16.2 | 143.8 | 643.6 | 636.9 | 92.1 | 24.4 |

## 5. Emit: an existing tree/object to YAML text

### Emit: MB/s of output

| input | libyaml | libfyaml | rapidyaml | yaml-cpp | glaze | saphyr | yaml-rust2 | serde_yaml | yaml.v4 | yaml.v3 | goccy | SnakeYAML Engine | SnakeYAML | Jackson | YamlDotNet | PyYAML (C) | PyYAML | ruamel.yaml safe | js-yaml | yaml | YAML::XS | YAML::PP | YAML::PP::LibYAML | lyaml (LuaJIT) | lyaml (Lua 5.5) | YamlBeef |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C | C | C++ | C++ | C++ | Rust | Rust | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Perl | Perl | Perl | Lua | Lua | Beef |
| k8s | 226.7 | 145.3 | 1760.5 | 17.6 | 275.4 | 130.4 | 126.0 | 120.7 | 26.1 | 41.3 | 10.5 | 6.90 | 14.2 | 38.6 | 53.0 | 9.90 | 1.60 | 2.25 | 20.8 | 7.00 | 18.3 | 1.30 | 2.20 | FAIL | FAIL | 277.6 |
| openapi | 139.6 | 90.6 | 1073.1 | 8.20 | 209.9 | 90.7 | 127.7 | 60.6 | 12.0 | 17.8 | 8.20 | 8.40 | 14.3 | FAIL | 46.7 | 8.10 | 1.30 | 2.70 | 24.3 | 9.20 | 35.2 | 0.90 | 2.30 | FAIL | FAIL | 284.1 |
| helm | 104.3 | 130.5 | 616.0 | 7.30 | 290.2 | FAIL | 153.5 | 57.0 | 8.60 | 9.50 | 6.00 | 6.20 | 13.3 | FAIL | 38.8 | 5.10 | 0.85 | 1.60 | 17.5 | 5.80 | 26.3 | 0.50 | 1.40 | FAIL | FAIL | 185.1 |
| compose | 101.4 | 136.0 | 633.4 | 7.20 | 262.9 | FAIL | 145.9 | 52.1 | 9.10 | 14.0 | 7.95 | 6.30 | 12.3 | 33.5 | 36.3 | 5.20 | 0.80 | 1.60 | 15.7 | 5.70 | 28.2 | 0.55 | 1.30 | FAIL | FAIL | 166.9 |
| ansible | 95.3 | 131.4 | 619.8 | 7.00 | FAIL | FAIL | 143.5 | FAIL | FAIL | FAIL | FAIL | 6.30 | 12.9 | FAIL | 36.4 | 5.60 | 0.85 | 1.80 | 17.3 | 6.20 | FAIL | 0.60 | 1.30 | 4.70 | 3.60 | 175.4 |
| workflows | 98.6 | 97.2 | 691.4 | 7.10 | FAIL | FAIL | 143.8 | 53.7 | 11.9 | FAIL | FAIL | 7.30 | 14.6 | 31.8 | 37.0 | 6.20 | 0.90 | 1.90 | 18.5 | 6.50 | 30.8 | 0.60 | 1.60 | 4.80 | 4.00 | 194.2 |
| config | 109.6 | FAIL | 655.3 | 9.40 | FAIL | FAIL | 141.8 | 61.0 | 15.8 | 24.3 | FAIL | 6.90 | 12.1 | FAIL | 46.6 | 6.20 | 1.20 | 1.80 | 16.7 | 8.60 | 27.1 | FAIL | FAIL | FAIL | FAIL | 182.1 |
| flow | 77.2 | 84.5 | 478.4 | 5.00 | 183.9 | 127.5 | 119.7 | 42.6 | 10.1 | 12.7 | FAIL | 4.60 | 9.00 | FAIL | 33.7 | 3.70 | 0.70 | 1.10 | 11.3 | 4.60 | 16.3 | FAIL | FAIL | FAIL | FAIL | 128.0 |
| text | FAIL | FAIL | FAIL | FAIL | 191.8 | 464.8 | 320.9 | 76.6 | FAIL | FAIL | FAIL | 23.7 | 24.7 | FAIL | 46.0 | 25.2 | 1.70 | 11.8 | 29.0 | FAIL | 74.9 | 3.00 | 7.00 | 22.6 | 18.5 | 258.3 |
| anchors | 94.9 | FAIL | 537.9 | 7.30 | 193.2 | FAIL | 141.3 | 55.0 | 13.7 | 21.4 | FAIL | 7.10 | 12.2 | FAIL | 40.9 | 6.30 | 0.90 | 2.00 | 15.3 | 5.90 | 22.2 | FAIL | FAIL | FAIL | FAIL | 152.9 |
| multidoc | 85.7 | FAIL | 465.6 | FAIL | FAIL | FAIL | 154.4 | 45.3 | 12.1 | 15.2 | FAIL | 6.80 | 12.0 | FAIL | 36.1 | 5.40 | 0.90 | 1.70 | 13.0 | 3.30 | 25.4 | FAIL | FAIL | FAIL | FAIL | 141.9 |

### Emit: peak RSS (MiB)

| input | libyaml | libfyaml | rapidyaml | yaml-cpp | glaze | saphyr | yaml-rust2 | serde_yaml | yaml.v4 | yaml.v3 | goccy | SnakeYAML Engine | SnakeYAML | Jackson | YamlDotNet | PyYAML (C) | PyYAML | ruamel.yaml safe | js-yaml | yaml | YAML::XS | YAML::PP | YAML::PP::LibYAML | lyaml (LuaJIT) | lyaml (Lua 5.5) | YamlBeef |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C | C | C++ | C++ | C++ | Rust | Rust | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Perl | Perl | Perl | Lua | Lua | Beef |
| k8s | 11.9 | 41.5 | 40.5 | 67.8 | 21.0 | 23.5 | 16.9 | 24.1 | 130.7 | 133.4 | 100.7 | 1712.4 | 682.6 | 301.5 | 161.2 | 57.0 | 67.2 | 60.5 | 265.4 | 268.8 | 35.9 | 123.4 | 116.9 | FAIL | FAIL | 17.0 |
| openapi | 12.2 | 36.1 | 38.3 | 70.6 | 20.2 | 22.9 | 15.9 | 32.4 | 153.2 | 125.5 | 105.0 | 2102.1 | 824.3 | FAIL | 191.1 | 69.5 | 93.8 | 77.0 | 256.9 | 257.2 | 33.9 | 130.6 | 115.2 | FAIL | FAIL | 17.0 |
| helm | 2.9 | 4.5 | 5.7 | 8.3 | 5.4 | FAIL | 4.1 | 4.8 | 16.5 | 16.4 | 16.5 | 599.0 | 287.2 | FAIL | 62.2 | 20.1 | 20.3 | 21.6 | 125.7 | 170.0 | 11.4 | 23.7 | 20.7 | FAIL | FAIL | 4.3 |
| compose | 2.5 | 3.5 | 5.2 | 6.6 | 4.9 | FAIL | 3.7 | 4.2 | 14.2 | 14.1 | 14.6 | 588.0 | 267.3 | 238.4 | 58.7 | 17.5 | 17.3 | 20.1 | 77.9 | 77.3 | 10.6 | 18.1 | 18.0 | FAIL | FAIL | 3.6 |
| ansible | 2.9 | 5.6 | 6.3 | 10.1 | FAIL | FAIL | 4.5 | FAIL | FAIL | FAIL | FAIL | 614.9 | 273.0 | FAIL | 65.4 | 18.5 | 18.2 | 22.9 | 80.8 | 98.1 | FAIL | 24.5 | 23.5 | 9.9 | 5.5 | 4.3 |
| workflows | 6.7 | 11.1 | 7.1 | 11.4 | FAIL | FAIL | 6.2 | 6.2 | 14.9 | FAIL | FAIL | 663.8 | 459.1 | 504.8 | 147.1 | 20.9 | 20.4 | 25.6 | 100.0 | 102.2 | 13.2 | 19.2 | 19.6 | 30.8 | 5.8 | 7.6 |
| config | 14.5 | FAIL | 40.7 | 98.2 | FAIL | FAIL | 19.0 | 35.8 | 194.5 | 140.1 | FAIL | 2127.9 | 768.1 | FAIL | 201.8 | 94.7 | 128.4 | 105.6 | 282.6 | 413.5 | 38.7 | FAIL | FAIL | FAIL | FAIL | 20.5 |
| flow | 14.1 | 53.7 | 64.5 | 105.1 | 19.1 | 43.1 | 31.9 | 35.1 | 214.2 | 185.1 | FAIL | 2110.0 | 820.6 | FAIL | 201.7 | 68.7 | 83.4 | 73.0 | 255.1 | 416.4 | 41.7 | FAIL | FAIL | FAIL | FAIL | 18.4 |
| text | FAIL | FAIL | FAIL | FAIL | 11.7 | 8.8 | 7.9 | 9.4 | FAIL | FAIL | FAIL | 799.6 | 346.0 | FAIL | 100.8 | 38.2 | 46.9 | 73.1 | 180.0 | FAIL | 17.0 | 65.7 | 37.2 | 13.9 | 13.6 | 9.9 |
| anchors | 10.6 | FAIL | 65.7 | 63.5 | 46.8 | FAIL | 46.7 | 49.5 | 432.3 | 421.1 | FAIL | 1689.5 | 655.2 | FAIL | 163.6 | 35.8 | 41.8 | 47.8 | 190.2 | 246.7 | 28.4 | FAIL | FAIL | FAIL | FAIL | 15.7 |
| multidoc | 11.9 | FAIL | 35.8 | FAIL | FAIL | FAIL | 12.8 | 13.6 | 113.0 | 97.5 | FAIL | 900.0 | 327.8 | FAIL | 168.2 | 35.0 | 38.1 | 49.8 | 190.0 | 287.3 | 27.4 | FAIL | FAIL | FAIL | FAIL | 18.2 |

## 6a. Round trip: parse + emit

### Round trip: MB/s

| input | libyaml | libfyaml | rapidyaml | yaml-cpp | glaze | saphyr | yaml-rust2 | serde_yaml | yaml.v4 | yaml.v3 | goccy | SnakeYAML Engine | SnakeYAML | Jackson | YamlDotNet | PyYAML (C) | PyYAML | ruamel.yaml safe | js-yaml | yaml | YAML::XS | YAML::PP | YAML::PP::LibYAML | lyaml (LuaJIT) | lyaml (Lua 5.5) | YamlBeef |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C | C | C++ | C++ | C++ | Rust | Rust | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Perl | Perl | Perl | Lua | Lua | Beef |
| k8s | 78.2 | 60.2 | 157.3 | 7.50 | 52.6 | 44.0 | 46.7 | 35.6 | 13.7 | 13.2 | 6.20 | 9.10 | 14.6 | 22.8 | 19.6 | 2.80 | 0.40~ | 1.90 | 15.4 | 3.20 | 21.1 | 0.40~ | 1.60 | FAIL | FAIL | 184.9 |
| openapi | 50.5 | 34.3 | 115.1 | 3.90 | 40.4 | 37.4 | 37.0 | 22.1 | 5.30 | 5.20 | 3.10 | 3.40 | 4.80 | FAIL | 7.45~ | 2.00 | 0.40~ | 1.10 | 10.5 | 2.20 | 9.70 | 0.30~ | 1.20 | FAIL | FAIL | 165.3 |
| helm | 125.4 | 123.0 | 333.7 | 13.4 | 169.7 | FAIL | 116.6 | 59.2 | 18.9 | 19.6 | 12.8 | 21.1 | 32.3 | FAIL | 50.2 | 11.8 | 1.10 | 4.70 | 47.7 | 6.00 | 55.7 | 0.70 | 3.80 | FAIL | FAIL | 376.2 |
| compose | 41.7 | 31.7 | 75.7 | 4.10 | 42.7 | FAIL | 28.9 | 17.6 | 7.00 | 7.30 | 4.20 | 5.00 | 7.50 | 13.0 | 13.9 | 2.50 | 0.30 | 1.10 | 10.8 | 2.00 | 16.7 | 0.20 | 0.80 | FAIL | FAIL | 107.3 |
| ansible | 42.5 | 26.6 | 86.5 | 4.10 | FAIL | FAIL | 30.0 | FAIL | FAIL | FAIL | FAIL | 4.80 | 7.60 | FAIL | 14.0 | 2.90 | 0.30 | 1.20 | 10.2 | 2.10 | FAIL | 0.20 | 0.80 | 2.20 | 1.60 | 100.5 |
| workflows | 70.3 | 44.2 | 268.9 | 7.20 | FAIL | FAIL | 58.1 | 31.9 | 12.1 | FAIL | FAIL | 10.1 | 15.6 | 24.7 | 24.5 | 5.70 | 0.60 | 2.20 | 20.5 | 3.80 | 32.7 | 0.40 | 1.50 | 3.40 | 3.10 | 206.1 |
| config | 40.2 | FAIL | 100.1 | 4.10 | FAIL | FAIL | 29.8 | 19.5 | 7.70 | 8.20 | FAIL | 4.80 | 6.60 | FAIL | 11.5 | 2.70 | 0.40~ | 1.30 | 10.2 | 2.40 | 14.6 | FAIL | FAIL | FAIL | FAIL | 98.0 |
| flow | 39.5 | 20.2 | 76.9 | 4.00 | 57.1 | 24.8 | 26.6 | 17.6 | 5.50 | 6.20 | FAIL | 4.10 | 5.90 | FAIL | 9.40 | 1.90 | 0.30~ | 0.70 | 6.80 | 1.40 | 8.25 | FAIL | FAIL | FAIL | FAIL | 74.3 |
| text | FAIL | FAIL | FAIL | FAIL | 130.4 | 100.9 | 86.5 | 34.7 | FAIL | FAIL | FAIL | 15.6 | 17.2 | FAIL | 27.5 | 12.6 | 0.80 | 6.50 | 20.2 | FAIL | 40.7 | 0.90 | 4.20 | 12.2 | 9.10 | 155.9 |
| anchors | 36.6 | FAIL | 116.8 | 4.00 | 8.20 | FAIL | 11.6 | 6.50 | 2.30 | 2.40 | FAIL | 4.90 | 6.80 | FAIL | 13.1 | 2.90 | 0.30~ | 1.20 | 8.10 | 1.30 | 10.6 | FAIL | FAIL | FAIL | FAIL | 76.5 |
| multidoc | 29.6 | FAIL | 71.1 | FAIL | FAIL | FAIL | 26.3 | 15.2 | 6.00 | 6.00 | FAIL | 4.60 | 6.20 | FAIL | 8.20 | 2.40 | 0.40~ | 1.10 | 6.70 | 1.50 | 13.9 | FAIL | FAIL | FAIL | FAIL | 75.7 |

### Round trip: peak RSS (MiB)

| input | libyaml | libfyaml | rapidyaml | yaml-cpp | glaze | saphyr | yaml-rust2 | serde_yaml | yaml.v4 | yaml.v3 | goccy | SnakeYAML Engine | SnakeYAML | Jackson | YamlDotNet | PyYAML (C) | PyYAML | ruamel.yaml safe | js-yaml | yaml | YAML::XS | YAML::PP | YAML::PP::LibYAML | lyaml (LuaJIT) | lyaml (Lua 5.5) | YamlBeef |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| *language* | C | C | C++ | C++ | C++ | Rust | Rust | Rust | Go | Go | Go | Java | Java | Java | C# | Python | Python | Python | JavaScript | JavaScript | Perl | Perl | Perl | Lua | Lua | Beef |
| k8s | 5.9 | 14.9 | 36.5 | 44.4 | 17.0 | 23.4 | 16.8 | 24.1 | 162.0 | 146.3 | 108.0 | 1711.2 | 858.3 | 637.5 | 217.9 | 59.5 | 68.3 | 67.8 | 273.4 | 335.2 | 35.7 | 121.6 | 116.5 | FAIL | FAIL | 9.3 |
| openapi | 5.1 | 8.0 | 35.5 | 46.2 | 17.7 | 22.9 | 15.9 | 32.7 | 178.0 | 144.8 | 104.7 | 2114.8 | 812.9 | FAIL | 214.4 | 70.4 | 95.2 | 81.4 | 264.4 | 375.3 | 33.8 | 129.1 | 115.1 | FAIL | FAIL | 8.1 |
| helm | 2.5 | 3.0 | 5.5 | 7.2 | 5.3 | FAIL | 4.1 | 4.8 | 17.0 | 16.9 | 18.3 | 622.1 | 313.4 | FAIL | 70.5 | 20.2 | 20.9 | 23.6 | 109.1 | 179.3 | 11.5 | 23.2 | 21.0 | FAIL | FAIL | 3.8 |
| compose | 2.3 | 2.8 | 5.2 | 5.7 | 4.9 | FAIL | 3.7 | 4.0 | 14.1 | 12.5 | 12.3 | 627.6 | 379.1 | 419.5 | 59.9 | 17.7 | 17.3 | 19.9 | 94.5 | 100.6 | 10.6 | 18.0 | 17.9 | FAIL | FAIL | 3.4 |
| ansible | 2.4 | 3.0 | 6.1 | 7.8 | FAIL | FAIL | 4.6 | FAIL | FAIL | FAIL | FAIL | 625.2 | 307.6 | FAIL | 80.9 | 18.5 | 18.2 | 20.6 | 130.6 | 138.3 | FAIL | 24.2 | 23.5 | 8.8 | 4.0 | 3.5 |
| workflows | 3.3 | 4.1 | 5.4 | 5.5 | FAIL | FAIL | 6.2 | 6.0 | 13.0 | FAIL | FAIL | 666.5 | 432.4 | 473.3 | 107.0 | 20.7 | 20.3 | 24.9 | 103.2 | 105.1 | 13.5 | 19.4 | 19.5 | 34.6 | 6.5 | 4.3 |
| config | 6.1 | FAIL | 36.8 | 64.1 | FAIL | FAIL | 19.2 | 36.3 | 213.6 | 166.1 | FAIL | 2121.9 | 848.4 | FAIL | 220.6 | 95.3 | 128.7 | 111.0 | 316.9 | 445.6 | 38.4 | FAIL | FAIL | FAIL | FAIL | 9.2 |
| flow | 4.7 | 9.8 | 62.0 | 61.2 | 15.3 | 43.1 | 32.3 | 33.4 | 215.1 | 210.8 | FAIL | 2133.4 | 843.0 | FAIL | 208.4 | 71.3 | 85.2 | 80.9 | 299.3 | 438.5 | 41.6 | FAIL | FAIL | FAIL | FAIL | 7.5 |
| text | FAIL | FAIL | FAIL | FAIL | 10.3 | 8.8 | 8.2 | 9.5 | FAIL | FAIL | FAIL | 815.3 | 365.2 | FAIL | 134.2 | 39.1 | 46.4 | 60.3 | 217.2 | FAIL | 16.6 | 64.5 | 37.0 | 14.6 | 11.6 | 6.4 |
| anchors | 4.2 | FAIL | 71.1 | 37.8 | 34.1 | FAIL | 47.3 | 49.5 | 470.0 | 484.3 | FAIL | 1719.1 | 659.7 | FAIL | 162.5 | 37.4 | 42.0 | 42.3 | 268.2 | 320.8 | 28.9 | FAIL | FAIL | FAIL | FAIL | 6.3 |
| multidoc | 4.0 | FAIL | 34.0 | FAIL | FAIL | FAIL | 12.9 | 13.5 | 126.3 | 119.8 | FAIL | 1697.0 | 637.7 | FAIL | 152.7 | 37.5 | 38.9 | 48.5 | 281.0 | 283.7 | 27.2 | FAIL | FAIL | FAIL | FAIL | 6.4 |

## 6b. Preserving round trip: comments and styles kept

### Preserving round trip: MB/s

| input | libfyaml | rapidyaml (styles, no comments) | goccy | ruamel.yaml round-trip | yaml Document | YamlBeef PreserveStyle |
|---|---:|---:|---:|---:|---:|---:|
| *language* | C | C++ | Go | Python | JavaScript | Beef |
| k8s | 42.0 | 153.4 | 12.7 | 0.30~ | 4.40 | 268.0 |
| openapi | 25.0 | 125.9 | FAIL | FAIL | 3.50 | 192.0 |
| helm | FAIL | 330.2 | 13.4 | 0.60 | 6.00 | 386.0 |
| compose | 22.2 | 74.6 | 8.40 | 0.20 | 2.20 | 135.0 |
| ansible | FAIL | 86.9 | FAIL | 0.20 | 2.40 | 130.8 |
| workflows | FAIL | 268.6 | FAIL | 0.30 | 4.20 | 236.9 |
| config | FAIL | 115.8 | FAIL | 0.20~ | 2.55 | 154.1 |
| text | FAIL | FAIL | FAIL | FAIL | FAIL | 328.4 |
| anchors | FAIL | 99.6 | FAIL | 0.20~ | 2.00 | 104.1 |

### Preserving round trip: peak RSS (MiB)

| input | libfyaml | rapidyaml (styles, no comments) | goccy | ruamel.yaml round-trip | yaml Document | YamlBeef PreserveStyle |
|---|---:|---:|---:|---:|---:|---:|
| *language* | C | C++ | Go | Python | JavaScript | Beef |
| k8s | 42.7 | 36.7 | 134.7 | 113.8 | 362.2 | 26.6 |
| openapi | 38.4 | 35.5 | FAIL | FAIL | 324.6 | 20.1 |
| helm | FAIL | 5.5 | 20.1 | 28.5 | 177.3 | 4.5 |
| compose | 3.8 | 5.2 | 12.8 | 19.1 | 151.4 | 3.8 |
| ansible | FAIL | 6.1 | FAIL | 22.9 | 170.3 | 4.7 |
| workflows | FAIL | 5.2 | FAIL | 33.3 | 143.4 | 4.5 |
| config | FAIL | 36.9 | FAIL | 218.7 | 434.1 | 23.5 |
| text | FAIL | FAIL | FAIL | FAIL | FAIL | 9.0 |
| anchors | FAIL | 71.1 | FAIL | 89.2 | 332.0 | 18.4 |

### Preserving round trip: output identical to the input

| input | libfyaml | rapidyaml (styles, no comments) | goccy | ruamel.yaml round-trip | yaml Document | YamlBeef PreserveStyle |
|---|---:|---:|---:|---:|---:|---:|
| *language* | C | C++ | Go | Python | JavaScript | Beef |
| k8s | no | no | no | no | no | yes |
| openapi | no | no | FAIL | FAIL | no | yes |
| helm | FAIL | no | no | no | no | yes |
| compose | no | no | no | no | no | yes |
| ansible | FAIL | no | FAIL | no | no | yes |
| workflows | FAIL | no | FAIL | no | no | yes |
| config | FAIL | no | FAIL | no | no | yes |
| text | FAIL | FAIL | FAIL | FAIL | FAIL | yes |
| anchors | FAIL | no | FAIL | no | no | yes |

## 8. Correctness: the YAML test suite (data-2022-01-17)

### Test suite: cases passed

| implementation | language | valid accepted | invalid rejected | event streams matched | crashes |
|---|---|---:|---:|---:|---:|
| libyaml | C | 257 / 308 | 78 / 94 | 252 / 257 | 0 |
| libfyaml | C | 308 / 308 | 94 / 94 | 308 / 308 | 0 |
| rapidyaml | C++ | 290 / 308 | 90 / 94 | no event API | 0 |
| yaml-cpp | C++ | 292 / 308 | 60 / 94 | no event API | 0 |
| glaze | C++ | 308 / 308 | 94 / 94 | no event API | 0 |
| saphyr | Rust | 308 / 308 | 94 / 94 | 307 / 308 | 0 |
| yaml-rust2 | Rust | 308 / 308 | 94 / 94 | 303 / 308 | 0 |
| serde_yaml | Rust | 255 / 308 | 78 / 94 | no event API | 0 |
| serde-saphyr | Rust | 305 / 308 | 93 / 94 | no event API | 0 |
| yaml.v4 | Go | 256 / 308 | 80 / 94 | no event API | 0 |
| yaml.v3 | Go | 250 / 308 | 79 / 94 | no event API | 0 |
| goccy | Go | 279 / 308 | 84 / 94 | no event API | 0 |
| SnakeYAML Engine | Java | 271 / 308 | 87 / 94 | 270 / 271 | 0 |
| SnakeYAML | Java | 250 / 308 | 77 / 94 | 245 / 250 | 0 |
| Jackson | Java | 244 / 308 | 85 / 94 | no event API | 0 |
| YamlDotNet | C# | 303 / 308 | 86 / 94 | 300 / 303 | 0 |
| PyYAML (C) | Python | 257 / 308 | 78 / 94 | 252 / 257 | 0 |
| PyYAML | Python | 254 / 308 | 80 / 94 | 249 / 254 | 0 |
| ruamel.yaml | Python | 270 / 308 | 80 / 94 | 264 / 270 | 0 |
| js-yaml | JavaScript | 308 / 308 | 94 / 94 | 308 / 308 | 0 |
| yaml | JavaScript | 307 / 308 | 92 / 94 | 307 / 307 | 0 |
| YAML::XS | Perl | 243 / 308 | 79 / 94 | no event API | 0 |
| YAML::PP | Perl | 300 / 308 | 90 / 94 | 300 / 300 | 0 |
| lyaml | Lua | 257 / 308 | 78 / 94 | 252 / 257 | 0 |
| zig-yaml | Zig | 78 / 308 | 65 / 94 | no event API | 0 |
| YamlBeef | Beef | 308 / 308 | 94 / 94 | 308 / 308 | 0 |

Load average 8.71 at the end; 0 measured cells never settled (`~`); run time 2 min.

## Notes

**Inputs** (gen-inputs.py has the details, sources and licenses; every input is valid YAML 1.2 and
YAML 1.1 alike):

- **Real-world:** **k8s**, 1.9 MB: Argo CD v3.5.3's install.yaml, 59 manifests (Apache-2.0).
  **openapi**, 1.5 MB: Twilio's API v2010 OpenAPI description (MIT). **helm**, 219 KB:
  kube-prometheus-stack's values.yaml, mostly comments (Apache-2.0). **compose**, 25 KB: 39
  docker/awesome-compose files in one stream (CC0). **ansible**, 79 KB: 127 documents from
  geerlingguy/ansible-for-devops (MIT); it uses yes/no, so YAML 1.1 and 1.2 Core resolve it
  differently. **workflows**, 388 KB: a batch of 173 actions/starter-workflows files (MIT).
- **Generated:** **config** 2.0 MB (block style, comments). **flow** 1.3 MB (indented JSON plus one-line
  flow mappings). **text** 1.0 MB (block scalars with every chomping indicator, explicit indentation
  and more-indented lines; multi-line plain and quoted scalars). **anchors** 1.0 MB (anchors and
  aliases). **multidoc** 1.0 MB (2,025 small documents). **deep** 0.5 MB (block nesting to depth 64,
  flow to 32). **small** 1.0 MB (a batch of 3,910 small files). **deployments** 1.5 MB (767
  Kubernetes-Deployment-like documents, the typed track's input).

**Check lines** (reference.py): events and text trees are counted over scalar text, and native values
over resolved values with aliases expanded. Libraries differ on YAML 1.1 and 1.2 resolution, so
reference.py prints a YAML 1.2 Core value line and, where it differs, a YAML 1.1 one (PyYAML's). A
harness passes on either. The generated inputs are written so the two agree. The "schema matched"
tables say which line each implementation matched on ansible, the one input where they differ. A
library that resolves some scalars one way and others the other way (1.2 booleans with 1.1 octal, for
example) matches neither line and FAILs that input. Emit, roundtrip and preserve parse the emitted
text again with the same library and compare that, so an emitter that changes a value FAILs.

**Implementations** (pinned in fetch.sh and the harness manifests; each harness's header comment says
exactly what its columns time):

- **C** (from source, -O3, generic x86-64):
  - libyaml 0.2.5.
    - tree = yaml_parser_load's document.
    - emit = re-emitting the input's recorded events, built with yaml_*_event_initialize on every run,
      because yaml_emitter_dump destroys the document it writes.
  - libfyaml 0.9.6 (v1.0.0-beta2 is a prerelease and has the same parser bug).
    - Its CMake build adds its own -O2.
    - preserve uses FYPCF_PARSE_COMMENTS and FYECF_OUTPUT_COMMENTS, both marked experimental.
- **C++:**
  - rapidyaml 0.16.0, the single-header release.
    - One reused Parser and a new Tree per stream.
    - typed reads the Tree into structs.
    - preserve keeps scalar and flow styles but drops comments.
  - yaml-cpp 0.9.0: EventHandler, Node (LoadAll), Emitter, and typed through as<T>/convert<>.
  - Glaze v9.0.0 (header-only, C++23), its YAML reader and writer (`glaze/yaml.hpp`).
    - native = `glz::generic` (doubles, strings, bools, ordered maps); typed = the Deployment structs
      through `glz::meta` reflection; emit = `write_yaml` of every document after a `---`.
    - Its reader takes one document: it stops at the next `---` and reports how far it read
      (`error_ctx::count`), so the harness reads a stream document by document from that offset,
      stepping over a `...` line. Its docs list no multi-document streams and no merge keys.
    - No event API and no style-keeping tree: events, tree and preserve are n/a; the suite is
      accept/reject through the generic reader.
- **Rust 1.98.1:**
  - saphyr 0.1.0 and saphyr-parser 0.1.0. Yaml resolves scalars, so the tree prints a value line.
  - yaml-rust2 0.13.0.
  - serde_yaml 0.9.34+deprecated (archived; a legacy baseline built on unsafe-libyaml).
  - serde-saphyr 1.3.0 (typed only; it parses with its own granit-parser).
- **Go 1.27.1:**
  - go.yaml.in/yaml/v4 v4.0.0-rc.6 (Loader/Dumper with WithV4Defaults).
  - gopkg.in/yaml.v3 v3.0.1 (legacy baseline).
  - goccy/go-yaml v1.19.2. Its tree is the typed AST; preserve = ParseComments + File.String().
  - None of the three has a public event API.
- **Java** (OpenJDK 27; input decoded to a String outside the timing, except Jackson, which decodes
  the bytes itself):
  - SnakeYAML Engine 3.2: its CoreSchema is set for load and dump (its default is the JSON schema).
  - SnakeYAML 2.7.
  - Raised limits for both: the 50-alias limit for collections, SnakeYAML's nesting depth of 50 and
    the 3 MB code-point limit. With their defaults they reject anchors (and SnakeYAML rejects deep).
  - Jackson 3.2.3 YAML, running on the SnakeYAML Engine 3.0.1 it is built against.
    - It reads through YAMLAnchorReplayingFactory, its own alias-expanding factory; the plain
      YAMLMapper turns `*x` into the string "x".
    - tree = JsonNode, native = Object, typed = POJOs.
- **C#** (.NET 10): YamlDotNet 18.1.0.
  - Parser for events, YamlStream for the tree.
  - native = Deserializer into object with WithAttemptingUnquotedStringTypeDeserialization (without
    it every scalar stays a string).
  - emit/roundtrip = YamlStream.Save with assignAnchors: false. The default anchors every scalar equal
    to another and writes output its own parser rejects.
- **Python 3.14** (input decoded outside the timing):
  - PyYAML 6.0.3. The wheel bundles LibYAML 0.2.5: (C) = CParser/CSafeLoader/CSafeDumper, the others
    are pure Python.
  - ruamel.yaml 0.19.1 with ruamel.yaml.clib 0.2.15.
    - safe = typ='safe', with the C parser and emitter.
    - round-trip = the default YAML() with preserve_quotes; its CommentedMap tree counts in the tree
      track.
    - parse = the pure-Python round-trip parser's events.
- **JavaScript** (Node 26.10.0):
  - js-yaml 5.4.2, a rewrite with an event API (parseEvents) and an AST (eventsToAst).
  - yaml (eemeli) 2.9.1.
    - Document = parseAllDocuments; native = toJS with no alias-count limit (the default of 100
      rejects anchors).
    - emit = YAML.stringify of the JS values; preserve = Document.toString.
    - Its Lexer/Parser give a concrete syntax tree, not events, so there is no events column.
- **Perl 5.42:**
  - YAML::XS v0.910.0 (bundles LibYAML 0.2.5).
  - YAML::PP v0.41.0 (pure Perl, Core schema).
  - YAML::PP::LibYAML 0.005 with YAML::LibYAML::API v0.14.0.
- **Lua:** lyaml 6.2.9 against the pinned libyaml, on LuaJIT 2.1 and on Lua 5.5.1.
  - lyaml's compatibility code stops at Lua 5.4; the 5.5 build defines lua_objlen and lua_strlen as
    lua_rawlen.
  - YAML 1.1 resolution.
- **Zig 0.16.0:** zig-yaml at main e5cf8ac (0.3.0-dev; the 0.2.0 tag does not build with Zig 0.16).
  - Typed is n/a: its struct mapping cannot express string-keyed maps.
- **Beef:** no YAML parser written in Beef exists (docs/implementation-survey.md). The only hit,
  beef-wrap/libyaml-beef, binds libyaml with a broken ABI and is not a Beef implementation. YamlBeef
  (this repository; BeefBuild 0.43.6, Release, `beef/`, built by `build.sh beef`) has the events
  (`YamlReader`: every event, each value decoded, every check on), tree (`YamlStream.Read`: every
  document into a `YamlDocument`, duplicate keys checked as values; one stream read again per run) and
  suite columns, measured with `ONLY='YamlBeef.*'`; plot.py makes them the baselines. Its emit, round
  trip, preserve and typed columns come with its later phases.

**Why cells fail** (every input is valid; FAIL = rejected, crashed, or a check that differs. Each was
traced to the library, not the harness):

- **libfyaml 0.9.6** rejects a valid empty sequence item at its parent key's indentation followed by
  a dedent of more than one level (`a:\n  b:\n  -\nd: 1\n`). This hits config, anchors, multidoc, deep
  and small. deep also exceeds its default maximum depth of 64. Its emitter adds a newline to `>+`
  scalars (text). Its comment-preserving output does not parse for helm and ansible and is wrong for
  workflows.
- **yaml-cpp:**
  - Drops one trailing line break of `>+` folded scalars (text).
  - LoadAll stops at the first `--- null` document (multidoc: 1,842 of 2,025 documents).
- **Glaze v9.0.0:**
  - Rejects a plain scalar that starts with `~` followed by more text (`path: ~/.cabal`, a string):
    workflows. Its writer emits such strings plain, so emit and roundtrip of ansible
    (`dest: ~/kube-flannel-vagrant.yml`) write text its own reader rejects.
  - Rejects a comment line between a bare `-` and the item's block mapping (`-\n  # c\n  k: v\n`;
    `- # c` on the dash line is fine): config, multidoc and small.
  - deep exceeds its maximum recursion depth.
- **saphyr 0.1.0** reads an empty value (`key:`) as the string "" instead of null, which hits every
  input with an empty value.
- **serde_yaml** reads `True` as a string (ansible).
- **yaml.v4, yaml.v3 and goccy** resolve booleans the 1.2 way but `0644` as 1.1 octal (ansible,
  native).
- **goccy:**
  - Its parser turns a null sequence item followed by a sibling key into a mapping (anchors, config,
    deep, multidoc, small).
  - Its parser folds comment lines inside a multi-line plain scalar into the value (workflows).
  - Its emitter writes floats like 5e+14 without a decimal point, which it reads back as strings.
  - Its emitter writes text.yaml in a form its own parser rejects.
- **Jackson 3.2.3 YAML:**
  - SnakeYAML Engine 3.0.1 throws IndexOutOfBoundsException when a surrogate pair straddles its
    1024-character buffer (flow, anchors, multidoc; openapi and deployments on re-reading emitted
    text).
  - The anchor-replaying parser takes any `<<` scalar, even a quoted value, as a merge key (config,
    text, deep, small).
  - It resolves only lowercase true/false/null, so `~`, `True` and `0x1F` stay strings (helm,
    ansible).
- **YamlDotNet native** turns fractions into 32-bit floats (every input with fractions) and leaves
  `0o17` a string.
- **YAML::XS** treats only lowercase true/false as booleans (ansible).
- **lyaml:**
  - Its sexagesimal regex is looser than YAML 1.1's: `80:80` becomes 4880 (compose).
  - It dumps every empty table as `[]` (emit/roundtrip on every input with an empty mapping).
- **zig-yaml** has no block scalars, anchors, empty values or `\t` escapes and fails every input.
- **Emitters that change what they write**, on the text input:
  - libyaml and PyYAML (C): folded scalars with more-indented or tab lines.
  - rapidyaml: folded continuation lines without indentation.
  - yaml.v4: a block scalar its scanner rejects.
  - yaml.v3: output that cannot be read back (also workflows).
  - eemeli/yaml: re-folds more-indented lines wrongly.
  - YAML::PP writes floats of 1e15 and above as `6e+19.0` or `'1.5e+15'`, so they read back as strings
    (config, flow, anchors, multidoc, deep, small).
- **Emitters that change what they write**, on the deep input:
  - SnakeYAML and pure-Python PyYAML write stray `\ ` escapes when they fold long double-quoted
    strings at deep indentation; SnakeYAML Engine fails the same input too.
  - rapidyaml's own parser rejects its emitted text (max depth).
  - eemeli/yaml writes `undefined` into a string.
- **Preserving round trips:** none is byte-identical on any input; every library re-indents or
  respaces.
  - ruamel.yaml collapses two spaces after a period when it re-folds (openapi).

**Correctness track** (suite.py): "event streams matched" counts valid cases whose events equal
test.event line for line. Only implementations with an event API have that column. saphyr-parser's
and yaml-rust2's events give anchors as numbers and say neither whether a collection is in flow style
nor whether a document marker is explicit. Their suite adapter rebuilds those details from the source
text, so their event counts are a lower bound on the libraries' real conformance.

**Not included:**
- go-yaml events (internal parser).
- eemeli/yaml events (concrete syntax tree, not events).
- zig-yaml typed (above).
- libyaml-beef (not a Beef implementation).
- Languages without a toolchain here: Ruby (Psych), PHP (symfony/yaml, ext-yaml), Swift (Yams), Dart
  (package:yaml), Scala/Clojure (beyond the Java libraries), Elixir/Erlang (yamerl, yaml_elixir), R
  (yaml), Haskell (HsYAML), Nim (NimYAML), D (dyaml).

**Peak RSS** is the whole process (runtime, the input and garbage the collector has not yet
reclaimed), so for the JVM and .NET it mostly reflects heap sizing.
