#!/usr/bin/env bash
# Runs every command against a real git repository, with stand-ins for `claude` and `gh`.
# Usage: tests/e2e.sh path/to/bloodyfixer
set -euo pipefail
BLOODYFIXER=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir "$T/bin" "$T/dir"

# `claude`: runs $FAKE_EDIT in the working tree, then prints $FAKE_REPLY.
cat > "$T/bin/claude" <<'S'
#!/usr/bin/env bash
echo run >> "$FAKE_LOG.claude"
[ -z "${FAKE_EDIT:-}" ] || bash -c "$FAKE_EDIT" >&2
printf '%s' "$FAKE_REPLY"
S
# `gh`: records its arguments, one per line, and the body file's text.
cat > "$T/bin/gh" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$FAKE_LOG"
while [ $# -gt 0 ]; do [ "$1" != --body-file ] || cat "$2" >> "$FAKE_LOG"; shift; done
if [ -n "${FAKE_GH_ERROR:-}" ] && grep -q '^create$' "$FAKE_LOG"; then echo "$FAKE_GH_ERROR" >&2; exit 1; fi
S
chmod +x "$T/bin/claude" "$T/bin/gh"

export PATH="$T/bin:$PATH" FAKE_LOG="$T/log" BLOODYFIXER_DIR="$T/dir" ANTHROPIC_API_KEY=sk-secret-key
export GITHUB_EVENT_PATH="$T/event.json" GITHUB_OUTPUT="$T/output" GITHUB_REPOSITORY=acme/app
export GITHUB_SERVER_URL=https://github.com GITHUB_RUN_ID=77 GITHUB_RUN_ATTEMPT=1
echo '{"issue":{"number":5,"title":"add is wrong `id`","body":null},"repository":{"default_branch":"main"},"label":{"name":"autofix"}}' > "$T/event.json"

FIXED='{"type":"result","subtype":"success","is_error":false,"structured_output":{"outcome":"fixed","title":"Fix add; $(touch pwned)","body":"Thanks @octocat","reason":""}}'
DECLINED='{"type":"result","subtype":"success","is_error":false,"structured_output":{"outcome":"declined","title":"","body":"","reason":"Too vague"}}'
APPROVE='{"type":"result","subtype":"success","is_error":false,"structured_output":{"verdict":"approve","summary":"Ran the tests","findings":[]}}'
CHANGES='{"type":"result","subtype":"success","is_error":false,"structured_output":{"verdict":"request_changes","summary":"Not yet","findings":["negative numbers"]}}'

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
output_is() { grep -qx "$1" "$T/output" || fail "expected output $1, got: $(cat "$T/output")"; }
# A clean checkout of the base commit, as each job gets.
job() { cd "$T"; rm -rf "$T/work"; git clone -q "$T/origin.git" "$T/work"; cd "$T/work"; : > "$T/output"; : > "$T/log"; : > "$T/log.claude"; }
fresh() { rm -rf "$T/dir"; mkdir "$T/dir"; job; }
branches() { git -C "$T/origin.git" for-each-ref --format='%(refname)' 'refs/heads/bloodyfixer/**'; }

git init -q --bare -b main "$T/origin.git"
git clone -q "$T/origin.git" "$T/seed" 2>/dev/null
cd "$T/seed"
git config user.name t; git config user.email t@example.com
echo 'a - b' > add.txt; git add add.txt; git commit -q -m base; git push -q origin HEAD:main
GITHUB_SHA=$(git rev-parse HEAD); export GITHUB_SHA

# Fix, verify, publish. The agent commits part of its work itself and leaves part uncommitted.
fresh
FAKE_EDIT='echo "a + b" > add.txt; git -c user.name=x -c user.email=x@example.com commit -qam wip; echo t > add_test.txt' FAKE_REPLY=$FIXED "$BLOODYFIXER" fix
output_is outcome=fixed
job; FAKE_REPLY=$APPROVE "$BLOODYFIXER" verify
output_is outcome=approve
job; "$BLOODYFIXER" publish
branch=$(branches); [ "$branch" = refs/heads/bloodyfixer/issue-5-77-1 ] || fail "branch is '$branch'"
[ "$(git -C "$T/origin.git" show "$branch:add.txt")" = "a + b" ] || fail "committed edit is missing"
[ "$(git -C "$T/origin.git" show "$branch:add_test.txt")" = t ] || fail "uncommitted file is missing"
[ "$(git -C "$T/origin.git" rev-list --count "main..$branch")" = 1 ] || fail "expected one commit"
grep -qx -- --draft "$T/log" || fail "the pull request is not a draft"
grep -q 'Fixes #5' "$T/log" || fail "the pull request does not name the issue"
! grep -q '@octocat' "$T/log" || fail "the pull request pings someone"
[ ! -e pwned ] || fail "the title was run by a shell"
ok "fix, verify and publish"

# A verdict for another commit is refused, and nothing is pushed.
git -C "$T/origin.git" update-ref -d "$branch"
sed 's/"head":"[0-9a-f]*"/"head":"1111111111111111111111111111111111111111"/' "$T/dir/verdict.json" > "$T/v" && mv "$T/v" "$T/dir/verdict.json"
job; ! "$BLOODYFIXER" publish 2>/dev/null || fail "published an unapproved commit"
[ -z "$(branches)" ] || fail "pushed an unapproved commit"
ok "an unapproved commit is not published"

# The gate stops a workflow change before the verifier runs.
fresh; FAKE_EDIT='mkdir -p .github/workflows; echo x > .github/workflows/x.yml' FAKE_REPLY=$FIXED "$BLOODYFIXER" fix
job; FAKE_REPLY=$APPROVE "$BLOODYFIXER" verify
output_is outcome=request_changes
[ ! -s "$T/log.claude" ] || fail "the verifier ran on a blocked change"
ok "a workflow change never reaches the verifier"

# Even with a forged approval, publish runs the gate itself.
sed 's/request_changes/approve/' "$T/dir/verdict.json" > "$T/v" && mv "$T/v" "$T/dir/verdict.json"
job; ! "$BLOODYFIXER" publish 2>/dev/null || fail "published a blocked change"
[ -z "$(branches)" ] || fail "pushed a blocked change"
ok "a forged approval does not get a blocked change published"

# Round two starts from round one's change and gets its findings.
fresh; FAKE_EDIT='echo "a + b" > add.txt' FAKE_REPLY=$FIXED "$BLOODYFIXER" fix
job; FAKE_REPLY=$CHANGES "$BLOODYFIXER" verify
output_is outcome=request_changes
rm -rf "$T/previous"; mv "$T/dir" "$T/previous"; mkdir "$T/dir"
job; BLOODYFIXER_PREVIOUS="$T/previous" FAKE_EDIT='grep -q "a + b" add.txt && echo two > two.txt' FAKE_REPLY=$FIXED "$BLOODYFIXER" fix
grep -q 'negative numbers' "$T/dir/prompt.md" || fail "round two did not get the findings"
job; FAKE_REPLY=$APPROVE "$BLOODYFIXER" verify; output_is outcome=approve
ok "round two builds on round one"

# Failures.
fresh; FAKE_REPLY=$DECLINED "$BLOODYFIXER" fix; output_is outcome=declined
fresh; ! FAKE_REPLY=$FIXED "$BLOODYFIXER" fix 2>/dev/null || fail "accepted a fix that changed nothing"
grep -q '^problem=' "$T/output" || fail "no problem was reported"
fresh; ! FAKE_REPLY='' "$BLOODYFIXER" fix 2>/dev/null || fail "accepted an empty answer"
fresh; ! FAKE_EDIT='echo sk-secret-key > k.txt' FAKE_REPLY=$FIXED "$BLOODYFIXER" fix 2>/dev/null || fail "let the API key into the change"
[ ! -e "$T/dir/change.bundle" ] || fail "exported a change holding the API key"
ok "declines and failures"

# A repository that doesn't let Actions open pull requests is told which setting to change.
fresh; FAKE_EDIT='echo "a + b" > add.txt' FAKE_REPLY=$FIXED "$BLOODYFIXER" fix
job; FAKE_REPLY=$APPROVE "$BLOODYFIXER" verify
job; ! FAKE_GH_ERROR='GitHub Actions is not permitted to create or approve pull requests' "$BLOODYFIXER" publish 2>/dev/null || fail "ignored a failed pull request"
grep -q '^problem=.*Settings' "$T/output" || fail "the setting is not named"
ok "a missing repository setting is named"

# Report.
skip='{"result":"skipped","outputs":{}}'
needs() { echo "{\"fix1\":$1,\"verify1\":$skip,\"fix2\":$skip,\"verify2\":$skip,\"publish\":$skip}"; }
fresh; mkdir "$T/dir/fix-1"; echo '{"outcome":"declined","title":"","body":"","reason":"Too vague"}' > "$T/dir/fix-1/result.json"
BLOODYFIXER_NEEDS=$(needs '{"result":"success","outputs":{"outcome":"declined"}}') "$BLOODYFIXER" report
grep -q 'Too vague' "$T/log" || fail "the decline has no reason"
fresh; ! BLOODYFIXER_NEEDS=$(needs '{"result":"failure","outputs":{"problem":"The agent ran out of time."}}') "$BLOODYFIXER" report || fail "a failed run is not red"
grep -q 'Bloodyfixer failed' "$T/log" && grep -q 'ran out of time' "$T/log" || fail "the failure is not reported"
ok "report"
