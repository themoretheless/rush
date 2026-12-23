#!/bin/sh
# there.sh COMMIT COMMAND...   runs a command in a second clone at that commit (built there), so that tests and work do not get into each other's way.
# THERE = its folder, default ../../tmp/there
here=$(cd "$(dirname "$0")/.." && pwd); d=${THERE:-$here/../../tmp/there}; c=$(git -C "$here" rev-parse "$1") || exit 2; shift
[ -d "$d/.git" ] || git clone -q "$here" "$d" || exit 2
cd "$d" && git fetch -q "$here" "$c" && git checkout -q -f "$c" || exit 2
[ -n "$RUSH1" ] || export RUSH1=$(cd "$here/../../seed" && pwd)
exec "$@"
