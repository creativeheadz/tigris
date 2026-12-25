#!/bin/sh
#
# tests/shlint.sh - sh -n and ShellCheck over the tree's shell scripts
#
#   sh tests/shlint.sh [syntax] [shellcheck]
#
# No argument runs both. The one list of what is a shell script here,
# for CI's lint job and for tests/local-ci.sh: each had a copy, the
# copies drifted (local-ci learned to pass over the release keys, the
# workflow did not), and from 10 November to 24 December 2026 the lint
# job died at its first step on a binary keyring, so none of the steps
# after it ran on any push.
#
# The syntax half: every tracked file under the scripts' directories that
# is not data (by name) and holds no NUL byte, through sh -n. A binary
# file added later is passed over and named, not parsed.
# The ShellCheck half: the entry points and the checks, at the error
# level. Without shellcheck installed it says SKIP and does not fail.
# (No comment here may begin with the tool's name and a colon: it reads
# such a line as a directive to itself, and stops.)
#
# Not a *_check.sh: it needs git, which the containers tests/all.sh
# runs in do not have.
#
TIGER=${TIGER:-`cd "\`dirname "$0"\`/.." && pwd`}
cd "$TIGER" || exit 1
want="$*"
[ -n "$want" ] || want="syntax shellcheck"
fail=0

git ls-files >/dev/null 2>&1 || { echo "SKIP: not a git checkout (or no git): nothing to list the scripts with"; exit 0; }

# is_data FILE: named as something that is not a shell script
is_data()
{
  case "$1" in
    tests/fixtures/*|*.c|*.pl|*.txt|*.lst|*.list|*.tmpl|*.xref|*README*|*/services|*/inetd|*_list|*signatures*|*advisories*|*baseline*|*embedlist*|*facl*|*.spec|*PKGBUILD*|*.gpg|*.pub|*.asc|*.SRCINFO|*/APKBUILD|*.json|*.md|*.ps1) return 0 ;;
  esac
  return 1
}

case " $want " in *" syntax "*)
  n=0; skipped=
  for f in $(git ls-files tiger tigris-diff tigris-accept tigris-explain tigris-export tigercron config initdefs scripts systems util tests packaging)
  do
    is_data "$f" && continue
    [ -f "$f" ] || continue
    head -1 "$f" | grep -q 'perl' && continue
    # a NUL byte: not text, whatever it is called
    if [ "`tr -d '\000' < "$f" | wc -c`" != "`wc -c < "$f"`" ]; then
      skipped="$skipped $f"; continue
    fi
    n=$((n+1))
    sh -n "$f" || { echo "sh -n failed: $f"; fail=1; }
  done
  echo "$n scripts checked"
  [ -z "$skipped" ] || echo "passed over, not text:$skipped"
  [ "$n" -gt 300 ] || { echo "FAIL only $n scripts found: the list is broken"; fail=1; }
  ;;
esac

case " $want " in *" shellcheck "*)
  if command -v shellcheck >/dev/null 2>&1; then
    shellcheck --version | sed -n 2p
    files=
    for f in tiger tigris-explain tigris-export tigris-diff tigris-accept tigercron config initdefs \
        util/realpath util/rootpath util/summary tests/*.sh packaging/*.sh \
        $(git ls-files scripts systems/Linux/2 systems/MacOSX/default systems/FreeBSD/default systems/default | grep -v '\.pl$\|README\|\.lst$\|\.tmpl$\|_list$\|signatures\|advisories\|baseline\|embedlist\|facl\|/services$\|/inetd$\|\.sh$')
    do
      head -1 "$f" | grep -q perl && continue
      files="$files $f"
    done
    # shellcheck disable=SC2086
    shellcheck -s sh -S error $files || fail=1
  else
    echo "SKIP: shellcheck is not installed"
  fi
  ;;
esac

exit $fail
