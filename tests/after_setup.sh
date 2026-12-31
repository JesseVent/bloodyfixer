#!/usr/bin/env bash
# The steps after the project's setup hold the Claude key. Runs the workflow's own install step, then
# plants programs where a setup can write, and checks which ones those steps would find on PATH.
# Needs yq and node.
set -euo pipefail
WORKFLOW=$(cd "$(dirname "$0")/.." && pwd)/.github/workflows/bloodyfixer.yml
T=$(mktemp -d)
trap 'cd /; rm -rf "$T"' EXIT
mkdir -p "$T/open" "$T/runner/bin" "$T/fake"

# `npm`: installs a `claude` that needs node, into --prefix or else a folder that anyone can write to.
cat > "$T/fake/npm" <<S
#!/bin/bash
to="$T/open"
while [ \$# -gt 0 ]; do [ "\$1" != --prefix ] || to="\$2/bin"; shift; done
mkdir -p "\$to"; printf '#!/usr/bin/env node\nconsole.log("real claude")\n' > "\$to/claude"; chmod 755 "\$to/claude"
S
chmod 755 "$T/fake/npm"
yq -r '.jobs.fix1.steps[] | select(.name == "Install Claude Code") | .run' "$WORKFLOW" > "$T/step.sh"
[ -s "$T/step.sh" ] || { echo "FAIL: the workflow has no step that installs Claude Code" >&2; exit 1; }
RUNNER_TEMP="$T/runner" CLAUDE_VERSION=1.0.0 PATH="$T/fake:$PATH" /bin/bash -e "$T/step.sh"

for n in bash sh env node claude; do printf '#!/bin/bash\necho planted\n' > "$T/open/$n"; chmod 755 "$T/open/$n"; done
# As on a runner: our folder first, then folders that a setup may be able to write to.
later="$T/runner/bin:$T/open:$PATH"
for n in bash node claude; do
  found=$(PATH="$later" command -v "$n")
  [ "$found" = "$T/runner/bin/$n" ] || { echo "FAIL: after the setup, $n would be $found" >&2; exit 1; }
done
[ "$(PATH="$later" "$T/runner/bin/claude")" = "real claude" ] || { echo "FAIL: claude ran a planted program" >&2; exit 1; }
echo "ok: the steps after the setup find only trusted programs"
