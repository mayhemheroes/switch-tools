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

# Upstream ships NO test suite (no `make check`, no test/ dir — plain autotools bin_PROGRAMS).
# This is a genuine BEHAVIORAL oracle: known-answer tests over the pre-built (build.sh, normal
# flags) nacptool and build_pfs0 binaries, asserting the exact output-file bytes each tool must
# produce — a neutered/no-op binary writes nothing (or wrong bytes) and fails every check.
BIN=/mayhem/test-bin
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
passed=0; failed=0

check() {  # check <name> <cmd...>: count pass/fail, log failures
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then
    echo "PASS $name"; passed=$((passed+1))
  else
    echo "FAIL $name"; failed=$((failed+1))
  fi
}

for b in nacptool build_pfs0; do
  [ -x "$BIN/$b" ] || { echo "test runner $BIN/$b missing — build.sh must produce it" >&2; emit_ctrf "switch-tools-oracle" 0 1; exit 1; }
done

# ---- nacptool: known-answer NACP layout ------------------------------------------
rm -f "$WORK/out.nacp"
"$BIN/nacptool" --create TestName TestAuthor 1.2.3 "$WORK/out.nacp" --titleid=0102030405060708 >/dev/null 2>&1
check "nacp.created"  test -f "$WORK/out.nacp"
check "nacp.layout" python3 - "$WORK/out.nacp" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read()
assert len(d) == 0x4000, len(d)
for i in range(12):                       # 12 language entries, each 0x300: name + author
    base = i * 0x300
    assert d[base:base+0x200].rstrip(b"\0") == b"TestName"
    assert d[base+0x200:base+0x300].rstrip(b"\0") == b"TestAuthor"
assert d[0x3060:0x3070].rstrip(b"\0") == b"1.2.3"          # version string
assert struct.unpack_from("<Q", d, 0x3038)[0] == 0x0102030405060708   # titleid0
assert struct.unpack_from("<Q", d, 0x3070)[0] == 0x0102030405061708   # dlcbase = titleid+0x1000
assert struct.unpack_from("<I", d, 0x3024)[0] == 0x100     # fixed field constants
assert struct.unpack_from("<I", d, 0x302C)[0] == 0xbff
assert struct.unpack_from("<I", d, 0x3080)[0] == 0x3e00000
PY

# ---- build_pfs0: known-answer PFS0 archive ----------------------------------------
mkdir -p "$WORK/pfsin"
printf 'hello-pfs0-payload' > "$WORK/pfsin/a.bin"
printf 'second-file-content-xyz' > "$WORK/pfsin/b.bin"
rm -f "$WORK/out.pfs0"
"$BIN/build_pfs0" "$WORK/pfsin" "$WORK/out.pfs0" >/dev/null 2>&1
check "pfs0.created" test -f "$WORK/out.pfs0"
check "pfs0.layout" python3 - "$WORK/out.pfs0" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read()
assert d[0:4] == b"PFS0"                                   # magic
magic, count, strsize, _ = struct.unpack_from("<IIII", d, 0)
assert count == 2, count                                   # both files packed
names, payloads = set(), {}
for i in range(count):
    off, size, stroff, _ = struct.unpack_from("<QQII", d, 0x10 + i * 0x18)
    strtab = d[0x10 + count*0x18 : 0x10 + count*0x18 + strsize]
    name = strtab[stroff:].split(b"\0")[0].decode()
    names.add(name)
    payloads[name] = d[0x10 + count*0x18 + strsize + off :][:size]
assert names == {"a.bin", "b.bin"}, names
assert payloads["a.bin"] == b"hello-pfs0-payload"
assert payloads["b.bin"] == b"second-file-content-xyz"
PY

emit_ctrf "switch-tools-oracle" "$passed" "$failed"
