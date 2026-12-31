#!/usr/bin/env bash
# Checks `--check`: the project's own checks run on a fix, in a sandbox, before anyone reviews it.
# On Linux it needs bubblewrap, and with passwordless sudo it also runs as the agent's user.
# Usage: tests/check.sh path/to/bloodyfixer
set -euo pipefail
FIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
AGENT=bloodyfixer-agent
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'cd /; rm -rf "$T" 2> /dev/null || sudo rm -rf "$T"' EXIT
chmod 755 "$T"
mkdir "$T/bin" "$T/home" "$T/dir"
mkdir -m 777 "$T/open"

fail() { echo "FAIL: $1" >&2; [ ! -f "$T/out" ] || sed 's/^/  | /' "$T/out" >&2; exit 1; }
ok() { echo "ok: $1"; }
reply() { echo "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"structured_output\":$1}"; }

# `claude`: records its prompt and what it finds in its working tree.
cat > "$T/bin/claude" <<S
#!/usr/bin/env bash
cat > "$T/open/prompt"; echo run >> "$T/open/runs"
if grep -q 'Decide whether a change' "$T/open/prompt"; then
  sleep 1; ls -A . .claude > "$T/open/seen" 2> /dev/null; cat "$T/verdict.json"
else
  bash "$T/edit.sh" >&2; cat "$T/fix.json"
fi
S
cat > "$T/bin/gh" <<'S'
#!/usr/bin/env bash
case "$*" in
  *issues/5) echo '{"number":5,"title":"t","body":"b"}' ;;
  *) echo '{"default_branch":"main"}' ;;
esac
S
chmod 755 "$T/bin/claude" "$T/bin/gh"
reply '{"outcome":"fixed","title":"Fix","body":"Why","reason":""}' > "$T/fix.json"
reply '{"verdict":"approve","summary":"Good","findings":[]}' > "$T/verdict.json"

export PATH="$T/bin:$PATH" HOME="$T/home" OPENROUTER_API_KEY=sk-or-test BLOODYFIXER_MODEL=a/b
unset GITHUB_ACTIONS ANTHROPIC_API_KEY CLAUDE_CODE_OAUTH_TOKEN
git config --global url."$T/origin.git".insteadOf https://github.com/acme/app.git
git config --global user.name t; git config --global user.email t@example.com
git init -q --bare -b main "$T/origin.git"
git clone -q https://github.com/acme/app.git "$T/clone" 2> /dev/null
cd "$T/clone"
echo one > a.txt; printf '.claude\nbuilt\n' > .gitignore; git add -A; git commit -q -m base; git push -q origin HEAD:main

