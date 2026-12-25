#!/bin/sh
#
# tests/windows_check.sh - windows/tigris.ps1 and windows/checks/*.ps1
#
# Everywhere: the files are there and the fixtures are JSON. With pwsh
# (PowerShell 7) on the path, the engine itself, in fixture mode, where
# no Windows API is called:
#
# - every .ps1 parses (a file that does not parse runs nowhere);
# - the weak fixtures raise their findings, with the exit status of the
#   worst, and between them every win* id in meta/ is reported: an id
#   no fixture raises has not been seen to work;
# - a check that throws, or that cannot learn what it is there to judge,
#   is one ERROR (win031e) and stops no other check;
# - a check that needs Administrator is skipped without it, and said to
#   be; a name outside ASCII leaves the JSON plain ASCII;
# - the clean fixture raises nothing and exits 0;
# - tigris.accepted is read as tigris-accept writes it (id, expiry,
#   pattern, reason): accepted findings are marked in the JSON and left
#   out of the text report, a pattern that does not match accepts
#   nothing, and an entry past its date is reported (acpt001w);
# - each report validates against doc/tigris-report.schema.json, when
#   Python's jsonschema is installed;
# - tigris.ps1 explain ID prints the metadata.
#
# No runner here has pwsh installed, so CI runs this suite in the
# mcr.microsoft.com/powershell container (the windows job, and
# tests/fired.sh for the ids). TIGRIS_REQUIRE_PWSH=1 turns the missing
# pwsh, and a missing jsonschema, from a note into a failure, so that
# job cannot pass by testing nothing: from 8 to 24 December 2026 this
# suite said ok on every run without once starting PowerShell, while
# check_winrm_tls.ps1 died on a quote and the acceptance file was read
# with two columns swapped.
#
# The live paths (Get-MpComputerStatus, the registry, WSMan) run on
# Windows alone and are not tested here.
#
TIGER=${TIGER:-`cd "\`dirname "$0"\`/.." && pwd`}
umask 022
W=`mktemp -d`
trap 'rm -rf "$W"' 0
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
FX=$TIGER/tests/fixtures/windows

# Structural checks (run everywhere, even without pwsh)
[ -f "$TIGER/windows/tigris.ps1" ] && ok "windows/tigris.ps1 present" || bad "missing windows/tigris.ps1"
nchecks=`ls "$TIGER"/windows/checks/check_*.ps1 2>/dev/null | wc -l | tr -d ' '`
[ "$nchecks" -ge 14 ] && ok "$nchecks Windows check scripts present" || bad "expected >= 14 checks, got $nchecks"

