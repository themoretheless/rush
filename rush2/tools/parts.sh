# parts.sh   which files of the compiler belong together. For scripts, in the root of the repository: . tools/parts.sh
C=compiler
BASE="$C/base.r $C/host1.r"
FRONT="$C/ast.r $C/types.r $C/prog.r $C/tokens.r $C/decfloat.r $C/json.r $C/diag.r $C/format.r $C/format_expr.r $C/format_type.r $C/format_item.r $C/lex.r $C/words.r $C/foreign.r $C/foreign_expr.r $C/foreign_text.r $C/foreign_item.r $C/scan.r
       $C/parse.r $C/parse_type.r $C/parse_expr.r $C/parse_stmt.r $C/parse_item.r
       $(ls $C/decl.r $C/decl_*.r $C/infer.r $C/check*.r | grep -v 'checktest\|decltest\|declfuzz') $C/accum.r $C/secret.r $C/record.r"
IR="$C/rir.r $C/rirtext.r $C/cfg.r"
MEMORY="$C/mt.r $C/mtrir.r $C/flowset.r $C/flowrule.r $C/flowhome.r $C/flowexcl.r $C/flow.r $C/flowsay.r $C/mttext.r $C/flowshow.r"
LOWER="$C/low.r $C/lay.r $(ls $C/low_*.r) $(ls $C/consts*.r) $C/lower.r"
OPT="$(ls $C/opt*.r) $C/loops.r $C/loop_facts.r $C/vec_code.r $C/vec_loop.r $C/vec_lanes.r $C/vec_watch.r"
A64="$C/obj.r $(ls $C/a64*.r | grep -v a64load)"
IMAGE="$C/image.r $C/macho.r $C/elf.r $C/elf_names.r"
BACK="$OPT $A64 $IMAGE $C/interp.r $C/back.r"
GPU="$C/gpu_common.r $C/gpu_range.r $C/gpu_narrow.r $C/gpu_bound.r $C/gpu_shape.r $C/gpu_blob.r $C/gpu_out.r $C/gpu_start.r $C/gpu_wait.r $C/msl.r $C/msl_expr.r $C/msl_unit.r $C/ptx.r $C/ptx_ops.r $C/ptx_flow.r $C/ptx_unit.r"
PROVE="$(ls $C/prove*.r $C/oblig*.r | grep -v provetest) $C/cert.r"