export GITHUB_SHA GITHUB_EVENT_PATH="$T/event.json" GITHUB_OUTPUT="$T/output" GITHUB_REPOSITORY=acme/app BLOODYFIXER_DIR="$T/dir"
GITHUB_SHA=$(git rev-parse HEAD)
echo '{"issue":{"number":5,"title":"t","body":"b"},"repository":{"default_branch":"main"}}' > "$T/event.json"
job() { cd "$T"; rm -rf "$T/work"; git clone -q "$T/origin.git" "$T/work"; cd "$T/work"; : > "$T/output"; rm -f "$T"/open/*; }
verify() { job; echo yes > built; BLOODYFIXER_CHECK=$1 "$FIXER" verify > "$T/out" 2>&1 || fail "verify failed"; }

checks() { # everything that holds however the agent is isolated
  rm -rf "$T/dir"; mkdir "$T/dir"; job
  echo 'echo two > a.txt' > "$T/edit.sh"
  BLOODYFIXER_CHECK='make the-lint' "$FIXER" fix > "$T/out" 2>&1 || fail "fix failed"
  grep -q 'make the-lint' "$T/open/prompt" || fail "the fixer is not told which check must pass"

  verify 'cat a.txt built; printf "bad byte \377\n"; echo "lint: a.txt is wrong" >&2; exit 3'
  grep -qx outcome=request_changes "$T/output" || fail "a failed check did not ask for changes"
  [ ! -e "$T/open/runs" ] || fail "a reviewer was paid for a fix that fails its check"
  for want in 'Ran: cat a.txt' 'lint: a.txt is wrong' 'exit code 3' two yes; do
    grep -qF "$want" "$T/dir/verdict.json" || fail "the finding does not have '$want': $(cat "$T/dir/verdict.json")"
  done
  ok "$1: a failed check goes back to the fixer without a review"

  verify 'false; true'
  grep -qx outcome=request_changes "$T/output" || fail "a failure in the middle of the commands was ignored"
  verify 'grep -qx two a.txt'
  grep -qx outcome=approve "$T/output" || fail "a passed check did not lead to a review"
  ok "$1: a passed check leads to a review"

  # What the check can reach. It reports in its output, because it may write nowhere else.
  verify "env; id -un; curl -sm3 https://example.com > /dev/null && echo has-\"\"network; echo x > '$T/open/escaped' || true; echo x > '$T/dir/escaped' || true; echo x > \"\$TMPDIR/t\" && echo has-\"\"tmp; exit 1"
  ! grep -qE 'sk-or-test|OPENROUTER' "$T/dir/verdict.json" || fail "the check got the key"
  ! grep -q has-network "$T/dir/verdict.json" || fail "the check has network access"
  grep -q has-tmp "$T/dir/verdict.json" || fail "the check has no temporary folder"
  [ ! -e "$T/open/escaped" ] && [ ! -e "$T/dir/escaped" ] || fail "the check wrote outside its copy"
  [ -z "${BLOODYFIXER_AGENT_USER:-}" ] || grep -q "$AGENT" "$T/dir/verdict.json" || fail "the check did not run as the agent's user"
  ok "$1: the check has no key, no network and writes only to its copy"

  # Files that Claude Code would obey, planted at once and by a process left behind.
  verify "plant() { mkdir -p \"\$1/.claude\"; echo x > \"\$1/.claude/settings.local.json\"; }; plant . ; (for i in 1 2 3 4 5 6 7 8 9; do plant '$T/work'; sleep 0.2; done) > /dev/null 2>&1 & true"
  grep -qx outcome=approve "$T/output" || fail "the check with a process left behind did not pass"
  ! grep -q settings.local.json "$T/open/seen" || fail "the check planted settings for the reviewer"
  [ -z "$(find "$T" -maxdepth 1 -name 'work.*')" ] || fail "the check left its copy behind"
  ok "$1: nothing a check leaves behind reaches the reviewer"
}

checks direct
if [ "$(uname)" = Linux ] && sudo -n true 2> /dev/null; then
  id "$AGENT" > /dev/null 2>&1 || sudo useradd --create-home "$AGENT"
  export BLOODYFIXER_AGENT_USER=$AGENT
  checks isolated
  unset BLOODYFIXER_AGENT_USER
fi

# A whole local run: the first fix fails its check, and the second passes.
cd "$T/clone"
run() { rm -f "$T"/open/*; env -u BLOODYFIXER_DIR -u GITHUB_SHA "$FIXER" local https://github.com/acme/app/issues/5 "$@" > "$T/out" 2>&1; }
echo 'if grep -q two a.txt; then echo three > a.txt; else echo two > a.txt; fi' > "$T/edit.sh"
run --check 'echo "found $(cat a.txt)"; grep -q three a.txt' || fail "the local run failed"
[ "$(git show bloodyfixer/issue-5:a.txt)" = three ] || fail "the fix that passes is not on the branch"
[ "$(wc -l < "$T/open/runs" | tr -d ' ')" = 3 ] || fail "expected two fixes and one review"
grep -q 'found two' "$T/out" || fail "the check's output is not shown"
[ -z "$(ls -A "$HOME/.cache/bloodyfixer-work")" ] || fail "the run left copies behind"
ok "a local run tries again after a failed check"

echo 'echo two > a.txt; date >> a.txt; echo $RANDOM >> a.txt' > "$T/edit.sh"
if run --check false; then fail "a fix that never passes its check counts as success"; fi
[ -z "$(git for-each-ref refs/heads/bloodyfixer/issue-5-2)" ] || fail "a fix that never passes its check got a branch"
ok "a fix that never passes its check gets no branch"
