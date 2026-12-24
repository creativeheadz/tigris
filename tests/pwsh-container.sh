#!/bin/sh
#
# tests/pwsh-container.sh - tests/windows_check.sh under PowerShell
#
#   sh tests/pwsh-container.sh [DIR]
#
# No runner and no development machine here has PowerShell installed, so
# the Windows engine's suite runs in Microsoft's PowerShell container,
# with Python's jsonschema added for the schema half. TIGRIS_REQUIRE_PWSH
# makes the suite fail, not pass, should either be missing there. With
# DIR, every finding id the engine reports is appended to DIR/log, for
# tests/fired.sh. The one place the image is named: CI's windows job,
# tests/local-ci.sh and tests/fired.sh all come through here.
#
# Not a *_check.sh: tests/all.sh runs in containers that have no docker.
#
TIGER=${TIGER:-`cd "\`dirname "$0"\`/.." && pwd`}
IMAGE=${TIGRIS_PWSH_IMAGE:-mcr.microsoft.com/powershell:alpine-3.20}
command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 ||
  { echo "SKIP: docker is needed to run PowerShell"; exit 0; }
if [ -n "$1" ]; then
  [ -d "$1" ] || { echo "pwsh-container.sh: $1 is not a directory"; exit 1; }
  docker run --rm -v "$TIGER:/tiger:ro" -v "$1:/out" -e TIGRIS_REQUIRE_PWSH=1 -e Tigris_Fired_Log=/out/log "$IMAGE" sh -c '
    apk add -q python3 py3-jsonschema >/dev/null 2>&1
    sh /tiger/tests/windows_check.sh; st=$?; chmod 644 /out/log 2>/dev/null; exit $st'
else
  docker run --rm -v "$TIGER:/tiger:ro" -e TIGRIS_REQUIRE_PWSH=1 "$IMAGE" sh -c '
    apk add -q python3 py3-jsonschema >/dev/null 2>&1
    sh /tiger/tests/windows_check.sh'
fi