if command -v python3 >/dev/null 2>&1; then
  python3 -c 'import json, sys; [json.load(open(p)) for p in sys.argv[1:]]' "$FX"/*.json &&
    ok "Windows fixture JSON files parse cleanly" || bad "invalid fixture JSON"
fi
# Windows PowerShell 5.1 reads a script that has no byte-order mark as
# ANSI: the three bytes of a dash or a curly quote then hold one that
# closes a string, and the script no longer parses. Plain ASCII reads
# the same everywhere.
x=`LC_ALL=C grep -l '[^ -~	]' "$TIGER"/windows/tigris.ps1 "$TIGER"/windows/checks/*.ps1 2>/dev/null | tr '\n' ' '`
[ -z "$x" ] && ok "every .ps1 is plain ASCII" || bad "not plain ASCII (Windows PowerShell 5.1 misreads these): $x"

if ! command -v pwsh >/dev/null 2>&1; then
  if [ -n "$TIGRIS_REQUIRE_PWSH" ]; then
    bad "pwsh is not installed, and TIGRIS_REQUIRE_PWSH says it must be"
    exit 1
  fi
  ok "pwsh not installed here: the engine is not run (CI runs it in the PowerShell container)"
  [ $fail -eq 0 ] && echo "PASS"
  exit $fail
fi

# run NAME FIXTURE [ARGS...]: the engine on a fixture, its reports in
# $W/NAME, its exit status in rc
run()
{
  __n=$1 __f=$2; shift 2
  mkdir -p "$W/$__n"
  pwsh -NoProfile -NonInteractive -File "$TIGER/windows/tigris.ps1" \
    -FixtureFile "$FX/$__f.json" -OutDir "$W/$__n" -Quiet "$@" > "$W/$__n.out" 2>&1
  rc=$?
}
jsonl() { ls "$W/$1"/*.jsonl 2>/dev/null | head -1; }
text()  { ls "$W/$1"/security.report.* 2>/dev/null | grep -v '\.jsonl$' | head -1; }
has()   { grep -q -- "$1" "$2"; }
# schema NAME: its report against the JSON schema; exit 2 is "no
# jsonschema here", which only CI's job counts as a failure
schema()
{
  sh "$TIGER/tests/schema_check.sh" "`jsonl $1`" > "$W/schema.out" 2>&1
  case $? in
    0) ok "$1: the report validates against schema v1" ;;
    2) if [ -n "$TIGRIS_REQUIRE_PWSH" ]; then bad "$1: no jsonschema to validate with"
       else echo "skip $1: schema not validated (python3 with jsonschema is needed)"; fi ;;
    *) bad "$1: the report does not validate"; grep -v '^ok' "$W/schema.out" | head -5 ;;
  esac
}

# every script parses, also the branches a fixture run never enters
cat > "$W/parse.ps1" <<'EOF'
param([string]$Dir)
$bad = 0
foreach ($f in (Get-ChildItem -Path $Dir -Recurse -Filter '*.ps1')) {
    $errs = $null; $tokens = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs)
    foreach ($e in $errs) { Write-Output "$($f.Name):$($e.Extent.StartLineNumber): $($e.Message)"; $bad = 1 }
}
exit $bad
EOF
pwsh -NoProfile -NonInteractive -File "$W/parse.ps1" -Dir "$TIGER/windows" > "$W/parse.out" 2>&1 &&
  ok "every .ps1 under windows/ parses" || { bad "a .ps1 does not parse"; cat "$W/parse.out"; }

run weak weak -Identity nightly
[ "$rc" -eq 4 ] && ok "weak fixture exits 4 (FAIL)" || { bad "weak fixture exit $rc (expected 4)"; cat "$W/weak.out"; }
wjson=`jsonl weak`
[ -n "$wjson" ] || { bad "weak fixture wrote no report"; cat "$W/weak.out"; echo FAIL; exit 1; }
schema weak
has '"id":"win001f"' "$wjson" && has '"id":"win016f"' "$wjson" && has '"id":"win029w"' "$wjson" &&
  has '"id":"win032w"' "$wjson" && has '"id":"win035w"' "$wjson" && has '"id":"win039f"' "$wjson" &&
  has '"id":"win041w"' "$wjson" && has '"id":"win042w"' "$wjson" &&
  ok "weak fixture reports Defender, SMBv1, unquoted-path, ASR, WDigest, WinRM, Schannel and task findings" || bad "weak findings missing"
has '"id":"win031e"' "$wjson" && { bad "a check threw on the weak fixture:"; grep '"id":"win031e"' "$wjson" | cut -c1-300; } ||
  ok "no check throws on the weak fixture"
has '"type":"run".*"identity":"nightly"' "$wjson" && ok "the run record carries the identity" || bad "no identity in the run record"

run weak2 weak2
[ "$rc" -eq 3 ] && ok "second weak fixture exits 3 (WARN is its worst)" || { bad "second weak fixture exit $rc (expected 3)"; cat "$W/weak2.out"; }
w2json=`jsonl weak2`
schema weak2
has '"id":"win005w"' "$w2json" && has '"id":"win009i"' "$w2json" && has '"id":"win011w"' "$w2json" &&
  has '"id":"win033i"' "$w2json" && has '"id":"win040w"' "$w2json" &&
  ok "second weak fixture: Defender stopped, BitLocker off without a battery, silent UAC, ASR audit-only, WinRM on HTTP alone" || bad "second weak findings missing"
# Basic authentication is on there and unencrypted traffic is refused:
# WinRM then takes Basic over HTTPS alone, and that is no finding
has '"id":"win039f"' "$w2json" && { bad "Basic authentication with unencrypted traffic refused was reported:"; grep '"id":"win039f"' "$w2json" | cut -c1-300; } ||
  ok "Basic authentication where WinRM refuses unencrypted traffic: not win039f"
has '"id":"win039f".*AllowUnencrypted=true.*Basic authentication is on as well' "$wjson" &&
  ok "unencrypted traffic allowed, and Basic on: win039f says both" || { bad "win039f with Basic"; grep '"id":"win039f"' "$wjson" | cut -c1-400; }
has '"id":"win031e"' "$w2json" && { bad "a check threw on the second weak fixture:"; grep '"id":"win031e"' "$w2json" | cut -c1-300; } ||
  ok "no check throws on the second weak fixture"

# a check that throws: one ERROR, and the checks after it still run
run broken broken
[ "$rc" -eq 4 ] && ok "a throwing check does not stop the run: the FAIL after it sets the status" || { bad "broken fixture exit $rc (expected 4)"; cat "$W/broken.out"; }
bjson=`jsonl broken`
schema broken
[ "`grep -c '"id":"win031e"' "$bjson"`" = 2 ] && has '"id":"win031e","check":"check_uac.ps1"' "$bjson" &&
  ok "the check that threw is one ERROR naming it: win031e" || bad "win031e for the check that threw"
has '"id":"win016f"' "$bjson" && ok "the checks after it reported: win016f" || bad "nothing after the check that threw"
# Defender running and saying nothing of itself: not known, so not judged
has '"id":"win031e","check":"check_defender.ps1".*Get-MpComputerStatus gave no answer' "$bjson" &&
  ok "Defender's state unknown is an ERROR saying so" || bad "no win031e for the Defender state nobody could read"
grep -q '"id":"win00[1234][a-z]"' "$bjson" && { bad "Defender's settings reported off though nothing read them:"; grep '"id":"win00[1234]' "$bjson" | cut -c1-200; } ||
  ok "and nothing is reported as switched off on a guess"

# without Administrator, signatures never installed, names outside ASCII
run weak3 weak3
[ "$rc" -eq 3 ] && ok "third weak fixture exits 3 (WARN)" || { bad "third weak fixture exit $rc (expected 3)"; cat "$W/weak3.out"; }
w3json=`jsonl weak3`
schema weak3
has '"id":"win003w".*has no antivirus signatures' "$w3json" &&
  ok "a signature age no 32-bit number holds is signatures never installed: win003w" || { bad "win003w for the missing signatures"; grep 'win003w\|win031e' "$w3json" | cut -c1-300; }
[ "`grep -c '"type":"skip"' "$w3json"`" = 2 ] && has '"type":"skip","check":"check_bitlocker.ps1","reason":"needs root"' "$w3json" &&
  has '"type":"skip","check":"check_audit.ps1","reason":"needs root"' "$w3json" && has '"skipped":2' "$w3json" &&
  ok "the two checks that need Administrator are skipped without it, and counted" || { bad "skip records"; grep '"type":"skip"\|summary' "$w3json" | cut -c1-300; }
LC_ALL=C grep -q '[^ -~]' "$w3json" && bad "the JSON report is not plain ASCII" ||
  ok "the JSON report is plain ASCII"
has 'j\\u00c3\\u00bcrgen, \\u00e4\\u00b8\\u00ad\\u00e6\\u0096\\u0087, zo\\u00c3\\u00ab' "$w3json" &&
  ok "names outside ASCII are written as their UTF-8 bytes, an escape each, as the contract says" || { bad "the escaped names"; grep 'win014w' "$w3json" | cut -c1-300; }
[ -z "`tr -d '\r' < "$w3json" | cmp - "$w3json" 2>&1`" ] && ok "the JSON Lines end in LF" || bad "a CR in the JSON Lines"

# What a real host printed (GitHub's Windows Server 2025 runner, 25
# December 2026), read by the same code that reads a live host. "net
# accounts" says the lockout threshold is 10, and was read as Never;
# auditpol's rows end in a comma after the setting, and "No Auditing" was
# looked for at the end of the line, so no host could raise win027w.
run runner runner
[ "$rc" -eq 3 ] && ok "the runner's own output exits 3 (WARN)" || { bad "runner fixture exit $rc (expected 3)"; cat "$W/runner.out"; }
rjson=`jsonl runner`
schema runner
has '"id":"win015w".*minimum length: 0' "$rjson" && [ "`grep -c '"id":"win015w"' "$rjson"`" = 1 ] &&
  ok "net accounts as a host prints it: the short minimum is reported, a lockout threshold of 10 is not called Never" ||
  { bad "net accounts"; grep '"id":"win015w"' "$rjson" | cut -c1-300; }
has '"id":"win027w".*set to No Auditing: User Account Management, Process Creation\."' "$rjson" &&
  ok "auditpol's rows as a host prints them: the two of the five that are off, by GUID, and no other subcategory" ||
  { bad "auditpol rows"; grep '"id":"win027w"' "$rjson" | cut -c1-300; }
[ "`grep -c '"type":"finding"' "$rjson"`" = 2 ] && ok "and nothing else: WinRM with both listeners and Basic over HTTPS is in order" ||
  { bad "the runner fixture's other findings"; grep '"type":"finding"' "$rjson" | cut -c1-200; }

# The same two readings from the sources that have no language in them:
# secedit's export (MinimumPasswordLength, LockoutBadCount) and
# auditpol /backup's seventh field, the setting as a number. The key
# names and the row format are what the runner printed on 25 December
# 2026; the German words around them are made up, to stand for a Windows
# that prints no English: the numbers must decide, and they do.
run runner2 runner2
[ "$rc" -eq 3 ] && ok "a host that prints no English exits 3 (WARN)" || { bad "runner2 fixture exit $rc (expected 3)"; cat "$W/runner2.out"; }
r2json=`jsonl runner2`
schema runner2
has '"id":"win015w".*lockout threshold is disabled' "$r2json" && [ "`grep -c '"id":"win015w"' "$r2json"`" = 1 ] &&
  ok "secedit's LockoutBadCount = 0 is no lockout, its MinimumPasswordLength = 14 is long enough; net accounts in another language is not needed" ||
  { bad "secedit policy"; grep '"id":"win015w"' "$r2json" | cut -c1-300; }
has '"id":"win027w".*set to No Auditing: Logon, Audit Policy Change\."' "$r2json" &&
  ok "auditpol /backup's numbers: the two subcategories at 0, whatever words stand beside them" ||
  { bad "auditpol backup rows"; grep '"id":"win027w"' "$r2json" | cut -c1-300; }

# between them the fixtures raise every Windows id there is
ls "$TIGER/meta" | grep '^win[0-9]' | sort > "$W/ids"
cat "$wjson" "$w2json" "$w3json" "$bjson" | grep -o '"id":"win[0-9][0-9][0-9][a-z]"' | sed 's/"id":"//; s/"//' | sort -u > "$W/fired"
x=`comm -23 "$W/ids" "$W/fired" | tr '\n' ' '`
[ -z "$x" ] && ok "every win id in meta/ is reported by a fixture (`wc -l < "$W/ids" | tr -d ' '`)" || bad "no fixture reports: $x"
x=`comm -13 "$W/ids" "$W/fired" | tr '\n' ' '`
[ -z "$x" ] && ok "no fixture reports a win id without a meta file" || bad "reported, with no meta file: $x"

run clean clean
[ "$rc" -eq 0 ] && ok "clean fixture exits 0" || { bad "clean fixture exit $rc (expected 0)"; cat "$W/clean.out"; }
cjson=`jsonl clean`
schema clean
has '"type":"finding"' "$cjson" && { bad "the clean fixture has findings:"; grep '"type":"finding"' "$cjson" | cut -c1-200; } ||
  ok "clean fixture: no finding at all"

# tigris.accepted as tigris-accept writes it: id, expiry, pattern, reason
printf '# Accepted findings: id, expiry (YYYY-MM-DD or -), message pattern (glob or -), reason.\n' > "$W/accepted"
printf 'win001f\t-\t-\tthird-party agent arrives in January\n' >> "$W/accepted"
printf 'win016f\t2099-12-31\tSMBv1 protocol is enabled*\tthe scanner in the lab speaks nothing else\n' >> "$W/accepted"
printf 'win018f\t2020-01-31\t-\taccepted long ago\n' >> "$W/accepted"
printf 'win010f\t-\tno such words*\ta pattern that matches nothing\n' >> "$W/accepted"
run acc weak -AcceptFile "$W/accepted"
ajson=`jsonl acc`; atext=`text acc`
[ "$rc" -eq 4 ] && ok "accepting two FAILs leaves the others: exit 4" || bad "accepted run exit $rc (expected 4)"
schema acc
has '"id":"win001f".*"accepted":{"reason":"third-party agent arrives in January","until":"-"}' "$ajson" &&
  ok "an entry with no expiry and no pattern accepts the finding" || { bad "win001f not accepted"; grep '"id":"win001f"' "$ajson" | cut -c1-400; }
has '"id":"win016f".*"accepted":{"reason":"the scanner in the lab speaks nothing else","until":"2099-12-31"}' "$ajson" &&
  ok "an entry with a date and a pattern that matches accepts the finding" || { bad "win016f not accepted"; grep '"id":"win016f"' "$ajson" | cut -c1-400; }
grep '"id":"win010f"' "$ajson" | grep -q '"accepted"' && bad "a pattern that does not match accepted win010f" ||
  ok "a pattern that does not match accepts nothing"
grep '"id":"win018f"' "$ajson" | grep -q '"accepted"' && bad "an entry past its date accepted win018f" ||
  ok "an entry past its date accepts nothing"
has '"id":"acpt001w".*The acceptance of win018f expired on 2020-01-31' "$ajson" &&
  ok "and is reported: acpt001w" || bad "no acpt001w for the expired acceptance"
grep -q '\[win001f\]' "$atext" && bad "an accepted finding is in the text report" ||
  ok "an accepted finding is left out of the text report"
grep -q '\[win018f\]' "$atext" && ok "the others are in it" || bad "win018f missing from the text report"

# the ids go to Tigris_Fired_Log, for tests/fired.sh
outerlog=$Tigris_Fired_Log
Tigris_Fired_Log=$W/firedlog; export Tigris_Fired_Log
run firedrun weak2
if [ -n "$outerlog" ]; then Tigris_Fired_Log=$outerlog; else unset Tigris_Fired_Log; fi
grep -q '^win005w$' "$W/firedlog" 2>/dev/null && ok "ids are written to Tigris_Fired_Log" || bad "nothing in Tigris_Fired_Log"

pwsh -NoProfile -NonInteractive -File "$TIGER/windows/tigris.ps1" explain win001f | grep -q '^Id: win001f$' &&
  ok "tigris.ps1 explain win001f works" || bad "tigris.ps1 explain"

[ $fail -eq 0 ] && echo "PASS"
exit $fail
