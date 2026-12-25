#!/bin/sh
#
# tests/action_check.sh - action.yml, the GitHub Action, and the pins of
# every workflow
#
# The Action's step is a shell script that takes everything from its
# environment. It is cut out of action.yml and run here the way a runner
# would run it, against a small offline root, with the runner's
# variables pointed at files: no GitHub is needed to know that it writes
# the SARIF, the job summary and its outputs, that fail-on fails when it
# should and only then, and that a mistyped input is an error and not a
# silent "never fail". Held to as well:
#
# - no ${{ }} expression inside a run: script, in the Action or in any
#   workflow, except where a matrix or a secret has no other way in
#   (those lines are counted, so a new one is noticed);
# - every "uses:" names a commit, not a tag that can be moved.
#
# The upload step runs on GitHub alone and is not run here.
#
TIGER=${TIGER:-`cd "\`dirname "$0"\`/.." && pwd`}
umask 022
W=`mktemp -d`
trap 'rm -rf "$W"' 0
( cd "$TIGER" && tar --exclude=.git --exclude=./log --exclude=./run -cf - . ) | ( cd "$W/" && mkdir tree && cd tree && tar -xf - )
T=$W/tree
[ "`id -u`" = 0 ] && chown -R 0:0 "$W"
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
A=$TIGER/action.yml

# --- the script of the audit step: the block under its "run: |"
awk '
  /^      run: \|$/ && !done { inrun = 1; next }
  inrun && /^        / { print substr($0, 9); next }
  inrun && /^[ \t]*$/ { print ""; next }
  inrun { inrun = 0; done = 1 }' "$A" > "$W/step.sh"
[ -s "$W/step.sh" ] && sh -n "$W/step.sh" && ok "the audit step is a shell script that parses (`wc -l < "$W/step.sh" | tr -d ' '` lines)" ||
  { bad "no script under the audit step's run:"; echo FAIL; exit 1; }
grep -q '\${{' "$W/step.sh" && { bad "an expression is expanded inside the step's script:"; grep -n '\${{' "$W/step.sh"; } ||
  ok "no \${{ }} expression inside the script: every value comes through the environment"
x=`sed -n 's/^        \(INPUT_[A-Z_]*\): \${{ inputs\.\([a-z-]*\) }}$/\1=\2/p' "$A" | tr '\n' ' '`
for v in `grep -o 'INPUT_[A-Z_]*' "$W/step.sh" | sort -u`; do
  case " $x " in *" $v="*) ;; *) bad "the script reads $v, which the step does not pass" ;; esac
done
for i in `sed -n 's/^        INPUT_[A-Z_]*: \${{ inputs\.\([a-z-]*\) }}$/\1/p' "$A"`; do
  grep -q "^  $i:\$" "$A" || bad "the step passes inputs.$i, which the Action does not declare"
done
[ $fail -eq 0 ] && ok "every INPUT_ the script reads is passed, and every input passed is declared"

# --- a root with one thing to find: a kubeconfig anyone can read (a
# FAIL that needs neither root nor a package database)
R=$W/img; mkdir -p "$R/etc/rancher/k3s"
printf 'root:x:0:0:root:/root:/bin/sh\n' > "$R/etc/passwd"
printf 'apiVersion: v1\nkind: Config\n' > "$R/etc/rancher/k3s/k3s.yaml"; chmod 644 "$R/etc/rancher/k3s/k3s.yaml"
# and a clean one
C=$W/clean; mkdir -p "$C/etc/rancher/k3s"
printf 'root:x:0:0:root:/root:/bin/sh\n' > "$C/etc/passwd"
printf 'apiVersion: v1\nkind: Config\n' > "$C/etc/rancher/k3s/k3s.yaml"; chmod 600 "$C/etc/rancher/k3s/k3s.yaml"
# one check, so a run takes a second (SYSTEM is the switch for the
# checks of this system's own, which check_k8s is)
{
  sed -n 's/^\(Tigris_Check_[A-Z_]*\)=.*/\1=N/p' "$T/tigris.conf"
  echo "Tigris_Check_SYSTEM=Y"
  echo "Tigris_Check_K8S=Y"
} > "$T/profiles/one"
chmod 644 "$T/profiles/one"

