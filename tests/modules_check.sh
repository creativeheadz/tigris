#!/bin/sh
#
# tests/modules_check.sh - check_modules on fixture systems
#
# A tree stands in for the running system (Tigris_Sysctl_Root: its
# /proc, /lib/modules and modprobe.d) or for an offline root
# (TIGRIS_ROOT). The stock tree is an Ubuntu's: SCTP, RDS and TIPC
# shipped, RDS's alias pointed at nothing, squashfs built in, no DCCP.
# Then each way of disabling a module, the ways that do not, DCCP's
# dependency, a module loaded past its modprobe.d line, a mounted
# filesystem, a kernel that loads nothing more, and an image with two
# kernels. INFO findings only show with Tigris_Show_INFO_Msgs=Y. Runs
# as a user and as root; the fixtures read the same for both.
#
TIGER=${TIGER:-`cd "\`dirname \"$0\"\`/.." && pwd`}
umask 022   # the tree copies and directories made here must be nobody else's to write
W=`mktemp -d`
trap 'rm -rf "$W"' 0
( cd "$TIGER" && tar --exclude=.git --exclude=./log --exclude=./run -cf - . ) | ( cd "$W" && tar -xf - )
mkdir -p "$W/run" "$W/log"
cp "$W/tigris.conf" "$W/tigris.conf.base"
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; cat "$W/out"; }
conf() {  # conf LINE...: the tigris.conf of the next run
  cp "$W/tigris.conf.base" "$W/tigris.conf"
  { echo "Tigris_Show_INFO_Msgs=Y"; for l; do echo "$l"; done; } >> "$W/tigris.conf"
}
findings() {
  awk '/^--/ { if (l != "") print l; l = $0; next } /^ / { sub(/^ +/, " "); l = l $0; next } { if (l != "") print l; l = "" } END { if (l != "") print l }' |
  tr -s ' ' | grep '^--' | grep -v '^--CONFIG--' > "$W/out" || true
}
live() {  # live TREE [CONF-LINE...]: check_modules with TREE as the running system
  t=$1; shift
  conf "Tigris_Sysctl_Root='$t'" "$@"
  ( cd "$W" && TIGERHOMEDIR=$W sh ./systems/Linux/2/check_modules ) 2>&1 | findings
}
offline() {  # offline ROOT: check_modules on an offline root
  conf
  ( cd "$W" && TIGERHOMEDIR=$W TIGRIS_ROOT="$1" sh ./systems/Linux/2/check_modules ) 2>&1 | findings
}
has() { grep -F -q -- "$1" "$W/out"; }
quiet() { [ ! -s "$W/out" ]; }

# tree NAME: a running system's tree, kernel 6.8.0-test, as Ubuntu ships it
tree() {
  T=$W/$1; K=$T/lib/modules/6.8.0-test
  mkdir -p "$T/etc/modprobe.d" "$T/usr/lib/modprobe.d" "$T/proc/sys/kernel" "$K"
  echo 6.8.0-test > "$T/proc/sys/kernel/osrelease"
  echo 0 > "$T/proc/sys/kernel/modules_disabled"
  echo 'BOOT_IMAGE=/vmlinuz-6.8.0-test root=/dev/sda1 ro quiet' > "$T/proc/cmdline"
  printf 'ext4 1000 1 - Live 0x0000000000000000\n' > "$T/proc/modules"
  printf '/dev/sda1 / ext4 rw,relatime 0 0\nproc /proc proc rw 0 0\n' > "$T/proc/mounts"
  {
    echo 'kernel/net/sctp/sctp.ko.zst: kernel/lib/libcrc32c.ko.zst'
    echo 'kernel/net/rds/rds.ko.zst:'
    echo 'kernel/net/tipc/tipc.ko.zst: kernel/net/ipv6/ip6_udp_tunnel.ko.zst'
    echo 'kernel/fs/cramfs/cramfs.ko.zst:'
    echo 'kernel/fs/udf/udf.ko.zst: kernel/lib/crc-itu-t.ko.zst'
    echo 'kernel/fs/hfsplus/hfsplus.ko.zst:'
  } > "$K/modules.dep"
  echo 'kernel/fs/squashfs/squashfs.ko' > "$K/modules.builtin"
  {
    echo '# Aliases extracted from modules themselves.'
    echo 'alias net-pf-2-proto-132 sctp'
    echo 'alias net-pf-10-proto-132 sctp'
    echo 'alias net-pf-21 rds'
    echo 'alias fs-cramfs cramfs'
    echo 'alias fs-udf udf'
    echo 'alias fs-hfsplus hfsplus'
  } > "$K/modules.alias"
  printf '# rare protocols\nalias net-pf-21 off\nalias net-pf-3 off\n' > "$T/etc/modprobe.d/blacklist-rare-network.conf"
}

