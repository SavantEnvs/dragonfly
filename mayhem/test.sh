#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# RUN the project's own unit tests (known-answer tests of the parsers the fuzz targets exercise).
# Same offline-first module resolution as build.sh.
export GOFLAGS="${GOFLAGS:--mod=mod}"
export GOPROXY="${GOPROXY:-file://$(go env GOMODCACHE)/cache/download,https://proxy.golang.org,direct}"

# Every package with tests that runs hermetically inside the image (the cobra, viper, rbtree, gomock,
# gostub and gorilla/schema modules are downloaded into the module cache by build.sh's online pre-compile
# of this same list, so the offline re-run finds them). Left out, with the reason:
#  * ./test                 end-to-end suite: needs built dfget/dfdaemon/supernode binaries and a live cluster
#  * ./supernode/daemon/mgr/preheat  TestParseLayers pulls a manifest from a public registry (network)
#  * ./hack/boilerplate     licence-header checker for the repo's source tree, not product code
PKGS="./client ./dfdaemon/config ./dfdaemon/proxy ./dfdaemon/seed ./dfget/config ./dfget/core/api ./dfget/core/downloader ./dfget/core/helper ./dfget/core/uploader ./dfget/types ./pkg/algorithm ./pkg/atomiccount ./pkg/bitmap ./pkg/certutils ./pkg/constants ./pkg/dflog ./pkg/digest ./pkg/errortypes ./pkg/fileutils ./pkg/httputils ./pkg/netutils ./pkg/pool ./pkg/protocol/http ./pkg/queue ./pkg/rangeutils ./pkg/rate ./pkg/ratelimiter ./pkg/stringutils ./pkg/syncmap ./pkg/util ./supernode/config ./supernode/daemon/mgr/dfgettask ./supernode/daemon/mgr/peer ./supernode/daemon/mgr/progress ./supernode/daemon/util ./supernode/httpclient ./supernode/plugins ./supernode/server/api ./supernode/store ./cmd/dfdaemon/app ./cmd/dfget/app ./cmd/supernode/app ./dfget/core ./dfget/core/downloader/back_downloader ./dfget/core/downloader/p2p_downloader ./dfget/core/regist ./dfget/locator ./pkg/hashcircler ./supernode/daemon/mgr/cdn ./supernode/daemon/mgr/scheduler ./supernode/daemon/mgr/task ./supernode/server"
OUT="$(mktemp)"
go test -p 1 -count=1 -json $PKGS > "$OUT" 2>/dev/null
# Count per-test results only (events that carry a Test name). A neutered `go`/test binary
# produces no such events, so the minimum below fails.
passed=$(grep -c '"Action":"pass".*"Test":' "$OUT")
failed=$(grep -c '"Action":"fail".*"Test":' "$OUT")
skipped=$(grep -c '"Action":"skip".*"Test":' "$OUT")
rm -f "$OUT"
echo "go test: passed=$passed failed=$failed skipped=$skipped"
if [ "$passed" -lt 110 ]; then
  echo "test.sh: only $passed tests passed (expected >= 110); the suite did not run" >&2
  failed=$((failed + 1))
fi
emit_ctrf "go-test" "$passed" "$failed" "$skipped"
