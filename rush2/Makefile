# Rush 2 Makefile — pure make bootstrap + Rush 2 build driver (zero .sh, zero .py)
RUSH1 ?= $(CURDIR)/build/seed
NODBG ?=
RUSH_ALLOW := --allow fs.read --allow fs.write --allow proc --allow env

RUSH0_FILES := \
	compiler/base.r compiler/host1.r \
	compiler/ast.r compiler/types.r compiler/prog.r compiler/tokens.r compiler/decfloat.r compiler/json.r \
	compiler/diag.r compiler/format.r compiler/format_expr.r compiler/format_type.r compiler/format_item.r \
	compiler/lex.r compiler/words.r compiler/foreign.r compiler/foreign_expr.r compiler/foreign_text.r \
	compiler/foreign_item.r compiler/scan.r \
	compiler/parse.r compiler/parse_type.r compiler/parse_expr.r compiler/parse_stmt.r compiler/parse_item.r \
	$(filter-out compiler/decltest.r compiler/declfuzz.r compiler/checktest.r,$(sort $(wildcard compiler/decl.r compiler/decl_*.r compiler/infer.r compiler/check*.r))) \
	compiler/accum.r compiler/secret.r compiler/record.r \
	compiler/rir.r compiler/rirtext.r compiler/cfg.r \
	compiler/mt.r compiler/mtrir.r compiler/flowset.r compiler/flowrule.r compiler/flowhome.r \
	compiler/flowexcl.r compiler/flow.r compiler/flowsay.r compiler/mttext.r compiler/flowshow.r \
	$(sort $(filter-out compiler/provetest.r,$(wildcard compiler/oblig*.r compiler/prove*.r))) compiler/cert.r \
	compiler/low.r compiler/lay.r $(sort $(wildcard compiler/low_*.r)) $(sort $(wildcard compiler/consts*.r)) compiler/lower.r \
	$(sort $(wildcard compiler/opt*.r)) compiler/loops.r compiler/loop_facts.r compiler/vec_code.r compiler/vec_loop.r compiler/vec_lanes.r compiler/vec_watch.r \
	compiler/obj.r $(sort $(filter-out compiler/a64load.r,$(wildcard compiler/a64*.r))) \
	compiler/x64enc.r compiler/x64mir.r compiler/x64sel.r compiler/x64int.r compiler/x64mem.r compiler/x64flt.r compiler/x64vec.r compiler/x64fun.r compiler/x64pair.r \
	compiler/x64live.r compiler/x64ra.r compiler/x64mov.r compiler/x64frm.r compiler/x64lay.r compiler/x64out.r compiler/x64emit.r compiler/x64.r \
	compiler/image.r compiler/macho.r compiler/elf.r compiler/elf_names.r compiler/pe.r compiler/pe_names.r compiler/interp.r compiler/back.r \
	compiler/snap.r compiler/job.r \
	compiler/store.r compiler/toml.r compiler/schema.r compiler/rights.r compiler/rush0_stub.r \
	compiler/gpu_common.r compiler/gpu_range.r compiler/gpu_narrow.r compiler/gpu_bound.r compiler/gpu_shape.r \
	compiler/gpu_blob.r compiler/gpu_out.r compiler/gpu_start.r compiler/gpu_wait.r \
	compiler/msl.r compiler/msl_expr.r compiler/msl_unit.r \
	compiler/ptx.r compiler/ptx_ops.r compiler/ptx_flow.r compiler/ptx_unit.r compiler/ptx_tc.r \
	compiler/rush_kernel.r compiler/rush_safety.r compiler/rush_windows.r compiler/rush.r

