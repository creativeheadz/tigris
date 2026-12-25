#!/bin/sh
#
# tests/sshkeys_check.sh - check_ssh_keys against homes with .ssh in them
#
# Each account's .ssh and authorized_keys: who else can write them
# (sshk002w), DSA keys (sshk001w), RSA keys under 2048 bits (sshk004w),
# and root's keys that nothing limits (sshk003i). Covered: a tidy system,
# each finding with its count and its noun, modes and owners, a file that
# is a symbolic link (judged by what it leads to: it was reported as
# writable by everyone in 4.3.0), lines with options as sshd reads them,
# an account with uid 0 under another name, authorized_keys2, and names
# and contents that hold shell syntax. As a user and as root: as root the
# homes are given to an ordinary uid, so owners mean what they mean as a
# user. The keys are of the right shape and length and no more: the check
# reads types and lengths, not mathematics.
#
TIGER=${TIGER:-`cd "\`dirname "$0"\`/.." && pwd`}
umask 022
W=`mktemp -d`
trap 'rm -rf "$W"' 0
( cd "$TIGER" && tar --exclude=.git --exclude=./log --exclude=./run -cf - . ) | ( cd "$W" && tar -xf - )
mkdir -p "$W/run" "$W/log"
uid=`id -u`
[ "$uid" = 0 ] && chown -R 0:0 "$W"
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
echo "Tigris_Show_INFO_Msgs=Y" >> "$W/tigris.conf"
echo "Tigris_Output_Width=0" >> "$W/tigris.conf"

# U owns the homes: this user, or as root an ordinary uid
U=$uid; G=`id -g`
[ "$uid" = 0 ] && { U=4242; G=4242; }

pad() { awk -v n="$1" 'BEGIN { s = ""; while (length(s) < n) s = s "A"; print s }'; }
ED="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI`pad 43`"
RSA1024="ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAAAgQ`pad 166`"
RSA2048="ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQ`pad 334`"
DSA="ssh-dss AAAAB3NzaC1kc3MAAACBA`pad 560`"

# root NAME: a fresh root with root, alice (uid U, in a group of her
# own, G) and bob (uid U+1, in his)
root()
{
  R=$W/$1; mkdir -p "$R/etc" "$R/root/.ssh" "$R/home/alice/.ssh" "$R/home/bob"
  cat > "$R/etc/passwd" <<EOF
root:x:0:0:root:/root:/bin/sh
alice:x:$U:$G::/home/alice:/bin/sh
bob:x:$((U + 1)):$((G + 1))::/home/bob:/bin/sh
nohome:x:$((U + 2)):$((G + 1))::nowhere:/bin/sh
EOF
  printf 'root:x:0:\nalice:x:%s:\nbob:x:%s:\n' "$G" "$((G + 1))" > "$R/etc/group"
  chmod 700 "$R/root/.ssh" "$R/home/alice/.ssh"
}
# settle: modes closed, and as root the homes given to their accounts
settle()
{
  [ "$uid" != 0 ] || { chown -R "$U:$G" "$R/home"; chown -R 0:0 "$R/root"; }
}
run()
{
  ( cd "$W" && TIGERHOMEDIR=$W TIGRIS_ROOT="$R" sh ./systems/Linux/2/check_ssh_keys ) > "$W/raw" 2>&1
  awk '/^--/ { if (l != "") print l; l = $0; next }
       /^ / { sub(/^ +/, " "); l = l $0; next }
       { if (l != "") print l; l = "" }
       END { if (l != "") print l }' "$W/raw" | grep '^--' | grep -v '^--CONFIG--' > "$W/all"
  # as a user, root's files in the fixture are this user's and not
  # root's, which is a true sshk002w about the fixture: set aside
  if [ "$uid" = 0 ]; then cp "$W/all" "$W/out"; else grep -v "sshk002w.*\`/root/" "$W/all" > "$W/out"; fi
}
has() { grep -F -q -- "$1" "$W/out"; }
n()   { grep -c -- "$1" "$W/out"; }

# --- a tidy system
root tidy
printf 'from="192.0.2.10",command="/usr/local/bin/backup --pull /srv" %s backup@vault\n' "$ED" > "$R/root/.ssh/authorized_keys"
printf '# my laptop\n\n%s alice@laptop\n%s alice@desk\n' "$ED" "$RSA2048" > "$R/home/alice/.ssh/authorized_keys"
chmod 600 "$R/root/.ssh/authorized_keys" "$R/home/alice/.ssh/authorized_keys"
settle; run
[ ! -s "$W/out" ] && grep -q "# Checking the accounts' authorized SSH keys" "$W/raw" &&
  ok "limited root key, Ed25519 and RSA 2048, closed modes: nothing" || { bad "tidy system"; cat "$W/out"; }