# The runtime: build/runtime/*.o, build/runtime.a, and build/inside.o, which holds that archive for programs that write executables
runtime_objects() {
  mkdir -p build/runtime
  rt_new=
  for rt_s in runtime/arm64/*.S; do
    rt_o=build/runtime/$(basename "$rt_s" .S).o
    if [ ! -f "$rt_o" ] || [ -n "$(find "$rt_s" runtime/arm64/*.inc -newer "$rt_o" | head -1)" ]; then
      clang -arch arm64 -c "$rt_s" -o "$rt_o" || return 1
      rt_new=1
    fi
  done
  for rt_o in build/runtime/*.o; do [ -f "runtime/arm64/$(basename "$rt_o" .o).S" ] || { rm "$rt_o"; rt_new=1; }; done
  # The same files for Linux on ARM64: those of the other system give empty objects. ar without a table of names, because the one of
  # macOS cannot read these; the linker makes its own
  mkdir -p build/runtime_linux
  rt_lnew=
  for rt_s in runtime/arm64/*.S; do
    rt_o=build/runtime_linux/$(basename "$rt_s" .S).o
    if [ ! -f "$rt_o" ] || [ -n "$(find "$rt_s" runtime/arm64/*.inc -newer "$rt_o" | head -1)" ]; then
      clang --target=aarch64-linux-gnu -c "$rt_s" -o "$rt_o" || return 1
      rt_lnew=1
    fi
  done
  for rt_o in build/runtime_linux/*.o; do [ -f "runtime/arm64/$(basename "$rt_o" .o).S" ] || { rm "$rt_o"; rt_lnew=1; }; done
  if [ -n "$rt_lnew" ] || [ ! -f build/runtime_linux.a ]; then
    rm -f build/runtime_linux.a
    ar rcS build/runtime_linux.a build/runtime_linux/*.o || return 1
    rt_new=1
  fi
  # The routines of the host file, for a compiler that has compiled itself (docs/self.md); others never ask for them
  mkdir -p build/host
  for rt_s in tools/host_arm64.S tools/sha256_arm64.S; do
    rt_o=build/host/$(basename "$rt_s" .S).o
    if [ ! -f "$rt_o" ] || [ "$rt_s" -nt "$rt_o" ]; then clang -arch arm64 -c "$rt_s" -o "$rt_o" || return 1; rt_new=1; fi
  done
  if [ -n "$rt_new" ] || [ ! -f build/runtime.a ] || [ tools/inside.S -nt build/inside.o ]; then
    rm -f build/runtime.a
    ar rc build/runtime.a build/runtime/*.o build/host/*.o && clang -arch arm64 -DRUNTIME=build/runtime.a -DRUNTIME_LINUX=build/runtime_linux.a -c tools/inside.S -o build/inside.o || return 1
  fi
}

# Saving and loading the tables of the front end; job.r needs them. The second file is written from the definitions of the structures
SNAP="$C/snap.r build/snap_tables.r"
snap_source() {
  mkdir -p build
  python3 -I tools/snapgen.py Front,Values -va $BASE $FRONT >build/snap_tables.new || return 1
  cmp -s build/snap_tables.new build/snap_tables.r && rm build/snap_tables.new || mv build/snap_tables.new build/snap_tables.r
}

# The library as a folder: std/, and what it lacks so far from tests/lower/lib (Map), as if it stood in the core
library_folder() {   # TO
  rm -rf "$1"; cp -R std "$1"
  for lib_f in map hash; do
    [ -f std/core/$lib_f.rush ] || sed 's/\([^.A-Z_]\)ONES/\1text.ONES/g' tests/lower/lib/std/lab/$lib_f.rush >"$1/core/$lib_f.rush"
  done
}

# The library in one block: for each file a line "name bytes", its text, a line end. build/library.o holds it for rush.r
library_object() {
  mkdir -p build
  library_folder build/std
  (cd build && for lib_f in $(find std -name '*.rush' | LC_ALL=C sort); do printf '%s %d\n' "$lib_f" "$(wc -c <"$lib_f")"; cat "$lib_f"; echo; done) >build/library.new
  if ! cmp -s build/library.new build/library.txt || [ tools/inside.S -nt build/library.o ]; then
    mv build/library.new build/library.txt
    clang -arch arm64 -DLIBRARY=build/library.txt -c tools/inside.S -o build/library.o || return 1
  else rm build/library.new; fi
}

# The files of the toolchain that `rush mcp` reads, in the same form: build/home.o (compiler/home.r)
home_object() {
  mkdir -p build
  for home_f in $(find agent spec/api -type f ! -name '.*' | LC_ALL=C sort) spec/card.md spec/card-library.md spec/01-syntax.md; do printf '%s %d\n' "$home_f" "$(wc -c <"$home_f")"; cat "$home_f"; echo; done >build/home.new
  if ! cmp -s build/home.new build/home.txt || [ tools/inside.S -nt build/home.o ]; then
    mv build/home.new build/home.txt
    clang -arch arm64 -DHOME=build/home.txt -c tools/inside.S -o build/home.o || return 1
  else rm build/home.new; fi
}
# The server for agents: its lists of files stand in tests/mcp.sh, build/front_copy.r is made by a tool
server_files() {
  eval "$(sed -n '/^SERVER=/,/mcpmain.r"$/p' tests/mcp.sh)"
  home_object && python3 tools/front_copy.py build/front_copy.r && clang -arch arm64 -c tools/cell_arm64.S -o build/cell.o
}
