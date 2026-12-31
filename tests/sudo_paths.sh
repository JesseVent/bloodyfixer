#!/usr/bin/env bash
# sudo looks for programs in /usr/local/bin first, whatever PATH says, and every user on a GitHub
# runner can write there. So once a setup has run, sudo must be given full paths. Needs yq.
set -euo pipefail
WORKFLOW=$(cd "$(dirname "$0")/.." && pwd)/.github/workflows/bloodyfixer.yml
after=$(yq -r '.jobs.fix1.steps[] | select(.name == "Set up the project") | .run' "$WORKFLOW" | sed '1,/"\$SETUP"/d')
grep -q sudo <<< "$after" || { echo "FAIL: no sudo found after the setup, so this checks nothing" >&2; exit 1; }
if grep -E 'sudo +[^/]' <<< "$after"; then echo "FAIL: give sudo the full path, such as /usr/bin/chown" >&2; exit 1; fi
echo "ok: sudo is given full paths after the setup"
