#!/bin/sh
#
# tests/k8s_check.sh - check_k8s against kubeadm, EKS and k3s node trees
#
# The kubelet's configuration is the one kubeadm writes, whole: 4.3.0
# read the webhook block's "enabled: true" as anonymous authentication
# and failed every stock node. Covered: a stock kubeadm node (nothing),
# anonymous authentication and AlwaysAllow in the file, a flag that
# overrides the file either way, a JSON configuration, k3s's
# kubelet-arg as a list and inline; kubeconfigs and the join token
# anyone can read, a kubeconfig a group may read (left alone); private
# keys anyone or another group can get to, a key under a directory that
# keeps everyone out and a .pem that holds no key (left alone); a
# machine that is no node; names and values holding shell syntax. As a
# user and as root: as root the files get a group that is not root's.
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
G=`id -g`
[ "$uid" = 0 ] && G=4242

root()
{
  R=$W/$1; mkdir -p "$R/etc"
  printf 'root:x:0:0:root:/root:/bin/sh\n' > "$R/etc/passwd"
  printf 'root:x:0:\nops:x:%s:\n' "$G" > "$R/etc/group"
}
own() { [ "$uid" != 0 ] || chgrp "$G" "$@"; }
run()
{
  ( cd "$W" && TIGERHOMEDIR=$W TIGRIS_ROOT="$R" sh ./systems/Linux/2/check_k8s ) > "$W/raw" 2>&1
  awk '/^--/ { if (l != "") print l; l = $0; next }
       /^ / { sub(/^ +/, " "); l = l $0; next }
       { if (l != "") print l; l = "" }
       END { if (l != "") print l }' "$W/raw" | grep '^--' | grep -v '^--CONFIG--' > "$W/out"
}
has() { grep -F -q -- "$1" "$W/out"; }
n()   { grep -c -- "$1" "$W/out"; }

# kubeadm NAME: a control-plane node as kubeadm leaves it
kubeadm()
{
  root "$1"
  mkdir -p "$R/etc/kubernetes/pki/etcd" "$R/var/lib/kubelet/pki" "$R/usr/lib/systemd/system/kubelet.service.d"
  cat > "$R/var/lib/kubelet/config.yaml" <<'EOF'
apiVersion: kubelet.config.k8s.io/v1beta1
authentication:
  anonymous:
    enabled: false
  webhook:
    cacheTTL: 0s
    enabled: true
  x509:
    clientCAFile: /etc/kubernetes/pki/ca.crt
authorization:
  mode: Webhook
  webhook:
    cacheAuthorizedTTL: 0s
    cacheUnauthorizedTTL: 0s
cgroupDriver: systemd
clusterDNS:
- 10.96.0.10
clusterDomain: cluster.local
containerRuntimeEndpoint: ""
healthzBindAddress: 127.0.0.1
healthzPort: 10248
kind: KubeletConfiguration
logging:
  flushFrequency: 0
  options:
    json:
      infoBufferSize: "0"
    text:
      infoBufferSize: "0"
  verbosity: 0
memorySwap: {}
rotateCertificates: true
staticPodPath: /etc/kubernetes/manifests
EOF
  printf 'KUBELET_KUBEADM_ARGS="--container-runtime-endpoint=unix:///var/run/containerd/containerd.sock --pod-infra-container-image=registry.k8s.io/pause:3.10"\n' > "$R/var/lib/kubelet/kubeadm-flags.env"
  cat > "$R/usr/lib/systemd/system/kubelet.service.d/10-kubeadm.conf" <<'EOF'
[Service]
Environment="KUBELET_KUBECONFIG_ARGS=--bootstrap-kubeconfig=/etc/kubernetes/bootstrap-kubelet.conf --kubeconfig=/etc/kubernetes/kubelet.conf"
Environment="KUBELET_CONFIG_ARGS=--config=/var/lib/kubelet/config.yaml"
EnvironmentFile=-/var/lib/kubelet/kubeadm-flags.env
EnvironmentFile=-/etc/default/kubelet
ExecStart=
ExecStart=/usr/bin/kubelet $KUBELET_KUBECONFIG_ARGS $KUBELET_CONFIG_ARGS $KUBELET_KUBEADM_ARGS $KUBELET_EXTRA_ARGS
EOF
  for f in admin.conf super-admin.conf controller-manager.conf scheduler.conf kubelet.conf; do
    printf 'apiVersion: v1\nkind: Config\nusers:\n- name: x\n  user:\n    client-key-data: AAAA\n' > "$R/etc/kubernetes/$f"; chmod 600 "$R/etc/kubernetes/$f"
  done
  for f in ca.key apiserver.key sa.key etcd/ca.key etcd/server.key; do
    printf -- '-----BEGIN RSA PRIVATE KEY-----\nAAAA\n-----END RSA PRIVATE KEY-----\n' > "$R/etc/kubernetes/pki/$f"; chmod 600 "$R/etc/kubernetes/pki/$f"
  done
  printf -- '-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n' > "$R/etc/kubernetes/pki/ca.crt"
  printf -- '-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n-----BEGIN EC PRIVATE KEY-----\nAAAA\n-----END EC PRIVATE KEY-----\n' > "$R/var/lib/kubelet/pki/kubelet-client-2026-12-01.pem"
  printf -- '-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n' > "$R/var/lib/kubelet/pki/kubelet.pem"
  chmod 600 "$R/var/lib/kubelet/pki/kubelet-client-2026-12-01.pem"; chmod 644 "$R/var/lib/kubelet/pki/kubelet.pem" "$R/etc/kubernetes/pki/ca.crt"
}

