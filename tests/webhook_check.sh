#!/bin/sh
#
# tests/webhook_check.sh - opt-in webhook notification (--webhook / Tigris_Webhook_URL)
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

# Minimal offline profile so the test finishes in a second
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

echo "Tigris_Webhook_Cmd='sh $W/capture.sh'" >> "$W/tigris.conf"
( cd "$W" && sh ./tigris -q --profile wh --root "$W/img" --webhook "https://hooks.example.invalid/tigris" ) > "$W/out" 2>&1

[ -f "$W/wh.url" ] && [ "`cat "$W/wh.url"`" = "https://hooks.example.invalid/tigris" ] &&
  ok "webhook called with configured URL" || { bad "webhook url"; cat "$W/out"; }
if command -v python3 >/dev/null 2>&1; then
  python3 - "$W/wh.body" <<'EOF' && ok "webhook payload is valid JSON with run and summary" || { bad "webhook json"; cat "$W/wh.body"; }
import json, sys
d = json.load(open(sys.argv[1]))
assert d["run"]["type"] == "run" and d["run"]["schema"] == 1
assert d["summary"]["type"] == "summary" and "counts" in d["summary"]
EOF
fi

# Refuses non-http(s) URL
rm -f "$W/wh.url" "$W/wh.body"
( cd "$W" && sh ./tigris -q --profile wh --root "$W/img" --webhook "file:///etc/passwd" ) > "$W/out2" 2>&1
[ ! -f "$W/wh.url" ] && grep -q 'refusing webhook URL' "$W/out2" &&
  ok "non-http(s) webhook URL refused" || { bad "bad scheme"; cat "$W/out2"; }

[ $fail -eq 0 ] && echo "PASS"
exit $fail
