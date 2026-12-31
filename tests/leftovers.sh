#!/usr/bin/env bash
# Claude Code's sandbox can leave empty placeholder files at the top of the repository. They must
# not end up in the change, and real files must.
# Usage: tests/leftovers.sh path/to/bloodyfixer
set -euo pipefail
BLOODYFIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
T=$(mktemp -d)
trap 'cd /; rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/dir"

fail() { echo "FAIL: $1" >&2; exit 1; }

cat > "$T/bin/claude" <<S
#!/usr/bin/env bash
: > .gitmodules; : > .env; : > yarn.lock; : > 'with space'
mkdir -p pkg; : > pkg/__init__.py
echo new > new.txt
: > emptied.txt
echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"outcome":"fixed","title":"Fix","body":"b","reason":""}}'
S
chmod +x "$T/bin/claude"

export PATH="$T/bin:$PATH" BLOODYFIXER_DIR="$T/dir" GITHUB_EVENT_PATH="$T/event.json" GITHUB_OUTPUT="$T/output"
echo '{"issue":{"number":5,"title":"t","body":"b"},"repository":{"default_branch":"main"}}' > "$T/event.json"
git init -q -b main "$T/work"
cd "$T/work"
git config user.name t; git config user.email t@example.com
echo text > emptied.txt; : > .nojekyll
git add -A; git commit -q -m base
GITHUB_SHA=$(git rev-parse HEAD); export GITHUB_SHA

"$BLOODYFIXER" fix 2> /dev/null
got=$(git diff --name-status "$GITHUB_SHA" refs/bloodyfixer/change | sort)
want=$(printf 'A\tnew.txt\nA\tpkg/__init__.py\nM\temptied.txt')
[ "$got" = "$want" ] || fail "the change is:
$got"
echo "ok: placeholders are left out and real files are kept"

# Placeholders alone are not a fix.
git update-ref -d refs/bloodyfixer/change; git reset -q --hard; git clean -qfdx
cat > "$T/bin/claude" <<S
#!/usr/bin/env bash
: > .gitmodules
echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"outcome":"fixed","title":"Fix","body":"b","reason":""}}'
S
if "$BLOODYFIXER" fix 2> /dev/null; then fail "accepted placeholders as a fix"; fi
echo "ok: placeholders alone are not a fix"