# step ROOT FAIL_ON [VAR=VALUE...]: the script as a runner runs it; its
# exit status in st, its output in $W/step.out
step()
{
  __root=$1 __failon=$2; shift 2
  rm -rf "$W/rt" "$W/ws"; mkdir -p "$W/rt" "$W/ws"
  : > "$W/gh_output"; : > "$W/gh_summary"
  ( cd "$W/ws" && env GITHUB_ACTION_PATH="$T" RUNNER_TEMP="$W/rt" GITHUB_OUTPUT="$W/gh_output" GITHUB_STEP_SUMMARY="$W/gh_summary" \
      INPUT_ROOT="$__root" INPUT_PROFILE=one INPUT_IDENTITY=ci INPUT_SUDO=false INPUT_SARIF_FILE=tigris-results.sarif \
      INPUT_COMPLIANCE=true INPUT_FAIL_ON="$__failon" "$@" sh "$W/step.sh" ) > "$W/step.out" 2>&1
  st=$?
}
out() { sed -n "s/^$1=//p" "$W/gh_output"; }

step "$R" fail
[ $st -eq 4 ] && grep -q '^::error::Tigris exited with 4, and fail-on is fail$' "$W/step.out" &&
  ok "a FAIL with fail-on: fail fails the step with tigris's own status, and says why" || { bad "fail-on fail: exit $st"; cat "$W/step.out"; }
[ -s "$W/ws/tigris-results.sarif" ] && grep -q '"version":"2.1.0"' "$W/ws/tigris-results.sarif" && grep -q '"ruleId":"kube001f"' "$W/ws/tigris-results.sarif" &&
  ok "the SARIF is written where sarif-file says, with the finding in it, even when the step fails" || bad "the SARIF report"
[ "`out sarif_file`" = tigris-results.sarif ] && [ "`out exit_code`" = 4 ] && [ -f "`out jsonl_file`" ] && [ -f "`out report_file`" ] &&
  grep -q '"type":"run".*"identity":"ci"' "`out jsonl_file`" && grep -q '\[kube001f\]' "`out report_file`" &&
  ok "the outputs: the SARIF, the JSON Lines and the text report where they say, and the exit status" || { bad "the outputs"; cat "$W/gh_output"; }
grep -q '^# Tigris Compliance Rollup' "$W/gh_summary" && grep -q 'kube001f' "$W/gh_summary" &&
  ok "the compliance rollup is in the job summary" || { bad "the job summary"; cat "$W/gh_summary"; }

step "$R" alert
[ $st -eq 0 ] && [ "`out exit_code`" = 4 ] && ok "the same FAIL with fail-on: alert passes, and the status is still an output" || { bad "fail-on alert: exit $st"; cat "$W/step.out"; }
step "$R" warn
[ $st -eq 4 ] && ok "with fail-on: warn it fails" || bad "fail-on warn: exit $st"
step "$R" none
[ $st -eq 0 ] && ok "with fail-on: none it passes" || bad "fail-on none: exit $st"
step "$C" warn
[ $st -eq 0 ] && [ "`out exit_code`" = 0 ] && ok "a root with nothing to find passes even fail-on: warn" || { bad "clean root: exit $st"; cat "$W/step.out"; }

# a tigris.accepted at the top of the repository the job runs in is read:
# a finding the project has decided to live with does not fail its build
printf '# Accepted findings: id, expiry (YYYY-MM-DD or -), message pattern (glob or -), reason.\n' > "$W/acc"
printf 'kube001f\t-\t-\ta single-user development image\n' >> "$W/acc"
rm -rf "$W/rt" "$W/ws"; mkdir -p "$W/rt" "$W/ws"; cp "$W/acc" "$W/ws/tigris.accepted"; : > "$W/gh_output"
( cd "$W/ws" && env GITHUB_ACTION_PATH="$T" RUNNER_TEMP="$W/rt" GITHUB_OUTPUT="$W/gh_output" GITHUB_STEP_SUMMARY=/dev/null \
    INPUT_ROOT="$R" INPUT_PROFILE=one INPUT_IDENTITY=ci INPUT_SUDO=false INPUT_SARIF_FILE=tigris-results.sarif \
    INPUT_COMPLIANCE=false INPUT_FAIL_ON=fail sh "$W/step.sh" ) > "$W/step.out" 2>&1; st=$?
[ $st -eq 0 ] && [ "`out exit_code`" = 0 ] && grep -q '"accepted":{"reason":"a single-user development image"' "`out jsonl_file`" &&
  ok "a tigris.accepted in the job's directory is honoured: the accepted FAIL does not fail the step, and is marked in the report" ||
  { bad "tigris.accepted in the workspace: exit $st"; cat "$W/step.out"; }

step "$R" Fail
[ $st -eq 1 ] && grep -q "^::error::fail-on is 'Fail': it takes warn, fail, alert or none$" "$W/step.out" && [ ! -s "$W/gh_output" ] &&
  ok "a fail-on that is none of the four is an error before anything runs, not a step that never fails" || { bad "mistyped fail-on: exit $st"; cat "$W/step.out"; }
