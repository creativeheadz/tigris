#!/bin/sh
#
# tests/issue_check.sh - check_issue legal banner and OS disclosure check
#
TIGER=${TIGER:-`cd "\`dirname "$0"\`/.." && pwd`}
umask 022
W=`mktemp -d`
trap 'rm -rf "$W"' 0
( cd "$TIGER" && tar --exclude=.git --exclude=./log --exclude=./run -cf - . ) | ( cd "$W" && tar -xf - )
mkdir -p "$W/run" "$W/log"
cp "$W/tigris.conf" "$W/tigris.conf.base"
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
run() {
  cp "$W/tigris.conf.base" "$W/tigris.conf"
  echo "Tigris_Show_INFO_Msgs=Y" >> "$W/tigris.conf"
  [ -z "$EXTRA" ] || echo "$EXTRA" >> "$W/tigris.conf"
  ( cd "$W" && TIGERHOMEDIR=$W TIGRIS_ROOT="$1" sh ./scripts/check_issue ) 2>&1 |
    awk '/^--/ { if (l != "") print l; l = $0; next } /^ / { sub(/^ +/, " "); l = l $0; next } { if (l != "") print l; l = "" } END { if (l != "") print l }' |
    tr -s ' ' | grep '^--' | grep -v '^--CONFIG--' > "$2" || true
}
has() { grep -F -q -- "$1" "$2"; }

# Stock distro banners (OS name + escapes, no legal warning)
S=$W/stock; mkdir -p "$S/etc"
printf 'Ubuntu 24.04.1 LTS \\n \\l\n' > "$S/etc/issue"
printf 'Ubuntu 24.04.1 LTS\n' > "$S/etc/issue.net"
run "$S" "$W/out"
has '--INFO-- [issue004i] /etc/issue contains no legal login banner (and discloses OS or kernel details).' "$W/out" &&
  has '--INFO-- [issue004i] /etc/issue.net contains no legal login banner (and discloses OS or kernel details).' "$W/out" &&
  ! grep -q 'issue001w\|issue002w\|issue003w' "$W/out" &&
  ok "stock banners without template diff: issue004i for both" || { bad "stock"; cat "$W/out"; }

# Legal banner that still leaks OS escapes
L=$W/leak; mkdir -p "$L/etc"
printf 'Authorised users only. \\s \\r\n' > "$L/etc/issue"
printf 'Authorised users only. Activity is monitored.\n' > "$L/etc/issue.net"
run "$L" "$W/out"
has '--INFO-- [issue004i] /etc/issue discloses OS or kernel details before authentication.' "$W/out" &&
  [ "`grep -c issue004i "$W/out"`" = 1 ] &&
  ok "legal banner leaking \\s \\r: issue004i for /etc/issue only" || { bad "leak"; cat "$W/out"; }

# Missing banners
E=$W/empty; mkdir -p "$E/etc"
run "$E" "$W/out"
has '--INFO-- [issue004i] /etc/issue is missing or empty:' "$W/out" &&
  has '--INFO-- [issue004i] /etc/issue.net is missing or empty:' "$W/out" &&
  ok "missing banners: issue004i for both" || { bad "empty"; cat "$W/out"; }

# Clean legal banners
C=$W/clean; mkdir -p "$C/etc"
printf 'Authorised access only. All activity is monitored and logged.\n' > "$C/etc/issue"
printf 'Restricted system. Unauthorised access is prohibited.\n' > "$C/etc/issue.net"
run "$C" "$W/out"
[ ! -s "$W/out" ] && ok "clean legal banners: silent" || { bad "clean"; cat "$W/out"; }

# The comparison with the administrator's own templates, asked for with
# Tigris_Issue_Compare=Y: what the banners must be, to the byte, in
# files named issue and issue.net where config looks for a system's
# files (systems/Linux here). None ships: the wording is each site's.
EXTRA='Tigris_Issue_Compare=Y'
T=$W/tmpl; mkdir -p "$T/etc"
run "$T" "$W/out"
[ "`grep -c 'issue003w' "$W/out"`" = 2 ] && ! grep -q 'issue00[12]w' "$W/out" &&
  has '[issue003w] No administrator-provided issue file to compare /etc/issue with' "$W/out" &&
  has '[issue003w] No administrator-provided issue.net file to compare /etc/issue.net with' "$W/out" &&
  ok "no template to compare with, said for each by name: issue003w" || { bad "missing templates"; cat "$W/out"; }
cp "$W/issue" "$W/systems/Linux/issue"; cp "$W/issue.net" "$W/systems/Linux/issue.net"
cp "$W/issue" "$T/etc/issue"; cp "$W/issue.net" "$T/etc/issue.net"
run "$T" "$W/out"
! grep -q 'issue00[123]w' "$W/out" &&
  ok "banners that are the templates, compared: nothing" || { bad "templates"; cat "$W/out"; }
printf 'Welcome to the machine.\n' > "$T/etc/issue"
printf 'Welcome.\n' > "$T/etc/issue.net"
run "$T" "$W/out"
has '--WARN-- [issue001w] /etc/issue does not contain the designated content.' "$W/out" &&
  has '--WARN-- [issue002w] /etc/issue.net does not contain the designated content.' "$W/out" &&
  ! grep -q 'issue003w' "$W/out" &&
  ok "banners that differ from the templates: issue001w, issue002w" || { bad "differing banners"; cat "$W/out"; }
rm -f "$W/systems/Linux/issue" "$W/systems/Linux/issue.net"
EXTRA=

[ $fail -eq 0 ] && echo "PASS"
exit $fail
