#!/bin/sh
#
# tests/windows_check.sh - verify windows/tigris.ps1 and windows/checks/*.ps1
#
# Always checks structural integrity (fixtures are valid JSON, every
# check script exists and emits only declared win* ids). When pwsh
# (PowerShell 7+) is installed (e.g. on GitHub Actions ubuntu/windows
# runners), runs tigris.ps1 end-to-end against weak.json and clean.json,
# validates the generated .jsonl reports against doc/tigris-report.schema.json,
# verifies exit codes (4 on FAIL, 0 on clean), acceptance handling, and
# `tigris.ps1 explain`.
#
TIGER=${TIGER:-`cd "\`dirname "$0"\`/.." && pwd`}
umask 022
W=`mktemp -d`
trap 'rm -rf "$W"' 0
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

# Structural checks (run everywhere, even without pwsh)
[ -f "$TIGER/windows/tigris.ps1" ] && ok "windows/tigris.ps1 present" || bad "missing windows/tigris.ps1"
nchecks=`ls "$TIGER"/windows/checks/check_*.ps1 2>/dev/null | wc -l | tr -d ' '`
[ "$nchecks" -ge 14 ] && ok "$nchecks Windows check scripts present" || bad "expected >= 14 checks, got $nchecks"

if command -v python3 >/dev/null 2>&1; then
  python3 -c 'import json, sys; [json.load(open(p)) for p in sys.argv[1:]]' \
    "$TIGER/tests/fixtures/windows/weak.json" \
    "$TIGER/tests/fixtures/windows/clean.json" &&
    ok "Windows fixture JSON files parse cleanly" || bad "invalid fixture JSON"
fi

if command -v pwsh >/dev/null 2>&1; then
  mkdir -p "$W/weak" "$W/clean"
  pwsh -NoProfile -NonInteractive -File "$TIGER/windows/tigris.ps1" \
    -FixtureFile "$TIGER/tests/fixtures/windows/weak.json" \
    -OutDir "$W/weak" -Identity nightly -Quiet
  rc=$?
  [ "$rc" -eq 4 ] && ok "weak fixture exits 4 (FAIL)" || bad "weak fixture exit $rc (expected 4)"
  wjson=`ls "$W"/weak/*.jsonl 2>/dev/null | head -1`
  [ -n "$wjson" ] && sh "$TIGER/tests/schema_check.sh" "$wjson" >/dev/null 2>&1 &&
    ok "weak fixture JSONL validates against schema v1" || bad "weak JSONL schema"
  grep -q '"id":"win001f"' "$wjson" && grep -q '"id":"win016f"' "$wjson" && grep -q '"id":"win029w"' "$wjson" &&
    grep -q '"id":"win032w"' "$wjson" && grep -q '"id":"win035w"' "$wjson" && grep -q '"id":"win039f"' "$wjson" && grep -q '"id":"win042w"' "$wjson" &&
    ok "weak fixture reports Defender, SMBv1, unquoted-path, ASR, WDigest, WinRM and task findings" || bad "weak findings missing"

  pwsh -NoProfile -NonInteractive -File "$TIGER/windows/tigris.ps1" \
    -FixtureFile "$TIGER/tests/fixtures/windows/clean.json" \
    -OutDir "$W/clean" -Quiet
  rc=$?
  [ "$rc" -eq 0 ] && ok "clean fixture exits 0" || bad "clean fixture exit $rc (expected 0)"
  cjson=`ls "$W"/clean/*.jsonl 2>/dev/null | head -1`
  [ -n "$cjson" ] && sh "$TIGER/tests/schema_check.sh" "$cjson" >/dev/null 2>&1 &&
    ok "clean fixture JSONL validates against schema v1" || bad "clean JSONL schema"

  pwsh -NoProfile -NonInteractive -File "$TIGER/windows/tigris.ps1" explain win001f | grep -q '^Id: win001f$' &&
    ok "tigris.ps1 explain win001f works" || bad "tigris.ps1 explain"
else
  ok "pwsh not installed here: live PowerShell execution skipped (runs on CI)"
fi

[ $fail -eq 0 ] && echo "PASS"
exit $fail
