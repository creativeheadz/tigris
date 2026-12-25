#!/bin/sh
#
# tests/wireguard_check.sh - check_wireguard against /etc/wireguard and
# systemd-networkd trees
#
# The check judges who can get to a key, not a mode on its own: a 0644
# configuration in the 0700 directory wg-quick's packages make is read
# by root alone and is no finding (it was a FAIL in 4.3.0), one in a
# directory anyone may enter is. Covered: the stock layout, the mode
# without the exposure, a key anyone reads, a configuration anyone
# writes, a group that is not root's, keys kept in files of their own
# (and a public key and a file that only looks like one, left alone),
# the directory itself, networkd's .netdev with the key inline and in
# the file it names, the group networkd wants, and names that hold
# blanks and shell syntax. As a user and as root: as root the files are
# given a group that is not root's, so both runs judge the same thing.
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

# the group the fixtures' files belong to: this user's, or as root one
# that is not root's
G=`id -g`
[ "$uid" = 0 ] && G=4242
KEY='AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='

# root NAME GROUPNAME: a fresh root whose group file calls the fixtures'
# group GROUPNAME
root()
{
  R=$W/$1; mkdir -p "$R/etc"
  printf 'root:x:0:0:root:/root:/bin/sh\n' > "$R/etc/passwd"
  printf 'root:x:0:\n%s:x:%s:\n' "$2" "$G" > "$R/etc/group"
}
# own FILE...: as root, give the fixtures their group
own() { [ "$uid" != 0 ] || chgrp "$G" "$@"; }
run()
{
  ( cd "$W" && TIGERHOMEDIR=$W TIGRIS_ROOT="$R" sh ./systems/Linux/2/check_wireguard ) > "$W/raw" 2>&1
  # one line a finding: its detail, which follows indented, joined on
  awk '/^--/ { if (l != "") print l; l = $0; next }
       /^ / { sub(/^ +/, " "); l = l $0; next }
       { if (l != "") print l; l = "" }
       END { if (l != "") print l }' "$W/raw" | grep '^--' | grep -v '^--CONFIG--' > "$W/out"
}
has() { grep -F -q -- "$1" "$W/out"; }
n()   { grep -c -- "$1" "$W/out"; }
conf() { printf '[Interface]\nAddress = 10.8.0.1/24\nPrivateKey = %s\n\n[Peer]\nPublicKey = %s\n' "$KEY" "$KEY" > "$1"; }

# --- nothing of WireGuard: nothing said, not even a heading
root none tunnel
run
[ ! -s "$W/raw" ] || ! grep -q 'WireGuard' "$W/raw" && [ ! -s "$W/out" ] &&
  ok "no WireGuard on the system: silent" || { bad "silent without WireGuard"; cat "$W/raw"; }

# --- the stock layout: 0700 directory, 0600 file
root stock tunnel
mkdir -p "$R/etc/wireguard"; conf "$R/etc/wireguard/wg0.conf"
chmod 700 "$R/etc/wireguard"; chmod 600 "$R/etc/wireguard/wg0.conf"
run
[ ! -s "$W/out" ] && grep -q "# Checking who can read WireGuard's keys" "$W/raw" &&
  ok "a 0600 configuration in a 0700 directory: nothing" || { bad "stock layout"; cat "$W/raw"; }

# --- a 0644 file nobody can get to: the directory keeps them out
chmod 644 "$R/etc/wireguard/wg0.conf"
run
[ ! -s "$W/out" ] && ok "a 0644 configuration in a 0700 directory is read by root alone: nothing" ||
  { bad "the mode without the exposure was reported"; cat "$W/out"; }

# --- the same file in a directory anyone may enter
chmod 755 "$R/etc/wireguard"
run
has "--FAIL-- [wgrd001f] \`/etc/wireguard/wg0.conf' holds a WireGuard private key and anyone can read it (-rw-r--r--)" &&
  [ "`n wgrd002w`" = 0 ] && [ "`n '^--'`" = 1 ] &&
  ok "a private key anyone can read: wgrd001f, and nothing about writing" || { bad "world-readable key"; cat "$W/out"; }
has "Run 'chown root:root /etc/wireguard/wg0.conf' and 'chmod 600 /etc/wireguard/wg0.conf', and replace the key" &&
  ok "the fix names the file and says to replace the key" || { bad "the fix"; cat "$W/out"; }

# --- anyone can write it
chmod 666 "$R/etc/wireguard/wg0.conf"
run
has '[wgrd001f]' && has "--WARN-- [wgrd002w] \`/etc/wireguard/wg0.conf' can be written by anyone (-rw-rw-rw-)" &&
  ok "a configuration anyone can write: wgrd002w beside wgrd001f" || { bad "world-writable configuration"; cat "$W/out"; }

# --- a group that is not root's
chmod 640 "$R/etc/wireguard/wg0.conf"; own "$R/etc/wireguard/wg0.conf"
run
has "[wgrd001f] \`/etc/wireguard/wg0.conf' holds a WireGuard private key and group tunnel can read it (-rw-r-----)" && [ "`n '^--'`" = 1 ] &&
  ok "a key a group other than root's can read: wgrd001f naming the group" || { bad "group-readable key"; cat "$W/out"; }
if [ "$uid" = 0 ]; then
  chgrp 0 "$R/etc/wireguard/wg0.conf"
  run
  [ ! -s "$W/out" ] && ok "a key root's own group can read is root's: nothing" || { bad "root's group"; cat "$W/out"; }
fi

