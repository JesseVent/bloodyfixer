#!/usr/bin/env bash
# Linux gives a new user a range of spare user IDs. A process of the setup that takes one is not in
# the list of that user's processes, so the clean-up after the setup would miss it.
# Needs Linux, passwordless sudo and yq.
set -euo pipefail
WORKFLOW=$(cd "$(dirname "$0")/.." && pwd)/.github/workflows/bloodyfixer.yml
AGENT=bloodyfixer-agent
id "$AGENT" > /dev/null 2>&1 || sudo useradd --create-home "$AGENT"
# As `useradd` leaves it. An earlier test may have run the step, which can take the range away.
for f in /etc/subuid /etc/subgid; do grep -q "^$AGENT:" "$f" || echo "$AGENT:900000:65536" | sudo tee -a "$f" > /dev/null; done
T=$(mktemp -d)
trap 'cd /; sudo pkill -KILL -f "^sleep 4321$" || true; sudo rm -rf "$T"' EXIT
chmod 755 "$T"
mkdir "$T/runner" "$T/marks"
chmod 777 "$T/marks"
yq -r '.jobs.fix1.steps[] | select(.name == "Set up the project") | .run' "$WORKFLOW" > "$T/step.sh"
[ -s "$T/step.sh" ] || { echo "FAIL: the workflow has no setup step" >&2; exit 1; }
# The second part may be refused here, such as by AppArmor, so the first part checks the cause.
export SETUP="grep -h '^$AGENT:' /etc/subuid /etc/subgid > '$T/marks/ranges' || true
setsid unshare --user --map-root-user --map-auto setpriv --reuid 5 --regid 5 --clear-groups sleep 4321 > /dev/null 2>&1 < /dev/null &
sleep 1"
export RUNNER_TEMP="$T/runner"
git init -q "$T/repo"; cd "$T/repo"
git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
/bin/bash -e "$T/step.sh"
bad=0
if pgrep -f '^sleep 4321$' > /dev/null; then echo "FAIL: a process with another user ID outlived the step" >&2; bad=1; fi
if [ -s "$T/marks/ranges" ]; then echo "FAIL: the setup can use other user IDs: $(tr '\n' ' ' < "$T/marks/ranges")" >&2; bad=1; fi
[ "$bad" = 0 ] || exit 1
echo "ok: a setup can't hide a process behind another user ID"
