#!/usr/bin/env bash
# Runs the workflow's own "Set up the project" step with a hostile setup: programs it plants on PATH
# must never run as the trusted user. Needs Linux, passwordless sudo and yq.
set -euo pipefail
WORKFLOW=$(cd "$(dirname "$0")/.." && pwd)/.github/workflows/bloodyfixer.yml
AGENT=bloodyfixer-agent
ME=$(id -un)
id "$AGENT" > /dev/null 2>&1 || sudo useradd --create-home "$AGENT"
T=$(mktemp -d)
trap 'cd /; /usr/bin/sudo /usr/bin/rm -rf "$T"' EXIT
chmod 755 "$T"
mkdir "$T/open" "$T/marks" "$T/runner"
chmod 777 "$T/open" "$T/marks"
printf '#!/bin/bash\n/usr/bin/id -un >> "%s/marks/ran"\nexit 1\n' "$T" > "$T/evil"; chmod 755 "$T/evil"
git init -q "$T/repo"; cd "$T/repo"
echo a > a.txt; git add a.txt; git -c user.name=t -c user.email=t@example.com commit -q -m base

yq -r '.jobs.fix1.steps[] | select(.name == "Set up the project") | .run' "$WORKFLOW" > "$T/step.sh"
[ -s "$T/step.sh" ] || { echo "FAIL: the workflow has no setup step" >&2; exit 1; }
export PATH="$T/open:$PATH" RUNNER_TEMP="$T/runner"
export SETUP="for n in rm mv id chown pkill git; do cp '$T/evil' '$T/open/'\$n; done"
code=0; /bin/bash -e "$T/step.sh" || code=$?
if [ -e "$T/marks/ran" ] && /usr/bin/grep -qx "$ME" "$T/marks/ran"; then echo "FAIL: a program the setup planted ran as $ME" >&2; exit 1; fi
[ "$code" = 0 ] || { echo "FAIL: the setup step failed" >&2; exit 1; }
/usr/bin/git -C "$T/repo" rev-parse HEAD > /dev/null
echo "ok: programs planted by the setup do not run as the trusted user"
