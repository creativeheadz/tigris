#!/bin/sh
#
# tests/webhook_check.sh - the webhook (--webhook, Tigris_Webhook_URL)
#
# Off unless asked for. Asked for, the result of the run is posted once
# when it ends: the run and summary records, or with --since the diff.
# What cannot work stops the run before it starts (con024e): a URL that
# is not http or https, the JSON report switched off. A post that fails
# is said on standard error, with the URL shown only as far as its host
# (the rest is usually the webhook's password), and changes neither the
# reports nor the exit status.
#
# Nothing is sent anywhere: Tigris_Webhook_Cmd stands in for curl, and
# writes what it was given to files.
#
TIGER=${TIGER:-`cd "\`dirname "$0"\`/.." && pwd`}
umask 022
W=`mktemp -d`
trap 'rm -rf "$W"' 0
( cd "$TIGER" && tar --exclude=.git --exclude=./log --exclude=./run -cf - . ) | ( cd "$W" && tar -xf - )
mkdir -p "$W/run" "$W/log" "$W/img/etc"
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

# One quick check on an empty root, so a run takes a second
{
  sed -n 's/^\(Tigris_Check_[A-Z_]*\)=.*/\1=N/p' "$W/tigris.conf"
  echo "Tigris_Check_ETCISSUE=Y"
} > "$W/profiles/wh"
chmod 644 "$W/profiles/wh"

cat > "$W/capture.sh" <<EOF
#!/bin/sh
echo "\$1" > "$W/wh.url"
cat > "$W/wh.body"
EOF
chmod 755 "$W/capture.sh"
cp "$W/tigris.conf" "$W/tigris.conf.base"
conf() { cp "$W/tigris.conf.base" "$W/tigris.conf"; [ -z "$1" ] || printf '%s\n' "$@" >> "$W/tigris.conf"; }
# as root the copy is root's, as an installed Tigris is: it runs nothing
# from a tree another user owns
[ "`id -u`" = 0 ] && chown -R 0:0 "$W"
tigris() { ( cd "$W" && sh ./tigris -q --profile wh --root "$W/img" "$@" ); }
URL='https://hooks.example.invalid/services/T0000/B0000/s3cr3tt0k3n'

# --- off by default
conf "Tigris_Webhook_Cmd='sh $W/capture.sh'"
tigris > "$W/out" 2>&1
[ ! -f "$W/wh.url" ] && ok "no webhook asked for: nothing is posted" || bad "posted without being asked"

# --- the run and summary records
tigris --webhook "$URL" > "$W/out" 2>&1; st=$?
[ -f "$W/wh.url" ] && [ "`cat "$W/wh.url"`" = "$URL" ] &&
  ok "--webhook: the URL given is the one posted to" || { bad "webhook url"; cat "$W/out"; }
case $st in 0|3|4|5) ok "the exit status is the audit's ($st)" ;; *) bad "exit status $st"; cat "$W/out" ;; esac
if command -v python3 >/dev/null 2>&1; then
  python3 - "$W/wh.body" <<'EOF' && ok "the body is one JSON object: the run record and the summary" || { bad "webhook json"; cat "$W/wh.body"; }
import json, sys
d = json.load(open(sys.argv[1]))
assert sorted(d) == ["run", "summary"], sorted(d)
assert d["run"]["type"] == "run" and d["run"]["schema"] == 1
assert d["summary"]["type"] == "summary" and "counts" in d["summary"]
assert d["summary"]["id"] == d["run"]["id"]
EOF
fi

# --- Tigris_Webhook_URL in the tigris.conf, and --webhook over it
rm -f "$W/wh.url" "$W/wh.body"
conf "Tigris_Webhook_Cmd='sh $W/capture.sh'" "Tigris_Webhook_URL='https://conf.example.invalid/hook'"
tigris > "$W/out" 2>&1
[ "`cat "$W/wh.url" 2>/dev/null`" = 'https://conf.example.invalid/hook' ] &&
  ok "Tigris_Webhook_URL in the tigris.conf is posted to" || { bad "Tigris_Webhook_URL"; cat "$W/out"; }
tigris --webhook "$URL" > "$W/out" 2>&1
[ "`cat "$W/wh.url" 2>/dev/null`" = "$URL" ] && ok "--webhook wins over Tigris_Webhook_URL" || bad "--webhook over the setting"