RT_SRCS := $(sort $(wildcard runtime/arm64/*.S))
RT_OBJS := $(patsubst runtime/arm64/%.S,build/runtime/%.o,$(RT_SRCS))

.PHONY: all seed bootstrap rush rush-fast rirc opt interp prove a64 x64 pe mcp bench test-wait clean

rush:
	@if [ -x build/rush ]; then \
		RUSH1="$(RUSH1)" NODBG="$(NODBG)" RUSH_STD=std ./build/rush --std std $(RUSH_ALLOW) tools/make.rush rush; \
	else \
		$(MAKE) bootstrap && \
		RUSH1="$(RUSH1)" NODBG="$(NODBG)" RUSH_BIN=./build/rush0 RUSH_STD=std ./build/rush0 --std std $(RUSH_ALLOW) tools/make.rush rush; \
	fi

rush-fast rirc opt interp prove a64 x64 pe mcp all:
	@if [ -x build/rush ]; then \
		RUSH1="$(RUSH1)" NODBG="$(NODBG)" RUSH_STD=std ./build/rush --std std $(RUSH_ALLOW) tools/make.rush $@; \
	else \
		$(MAKE) bootstrap && \
		RUSH1="$(RUSH1)" NODBG="$(NODBG)" RUSH_BIN=./build/rush0 RUSH_STD=std ./build/rush0 --std std $(RUSH_ALLOW) tools/make.rush $@; \
	fi

seed: build/seed/build/rush

build/seed/build/rush:
	@mkdir -p build
	@rm -rf build/seed.new
	@FROM="$${RUSH1_GIT:-$$(git rev-parse --show-toplevel)}"; \
	git clone -q --no-checkout "$$FROM" build/seed.new && \
	git -C build/seed.new checkout -q 3515673 && \
	git -C build/seed.new apply ../../tools/seed/seed.patch && \
	$(MAKE) -C build/seed.new -j4 all >build/seed.log 2>&1 && \
	mv build/seed.new build/seed && \
	echo "build/seed is made"

bootstrap: build/rush0

build/runtime/%.o: runtime/arm64/%.S $(wildcard runtime/arm64/*.inc) runtime/layout.inc runtime/system.inc
	@mkdir -p build/runtime
	clang -arch arm64 -c $< -o $@

build/rush0: $(RUSH0_FILES) $(RT_OBJS) tools/host_arm64.S tools/sha256_arm64.S
	@if [ ! -x "$(RUSH1)/build/rush" ]; then $(MAKE) seed; fi
	@mkdir -p build/tmp_rush0
	cat $(RUSH0_FILES) > build/tmp_rush0/all.r
	printf '\nmain()\n' >> build/tmp_rush0/all.r
	"$(RUSH1)/build/rush" --io --status --emit-asm build/tmp_rush0/all.r > build/tmp_rush0/seed.s
	sed -e 's/\.long 0x0bad\([0-9a-f]*\)/bl _rt_ext_\1/' build/tmp_rush0/seed.s > build/tmp_rush0/all.s
	clang -arch arm64 -c build/tmp_rush0/all.s -o build/tmp_rush0/all.o
	clang -arch arm64 build/tmp_rush0/all.o tools/host_arm64.S tools/sha256_arm64.S $(RT_OBJS) "$(RUSH1)/build/obj/aot_main.o" "$(RUSH1)/build/librush_asm.a" -lcompression -o build/rush0
	@rm -rf build/tmp_rush0
	@echo "build/rush0 is made"

bench: rush
	@./build/rush $(RUSH_ALLOW) bench/run.rush --impl rust,v2m --variants main,best --budget 0.08

test-wait: $(filter-out build/runtime/macos.o,$(RT_OBJS))
	@mkdir -p build/rt
	clang -arch arm64 -D_os_sync_wait_on_address=_test_wait -D_os_sync_wait_on_address_with_timeout=_test_wait_t -c runtime/arm64/macos.S -o build/rt/wait_macos.o
	clang -arch arm64 -O1 -g -Wall -Wno-unused-function -I runtime/arm64 tests/rt/wait_retries.c tests/rt/code.S tests/rt/regs.S build/rt/wait_macos.o $^ -o build/rt/wait_retries
	RUSH_THREADS=1 ./build/rt/wait_retries

clean:
	rm -rf build/rush0 build/tmp_rush0
