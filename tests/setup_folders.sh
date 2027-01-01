#!/usr/bin/env bash
# A file that the agent adds to a folder that the setup made is part of the fix.
# Usage: tests/setup_folders.sh path/to/bloodyfixer
set -euo pipefail
FIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
T=$(mktemp -d)
trap 'cd /; rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/dir"
cat > "$T/bin/claude" <<'S'
#!/usr/bin/env bash
cat > /dev/null
echo fixed > made/fix.txt
echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"outcome":"fixed","title":"Fix","body":"Why","reason":""}}'
S
chmod +x "$T/bin/claude"
echo '{"issue":{"number":5,"title":"t","body":"b"},"repository":{"default_branch":"main"}}' > "$T/event.json"
git init -q -b main "$T/work"; cd "$T/work"
git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
mkdir made; echo x > made/by-setup.txt
export PATH="$T/bin:$PATH" BLOODYFIXER_DIR="$T/dir" GITHUB_EVENT_PATH="$T/event.json" GITHUB_OUTPUT="$T/output"
GITHUB_SHA=$(git rev-parse HEAD); export GITHUB_SHA
"$FIXER" fix > "$T/log" 2>&1 || { cat "$T/log" >&2; echo "FAIL: the agent's file was not seen as a change" >&2; exit 1; }
changed=$(git diff --name-only "$GITHUB_SHA" refs/bloodyfixer/change)
[ "$changed" = made/fix.txt ] || { echo "FAIL: the fix has: $changed" >&2; exit 1; }
echo "ok: the agent can add files to a folder that the setup made"
