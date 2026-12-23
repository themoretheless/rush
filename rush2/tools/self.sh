#!/bin/sh
# self.sh NEWFOLDER [rush|rirc|rushc]   the sources of the compiler, or of one half of it, as a package of Rush 2 in NEWFOLDER/c, the
#                                      library for it in NEWFOLDER/std
set -e
cd "$(dirname "$0")/.."
. tools/parts.sh; snap_source
if [ -z "$1" ] || [ -e "$1" ]; then echo "usage: self.sh FOLDER, which does not exist yet" >&2; exit 2; fi
mkdir -p "$1"
cp -R std "$1/std"
cp compiler/self/host2.rush "$1/std/core/host2.rush"
case "${2:-rush}" in
  rush) FILES="$BASE $FRONT $IR $MEMORY $PROVE $LOWER $BACK $C/schema.r $C/rights.r $SNAP $C/job.r $GPU $C/rush_kernel.r $C/rush.r" ;;
  rirc) FILES="$BASE $IR $BACK $C/rirc.r" ;;                  # the back end alone
  rushc) FILES="$BASE $FRONT $IR $MEMORY $C/opt_fold.r $C/interp.r $PROVE $LOWER $C/rushc.r" ;; # the front end: RIR as text
  *) echo "self.sh: rush, rirc or rushc" >&2; exit 2 ;;
esac
if [ "${2:-rush}" != rushc ]; then                        # for compiler/self/inside.rush
  runtime_objects; library_object
  mkdir -p "$1/c/inside"
  cp build/runtime.a build/library.txt "$1/c/inside/"
  if [ -f build/values.bin ]; then cp build/values.bin "$1/c/inside/"; else : > "$1/c/inside/values.bin"; fi
fi
python3 tools/self.py "$1/c" $FILES