step "$R" fail INPUT_SUDO=maybe
[ $st -eq 1 ] && grep -q "^::error::sudo is 'maybe'" "$W/step.out" && ok "so is a sudo that is none of the three" || { bad "mistyped sudo: exit $st"; cat "$W/step.out"; }
step "$W/nowhere" none
[ $st -eq 1 ] && grep -q '^::error::Tigris wrote no report' "$W/step.out" &&
  ok "a root that is not there fails the step whatever fail-on says: the audit did not run" || { bad "missing root: exit $st"; cat "$W/step.out"; }
step "$R" none INPUT_COMPLIANCE=false
[ ! -s "$W/gh_summary" ] && ok "compliance-summary: false leaves the job summary alone" || bad "the summary was written anyway"
# two audits in one job do not read each other's reports
rm -rf "$W/rt" "$W/ws"; mkdir -p "$W/rt" "$W/ws"
for r in "$R" "$C"; do
  ( cd "$W/ws" && env GITHUB_ACTION_PATH="$T" RUNNER_TEMP="$W/rt" GITHUB_OUTPUT="$W/gh_output.$$" GITHUB_STEP_SUMMARY=/dev/null \
      INPUT_ROOT="$r" INPUT_PROFILE=one INPUT_IDENTITY=ci INPUT_SUDO=false INPUT_SARIF_FILE="`basename "$r"`.sarif" \
      INPUT_COMPLIANCE=false INPUT_FAIL_ON=none sh "$W/step.sh" ) > /dev/null 2>&1
done
grep -q '"ruleId":"kube001f"' "$W/ws/img.sarif" && ! grep -q '"ruleId":"kube001f"' "$W/ws/clean.sarif" &&
  ok "two audits in one job: each SARIF is its own run's" || bad "the second audit read the first one's report"

# --- -B from another directory, and not as the first option. It had to
# be the first (the Action of 4.3.0 looked for its config in a directory
# named -B), and from another directory no check ran at all: each looked
# for its config where tigris had been called from.
mkdir -p "$W/b/log" "$W/b/work"
( cd "$W/ws" && sh "$T/tigris" -q --profile one -B "$T" -c "$T/tigris.conf" --root "$R" -l "$W/b/log" -w "$W/b/work" ) > "$W/b.out" 2>&1; st=$?
[ $st -eq 4 ] && grep -q '"id":"kube001f"' "$W"/b/log/*.jsonl 2>/dev/null && ! grep -q 'init002e' "$W"/b/log/* &&
  ok "tigris -B DIR from another directory, after another option: the checks run and find what is there" || { bad "-B from elsewhere: exit $st"; cat "$W/b.out"; grep -h 'init002e' "$W"/b/log/* | head -3; }

# --- every workflow, and the Action: pinned, and no expression in a script
cd "$TIGER" || exit 1
unpinned=`grep -n '^[ \t-]*uses:' action.yml .github/workflows/*.yml | grep -v 'uses: [A-Za-z0-9._/-]*@[0-9a-f]\{40\} # ' | grep -v 'uses: \./'`
[ -z "$unpinned" ] && ok "every uses: names a commit, with the release it was beside it" || { bad "not pinned to a commit:"; printf '%s\n' "$unpinned" | sed 's/^/     /'; }
# Expressions inside run: blocks. The ones that stay are a matrix value
# naming a container image or a package format, which come from this
# repository's own workflow file and from nowhere else: listed, so that
# a new one is a decision and not an accident.
awk '
  FNR == 1 { inrun = 0 }
  /^[ \t]*(- )?run: *[|>]?[ \t]*$/ { inrun = 1; ind = match($0, /[^ \t]/); next }
  /^[ \t]*(- )?run: / { if ($0 ~ /\$\{\{/) print FILENAME ": " $0; next }
  inrun { if ($0 ~ /^[ \t]*$/) next
          if (match($0, /[^ \t]/) <= ind) { inrun = 0; next }
          if ($0 ~ /\$\{\{/) print FILENAME ": " $0 }' action.yml .github/workflows/*.yml > "$W/expr"
n=`grep -c . "$W/expr"`
m=`grep -c 'matrix\.' "$W/expr"`
[ "$n" = "$m" ] && [ "$n" -le 6 ] && ok "no expression in a run: script but a matrix value ($n lines, all naming an image or a format)" ||
  { bad "expressions inside run: scripts ($n lines, $m of them a matrix value):"; sed 's/^/     /' "$W/expr"; }

[ $fail -eq 0 ] && echo "PASS"
exit $fail