tree stock
live "$T"
has '--INFO-- [mod001i] Nothing in modprobe.d disables these uncommon network protocols, which the kernel loads when asked for one: sctp, tipc.' &&
  ok "stock: SCTP and TIPC named; RDS, whose alias points at nothing, and DCCP, not shipped, are not" || bad "stock protocols"
has '--INFO-- [mod002i] Nothing in modprobe.d disables these uncommon filesystems, which the kernel loads when something is mounted with one: cramfs, hfsplus, udf.' &&
  ok "stock: the filesystems shipped as modules named; squashfs, built in, is not" || bad "stock filesystems"
! has mod003w && ok "stock: nothing loaded past modprobe.d" || bad "stock mod003w"

# the same tree with RDS's alias left alone: now it is on demand too
rm "$T/etc/modprobe.d/blacklist-rare-network.conf"
live "$T"
has 'asked for one: sctp, rds, tipc.' && ok "without the alias line RDS is named" || bad "rds without alias"

tree off
{
  echo 'install sctp /bin/false'
  echo 'blacklist tipc'
  echo 'alias net-pf-21 off'
  echo '  install cramfs /bin/true'
  echo 'install udf /usr/bin/false'
  echo 'blacklist hfsplus'
} > "$T/etc/modprobe.d/hardening.conf"
live "$T"
quiet && ok "install to true or false, blacklist, an alias to nothing: each disables, nothing said" || bad "disabled"

tree notoff
{
  echo '# install sctp /bin/false'
  echo 'install tipc /sbin/modprobe --ignore-install tipc'
  echo 'options udf foo=1'
  echo 'install cramfs /bin/false'
  echo 'blacklist hfsplus'
  echo 'alias net-pf-21 off'
} > "$T/etc/modprobe.d/half.conf"
live "$T"
has 'asked for one: sctp, tipc.' && has 'mounted with one: udf.' &&
  ok "a commented line, an install that loads it after all and an options line disable nothing" || bad "not disabled"

# a file in /etc hides the vendor's file of its name
tree hidden
echo 'install sctp /bin/false' > "$T/usr/lib/modprobe.d/sctp.conf"
echo 'install tipc /bin/false' > "$T/usr/lib/modprobe.d/tipc.conf"
: > "$T/etc/modprobe.d/sctp.conf"
live "$T"
has 'asked for one: sctp.' && ok "an empty /etc/modprobe.d file hides the vendor's of its name; another vendor file counts" || bad "hidden vendor file"

# DCCP arrives through dccp_ipv4 and dccp_ipv6
tree dccp
{ echo 'kernel/net/dccp/dccp.ko:'; echo 'kernel/net/dccp/dccp_ipv4.ko: kernel/net/dccp/dccp.ko'; echo 'kernel/net/dccp/dccp_ipv6.ko: kernel/net/dccp/dccp_ipv4.ko kernel/net/dccp/dccp.ko'; } >> "$K/modules.dep"
{ echo 'alias net-pf-2-proto-33-type-6 dccp_ipv4'; echo 'alias net-pf-10-proto-33-type-6 dccp_ipv6'; } >> "$K/modules.alias"
echo 'blacklist dccp' > "$T/etc/modprobe.d/dccp.conf"
live "$T" "Tigris_Modules_Protocols='dccp'" "Tigris_Modules_Filesystems=''"
has 'asked for one: dccp.' && ! has mod002i &&
  ok "a blacklist of dccp alone does not reach dccp_ipv4, which pulls it in" || bad "dccp blacklist"
