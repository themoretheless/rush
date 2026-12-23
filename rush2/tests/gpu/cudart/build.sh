#!/bin/sh
# build.sh FOLDER [rush]   the runtime with cuda.S in the place of gpu.S (RT_CUDA), as objects in FOLDER/rt and as FOLDER/runtime.a;
# rush: also a compiler with it, whose programs start kernels through the library in RUSH_CUDA_LIBRARY. Needs build/library.o then (tools/build_rush.sh)
cd "$(dirname "$0")/../../.." || exit 1
O=$1; mkdir -p "$O/rt"
for s in runtime/arm64/*.S; do
  p=$O/rt/$(basename "$s" .S).o
  [ -f "$p" ] && [ -z "$(find "$s" runtime/arm64/*.inc -newer "$p" | head -1)" ] || clang -arch arm64 -DRT_CUDA -c "$s" -o "$p" || exit 1
done
rm -f "$O/runtime.a"; ar rc "$O/runtime.a" "$O"/rt/*.o || exit 1
[ "$2" = rush ] || exit 0
clang -arch arm64 -DRUNTIME="$O/runtime.a" -c tools/inside.S -o "$O/inside.o" || exit 1
# tools/build_rush.sh itself, with this runtime in the place of the ordinary one
sed -e 's#build/runtime/\*\.o#'"$O"'/rt/*.o#g' -e 's#build/inside\.o#'"$O"'/inside.o#g' -e 's#tools/build\.sh build/rush #tools/build.sh '"$O"'/rush #' \
  -e 's#^cd .*#cd '"$PWD"'#' tools/build_rush.sh >"$O/build_rush.sh"
grep -q "$O/rush " "$O/build_rush.sh" || { echo "tools/build_rush.sh has another form"; exit 1; }
NODBG=1 sh "$O/build_rush.sh"
