#!/bin/sh
# random.sh TOOL FIRST COUNT [JOBS]
# Random programs of every kind through TOOL (for example build/tool_a64), COUNT of each kind,
# compared with the reference interpreter build/interp. Programs that differ stay in build/fuzz.
set -u
cd "$(dirname "$0")/../.." || exit 2
tool=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
first=$2
count=$3
jobs=${4:-4}
failed=0
kind=0
while read -r options; do
    # shellcheck disable=SC2086
    if ! line=$(python3 tools/rirfuzz.py $((first + kind * 100000)) "$count" -j "$jobs" --tool "$tool" $options </dev/null 2>&1); then failed=1; fi
    echo "$(echo "$line" | tail -1)   (${options:-default}, from $((first + kind * 100000)))"
    kind=$((kind + 1))
done <<KINDS

--calls --pressure
--loops
--pressure
--statements 10
--statements 60 --functions 6
--no-float --no-vector --pressure
--nesting 5 --loops --pressure
--calls --functions 8 --statements 16
KINDS
exit $failed
