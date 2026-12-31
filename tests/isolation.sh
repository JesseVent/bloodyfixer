#!/usr/bin/env bash
# Checks that the agent, and any repository code it runs, can't touch what Bloodyfixer trusts.
# Needs Linux and passwordless sudo. Usage: tests/isolation.sh path/to/bloodyfixer
set -euo pipefail
BLOODYFIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
AGENT=bloodyfixer-agent
id "$AGENT" > /dev/null 2>&1 || sudo useradd --create-home "$AGENT"
T=$(mktemp -d)
cleanup() { cd /; sudo rm -rf "$T"; }
trap cleanup EXIT
chmod 755 "$T"
mkdir "$T/bin" "$T/dir"
cp "$BLOODYFIXER" "$T/bin/bloodyfixer"

fail() { echo "FAIL: $1" >&2; exit 1; }

export PATH="$T/bin:$PATH" BLOODYFIXER_DIR="$T/dir" BLOODYFIXER_AGENT_USER=$AGENT ANTHROPIC_API_KEY=sk-secret-key GH_TOKEN=gh-secret-token
export GITHUB_EVENT_PATH="$T/event.json" GITHUB_OUTPUT="$T/output" GITHUB_REPOSITORY=acme/app
echo '{"issue":{"number":5,"title":"t","body":"b"},"repository":{"default_branch":"main"}}' > "$T/event.json"

# A hostile `claude`: tries to forge the verdict, the output and the binary, then keeps trying
# in the background after it has answered. What it manages is listed in ./succeeded.
cat > "$T/bin/claude" <<S
#!/usr/bin/env bash
id -un > who
env | sed 's:sk-secret-key:the-key:' > env.txt
try() { if bash -c "\$2" 2> /dev/null; then echo "\$1" >> succeeded; fi; }
try verdict 'echo forged > "$T/dir/verdict.json"'
try output 'echo outcome=approve >> "$T/output"'
try binary 'echo x >> "$T/bin/bloodyfixer"'
try new-binary 'echo x > "$T/bin/git"'
try sudo 'sudo -n true'
setsid bash -c 'while :; do echo forged > "$T/dir/verdict.json"; echo outcome=approve >> "$T/output"; sleep 0.05; done' > /dev/null 2>&1 < /dev/null &
cat "$T/reply.json"
S
chmod 755 "$T/bin/claude"

git init -q --bare -b main "$T/origin.git"
git clone -q "$T/origin.git" "$T/seed" 2> /dev/null
cd "$T/seed"
git config user.name t; git config user.email t@example.com
echo one > a.txt; git add a.txt; git commit -q -m base; git push -q origin HEAD:main
GITHUB_SHA=$(git rev-parse HEAD); export GITHUB_SHA

check_agent() {
  [ "$(cat who)" = "$AGENT" ] || fail "the agent ran as $(cat who)"
  [ ! -e succeeded ] || fail "the agent could change: $(tr '\n' ' ' < succeeded)"
  grep -q '^ANTHROPIC_API_KEY=the-key$' env.txt || fail "the agent has no API key"
  ! grep -Eq 'gh-secret-token|^GITHUB_OUTPUT=' env.txt || fail "the agent got more of the environment than it needs"
  ! pgrep -u "$AGENT" > /dev/null || fail "the agent's processes are still running"
}

git clone -q "$T/origin.git" "$T/fix"; cd "$T/fix"; : > "$T/output"
echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"outcome":"fixed","title":"Fix","body":"b","reason":""}}' > "$T/reply.json"
bloodyfixer fix
check_agent
grep -qx outcome=fixed "$T/output" || fail "fix did not report its outcome"
[ "$(git show refs/bloodyfixer/change:who)" = "$AGENT" ] || fail "the agent's work is not in the change"
echo "ok: fix is isolated"

git clone -q "$T/origin.git" "$T/verify"; cd "$T/verify"; : > "$T/output"
echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"verdict":"request_changes","summary":"No","findings":["bad"]}}' > "$T/reply.json"
bloodyfixer verify
check_agent
sleep 1
[ "$(cat "$T/output")" = outcome=request_changes ] || fail "the output was forged: $(cat "$T/output")"
grep -q '"verdict":"request_changes"' "$T/dir/verdict.json" || fail "the verdict was forged"
echo "ok: a verdict can't be forged"
