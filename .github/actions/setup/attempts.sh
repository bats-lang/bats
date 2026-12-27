# The one loop of the setup action's network steps that are retried by it: the fetch of the pinned bats commit
# (bats#708), the clone of the package repository (bats#810) and the fetch of the commit the version names (bats#702).
# The command is tried ATTEMPTS times, because a refused request or a host that cannot be reached is over in a minute; a failure names what failed and the attempt on
# standard output. tests/setup-action/check.sh runs it (keywords: fetch-retry, clone-retry, fetch-commit).
# usage: ATTEMPTS=<n> sh attempts.sh <what is tried> <command> [<argument>...]
# Non-bats code of ours (quire#646), the loop action.yml held, moved. Avenue exhausted: a bats command, which cannot
# fetch the commit bats is built from; steps of a composite action share no shell function, so a file holds the loop.
set -eu
what=$1
shift
attempt=1
while :; do
  if "$@"; then break; fi
  echo "setup-bats: $what failed on attempt $attempt of $ATTEMPTS"
  if [ "$attempt" -ge "$ATTEMPTS" ]; then
    echo "::error::setup-bats: $what failed on every one of $ATTEMPTS attempts"
    exit 1
  fi
  sleep $((attempt * 15))
  attempt=$((attempt + 1))
done
