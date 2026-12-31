#!/usr/bin/env bash
# The agent must not be told that it runs in CI: many projects then do full release builds, which
# take several times longer than the builds a developer uses.
# Needs Linux and passwordless sudo. Usage: tests/agent_env.sh path/to/bloodyfixer
set -euo pipefail
BLOODYFIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
AGENT=bloodyfixer-agent
id "$AGENT" > /dev/null 2>&1 || sudo useradd --create-home "$AGENT"
T=$(mktemp -d)
cleanup() { cd /; sudo rm -rf "$T"; }
trap cleanup EXIT
chmod 755 "$T"
mkdir "$T/bin" "$T/dir" "$T/marks"
chmod 777 "$T/marks"
cat > "$T/bin/claude" <<S
#!/bin/bash
echo "\${CI-unset}" > "$T/marks/ci"
echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"outcome":"declined","title":"","body":"","reason":"No"}}'
S
chmod 755 "$T/bin/claude"
echo '{"issue":{"number":5,"title":"t","body":"b"},"repository":{"default_branch":"main"}}' > "$T/event.json"
git init -q -b main "$T/work"
cd "$T/work"
git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
export PATH="$T/bin:$PATH" CI=true BLOODYFIXER_DIR="$T/dir" BLOODYFIXER_AGENT_USER=$AGENT GITHUB_EVENT_PATH="$T/event.json" GITHUB_OUTPUT="$T/output"
GITHUB_SHA=$(git rev-parse HEAD); export GITHUB_SHA
"$BLOODYFIXER" fix
[ "$(cat "$T/marks/ci")" = unset ] || { echo "FAIL: the agent has CI=$(cat "$T/marks/ci")" >&2; exit 1; }
echo "ok: the agent is not told that it runs in CI"
