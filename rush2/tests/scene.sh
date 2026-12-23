#!/bin/sh
# Tests of colours, pictures, scenes, rendering, inspection, GLB files and moving bodies, all as machine code with the memory analysis.
# Needs build/rush (tools/build_rush.sh). KEEP=1 keeps the files
here=$(cd "$(dirname "$0")/.." && pwd); cd "$here" || exit 2
[ -x build/rush ] || { echo "scene: no compiler at build/rush, sh tools/build_rush.sh makes it"; exit 1; }
# not below a folder "scene": the compiler takes the name of a folder for a module
out=build/blocks; rm -rf $out; mkdir -p $out/glb
export RUSH_MEMORY_MB=1024 PYTHONDONTWRITEBYTECODE=1                       # no program of these tests needs more
fail() { echo "scene: FAILED: $1"; [ -f "$2" ] && grep -v '^note\|: note: ' "$2" | tail -12 | cut -c1-300; exit 1; }
make() { build/rush build -m --std "$1" -o "$3" "$2" >$out/log.txt 2>&1 </dev/null; [ -x "$3" ] || fail "building $2" $out/log.txt; }

mods="color image scene render inspect glb phys"
python3 tests/std/scene/native.py $out $mods >$out/log.txt 2>&1 </dev/null || fail "writing the programs" $out/log.txt
blocks=0; examples=0
for m in $mods; do
  for k in tests examples; do
    if [ $k = tests ]; then lib=$out/std; else lib=std; fi
    make $lib $out/${m}_$k.rush $out/${m}_$k
    $out/${m}_$k >$out/log.txt 2>&1 </dev/null || fail "$k of $m" $out/log.txt
    n=$(sed -n 's/^\([0-9]*\) right$/\1/p' $out/log.txt); [ -n "$n" ] || fail "$k of $m have no end" $out/log.txt
    if [ $k = tests ]; then blocks=$((blocks + n)); else examples=$((examples + n)); fi
  done
done

# the curve of sRGB against numbers with sixty digits, pictures against a slow reference
python3 tests/std/scene/curve.py >$out/curve.txt </dev/null; make std tests/std/scene/curve.rush $out/curve; $out/curve >$out/curve.out 2>&1 </dev/null
cmp -s $out/curve.txt $out/curve.out || fail "the curve of sRGB" $out/curve.out
make std tests/std/scene/image.rush $out/image; $out/image >$out/image.out 2>$out/log.txt </dev/null || fail "pictures" $out/log.txt
pictures=$(python3 tests/std/scene/image.py $out/image.out 2>&1 </dev/null) || fail "pictures against the reference: $pictures"

# files of glTF: what a strict reader says about ours, what we find in those of others, and damaged ones, each kind in a process of its own
python3 tests/std/scene/glb.py make $out/glb >$out/log.txt 2>&1 </dev/null || fail "making GLB files" $out/log.txt
make std tests/std/scene/files.rush $out/files; $out/files >$out/files.txt 2>&1 </dev/null; grep -q " files as expected, 0 not" $out/files.txt || fail "reading GLB files" $out/files.txt
damaged=0
for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do
  echo $i >$out/glb/damage; $out/files >$out/log.txt 2>&1 </dev/null || fail "a damaged GLB file, number $i" $out/log.txt
  damaged=$((damaged + $(awk '{print $1 + $2}' $out/log.txt)))
done
ours=$(python3 tests/std/scene/glb.py check $out/glb/ours.glb 2>&1 </dev/null) || fail "a strict reader of our GLB file: $ours"

# a film as animated PNG, read by its specification
make std tests/std/scene/film.rush $out/film; $out/film >$out/log.txt 2>&1 </dev/null || fail "an animated PNG" $out/log.txt
python3 tests/std/scene/apng.py $out/film.apng 8 10 >$out/film.txt 2>&1 </dev/null && [ "$(sort -u $out/film.txt | wc -l)" -eq 8 ] || fail "an animated PNG" $out/film.txt

# no memory after the first steps of a pile of sixty bodies, none after the first pictures of a film: the peak stays where it was
peak() { sed "s/STEPS/$2/" tests/std/scene/$1.rush >$out/$1.rush; rm -f $out/$1; make std $out/$1.rush $out/$1; /usr/bin/time -l $out/$1 2>&1 </dev/null | awk '/maximum/ { print int($1 / 1024) }'; }
for k in "steps 300 4000" "frames 3 40"; do
  set -- $k; a=$(peak $1 $2); b=$(peak $1 $3)
  [ -n "$a" ] && [ -n "$b" ] && [ $((b - a)) -lt 512 ] || fail "$1 take memory: $a KB for $2, $b KB for $3"
  flat="$flat $1 $b KB,"
done
echo "scene: memory stays flat:${flat%,}"
echo "scene: $blocks test blocks and $examples examples right; sRGB exact for 256 codes and the steps between them"
echo "scene: $pictures; an animated PNG is right"
echo "scene: glb: $(cat $out/files.txt), $damaged damaged ones give a scene or an Err, ours: $ours"
[ -n "$KEEP" ] || rm -rf $out
exit 0
