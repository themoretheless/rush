#!/bin/sh
# interp.sh FIRST COUNT [TOOL]   random programs through all passes of the optimiser and the reference interpreter, four at a time.
# One of the calls of a program becomes its main function. The interpreter also finds statements about memory that are not true.
cd "$(dirname "$0")/../.."
first=$1; count=$2; tool=${3:-build/opt}
dir=build/interp.loops/$first; mkdir -p "$dir"
part=$(( (count + 3) / 4 ))
for j in 0 1 2 3; do
  (
    from=$(( first + j * part ))
    python3 tools/loopgen.py "$dir" $from $part 2>&1 | tail -1
    set --
    i=$from; while [ $i -lt $(( from + part )) ]; do sed -i '' "s/@main_$(( i % 9 ))(/@main(/" "$dir/$i.rir"; set -- "$@" "$dir/$i.rir"; i=$(( i + 1 )); done
    "$tool" compare "$@" > "$dir/log.$j" 2>&1 < /dev/null || echo "part $j ended with $?"
  ) &
done
wait
grep -hv "programs," "$dir"/log.? | head -${SHOW:-20}
grep -h "programs," "$dir"/log.? | awk '{n+=$1; t+=$3; s+=$8; w+=$10} END {printf "%d programs, %d end with a trap, %d skipped, %d wrong\n", n, t, s, w}'
