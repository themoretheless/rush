#!/bin/sh
# fuzz.sh FIRST COUNT [PASSES] [TOOL]   random programs FIRST.. through the passes (default lv) and the evaluator, four at a time.
# Prints what differs. The files of a run stay in build/fuzz.
cd "$(dirname "$0")/../.."
first=$1; count=$2; passes=${3:-lv}; tool=${4:-build/tool_loops}
dir=build/fuzz/$passes.$first; mkdir -p "$dir"
part=$(( (count + 3) / 4 ))
for j in 0 1 2 3; do
  (
    from=$(( first + j * part ))
    python3 tools/loopgen.py "$dir" $from $part 2>&1 | tail -1
    set --
    i=$from; while [ $i -lt $(( from + part )) ]; do set -- "$@" "$dir/$i.rir" "$dir/$i.opt"; i=$(( i + 1 )); done
    if "$tool" $passes "$@" > "$dir/tool.$j" 2>&1 < /dev/null; then build/eval -d -q "$@" > "$dir/eval.$j" 2>&1 < /dev/null
    else echo "the tool stopped: $(tail -3 "$dir/tool.$j")"; echo "0 tasks, 0 of them trap, 1 differ, steps 1 -> 1" > "$dir/eval.$j"; fi
  ) &
done
wait
cat "$dir"/tool.? | head -${SHOW:-20}
grep -hv "tasks," "$dir"/eval.? | head -${SHOW:-20}
grep -h "tasks," "$dir"/eval.? | awk '{n+=$1; t+=$3; d+=$7; b+=$10; a+=$12} END {printf "%d tasks, %d of them trap, %d differ, steps %.3f of the original\n", n, t, d, a/b}'
