#!/bin/sh
# kernels.sh [TOOL]   the programs of tests/opt/kernels, written in C.
#   1. Translated to RIR as clang -O1 sees them before its own optimiser, once more with checks as a front end makes them,
#      and as clang -O2 leaves them; all three go through TOOL and the interpreter and have to print what the machine prints.
#   2. A line for every function: instructions the program executes, ours against clang -O2 behind which TOOL has cleaned up.
# Results in build/kernels. NAMES="nbody sha" takes only these.
cd "$(dirname "$0")/../.." || exit 1
tool=${1:-build/opt}
dir=build/kernels; mkdir -p "$dir"
one() {
  n=$1; c=tests/opt/kernels/$n.c
  clang -O1 -o "$dir/$n.exe" "$c" tests/opt/print.c && "$dir/$n.exe" > "$dir/$n.want" || { echo "$n: clang failed"; return; }
  python3 tests/opt/c2rir.py "$c" > "$dir/$n.rir"
  python3 tests/opt/c2rir.py --checked "$c" > "$dir/$n.chk.rir"
  python3 tests/opt/c2rir.py --clang "$c" > "$dir/$n.o2.rir"
  for v in "" .chk .o2; do
    $tool run "$dir/$n$v.rir" --strict 2>&1 < /dev/null | grep -v '^= 0' > "$dir/$n$v.got"
    cmp -s "$dir/$n.want" "$dir/$n$v.got" || echo "$n$v: DIFFERENT OUTPUT"
  done
  $tool count "$dir/$n.rir" > "$dir/$n.ours" < /dev/null
  $tool count "$dir/$n.o2.rir" > "$dir/$n.clang" < /dev/null
}
names=${NAMES:-$(ls tests/opt/kernels/*.c | sed 's|.*/||; s|\.c$||')}
i=0
for n in $names; do
  one "$n" &
  i=$((i + 1)); [ $((i % 4)) = 0 ] && wait
done > "$dir/log"
wait
cat "$dir/log"
printf '%-10s %-13s %8s %8s %6s | %6s %6s | %6s %6s | %6s %6s\n' kernel function ours clang ratio loads clang stores clang branch clang
for n in $names; do
  awk -v k="$n" 'NR == FNR { ours[$1] = $0; next }
    $1 in ours && $1 != "main" { split(ours[$1], x, " "); printf "%-10s %-13s %8d %8d %6.2f | %6d %6d | %6d %6d | %6d %6d\n", k, $1, x[3], $3, x[3] / ($3 ? $3 : 1), x[4], $4, x[5], $5, x[6], $6 }' "$dir/$n.ours" "$dir/$n.clang"
done | tee "$dir/table"
awk '{ r += log($5); n++ } END { printf "%d functions, mean ratio %.3f\n", n, exp(r / n) }' "$dir/table"
[ ! -s "$dir/log" ]
