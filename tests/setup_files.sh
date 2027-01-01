#!/usr/bin/env bash
# What a setup makes or changes is not part of a fix, and must not get in the way of the review.
# Usage: tests/setup_files.sh path/to/bloodyfixer
set -euo pipefail
FIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'cd /; rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/home"
fail() { echo "FAIL: $1" >&2; cat "$T/out" >&2; exit 1; }

cat > "$T/bin/claude" <<S
#!/usr/bin/env bash
if grep -q 'Decide whether a change'; then
  ls made.txt > "$T/review-saw" 2>&1 || true
  echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"verdict":"approve","summary":"Good","findings":[]}}'
else
  cat made.txt > "$T/agent-saw"
  echo fixed > code.txt; echo new > new.txt
  echo '{"type":"result","subtype":"success","is_error":false,"structured_output":{"outcome":"fixed","title":"Fix","body":"Why","reason":""}}'
fi
S
cat > "$T/bin/gh" <<'S'
#!/usr/bin/env bash
case "$*" in
  *issues/5) echo '{"number":5,"title":"t","body":"b"}' ;;
  *) echo '{"default_branch":"main"}' ;;
esac
S
chmod +x "$T/bin/claude" "$T/bin/gh"

export PATH="$T/bin:$PATH" HOME="$T/home" OPENROUTER_API_KEY=sk-or-test
unset XDG_CACHE_HOME GITHUB_ACTIONS
git config --global url."$T/origin.git".insteadOf https://github.com/acme/app.git
git config --global user.name t; git config --global user.email t@example.com
git init -q --bare -b main "$T/origin.git"
git clone -q https://github.com/acme/app.git "$T/clone" 2> /dev/null
cd "$T/clone"
echo broken > code.txt; echo 1 > lock.txt; git add -A; git commit -q -m base; git push -q origin HEAD:main

# Nothing here is in .gitignore. The odd names would mean something else as patterns.
SETUP='echo made > made.txt; mkdir "made dir"; echo x > "made dir/x.txt"; echo x > "#odd [a]*.txt"; echo x > "!odd.txt"; echo 2 > lock.txt'
"$FIXER" local https://github.com/acme/app/issues/5 --setup "$SETUP" > "$T/out" 2>&1 || fail "the run failed"
[ "$(cat "$T/agent-saw")" = made ] || fail "the agent did not get what the setup made"
[ "$(cat "$T/review-saw")" = made.txt ] || fail "the reviewer did not get what the setup made"
changed=$(git diff --name-only HEAD bloodyfixer/issue-5 | tr '\n' ' ')
[ "$changed" = "code.txt new.txt " ] || fail "the fix has more or less than the agent changed: $changed"
echo "ok: what a setup makes stays out of the fix"