# --- no node at all
root none
run
[ ! -s "$W/out" ] && ! grep -q 'Kubernetes' "$W/raw" && ok "not a Kubernetes node: silent" || { bad "silent without Kubernetes"; cat "$W/raw"; }

# --- a stock kubeadm node
kubeadm stock
run
[ ! -s "$W/out" ] && grep -q "# Checking the Kubernetes node's credentials" "$W/raw" &&
  ok "a control-plane node as kubeadm leaves it: nothing (the webhook's 'enabled: true' is not anonymous access)" ||
  { bad "a stock kubeadm node was reported"; cat "$W/out"; }

# --- the kubelet's configuration says so
kubeadm anon
sed -i '/^  anonymous:$/{n;s/enabled: false/enabled: true/;}' "$R/var/lib/kubelet/config.yaml"
run
has "--FAIL-- [kube002f] The kubelet answers requests nobody has authenticated: authentication.anonymous.enabled is true in \`/var/lib/kubelet/config.yaml'" &&
  [ "`n '^--'`" = 1 ] && ok "anonymous authentication on in config.yaml: kube002f, once" || { bad "anonymous in the file"; cat "$W/out"; }
sed -i 's/^  mode: Webhook$/  mode: AlwaysAllow/' "$R/var/lib/kubelet/config.yaml"
run
has "[kube002f] The kubelet allows every request it is sent: authorization.mode is AlwaysAllow in \`/var/lib/kubelet/config.yaml'" && [ "`n kube002f`" = 2 ] &&
  ok "AlwaysAllow beside it: a second kube002f, each naming its setting" || { bad "AlwaysAllow in the file"; cat "$W/out"; }

# --- a flag overrides the file, as it does for the kubelet
printf 'KUBELET_KUBEADM_ARGS="--anonymous-auth=false --authorization-mode=Webhook --pod-infra-container-image=registry.k8s.io/pause:3.10"\n' > "$R/var/lib/kubelet/kubeadm-flags.env"
run
[ ! -s "$W/out" ] && ok "flags that close what the file opens: nothing" || { bad "closing flags"; cat "$W/out"; }
kubeadm flags
mkdir -p "$R/etc/default"
printf '# KUBELET_EXTRA_ARGS=--anonymous-auth=false\nKUBELET_EXTRA_ARGS="--anonymous-auth=true --authorization-mode=AlwaysAllow"\n' > "$R/etc/default/kubelet"
run
has "[kube002f] The kubelet answers requests nobody has authenticated: --anonymous-auth=true in \`/etc/default/kubelet'" &&
  has "[kube002f] The kubelet allows every request it is sent: --authorization-mode=AlwaysAllow in \`/etc/default/kubelet'" && [ "`n '^--'`" = 2 ] &&
  ok "flags that open what the file closes: kube002f for each, naming the file of the flag (a commented one is not read)" || { bad "opening flags"; cat "$W/out"; }