# --- no key in the configuration: its mode matters for writing only
root keys tunnel
mkdir -p "$R/etc/wireguard"; chmod 755 "$R/etc/wireguard"
printf '[Interface]\nAddress = 10.8.0.1/24\nPostUp = wg set %%i private-key /etc/wireguard/privatekey\n' > "$R/etc/wireguard/wg0.conf"
printf '%s\n' "$KEY" > "$R/etc/wireguard/privatekey"
printf '%s\n' "$KEY" > "$R/etc/wireguard/publickey"
printf '%s\n' "$KEY" > "$R/etc/wireguard/laptop.psk"
printf 'rotate the keys in March\n' > "$R/etc/wireguard/notes.key"
printf '%s\n' "$KEY" > "$R/etc/wireguard/server.key"
chmod 644 "$R"/etc/wireguard/*; chmod 600 "$R/etc/wireguard/server.key"
run
has "[wgrd001f] \`/etc/wireguard/privatekey' holds a WireGuard private key and anyone can read it" &&
  has "[wgrd001f] \`/etc/wireguard/laptop.psk' holds a WireGuard preshared key and anyone can read it" && [ "`n wgrd001f`" = 2 ] &&
  ok "keys in files of their own, readable by anyone: wgrd001f for the private and the preshared one" || { bad "key files"; cat "$W/out"; }
[ "`n 'wg0.conf'`" = 0 ] && [ "`n 'publickey'`" = 0 ] && [ "`n 'notes.key'`" = 0 ] && [ "`n 'server.key'`" = 0 ] &&
  ok "a configuration without a key, a public key, a file that is no key and a 0600 key: left alone" || { bad "left alone"; cat "$W/out"; }

# --- the directory itself
root dir tunnel
mkdir -p "$R/etc/wireguard"; conf "$R/etc/wireguard/wg0.conf"; chmod 600 "$R/etc/wireguard/wg0.conf"; chmod 777 "$R/etc/wireguard"
run
has "--WARN-- [wgrd002w] \`/etc/wireguard' can be written by anyone (drwxrwxrwx)" && [ "`n wgrd001f`" = 0 ] &&
  ok "a directory anyone can write: wgrd002w for it" || { bad "writable directory"; cat "$W/out"; }

# --- systemd-networkd
root networkd staff
mkdir -p "$R/etc/systemd/network"
printf '[NetDev]\nName=wg0\nKind=wireguard\n\n[WireGuard]\nListenPort=51820\nPrivateKey=%s\n\n[WireGuardPeer]\nPublicKey=%s\nPresharedKey=%s\n' "$KEY" "$KEY" "$KEY" > "$R/etc/systemd/network/wg0.netdev"
printf '[NetDev]\nName=wg1\nKind=wireguard\n\n[WireGuard]\n# PrivateKey=%s\nPrivateKeyFile=/etc/wg1.key\n' "$KEY" > "$R/etc/systemd/network/wg1.netdev"
printf '[NetDev]\nName=br0\nKind=bridge\n' > "$R/etc/systemd/network/br0.netdev"
printf '%s\n' "$KEY" > "$R/etc/wg1.key"
chmod 644 "$R"/etc/systemd/network/*.netdev "$R/etc/wg1.key"
run
has "[wgrd001f] \`/etc/systemd/network/wg0.netdev' holds a WireGuard private key and anyone can read it" &&
  has "Run 'chown root:systemd-network /etc/systemd/network/wg0.netdev' and 'chmod 640 /etc/systemd/network/wg0.netdev'" &&
  ok "a .netdev with its key inline, readable by anyone: wgrd001f, with networkd's own fix" || { bad "netdev inline"; cat "$W/out"; }
has "[wgrd001f] \`/etc/wg1.key' holds a WireGuard private key and anyone can read it" &&
  ok "the file PrivateKeyFile= names is judged: wgrd001f" || { bad "PrivateKeyFile"; cat "$W/out"; }
[ "`n 'wg1.netdev'`" = 0 ] && [ "`n 'br0.netdev'`" = 0 ] && [ "`n wgrd001f`" = 2 ] &&
  ok "a .netdev that only names a key file, a commented key and a bridge: left alone" || { bad "netdev left alone"; cat "$W/out"; }
chmod 640 "$R/etc/systemd/network/wg0.netdev" "$R/etc/wg1.key"; own "$R/etc/systemd/network/wg0.netdev" "$R/etc/wg1.key"
run
[ "`n wgrd001f`" = 2 ] && has "group staff can read it" &&
  ok "0640 and a group that is not networkd's: wgrd001f naming the group" || { bad "netdev group"; cat "$W/out"; }
printf 'root:x:0:\nsystemd-network:x:%s:\n' "$G" > "$R/etc/group"
run
[ ! -s "$W/out" ] && ok "0640 and group systemd-network, as networkd wants it: nothing" || { bad "networkd's own group"; cat "$W/out"; }

# --- names with blanks and shell syntax are named, never run
root hostile tunnel
mkdir -p "$R/etc/wireguard"; chmod 755 "$R/etc/wireguard"
evil='a b`>pwned.wg`;$(>pwned.wg2).conf'
conf "$R/etc/wireguard/$evil"; chmod 644 "$R/etc/wireguard/$evil"
run
has '[wgrd001f]' && has 'a b`>pwned.wg`;$(>pwned.wg2).conf' && [ -z "`find "$W" -name 'pwned.*' 2>/dev/null`" ] &&
  ok "a configuration whose name holds blanks and commands is reported by name, and nothing runs" || { bad "hostile name"; cat "$W/raw"; find "$W" -name 'pwned.*'; }

[ $fail -eq 0 ] && echo "PASS"
exit $fail
