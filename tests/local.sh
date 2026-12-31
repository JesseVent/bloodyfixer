#!/usr/bin/env bash
# Runs `bloodyfixer local` against a real git repository, with stand-ins for `claude` and `gh`.
# Usage: tests/local.sh path/to/bloodyfixer
set -euo pipefail
FIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'cd /; chmod -R u+w "$T"; rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/home" "$T/verdicts"

fail() { echo "FAIL: $1" >&2; [ ! -f "$T/out" ] || sed 's/^/  | /' "$T/out" >&2; exit 1; }
ok() { echo "ok: $1"; }

# `claude`: reviews when the prompt asks for a review, and otherwise runs edit.sh.
cat > "$T/bin/claude" <<S
#!/usr/bin/env bash
cat > "$T/prompt"; env > "$T/env"; printf '%s\n' "\$@" > "$T/args"; echo run >> "$T/runs"
if grep -q 'Decide whether a change' "$T/prompt"; then
  f=\$(ls "$T/verdicts" | head -1); cat "$T/verdicts/\$f"; rm "$T/verdicts/\$f"
else
  bash "$T/edit.sh" >&2; cat "$T/fix.json"
fi
S
cat > "$T/bin/gh" <<S
#!/usr/bin/env bash
printf '%s\n' "\$@" >> "$T/gh"
case "\$*" in
  "api repos/acme/app/issues/5") echo '{"number":5,"title":"add is wrong","body":null,"state":"open"}' ;;
  "api repos/acme/app") echo '{"default_branch":"main","private":true}' ;;
  "pr create"*) echo https://github.com/acme/app/pull/9 ;;
  *) echo "unexpected: gh \$*" >&2; exit 1 ;;
esac
S
chmod +x "$T/bin/claude" "$T/bin/gh"

reply() { echo "{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"structured_output\":$1}"; }
fixed() { reply '{"outcome":"fixed","title":"Fix add","body":"Why","reason":""}' > "$T/fix.json"; }
verdict() { reply "{\"verdict\":\"$2\",\"summary\":\"$3\",\"findings\":[$4]}" > "$T/verdicts/$1"; }

export PATH="$T/bin:$PATH" HOME="$T/home" OPENROUTER_API_KEY=sk-or-test SECRET_THING=private GH_TOKEN=gh-secret
unset XDG_CACHE_HOME ANTHROPIC_API_KEY CLAUDE_CODE_OAUTH_TOKEN GITHUB_RUN_ID GITHUB_ACTIONS
LINK=https://github.com/acme/app/issues/5
# The clone names GitHub, and git reads this folder instead.
git config --global url."$T/origin.git".insteadOf https://github.com/acme/app.git
git config --global user.name t; git config --global user.email t@example.com
git init -q --bare -b main "$T/origin.git"
git clone -q https://github.com/acme/app.git "$T/clone" 2> /dev/null
cd "$T/clone"
echo 'a - b' > add.txt; echo built.txt > .gitignore; git add -A; git commit -q -m base; git push -q origin HEAD:main
git switch -q -c work; echo mine > mine.txt; echo dirty >> add.txt
before=$(git rev-parse HEAD; git branch --show-current; git status --porcelain; cat add.txt)
unchanged() { [ "$before" = "$(git rev-parse HEAD; git branch --show-current; git status --porcelain; cat add.txt)" ] || fail "the working tree changed"; }
run() { rm -f "$T/runs" "$T/gh"; "$FIXER" local "$@" > "$T/out" 2>&1; }
pushed() { git -C "$T/origin.git" for-each-ref --format='%(refname:short)' 'refs/heads/bloodyfixer/**'; }
no_leftovers() { [ -z "$(ls -A "$HOME/.cache/bloodyfixer/runs" 2> /dev/null)" ] || fail "the run left copies behind"; }

