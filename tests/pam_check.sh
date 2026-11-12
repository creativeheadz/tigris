#!/bin/sh
#
# tests/pam_check.sh - check_pam against PAM stacks of its own
#
# Trees under Tigris_Sysctl_Root with the stacks distributions ship:
# Debian's common-auth and common-password (pam_unix only), Fedora's
# system-auth from authselect (pam_pwquality, controls in brackets),
# Arch's system-auth (pam_faillock), openSUSE's defaults in /usr/lib/pam.d
# with one overridden in /etc/pam.d.
#
TIGER=${TIGER:-`cd "\`dirname "$0"\`/.." && pwd`}
umask 022   # the tree copies and directories made here must be nobody else's to write
W=`mktemp -d`
trap 'rm -rf "$W"' 0
( cd "$TIGER" && tar --exclude=.git --exclude=./log --exclude=./run -cf - . ) | ( cd "$W" && tar -xf - )
mkdir -p "$W/run" "$W/log"
cp "$W/tigris.conf" "$W/tigris.conf.base"
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

go() {
  cp "$W/tigris.conf.base" "$W/tigris.conf"
  echo "Tigris_Sysctl_Root='$W/$1'" >> "$W/tigris.conf"
  ( cd "$W" && TIGERHOMEDIR=$W sh ./systems/Linux/2/check_pam ) 2>&1 |
    awk '/^--/ { if (l != "") print l; l = $0; next } /^ / { sub(/^ +/, " "); l = l $0; next } { if (l != "") print l; l = "" } END { if (l != "") print l }' |
    tr -s ' ' | grep '^--' | grep -v '^--CONFIG--' > "$W/out"
}
has()   { grep -F -q -- "$1" "$W/out"; }
count() { grep -c -- "$1" "$W/out"; }

d="$W/debian/etc/pam.d"; mkdir -p "$d"
cat > "$d/common-auth" <<'EOF'
# here are the per-package modules (the "Primary" block)
auth	[success=1 default=ignore]	pam_unix.so nullok
auth	requisite			pam_deny.so
auth	required			pam_permit.so
EOF
cat > "$d/common-password" <<'EOF'
password	[success=1 default=ignore]	pam_unix.so obscure yescrypt
# password requisite pam_pwquality.so retry=3
password	requisite			pam_deny.so
EOF
go debian
has '--WARN-- [pam001w] Passwords are not checked for quality' && has '--WARN-- [pam003w] Accounts are not locked' &&
  ok "Debian's defaults (pwquality commented out): pam001w and pam003w" || { bad "debian"; cat "$W/out"; }

f="$W/fedora/etc/pam.d"; mkdir -p "$f" "$W/fedora/etc/security"
cat > "$f/system-auth" <<'EOF'
auth        required                                     pam_env.so
auth        sufficient                                   pam_unix.so nullok
auth        required                                     pam_deny.so
password    requisite                                    pam_pwquality.so local_users_only
password    sufficient                                   pam_unix.so yescrypt shadow nullok use_authtok
password    required                                     pam_deny.so
EOF
go fedora
[ "`count pam001w`" = 0 ] && [ "`count pam002w`" = 0 ] && has '[pam003w]' &&
  ok "Fedora's authselect stack: quality (default minlen 8), no lockout" || { bad "fedora"; cat "$W/out"; }
echo 'minlen = 6' > "$W/fedora/etc/security/pwquality.conf"
go fedora
has '--WARN-- [pam002w] New passwords may be as short as 6 characters.' && ok "pwquality.conf minlen = 6: pam002w" || { bad "minlen conf"; cat "$W/out"; }
mkdir -p "$W/fedora/etc/security/pwquality.conf.d"; echo 'minlen = 14' > "$W/fedora/etc/security/pwquality.conf.d/50-site.conf"
go fedora
[ "`count pam002w`" = 0 ] && ok "a pwquality.conf.d file overrides it" || { bad "minlen conf.d"; cat "$W/out"; }
sed -i 's/pam_pwquality.so local_users_only/pam_pwquality.so local_users_only minlen=5/' "$f/system-auth"
go fedora
has 'as short as 5 characters' && ok "minlen= on the module line wins over the files" || { bad "minlen arg"; cat "$W/out"; }

a="$W/arch/etc/pam.d"; mkdir -p "$a"
cat > "$a/system-auth" <<'EOF'
#%PAM-1.0
auth       required                    pam_faillock.so      preauth
-auth      [success=2 default=ignore]  pam_systemd_home.so
auth       [success=1 default=bad]     pam_unix.so          try_first_pass nullok
auth       [default=die]               pam_faillock.so      authfail
-password  [success=1 default=ignore]  pam_systemd_home.so
password   required                    pam_unix.so          try_first_pass nullok shadow
EOF
go arch
has '[pam001w]' && [ "`count pam003w`" = 0 ] && ok "Arch's system-auth: faillock, no quality check" || { bad "arch"; cat "$W/out"; }
echo '-password  requisite  pam_pwquality.so retry=3' >> "$a/system-auth"
go arch
[ "`count .`" = 0 ] && ok "a quality module on a -password line counts" || { bad "dash type"; cat "$W/out"; }