echo 'install dccp /bin/false' > "$T/etc/modprobe.d/dccp.conf"
live "$T" "Tigris_Modules_Protocols='dccp'" "Tigris_Modules_Filesystems=''"
quiet && ok "an install line for dccp stops the dependency" || bad "dccp install"
printf 'blacklist dccp_ipv4\nblacklist dccp-ipv6\n' > "$T/etc/modprobe.d/dccp.conf"
live "$T" "Tigris_Modules_Protocols='dccp'" "Tigris_Modules_Filesystems=''"
quiet && ok "so do blacklists of both dccp_ipv4 and dccp-ipv6 (- and _ are one)" || bad "dccp both blacklisted"

# loaded: on demand, in use, or past a modprobe.d line
tree loaded
sed -i '/squashfs/d' "$K/modules.builtin"; echo 'kernel/fs/squashfs/squashfs.ko.zst:' >> "$K/modules.dep"
{
  echo 'sctp 500000 2 - Live 0x0000000000000000'
  echo 'hfsplus 172032 0 - Live 0x0000000000000000'
  echo 'squashfs 90000 3 - Live 0x0000000000000000'
  echo 'udf 150000 0 - Live 0x0000000000000000'
} >> "$T/proc/modules"
echo '/dev/loop0 /snap/core/1 squashfs ro,nodev,relatime 0 0' >> "$T/proc/mounts"
echo 'install udf /bin/false' > "$T/etc/modprobe.d/udf.conf"
live "$T"
has 'asked for one: sctp, tipc (loaded now: sctp).' && ok "a protocol loaded now is marked" || bad "loaded protocol"
has 'mounted with one: cramfs, hfsplus (loaded now, with none of the kind mounted: hfsplus).' &&
  ok "a mounted squashfs is in use and not named; hfsplus, loaded and unmounted, is marked" || bad "loaded filesystems"
has '--WARN-- [mod003w] Loaded although modprobe.d disables it: udf.' &&
  ok "udf loaded past its install line: mod003w" || bad "mod003w"

# the kernel's command line
tree cmdline
echo 'BOOT_IMAGE=/vmlinuz root=/dev/sda1 module_blacklist=sctp,cramfs modprobe.blacklist=tipc,udf,hfsplus quiet' > "$T/proc/cmdline"
live "$T"
quiet && ok "module_blacklist= and modprobe.blacklist= on the command line disable" || bad "command line"

tree sealed
echo 1 > "$T/proc/sys/kernel/modules_disabled"
live "$T"
quiet && ok "kernel.modules_disabled=1: nothing more loads, nothing said" || bad "modules_disabled"

tree only
live "$T" "Tigris_Modules_Protocols='tipc'" "Tigris_Modules_Filesystems='udf'"
has 'asked for one: tipc.' && has 'mounted with one: udf.' &&
  ok "Tigris_Modules_Protocols and _Filesystems name what is looked at" || bad "settings"

# no list of what the kernel ships (a container): nothing to judge
tree bare
rm -r "$T/lib/modules"
live "$T"
quiet && ok "no /lib/modules for the running kernel: nothing said" || bad "no modules directory"

# an offline root: every kernel it holds, and no word of what is loaded
tree image
O=$T/lib/modules/6.11.0-other; mkdir -p "$O"
echo 'kernel/fs/jffs2/jffs2.ko.xz:' > "$O/modules.dep"; : > "$O/modules.builtin"; : > "$O/modules.alias"
rm -r "$T/proc"
offline "$T"
has 'asked for one: sctp, tipc.' && has 'mounted with one: cramfs, hfsplus, jffs2, udf.' && ! grep -q 'loaded now' "$W/out" &&
  ok "an offline root: both its kernels' modules, nothing about what is loaded" || bad "offline"

[ $fail -eq 0 ] && echo "PASS"
exit $fail
