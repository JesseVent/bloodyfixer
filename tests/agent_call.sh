#!/usr/bin/env bash
# Checks how Bloodyfixer calls Claude Code: the task arrives on stdin and the sandbox is always on.
# Usage: tests/agent_call.sh path/to/bloodyfixer
set -euo pipefail
BLOODYFIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
T=$(mktemp -d)
trap 'cd /; rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/dir"

fail() { echo "FAIL: $1" >&2; exit 1; }

cat > "$T/bin/claude" <<S
#!/usr/bin/env bash
cat > "$T/stdin"
printf '%s\n' "\$@" > "$T/args"
echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"outcome":"declined","title":"","body":"","reason":"No"}}'
S
chmod +x "$T/bin/claude"

export PATH="$T/bin:$PATH" BLOODYFIXER_DIR="$T/dir" GITHUB_EVENT_PATH="$T/event.json" GITHUB_OUTPUT="$T/output" GITHUB_SHA=unused
# Longer than a pipe holds (64 KB), so a write that isn't drained would hang or be cut short.
LONG=$(printf 'x%.0s' $(seq 1 200000))
echo "{\"issue\":{\"number\":5,\"title\":\"the-issue-title\",\"body\":\"$LONG the-end\"},\"repository\":{\"default_branch\":\"main\"}}" > "$T/event.json"
cd "$T"
"$BLOODYFIXER" fix 2> /dev/null

grep -q the-issue-title "$T/stdin" || fail "the task is not on stdin"
grep -q 'the-end' "$T/stdin" || fail "a long task is cut short"
! grep -q bypassPermissions "$T/args" || fail "permissions are bypassed"
grep -qx -- --settings "$T/args" || fail "no settings are passed"
grep -A1 -x -- --settings "$T/args" | tail -1 > "$T/settings.json"
for want in '.sandbox.enabled == true' '.sandbox.failIfUnavailable == true' '.sandbox.allowUnsandboxedCommands == false' '.sandbox.network.strictAllowlist == true' '(.sandbox.network.allowedDomains | length) > 0' '(.sandbox.network.allowedDomains | index("*")) == null'; do
  jq -e "$want" "$T/settings.json" > /dev/null || fail "settings: expected $want"
done
echo "ok: the task is on stdin and the sandbox is on"
