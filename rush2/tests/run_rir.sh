#!/bin/sh
# run_rir.sh [-j N] [-d DIR] [-s WORD]... TOOL...
#   runs every program of tests/rir (or DIR) through each tool as "TOOL run FILE" and compares the output and the exit
#   code 0 with the comments at the top of the file:
#     ; out: TEXT      one printed line
#     ; expect: N      the result of main, printed as "= N"
#     ; trap: N        the program ends with "trap site N"; "any" when several checks fail together; "kind N" for a
#                      failure that has no site (13 memory, 14 stack)
#     ; misuse: TEXT   exit code 2 and a message with TEXT, for the interpreter only: tests/rir_misuse
#     ; needs: WORD    something a tool may lack (math, region, stack; steps, strict: options of the interpreter);
#                      -s WORD skips these programs
#   Other comments between the lines "out" say what the following lines show; a difference is reported with them.
#   A tool may carry options: 'build/interp --strict' becomes "build/interp run FILE --strict".
#   -j N programs at a time, 4 when missing. Exit code 0 when everything agrees.

# One program and one tool, called by xargs below: run_rir.sh -1 TOOL FILE
if [ "$1" = -1 ]; then
  file=$3
  set -- $2
  tool=$1; shift
  got=$(perl -e 'alarm 30; exec @ARGV or exit 127' "$tool" run "$file" "$@" 2>&1 </dev/null; echo "exit $?")
  want=$(awk '/^; out: ?/ { sub(/^; out: ?/, ""); print }
    /^; expect: / { last = "= " $3 } /^; trap: any/ { last = "trap"; next } /^; trap: / { last = "trap " ($3 == "kind" ? "kind " $4 : "site " $3) }
    END { print last; print "exit 0" }' "$file")
  misuse=$(sed -n 's/^; misuse: //p' "$file")
  if [ -n "$misuse" ]; then
    case $got in *"$misuse"*"exit 2") exit 0 ;; esac
    want="a message with: $misuse
exit 2"
  elif [ "$got" = "$want" ]; then exit 0
  elif grep -q '^; trap: any' "$file" && [ "$(printf '%s\n' "$got" | sed 's/^trap .*/trap/')" = "$want" ]; then exit 0
  fi
  a=$(mktemp); b=$(mktemp)
  printf '%s\n' "$want" > "$a"; printf '%s\n' "$got" > "$b"
  line=$(diff "$a" "$b" | sed -n '1s/[^0-9].*//p')
  about=$(awk -v n="$line" '/^; out:/ { if (++i == n) { print about; exit } next } /^; / { about = $0 }' "$file")
  printf '%s\n' "FAILED $tool $* : $file" "$about" "$(diff "$a" "$b" | head -${LINES_SHOWN:-8})"
  rm -f "$a" "$b"
  exit 1
fi

here=$(cd "$(dirname "$0")" && pwd)
dir=$here/rir jobs=4 skip=
while getopts j:d:s: o; do
  case $o in j) jobs=$OPTARG ;; d) dir=$OPTARG ;; s) skip="$skip|$OPTARG" ;; *) exit 2 ;; esac
done
shift $((OPTIND - 1))
[ $# -gt 0 ] || { sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; exit 2; }
files=$(ls "$dir"/*.rir)
[ -n "$skip" ] && files=$(grep -LE "^; needs: (${skip#|})" $files)
for tool; do command -v "${tool%% *}" > /dev/null || { echo "there is no tool ${tool%% *}"; exit 2; }; done
status=0
for tool; do
  end="all right"
  for f in $files; do printf '%s\0%s\0' "$tool" "$f"; done | xargs -0 -n 2 -P "$jobs" sh "$0" -1 || { end="some FAILED"; status=1; }
  printf '%s: %s programs, %s\n' "$tool" "$(echo "$files" | wc -l | tr -d ' ')" "$end"
done
exit $status
