#!/bin/sh
#
# tests/modern_checks_check.sh - check_ssh_keys, check_wireguard, check_k8s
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

run_chk() {
  cp "$W/tigris.conf.base" "$W/tigris.conf"
  echo "Tigris_Show_INFO_Msgs=Y" >> "$W/tigris.conf"
  ( cd "$W" && TIGERHOMEDIR=$W TIGRIS_ROOT="$2" sh "./systems/Linux/2/$1" ) 2>&1 |
    awk '/^--/ { if (l != "") print l; l = $0; next } /^ / { sub(/^ +/, " "); l = l $0; next } { if (l != "") print l; l = "" } END { if (l != "") print l }' |
    tr -s ' ' | grep '^--' | grep -v '^--CONFIG--' > "$3" || true
}
has() { grep -F -q -- "$1" "$2"; }

# --- check_ssh_keys ---
B=$W/ssh_bad; mkdir -p "$B/etc" "$B/root/.ssh" "$B/home/alice/.ssh"
printf 'root:x:0:0:root:/root:/bin/bash\nalice:x:1000:1000::/home/alice:/bin/bash\n' > "$B/etc/passwd"
printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest root@box\n' > "$B/root/.ssh/authorized_keys"
printf 'ssh-dss AAAAB3NzaC1kc3MAAACBATest alice@old\n' > "$B/home/alice/.ssh/authorized_keys"
chmod 700 "$B/root/.ssh"; chmod 600 "$B/root/.ssh/authorized_keys"
chmod 775 "$B/home/alice/.ssh"; chmod 664 "$B/home/alice/.ssh/authorized_keys"
run_chk check_ssh_keys "$B" "$W/out"
has '--WARN-- [sshk001w]' "$W/out" &&
  has '--WARN-- [sshk002w]' "$W/out" &&
  has '--INFO-- [sshk003i]' "$W/out" &&
  ok "check_ssh_keys: DSA (sshk001w), writable .ssh/ak (sshk002w), unrestricted root key (sshk003i)" || { bad "ssh_keys bad"; cat "$W/out"; }

C=$W/ssh_clean; mkdir -p "$C/etc" "$C/root/.ssh" "$C/home/alice/.ssh"
printf 'root:x:0:0:root:/root:/bin/bash\nalice:x:1000:1000::/home/alice:/bin/bash\n' > "$C/etc/passwd"
printf 'from="10.0.0.1",command="/usr/local/bin/backup" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest backup@box\n' > "$C/root/.ssh/authorized_keys"
printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest alice@box\n' > "$C/home/alice/.ssh/authorized_keys"
chmod 700 "$C/root/.ssh" "$C/home/alice/.ssh"
chmod 600 "$C/root/.ssh/authorized_keys" "$C/home/alice/.ssh/authorized_keys"
run_chk check_ssh_keys "$C" "$W/out"
[ ! -s "$W/out" ] && ok "check_ssh_keys clean: silent" || { bad "ssh_keys clean"; cat "$W/out"; }

# --- check_wireguard ---
WB=$W/wg_bad; mkdir -p "$WB/etc/wireguard"
printf '[Interface]\nPrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=\n' > "$WB/etc/wireguard/wg0.conf"
chmod 664 "$WB/etc/wireguard/wg0.conf"
run_chk check_wireguard "$WB" "$W/out"
has '--FAIL-- [wgrd001f]' "$W/out" &&
  has '--WARN-- [wgrd002w]' "$W/out" &&
  ok "check_wireguard: readable PrivateKey (wgrd001f) and writable conf (wgrd002w)" || { bad "wg bad"; cat "$W/out"; }

chmod 600 "$WB/etc/wireguard/wg0.conf"
run_chk check_wireguard "$WB" "$W/out"
[ ! -s "$W/out" ] && ok "check_wireguard 600: silent" || { bad "wg clean"; cat "$W/out"; }

# --- check_k8s ---
KB=$W/k8s_bad; mkdir -p "$KB/etc/kubernetes/pki" "$KB/var/lib/kubelet" "$KB/etc/rancher/k3s"
printf 'apiVersion: v1\nkind: Config\n' > "$KB/etc/kubernetes/admin.conf"
printf 'apiVersion: v1\nkind: Config\n' > "$KB/etc/rancher/k3s/k3s.yaml"
chmod 644 "$KB/etc/kubernetes/admin.conf" "$KB/etc/rancher/k3s/k3s.yaml"
cat > "$KB/var/lib/kubelet/config.yaml" <<'EOF'
authentication:
  anonymous:
    enabled: true
authorization:
  mode: AlwaysAllow
EOF
printf 'PRIVATE KEY\n' > "$KB/etc/kubernetes/pki/ca.key"
chmod 640 "$KB/etc/kubernetes/pki/ca.key"
run_chk check_k8s "$KB" "$W/out"
has '--FAIL-- [kube001f]' "$W/out" &&
  has '--FAIL-- [kube002f]' "$W/out" &&
  has '--WARN-- [kube003w]' "$W/out" &&
  ok "check_k8s: world-readable kubeconfig (kube001f), kubelet anon/AlwaysAllow (kube002f), loose PKI key (kube003w)" || { bad "k8s bad"; cat "$W/out"; }

KC=$W/k8s_clean; mkdir -p "$KC/etc/kubernetes/pki" "$KC/var/lib/kubelet"
printf 'apiVersion: v1\nkind: Config\n' > "$KC/etc/kubernetes/admin.conf"
chmod 600 "$KC/etc/kubernetes/admin.conf"
cat > "$KC/var/lib/kubelet/config.yaml" <<'EOF'
authentication:
  anonymous:
    enabled: false
authorization:
  mode: Webhook
EOF
printf 'PRIVATE KEY\n' > "$KC/etc/kubernetes/pki/ca.key"
chmod 600 "$KC/etc/kubernetes/pki/ca.key"
run_chk check_k8s "$KC" "$W/out"
[ ! -s "$W/out" ] && ok "check_k8s clean: silent" || { bad "k8s clean"; cat "$W/out"; }

[ $fail -eq 0 ] && echo "PASS"
exit $fail