# --- with --since, the diff
rm -f "$W/wh.url" "$W/wh.body"
conf "Tigris_Webhook_Cmd='sh $W/capture.sh'"
sleep 1   # the report names carry the second
tigris --since last --webhook "$URL" > "$W/out" 2>&1
if command -v python3 >/dev/null 2>&1; then
  python3 - "$W/wh.body" <<'EOF' && ok "--since: the body is the diff, as tigris-diff -j prints it" || { bad "webhook diff"; cat "$W/wh.body" "$W/out"; }
import json, sys
d = json.load(open(sys.argv[1]))
assert d["type"] == "diff", d.get("type")
assert d["from"]["type"] == "run" and d["to"]["type"] == "run" and d["from"]["id"] != d["to"]["id"]
assert d["new"] == [] and d["resolved"] == []
EOF
fi

# --- what cannot work stops the run before it starts
rm -f "$W/wh.url" "$W/wh.body"
n0=`ls "$W/log" | wc -l`
stopped=Y
for bad_url in 'file:///etc/passwd' 'hooks.example.invalid/x' 'https://' 'https://a b.example/x' ''
do
  tigris --webhook "$bad_url" > "$W/out2" 2>&1; st=$?
  [ $st -eq 1 ] && grep -q '^--ERROR-- \[con024e\]' "$W/out2" && [ ! -f "$W/wh.url" ] ||
    { stopped=N; bad "a webhook URL that is none ('$bad_url') did not stop the run: exit $st"; cat "$W/out2"; }
done
[ "`ls "$W/log" | wc -l`" = "$n0" ] || { stopped=N; bad "a report was written for a run that should not have started"; }
[ $stopped = Y ] && ok "a URL that is not http or https stops the run before it starts: con024e, exit 1, no report"
( cd "$W" && sh ./tigris -q --profile wh --root "$W/img" --webhook ) > "$W/out2" 2>&1; st=$?
[ $st -eq 1 ] && grep -q '\[con024e\] --webhook needs the URL' "$W/out2" && ok "--webhook with no URL: con024e" || { bad "--webhook alone: exit $st"; cat "$W/out2"; }
conf "Tigris_Webhook_Cmd='sh $W/capture.sh'" "Tigris_Webhook_URL='ftp://conf.example.invalid/hook'"
tigris > "$W/out2" 2>&1; st=$?
[ $st -eq 1 ] && grep -q '\[con024e\] Tigris_Webhook_URL does not name' "$W/out2" &&
  ok "a bad Tigris_Webhook_URL stops the run too, and is named" || { bad "bad Tigris_Webhook_URL: exit $st"; cat "$W/out2"; }
conf "Tigris_Webhook_Cmd='sh $W/capture.sh'" "Tigris_Output_JSON=N"
tigris --webhook "$URL" > "$W/out2" 2>&1; st=$?
[ $st -eq 1 ] && grep -q '\[con024e\]' "$W/out2" && grep -q 'Tigris_Output_JSON is N' "$W/out2" && [ ! -f "$W/wh.url" ] &&
  ok "no JSON report to post from: con024e, not a silent nothing" || { bad "JSON off: exit $st"; cat "$W/out2"; }
( cd "$W" && sh ./tigris explain con024e ) 2>&1 | grep -q 'cannot work as it is set' && ok "tigris explain con024e" || bad "no explanation for con024e"

# --- a post that fails: said, without the URL's secret part, and the
# audit's reports and exit status are what they would have been
conf "Tigris_Webhook_Cmd=false"
# (the reports of the runs before are cleared first: a report's name
# carries the second, and a run in the same second as the last one
# writes over it and adds no file)
rm -f "$W"/log/*
tigris --webhook 'https://user:pw@hooks.example.invalid/services/T0000/B0000/s3cr3tt0k3n?k=v' > "$W/out3" 2>&1; st=$?
grep -q 'the webhook at https://hooks.example.invalid did not take' "$W/out3" &&
  ok "a post that fails is said, the URL as far as its host" || { bad "failed post"; cat "$W/out3"; }
grep -q 's3cr3tt0k3n\|user:pw\|k=v' "$W/out3" && { bad "the webhook's secret is in the message:"; cat "$W/out3"; } ||
  ok "the path, the query and the user:password are not printed"
case $st in 0|3|4|5) ls "$W"/log/security.report.*.jsonl >/dev/null 2>&1 && ok "the reports are written and the exit status is the audit's ($st)" || bad "no report after a failed post" ;;
  *) bad "a failed post changed the exit status: $st" ;; esac

[ $fail -eq 0 ] && echo "PASS"
exit $fail
