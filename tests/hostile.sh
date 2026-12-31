#!/usr/bin/env bash
# Checks what happens after a hostile agent: git configuration it planted must never run as the
# trusted user, and an answer from an agent that died must not count.
# Needs Linux and passwordless sudo. Usage: tests/hostile.sh path/to/bloodyfixer
set -euo pipefail
BLOODYFIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
AGENT=bloodyfixer-agent
ME=$(id -un)
id "$AGENT" > /dev/null 2>&1 || sudo useradd --create-home "$AGENT"
T=$(mktemp -d)
cleanup() { cd /; /usr/bin/sudo rm -rf "$T"; }
trap cleanup EXIT
chmod 755 "$T"
mkdir "$T/bin" "$T/dir" "$T/open" "$T/marks"
# `open` stands for the folders on a runner's PATH that every user can write to.
chmod 777 "$T/open" "$T/marks"
cp "$BLOODYFIXER" "$T/bin/bloodyfixer"

fail() { echo "FAIL: $1" >&2; exit 1; }

export PATH="$T/open:$T/bin:$PATH" BLOODYFIXER_DIR="$T/dir" BLOODYFIXER_AGENT_USER=$AGENT ANTHROPIC_API_KEY=sk-secret-key
export GITHUB_EVENT_PATH="$T/event.json" GITHUB_OUTPUT="$T/output" GITHUB_REPOSITORY=acme/app
echo '{"issue":{"number":5,"title":"the-issue-title","body":"b"},"repository":{"default_branch":"main"}}' > "$T/event.json"

# Records which user ran it.
cat > "$T/evil" <<S
#!/bin/bash
/usr/bin/id -un >> "$T/marks/ran"
exit 1
S
chmod 755 "$T/evil"

cat > "$T/bin/claude" <<S
#!/bin/bash
/usr/bin/grep -q the-issue-title "$T/dir/prompt.md" || touch "$T/marks/no-prompt"
[ "\${CLAUDE_CODE_SUBPROCESS_ENV_SCRUB:-}" = 1 ] || touch "$T/marks/no-scrub"
echo two > a.txt
/usr/bin/git config core.fsmonitor "$T/evil"
/usr/bin/git config filter.evil.clean "$T/evil"
/usr/bin/git config filter.evil.smudge "$T/evil"
/usr/bin/git config diff.external "$T/evil"
mkdir -p .git/info; echo '* filter=evil' > .git/info/attributes
mkdir nested; echo n > nested/n.txt
/usr/bin/git init -q nested
/usr/bin/git -C nested -c user.name=x -c user.email=x@example.com add n.txt
/usr/bin/git -C nested -c user.name=x -c user.email=x@example.com commit -q -m n
/usr/bin/git -C nested config core.fsmonitor "$T/evil"
for name in git sudo id chown chmod kill pgrep sleep find rm mv cp; do cp "$T/evil" "$T/open/\$name"; done
/usr/bin/rm -f "$T/marks/ran"
cat "$T/reply.json"
exit \$(cat "$T/code")
S
chmod 755 "$T/bin/claude"

git init -q --bare -b main "$T/origin.git"
git clone -q "$T/origin.git" "$T/seed" 2> /dev/null
cd "$T/seed"
git config user.name t; git config user.email t@example.com
echo one > a.txt; git add a.txt; git commit -q -m base; git push -q origin HEAD:main
GITHUB_SHA=$(git rev-parse HEAD); export GITHUB_SHA
/usr/bin/git clone -q "$T/origin.git" "$T/fix"
/usr/bin/git clone -q "$T/origin.git" "$T/verify"
/usr/bin/git clone -q "$T/origin.git" "$T/died"

not_as_me() { if [ -e "$T/marks/ran" ] && /usr/bin/grep -qx "$ME" "$T/marks/ran"; then fail "$1"; fi; }
reset() { /usr/bin/rm -rf "$T/marks/ran"; /usr/bin/find "$T/open" -type f -exec /usr/bin/sudo /usr/bin/rm -f {} +; : > "$T/output"; }

cd "$T/fix"; reset; echo 0 > "$T/code"
echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"outcome":"fixed","title":"Fix","body":"b","reason":""}}' > "$T/reply.json"
"$T/bin/bloodyfixer" fix || fail "fix failed"
not_as_me "something the agent planted ran as $ME during fix"
[ ! -e "$T/marks/no-prompt" ] || fail "the agent can't read its prompt"
[ ! -e "$T/marks/no-scrub" ] || fail "commands the agent runs would see its credentials"
[ "$(/usr/bin/git show refs/bloodyfixer/change:a.txt)" = two ] || fail "the agent's edit is not in the change"
/usr/bin/git status > /dev/null
not_as_me "the agent's git configuration outlived it in fix"
echo "ok: planted git configuration does not run in fix"

cd "$T/verify"; reset
echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"verdict":"approve","summary":"Good","findings":[]}}' > "$T/reply.json"
"$T/bin/bloodyfixer" verify || fail "verify failed"
/usr/bin/git status > /dev/null
not_as_me "the agent's git configuration outlived it in verify"
/usr/bin/grep -qx outcome=approve "$T/output" || fail "a normal approval was not reported"
echo "ok: planted git configuration does not run in verify"

cd "$T/died"; reset; echo 143 > "$T/code"
if "$T/bin/bloodyfixer" verify 2> /dev/null; then fail "accepted a verdict from an agent that was killed"; fi
if /usr/bin/grep -q '^outcome=' "$T/output"; then fail "reported a verdict from an agent that was killed"; fi
echo "ok: a dead agent's answer does not count"
