#!/usr/bin/env bash
#
# mayhem/build.sh — build this repo's go-fuzz harness(es) as sanitized libFuzzer
# binaries (OSS-Fuzz Go path: go-fuzz-build -libfuzzer + clang link). EDIT per repo.
#
# Runs inside the commit image (GO mayhem/Dockerfile) as `mayhem` in /mayhem.
# GOROOT/GOPATH/GOMODCACHE are pinned by the Dockerfile ENV (under /opt/toolchains —
# absolute, $HOME-independent).
#
# AIR-GAPPED CONTRACT (SPEC §6.5): the PATCH tier re-runs THIS script OFFLINE.
#   - This FIRST build (in CI, online) populates the module cache under $GOMODCACHE.
#   - The module cache doubles as a FILE PROXY at $GOMODCACHE/cache/download. We set
#     GOPROXY to that file proxy FIRST, network LAST: the offline re-run resolves
#     entirely from the cache, and the network fallback only fills cache-misses on
#     this first online build. -mod=mod lets go-fuzz-build's `go get` of go-fuzz-dep
#     update go.mod from the cache. (GOPROXY=off is NOT enough — it blocks reading
#     the version list from the cache, which `go get` needs.)
#   - For a FULLY self-contained tree instead: `go mod vendor` and build -mod=vendor.
set -euo pipefail

[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
# OSS-Fuzz Go path is ASan-only for the libFuzzer link (keep ASan regardless of base default).
: "${SANITIZER_FLAGS=-fsanitize=address}"
: "${MAYHEM_JOBS:=$(nproc)}"
export CC CXX LIB_FUZZING_ENGINE SANITIZER_FLAGS MAYHEM_JOBS
# DWARF < 4 (SPEC §6.2 item 10); the shim is the first CU.
: "${GO_DEBUG_FLAGS:=-g -gdwarf-3}"

# Resolve modules offline-first from the in-image cache; network only as a fallback.
# $(go env GOMODCACHE) reads the pinned ENV, so it is correct under ANY $HOME.
export GOFLAGS="${GOFLAGS:--mod=mod}"
export GOPROXY="${GOPROXY:-file://$(go env GOMODCACHE)/cache/download,https://proxy.golang.org,direct}"

cd "$SRC"
go version

# go-fuzz-build needs the go-fuzz-dep package on the module graph. With -mod=mod +
# the file-proxy GOPROXY this resolves from the cache offline (no-op if already present).
go get github.com/dvyukov/go-fuzz/go-fuzz-dep

# target | package dir (relative to the module root) | go-fuzz entry point
TARGETS="
cdn_fuzz|supernode/daemon/mgr/cdn|Fuzz
uploader_fuzz|dfget/core/uploader|FuzzParseParams
uploader_params_fuzz|dfget/core/uploader|FuzzParseParamsSplit
range_fuzz|mayhem/harness|FuzzRange
rate_fuzz|mayhem/harness|FuzzRate
bitmap_fuzz|mayhem/harness|FuzzBitmap
filter_fuzz|mayhem/harness|FuzzFilter
nodes_fuzz|mayhem/harness|FuzzNodes
apirequest_fuzz|mayhem/harness|FuzzAPIRequest
dfdaemon_config_fuzz|mayhem/harness|FuzzDfdaemonConfig
config_file_fuzz|mayhem/harness|FuzzConfigFile
netutils_fuzz|mayhem/harness|FuzzNetutils
"

mkdir -p "$SRC/mayhem-build"

# Harness code for unexported functions lives under mayhem/overlay/ and is copied into the package
# only while it is built (go-fuzz-build type-checks files from disk, so Go's -overlay does not work),
# so no upstream directory keeps a new file.
INJECT="$SRC/dfget/core/uploader/mayhem_params_fuzz.go"
trap 'rm -f "$INJECT"' EXIT
cp "$SRC/mayhem/overlay/uploader_params.go.txt" "$INJECT"

# NOTE: with go-fuzz@$GO_FUZZ_VERSION on Go >= 1.26 the generated archive already defines
# LLVMFuzzerInitialize (a cgo export wrapper that waits for the Go runtime), so the template's
# go_runtime_ready.c shim would be a duplicate symbol and is not linked. A DWARF-3 anchor CU and the
# LeakSanitizer-off hook are linked first instead.
ANCHOR_O="$SRC/mayhem-build/dwarf3_cu.o"
$CC $GO_DEBUG_FLAGS -c "$SRC/mayhem/dwarf3_cu.c" -o "$ANCHOR_O"
LSAN_O="$SRC/mayhem-build/lsan_off.o"
$CXX $SANITIZER_FLAGS $GO_DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$LSAN_O"
export CGO_CFLAGS="${CGO_CFLAGS:-} $GO_DEBUG_FLAGS"

for line in $TARGETS; do
  IFS='|' read -r TARGET HARNESS_DIR FUNC <<<"$line"
  echo "=== building $TARGET ($HARNESS_DIR $FUNC) ==="
  (
    cd "$SRC/$HARNESS_DIR"
    go-fuzz-build -libfuzzer -func "$FUNC" -o "$SRC/mayhem-build/$TARGET.a"
  )
  # Link the shim + go-fuzz archive into a libFuzzer binary with clang (ASan).
  $CXX $SANITIZER_FLAGS $LIB_FUZZING_ENGINE $GO_DEBUG_FLAGS "$ANCHOR_O" "$LSAN_O" \
      "$SRC/mayhem-build/$TARGET.a" -o "/mayhem/$TARGET"
  # No `grep -q`: under pipefail nm would die of SIGPIPE.
  nm "/mayhem/$TARGET" | grep ' T LLVMFuzzerInitialize$' >/dev/null \
    || { echo "build.sh: LLVMFuzzerInitialize init-ordering shim missing from /mayhem/$TARGET" >&2; exit 1; }
  echo "built /mayhem/$TARGET"
done

# The functional tests (`go test`) compile on demand in mayhem/test.sh with the project's normal flags;
# pre-compile them here so the module cache holds their dependencies for the offline re-run.
# Same package list test.sh runs (kept in sync by reading it from there).
go test -p 1 -count=1 -run XXX_NONE $(sed -n 's/^PKGS="\(.*\)"$/\1/p' mayhem/test.sh) >/dev/null

# (EDIT) Build the project's TEST suite too, with NORMAL flags (a clean build) so
# mayhem/test.sh only RUNS it. Go's own `go test` compiles on demand; if you want a
# pre-built runner, `go test -c` the relevant packages here and stash the binaries.
echo "build.sh complete"