# A fix: on a branch, with nothing pushed and nothing of yours touched.
echo 'echo "a + b" > add.txt; cat built.txt > saw-built.txt' > "$T/edit.sh"; fixed; verdict 1 approve Good ''
run "$LINK" --setup "echo once >> '$T/setups'; echo yes > built.txt" || fail "the run failed"
unchanged
[ "$(git show bloodyfixer/issue-5:add.txt)" = 'a + b' ] || fail "the fix is not on the branch"
[ "$(git show bloodyfixer/issue-5:saw-built.txt)" = yes ] || fail "the agent did not get the setup's result"
[ "$(git rev-list --count origin/main..bloodyfixer/issue-5)" = 1 ] || fail "expected one commit"
[ -z "$(pushed)" ] || fail "it pushed without --publish"
! grep -qx create "$T/gh" || fail "it opened a pull request without --publish"
grep -q 'bloodyfixer/issue-5' "$T/out" || fail "the output does not name the branch"
no_leftovers
grep -qx 'deepseek/deepseek-v4.1-flash-1214' "$T/args" || fail "the default model is not DeepSeek"
grep -qx ANTHROPIC_AUTH_TOKEN=sk-or-test "$T/env" || fail "the agent has no OpenRouter key"
! grep -Eq 'SECRET_THING|gh-secret' "$T/env" || fail "the agent got the whole environment"
! grep -q sk-or-test "$T/args" || fail "the key is in the arguments"
ok "a fix ends up on a branch and nothing else changes"

# Again: the first branch is kept, and the setup is not repeated.
verdict 1 approve Good ''
run "$LINK" --setup "echo once >> '$T/setups'; echo yes > built.txt" || fail "the second run failed"
git rev-parse -q --verify bloodyfixer/issue-5-2 > /dev/null || fail "no second branch"
[ "$(wc -l < "$T/setups" | tr -d ' ')" = 1 ] || fail "the setup ran again"
ok "a second run keeps the first branch and reuses the setup"

# A review that asks for changes gets one more round.
verdict 1 request_changes 'Not yet' '"negative numbers"'; verdict 2 approve Good ''
echo 'echo "a + b" > add.txt' > "$T/edit.sh"
run "$LINK" || fail "the two-round run failed"
[ "$(wc -l < "$T/runs" | tr -d ' ')" = 4 ] || fail "expected four agent runs"
ok "a second round follows a review that asks for changes"

# Never approved: no branch.
n=$(git for-each-ref 'refs/heads/bloodyfixer/**' | wc -l)
verdict 1 request_changes 'Not yet' '"x"'; verdict 2 request_changes 'Still not' '"y"'
if run "$LINK"; then fail "an unapproved fix counts as success"; fi
[ "$n" = "$(git for-each-ref 'refs/heads/bloodyfixer/**' | wc -l)" ] || fail "an unapproved fix got a branch"
grep -q 'Still not' "$T/out" || fail "the review is not shown"
ok "an unapproved fix gets no branch"

# A decline.
reply '{"outcome":"declined","title":"","body":"","reason":"Too vague"}' > "$T/fix.json"
run "$LINK" || fail "a decline is not a failure"
grep -q 'Too vague' "$T/out" || fail "the reason is not shown"
ok "a decline shows its reason"

# Git configuration planted by the agent never runs.
fixed; verdict 1 approve Good ''
printf '#!/bin/sh\ntouch "%s/evil-ran"\nexit 1\n' "$T" > "$T/evil"; chmod +x "$T/evil"
cat > "$T/edit.sh" <<S
echo 'a + b' > add.txt
git config core.fsmonitor "$T/evil"; git config filter.evil.clean "$T/evil"
mkdir -p .git/info; echo '* filter=evil' > .git/info/attributes
rm -f "$T/evil-ran"
S
run "$LINK" || fail "the run with planted configuration failed"
[ ! -e "$T/evil-ran" ] || fail "planted git configuration ran"
ok "planted git configuration does not run"

# Publishing, only when asked.
echo 'echo "a + b" > add.txt' > "$T/edit.sh"; verdict 1 approve Good ''
run "$LINK" --publish || fail "publishing failed"
[ "$(pushed | wc -l | tr -d ' ')" = 1 ] || fail "the branch was not pushed"
grep -qx -- --draft "$T/gh" || fail "the pull request is not a draft"
! grep -qx setup-git "$T/gh" || fail "it changed your git configuration"
grep -q 'pull/9' "$T/out" || fail "the pull request link is not shown"
unchanged; no_leftovers
ok "--publish pushes and opens a draft pull request"

# Refused before any agent runs.
if run https://github.com/other/app/issues/5; then fail "accepted another repository's issue"; fi
[ ! -e "$T/runs" ] || fail "an agent ran for another repository's issue"
if OPENROUTER_API_KEY='' run "$LINK"; then fail "ran without a key"; fi
[ ! -e "$T/runs" ] || fail "an agent ran without a key"
grep -q OPENROUTER_API_KEY "$T/out" || fail "the missing key is not named"
if run "$LINK" --model opus; then fail "ran a Claude model without a Claude key"; fi
[ ! -e "$T/runs" ] || fail "an agent ran without a Claude key"
ok "a wrong repository or a missing key stops it first"