s="$W/suse"; mkdir -p "$s/usr/lib/pam.d" "$s/etc/pam.d"
printf 'auth required pam_faillock.so preauth\nauth required pam_unix.so\n' > "$s/usr/lib/pam.d/common-auth"
printf 'password requisite pam_pwquality.so\n' > "$s/usr/lib/pam.d/common-password"
printf 'auth required pam_unix.so\n' > "$s/etc/pam.d/common-auth"
go suse
has '[pam003w]' && [ "`count pam001w`" = 0 ] &&
  ok "openSUSE: /usr/lib/pam.d read, a file of the same name in /etc/pam.d overrides it" || { bad "suse"; cat "$W/out"; }

mkdir -p "$W/none"; go none
[ "`count .`" = 0 ] && ok "no PAM: nothing said" || { bad "none"; cat "$W/out"; }

# ---- how new passwords are hashed (INFO shown; the hashing findings alone)
goh() {  # goh ROOT [offline]
  cp "$W/tigris.conf.base" "$W/tigris.conf"
  echo "Tigris_Show_INFO_Msgs=Y" >> "$W/tigris.conf"
  if [ "$2" = offline ]; then r=$W/$1; else r=; echo "Tigris_Sysctl_Root='$W/$1'" >> "$W/tigris.conf"; fi
  ( cd "$W" && TIGERHOMEDIR=$W TIGRIS_ROOT=$r sh ./systems/Linux/2/check_pam ) 2>&1 |
    awk '/^--/ { if (l != "") print l; l = $0; next } /^ / { sub(/^ +/, " "); l = l $0; next } { if (l != "") print l; l = "" } END { if (l != "") print l }' |
    tr -s ' ' | grep '^--' | grep 'pam00[45]' > "$W/out"
}
hroot() {  # hroot NAME PAM-LINE [LOGIN.DEFS-LINE...]: "-" for no PAM
  h=$W/$1; rm -rf "$h"; mkdir -p "$h/etc"
  [ "$2" = - ] || { mkdir -p "$h/etc/pam.d"; printf '%s\n' "$2" > "$h/etc/pam.d/common-password"; }
  shift 2
  [ $# -gt 0 ] && printf '%s\n' "$@" > "$h/etc/login.defs"
  :
}
quiet() { [ ! -s "$W/out" ]; }

goh debian
quiet && ok "Debian's pam_unix line names yescrypt: nothing said" || { bad "yescrypt"; cat "$W/out"; }
hroot h 'password required pam_unix.so obscure md5' 'ENCRYPT_METHOD SHA512'
goh h
has '--WARN-- [pam004w] New passwords are hashed with MD5 (the md5 option of pam_unix in a password stack).' && [ "`count .`" = 1 ] &&
  ok "pam_unix told md5: pam004w, whatever login.defs says" || { bad "md5"; cat "$W/out"; }
hroot h 'password required pam_unix.so bigcrypt' 'ENCRYPT_METHOD YESCRYPT'
goh h
has '[pam004w] New passwords are hashed with DES (the bigcrypt option' && ok "bigcrypt is DES: pam004w" || { bad "bigcrypt"; cat "$W/out"; }
hroot h 'password required pam_unix.so nullok' '# ENCRYPT_METHOD SHA512' 'UMASK 022'
goh h
has '[pam004w] New passwords are hashed with DES (pam_unix names no algorithm in a password stack and login.defs sets no ENCRYPT_METHOD' &&
  ok "no algorithm on the line and none in login.defs: the documented default, DES" || { bad "default DES"; cat "$W/out"; }
hroot h 'password required pam_unix.so nullok'
goh h
quiet && ok "no algorithm on the line and no login.defs at all: not guessed at" || { bad "no login.defs"; cat "$W/out"; }
hroot h 'password required pam_unix.so try_first_pass nullok shadow' 'ENCRYPT_METHOD YESCRYPT'
goh h
quiet && ok "Arch: no algorithm on the line, ENCRYPT_METHOD YESCRYPT: nothing said" || { bad "arch yescrypt"; cat "$W/out"; }
hroot h 'password required pam_unix.so nullok' 'ENCRYPT_METHOD SHA512'
goh h
has "--INFO-- [pam005i] New passwords are hashed with SHA512 at the C library's 5000 rounds (ENCRYPT_METHOD in login.defs, which pam_unix follows; no rounds are set)." && [ "`count .`" = 1 ] &&
  ok "openSUSE's shape, SHA512 from login.defs with no rounds: pam005i" || { bad "defs sha512"; cat "$W/out"; }
hroot h 'password required pam_unix.so nullok' 'ENCRYPT_METHOD SHA512' 'SHA_CRYPT_MIN_ROUNDS 100000'
goh h
quiet && ok "the same with SHA_CRYPT_MIN_ROUNDS set: nothing said" || { bad "defs rounds"; cat "$W/out"; }
hroot h 'password sufficient pam_unix.so try_first_pass use_authtok nullok sha512 shadow' 'ENCRYPT_METHOD SHA512' 'SHA_CRYPT_MIN_ROUNDS 100000'
goh h
has "[pam005i] New passwords are hashed with SHA512 at the C library's 5000 rounds (pam_unix names sha512 and no rounds=)." &&
  ok "RHEL's line, sha512 and no rounds=: pam005i; login.defs' rounds are not pam_unix's" || { bad "rhel sha512"; cat "$W/out"; }
hroot h 'password sufficient pam_unix.so sha512 shadow rounds=65536' 'ENCRYPT_METHOD SHA512'
goh h
quiet && ok "sha512 with rounds=65536: nothing said" || { bad "rounds set"; cat "$W/out"; }
hroot h 'password sufficient pam_unix.so sha256 rounds=1000' 'ENCRYPT_METHOD YESCRYPT'
goh h
has '[pam005i] New passwords are hashed with SHA256 at 1000 rounds' && ok "rounds= below the default is said" || { bad "low rounds"; cat "$W/out"; }
hroot h 'password required pam_unix.so md5 sha512 rounds=100000' 'ENCRYPT_METHOD YESCRYPT'
goh h
quiet && ok "md5 then sha512 on one line: the last one named counts" || { bad "last wins"; cat "$W/out"; }
hroot h 'password required pam_unix.so yescrypt' 'ENCRYPT_METHOD MD5'
goh h
has '--WARN-- [pam004w] New passwords are hashed with MD5 (ENCRYPT_METHOD in login.defs).' && [ "`count .`" = 1 ] &&
  ok "ENCRYPT_METHOD MD5 beside a sound pam_unix line: pam004w for what reads login.defs" || { bad "defs md5"; cat "$W/out"; }
# without PAM only what login.defs says outright is judged
hroot h - 'ENCRYPT_METHOD DES'
goh h
has '[pam004w] New passwords are hashed with DES (ENCRYPT_METHOD in login.defs).' && ok "no PAM, ENCRYPT_METHOD DES: pam004w" || { bad "nopam des"; cat "$W/out"; }
hroot h - 'MD5_CRYPT_ENAB yes'
goh h
has '[pam004w] New passwords are hashed with MD5 (MD5_CRYPT_ENAB yes in login.defs' && ok "no PAM, MD5_CRYPT_ENAB yes: pam004w" || { bad "nopam md5enab"; cat "$W/out"; }
hroot h - 'MD5_CRYPT_ENAB yes' 'ENCRYPT_METHOD SHA512' 'SHA_CRYPT_MAX_ROUNDS 50000'
goh h
quiet && ok "ENCRYPT_METHOD stands over MD5_CRYPT_ENAB, and its rounds are set: nothing said" || { bad "nopam superseded"; cat "$W/out"; }
hroot h - 'ENCRYPT_METHOD SHA512'
goh h
has '[pam005i] New passwords are hashed with SHA512' && has 'with no SHA_CRYPT_MIN_ROUNDS' && ok "no PAM, SHA512 with no rounds: pam005i" || { bad "nopam sha512"; cat "$W/out"; }
hroot h - 'UMASK 022'
goh h
quiet && ok "no PAM and a login.defs that names no method (Alpine's): not guessed at" || { bad "nopam silent"; cat "$W/out"; }
# openSUSE's /usr/etc/login.defs, a drop-in over it, and an offline root
hroot h 'password required pam_unix.so nullok'
mkdir -p "$W/h/usr/etc" "$W/h/etc/login.defs.d"; echo 'ENCRYPT_METHOD MD5' > "$W/h/usr/etc/login.defs"
goh h offline
has '[pam004w] New passwords are hashed with MD5 (ENCRYPT_METHOD in login.defs).' &&
  ok "an offline root with /usr/etc/login.defs: read" || { bad "usr/etc"; cat "$W/out"; }
echo 'ENCRYPT_METHOD YESCRYPT' > "$W/h/etc/login.defs.d/50-site.defs"
goh h offline
quiet && ok "a login.defs.d drop-in is read after it, and the last line counts" || { bad "drop-in"; cat "$W/out"; }

[ $fail -eq 0 ] && echo "PASS"
exit $fail
