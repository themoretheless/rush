#!/bin/sh
# build.sh OUT FILE.r...   builds a program of the compiler subset twice:
#   OUT     through Rush 1 (the assembly-written seed), what ships
#   OUT.dbg through C with bounds checks and sanitizers, for finding mistakes
# RUSH1 points to a built Rush 1 tree. Extra assembly files are taken from $EXTRA.
set -e
out=$1; shift
here=$(cd "$(dirname "$0")" && pwd)
if [ -z "$RUSH1" ]; then
  for d in "$here/../../seed" "$here/../../../seed"; do if [ -x "$d/build/rush" ]; then RUSH1=$d; fi; done
fi
EXTRA="$here/host_arm64.S $here/sha256_arm64.S $EXTRA"
tmp=$(mktemp -d)
rm -f "$out"                                     # a build that fails must not leave the program of the build before
cat "$@" > "$tmp/all.r"; printf '\nmain()\n' >> "$tmp/all.r"
(
  "$RUSH1/build/rush" --io --status --emit-asm "$tmp/all.r" > "$tmp/seed.s" || { rm -f "$out"; echo "build.sh: the seed cannot compile $out" >&2; exit 1; }
  sed -e 's/\.long 0x0bad\([0-9a-f]*\)/bl _rt_ext_\1/' "$tmp/seed.s" > "$tmp/all.s"
  clang -arch arm64 -c "$tmp/all.s" -o "$tmp/all.o" || exit 1
  clang -arch arm64 "$tmp/all.o" $EXTRA "$RUSH1/build/obj/aot_main.o" "$RUSH1/build/librush_asm.a" -o "$out"
  # $VALUES: a script that gets the finished program and prints the name of one more object, with which it is linked again
  if [ -n "$VALUES" ]; then
    more=$(sh "$VALUES" "$out") && [ -n "$more" ] && clang -arch arm64 "$tmp/all.o" $EXTRA $more "$RUSH1/build/obj/aot_main.o" "$RUSH1/build/librush_asm.a" -o "$out"
  fi
) &
seed=$!
if [ -z "$NODBG" ]; then
  printf 'main()\n' > "$tmp/tail.r"
  [ -z "$PARTS" ] && [ "$(wc -c <"$tmp/all.r")" -gt 2000000 ] && export PARTS=8
  python3 "$here/sub2c.py" "$tmp/all.c" "$@" "$tmp/tail.r"
  # Large programs in parts, two at a time: as one file the compiler needs more than 6 GB, and tools of ours are ended there
  flags="-std=gnu2x -g -O1 -fsanitize=address,undefined -Wno-everything"
  if [ -f "$tmp/all.c" ]; then clang $flags "$tmp/all.c" $EXTRA -o "$out.dbg"
  else ls "$tmp"/all.c.*.c | xargs -P 2 -I{} clang $flags -c {} -o {}.o && clang $flags "$tmp"/all.c.*.o $EXTRA -o "$out.dbg" && dsymutil "$out.dbg" 2>/dev/null; fi
fi
wait $seed
rm -rf "$tmp"