# --- a JSON configuration, as EKS writes it
root eks
mkdir -p "$R/etc/kubernetes/kubelet"
cat > "$R/etc/kubernetes/kubelet/kubelet-config.json" <<'EOF'
{
  "kind": "KubeletConfiguration",
  "apiVersion": "kubelet.config.k8s.io/v1beta1",
  "authentication": {
    "anonymous": {
      "enabled": true
    },
    "webhook": {
      "cacheTTL": "2m0s",
      "enabled": true
    },
    "x509": {
      "clientCAFile": "/etc/kubernetes/pki/ca.crt"
    }
  },
  "authorization": {
    "mode": "Webhook"
  }
}
EOF
run
has "[kube002f] The kubelet answers requests nobody has authenticated: authentication.anonymous.enabled is true in \`/etc/kubernetes/kubelet/kubelet-config.json'" && [ "`n '^--'`" = 1 ] &&
  ok "a JSON configuration with anonymous authentication on: kube002f" || { bad "JSON configuration"; cat "$W/out"; }
sed -i '/"anonymous": {/{n;s/true/false/;}' "$R/etc/kubernetes/kubelet/kubelet-config.json"
run
[ ! -s "$W/out" ] && ok "the same with it off, the webhook still on: nothing" || { bad "JSON, closed"; cat "$W/out"; }

# --- k3s
root k3s
mkdir -p "$R/etc/rancher/k3s/config.yaml.d" "$R/var/lib/rancher/k3s/server/tls"
printf 'apiVersion: v1\nkind: Config\n' > "$R/etc/rancher/k3s/k3s.yaml"; chmod 600 "$R/etc/rancher/k3s/k3s.yaml"
printf 'write-kubeconfig-mode: "0600"\ntoken: K10aaaa::server:bbbb\nkubelet-arg:\n  - "max-pods=200"\n' > "$R/etc/rancher/k3s/config.yaml"; chmod 600 "$R/etc/rancher/k3s/config.yaml"
printf -- '-----BEGIN EC PRIVATE KEY-----\nAAAA\n-----END EC PRIVATE KEY-----\n' > "$R/var/lib/rancher/k3s/server/tls/server-ca.key"
chmod 644 "$R/var/lib/rancher/k3s/server/tls/server-ca.key"; chmod 700 "$R/var/lib/rancher/k3s/server"
run
[ ! -s "$W/out" ] && ok "a k3s server with closed files, its keys under the 0700 server directory: nothing, whatever a key's own mode" ||
  { bad "stock k3s"; cat "$W/out"; }
chmod 644 "$R/etc/rancher/k3s/k3s.yaml" "$R/etc/rancher/k3s/config.yaml"
run
has "--FAIL-- [kube001f] \`/etc/rancher/k3s/k3s.yaml' holds a cluster administrator's credentials and anyone with an account here can read it (-rw-r--r--)" &&
  has "Take write-kubeconfig-mode out of the server's configuration" &&
  ok "k3s.yaml anyone can read: kube001f, and the fix names the setting that put it there" || { bad "k3s.yaml"; cat "$W/out"; }
has "[kube001f] \`/etc/rancher/k3s/config.yaml' holds the token that joins a machine to the cluster and anyone with an account here can read it" && [ "`n kube001f`" = 2 ] &&
  ok "the join token in a config.yaml anyone can read: kube001f" || { bad "join token"; cat "$W/out"; }
chmod 600 "$R/etc/rancher/k3s/k3s.yaml" "$R/etc/rancher/k3s/config.yaml"
printf 'kubelet-arg:\n- "anonymous-auth=true"\n- authorization-mode=AlwaysAllow\n' > "$R/etc/rancher/k3s/config.yaml.d/10-open.yaml"
run
has "[kube002f] The kubelet answers requests nobody has authenticated: kubelet-arg sets anonymous-auth=true in \`/etc/rancher/k3s/config.yaml.d/10-open.yaml'" &&
  has "kubelet-arg sets authorization-mode=AlwaysAllow in \`/etc/rancher/k3s/config.yaml.d/10-open.yaml'" && [ "`n kube002f`" = 2 ] &&
  ok "kubelet-arg as a list in a config.yaml.d file: kube002f for each" || { bad "kubelet-arg list"; cat "$W/out"; }