# --- DSA and short RSA, one and several
root weak
printf '%s old@box\n%s alice@laptop\n%s older@box\n' "$DSA" "$ED" "$RSA1024" > "$R/home/alice/.ssh/authorized_keys"
chmod 600 "$R/home/alice/.ssh/authorized_keys"
settle; run
has "--WARN-- [sshk001w] \`/home/alice/.ssh/authorized_keys' holds a DSA key for alice" &&
  has "--WARN-- [sshk004w] \`/home/alice/.ssh/authorized_keys' holds an RSA key shorter than 2048 bits for alice" && [ "`n '^--'`" = 2 ] &&
  ok "one DSA key and one short RSA key: sshk001w and sshk004w, each in the singular" || { bad "weak keys"; cat "$W/out"; }
printf '%s a\n%s b\n%s c\n%s d\n%s e\n' "$DSA" "$DSA" "$RSA1024" "$RSA1024" "$RSA1024" > "$R/home/alice/.ssh/authorized_keys"
run
has "holds 2 DSA keys for alice" && has "holds 3 RSA keys shorter than 2048 bits for alice" &&
  ok "several of each are counted, with their plural" || { bad "counts"; cat "$W/out"; }

# --- who can write them: a group that is the account's alone is the account
root loose
printf '%s alice@laptop\n' "$ED" > "$R/home/alice/.ssh/authorized_keys"
chmod 770 "$R/home/alice/.ssh"; chmod 660 "$R/home/alice/.ssh/authorized_keys"
settle; run
[ "`n sshk002w`" = 0 ] && ok "a .ssh the account's own private group may write (a package account's 0770): nothing" ||
  { bad "a private group was reported"; cat "$W/out"; }
# bob joins alice's group: now it is somebody else's way in
printf 'root:x:0:\nalice:x:%s:bob\nbob:x:%s:\n' "$G" "$((G + 1))" > "$R/etc/group"
chmod 775 "$R/home/alice/.ssh"; chmod 666 "$R/home/alice/.ssh/authorized_keys"
run
has "--WARN-- [sshk002w] \`/home/alice/.ssh' (drwxrwxr-x): its group can write it." &&
  has "[sshk002w] \`/home/alice/.ssh/authorized_keys' (-rw-rw-rw-): its group can write it, and anyone can write it. Whoever can write it can add a key and log in as alice." &&
  [ "`n sshk002w`" = 2 ] &&
  ok "a .ssh its group can write and a key file anyone can write: sshk002w for each, saying which" || { bad "loose modes"; cat "$W/out"; }
has "Run 'chown alice /home/alice/.ssh && chmod 700 /home/alice/.ssh'" && has "Run 'chown alice /home/alice/.ssh/authorized_keys && chmod 600 /home/alice/.ssh/authorized_keys'" &&
  ok "the fix: 700 for the directory, 600 for the file" || { bad "the fix"; cat "$W/out"; }

# --- another account's: bob's .ssh belongs to alice's uid
root owner
mkdir -p "$R/home/bob/.ssh"; chmod 700 "$R/home/bob/.ssh"
printf '%s bob@laptop\n' "$ED" > "$R/home/bob/.ssh/authorized_keys"; chmod 600 "$R/home/bob/.ssh/authorized_keys"
settle; run
has "[sshk002w] \`/home/bob/.ssh' (drwx------): it belongs to uid $U, not to bob or root." &&
  has "[sshk002w] \`/home/bob/.ssh/authorized_keys' (-rw-------): it belongs to uid $U, not to bob or root." &&
  ok "closed modes, but another account's files: sshk002w naming the owner" || { bad "another owner"; cat "$W/out"; }
if [ "$uid" = 0 ]; then
  chown -R 0:0 "$R/home/bob/.ssh"
  run
  [ "`n 'home/bob'`" = 0 ] && ok "keys root keeps for an account are that account's: nothing" || { bad "root-owned keys"; cat "$W/out"; }
fi

# --- a symbolic link is judged by what it leads to
root link
mkdir -p "$R/etc/keys"
printf '%s alice@laptop\n' "$ED" > "$R/etc/keys/alice"; chmod 600 "$R/etc/keys/alice"
ln -s /etc/keys/alice "$R/home/alice/.ssh/authorized_keys"
settle; [ "$uid" != 0 ] || chown "$U:$G" "$R/etc/keys/alice"
run
[ "`n sshk002w`" = 0 ] && ok "an authorized_keys that is a link to a 0600 file: nothing (a link's own mode is rwxrwxrwx)" ||
  { bad "the link was judged, not the file"; cat "$W/out"; }
