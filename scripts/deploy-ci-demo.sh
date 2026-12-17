#!/usr/bin/env bash
# Deploys jenkins-ci-demo at the exact commit Jenkins just tested.
#
# Invoked two ways: by hand (./deploy-ci-demo.sh <commit> <build>), and as the
# one command Jenkins's deploy key is allowed to run (see the authorized_keys
# entry this host gets from pi-ansible). Jenkins, on the Pi 500, runs
#   ssh homelab "<40-char commit> <build number>"
# and because the key is locked to this script, sshd does NOT run that text:
# it runs this script and hands the text over in $SSH_ORIGINAL_COMMAND. So
# the text is data, never a command, and it is checked before it is used.
#
# Unlike deploy-staging.sh (which ships whatever is newest on main), this ships
# the commit Jenkins names. Otherwise two quick pushes could race: build #1
# tests commit A, and by the time it deploys, main is at commit B, which no
# test run has seen.
#
# Deliberately narrow: touches only the ci-demo container, never caddy or any
# other service, so a CI run can never take down anything else on this Pi.

set -euo pipefail

input="${SSH_ORIGINAL_COMMAND:-${1:-} ${2:-}}"
if [[ ! "$input" =~ ^([0-9a-f]{40})\ ([0-9]{1,9})$ ]]; then
  echo "refused: expected '<40-char commit> <build number>'" >&2
  exit 2
fi
commit="${BASH_REMATCH[1]}"
build="${BASH_REMATCH[2]}"

# One deploy at a time, even if two builds overlap: the second waits here.
exec 9>/tmp/deploy-ci-demo.lock
flock 9

echo "=== ci-demo deploy: build #${build}, commit ${commit:0:7}, $(date -Is) ==="

# Hard reset, not a merge: this checkout is a deploy target, not a workspace.
cd /opt/jenkins-ci-demo
git fetch --quiet origin main
# Only commits that are on main may ship, not any commit that exists somewhere.
if ! git merge-base --is-ancestor "$commit" origin/main; then
  echo "refused: ${commit:0:7} is not on main" >&2
  exit 3
fi
git reset --hard --quiet "$commit"
echo "jenkins-ci-demo at $(git rev-parse --short HEAD)"

# The compose file passes these into the image as build args, which is how the
# page knows which build it is.
export CI_DEMO_GIT_COMMIT="$commit"
export CI_DEMO_BUILD_NUMBER="$build"
export CI_DEMO_BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

cd /opt/homelab
docker compose build ci-demo
docker compose up -d ci-demo

echo "=== deploy complete: $(date -Is) ==="