printf 'kubelet-arg: ["max-pods=200", "anonymous-auth=true"]\n' > "$R/etc/rancher/k3s/config.yaml.d/10-open.yaml"
run
[ "`n kube002f`" = 1 ] && has 'anonymous-auth=true' && ok "kubelet-arg written inline: kube002f" || { bad "kubelet-arg inline"; cat "$W/out"; }
printf 'kube-apiserver-arg:\n- "anonymous-auth=true"\nkubelet-arg:\n- "anonymous-auth=false"\n' > "$R/etc/rancher/k3s/config.yaml.d/10-open.yaml"
run
[ ! -s "$W/out" ] && ok "another component's anonymous-auth is not the kubelet's: nothing" || { bad "kube-apiserver-arg"; cat "$W/out"; }

# --- kubeconfigs and keys on a kubeadm node
kubeadm open
chmod 644 "$R/etc/kubernetes/admin.conf"
chmod 640 "$R/etc/kubernetes/scheduler.conf"; own "$R/etc/kubernetes/scheduler.conf"
run
has "--FAIL-- [kube001f] \`/etc/kubernetes/admin.conf' holds credentials for the cluster and anyone with an account here can read it (-rw-r--r--)" && [ "`n kube001f`" = 1 ] &&
  ok "admin.conf anyone can read: kube001f; a kubeconfig a group may read is the administrator's arrangement" || { bad "admin.conf"; cat "$W/out"; }
chmod 600 "$R/etc/kubernetes/admin.conf"
chmod 644 "$R/etc/kubernetes/pki/ca.key"
chmod 660 "$R/etc/kubernetes/pki/etcd/server.key"; own "$R/etc/kubernetes/pki/etcd/server.key"
chmod 644 "$R/var/lib/kubelet/pki/kubelet-client-2026-12-01.pem"
run
has "--WARN-- [kube003w] \`/etc/kubernetes/pki/ca.key' is a private key of the cluster and anyone can read it (-rw-r--r--)" &&
  has "[kube003w] \`/etc/kubernetes/pki/etcd/server.key' is a private key of the cluster and group ops can read it and group ops can write it (-rw-rw----)" &&
  has "[kube003w] \`/var/lib/kubelet/pki/kubelet-client-2026-12-01.pem' is a private key of the cluster and anyone can read it" && [ "`n kube003w`" = 3 ] &&
  ok "a CA key anyone reads, a key another group reads and writes, the kubelet's client key in its .pem: kube003w for each" || { bad "keys"; cat "$W/out"; }
[ "`n 'kubelet.pem'`" = 0 ] && [ "`n 'ca.crt'`" = 0 ] && [ "`n 'apiserver.key'`" = 0 ] &&
  ok "a .pem that holds only a certificate, a certificate and a 0600 key: left alone" || { bad "left alone"; cat "$W/out"; }
if [ "$uid" = 0 ]; then
  chgrp 0 "$R/etc/kubernetes/pki/etcd/server.key"
  run
  [ "`n 'etcd/server.key'`" = 0 ] && ok "a key root's own group may read and write is root's: nothing" || { bad "root's group"; cat "$W/out"; }
fi

# --- what the image holds is data
kubeadm hostile
evil='x`>pwned.k8s`;$(>pwned.k8s2).key'
printf 'PRIVATE KEY\n' > "$R/etc/kubernetes/pki/$evil"; chmod 644 "$R/etc/kubernetes/pki/$evil"
mkdir -p "$R/etc/systemd/system/kubelet.service.d"
printf 'x\n' > "$R/etc/systemd/system/kubelet.service.d/*.conf"
printf 'x\n' > "$R/etc/systemd/system/kubelet.service.d/a b\`>pwned.flag\`.conf"
printf 'authentication:\n  anonymous:\n    enabled: `>pwned.val`\nauthorization:\n  mode: $(>pwned.val2)\n' > "$R/var/lib/kubelet/config.yaml"
run
[ -z "`find "$W" -name 'pwned.*' 2>/dev/null`" ] && has '[kube003w]' && has 'x`>pwned.k8s`;$(>pwned.k8s2).key' &&
  ok "a key, drop-ins and settings whose names and values hold commands: the key is reported by name, and nothing runs" ||
  { bad "hostile root"; cat "$W/raw"; find "$W" -name 'pwned.*'; }

[ $fail -eq 0 ] && echo "PASS"
exit $fail
