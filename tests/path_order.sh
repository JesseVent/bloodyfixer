#!/usr/bin/env bash
# Claude Code starts programs by name, `bwrap` (its sandbox) among them. Takes the folders that the
# workflow puts on PATH and checks that system programs win over ones a setup planted. Needs yq.
set -euo pipefail
WORKFLOW=$(cd "$(dirname "$0")/.." && pwd)/.github/workflows/bloodyfixer.yml
T=$(mktemp -d)
trap 'cd /; rm -rf "$T"' EXIT
mkdir -p "$T/open" "$T/runner/bin"
yq -r '.jobs.fix1.steps[] | select(.name == "Install Bloodyfixer") | .run' "$WORKFLOW" | grep GITHUB_PATH > "$T/step.sh"
RUNNER_TEMP="$T/runner" GITHUB_PATH="$T/added" /bin/bash -e "$T/step.sh"
# GitHub puts each added folder in front of the ones before it.
later="$T/open:$PATH"
while read -r folder; do later="$folder:$later"; done < "$T/added"
[ "${later%%:*}" = "$T/runner/bin" ] || { echo "FAIL: our own folder is not first on PATH" >&2; exit 1; }
for n in sh env git ps which; do
  printf '#!/bin/bash\necho planted\n' > "$T/open/$n"; chmod 755 "$T/open/$n"
  found=$(PATH="$later" command -v "$n")
  [ "$found" != "$T/open/$n" ] || { echo "FAIL: a planted $n would run in place of the system's" >&2; exit 1; }
done
echo "ok: system programs come before anything a setup can plant"
