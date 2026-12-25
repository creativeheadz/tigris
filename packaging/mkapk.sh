#!/bin/sh
#
# packaging/mkapk.sh - an .apk of this checkout, for CI and testing
#
#   sh packaging/mkapk.sh [--throwaway-key | --release] [OUTDIR]
#
# Runs as a non-root user on Alpine (abuild refuses root): CI creates
# the builder first, in the abuild group with passwordless sudo, which
# is abuild's standard setup. The package version comes from the
# checkout's version file. The signing key is never made silently:
# without a flag the build needs a key already in abuild's directory (as the
# maintainer's release setup leaves it); --throwaway-key makes a
# throwaway key when the user has none (development and CI only);
# --release additionally proves the key is the maintainer's, whose
# public half is committed under packaging/keys
# (doc/release-signing.md). Writes tigris-<version>-r0.apk (and
# tigris-doc) into OUTDIR (default: the checkout). Needs abuild, tar
# and gzip.
#
# 11/10/2026 - No silent throwaway keys: the old script keygenned one
#             whenever the user had none, so a release .apk could be
#             signed by a key nobody can name. The key is explicit now.
# 12/24/2026 - abuild's directory is asked for, not assumed: abuild 3.18
#             (Alpine 3.25) keeps its keys under ~/.config/abuild when
#             there is no ~/.abuild, so the throwaway key was made there
#             and looked for here, and CI's apk job failed from the day
#             the runners pulled that Alpine. The same abuild writes its
#             packages under ~/.local/share/abuild, not ~/packages:
#             REPODEST is set to a directory of this script's own.
#
TIGER=${TIGER:-`cd "\`dirname "$0"\`/.." && pwd`}
MODE=dev
case "$1" in
  --throwaway-key) MODE=throwaway; shift;;
  --release) MODE=release; shift;;
  --*) echo "mkapk.sh: unknown flag $1"; exit 1;;
esac
OUT=${1:-$TIGER}

[ "`id -u`" = 0 ] && { echo "mkapk.sh: run as a non-root user (abuild refuses root)"; exit 1; }
for t in abuild tar gzip; do
  command -v $t >/dev/null 2>&1 || { echo "mkapk.sh: $t is needed"; exit 1; }
done
[ -d "$OUT" ] || { echo "mkapk.sh: $OUT is not a directory"; exit 1; }

# Where abuild keeps its keys and its abuild.conf: ABUILD_USERDIR when
# it is set, else the XDG directory where there is one (a newer abuild's
# choice), else ~/.abuild, which every abuild takes when told to.
# Settled once and exported, so abuild-keygen, abuild and this script
# agree whichever abuild this is.
if [ -z "$ABUILD_USERDIR" ]; then
  if [ -d "${XDG_CONFIG_HOME:-$HOME/.config}/abuild" ]; then ABUILD_USERDIR=${XDG_CONFIG_HOME:-$HOME/.config}/abuild
  else ABUILD_USERDIR=$HOME/.abuild
  fi
fi
export ABUILD_USERDIR
AD=$ABUILD_USERDIR

VERSION=`cat "$TIGER/version"`
W=`mktemp -d`
trap 'rm -rf "$W"' 0
mkdir "$W/build" "$W/packages"
# where abuild puts what it builds: here, wherever this abuild's own
# default is
REPODEST=$W/packages
export REPODEST
cp "$TIGER/packaging/APKBUILD" "$TIGER/packaging/tigris.post-upgrade" "$W/build/"
sed -i "s/^pkgver=.*/pkgver=$VERSION/" "$W/build/APKBUILD"
( cd "$TIGER" && tar --exclude=.git --exclude=./log --exclude=./run -cf - . ) | gzip > "$W/build/tigris-$VERSION.tar.gz"
cd "$W/build" || exit 1
abuild checksum >/dev/null || exit 1
case "$MODE" in
release)
  # A release .apk is signed by the maintainer's key and no other:
  # its public half must be committed, the private half must be in
  # place (offline with the maintainer, or a CI secret written to
  # abuild's directory), and the two must be the same key. Never a keygen.
  ls "$TIGER"/packaging/keys/*.rsa.pub >/dev/null 2>&1 || { echo "mkapk.sh: no maintainer key under packaging/keys (doc/release-signing.md)"; exit 1; }
  ls "$AD"/*.rsa >/dev/null 2>&1 || { echo "mkapk.sh: --release needs the maintainer key in $AD (doc/release-signing.md)"; exit 1; }
  MATCH=
  for k in "$TIGER"/packaging/keys/*.rsa.pub; do
    [ -f "$k" ] || continue
    for h in "$AD"/*.rsa.pub; do
      [ -f "$h" ] || continue
      cmp -s "$k" "$h" && MATCH=$h
    done
  done
  [ -n "$MATCH" ] || { echo "mkapk.sh: no key in $AD matches packaging/keys"; exit 1; }
  grep -q '^PACKAGER_PRIVKEY=' "$AD/abuild.conf" 2>/dev/null || { echo "mkapk.sh: no PACKAGER_PRIVKEY in $AD/abuild.conf: abuild signs only with the key it names (abuild-keygen -a writes it)"; exit 1; }
  sudo cp "$MATCH" /etc/apk/keys/ || exit 1
  ;;
throwaway)
  ls "$AD"/*.rsa >/dev/null 2>&1 || abuild-keygen -a -n -q || exit 1
  sudo cp "$AD"/*.rsa.pub /etc/apk/keys/ || exit 1
  ;;
*)
  ls "$AD"/*.rsa >/dev/null 2>&1 || { echo "mkapk.sh: no abuild key in $AD: pass --throwaway-key for a development key, --release for the maintainer build (doc/release-signing.md)"; exit 1; }
  sudo cp "$AD"/*.rsa.pub /etc/apk/keys/ || exit 1
  ;;
esac
touch "$W/before"
abuild -r || exit 1
APK=`find "$REPODEST" -name 'tigris-[0-9]*.apk' -newer "$W/before" 2>/dev/null | head -1`
[ -n "$APK" ] && [ -f "$APK" ] || { echo "mkapk.sh: no package built"; exit 1; }
find "$REPODEST" -name 'tigris-*.apk' -newer "$W/before" -exec cp {} "$OUT/" \; || exit 1
ls "$OUT"/tigris-*.apk