chmod 646 "$R/etc/keys/alice"
run
has "[sshk002w] \`/home/alice/.ssh/authorized_keys' (-rw-r--rw-): anyone can write it." &&
  ok "the same link to a file anyone can write: sshk002w, with the file's mode" || { bad "link to a loose file"; cat "$W/out"; }
printf '%s old@box\n' "$DSA" > "$R/etc/keys/alice"; chmod 600 "$R/etc/keys/alice"
run
has '[sshk001w]' && ok "and the keys behind the link are read: sshk001w" || { bad "keys behind a link"; cat "$W/out"; }

# --- root's keys, as sshd reads each line
root rootkeys
{
  printf '%s admin@laptop\n' "$ED"
  printf 'no-pty,no-agent-forwarding %s tunnel@gw\n' "$ED"
  printf 'from="192.0.2.10" %s nagios@mon\n' "$ED"
  printf 'command="/usr/bin/rsync --server -a . /backup" %s backup@vault\n' "$ED"
  printf 'restrict,command="echo ssh-dss AAAA no key here" %s job@ci\n' "$ED"
  printf 'not a key at all\n'
} > "$R/root/.ssh/authorized_keys"
chmod 600 "$R/root/.ssh/authorized_keys"
printf '%s alice@laptop\n' "$ED" > "$R/home/alice/.ssh/authorized_keys"; chmod 600 "$R/home/alice/.ssh/authorized_keys"
settle; run
has "--INFO-- [sshk003i] 2 keys in \`/root/.ssh/authorized_keys' log in as root from any address and may run any command" &&
  [ "`n sshk003i`" = 1 ] && [ "`n sshk001w`" = 0 ] &&
  ok "root's keys: the two with neither from= nor command= are counted, the limited ones and a key type inside command= are not" ||
  { bad "root's keys"; cat "$W/out"; }
printf '%s admin@laptop\n' "$ED" > "$R/root/.ssh/authorized_keys"
run
has "[sshk003i] A key in \`/root/.ssh/authorized_keys' logs in as root from any address" &&
  ok "one such key, in the singular" || { bad "one root key"; cat "$W/out"; }
[ "`n 'home/alice'`" = 0 ] && ok "an ordinary account's key without options is not root's concern: nothing" || { bad "alice's plain key"; cat "$W/out"; }

# --- uid 0 under another name, and authorized_keys2
root toor
mkdir -p "$R/toor/.ssh"; chmod 700 "$R/toor/.ssh"
printf 'toor:x:0:0::/toor:/bin/sh\n' >> "$R/etc/passwd"
printf '%s admin@laptop\n' "$ED" > "$R/toor/.ssh/authorized_keys2"; chmod 600 "$R/toor/.ssh/authorized_keys2"
settle; [ "$uid" != 0 ] || chown -R 0:0 "$R/toor"
run
grep -F -q "[sshk003i] A key in \`/toor/.ssh/authorized_keys2' logs in as toor from any address" "$W/all" &&
  ok "an account with uid 0 under another name is root, and authorized_keys2 is read: sshk003i" || { bad "toor"; cat "$W/all"; }

# --- what the image holds is data: names and lines with shell syntax
root hostile
evilhome="$R/home/e\`>pwned.home\`;\$(>pwned.home2)"
mkdir -p "$evilhome/.ssh"; chmod 777 "$evilhome/.ssh"
printf 'ev`>pwned.name`:x:%s:%s::/home/e`>pwned.home`;$(>pwned.home2):/bin/sh\n' "$((U + 5))" "$G" >> "$R/etc/passwd"
printf '`>pwned.line`\n$(>pwned.line2) %s x\ncommand="`>pwned.opt`" %s y\n%s "; >pwned.comment\n' "$ED" "$ED" "$DSA" > "$evilhome/.ssh/authorized_keys"
settle; run
[ -z "`find "$W" -name 'pwned.*' 2>/dev/null`" ] && has '[sshk001w]' && has '[sshk002w]' &&
  ok "an account, a home and key lines holding commands: reported, and nothing runs" || { bad "hostile root"; cat "$W/raw"; find "$W" -name 'pwned.*'; }

[ $fail -eq 0 ] && echo "PASS"
exit $fail
